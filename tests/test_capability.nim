## Tests for capability coordination module

import unittest
import std/[asyncdispatch, options, os, sets, strutils]
import ../src/ninda/types
import ../src/ninda/manager
import ../src/ninda/coordination/capability

suite "CapabilityEntry":
  test "toTuple and fromTuple roundtrip":
    let entry = CapabilityEntry(
      id: CapabilityId("abc123def456"),
      resource: "/data/users",
      permissions: {permRead, permWrite},
      holder: "user1",
      issuer: "admin",
      parentId: none(CapabilityId),
      createdAt: 1000,
      expiresAt: 61000,
      maxDelegations: 3,
      delegationCount: 0,
      status: csActive
    )

    let t = entry.toTuple()
    check t.len == 12
    check t[0].strVal == "capability"
    check t[2].strVal == "/data/users"

    let restored = fromTuple(t)
    check string(restored.id) == string(entry.id)
    check restored.resource == entry.resource
    check restored.holder == entry.holder
    check permRead in restored.permissions
    check permWrite in restored.permissions
    check restored.status == entry.status

  test "capPattern matches any capability":
    let pattern = capPattern()
    check pattern.len == 12
    check pattern[0].strVal == "capability"
    check pattern[1].kind == tvkNil

  test "capPattern matches specific resource":
    let pattern = capPattern("/data/users")
    check pattern[0].strVal == "capability"
    check pattern[2].strVal == "/data/users"

  test "capPattern matches specific holder":
    let pattern = capPattern("", "user1")
    check pattern[0].strVal == "capability"
    check pattern[4].strVal == "user1"

suite "CapabilityManager Mint":
  var manager: SpaceManager
  var space: TupleSpace
  var cm: CapabilityManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_capabilities")
    cm = newCapabilityManager(space)

  teardown:
    manager.shutdown()

  test "mint capability":
    let cap = cm.mint("/resource", "holder1", {permRead, permWrite})
    check cap.resource == "/resource"
    check cap.holder == "holder1"
    check permRead in cap.permissions
    check permWrite in cap.permissions
    check cap.status == csActive

  test "mint with custom TTL":
    let cap = cm.mint("/resource", "holder1", {permRead}, ttlMs = 120000)
    check cap.expiresAt > cap.createdAt

  test "mint with delegation limit":
    let cap = cm.mint("/resource", "holder1", {permRead, permGrant}, maxDelegations = 2)
    check cap.maxDelegations == 2

  test "getCapability":
    let cap = cm.mint("/resource", "holder1", {permRead})
    let retrieved = cm.getCapability(cap.id)
    check retrieved.isSome
    check retrieved.get().resource == cap.resource

  test "getCapability for nonexistent":
    let retrieved = cm.getCapability(CapabilityId("nonexistent"))
    check retrieved.isNone

suite "CapabilityManager Verify":
  var manager: SpaceManager
  var space: TupleSpace
  var cm: CapabilityManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_verify")
    cm = newCapabilityManager(space)

  teardown:
    manager.shutdown()

  test "verify valid capability":
    let cap = cm.mint("/resource", "holder1", {permRead, permWrite})
    check cm.verify(cap.id, "/resource", {permRead})
    check cm.verify(cap.id, "/resource", {permWrite})
    check cm.verify(cap.id, "/resource", {permRead, permWrite})

  test "verify fails for wrong resource":
    let cap = cm.mint("/resource1", "holder1", {permRead})
    check not cm.verify(cap.id, "/resource2", {permRead})

  test "verify fails for insufficient permissions":
    let cap = cm.mint("/resource", "holder1", {permRead})
    check not cm.verify(cap.id, "/resource", {permWrite})

  test "verify fails for expired capability":
    let cap = cm.mint("/resource", "holder1", {permRead}, ttlMs = 10)
    sleep(50)
    check not cm.verify(cap.id, "/resource", {permRead})

suite "CapabilityManager Delegate":
  var manager: SpaceManager
  var space: TupleSpace
  var cm: CapabilityManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_delegate")
    cm = newCapabilityManager(space)

  teardown:
    manager.shutdown()

  test "delegate capability":
    let parent = cm.mint("/resource", "holder1", {permRead, permWrite, permGrant})
    let childOpt = cm.delegate(parent.id, "holder2")

    check childOpt.isSome
    let child = childOpt.get()
    check child.holder == "holder2"
    check child.issuer == "holder1"
    check child.parentId.isSome
    check child.parentId.get() == parent.id

  test "delegate with reduced permissions":
    let parent = cm.mint("/resource", "holder1", {permRead, permWrite, permGrant})
    let childOpt = cm.delegate(parent.id, "holder2", {permRead})

    check childOpt.isSome
    let child = childOpt.get()
    check permRead in child.permissions
    check permWrite notin child.permissions

  test "delegate fails without grant permission":
    let parent = cm.mint("/resource", "holder1", {permRead, permWrite})

    expect InsufficientPermissionsError:
      discard cm.delegate(parent.id, "holder2")

  test "delegate respects limit":
    let parent = cm.mint("/resource", "holder1", {permRead, permGrant}, maxDelegations = 1)

    let child1 = cm.delegate(parent.id, "holder2")
    check child1.isSome

    expect DelegationLimitError:
      discard cm.delegate(parent.id, "holder3")

suite "CapabilityManager Revoke":
  var manager: SpaceManager
  var space: TupleSpace
  var cm: CapabilityManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_revoke")
    cm = newCapabilityManager(space)

  teardown:
    manager.shutdown()

  test "revoke by issuer":
    let cap = cm.mint("/resource", "holder1", {permRead}, issuer = "admin")
    check cm.verify(cap.id, "/resource", {permRead})

    let revoked = cm.revoke(cap.id, "admin")
    check revoked
    check cm.isRevoked(cap.id)
    check not cm.verify(cap.id, "/resource", {permRead})

  test "revoke by holder with revoke permission":
    let adminCap = cm.mint("/resource", "admin", {permRevoke}, issuer = "system")
    let userCap = cm.mint("/resource", "user", {permRead}, issuer = "admin")

    let revoked = cm.revoke(userCap.id, "admin")
    check revoked

  test "revoke fails without permission":
    let cap = cm.mint("/resource", "holder1", {permRead}, issuer = "admin")

    expect InsufficientPermissionsError:
      discard cm.revoke(cap.id, "attacker")

  test "revoked capability not found":
    let cap = cm.mint("/resource", "holder1", {permRead}, issuer = "admin")
    discard cm.revoke(cap.id, "admin")

    let retrieved = cm.getCapability(cap.id)
    check retrieved.isNone

suite "CapabilityManager Transfer":
  var manager: SpaceManager
  var space: TupleSpace
  var cm: CapabilityManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_transfer")
    cm = newCapabilityManager(space)

  teardown:
    manager.shutdown()

  test "transfer capability":
    let cap = cm.mint("/resource", "holder1", {permRead})

    let transferred = cm.transfer(cap.id, "holder1", "holder2")
    check transferred

    let retrieved = cm.getCapability(cap.id)
    check retrieved.isSome
    check retrieved.get().holder == "holder2"

  test "transfer fails for wrong holder":
    let cap = cm.mint("/resource", "holder1", {permRead})

    let transferred = cm.transfer(cap.id, "attacker", "holder2")
    check not transferred

suite "CapabilityManager Query":
  var manager: SpaceManager
  var space: TupleSpace
  var cm: CapabilityManager

  setup:
    manager = newSpaceManager()
    space = manager.space("test_query")
    cm = newCapabilityManager(space)

  teardown:
    manager.shutdown()

  test "getCapabilitiesForHolder":
    discard cm.mint("/resource1", "user1", {permRead})
    discard cm.mint("/resource2", "user1", {permWrite})
    discard cm.mint("/resource3", "user2", {permRead})

    let caps = cm.getCapabilitiesForHolder("user1")
    check caps.len == 2

  test "getCapabilitiesForResource":
    discard cm.mint("/resource", "user1", {permRead})
    discard cm.mint("/resource", "user2", {permWrite})
    discard cm.mint("/other", "user1", {permRead})

    let caps = cm.getCapabilitiesForResource("/resource")
    check caps.len == 2

suite "Permission":
  test "subset check":
    check {permRead}.isSubsetOf({permRead, permWrite})
    check not {permRead, permWrite}.isSubsetOf({permRead})

  test "intersection":
    let a = {permRead, permWrite}
    let b = {permWrite, permExecute}
    let c = a * b
    check permWrite in c
    check permRead notin c
    check permExecute notin c

suite "CapabilityId":
  test "equality":
    let id1 = CapabilityId("abc123")
    let id2 = CapabilityId("abc123")
    let id3 = CapabilityId("def456")

    check id1 == id2
    check not (id1 == id3)

  test "string representation":
    let id = CapabilityId("abc123def456")
    check ($id).startsWith("Cap-")

suite "CapabilityEntry Helpers":
  test "canGrant":
    let cap1 = CapabilityEntry(permissions: {permRead, permGrant})
    let cap2 = CapabilityEntry(permissions: {permRead})
    let cap3 = CapabilityEntry(permissions: {permAdmin})

    check cap1.canGrant
    check not cap2.canGrant
    check cap3.canGrant  # Admin implies grant

  test "canRevoke":
    let cap1 = CapabilityEntry(permissions: {permRead, permRevoke})
    let cap2 = CapabilityEntry(permissions: {permRead})
    let cap3 = CapabilityEntry(permissions: {permAdmin})

    check cap1.canRevoke
    check not cap2.canRevoke
    check cap3.canRevoke  # Admin implies revoke
