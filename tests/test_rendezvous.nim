## Tests for rendezvous coordination module

import unittest
import std/[asyncdispatch, options, os]
import ../src/ninda/types
import ../src/ninda/manager
import ../src/ninda/coordination/rendezvous

suite "RendezvousEntry":
  test "toTuple and fromTuple roundtrip":
    let entry = RendezvousEntry(
      id: RendezvousId("123"),
      name: "test_rv",
      offererId: "producer",
      offerData: @[strVal("hello")],
      accepterId: "",
      acceptData: @[],
      createdAt: 1000,
      timeoutMs: 30000,
      status: rsWaitingForAccept
    )

    let t = entry.toTuple()
    check t.len == 10
    check t[0].strVal == "rendezvous"
    check t[2].strVal == "test_rv"

    let restored = fromTuple(t)
    check $restored.id == $entry.id
    check restored.name == entry.name
    check restored.offererId == entry.offererId
    check restored.status == entry.status

  test "rvPattern matches any rendezvous":
    let pattern = rvPattern()
    check pattern.len == 10
    check pattern[0].strVal == "rendezvous"
    check pattern[1].kind == tvkNil  # wildcard

  test "rvPattern matches specific name":
    let pattern = rvPattern("my_rv")
    check pattern[0].strVal == "rendezvous"
    check pattern[2].strVal == "my_rv"

suite "RendezvousManager Offer and Accept":
  var manager: SpaceManager
  var space: TupleSpace
  var rm: RendezvousManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_rendezvous")
    rm = newRendezvousManager(space)

  teardown:
    manager.shutdown()

  test "offer without accept times out":
    let result = rm.offer("rv_1", "producer", @[strVal("data")], timeoutMs = 100)
    check not result.success
    check result.timedOut

  test "accept without offer times out":
    let result = rm.accept("rv_2", "consumer", @[strVal("ack")], timeoutMs = 100)
    check not result.success
    check result.timedOut

  test "offer and accept exchange":
    proc testExchange() {.async.} =
      let offerData = @[strVal("hello")]
      let acceptData = @[strVal("world")]

      # Start offer
      let offerFut = rm.offerAsync("rv_3", "producer", offerData, timeoutMs = 5000)

      # Short delay then accept
      await sleepAsync(50)
      let acceptFut = rm.acceptAsync("rv_3", "consumer", acceptData, timeoutMs = 5000)

      let offerResult = await offerFut
      let acceptResult = await acceptFut

      check offerResult.success
      check offerResult.partnerId == "consumer"
      check offerResult.receivedData.len > 0
      check offerResult.receivedData[0].strVal == "world"

      check acceptResult.success
      check acceptResult.partnerId == "producer"
      check acceptResult.receivedData.len > 0
      check acceptResult.receivedData[0].strVal == "hello"

    waitFor testExchange()

  test "accept finds waiting offer":
    proc testAcceptFirst() {.async.} =
      # Producer offers
      let offerFut = rm.offerAsync("rv_4", "producer", @[intVal(42)], timeoutMs = 5000)

      # Wait for offer to be written
      await sleepAsync(100)

      # Consumer accepts
      let acceptResult = await rm.acceptAsync("rv_4", "consumer", @[intVal(100)], timeoutMs = 1000)
      check acceptResult.success
      check acceptResult.partnerId == "producer"
      check acceptResult.receivedData[0].intVal == 42

      # Offer should also succeed
      let offerResult = await offerFut
      check offerResult.success
      check offerResult.receivedData[0].intVal == 100

    waitFor testAcceptFirst()

suite "RendezvousManager Exchange":
  var manager: SpaceManager
  var space: TupleSpace
  var rm: RendezvousManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_exchange")
    rm = newRendezvousManager(space)

  teardown:
    manager.shutdown()

  test "exchange between two parties":
    proc testExchange() {.async.} =
      let partyAData = @[strVal("A")]
      let partyBData = @[strVal("B")]

      # Party A exchanges
      let futA = rm.exchangeAsync("exchange_1", "partyA", partyAData, timeoutMs = 5000)

      # Short delay then party B
      await sleepAsync(50)
      let futB = rm.exchangeAsync("exchange_1", "partyB", partyBData, timeoutMs = 5000)

      let resultA = await futA
      let resultB = await futB

      # One should get the other's data
      check resultA.success or resultB.success

    waitFor testExchange()

suite "RendezvousManager Cancel":
  var manager: SpaceManager
  var space: TupleSpace
  var rm: RendezvousManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_cancel")
    rm = newRendezvousManager(space)

  teardown:
    manager.shutdown()

  test "cancel pending rendezvous":
    proc testCancel() {.async.} =
      # Start offer in background
      let offerFut = rm.offerAsync("cancel_1", "producer", @[], timeoutMs = 5000)

      # Wait for offer to be written
      await sleepAsync(100)

      # Cancel it
      let cancelled = await rm.cancelAsync("cancel_1")
      check cancelled

      # Offer should fail
      let result = await offerFut
      check not result.success

    waitFor testCancel()

  test "cancel nonexistent rendezvous":
    let cancelled = rm.cancel("nonexistent")
    check not cancelled

suite "RendezvousManager Query":
  var manager: SpaceManager
  var space: TupleSpace
  var rm: RendezvousManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_query")
    rm = newRendezvousManager(space)

  teardown:
    manager.shutdown()

  test "getRendezvous":
    check rm.getRendezvous("nonexistent").isNone

    proc testGet() {.async.} =
      let fut = rm.offerAsync("query_1", "producer", @[], timeoutMs = 5000)
      await sleepAsync(50)

      let rv = rm.getRendezvous("query_1")
      check rv.isSome
      check rv.get().name == "query_1"
      check rv.get().offererId == "producer"

      # Cancel to clean up
      discard await rm.cancelAsync("query_1")
      discard await fut

    waitFor testGet()

  test "getPendingRendezvous":
    proc testPending() {.async.} =
      let fut1 = rm.offerAsync("pending_1", "p1", @[], timeoutMs = 5000)
      let fut2 = rm.offerAsync("pending_2", "p2", @[], timeoutMs = 5000)
      await sleepAsync(50)

      let pending = rm.getPendingRendezvous()
      check pending.len >= 2

      # Clean up
      discard await rm.cancelAsync("pending_1")
      discard await rm.cancelAsync("pending_2")
      discard await fut1
      discard await fut2

    waitFor testPending()

suite "RendezvousId":
  test "equality":
    let id1 = RendezvousId("100")
    let id2 = RendezvousId("100")
    let id3 = RendezvousId("200")

    check id1 == id2
    check not (id1 == id3)

  test "string representation":
    let id = RendezvousId("42")
    check $id == "RV-42"

suite "RendezvousResult":
  test "successful result":
    let result = RendezvousResult(
      success: true,
      partnerId: "partner",
      receivedData: @[strVal("data")],
      timedOut: false
    )
    check result.success
    check not result.timedOut
    check result.partnerId == "partner"

  test "timed out result":
    let result = RendezvousResult(
      success: false,
      partnerId: "",
      receivedData: @[],
      timedOut: true
    )
    check not result.success
    check result.timedOut
    check result.partnerId == ""
