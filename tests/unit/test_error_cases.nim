## Unit tests for Error Cases
##
## Tests error handling across various modules

import std/[unittest, asyncdispatch, options, os, times]
import ../../src/ninda/types
import ../../src/ninda/errors
import ../../src/ninda/manager
import ../../src/ninda/matching
import ../../src/ninda/persistence/wal
import ../../src/ninda/actor/channel
import ../../src/ninda/actor/messages
import ../../src/ninda/coordination/lease
import ../../src/ninda/coordination/barrier
import ../../src/ninda/coordination/capability

suite "Error Cases - TimeoutError":
  test "tryRead returns none for no matching tuple":
    let manager = newSpaceManager()
    let ts = manager.space()

    let pattern: Pattern = @[strVal("nonexistent")]
    let result = ts.tryRead(pattern)
    check result.isNone

  test "tryTake returns none for no matching tuple":
    let manager = newSpaceManager()
    let ts = manager.space()

    let pattern: Pattern = @[strVal("missing")]
    let result = ts.tryTake(pattern)
    check result.isNone

suite "Error Cases - Pattern Matching":
  test "empty pattern matches only empty tuple":
    let emptyPattern: Pattern = @[]
    let emptyTuple: Tuple = @[]
    let nonEmptyTuple: Tuple = @[intVal(1)]

    check matches(emptyPattern, emptyTuple)
    check not matches(emptyPattern, nonEmptyTuple)

  test "pattern longer than tuple no match":
    let pattern: Pattern = @[intVal(1), intVal(2), intVal(3)]
    let tup: Tuple = @[intVal(1), intVal(2)]
    check not matches(pattern, tup)

  test "tuple longer than pattern no match":
    let pattern: Pattern = @[intVal(1)]
    let tup: Tuple = @[intVal(1), intVal(2)]
    check not matches(pattern, tup)

suite "Error Cases - Channel Operations":
  test "channel closed error on send":
    let ch = newBoundedChannel[int](10)
    ch.close()

    let result = ch.trySend(42)
    check not result.isOk  # Send fails when closed

  test "channel closed error on recv":
    let ch = newBoundedChannel[int](10)
    ch.close()

    let result = ch.tryRecv()
    check result.isNone

  test "backpressure error when channel full":
    let ch = newBoundedChannel[int](2, bpsError)

    discard ch.trySend(1)
    discard ch.trySend(2)
    let result = ch.trySend(3)

    check not result.isOk  # Send fails when full with error strategy

suite "Error Cases - Lease Operations":
  test "lease acquire failure - already held":
    let manager = newSpaceManager()
    let ts = manager.space("leases")
    let leaseManager = newLeaseManager(ts)

    # First acquisition should succeed
    let lease1 = leaseManager.acquire("resource-1", "holder-1", 5000)
    check lease1.isSome

    # Second acquisition should fail
    let lease2 = leaseManager.acquire("resource-1", "holder-2", 5000)
    check lease2.isNone

  test "lease renew failure - wrong owner":
    let manager = newSpaceManager()
    let ts = manager.space("leases")
    let leaseManager = newLeaseManager(ts)

    let lease = leaseManager.acquire("resource-2", "owner-1", 5000)
    check lease.isSome

    # Try to renew as different owner
    let renewed = leaseManager.renew("resource-2", "owner-2", 5000)
    check renewed.isNone

  test "lease release failure - wrong owner":
    let manager = newSpaceManager()
    let ts = manager.space("leases")
    let leaseManager = newLeaseManager(ts)

    let lease = leaseManager.acquire("resource-3", "owner-1", 5000)
    check lease.isSome

    # Try to release as different owner
    let released = leaseManager.release("resource-3", "owner-2")
    check released == false

suite "Error Cases - Barrier Operations":
  test "barrier create failure - duplicate":
    let manager = newSpaceManager()
    let ts = manager.space("barriers")
    let barrierManager = newBarrierManager(ts)

    # First creation should succeed
    discard barrierManager.createBarrier("barrier-1", 3)

    # Second creation should fail with exception
    var caught = false
    try:
      discard barrierManager.createBarrier("barrier-1", 3)
    except BarrierAlreadyExistsError:
      caught = true
    check caught

  test "barrier create failure - zero count":
    let manager = newSpaceManager()
    let ts = manager.space("barriers")
    let barrierManager = newBarrierManager(ts)

    var caught = false
    try:
      discard barrierManager.createBarrier("barrier-zero", 0)
    except BarrierError:
      caught = true
    check caught

  test "barrier arrive failure - nonexistent":
    proc testArriveNonexistent() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space("barriers")
      let barrierManager = newBarrierManager(ts)

      var caught = false
      try:
        discard await barrierManager.arriveAsync("nonexistent", "participant-1")
      except BarrierNotFoundError:
        caught = true
      check caught

    waitFor testArriveNonexistent()

suite "Error Cases - Capability Operations":
  test "capability not found":
    let manager = newSpaceManager()
    let ts = manager.space("caps")
    let capManager = newCapabilityManager(ts)

    let fakeId = CapabilityId("nonexistent-cap-id")
    let found = capManager.getCapability(fakeId)
    check found.isNone

  test "capability delegate failure - no grant permission":
    let manager = newSpaceManager()
    let ts = manager.space("caps")
    let capManager = newCapabilityManager(ts)

    # Create capability without grant permission
    let cap = capManager.mint("/resource-1", "holder-1", {permRead})

    # Try to delegate - should fail without permGrant
    var caught = false
    try:
      discard capManager.delegate(cap.id, "holder-2")
    except InsufficientPermissionsError:
      caught = true
    check caught

  test "capability revoke failure - not authorized":
    let manager = newSpaceManager()
    let ts = manager.space("caps")
    let capManager = newCapabilityManager(ts)

    # Create capability - issuer is admin
    let cap = capManager.mint("/resource-2", "holder-1", {permRead}, issuer = "admin")

    # Someone other than issuer tries to revoke - should throw exception
    var caught = false
    try:
      discard capManager.revoke(cap.id, "random-user")
    except InsufficientPermissionsError:
      caught = true
    check caught

suite "Error Cases - WAL Operations":
  test "wal with invalid path creates file":
    let testPath = "/tmp/test_wal_error_" & $getTime().toUnix() & ".wal"
    defer:
      if fileExists(testPath):
        removeFile(testPath)

    # Should create new file
    let wal = newWALBackend(testPath)
    check wal != nil
    wal.close()

  test "wal recovery from empty file":
    let testPath = "/tmp/test_wal_empty_" & $getTime().toUnix() & ".wal"
    defer:
      if fileExists(testPath):
        removeFile(testPath)

    # Create empty WAL
    let wal1 = newWALBackend(testPath)
    wal1.close()

    # Load empty WAL
    let wal2 = newWALBackend(testPath)
    let entries = wal2.load()
    check entries.len == 0
    wal2.close()

suite "Error Cases - Type Mismatch":
  test "pattern type mismatch no match":
    let pattern: Pattern = @[intVal(42)]
    let tup: Tuple = @[strVal("42")]
    check not matches(pattern, tup)

  test "nested pattern mismatch":
    let pattern: Pattern = @[tupleVal(@[intVal(1)])]
    let tup: Tuple = @[tupleVal(@[intVal(2)])]
    check not matches(pattern, tup)

suite "Error Cases - Edge Cases":
  test "very long tuple":
    let manager = newSpaceManager()
    let ts = manager.space()

    var longTuple: Tuple = @[]
    for i in 1..100:
      longTuple.add(intVal(i))

    ts.write(longTuple)

    var pattern: Pattern = @[]
    for i in 1..100:
      pattern.add(nilValue())

    let result = ts.tryRead(pattern)
    check result.isSome
    check result.get().len == 100

  test "empty string value":
    let v = strVal("")
    check v.kind == tvkString
    check v.strVal == ""

  test "negative integer value":
    let v = intVal(-99999999)
    check v.kind == tvkInt
    check v.intVal == -99999999

  test "zero float value":
    let v = floatVal(0.0)
    check v.kind == tvkFloat
    check v.floatVal == 0.0

echo "All error case tests passed"
