## Barrier coordination for distributed synchronization
##
## A barrier is a synchronization point where N processes must arrive
## before any can proceed. Useful for phase-based parallel algorithms.
##
## Key concepts:
## - Barrier: Named synchronization point with expected participant count
## - Arrival: Process signaling it has reached the barrier
## - Release: All processes released when count is reached or timeout expires

import std/[asyncdispatch, options, tables, times, strutils]
import ../types
import ../manager

type
  BarrierId* = distinct string
    ## Unique identifier for a barrier

  BarrierStatus* = enum
    ## Current state of a barrier
    bsWaiting      ## Barrier is waiting for participants
    bsReleased     ## Barrier has been released (all arrived)
    bsTimedOut     ## Barrier timed out before all arrived
    bsCancelled    ## Barrier was cancelled

  BarrierEntry* = object
    ## Internal representation of a barrier
    id*: BarrierId
    name*: string            ## Human-readable name
    expectedCount*: int      ## Number of participants expected
    currentCount*: int       ## Number of participants arrived
    createdAt*: int64        ## Unix timestamp (ms) when created
    timeoutMs*: int64        ## Timeout in milliseconds (0 = no timeout)
    status*: BarrierStatus   ## Current barrier status
    participants*: seq[string]  ## IDs of arrived participants

  BarrierResult* = object
    ## Result returned when a barrier is released
    success*: bool           ## True if all participants arrived
    arrivedCount*: int       ## Number that actually arrived
    expectedCount*: int      ## Number that were expected
    participants*: seq[string]  ## IDs of all participants
    timedOut*: bool          ## True if released due to timeout

  BarrierManager* = ref object
    ## Manages barriers using a tuple space
    space: TupleSpace
    barrierCounter: int

  BarrierError* = object of CatchableError
  BarrierNotFoundError* = object of BarrierError
  BarrierAlreadyExistsError* = object of BarrierError

const
  BarrierTypeTag* = "barrier"
  BarrierArrivalTag* = "barrier_arrival"
  BarrierDefaultTimeoutMs* = 60_000'i64  ## 1 minute default timeout

# BarrierId helpers

proc `==`*(a, b: BarrierId): bool {.borrow.}
proc `$`*(id: BarrierId): string = "Barrier-" & string(id)

# Tuple conversion

proc toTuple*(entry: BarrierEntry): Tuple =
  ## Convert barrier entry to tuple for storage
  toTuple(
    strVal(BarrierTypeTag),
    strVal(string(entry.id)),
    strVal(entry.name),
    intVal(entry.expectedCount.int64),
    intVal(entry.currentCount.int64),
    intVal(entry.createdAt),
    intVal(entry.timeoutMs),
    intVal(entry.status.ord.int64)
  )

proc fromTuple*(t: Tuple): BarrierEntry =
  ## Convert tuple back to barrier entry
  if t.len < 8 or t[0].kind != tvkString or t[0].strVal != BarrierTypeTag:
    raise newException(BarrierError, "Invalid barrier tuple")

  result = BarrierEntry(
    id: BarrierId(t[1].strVal),
    name: t[2].strVal,
    expectedCount: t[3].intVal.int,
    currentCount: t[4].intVal.int,
    createdAt: t[5].intVal,
    timeoutMs: t[6].intVal,
    status: BarrierStatus(t[7].intVal),
    participants: @[]
  )

proc barrierPattern*(name: string = ""): Pattern =
  ## Create a pattern to match barriers
  if name.len == 0:
    toPattern(
      strVal(BarrierTypeTag),
      nilValue(),  # any id
      nilValue(),  # any name
      nilValue(),  # any expectedCount
      nilValue(),  # any currentCount
      nilValue(),  # any createdAt
      nilValue(),  # any timeoutMs
      nilValue()   # any status
    )
  else:
    toPattern(
      strVal(BarrierTypeTag),
      nilValue(),  # any id
      strVal(name),
      nilValue(),  # any expectedCount
      nilValue(),  # any currentCount
      nilValue(),  # any createdAt
      nilValue(),  # any timeoutMs
      nilValue()   # any status
    )

proc arrivalPattern*(barrierId: BarrierId): Pattern =
  ## Pattern to match arrivals for a specific barrier
  toPattern(
    strVal(BarrierArrivalTag),
    strVal(string(barrierId)),
    nilValue()  # any participant
  )

proc nowMs(): int64 =
  ## Current time in milliseconds
  getTime().toUnix() * 1000 + getTime().nanosecond div 1_000_000

# BarrierManager implementation

proc newBarrierManager*(space: TupleSpace): BarrierManager =
  ## Create a new barrier manager
  BarrierManager(
    space: space,
    barrierCounter: 0
  )

proc generateId(m: BarrierManager): BarrierId =
  ## Generate a unique barrier ID
  inc m.barrierCounter
  result = BarrierId($m.barrierCounter)

proc createBarrierAsync*(m: BarrierManager, name: string, count: int,
                         timeoutMs: int64 = BarrierDefaultTimeoutMs): Future[BarrierEntry] {.async.} =
  ## Create a new barrier with expected participant count
  if count <= 0:
    raise newException(BarrierError, "Barrier count must be positive")

  # Check if barrier with same name already exists
  let existing = m.space.tryRead(barrierPattern(name))
  if existing.isSome:
    let entry = fromTuple(existing.get())
    if entry.status == bsWaiting:
      raise newException(BarrierAlreadyExistsError,
        "Active barrier with name '" & name & "' already exists")

  let now = nowMs()
  let entry = BarrierEntry(
    id: m.generateId(),
    name: name,
    expectedCount: count,
    currentCount: 0,
    createdAt: now,
    timeoutMs: timeoutMs,
    status: bsWaiting,
    participants: @[]
  )

  # Calculate expiration for the barrier tuple
  let expiration = if timeoutMs > 0: now + timeoutMs else: 0'i64
  await m.space.writeAsync(entry.toTuple(), expiration)
  return entry

proc createBarrier*(m: BarrierManager, name: string, count: int,
                    timeoutMs: int64 = BarrierDefaultTimeoutMs): BarrierEntry =
  ## Sync version of createBarrierAsync
  waitFor m.createBarrierAsync(name, count, timeoutMs)

proc arriveAsync*(m: BarrierManager, name: string, participantId: string): Future[BarrierResult] {.async.} =
  ## Signal arrival at a barrier and wait for release
  ## Returns when all participants arrive or timeout occurs

  # Find the barrier
  let barrierOpt = m.space.tryTake(barrierPattern(name))
  if barrierOpt.isNone:
    raise newException(BarrierNotFoundError, "Barrier '" & name & "' not found")

  var entry = fromTuple(barrierOpt.get())

  # Check if already released or timed out
  if entry.status != bsWaiting:
    return BarrierResult(
      success: entry.status == bsReleased,
      arrivedCount: entry.currentCount,
      expectedCount: entry.expectedCount,
      participants: entry.participants,
      timedOut: entry.status == bsTimedOut
    )

  # Add this participant
  inc entry.currentCount
  entry.participants.add(participantId)

  # Check if barrier should be released
  if entry.currentCount >= entry.expectedCount:
    entry.status = bsReleased
    # Write released barrier for other late arrivals to see
    await m.space.writeAsync(entry.toTuple(), 0)

    return BarrierResult(
      success: true,
      arrivedCount: entry.currentCount,
      expectedCount: entry.expectedCount,
      participants: entry.participants,
      timedOut: false
    )

  # Not yet complete, write back updated barrier
  let now = nowMs()
  let remainingTimeout = entry.createdAt + entry.timeoutMs - now
  let expiration = if remainingTimeout > 0: now + remainingTimeout else: 0'i64
  await m.space.writeAsync(entry.toTuple(), expiration)

  # Wait for barrier release by polling
  let deadline = if entry.timeoutMs > 0: entry.createdAt + entry.timeoutMs else: int64.high

  while nowMs() < deadline:
    let checkOpt = m.space.tryRead(barrierPattern(name))
    if checkOpt.isSome:
      let checkEntry = fromTuple(checkOpt.get())
      if checkEntry.status == bsReleased:
        return BarrierResult(
          success: true,
          arrivedCount: checkEntry.currentCount,
          expectedCount: checkEntry.expectedCount,
          participants: checkEntry.participants,
          timedOut: false
        )
      elif checkEntry.status != bsWaiting:
        # Timed out or cancelled by someone else
        return BarrierResult(
          success: false,
          arrivedCount: checkEntry.currentCount,
          expectedCount: checkEntry.expectedCount,
          participants: checkEntry.participants,
          timedOut: checkEntry.status == bsTimedOut
        )

    await sleepAsync(50)  # Poll every 50ms

  # Timeout - mark barrier as timed out
  let finalOpt = m.space.tryTake(barrierPattern(name))
  if finalOpt.isSome:
    var finalEntry = fromTuple(finalOpt.get())
    if finalEntry.status == bsWaiting:
      finalEntry.status = bsTimedOut
      await m.space.writeAsync(finalEntry.toTuple(), 0)
      return BarrierResult(
        success: false,
        arrivedCount: finalEntry.currentCount,
        expectedCount: finalEntry.expectedCount,
        participants: finalEntry.participants,
        timedOut: true
      )
    else:
      return BarrierResult(
        success: finalEntry.status == bsReleased,
        arrivedCount: finalEntry.currentCount,
        expectedCount: finalEntry.expectedCount,
        participants: finalEntry.participants,
        timedOut: finalEntry.status == bsTimedOut
      )

  return BarrierResult(
    success: false,
    arrivedCount: entry.currentCount,
    expectedCount: entry.expectedCount,
    participants: entry.participants,
    timedOut: true
  )

proc arrive*(m: BarrierManager, name: string, participantId: string): BarrierResult =
  ## Sync version of arriveAsync
  waitFor m.arriveAsync(name, participantId)

proc cancelAsync*(m: BarrierManager, name: string): Future[bool] {.async.} =
  ## Cancel a barrier, releasing all waiting participants
  let barrierOpt = m.space.tryTake(barrierPattern(name))
  if barrierOpt.isNone:
    return false

  var entry = fromTuple(barrierOpt.get())
  entry.status = bsCancelled
  await m.space.writeAsync(entry.toTuple(), 0)
  return true

proc cancel*(m: BarrierManager, name: string): bool =
  ## Sync version of cancelAsync
  waitFor m.cancelAsync(name)

proc getBarrierAsync*(m: BarrierManager, name: string): Future[Option[BarrierEntry]] {.async.} =
  ## Get the current state of a barrier
  let existing = m.space.tryRead(barrierPattern(name))
  if existing.isNone:
    return none(BarrierEntry)
  return some(fromTuple(existing.get()))

proc getBarrier*(m: BarrierManager, name: string): Option[BarrierEntry] =
  ## Sync version of getBarrierAsync
  waitFor m.getBarrierAsync(name)

proc getActiveBarriersAsync*(m: BarrierManager): Future[seq[BarrierEntry]] {.async.} =
  ## Get all active (waiting) barriers
  let pattern = toPattern(
    strVal(BarrierTypeTag),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    intVal(bsWaiting.ord.int64)
  )
  let tuples = m.space.readAll(pattern)
  result = @[]
  for t in tuples:
    result.add(fromTuple(t))

proc getActiveBarriers*(m: BarrierManager): seq[BarrierEntry] =
  ## Sync version of getActiveBarriersAsync
  waitFor m.getActiveBarriersAsync()
