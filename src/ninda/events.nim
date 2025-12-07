## Event system for tuple space notifications
##
## Provides EventType, TupleEvent, and Subscription types
## for reactive tuple space programming.

import std/[asyncdispatch, options, times, sets]
import ./types
import ./actor/channel

type
  EventType* = enum
    ## Types of tuple space events
    evWrite   ## Tuple was written to space
    evTake    ## Tuple was taken from space
    evExpire  ## Tuple expired

  TupleEvent* = object
    ## Event notification from tuple space
    eventType*: EventType
    data*: Tuple
    spaceName*: string
    timestamp*: int64

  EventCallback* = proc(event: TupleEvent) {.gcsafe.}
  AsyncEventCallback* = proc(event: TupleEvent): Future[void] {.gcsafe.}

  Subscription* = ref object
    ## Active subscription to tuple space events
    id*: uint64
    pattern*: Pattern
    eventTypes*: set[EventType]
    channel*: BoundedChannel[TupleEvent]
    active*: bool

  SubscriptionConfig* = object
    ## Configuration for creating a subscription
    pattern*: Pattern
    eventTypes*: set[EventType]
    bufferSize*: int

proc newTupleEvent*(eventType: EventType, data: Tuple, spaceName: string): TupleEvent =
  ## Create a new tuple event
  TupleEvent(
    eventType: eventType,
    data: data,
    spaceName: spaceName,
    timestamp: getTime().toUnix() * 1000
  )

proc newSubscription*(id: uint64, config: SubscriptionConfig): Subscription =
  ## Create a new subscription
  let bufSize = if config.bufferSize > 0: config.bufferSize else: 100
  Subscription(
    id: id,
    pattern: config.pattern,
    eventTypes: config.eventTypes,
    channel: newBoundedChannel[TupleEvent](bufSize),
    active: true
  )

proc unsubscribe*(sub: Subscription) =
  ## Unsubscribe from events
  sub.active = false
  sub.channel.close()

proc recv*(sub: Subscription): Future[TupleEvent] {.async.} =
  ## Receive next event (blocking)
  return await sub.channel.recv()

proc tryRecv*(sub: Subscription): Option[TupleEvent] =
  ## Try to receive event (non-blocking)
  let result = sub.channel.tryRecv()
  if result.isOk:
    return some(result.value)
  return none(TupleEvent)

proc isActive*(sub: Subscription): bool =
  ## Check if subscription is still active
  sub.active

iterator events*(sub: Subscription): TupleEvent =
  ## Iterate over events until subscription is closed
  while sub.active:
    let evt = sub.tryRecv()
    if evt.isSome:
      yield evt.get()
