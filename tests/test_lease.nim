## Tests for lease coordination module

import unittest
import std/[asyncdispatch, options, os]
import ../src/ninda/types
import ../src/ninda/manager
import ../src/ninda/coordination/lease

suite "LeaseEntry":
  test "toTuple and fromTuple roundtrip":
    let entry = LeaseEntry(
      id: LeaseId(123),
      resource: "test_resource",
      owner: "process_1",
      ttlMs: 30000,
      acquiredAt: 1000,
      expiresAt: 31000,
      renewCount: 0,
      status: lsActive
    )

    let t = entry.toTuple()
    check t.len == 9
    check t[0].strVal == "lease"
    check t[1].strVal == "test_resource"
    check t[2].strVal == "process_1"

    let restored = fromTuple(t)
    check $restored.id == $entry.id
    check restored.resource == entry.resource
    check restored.owner == entry.owner
    check restored.ttlMs == entry.ttlMs
    check restored.status == entry.status

  test "leasePattern matches any lease":
    let pattern = leasePattern()
    check pattern.len == 9
    check pattern[0].strVal == "lease"
    check pattern[1].kind == tvkNil  # wildcard

  test "leasePattern matches specific resource":
    let pattern = leasePattern("my_resource")
    check pattern[0].strVal == "lease"
    check pattern[1].strVal == "my_resource"

suite "LeaseManager Basic Operations":
  var manager: SpaceManager
  var space: TupleSpace
  var lm: LeaseManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_leases")
    lm = newLeaseManager(space)

  teardown:
    manager.shutdown()

  test "acquire lease":
    let lease = lm.acquire("resource_1", "owner_1")
    check lease.isSome
    check lease.get().resource == "resource_1"
    check lease.get().owner == "owner_1"
    check lease.get().status == lsActive

  test "acquire same resource twice fails":
    let lease1 = lm.acquire("resource_2", "owner_1")
    check lease1.isSome

    # Second attempt should fail
    let lease2 = lm.acquire("resource_2", "owner_2")
    check lease2.isNone

  test "acquire different resources succeeds":
    let lease1 = lm.acquire("resource_a", "owner_1")
    let lease2 = lm.acquire("resource_b", "owner_1")
    check lease1.isSome
    check lease2.isSome

  test "isLeased":
    check not lm.isLeased("resource_3")
    discard lm.acquire("resource_3", "owner_1")
    check lm.isLeased("resource_3")

  test "getLease":
    check lm.getLease("resource_4").isNone

    discard lm.acquire("resource_4", "owner_1")
    let lease = lm.getLease("resource_4")
    check lease.isSome
    check lease.get().resource == "resource_4"

suite "LeaseManager Renew":
  var manager: SpaceManager
  var space: TupleSpace
  var lm: LeaseManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_renew")
    lm = newLeaseManager(space)

  teardown:
    manager.shutdown()

  test "renew lease":
    let original = lm.acquire("renew_1", "owner_1", ttlMs = 5000)
    check original.isSome

    # Wait a bit to ensure time difference
    sleep(10)

    let renewed = lm.renew("renew_1", "owner_1")
    check renewed.isSome
    check renewed.get().renewCount == 1
    check renewed.get().expiresAt >= original.get().expiresAt
    check renewed.get().isValid

  test "renew with different TTL":
    discard lm.acquire("renew_2", "owner_1", ttlMs = 5000)

    let renewed = lm.renew("renew_2", "owner_1", ttlMs = 60000)
    check renewed.isSome
    check renewed.get().ttlMs == 60000

  test "renew by non-owner fails":
    discard lm.acquire("renew_3", "owner_1")

    let renewed = lm.renew("renew_3", "owner_2")
    check renewed.isNone

  test "renew non-existent lease fails":
    let renewed = lm.renew("nonexistent", "owner_1")
    check renewed.isNone

suite "LeaseManager Release and Complete":
  var manager: SpaceManager
  var space: TupleSpace
  var lm: LeaseManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_release")
    lm = newLeaseManager(space)

  teardown:
    manager.shutdown()

  test "release lease":
    discard lm.acquire("release_1", "owner_1")
    check lm.isLeased("release_1")

    let released = lm.release("release_1", "owner_1")
    check released
    check not lm.isLeased("release_1")

  test "release by non-owner fails":
    discard lm.acquire("release_2", "owner_1")

    let released = lm.release("release_2", "owner_2")
    check not released
    check lm.isLeased("release_2")

  test "complete lease":
    discard lm.acquire("complete_1", "owner_1")

    let completed = lm.complete("complete_1", "owner_1")
    check completed
    check lm.isCompleted("complete_1")
    check not lm.isLeased("complete_1")

  test "complete by non-owner fails":
    discard lm.acquire("complete_2", "owner_1")

    let completed = lm.complete("complete_2", "owner_2")
    check not completed
    check lm.isLeased("complete_2")

  test "resource can be re-acquired after release":
    discard lm.acquire("reacquire_1", "owner_1")
    discard lm.release("reacquire_1", "owner_1")

    let lease = lm.acquire("reacquire_1", "owner_2")
    check lease.isSome
    check lease.get().owner == "owner_2"

suite "LeaseManager Expiration":
  var manager: SpaceManager
  var space: TupleSpace
  var lm: LeaseManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_expiration")
    lm = newLeaseManager(space, checkIntervalMs = 100)

  teardown:
    lm.stopExpirationChecker()
    manager.shutdown()

  test "isExpired for new lease":
    let lease = lm.acquire("expire_1", "owner_1", ttlMs = 60000)
    check lease.isSome
    check not lease.get().isExpired

  test "isValid for new lease":
    let lease = lm.acquire("valid_1", "owner_1", ttlMs = 60000)
    check lease.isSome
    check lease.get().isValid

  test "expired lease allows reacquisition":
    # Create lease with very short TTL
    discard lm.acquire("short_1", "owner_1", ttlMs = 10)

    # Wait for expiration
    sleep(50)

    # Should be able to acquire now
    let lease = lm.acquire("short_1", "owner_2")
    check lease.isSome
    check lease.get().owner == "owner_2"

  test "getActiveLeases":
    discard lm.acquire("active_1", "owner_1")
    discard lm.acquire("active_2", "owner_2")

    let active = lm.getActiveLeases()
    check active.len >= 2

  test "cleanupExpired":
    # Create expired lease
    discard lm.acquire("cleanup_1", "owner_1", ttlMs = 10)
    sleep(50)

    let cleaned = lm.cleanupExpired()
    check cleaned >= 1

suite "LeaseId":
  test "equality":
    let id1 = LeaseId(100)
    let id2 = LeaseId(100)
    let id3 = LeaseId(200)

    check id1 == id2
    check id1 != id3

  test "string representation":
    let id = LeaseId(42)
    check $id == "Lease-42"
