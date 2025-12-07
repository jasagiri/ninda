## TupleSpaceActor - Actor that owns and manages tuples
##
## Processes messages sequentially (no locks needed).
## Handles write, read, take operations with waiter management.

import std/[asyncdispatch, options, times, sequtils]
import ./channel
import ./messages
import ../types
import ../matching
import ../index
import ../errors

type
  Waiter = object
    ## Pending blocking operation waiting for a match
    id: uint64
    pattern: Pattern
    reply: BoundedChannel[Option[Tuple]]
    take: bool  # true = take (destructive), false = read
    registeredAt: int64
    timeout: int64  # -1 = infinite

  Subscriber = object
    ## Active subscription for event notifications
    id: uint64
    pattern: Pattern
    eventTypes: set[EventType]
    channel: BoundedChannel[TupleEvent]

  TupleSpaceActorState = ref object
    name: string
    store: IndexedTupleStore
    waiters: seq[Waiter]
    nextWaiterId: uint64
    subscribers: seq[Subscriber]
    nextSubscriberId: uint64

# Forward declaration for mutual recursion
proc notifySubscribers(state: TupleSpaceActorState, eventType: EventType, data: Tuple)

proc tryDeliverToWaiters(state: TupleSpaceActorState, entry: TupleEntry): bool =
  ## Try to deliver a tuple to a waiting reader/taker
  ## Returns true if delivered (and consumed for take)
  for i in countdown(state.waiters.high, 0):
    let waiter = state.waiters[i]
    if matches(waiter.pattern, entry.data):
      # Try to send to reply channel
      let sendResult = waiter.reply.trySend(some(entry.data))
      if sendResult.isOk:
        # Remove waiter
        state.waiters.delete(i)

        if waiter.take:
          # For take, remove the tuple from store and notify
          discard state.store.remove(entry.id)
          notifySubscribers(state, evTake, entry.data)
          return true
        else:
          # For read, tuple stays, but don't deliver to more waiters
          return false

  return false

proc checkTimeouts(state: TupleSpaceActorState, now: int64) =
  ## Check for timed out waiters and send none to them
  var toRemove: seq[int] = @[]

  for i, waiter in state.waiters:
    if waiter.timeout > 0:
      let elapsed = now - waiter.registeredAt
      if elapsed >= waiter.timeout:
        discard waiter.reply.trySend(none(Tuple))
        toRemove.add(i)

  # Remove in reverse order to maintain indices
  for i in countdown(toRemove.high, 0):
    state.waiters.delete(toRemove[i])

proc notifySubscribers(state: TupleSpaceActorState, eventType: EventType, data: Tuple) =
  ## Notify all matching subscribers of an event
  let now = getTime().toUnix() * 1000
  var closedSubs: seq[int] = @[]

  for i, sub in state.subscribers:
    if eventType in sub.eventTypes and matches(sub.pattern, data):
      let event = TupleEvent(
        eventType: eventType,
        data: data,
        spaceName: state.name,
        timestamp: initTime(now div 1000, (now mod 1000) * 1_000_000)
      )
      let result = sub.channel.trySend(event)
      if not result.isOk:
        # Channel closed or full, mark for removal
        closedSubs.add(i)

  # Remove closed subscribers
  for i in countdown(closedSubs.high, 0):
    state.subscribers.delete(closedSubs[i])

proc handleWrite(state: TupleSpaceActorState, msg: SpaceMessage) {.async.} =
  ## Handle write message
  let expiration = if msg.writeExpiration > 0:
    getTime().toUnix() * 1000 + msg.writeExpiration
  else:
    0'i64

  let entry = state.store.add(msg.writeTuple, expiration)

  # Notify subscribers of write event
  notifySubscribers(state, evWrite, msg.writeTuple)

  # Try to deliver to waiting readers/takers
  discard tryDeliverToWaiters(state, entry)

  # Send reply
  await msg.writeReply.send(WriteResult(ok: true, entryId: entry.id))

proc handleRead(state: TupleSpaceActorState, msg: SpaceMessage, take: bool) {.async.} =
  ## Handle read or take message (blocking)
  let found = if take:
    state.store.takeFirst(msg.readPattern)
  else:
    state.store.findFirst(msg.readPattern)

  if found.isSome:
    # Immediate match
    if take:
      notifySubscribers(state, evTake, found.get().data)
    await msg.readReply.send(some(found.get().data))
  else:
    # Register waiter
    let waiter = Waiter(
      id: state.nextWaiterId,
      pattern: msg.readPattern,
      reply: msg.readReply,
      take: take,
      registeredAt: getTime().toUnix() * 1000,
      timeout: msg.readTimeout
    )
    state.nextWaiterId.inc
    state.waiters.add(waiter)

proc handleTryRead(state: TupleSpaceActorState, msg: SpaceMessage, take: bool) {.async.} =
  ## Handle non-blocking read or take
  let found = if take:
    state.store.takeFirst(msg.tryPattern)
  else:
    state.store.findFirst(msg.tryPattern)

  if found.isSome:
    if take:
      notifySubscribers(state, evTake, found.get().data)
    await msg.tryReply.send(some(found.get().data))
  else:
    await msg.tryReply.send(none(Tuple))

proc handleReadAll(state: TupleSpaceActorState, msg: SpaceMessage) {.async.} =
  ## Handle read all matching tuples
  let entries = state.store.findMatches(msg.readAllPattern)
  let tuples = entries.mapIt(it.data)
  await msg.readAllReply.send(tuples)

proc handleExpireCheck(state: TupleSpaceActorState) =
  ## Handle expiration check
  let now = getTime().toUnix() * 1000
  let expired = state.store.removeExpired(now)

  # Notify subscribers of expired tuples
  for entry in expired:
    notifySubscribers(state, evExpire, entry.data)

  checkTimeouts(state, now)

proc runTupleSpaceActor*(mailbox: BoundedChannel[SpaceMessage],
                          name: string = "") {.async.} =
  ## Main actor loop - processes messages sequentially
  var state = TupleSpaceActorState(
    name: name,
    store: newIndexedTupleStore(),
    waiters: @[],
    nextWaiterId: 1,
    subscribers: @[],
    nextSubscriberId: 1
  )

  while true:
    try:
      let msg = await mailbox.recv()

      case msg.kind
      of smkWrite:
        await handleWrite(state, msg)

      of smkRead:
        await handleRead(state, msg, take = false)

      of smkTake:
        await handleRead(state, msg, take = true)

      of smkTryRead:
        await handleTryRead(state, msg, take = false)

      of smkTryTake:
        await handleTryRead(state, msg, take = true)

      of smkReadAll:
        await handleReadAll(state, msg)

      of smkWriteAll:
        # Bulk write
        var count = 0
        for i, tup in msg.writeTuples:
          let exp = if i < msg.writeExpirations.len: msg.writeExpirations[i] else: 0
          let entry = state.store.add(tup, exp)
          discard tryDeliverToWaiters(state, entry)
          count.inc
        await msg.writeAllReply.send(WriteAllResult(count: count))

      of smkTakeAll:
        # Bulk take
        var taken: seq[Tuple] = @[]
        var remaining = msg.takeAllLimit
        let entries = state.store.findMatches(msg.takeAllPattern)
        for entry in entries:
          if remaining <= 0:
            break
          discard state.store.remove(entry.id)
          taken.add(entry.data)
          remaining.dec
        await msg.takeAllReply.send(taken)

      of smkExpireCheck:
        handleExpireCheck(state)

      of smkSubscribe:
        let sub = Subscriber(
          id: state.nextSubscriberId,
          pattern: msg.subPattern,
          eventTypes: msg.subEvents,
          channel: msg.subChannel
        )
        state.subscribers.add(sub)
        await msg.subIdReply.send(state.nextSubscriberId)
        state.nextSubscriberId.inc

      of smkUnsubscribe:
        # Find and remove subscriber
        for i in countdown(state.subscribers.high, 0):
          if state.subscribers[i].id == msg.unsubId:
            state.subscribers.delete(i)
            break

      of smkGetMetrics:
        # TODO: Implement metrics
        discard

      of smkClear:
        state.store.clear()
        state.waiters = @[]
        await msg.clearReply.send(true)

    except ChannelClosedError:
      # Mailbox closed, exit actor
      break
