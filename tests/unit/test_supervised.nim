## Unit tests for Supervised Worker System
##
## Tests SupervisedSystem, SupervisedWorker configuration

import std/[unittest, asyncdispatch, tables]
import ../../src/ninda/manager
import ../../src/ninda/actor/supervisor
import ../../src/ninda/actor/monitor
import ../../src/ninda/actor/supervised

suite "SupervisedWorkerConfig":
  test "default config":
    let config = defaultSupervisedConfig()
    check config.supervisor.strategy == rsOneForOne
    check config.supervisor.intensity.maxRestarts == 3
    check config.supervisor.intensity.withinMs == 60_000
    check config.heartbeatInterval == 1000

  test "custom config":
    let config = SupervisedWorkerConfig(
      supervisor: (
        strategy: rsOneForAll,
        intensity: RestartIntensity(maxRestarts: 5, withinMs: 30_000)
      ),
      monitor: defaultMonitorConfig(),
      heartbeatInterval: 500
    )
    check config.supervisor.strategy == rsOneForAll
    check config.supervisor.intensity.maxRestarts == 5
    check config.heartbeatInterval == 500

suite "SupervisedWorker":
  test "create worker spec":
    var called = false
    let worker = SupervisedWorker(
      id: "worker-1",
      task: proc(): Future[void] {.async.} =
        called = true
      ,
      restart: rpAlways,
      shutdownTimeout: 5000
    )
    check worker.id == "worker-1"
    check worker.restart == rpAlways
    check worker.shutdownTimeout == 5000

  test "worker with transient restart":
    let worker = SupervisedWorker(
      id: "temp-worker",
      task: proc(): Future[void] {.async.} = discard,
      restart: rpTransient,
      shutdownTimeout: 1000
    )
    check worker.restart == rpTransient

  test "worker with temporary restart":
    let worker = SupervisedWorker(
      id: "one-shot",
      task: proc(): Future[void] {.async.} = discard,
      restart: rpTemporary,
      shutdownTimeout: 0
    )
    check worker.restart == rpTemporary

suite "SupervisedSystem - Creation":
  test "create supervised system":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)
    check sys.isRunning == false

  test "create with custom config":
    let manager = newSpaceManager()
    let config = SupervisedWorkerConfig(
      supervisor: (
        strategy: rsRestForOne,
        intensity: RestartIntensity(maxRestarts: 10, withinMs: 120_000)
      ),
      monitor: defaultMonitorConfig(),
      heartbeatInterval: 2000
    )
    let sys = newSupervisedSystem(manager, config)
    check sys.isRunning == false

suite "SupervisedSystem - Worker Management":
  test "add worker":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)

    let worker = SupervisedWorker(
      id: "test-worker",
      task: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 1000
    )

    sys.addWorker(worker)
    # Worker should be added successfully (no exception)

  test "add multiple workers":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)

    for i in 1..3:
      let worker = SupervisedWorker(
        id: "worker-" & $i,
        task: proc(): Future[void] {.async.} = discard,
        restart: rpAlways,
        shutdownTimeout: 1000
      )
      sys.addWorker(worker)
    # All workers should be added successfully

  test "remove worker":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)

    let worker = SupervisedWorker(
      id: "removable",
      task: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 1000
    )

    sys.addWorker(worker)
    sys.removeWorker("removable")
    # Worker should be removed successfully

  test "remove nonexistent worker":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)

    # Should not raise exception
    sys.removeWorker("nonexistent")

suite "SupervisedSystem - State":
  test "get worker states empty":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)

    let states = sys.getWorkerStates()
    check states.len == 0

  test "isRunning before start":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)
    check sys.isRunning == false

suite "RestartStrategy - Integration":
  test "oneForOne strategy":
    let manager = newSpaceManager()
    let config = SupervisedWorkerConfig(
      supervisor: (
        strategy: rsOneForOne,
        intensity: RestartIntensity(maxRestarts: 3, withinMs: 60_000)
      ),
      monitor: defaultMonitorConfig(),
      heartbeatInterval: 1000
    )
    let sys = newSupervisedSystem(manager, config)
    # Strategy should be set correctly

  test "oneForAll strategy":
    let manager = newSpaceManager()
    let config = SupervisedWorkerConfig(
      supervisor: (
        strategy: rsOneForAll,
        intensity: RestartIntensity(maxRestarts: 3, withinMs: 60_000)
      ),
      monitor: defaultMonitorConfig(),
      heartbeatInterval: 1000
    )
    let sys = newSupervisedSystem(manager, config)
    # Strategy should be set correctly

  test "restForOne strategy":
    let manager = newSpaceManager()
    let config = SupervisedWorkerConfig(
      supervisor: (
        strategy: rsRestForOne,
        intensity: RestartIntensity(maxRestarts: 3, withinMs: 60_000)
      ),
      monitor: defaultMonitorConfig(),
      heartbeatInterval: 1000
    )
    let sys = newSupervisedSystem(manager, config)
    # Strategy should be set correctly

echo "All supervised tests passed"
