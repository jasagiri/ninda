## Tests for barrier coordination module

import unittest
import std/[asyncdispatch, options, os]
import ../src/ninda/types
import ../src/ninda/manager
import ../src/ninda/coordination/barrier

suite "BarrierEntry":
  test "toTuple and fromTuple roundtrip":
    let entry = BarrierEntry(
      id: BarrierId("123"),
      name: "test_barrier",
      expectedCount: 3,
      currentCount: 1,
      createdAt: 1000,
      timeoutMs: 60000,
      status: bsWaiting,
      participants: @["p1"]
    )

    let t = entry.toTuple()
    check t.len == 8
    check t[0].strVal == "barrier"
    check t[2].strVal == "test_barrier"

    let restored = fromTuple(t)
    check $restored.id == $entry.id
    check restored.name == entry.name
    check restored.expectedCount == entry.expectedCount
    check restored.status == entry.status

  test "barrierPattern matches any barrier":
    let pattern = barrierPattern()
    check pattern.len == 8
    check pattern[0].strVal == "barrier"
    check pattern[1].kind == tvkNil  # wildcard

  test "barrierPattern matches specific name":
    let pattern = barrierPattern("my_barrier")
    check pattern[0].strVal == "barrier"
    check pattern[2].strVal == "my_barrier"

suite "BarrierManager Create":
  var manager: SpaceManager
  var space: TupleSpace
  var bm: BarrierManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_barriers")
    bm = newBarrierManager(space)

  teardown:
    manager.shutdown()

  test "create barrier":
    let barrier = bm.createBarrier("barrier_1", 3)
    check barrier.name == "barrier_1"
    check barrier.expectedCount == 3
    check barrier.currentCount == 0
    check barrier.status == bsWaiting

  test "create barrier with custom timeout":
    let barrier = bm.createBarrier("barrier_2", 5, timeoutMs = 120000)
    check barrier.timeoutMs == 120000

  test "create duplicate barrier fails":
    discard bm.createBarrier("barrier_3", 2)

    expect BarrierAlreadyExistsError:
      discard bm.createBarrier("barrier_3", 3)

  test "create barrier with zero count fails":
    expect BarrierError:
      discard bm.createBarrier("barrier_4", 0)

  test "getBarrier":
    check bm.getBarrier("nonexistent").isNone

    discard bm.createBarrier("barrier_5", 2)
    let barrier = bm.getBarrier("barrier_5")
    check barrier.isSome
    check barrier.get().name == "barrier_5"

suite "BarrierManager Arrive":
  var manager: SpaceManager
  var space: TupleSpace
  var bm: BarrierManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_arrive")
    bm = newBarrierManager(space)

  teardown:
    manager.shutdown()

  test "single arrival does not release":
    discard bm.createBarrier("arrive_1", 2, timeoutMs = 100)

    # Arrival should timeout since only 1 of 2 arrived
    let result = bm.arrive("arrive_1", "participant_1")
    check not result.success
    check result.arrivedCount == 1
    check result.timedOut

  test "all arrivals release barrier":
    discard bm.createBarrier("arrive_2", 2, timeoutMs = 5000)

    # Use async to simulate concurrent arrivals
    proc testArrivals() {.async.} =
      # First participant
      let fut1 = bm.arriveAsync("arrive_2", "p1")

      # Short delay then second participant
      await sleepAsync(50)
      let fut2 = bm.arriveAsync("arrive_2", "p2")

      let result1 = await fut1
      let result2 = await fut2

      check result1.success or result2.success
      check result1.arrivedCount == 2 or result2.arrivedCount == 2

    waitFor testArrivals()

  test "arrive at nonexistent barrier fails":
    expect BarrierNotFoundError:
      discard bm.arrive("nonexistent", "p1")

suite "BarrierManager Cancel":
  var manager: SpaceManager
  var space: TupleSpace
  var bm: BarrierManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_cancel")
    bm = newBarrierManager(space)

  teardown:
    manager.shutdown()

  test "cancel barrier":
    discard bm.createBarrier("cancel_1", 5)

    let cancelled = bm.cancel("cancel_1")
    check cancelled

    let barrier = bm.getBarrier("cancel_1")
    check barrier.isSome
    check barrier.get().status == bsCancelled

  test "cancel nonexistent barrier":
    let cancelled = bm.cancel("nonexistent")
    check not cancelled

suite "BarrierManager Query":
  var manager: SpaceManager
  var space: TupleSpace
  var bm: BarrierManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_query")
    bm = newBarrierManager(space)

  teardown:
    manager.shutdown()

  test "getActiveBarriers":
    discard bm.createBarrier("query_1", 2)
    discard bm.createBarrier("query_2", 3)

    let active = bm.getActiveBarriers()
    check active.len >= 2

suite "BarrierId":
  test "equality":
    let id1 = BarrierId("100")
    let id2 = BarrierId("100")
    let id3 = BarrierId("200")

    check id1 == id2
    check not (id1 == id3)

  test "string representation":
    let id = BarrierId("42")
    check $id == "Barrier-42"

suite "BarrierResult":
  test "successful result":
    let result = BarrierResult(
      success: true,
      arrivedCount: 5,
      expectedCount: 5,
      participants: @["p1", "p2", "p3", "p4", "p5"],
      timedOut: false
    )
    check result.success
    check not result.timedOut
    check result.arrivedCount == result.expectedCount

  test "timed out result":
    let result = BarrierResult(
      success: false,
      arrivedCount: 3,
      expectedCount: 5,
      participants: @["p1", "p2", "p3"],
      timedOut: true
    )
    check not result.success
    check result.timedOut
    check result.arrivedCount < result.expectedCount
