## Lease-based coordination for distributed systems
##
## Provides time-bounded ownership of resources using tuple spaces.
## Leases prevent distributed deadlocks by automatically expiring.
##
## Key concepts:
## - Lease: Time-bounded claim on a named resource
## - Owner: Process that acquired the lease (identified by string)
## - TTL: Time-to-live in milliseconds before automatic expiration

import std/[asyncdispatch, options, tables, times, hashes, strutils]
import ../types
import ../manager

type
  LeaseId* = distinct uint64
    ## Unique identifier for a lease

  LeaseStatus* = enum
    ## Current state of a lease
    lsActive      ## Lease is currently held
    lsExpired     ## Lease expired due to timeout
    lsReleased    ## Lease was explicitly released
    lsCompleted   ## Lease was completed successfully

  LeaseEntry* = object
    ## Internal representation of a lease
    id*: LeaseId
    resource*: string        ## Name of the leased resource
    owner*: string           ## Identifier of the lease holder
    ttlMs*: int64            ## Time-to-live in milliseconds
    acquiredAt*: int64       ## Unix timestamp (ms) when acquired
    expiresAt*: int64        ## Unix timestamp (ms) of expiration
    renewCount*: int         ## Number of times renewed
    status*: LeaseStatus     ## Current lease status
    metadata*: Table[string, string]

  LeaseManager* = ref object
    ## Manages leases using a tuple space
    space: TupleSpace
    leaseCounter: uint64
    checkIntervalMs: int64   ## How often to check for expired leases
    checkerRunning: bool

  LeaseError* = object of CatchableError
  LeaseNotFoundError* = object of LeaseError
  LeaseExpiredError* = object of LeaseError
  LeaseConflictError* = object of LeaseError

const
  LeaseTypeTag* = "lease"
  LeaseDefaultTtlMs* = 30_000'i64  ## 30 seconds default TTL

# LeaseId helpers

proc `==`*(a, b: LeaseId): bool {.borrow.}
proc `$`*(id: LeaseId): string = "Lease-" & $uint64(id)
proc hash*(id: LeaseId): Hash = hash(uint64(id))

# Tuple conversion

proc toTuple*(entry: LeaseEntry): Tuple =
  ## Convert lease entry to tuple for storage
  toTuple(
    strVal(LeaseTypeTag),
    strVal(entry.resource),
    strVal(entry.owner),
    intVal(int64(uint64(entry.id))),
    intVal(entry.ttlMs),
    intVal(entry.acquiredAt),
    intVal(entry.expiresAt),
    intVal(entry.renewCount.int64),
    intVal(entry.status.ord.int64)
  )

proc fromTuple*(t: Tuple): LeaseEntry =
  ## Convert tuple back to lease entry
  if t.len < 9 or t[0].kind != tvkString or t[0].strVal != LeaseTypeTag:
    raise newException(LeaseError, "Invalid lease tuple")

  result = LeaseEntry(
    resource: t[1].strVal,
    owner: t[2].strVal,
    id: LeaseId(uint64(t[3].intVal)),
    ttlMs: t[4].intVal,
    acquiredAt: t[5].intVal,
    expiresAt: t[6].intVal,
    renewCount: t[7].intVal.int,
    status: LeaseStatus(t[8].intVal),
    metadata: initTable[string, string]()
  )

proc leasePattern*(resource: string = ""): Pattern =
  ## Create a pattern to match leases
  if resource.len == 0:
    # Match all leases
    toPattern(
      strVal(LeaseTypeTag),
      nilValue(),  # any resource
      nilValue(),  # any owner
      nilValue(),  # any id
      nilValue(),  # any ttl
      nilValue(),  # any acquiredAt
      nilValue(),  # any expiresAt
      nilValue(),  # any renewCount
      nilValue()   # any status
    )
  else:
    # Match specific resource
    toPattern(
      strVal(LeaseTypeTag),
      strVal(resource),
      nilValue(),  # any owner
      nilValue(),  # any id
      nilValue(),  # any ttl
      nilValue(),  # any acquiredAt
      nilValue(),  # any expiresAt
      nilValue(),  # any renewCount
      nilValue()   # any status
    )

proc activeLeasePattern*(resource: string): Pattern =
  ## Pattern to match active leases for a resource
  toPattern(
    strVal(LeaseTypeTag),
    strVal(resource),
    nilValue(),  # any owner
    nilValue(),  # any id
    nilValue(),  # any ttl
    nilValue(),  # any acquiredAt
    nilValue(),  # any expiresAt
    nilValue(),  # any renewCount
    intVal(lsActive.ord.int64)  # only active status
  )

# LeaseManager implementation

proc newLeaseManager*(space: TupleSpace, checkIntervalMs: int64 = 5000): LeaseManager =
  ## Create a new lease manager
  LeaseManager(
    space: space,
    leaseCounter: 0,
    checkIntervalMs: checkIntervalMs,
    checkerRunning: false
  )

proc generateId(m: LeaseManager): LeaseId =
  ## Generate a unique lease ID
  inc m.leaseCounter
  result = LeaseId(m.leaseCounter)

proc nowMs(): int64 =
  ## Current time in milliseconds
  getTime().toUnix() * 1000 + getTime().nanosecond div 1_000_000

proc isExpired*(entry: LeaseEntry): bool =
  ## Check if a lease is expired
  entry.status == lsActive and nowMs() > entry.expiresAt

proc isValid*(entry: LeaseEntry): bool =
  ## Check if a lease is valid (active and not expired)
  entry.status == lsActive and nowMs() <= entry.expiresAt

# Core operations

proc acquireAsync*(m: LeaseManager, resource: string, owner: string,
                   ttlMs: int64 = LeaseDefaultTtlMs): Future[Option[LeaseEntry]] {.async.} =
  ## Attempt to acquire a lease on a resource
  ## Returns None if resource is already leased

  # Check for existing active lease
  let existing = m.space.tryRead(activeLeasePattern(resource))
  if existing.isSome:
    let entry = fromTuple(existing.get())
    if entry.isValid:
      # Resource is already leased
      return none(LeaseEntry)
    else:
      # Existing lease is expired, remove it
      discard m.space.tryTake(activeLeasePattern(resource))

  # Create new lease
  let now = nowMs()
  let entry = LeaseEntry(
    id: m.generateId(),
    resource: resource,
    owner: owner,
    ttlMs: ttlMs,
    acquiredAt: now,
    expiresAt: now + ttlMs,
    renewCount: 0,
    status: lsActive,
    metadata: initTable[string, string]()
  )

  # Write to space with TTL-based expiration
  await m.space.writeAsync(entry.toTuple(), entry.expiresAt)
  return some(entry)

proc acquire*(m: LeaseManager, resource: string, owner: string,
              ttlMs: int64 = LeaseDefaultTtlMs): Option[LeaseEntry] =
  ## Sync version of acquireAsync
  waitFor m.acquireAsync(resource, owner, ttlMs)

proc renewAsync*(m: LeaseManager, resource: string, owner: string,
                 ttlMs: int64 = 0): Future[Option[LeaseEntry]] {.async.} =
  ## Renew an existing lease
  ## If ttlMs is 0, uses the original TTL
  ## Returns None if lease not found or not owned by caller

  let existing = m.space.tryTake(activeLeasePattern(resource))
  if existing.isNone:
    return none(LeaseEntry)

  var entry = fromTuple(existing.get())

  # Verify ownership
  if entry.owner != owner:
    # Put it back - not our lease
    await m.space.writeAsync(entry.toTuple(), entry.expiresAt)
    return none(LeaseEntry)

  # Check if expired
  if entry.isExpired:
    # Don't put back - it's expired
    return none(LeaseEntry)

  # Renew the lease
  let now = nowMs()
  let newTtl = if ttlMs > 0: ttlMs else: entry.ttlMs
  entry.expiresAt = now + newTtl
  entry.ttlMs = newTtl
  inc entry.renewCount

  await m.space.writeAsync(entry.toTuple(), entry.expiresAt)
  return some(entry)

proc renew*(m: LeaseManager, resource: string, owner: string,
            ttlMs: int64 = 0): Option[LeaseEntry] =
  ## Sync version of renewAsync
  waitFor m.renewAsync(resource, owner, ttlMs)

proc releaseAsync*(m: LeaseManager, resource: string, owner: string): Future[bool] {.async.} =
  ## Release a lease (give up ownership without completing work)
  ## Returns true if successfully released

  let existing = m.space.tryTake(activeLeasePattern(resource))
  if existing.isNone:
    return false

  var entry = fromTuple(existing.get())

  # Verify ownership
  if entry.owner != owner:
    # Put it back - not our lease
    await m.space.writeAsync(entry.toTuple(), entry.expiresAt)
    return false

  # Mark as released (don't write back - effectively removes it)
  entry.status = lsReleased
  # Optionally write with released status for audit trail
  # await m.space.writeAsync(entry.toTuple(), 0)
  return true

proc release*(m: LeaseManager, resource: string, owner: string): bool =
  ## Sync version of releaseAsync
  waitFor m.releaseAsync(resource, owner)

proc completeAsync*(m: LeaseManager, resource: string, owner: string): Future[bool] {.async.} =
  ## Mark a lease as completed (work done successfully)
  ## Returns true if successfully completed

  let existing = m.space.tryTake(activeLeasePattern(resource))
  if existing.isNone:
    return false

  var entry = fromTuple(existing.get())

  # Verify ownership
  if entry.owner != owner:
    # Put it back - not our lease
    await m.space.writeAsync(entry.toTuple(), entry.expiresAt)
    return false

  # Mark as completed - write with no expiration for record keeping
  entry.status = lsCompleted
  await m.space.writeAsync(entry.toTuple(), 0)
  return true

proc complete*(m: LeaseManager, resource: string, owner: string): bool =
  ## Sync version of completeAsync
  waitFor m.completeAsync(resource, owner)

# Query operations

proc getLeaseAsync*(m: LeaseManager, resource: string): Future[Option[LeaseEntry]] {.async.} =
  ## Get the current lease for a resource (if any)
  let existing = m.space.tryRead(leasePattern(resource))
  if existing.isNone:
    return none(LeaseEntry)
  return some(fromTuple(existing.get()))

proc getLease*(m: LeaseManager, resource: string): Option[LeaseEntry] =
  ## Sync version of getLeaseAsync
  waitFor m.getLeaseAsync(resource)

proc isLeasedAsync*(m: LeaseManager, resource: string): Future[bool] {.async.} =
  ## Check if a resource is currently leased
  let lease = await m.getLeaseAsync(resource)
  if lease.isNone:
    return false
  return lease.get().isValid

proc isLeased*(m: LeaseManager, resource: string): bool =
  ## Sync version of isLeasedAsync
  waitFor m.isLeasedAsync(resource)

proc isCompletedAsync*(m: LeaseManager, resource: string): Future[bool] {.async.} =
  ## Check if a resource lease was completed
  let pattern = toPattern(
    strVal(LeaseTypeTag),
    strVal(resource),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    intVal(lsCompleted.ord.int64)
  )
  let existing = m.space.tryRead(pattern)
  return existing.isSome

proc isCompleted*(m: LeaseManager, resource: string): bool =
  ## Sync version of isCompletedAsync
  waitFor m.isCompletedAsync(resource)

proc getActiveLeasesAsync*(m: LeaseManager): Future[seq[LeaseEntry]] {.async.} =
  ## Get all active leases
  let pattern = toPattern(
    strVal(LeaseTypeTag),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    intVal(lsActive.ord.int64)
  )
  let tuples = m.space.readAll(pattern)
  result = @[]
  for t in tuples:
    let entry = fromTuple(t)
    if entry.isValid:
      result.add(entry)

proc getActiveLeases*(m: LeaseManager): seq[LeaseEntry] =
  ## Sync version of getActiveLeasesAsync
  waitFor m.getActiveLeasesAsync()

proc getExpiredLeasesAsync*(m: LeaseManager): Future[seq[LeaseEntry]] {.async.} =
  ## Get all expired leases (for cleanup)
  let pattern = toPattern(
    strVal(LeaseTypeTag),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    intVal(lsActive.ord.int64)
  )
  let tuples = m.space.readAll(pattern)
  result = @[]
  for t in tuples:
    let entry = fromTuple(t)
    if entry.isExpired:
      result.add(entry)

proc getExpiredLeases*(m: LeaseManager): seq[LeaseEntry] =
  ## Sync version of getExpiredLeasesAsync
  waitFor m.getExpiredLeasesAsync()

# Expiration checker

proc cleanupExpiredAsync*(m: LeaseManager): Future[int] {.async.} =
  ## Remove expired leases from the space
  ## Returns the number of leases cleaned up
  var count = 0
  let expired = await m.getExpiredLeasesAsync()

  for entry in expired:
    let pattern = toPattern(
      strVal(LeaseTypeTag),
      strVal(entry.resource),
      strVal(entry.owner),
      intVal(int64(uint64(entry.id))),
      nilValue(),
      nilValue(),
      nilValue(),
      nilValue(),
      nilValue()
    )
    let taken = m.space.tryTake(pattern)
    if taken.isSome:
      inc count

  return count

proc cleanupExpired*(m: LeaseManager): int =
  ## Sync version of cleanupExpiredAsync
  waitFor m.cleanupExpiredAsync()

proc startExpirationChecker*(m: LeaseManager) =
  ## Start background task that cleans up expired leases
  if m.checkerRunning:
    return

  m.checkerRunning = true

  proc checker() {.async.} =
    while m.checkerRunning:
      discard await m.cleanupExpiredAsync()
      await sleepAsync(m.checkIntervalMs.int)

  asyncCheck checker()

proc stopExpirationChecker*(m: LeaseManager) =
  ## Stop the background expiration checker
  m.checkerRunning = false

# Helper for blocking acquisition with retry

proc acquireWithRetryAsync*(m: LeaseManager, resource: string, owner: string,
                            ttlMs: int64 = LeaseDefaultTtlMs,
                            timeoutMs: int64 = 60_000,
                            retryIntervalMs: int64 = 1000): Future[Option[LeaseEntry]] {.async.} =
  ## Attempt to acquire a lease, retrying until success or timeout
  let deadline = nowMs() + timeoutMs

  while nowMs() < deadline:
    let lease = await m.acquireAsync(resource, owner, ttlMs)
    if lease.isSome:
      return lease
    await sleepAsync(retryIntervalMs.int)

  return none(LeaseEntry)

proc acquireWithRetry*(m: LeaseManager, resource: string, owner: string,
                       ttlMs: int64 = LeaseDefaultTtlMs,
                       timeoutMs: int64 = 60_000,
                       retryIntervalMs: int64 = 1000): Option[LeaseEntry] =
  ## Sync version of acquireWithRetryAsync
  waitFor m.acquireWithRetryAsync(resource, owner, ttlMs, timeoutMs, retryIntervalMs)
