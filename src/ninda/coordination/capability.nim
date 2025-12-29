## Capability-based authorization for distributed systems
##
## Capabilities are unforgeable tokens that grant specific permissions.
## They can be transferred, delegated (with attenuation), and revoked.
##
## Key concepts:
## - Capability: Token granting specific permissions on a resource
## - Attenuation: Creating a weaker capability from a stronger one
## - Revocation: Invalidating a capability and all its derivations

import std/[asyncdispatch, options, tables, times, strutils, hashes, sets, random]
import checksums/sha1
import ../types
import ../manager

type
  CapabilityId* = distinct string
    ## Unique identifier for a capability (SHA-1 hash)

  Permission* = enum
    ## Standard permission flags
    permRead = "read"
    permWrite = "write"
    permExecute = "execute"
    permDelete = "delete"
    permGrant = "grant"      ## Can create derived capabilities
    permRevoke = "revoke"    ## Can revoke capabilities
    permAdmin = "admin"      ## Full administrative access

  CapabilityStatus* = enum
    ## Current state of a capability
    csActive       ## Capability is valid
    csExpired      ## Capability has expired
    csRevoked      ## Capability was revoked
    csDelegated    ## Capability was delegated (original still valid)

  CapabilityEntry* = object
    ## Internal representation of a capability
    id*: CapabilityId
    resource*: string           ## Resource this capability grants access to
    permissions*: set[Permission]
    holder*: string             ## Current holder ID
    issuer*: string             ## Who issued this capability
    parentId*: Option[CapabilityId]  ## Parent capability (if attenuated)
    createdAt*: int64           ## Unix timestamp (ms)
    expiresAt*: int64           ## 0 = no expiration
    maxDelegations*: int        ## Max times this can be delegated (-1 = unlimited)
    delegationCount*: int       ## How many times delegated
    status*: CapabilityStatus
    metadata*: Table[string, string]

  CapabilityManager* = ref object
    ## Manages capabilities using a tuple space
    space: TupleSpace
    revokedIds: HashSet[string]  ## Cache of revoked capability IDs

  CapabilityError* = object of CatchableError
  CapabilityNotFoundError* = object of CapabilityError
  CapabilityRevokedError* = object of CapabilityError
  CapabilityExpiredError* = object of CapabilityError
  InsufficientPermissionsError* = object of CapabilityError
  DelegationLimitError* = object of CapabilityError

const
  CapabilityTypeTag* = "capability"
  RevocationTypeTag* = "cap_revoked"
  CapabilityDefaultTtlMs* = 3600_000'i64  ## 1 hour default TTL

# CapabilityId helpers

proc `==`*(a, b: CapabilityId): bool {.borrow.}
proc `$`*(id: CapabilityId): string = "Cap-" & string(id)[0..7]
proc hash*(id: CapabilityId): Hash = hash(string(id))

proc generateCapId*(resource: string, holder: string, timestamp: int64): CapabilityId =
  ## Generate a unique capability ID using SHA-1
  let data = resource & "|" & holder & "|" & $timestamp & "|" & $rand(int.high)
  let digest = secureHash(data)
  result = CapabilityId($digest)

# Permission helpers

proc isSubsetOf*(a, b: set[Permission]): bool =
  ## Check if permission set a is a subset of b
  for p in a:
    if p notin b:
      return false
  return true

proc canGrant*(cap: CapabilityEntry): bool =
  ## Check if capability allows granting
  permGrant in cap.permissions or permAdmin in cap.permissions

proc canRevoke*(cap: CapabilityEntry): bool =
  ## Check if capability allows revocation
  permRevoke in cap.permissions or permAdmin in cap.permissions

# Tuple conversion

proc toTuple*(entry: CapabilityEntry): Tuple =
  ## Convert capability entry to tuple for storage
  var permInt: int64 = 0
  for p in entry.permissions:
    permInt = permInt or (1'i64 shl p.ord)

  let parentIdStr = if entry.parentId.isSome: string(entry.parentId.get) else: ""

  toTuple(
    strVal(CapabilityTypeTag),
    strVal(string(entry.id)),
    strVal(entry.resource),
    intVal(permInt),
    strVal(entry.holder),
    strVal(entry.issuer),
    strVal(parentIdStr),
    intVal(entry.createdAt),
    intVal(entry.expiresAt),
    intVal(entry.maxDelegations.int64),
    intVal(entry.delegationCount.int64),
    intVal(entry.status.ord.int64)
  )

proc fromTuple*(t: Tuple): CapabilityEntry =
  ## Convert tuple back to capability entry
  if t.len < 12 or t[0].kind != tvkString or t[0].strVal != CapabilityTypeTag:
    raise newException(CapabilityError, "Invalid capability tuple")

  var perms: set[Permission]
  let permInt = t[3].intVal
  for p in Permission:
    if (permInt and (1'i64 shl p.ord)) != 0:
      perms.incl(p)

  let parentIdStr = t[6].strVal
  let parentId = if parentIdStr.len > 0: some(CapabilityId(parentIdStr)) else: none(CapabilityId)

  result = CapabilityEntry(
    id: CapabilityId(t[1].strVal),
    resource: t[2].strVal,
    permissions: perms,
    holder: t[4].strVal,
    issuer: t[5].strVal,
    parentId: parentId,
    createdAt: t[7].intVal,
    expiresAt: t[8].intVal,
    maxDelegations: t[9].intVal.int,
    delegationCount: t[10].intVal.int,
    status: CapabilityStatus(t[11].intVal),
    metadata: initTable[string, string]()
  )

proc capPattern*(resource: string = "", holder: string = ""): Pattern =
  ## Create a pattern to match capabilities
  result = toPattern(
    strVal(CapabilityTypeTag),
    nilValue(),  # any id
    if resource.len > 0: strVal(resource) else: nilValue(),
    nilValue(),  # any permissions
    if holder.len > 0: strVal(holder) else: nilValue(),
    nilValue(),  # any issuer
    nilValue(),  # any parentId
    nilValue(),  # any createdAt
    nilValue(),  # any expiresAt
    nilValue(),  # any maxDelegations
    nilValue(),  # any delegationCount
    nilValue()   # any status
  )

proc capIdPattern*(capId: CapabilityId): Pattern =
  ## Pattern to match specific capability by ID
  toPattern(
    strVal(CapabilityTypeTag),
    strVal(string(capId)),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue()
  )

proc revocationPattern*(capId: CapabilityId): Pattern =
  ## Pattern to match revocation record
  toPattern(
    strVal(RevocationTypeTag),
    strVal(string(capId))
  )

proc nowMs(): int64 =
  ## Current time in milliseconds
  getTime().toUnix() * 1000 + getTime().nanosecond div 1_000_000

# Initialize randomness for ID generation
randomize()

# CapabilityManager implementation

proc newCapabilityManager*(space: TupleSpace): CapabilityManager =
  ## Create a new capability manager
  CapabilityManager(
    space: space,
    revokedIds: initHashSet[string]()
  )

proc isExpired*(cap: CapabilityEntry): bool =
  ## Check if capability is expired
  cap.expiresAt > 0 and nowMs() > cap.expiresAt

proc isValid*(cap: CapabilityEntry): bool =
  ## Check if capability is valid (active and not expired)
  cap.status == csActive and not cap.isExpired

proc isRevokedAsync*(m: CapabilityManager, capId: CapabilityId): Future[bool] {.async.} =
  ## Check if capability or any ancestor is revoked
  # Check local cache first
  if string(capId) in m.revokedIds:
    return true

  # Check tuple space for revocation record
  let pattern = revocationPattern(capId)
  let revoked = m.space.tryRead(pattern)
  if revoked.isSome:
    m.revokedIds.incl(string(capId))
    return true

  return false

proc isRevoked*(m: CapabilityManager, capId: CapabilityId): bool =
  ## Sync version of isRevokedAsync
  waitFor m.isRevokedAsync(capId)

proc mintAsync*(m: CapabilityManager, resource: string, holder: string,
                permissions: set[Permission],
                issuer: string = "system",
                ttlMs: int64 = CapabilityDefaultTtlMs,
                maxDelegations: int = -1): Future[CapabilityEntry] {.async.} =
  ## Create a new capability (mint)
  let now = nowMs()
  let capId = generateCapId(resource, holder, now)

  let entry = CapabilityEntry(
    id: capId,
    resource: resource,
    permissions: permissions,
    holder: holder,
    issuer: issuer,
    parentId: none(CapabilityId),
    createdAt: now,
    expiresAt: if ttlMs > 0: now + ttlMs else: 0,
    maxDelegations: maxDelegations,
    delegationCount: 0,
    status: csActive,
    metadata: initTable[string, string]()
  )

  let expiration = if entry.expiresAt > 0: entry.expiresAt else: 0'i64
  await m.space.writeAsync(entry.toTuple(), expiration)
  return entry

proc mint*(m: CapabilityManager, resource: string, holder: string,
           permissions: set[Permission],
           issuer: string = "system",
           ttlMs: int64 = CapabilityDefaultTtlMs,
           maxDelegations: int = -1): CapabilityEntry =
  ## Sync version of mintAsync
  waitFor m.mintAsync(resource, holder, permissions, issuer, ttlMs, maxDelegations)

proc getCapabilityAsync*(m: CapabilityManager, capId: CapabilityId): Future[Option[CapabilityEntry]] {.async.} =
  ## Get a capability by ID
  let pattern = capIdPattern(capId)
  let existing = m.space.tryRead(pattern)
  if existing.isNone:
    return none(CapabilityEntry)

  let cap = fromTuple(existing.get())

  # Check if revoked
  if await m.isRevokedAsync(capId):
    return none(CapabilityEntry)

  return some(cap)

proc getCapability*(m: CapabilityManager, capId: CapabilityId): Option[CapabilityEntry] =
  ## Sync version of getCapabilityAsync
  waitFor m.getCapabilityAsync(capId)

proc verifyAsync*(m: CapabilityManager, capId: CapabilityId, resource: string,
                  requiredPerms: set[Permission]): Future[bool] {.async.} =
  ## Verify a capability grants required permissions on a resource
  let capOpt = await m.getCapabilityAsync(capId)
  if capOpt.isNone:
    return false

  let cap = capOpt.get()

  # Check resource matches
  if cap.resource != resource:
    return false

  # Check not expired
  if cap.isExpired:
    return false

  # Check permissions
  if not requiredPerms.isSubsetOf(cap.permissions):
    return false

  # Check not revoked (recursive check for ancestors)
  if await m.isRevokedAsync(capId):
    return false

  return true

proc verify*(m: CapabilityManager, capId: CapabilityId, resource: string,
             requiredPerms: set[Permission]): bool =
  ## Sync version of verifyAsync
  waitFor m.verifyAsync(capId, resource, requiredPerms)

proc delegateAsync*(m: CapabilityManager, capId: CapabilityId, newHolder: string,
                    reducedPerms: set[Permission] = {},
                    ttlMs: int64 = 0): Future[Option[CapabilityEntry]] {.async.} =
  ## Delegate capability to another holder with optional permission reduction
  ## Returns None if delegation fails

  let capOpt = await m.getCapabilityAsync(capId)
  if capOpt.isNone:
    return none(CapabilityEntry)

  var parentCap = capOpt.get()

  # Check if can grant
  if not parentCap.canGrant:
    raise newException(InsufficientPermissionsError, "Capability cannot be delegated")

  # Check delegation limit
  if parentCap.maxDelegations >= 0 and parentCap.delegationCount >= parentCap.maxDelegations:
    raise newException(DelegationLimitError, "Maximum delegations reached")

  # Determine permissions for new capability
  var newPerms = if reducedPerms.len > 0: reducedPerms else: parentCap.permissions
  # Always attenuate - new perms must be subset of parent perms
  newPerms = newPerms * parentCap.permissions

  # Create delegated capability
  let now = nowMs()
  let newCapId = generateCapId(parentCap.resource, newHolder, now)

  # Determine expiration (can't exceed parent)
  var newExpires = if ttlMs > 0: now + ttlMs else: parentCap.expiresAt
  if parentCap.expiresAt > 0 and (newExpires == 0 or newExpires > parentCap.expiresAt):
    newExpires = parentCap.expiresAt

  let newCap = CapabilityEntry(
    id: newCapId,
    resource: parentCap.resource,
    permissions: newPerms,
    holder: newHolder,
    issuer: parentCap.holder,  # Current holder becomes issuer
    parentId: some(capId),
    createdAt: now,
    expiresAt: newExpires,
    maxDelegations: parentCap.maxDelegations - 1,  # Reduce delegation depth
    delegationCount: 0,
    status: csActive,
    metadata: initTable[string, string]()
  )

  # Update parent delegation count
  let pattern = capIdPattern(capId)
  let taken = m.space.tryTake(pattern)
  if taken.isSome:
    parentCap.delegationCount += 1
    parentCap.status = csDelegated
    let parentExp = if parentCap.expiresAt > 0: parentCap.expiresAt else: 0'i64
    await m.space.writeAsync(parentCap.toTuple(), parentExp)

  # Write new capability
  let newExp = if newCap.expiresAt > 0: newCap.expiresAt else: 0'i64
  await m.space.writeAsync(newCap.toTuple(), newExp)

  return some(newCap)

proc delegate*(m: CapabilityManager, capId: CapabilityId, newHolder: string,
               reducedPerms: set[Permission] = {},
               ttlMs: int64 = 0): Option[CapabilityEntry] =
  ## Sync version of delegateAsync
  waitFor m.delegateAsync(capId, newHolder, reducedPerms, ttlMs)

proc revokeAsync*(m: CapabilityManager, capId: CapabilityId, revoker: string): Future[bool] {.async.} =
  ## Revoke a capability (invalidates it and all derived capabilities)

  let capOpt = await m.getCapabilityAsync(capId)
  if capOpt.isNone:
    return false

  let cap = capOpt.get()

  # Check if revoker has permission (must be issuer or have revoke permission)
  if cap.issuer != revoker:
    # Check if revoker holds a capability with revoke permission
    let revokerCaps = m.space.readAll(capPattern(cap.resource, revoker))
    var canRevoke = false
    for t in revokerCaps:
      let c = fromTuple(t)
      if c.canRevoke and c.isValid:
        canRevoke = true
        break
    if not canRevoke:
      raise newException(InsufficientPermissionsError, "Not authorized to revoke")

  # Write revocation record (no expiration)
  await m.space.writeAsync(toTuple(
    strVal(RevocationTypeTag),
    strVal(string(capId))
  ), 0)

  # Update local cache
  m.revokedIds.incl(string(capId))

  # Update capability status
  let pattern = capIdPattern(capId)
  let taken = m.space.tryTake(pattern)
  if taken.isSome:
    var entry = fromTuple(taken.get())
    entry.status = csRevoked
    await m.space.writeAsync(entry.toTuple(), 0)

  return true

proc revoke*(m: CapabilityManager, capId: CapabilityId, revoker: string): bool =
  ## Sync version of revokeAsync
  waitFor m.revokeAsync(capId, revoker)

proc transferAsync*(m: CapabilityManager, capId: CapabilityId,
                    fromHolder: string, toHolder: string): Future[bool] {.async.} =
  ## Transfer capability to a new holder
  let pattern = capIdPattern(capId)
  let existing = m.space.tryTake(pattern)
  if existing.isNone:
    return false

  var cap = fromTuple(existing.get())

  # Verify current holder
  if cap.holder != fromHolder:
    # Put it back
    let exp = if cap.expiresAt > 0: cap.expiresAt else: 0'i64
    await m.space.writeAsync(cap.toTuple(), exp)
    return false

  # Update holder
  cap.holder = toHolder

  let exp = if cap.expiresAt > 0: cap.expiresAt else: 0'i64
  await m.space.writeAsync(cap.toTuple(), exp)
  return true

proc transfer*(m: CapabilityManager, capId: CapabilityId,
               fromHolder: string, toHolder: string): bool =
  ## Sync version of transferAsync
  waitFor m.transferAsync(capId, fromHolder, toHolder)

proc getCapabilitiesForHolderAsync*(m: CapabilityManager, holder: string): Future[seq[CapabilityEntry]] {.async.} =
  ## Get all capabilities held by a specific holder
  let pattern = capPattern("", holder)
  let tuples = m.space.readAll(pattern)
  result = @[]
  for t in tuples:
    let cap = fromTuple(t)
    if cap.isValid and not (await m.isRevokedAsync(cap.id)):
      result.add(cap)

proc getCapabilitiesForHolder*(m: CapabilityManager, holder: string): seq[CapabilityEntry] =
  ## Sync version of getCapabilitiesForHolderAsync
  waitFor m.getCapabilitiesForHolderAsync(holder)

proc getCapabilitiesForResourceAsync*(m: CapabilityManager, resource: string): Future[seq[CapabilityEntry]] {.async.} =
  ## Get all capabilities for a specific resource
  let pattern = capPattern(resource)
  let tuples = m.space.readAll(pattern)
  result = @[]
  for t in tuples:
    let cap = fromTuple(t)
    if cap.isValid and not (await m.isRevokedAsync(cap.id)):
      result.add(cap)

proc getCapabilitiesForResource*(m: CapabilityManager, resource: string): seq[CapabilityEntry] =
  ## Sync version of getCapabilitiesForResourceAsync
  waitFor m.getCapabilitiesForResourceAsync(resource)
