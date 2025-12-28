## Supervised Worker System - Integration of Supervisor and Monitor
##
## Provides a convenient API for creating fault-tolerant worker systems
## by combining:
## - Supervisor: Restart strategies and intensity limits
## - WorkerMonitor: Tuple space based heartbeat monitoring
##
## This follows the "ninda way" where the tuple space is the central
## coordination mechanism.

import std/[asyncdispatch, tables, strformat, options]
import ./supervisor
import ./monitor
import ../manager
import ../types

type
  SupervisedWorkerConfig* = object
    ## Configuration for a supervised worker system
    supervisor*: tuple[strategy: RestartStrategy, intensity: RestartIntensity]
    monitor*: MonitorConfig
    heartbeatInterval*: int  ## How often workers send heartbeats

  SupervisedWorker* = object
    ## Specification for a supervised worker
    id*: string
    task*: proc(): Future[void]
    restart*: RestartPolicy
    shutdownTimeout*: int

  SupervisedSystem* = ref object
    ## A complete supervised worker system
    supervisor: Supervisor
    monitor: WorkerMonitor
    space: TupleSpace
    config: SupervisedWorkerConfig
    workers: Table[string, SupervisedWorker]
    running: bool

proc defaultSupervisedConfig*(): SupervisedWorkerConfig =
  SupervisedWorkerConfig(
    supervisor: (
      strategy: rsOneForOne,
      intensity: RestartIntensity(maxRestarts: 3, withinMs: 60_000)
    ),
    monitor: defaultMonitorConfig(),
    heartbeatInterval: 1000
  )

proc newSupervisedSystem*(manager: SpaceManager,
                          config: SupervisedWorkerConfig = defaultSupervisedConfig()): SupervisedSystem =
  ## Create a new supervised worker system
  let space = manager.space("_supervision")

  result = SupervisedSystem(
    supervisor: newSupervisor(config.supervisor.strategy, config.supervisor.intensity),
    monitor: newWorkerMonitor(space, config.monitor),
    space: space,
    config: config,
    workers: initTable[string, SupervisedWorker](),
    running: false
  )

  # Set up dead worker callback
  let sys = result
  result.monitor.onWorkerDead = proc(workerId: string) {.async.} =
    echo fmt"[Supervisor] Worker {workerId} detected as dead"

    if not sys.supervisor.intensityExceeded(workerId):
      let toRestart = sys.supervisor.handleChildFailure(workerId)
      for id in toRestart:
        echo fmt"[Supervisor] Restarting {id}"
        await sys.supervisor.restartChild(id)
    else:
      echo fmt"[Supervisor] Worker {workerId} exceeded restart intensity, not restarting"

proc addWorker*(sys: SupervisedSystem, worker: SupervisedWorker) =
  ## Add a worker to the supervised system
  sys.workers[worker.id] = worker

  # Create wrapped task with heartbeat
  let wrappedTask = sys.space.withHeartbeat(
    worker.id,
    sys.config.heartbeatInterval,
    worker.task
  )

  # Add to supervisor
  sys.supervisor.addChild(ChildSpec(
    id: worker.id,
    start: wrappedTask,
    restart: worker.restart,
    shutdownTimeout: worker.shutdownTimeout
  ))

  # Register with monitor
  sys.monitor.registerWorker(worker.id)

proc removeWorker*(sys: SupervisedSystem, workerId: string) =
  ## Remove a worker from the supervised system
  sys.workers.del(workerId)
  sys.supervisor.removeChild(workerId)
  sys.monitor.unregisterWorker(workerId)

proc start*(sys: SupervisedSystem) {.async.} =
  ## Start the supervised system (all workers + monitoring)
  sys.running = true

  # Start monitoring loop in background
  asyncCheck sys.monitor.start()

  # Start all workers
  await sys.supervisor.startAll()

proc stop*(sys: SupervisedSystem) {.async.} =
  ## Stop the supervised system
  sys.running = false
  sys.monitor.stop()
  await sys.supervisor.stopAll()

proc getWorkerStates*(sys: SupervisedSystem): Table[string, WorkerState] =
  ## Get current states of all workers
  sys.monitor.getAllWorkerStates()

proc isRunning*(sys: SupervisedSystem): bool =
  sys.running

# Convenience proc for simple cases
proc runSupervised*(manager: SpaceManager,
                    workers: seq[SupervisedWorker],
                    config: SupervisedWorkerConfig = defaultSupervisedConfig()) {.async.} =
  ## Run a supervised worker system (convenience function)
  let sys = newSupervisedSystem(manager, config)

  for worker in workers:
    sys.addWorker(worker)

  await sys.start()

  # Keep running until stopped
  while sys.isRunning:
    await sleepAsync(1000)
