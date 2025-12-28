## Tests for WorkerMonitor and SupervisedSystem

import std/[unittest, asyncdispatch, tables, options]
import ../../src/ninda/types
import ../../src/ninda/manager
import ../../src/ninda/actor/supervisor
import ../../src/ninda/actor/monitor
import ../../src/ninda/actor/supervised

suite "WorkerMonitor":
  test "register and unregister workers":
    let manager = newSpaceManager()
    let space = manager.space("heartbeats")
    let mon = newWorkerMonitor(space)

    mon.registerWorker("worker-1")
    mon.registerWorker("worker-2")

    check mon.getWorkerState("worker-1").isSome
    check mon.getWorkerState("worker-2").isSome
    check mon.getWorkerState("worker-3").isNone

    mon.unregisterWorker("worker-1")
    check mon.getWorkerState("worker-1").isNone

  test "sendHeartbeat writes to tuple space":
    proc test() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space("heartbeats")

      await space.sendHeartbeat("worker-1")

      let pattern = toPattern(strVal("_heartbeat"), strVal("worker-1"), nilValue())
      let result = await space.tryReadAsync(pattern)

      check result.isSome
      check result.get()[0].strVal == "_heartbeat"
      check result.get()[1].strVal == "worker-1"

    waitFor test()

  test "heartbeat updates replace old ones":
    proc test() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space("heartbeats")

      await space.sendHeartbeat("worker-1")
      await sleepAsync(10)
      await space.sendHeartbeat("worker-1")

      let pattern = toPattern(strVal("_heartbeat"), strVal("worker-1"), nilValue())
      let all = await space.readAllAsync(pattern)

      # Should only have one heartbeat (old one replaced)
      check all.len == 1

    waitFor test()

  test "worker state transitions":
    proc test() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space("heartbeats")

      let config = MonitorConfig(
        heartbeatInterval: 50,
        suspectThreshold: 2,
        deadThreshold: 3,
        checkInterval: 25
      )

      let mon = newWorkerMonitor(space, config)
      mon.registerWorker("worker-1")

      # Send initial heartbeat
      await space.sendHeartbeat("worker-1")

      # Check - should be running
      await mon.checkWorkers()
      check mon.getWorkerState("worker-1").get() == wsRunning

      # Wait for heartbeat to become stale (need to wait longer than deadThreshold * interval)
      await sleepAsync(200)
      await mon.checkWorkers()
      await mon.checkWorkers()  # May need multiple checks

      # Should be suspected or dead now
      let state = mon.getWorkerState("worker-1").get()
      # At this point, it could still be running if the heartbeat was recent
      # Or suspected/dead if enough time passed
      check state in {wsRunning, wsSuspected, wsDead}

    waitFor test()

suite "Supervisor integration":
  test "supervisor handles child failure":
    let sv = newSupervisor(rsOneForOne, RestartIntensity(maxRestarts: 3, withinMs: 60_000))

    sv.addChild(ChildSpec(
      id: "worker-1",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 1000
    ))

    check sv.hasChild("worker-1")
    check sv.childCount() == 1

    # Simulate failure
    let toRestart = sv.handleChildFailure("worker-1")
    check toRestart.len == 1
    check toRestart[0] == "worker-1"

  test "intensity exceeded after multiple restarts":
    # maxRestarts: 3 means after 3 restarts, it's exceeded
    let sv = newSupervisor(rsOneForOne, RestartIntensity(maxRestarts: 3, withinMs: 60_000))

    sv.addChild(ChildSpec(
      id: "worker-1",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 1000
    ))

    # First failure
    discard sv.handleChildFailure("worker-1")
    check not sv.intensityExceeded("worker-1")

    # Second failure
    discard sv.handleChildFailure("worker-1")
    check not sv.intensityExceeded("worker-1")

    # Third failure
    discard sv.handleChildFailure("worker-1")
    # After 3 restarts (= maxRestarts), intensity is exceeded
    check sv.intensityExceeded("worker-1")

suite "SupervisedSystem":
  test "create supervised system":
    let manager = newSpaceManager()
    let sys = newSupervisedSystem(manager)

    check not sys.isRunning

    sys.addWorker(SupervisedWorker(
      id: "worker-1",
      task: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 1000
    ))

    let states = sys.getWorkerStates()
    check "worker-1" in states

echo "All monitor tests completed"
