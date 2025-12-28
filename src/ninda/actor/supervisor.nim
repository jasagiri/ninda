## Supervisor for actor fault tolerance
##
## Implements Erlang-style supervision with restart strategies
## and intensity-based restart limiting

import std/[asyncdispatch, tables, times, sequtils]

type
  RestartStrategy* = enum
    ## Strategy for handling child failures
    rsOneForOne   ## Only restart the failed child
    rsOneForAll   ## Restart all children
    rsRestForOne  ## Restart failed child and all children started after it

  RestartPolicy* = enum
    ## Policy for individual child restart behavior
    rpAlways      ## Always restart on exit
    rpTemporary   ## Never restart
    rpTransient   ## Only restart on abnormal exit

  RestartIntensity* = object
    ## Limits for restart frequency
    maxRestarts*: int    ## Max restarts allowed in window
    withinMs*: int64     ## Time window in milliseconds

  ChildSpec* = object
    ## Specification for a supervised child
    id*: string
    start*: proc(): Future[void]
    restart*: RestartPolicy
    shutdownTimeout*: int  ## Milliseconds to wait for graceful shutdown

  RestartRecord = object
    ## Tracks restart history for a child
    timestamps: seq[int64]

  Supervisor* = ref object
    ## Supervises a group of children
    strategy: RestartStrategy
    intensity: RestartIntensity
    children: seq[ChildSpec]
    childIndex: Table[string, int]
    restartHistory: Table[string, RestartRecord]

proc newSupervisor*(strategy: RestartStrategy,
                    intensity: RestartIntensity): Supervisor =
  ## Create a new supervisor
  Supervisor(
    strategy: strategy,
    intensity: intensity,
    children: @[],
    childIndex: initTable[string, int](),
    restartHistory: initTable[string, RestartRecord]()
  )

proc shouldRestart*(spec: ChildSpec, normal: bool): bool =
  ## Determine if a child should be restarted based on its policy
  case spec.restart
  of rpAlways:
    return true
  of rpTemporary:
    return false
  of rpTransient:
    return not normal

proc addChild*(supervisor: Supervisor, spec: ChildSpec) =
  ## Add a child to the supervisor
  let idx = supervisor.children.len
  supervisor.children.add(spec)
  supervisor.childIndex[spec.id] = idx
  supervisor.restartHistory[spec.id] = RestartRecord(timestamps: @[])

proc removeChild*(supervisor: Supervisor, id: string) =
  ## Remove a child from the supervisor
  if id in supervisor.childIndex:
    let idx = supervisor.childIndex[id]
    supervisor.children.delete(idx)
    supervisor.childIndex.del(id)
    supervisor.restartHistory.del(id)
    # Reindex remaining children
    supervisor.childIndex.clear()
    for i, child in supervisor.children:
      supervisor.childIndex[child.id] = i

proc hasChild*(supervisor: Supervisor, id: string): bool =
  ## Check if supervisor has a child with given id
  id in supervisor.childIndex

proc childCount*(supervisor: Supervisor): int =
  ## Get number of children
  supervisor.children.len

proc recordRestart(supervisor: Supervisor, id: string) =
  ## Record a restart in the history
  if id notin supervisor.restartHistory:
    supervisor.restartHistory[id] = RestartRecord(timestamps: @[])
  supervisor.restartHistory[id].timestamps.add(getTime().toUnix() * 1000)

proc intensityExceeded*(supervisor: Supervisor, id: string): bool =
  ## Check if restart intensity has been exceeded
  if id notin supervisor.restartHistory:
    return false

  let now = getTime().toUnix() * 1000
  let windowStart = now - supervisor.intensity.withinMs
  let record = supervisor.restartHistory[id]

  # Count restarts within window
  var restartsInWindow = 0
  for ts in record.timestamps:
    if ts >= windowStart:
      inc restartsInWindow

  return restartsInWindow >= supervisor.intensity.maxRestarts

proc resetIntensity*(supervisor: Supervisor, id: string) =
  ## Reset restart history for a child
  if id in supervisor.restartHistory:
    supervisor.restartHistory[id] = RestartRecord(timestamps: @[])

proc handleChildFailure*(supervisor: Supervisor, failedId: string): seq[string] =
  ## Handle a child failure according to the restart strategy
  ## Returns list of children that need to be restarted
  result = @[]

  if failedId notin supervisor.childIndex:
    return result

  # Record this restart
  supervisor.recordRestart(failedId)

  case supervisor.strategy
  of rsOneForOne:
    # Only restart the failed child
    result.add(failedId)

  of rsOneForAll:
    # Restart all children
    for child in supervisor.children:
      result.add(child.id)

  of rsRestForOne:
    # Restart failed child and all children started after it
    let failedIdx = supervisor.childIndex[failedId]
    for i in failedIdx..<supervisor.children.len:
      result.add(supervisor.children[i].id)

proc startAll*(supervisor: Supervisor) {.async.} =
  ## Start all children
  for child in supervisor.children:
    asyncCheck child.start()
    await sleepAsync(10)  # Small delay between starts

proc stopAll*(supervisor: Supervisor) {.async.} =
  ## Stop all children (in reverse order)
  for i in countdown(supervisor.children.len - 1, 0):
    # In a full implementation, we'd send shutdown signals
    # and wait up to shutdownTimeout
    await sleepAsync(10)

proc restartChild*(supervisor: Supervisor, id: string) {.async.} =
  ## Restart a specific child
  if id in supervisor.childIndex:
    let idx = supervisor.childIndex[id]
    let child = supervisor.children[idx]
    asyncCheck child.start()
