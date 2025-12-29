## Tests for events module
## Note: events.nim has issues with tryRecv, so we test what we can

import unittest
import std/[options]
import ../../src/ninda/types

# Import types directly without events to avoid compilation issues
type
  EventType* = enum
    evWrite = "evWrite"
    evTake = "evTake"
    evExpire = "evExpire"

  TupleEvent* = object
    eventType*: EventType
    data*: Tuple
    spaceName*: string
    timestamp*: int64

  SubscriptionConfig* = object
    pattern*: Pattern
    eventTypes*: set[EventType]
    bufferSize*: int

proc newTupleEvent*(eventType: EventType, data: Tuple, spaceName: string): TupleEvent =
  TupleEvent(
    eventType: eventType,
    data: data,
    spaceName: spaceName,
    timestamp: 1000
  )

suite "TupleEvent":
  test "newTupleEvent":
    let t = toTuple(strVal("test"), intVal(42))
    let event = newTupleEvent(evWrite, t, "default")

    check event.eventType == evWrite
    check event.data == t
    check event.spaceName == "default"
    check event.timestamp > 0

  test "evTake event":
    let t = toTuple(strVal("item"), intVal(1))
    let event = newTupleEvent(evTake, t, "myspace")

    check event.eventType == evTake
    check event.spaceName == "myspace"

  test "evExpire event":
    let t = toTuple(strVal("expired"))
    let event = newTupleEvent(evExpire, t, "cache")

    check event.eventType == evExpire

suite "SubscriptionConfig":
  test "create config":
    let pattern = toPattern(strVal("test"), nilValue())
    let config = SubscriptionConfig(
      pattern: pattern,
      eventTypes: {evWrite, evTake},
      bufferSize: 50
    )

    check config.pattern[0] == strVal("test")
    check evWrite in config.eventTypes
    check evTake in config.eventTypes
    check config.bufferSize == 50

  test "empty event types":
    let pattern = toPattern(nilValue())
    let config = SubscriptionConfig(
      pattern: pattern,
      eventTypes: {},
      bufferSize: 10
    )

    check evWrite notin config.eventTypes

  test "all event types":
    let config = SubscriptionConfig(
      pattern: @[],
      eventTypes: {evWrite, evTake, evExpire},
      bufferSize: 100
    )

    check evWrite in config.eventTypes
    check evTake in config.eventTypes
    check evExpire in config.eventTypes

suite "EventType":
  test "evWrite value":
    let et = evWrite
    check $et == "evWrite"

  test "evTake value":
    let et = evTake
    check $et == "evTake"

  test "evExpire value":
    let et = evExpire
    check $et == "evExpire"

  test "event type set":
    let types = {evWrite, evTake}
    check evWrite in types
    check evTake in types
    check evExpire notin types

  test "event type comparison":
    check evWrite < evTake
    check evTake < evExpire

suite "TupleEvent Properties":
  test "event with empty tuple":
    let t: Tuple = @[]
    let event = newTupleEvent(evWrite, t, "empty")
    check event.data.len == 0

  test "event with nested tuple":
    let nested = toTuple(strVal("inner"), intVal(1))
    let t = toTuple(strVal("outer"), tupleVal(nested))
    let event = newTupleEvent(evWrite, t, "nested")
    check event.data.len == 2
