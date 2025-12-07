## CRDT-based Distributed Tuple Space
##
## Uses OR-Set for conflict-free tuple storage with
## Vector Clocks for causality tracking.
## Designed for eventual consistency in distributed environments.

import std/[tables, options, times, hashes, sets, sequtils, json]
import ../types
import ../matching

type
  ReplicaId* = string

  ## Vector Clock for causality tracking
  VectorClock* = ref object
    clocks: Table[ReplicaId, int64]
    replicaId: ReplicaId

  ## Unique identifier for tuple additions (for OR-Set)
  TupleUID* = object
    replicaId*: ReplicaId
    counter*: int64
    timestamp*: int64

  ## Tuple entry with CRDT metadata
  CRDTTupleEntry* = object
    id*: uint64
    data*: Tuple
    uid*: TupleUID
    vclock*: VectorClock
    createdAt*: int64
    expiresAt*: int64
    claimed*: bool
    claimedBy*: Option[ReplicaId]
    claimVclock*: Option[VectorClock]

  ## OR-Set based tuple storage
  CRDTTupleSpace* = ref object
    replicaId*: ReplicaId
    additions*: Table[uint64, HashSet[TupleUID]]  # tupleHash -> UIDs
    removals*: Table[uint64, HashSet[TupleUID]]   # removed UIDs
    entries*: Table[TupleUID, CRDTTupleEntry]     # UID -> entry
    vclock*: VectorClock
    counter*: int64
    nextId*: uint64

# Hash for TupleUID
proc hash*(uid: TupleUID): Hash =
  var h: Hash = 0
  h = h !& hash(uid.replicaId)
  h = h !& hash(uid.counter)
  h = h !& hash(uid.timestamp)
  result = !$h

proc `==`*(a, b: TupleUID): bool =
  a.replicaId == b.replicaId and
  a.counter == b.counter and
  a.timestamp == b.timestamp

# Vector Clock operations
proc newVectorClock*(replicaId: ReplicaId = ""): VectorClock =
  VectorClock(
    clocks: initTable[ReplicaId, int64](),
    replicaId: replicaId
  )

proc increment*(vc: VectorClock) =
  if vc.replicaId.len > 0:
    vc.clocks[vc.replicaId] = vc.clocks.getOrDefault(vc.replicaId, 0) + 1

proc increment*(vc: VectorClock, replicaId: ReplicaId) =
  vc.clocks[replicaId] = vc.clocks.getOrDefault(replicaId, 0) + 1

proc get*(vc: VectorClock, replicaId: ReplicaId): int64 =
  vc.clocks.getOrDefault(replicaId, 0)

proc merge*(vc: VectorClock, other: VectorClock) =
  for replica, timestamp in other.clocks.pairs:
    let current = vc.clocks.getOrDefault(replica, 0)
    if timestamp > current:
      vc.clocks[replica] = timestamp

proc copy*(vc: VectorClock): VectorClock =
  result = newVectorClock(vc.replicaId)
  for replica, timestamp in vc.clocks.pairs:
    result.clocks[replica] = timestamp

type
  Ordering* = enum
    Less, Greater, Equal, Concurrent

proc compare*(a, b: VectorClock): Ordering =
  var aLess, bLess = false
  var allReplicas: seq[ReplicaId] = @[]

  for r in a.clocks.keys:
    if r notin allReplicas: allReplicas.add(r)
  for r in b.clocks.keys:
    if r notin allReplicas: allReplicas.add(r)

  for r in allReplicas:
    let aTime = a.get(r)
    let bTime = b.get(r)
    if aTime < bTime: aLess = true
    elif aTime > bTime: bLess = true

  if aLess and bLess: Concurrent
  elif aLess: Less
  elif bLess: Greater
  else: Equal

proc `<`*(a, b: VectorClock): bool = a.compare(b) == Less
proc concurrent*(a, b: VectorClock): bool = a.compare(b) == Concurrent

# Hash tuple for indexing
proc hashTupleData(tup: Tuple): uint64 =
  var h: uint64 = 0
  for v in tup:
    case v.kind
    of tvkString: h = h xor uint64(hash(v.strVal))
    of tvkInt: h = h xor uint64(hash(v.intVal))
    of tvkFloat: h = h xor uint64(hash(v.floatVal))
    of tvkBool: h = h xor uint64(hash(v.boolVal))
    of tvkNil: h = h xor 0
    of tvkTuple: h = h xor hashTupleData(v.tupleVal)
  result = h

# CRDT Tuple Space operations
proc newCRDTTupleSpace*(replicaId: ReplicaId): CRDTTupleSpace =
  if replicaId.len == 0:
    raise newException(ValueError, "Replica ID cannot be empty")

  CRDTTupleSpace(
    replicaId: replicaId,
    additions: initTable[uint64, HashSet[TupleUID]](),
    removals: initTable[uint64, HashSet[TupleUID]](),
    entries: initTable[TupleUID, CRDTTupleEntry](),
    vclock: newVectorClock(replicaId),
    counter: 0,
    nextId: 1
  )

proc generateUID(space: CRDTTupleSpace): TupleUID =
  space.counter.inc
  TupleUID(
    replicaId: space.replicaId,
    counter: space.counter,
    timestamp: getTime().toUnix() * 1000
  )

proc add*(space: CRDTTupleSpace, tup: Tuple, expiresAt: int64 = 0): CRDTTupleEntry =
  ## Add a tuple to the space (out operation)
  let uid = space.generateUID()
  let tupleHash = hashTupleData(tup)

  space.vclock.increment()

  let entry = CRDTTupleEntry(
    id: space.nextId,
    data: tup,
    uid: uid,
    vclock: space.vclock.copy(),
    createdAt: getTime().toUnix() * 1000,
    expiresAt: expiresAt,
    claimed: false,
    claimedBy: none(ReplicaId),
    claimVclock: none(VectorClock)
  )
  space.nextId.inc

  if tupleHash notin space.additions:
    space.additions[tupleHash] = initHashSet[TupleUID]()

  space.additions[tupleHash].incl(uid)
  space.entries[uid] = entry

  return entry

proc isEffective(space: CRDTTupleSpace, uid: TupleUID, tupleHash: uint64): bool =
  ## Check if a UID is effective (added but not removed)
  if tupleHash notin space.additions:
    return false
  if uid notin space.additions[tupleHash]:
    return false
  if tupleHash in space.removals and uid in space.removals[tupleHash]:
    return false
  return true

proc remove*(space: CRDTTupleSpace, uid: TupleUID): bool =
  ## Remove a tuple by UID (for in operation)
  if uid notin space.entries:
    return false

  let entry = space.entries[uid]
  let tupleHash = hashTupleData(entry.data)

  if not space.isEffective(uid, tupleHash):
    return false

  if tupleHash notin space.removals:
    space.removals[tupleHash] = initHashSet[TupleUID]()

  space.removals[tupleHash].incl(uid)
  space.vclock.increment()

  return true

proc findMatches*(space: CRDTTupleSpace, pattern: Pattern): seq[CRDTTupleEntry] =
  ## Find all tuples matching pattern (rd operation)
  result = @[]

  for uid, entry in space.entries.pairs:
    let tupleHash = hashTupleData(entry.data)
    if space.isEffective(uid, tupleHash):
      if matches(pattern, entry.data):
        # Skip claimed tuples
        if not entry.claimed:
          result.add(entry)

proc findFirst*(space: CRDTTupleSpace, pattern: Pattern): Option[CRDTTupleEntry] =
  ## Find first matching tuple
  for uid, entry in space.entries.pairs:
    let tupleHash = hashTupleData(entry.data)
    if space.isEffective(uid, tupleHash):
      if matches(pattern, entry.data):
        if not entry.claimed:
          return some(entry)

  return none(CRDTTupleEntry)

proc claim*(space: CRDTTupleSpace, uid: TupleUID, claimant: ReplicaId): bool =
  ## Attempt to claim a tuple for removal (for distributed in)
  if uid notin space.entries:
    return false

  var entry = space.entries[uid]
  let tupleHash = hashTupleData(entry.data)

  if not space.isEffective(uid, tupleHash):
    return false

  if entry.claimed:
    # Already claimed - check if we win (lexicographic ordering for determinism)
    if entry.claimedBy.isSome and claimant < entry.claimedBy.get():
      # We have lower ID, we win
      entry.claimedBy = some(claimant)
      entry.claimVclock = some(space.vclock.copy())
      space.entries[uid] = entry
      return true
    return false

  entry.claimed = true
  entry.claimedBy = some(claimant)
  entry.claimVclock = some(space.vclock.copy())
  space.entries[uid] = entry
  space.vclock.increment()

  return true

proc confirmClaim*(space: CRDTTupleSpace, uid: TupleUID, claimant: ReplicaId): Option[CRDTTupleEntry] =
  ## Confirm a claim and remove the tuple
  if uid notin space.entries:
    return none(CRDTTupleEntry)

  let entry = space.entries[uid]

  if entry.claimed and entry.claimedBy.isSome and entry.claimedBy.get() == claimant:
    if space.remove(uid):
      return some(entry)

  return none(CRDTTupleEntry)

proc merge*(space: CRDTTupleSpace, other: CRDTTupleSpace) =
  ## Merge another CRDT space into this one (for anti-entropy sync)
  # Merge additions
  for tupleHash, uids in other.additions.pairs:
    if tupleHash notin space.additions:
      space.additions[tupleHash] = initHashSet[TupleUID]()

    for uid in uids:
      space.additions[tupleHash].incl(uid)
      if uid in other.entries and uid notin space.entries:
        space.entries[uid] = other.entries[uid]

  # Merge removals
  for tupleHash, uids in other.removals.pairs:
    if tupleHash notin space.removals:
      space.removals[tupleHash] = initHashSet[TupleUID]()

    for uid in uids:
      space.removals[tupleHash].incl(uid)

  # Merge claims (last-write-wins based on vclock, then replica ID)
  for uid, otherEntry in other.entries.pairs:
    if uid in space.entries:
      var myEntry = space.entries[uid]
      if otherEntry.claimed and not myEntry.claimed:
        myEntry.claimed = true
        myEntry.claimedBy = otherEntry.claimedBy
        myEntry.claimVclock = otherEntry.claimVclock
        space.entries[uid] = myEntry
      elif otherEntry.claimed and myEntry.claimed:
        # Both claimed - use deterministic resolution
        if otherEntry.claimedBy.isSome and myEntry.claimedBy.isSome:
          if otherEntry.claimedBy.get() < myEntry.claimedBy.get():
            myEntry.claimedBy = otherEntry.claimedBy
            myEntry.claimVclock = otherEntry.claimVclock
            space.entries[uid] = myEntry

  # Merge vector clock
  space.vclock.merge(other.vclock)
  space.counter = max(space.counter, other.counter)

proc len*(space: CRDTTupleSpace): int =
  ## Count effective tuples
  result = 0
  for uid, entry in space.entries.pairs:
    let tupleHash = hashTupleData(entry.data)
    if space.isEffective(uid, tupleHash) and not entry.claimed:
      result.inc

proc removeExpired*(space: CRDTTupleSpace, now: int64): seq[CRDTTupleEntry] =
  ## Remove expired tuples
  result = @[]
  var toRemove: seq[TupleUID] = @[]

  for uid, entry in space.entries.pairs:
    if entry.expiresAt > 0 and entry.expiresAt <= now:
      let tupleHash = hashTupleData(entry.data)
      if space.isEffective(uid, tupleHash):
        toRemove.add(uid)
        result.add(entry)

  for uid in toRemove:
    discard space.remove(uid)

# Delta operations for efficient sync
type
  CRDTDelta* = object
    additions*: Table[uint64, HashSet[TupleUID]]
    removals*: Table[uint64, HashSet[TupleUID]]
    entries*: Table[TupleUID, CRDTTupleEntry]
    vclock*: VectorClock

proc getDelta*(space: CRDTTupleSpace, since: VectorClock): CRDTDelta =
  ## Get changes since a given vector clock
  result.additions = initTable[uint64, HashSet[TupleUID]]()
  result.removals = initTable[uint64, HashSet[TupleUID]]()
  result.entries = initTable[TupleUID, CRDTTupleEntry]()
  result.vclock = space.vclock.copy()

  for uid, entry in space.entries.pairs:
    # Include if entry's vclock is newer than since
    if entry.vclock.compare(since) in {Greater, Concurrent}:
      let tupleHash = hashTupleData(entry.data)

      if tupleHash notin result.additions:
        result.additions[tupleHash] = initHashSet[TupleUID]()
      result.additions[tupleHash].incl(uid)
      result.entries[uid] = entry

  for tupleHash, uids in space.removals.pairs:
    result.removals[tupleHash] = uids

proc applyDelta*(space: CRDTTupleSpace, delta: CRDTDelta) =
  ## Apply a delta to update the space
  for tupleHash, uids in delta.additions.pairs:
    if tupleHash notin space.additions:
      space.additions[tupleHash] = initHashSet[TupleUID]()
    for uid in uids:
      space.additions[tupleHash].incl(uid)
      if uid in delta.entries:
        space.entries[uid] = delta.entries[uid]

  for tupleHash, uids in delta.removals.pairs:
    if tupleHash notin space.removals:
      space.removals[tupleHash] = initHashSet[TupleUID]()
    for uid in uids:
      space.removals[tupleHash].incl(uid)

  space.vclock.merge(delta.vclock)
