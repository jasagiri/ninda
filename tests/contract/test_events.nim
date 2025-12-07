## Contract tests for event notifications
## US5: Event Notifications

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/actor/messages
import ../../src/ninda/manager

suite "Event Notifications - Subscribe/Unsubscribe":
  test "subscribe returns active subscription":
    proc testSubscribe() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let sub = ts.subscribe(
        toPattern(nilValue()),  # Match all tuples
        {evWrite, evTake}
      )

      check sub.isActive()

      sub.unsubscribe()
      check not sub.isActive()

    waitFor testSubscribe()

  test "subscription receives write events":
    proc testWriteEvents() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let sub = await ts.subscribeAsync(
        toPattern(toValue("task"), nilValue()),
        {evWrite}
      )

      # Write a matching tuple
      await ts.writeAsync(toTuple(toValue("task"), toValue(1'i64)))

      # Give the event time to be delivered
      await sleepAsync(50)

      let event = sub.tryRecvEvent()
      check event.isSome
      check event.get().eventType == evWrite
      check event.get().data[0].strVal == "task"
      check event.get().data[1].intVal == 1

      sub.unsubscribe()

    waitFor testWriteEvents()

  test "subscription receives take events":
    proc testTakeEvents() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Write first, then subscribe, then take
      await ts.writeAsync(toTuple(toValue("item"), toValue(42'i64)))

      let sub = await ts.subscribeAsync(
        toPattern(toValue("item"), nilValue()),
        {evTake}
      )

      # Take the tuple
      discard await ts.takeAsync(toPattern(toValue("item"), nilValue()), -1)

      # Give the event time to be delivered
      await sleepAsync(50)

      let event = sub.tryRecvEvent()
      check event.isSome
      check event.get().eventType == evTake
      check event.get().data[1].intVal == 42

      sub.unsubscribe()

    waitFor testTakeEvents()

  test "unsubscribed subscription does not receive events":
    proc testUnsubscribe() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let sub = ts.subscribe(
        toPattern(nilValue()),
        {evWrite}
      )

      sub.unsubscribe()

      # Write after unsubscribe
      await ts.writeAsync(toTuple(toValue("test"), toValue(1'i64)))
      await sleepAsync(10)

      let event = sub.tryRecvEvent()
      check event.isNone

    waitFor testUnsubscribe()

suite "Event Notifications - Pattern Matching":
  test "subscription only receives matching events":
    proc testPatternMatch() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Subscribe only to "task" tuples
      let sub = await ts.subscribeAsync(
        toPattern(toValue("task"), nilValue()),
        {evWrite}
      )

      # Write non-matching tuple
      await ts.writeAsync(toTuple(toValue("other"), toValue(999'i64)))
      await sleepAsync(10)

      let event1 = sub.tryRecvEvent()
      check event1.isNone

      # Write matching tuple
      await ts.writeAsync(toTuple(toValue("task"), toValue(123'i64)))
      await sleepAsync(10)

      let event2 = sub.tryRecvEvent()
      check event2.isSome
      check event2.get().data[1].intVal == 123

      sub.unsubscribe()

    waitFor testPatternMatch()

  test "multiple subscriptions receive same event":
    proc testMultipleSubs() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Pattern must match tuple length (2 elements)
      let sub1 = await ts.subscribeAsync(toPattern(nilValue(), nilValue()), {evWrite})
      let sub2 = await ts.subscribeAsync(toPattern(nilValue(), nilValue()), {evWrite})

      await ts.writeAsync(toTuple(toValue("data"), toValue(1'i64)))
      await sleepAsync(50)  # Increased for event delivery

      let event1 = sub1.tryRecvEvent()
      let event2 = sub2.tryRecvEvent()

      check event1.isSome
      check event2.isSome
      if event1.isSome:
        check event1.get().data[1].intVal == 1
      if event2.isSome:
        check event2.get().data[1].intVal == 1

      sub1.unsubscribe()
      sub2.unsubscribe()

    waitFor testMultipleSubs()

suite "Event Notifications - Event Types":
  test "subscription filters by event type":
    proc testEventTypeFilter() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Subscribe only to take events (pattern must match tuple length)
      let sub = await ts.subscribeAsync(
        toPattern(nilValue(), nilValue()),
        {evTake}
      )

      # Write should not trigger event
      await ts.writeAsync(toTuple(toValue("x"), toValue(1'i64)))
      await sleepAsync(50)

      let writeEvent = sub.tryRecvEvent()
      check writeEvent.isNone

      # Take should trigger event
      discard await ts.takeAsync(toPattern(toValue("x"), nilValue()), -1)
      await sleepAsync(50)

      let takeEvent = sub.tryRecvEvent()
      check takeEvent.isSome
      if takeEvent.isSome:
        check takeEvent.get().eventType == evTake

      sub.unsubscribe()

    waitFor testEventTypeFilter()
