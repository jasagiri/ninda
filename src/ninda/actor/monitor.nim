## Worker Monitor - Tuple space based health monitoring
##
## Provides heartbeat-based worker monitoring using the tuple space
## as the coordination mechanism. Designed to work with Supervisor
## for automatic restart handling.
##
## This is the "ninda way" of monitoring - using tuple space as
## the central coordination primitive rather than OS-level process
## monitoring.

import std/[asyncdispatch, times, tables, strformat, options]
import ../types
import ../manager

type
  WorkerState* = enum
    wsRunning     ## Worker is healthy
    wsSuspected   ## Missed heartbeat, may be dead
    wsDead        ## Confirmed dead (multiple missed heartbeats)

  WorkerInfo = object
    id: string
    lastHeartbeat: int64
    state: WorkerState
    missedCount: int

  MonitorConfig* = object
    heartbeatInterval*: int    ## Expected heartbeat interval (ms)
    suspectThreshold*: int     ## Miss count before suspected
    deadThreshold*: int        ## Miss count before declared dead
    checkInterval*: int        ## How often to check (ms)

  WorkerMonitor* = ref object
    config: MonitorConfig
    space: TupleSpace
    workers: Table[string, WorkerInfo]
    onWorkerDead*: proc(workerId: string) {.async.}
    running: bool

const
  DefaultHeartbeatInterval* = 1000
  DefaultSuspectThreshold* = 2
  DefaultDeadThreshold* = 3
  DefaultCheckInterval* = 500

proc defaultMonitorConfig*(): MonitorConfig =
  MonitorConfig(
    heartbeatInterval: DefaultHeartbeatInterval,
    suspectThreshold: DefaultSuspectThreshold,
    deadThreshold: DefaultDeadThreshold,
    checkInterval: DefaultCheckInterval
  )

proc newWorkerMonitor*(space: TupleSpace,
                       config: MonitorConfig = defaultMonitorConfig()): WorkerMonitor =
  ## Create a new worker monitor using the given tuple space for heartbeats
  WorkerMonitor(
    config: config,
    space: space,
    workers: initTable[string, WorkerInfo](),
    onWorkerDead: nil,
    running: false
  )

proc registerWorker*(monitor: WorkerMonitor, workerId: string) =
  ## Register a worker to be monitored
  monitor.workers[workerId] = WorkerInfo(
    id: workerId,
    lastHeartbeat: getTime().toUnix() * 1000,
    state: wsRunning,
    missedCount: 0
  )

proc unregisterWorker*(monitor: WorkerMonitor, workerId: string) =
  ## Stop monitoring a worker
  monitor.workers.del(workerId)

proc sendHeartbeat*(space: TupleSpace, workerId: string) {.async.} =
  ## Send a heartbeat for a worker (call this from worker code)
  let now = getTime().toUnix() * 1000
  let pattern = toPattern(strVal("_heartbeat"), strVal(workerId), nilValue())

  # Remove old heartbeat
  discard await space.tryTakeAsync(pattern)

  # Write new heartbeat
  await space.writeAsync(toTuple(strVal("_heartbeat"), strVal(workerId), intVal(now)))

proc checkWorkers*(monitor: WorkerMonitor) {.async.} =
  ## Check all registered workers for heartbeat timeout
  let now = getTime().toUnix() * 1000
  let timeout = monitor.config.heartbeatInterval * monitor.config.deadThreshold

  for workerId, info in monitor.workers.mpairs:
    # Try to read this worker's heartbeat
    let pattern = toPattern(strVal("_heartbeat"), strVal(workerId), nilValue())
    let hb = await monitor.space.tryReadAsync(pattern)

    if hb.isSome:
      let lastSeen = hb.get()[2].intVal
      let age = now - lastSeen

      if age < monitor.config.heartbeatInterval * monitor.config.suspectThreshold:
        # Healthy
        info.state = wsRunning
        info.missedCount = 0
        info.lastHeartbeat = lastSeen
      elif age < timeout:
        # Suspected
        info.state = wsSuspected
        info.missedCount = (age div monitor.config.heartbeatInterval).int
      else:
        # Dead
        if info.state != wsDead:
          info.state = wsDead
          info.missedCount = monitor.config.deadThreshold

          # Trigger callback
          if not monitor.onWorkerDead.isNil:
            await monitor.onWorkerDead(workerId)
    else:
      # No heartbeat found at all
      info.missedCount.inc
      if info.missedCount >= monitor.config.deadThreshold:
        if info.state != wsDead:
          info.state = wsDead
          if not monitor.onWorkerDead.isNil:
            await monitor.onWorkerDead(workerId)
      elif info.missedCount >= monitor.config.suspectThreshold:
        info.state = wsSuspected

proc start*(monitor: WorkerMonitor) {.async.} =
  ## Start the monitoring loop
  monitor.running = true

  while monitor.running:
    await monitor.checkWorkers()
    await sleepAsync(monitor.config.checkInterval)

proc stop*(monitor: WorkerMonitor) =
  ## Stop the monitoring loop
  monitor.running = false

proc getWorkerState*(monitor: WorkerMonitor, workerId: string): Option[WorkerState] =
  ## Get the current state of a worker
  if workerId in monitor.workers:
    return some(monitor.workers[workerId].state)
  return none(WorkerState)

proc getAllWorkerStates*(monitor: WorkerMonitor): Table[string, WorkerState] =
  ## Get states of all monitored workers
  for id, info in monitor.workers:
    result[id] = info.state

# Convenience function for creating monitored workers
proc withHeartbeat*(space: TupleSpace, workerId: string,
                    interval: int, task: proc(): Future[void]): proc(): Future[void] =
  ## Wrap a worker task with automatic heartbeat sending
  return proc(): Future[void] {.async.} =
    while true:
      # Send heartbeat
      await space.sendHeartbeat(workerId)

      # Run one iteration of task (should be non-blocking or have internal yield)
      try:
        await task()
      except CatchableError as e:
        # Log error but keep heartbeating
        echo fmt"Worker {workerId} error: {e.msg}"

      await sleepAsync(interval)
