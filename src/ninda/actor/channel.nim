## Bounded async channel with backpressure for Ninda actor system
##
## Provides message passing between actors with configurable
## backpressure strategies to prevent memory exhaustion.

import std/[asyncdispatch, deques, options]
import ../errors

type
  BackpressureStrategy* = enum
    ## How to handle channel overflow
    bpsBlock      ## Block sender until space available (default)
    bpsDropOldest ## Drop oldest message to make room
    bpsError      ## Return error immediately when full

  ChannelMetrics* = object
    ## Performance counters for channel monitoring
    messagesEnqueued*: uint64
    messagesDequeued*: uint64
    backpressureEvents*: uint64
    currentSize*: int

  SendResult* = object
    ## Result of a send operation
    isOk*: bool
    error*: string

  BoundedChannel*[T] = ref object
    ## Bounded async channel with backpressure
    queue: Deque[T]
    maxSize*: int
    strategy: BackpressureStrategy
    sendWaiters: seq[Future[void]]
    recvWaiters: seq[Future[void]]
    closed: bool
    metricsData: ChannelMetrics

proc ok*(): SendResult =
  SendResult(isOk: true, error: "")

proc err*(msg: string): SendResult =
  SendResult(isOk: false, error: msg)

proc newBoundedChannel*[T](maxSize: int = 1000,
                            strategy: BackpressureStrategy = bpsBlock): BoundedChannel[T] =
  ## Create a new bounded channel
  ##
  ## Parameters:
  ## - maxSize: Maximum number of messages in the queue
  ## - strategy: How to handle overflow (block, drop oldest, or error)
  result = BoundedChannel[T](
    queue: initDeque[T](),
    maxSize: maxSize,
    strategy: strategy,
    sendWaiters: @[],
    recvWaiters: @[],
    closed: false,
    metricsData: ChannelMetrics()
  )

proc len*[T](ch: BoundedChannel[T]): int =
  ## Get the number of messages in the channel
  ch.queue.len

proc isEmpty*[T](ch: BoundedChannel[T]): bool =
  ## Check if the channel is empty
  ch.queue.len == 0

proc isFull*[T](ch: BoundedChannel[T]): bool =
  ## Check if the channel is full
  ch.queue.len >= ch.maxSize

proc metrics*[T](ch: BoundedChannel[T]): ChannelMetrics =
  ## Get channel performance metrics
  result = ch.metricsData
  result.currentSize = ch.queue.len

proc close*[T](ch: BoundedChannel[T]) =
  ## Close the channel
  ## Prevents new sends but allows draining existing messages
  ch.closed = true

  # Wake all waiters
  for waiter in ch.sendWaiters:
    if not waiter.finished:
      waiter.complete()
  ch.sendWaiters = @[]

  for waiter in ch.recvWaiters:
    if not waiter.finished:
      waiter.complete()
  ch.recvWaiters = @[]

proc wakeReceivers[T](ch: BoundedChannel[T]) =
  ## Wake up waiting receivers
  if ch.recvWaiters.len > 0 and ch.queue.len > 0:
    let waiter = ch.recvWaiters[0]
    ch.recvWaiters.delete(0)
    if not waiter.finished:
      waiter.complete()

proc wakeSenders[T](ch: BoundedChannel[T]) =
  ## Wake up waiting senders
  if ch.sendWaiters.len > 0 and ch.queue.len < ch.maxSize:
    let waiter = ch.sendWaiters[0]
    ch.sendWaiters.delete(0)
    if not waiter.finished:
      waiter.complete()

proc trySend*[T](ch: BoundedChannel[T], msg: T): SendResult =
  ## Non-blocking send
  ## Returns error if channel is closed or full (with bpsError strategy)
  if ch.closed:
    return err("Channel is closed")

  if ch.queue.len >= ch.maxSize:
    case ch.strategy
    of bpsError:
      ch.metricsData.backpressureEvents.inc
      return err("Channel full")
    of bpsDropOldest:
      ch.metricsData.backpressureEvents.inc
      discard ch.queue.popFirst()
      ch.metricsData.messagesDequeued.inc
    of bpsBlock:
      return err("Channel full (use send for blocking)")

  ch.queue.addLast(msg)
  ch.metricsData.messagesEnqueued.inc
  wakeReceivers(ch)
  return ok()

proc send*[T](ch: BoundedChannel[T], msg: T): Future[void] {.async.} =
  ## Async send with backpressure handling
  ##
  ## Behavior depends on strategy:
  ## - bpsBlock: Waits until space is available
  ## - bpsDropOldest: Drops oldest message to make room
  ## - bpsError: Raises BackpressureError when full
  if ch.closed:
    raise newChannelClosedError()

  # Handle backpressure
  if ch.queue.len >= ch.maxSize:
    ch.metricsData.backpressureEvents.inc

    case ch.strategy
    of bpsBlock:
      # Wait until space available
      while ch.queue.len >= ch.maxSize and not ch.closed:
        let waiter = newFuture[void]("channel.send.wait")
        ch.sendWaiters.add(waiter)
        await waiter
        if ch.closed:
          raise newChannelClosedError()

    of bpsDropOldest:
      # Drop oldest to make room
      discard ch.queue.popFirst()
      ch.metricsData.messagesDequeued.inc

    of bpsError:
      raise newBackpressureError("Channel full")

  ch.queue.addLast(msg)
  ch.metricsData.messagesEnqueued.inc
  wakeReceivers(ch)

proc tryRecv*[T](ch: BoundedChannel[T]): Option[T] =
  ## Non-blocking receive
  ## Returns none if channel is empty
  if ch.queue.len == 0:
    return none(T)

  let msg = ch.queue.popFirst()
  ch.metricsData.messagesDequeued.inc
  wakeSenders(ch)
  return some(msg)

proc recv*[T](ch: BoundedChannel[T]): Future[T] {.async.} =
  ## Async receive
  ## Blocks until a message is available or channel is closed
  while ch.queue.len == 0:
    if ch.closed:
      raise newChannelClosedError()

    let waiter = newFuture[void]("channel.recv.wait")
    ch.recvWaiters.add(waiter)
    await waiter

  let msg = ch.queue.popFirst()
  ch.metricsData.messagesDequeued.inc
  wakeSenders(ch)
  return msg
