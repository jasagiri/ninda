## Message types for Ninda actor system
##
## Defines all message variants for communication between actors.
## Each message includes a reply channel for async response.

import std/[options, times]
import ../types
import ./channel

type
  SpaceMessageKind* = enum
    ## Types of messages for TupleSpaceActor
    smkWrite        ## Write a tuple
    smkWriteAll     ## Bulk write multiple tuples
    smkRead         ## Read (non-destructive, blocking)
    smkTake         ## Take (destructive, blocking)
    smkTryRead      ## Non-blocking read
    smkTryTake      ## Non-blocking take
    smkReadAll      ## Read all matching
    smkTakeAll      ## Bulk take with limit
    smkSubscribe    ## Subscribe to events
    smkUnsubscribe  ## Remove subscription
    smkExpireCheck  ## Trigger expiration check
    smkGetMetrics   ## Get channel metrics
    smkClear        ## Clear all tuples

  EventType* = enum
    ## Types of tuple space events
    evWrite   ## Tuple was written
    evTake    ## Tuple was taken
    evExpire  ## Tuple expired

  TupleEvent* = object
    ## Event notification payload
    eventType*: EventType
    data*: Tuple
    spaceName*: string
    timestamp*: Time

  WriteResult* = object
    ## Result of write operation
    ok*: bool
    entryId*: uint64

  WriteAllResult* = object
    ## Result of bulk write operation
    count*: int

  SpaceMessage* = object
    ## Message to TupleSpaceActor
    case kind*: SpaceMessageKind
    of smkWrite:
      writeTuple*: Tuple
      writeExpiration*: int64  # 0 = no expiration
      writeReply*: BoundedChannel[WriteResult]

    of smkWriteAll:
      writeTuples*: seq[Tuple]
      writeExpirations*: seq[int64]
      writeAllReply*: BoundedChannel[WriteAllResult]

    of smkRead, smkTake:
      readPattern*: Pattern
      readTimeout*: int64  # milliseconds, -1 = infinite
      readReply*: BoundedChannel[Option[Tuple]]

    of smkTryRead, smkTryTake:
      tryPattern*: Pattern
      tryReply*: BoundedChannel[Option[Tuple]]

    of smkReadAll:
      readAllPattern*: Pattern
      readAllReply*: BoundedChannel[seq[Tuple]]

    of smkTakeAll:
      takeAllPattern*: Pattern
      takeAllLimit*: int
      takeAllReply*: BoundedChannel[seq[Tuple]]

    of smkSubscribe:
      subPattern*: Pattern
      subEvents*: set[EventType]
      subChannel*: BoundedChannel[TupleEvent]
      subIdReply*: BoundedChannel[uint64]

    of smkUnsubscribe:
      unsubId*: uint64

    of smkExpireCheck:
      discard

    of smkGetMetrics:
      metricsReply*: BoundedChannel[ChannelMetrics]

    of smkClear:
      clearReply*: BoundedChannel[bool]

  ManagerMessageKind* = enum
    ## Types of messages for SpaceManagerActor
    mmkGetSpace     ## Get or create named space
    mmkListSpaces   ## List all space names
    mmkDeleteSpace  ## Delete a named space

  ManagerMessage* = object
    ## Message to SpaceManagerActor
    case kind*: ManagerMessageKind
    of mmkGetSpace:
      spaceName*: string
      spaceReply*: BoundedChannel[BoundedChannel[SpaceMessage]]

    of mmkListSpaces:
      listReply*: BoundedChannel[seq[string]]

    of mmkDeleteSpace:
      deleteSpaceName*: string
      deleteReply*: BoundedChannel[bool]

# Helper constructors for messages

proc newWriteMessage*(t: Tuple, expiration: int64 = 0): (SpaceMessage, BoundedChannel[WriteResult]) =
  ## Create a write message with reply channel
  let reply = newBoundedChannel[WriteResult](1)
  let msg = SpaceMessage(
    kind: smkWrite,
    writeTuple: t,
    writeExpiration: expiration,
    writeReply: reply
  )
  (msg, reply)

proc newReadMessage*(pattern: Pattern, timeout: int64 = -1): (SpaceMessage, BoundedChannel[Option[Tuple]]) =
  ## Create a read message with reply channel
  let reply = newBoundedChannel[Option[Tuple]](1)
  let msg = SpaceMessage(
    kind: smkRead,
    readPattern: pattern,
    readTimeout: timeout,
    readReply: reply
  )
  (msg, reply)

proc newTakeMessage*(pattern: Pattern, timeout: int64 = -1): (SpaceMessage, BoundedChannel[Option[Tuple]]) =
  ## Create a take message with reply channel
  let reply = newBoundedChannel[Option[Tuple]](1)
  let msg = SpaceMessage(
    kind: smkTake,
    readPattern: pattern,
    readTimeout: timeout,
    readReply: reply
  )
  (msg, reply)

proc newTryReadMessage*(pattern: Pattern): (SpaceMessage, BoundedChannel[Option[Tuple]]) =
  ## Create a try-read message with reply channel
  let reply = newBoundedChannel[Option[Tuple]](1)
  let msg = SpaceMessage(
    kind: smkTryRead,
    tryPattern: pattern,
    tryReply: reply
  )
  (msg, reply)

proc newTryTakeMessage*(pattern: Pattern): (SpaceMessage, BoundedChannel[Option[Tuple]]) =
  ## Create a try-take message with reply channel
  let reply = newBoundedChannel[Option[Tuple]](1)
  let msg = SpaceMessage(
    kind: smkTryTake,
    tryPattern: pattern,
    tryReply: reply
  )
  (msg, reply)

proc newReadAllMessage*(pattern: Pattern): (SpaceMessage, BoundedChannel[seq[Tuple]]) =
  ## Create a read-all message with reply channel
  let reply = newBoundedChannel[seq[Tuple]](1)
  let msg = SpaceMessage(
    kind: smkReadAll,
    readAllPattern: pattern,
    readAllReply: reply
  )
  (msg, reply)

proc newExpireCheckMessage*(): SpaceMessage =
  ## Create an expiration check message (no reply needed)
  SpaceMessage(kind: smkExpireCheck)

proc newSubscribeMessage*(pattern: Pattern, events: set[EventType],
                          channel: BoundedChannel[TupleEvent]): (SpaceMessage, BoundedChannel[uint64]) =
  ## Create a subscribe message with reply channel for subscription ID
  let idReply = newBoundedChannel[uint64](1)
  let msg = SpaceMessage(
    kind: smkSubscribe,
    subPattern: pattern,
    subEvents: events,
    subChannel: channel,
    subIdReply: idReply
  )
  (msg, idReply)

proc newUnsubscribeMessage*(subscriptionId: uint64): SpaceMessage =
  ## Create an unsubscribe message
  SpaceMessage(
    kind: smkUnsubscribe,
    unsubId: subscriptionId
  )

proc newWriteAllMessage*(tuples: seq[Tuple], expirations: seq[int64] = @[]): (SpaceMessage, BoundedChannel[WriteAllResult]) =
  ## Create a write-all message with reply channel
  let reply = newBoundedChannel[WriteAllResult](1)
  let msg = SpaceMessage(
    kind: smkWriteAll,
    writeTuples: tuples,
    writeExpirations: expirations,
    writeAllReply: reply
  )
  (msg, reply)

proc newTakeAllMessage*(pattern: Pattern, limit: int = high(int)): (SpaceMessage, BoundedChannel[seq[Tuple]]) =
  ## Create a take-all message with reply channel
  let reply = newBoundedChannel[seq[Tuple]](1)
  let msg = SpaceMessage(
    kind: smkTakeAll,
    takeAllPattern: pattern,
    takeAllLimit: limit,
    takeAllReply: reply
  )
  (msg, reply)
