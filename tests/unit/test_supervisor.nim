## Unit tests for Supervisor
##
## Tests supervisor restart strategies and policies

import std/[unittest, asyncdispatch, times]
import ../../src/ninda/actor/supervisor

suite "Supervisor - Restart Strategies":
  test "oneForOne restarts only failed child":
    var restartedChildren: seq[string] = @[]

    proc makeChild(name: string): ChildSpec =
      ChildSpec(
        id: name,
        start: proc(): Future[void] {.async.} =
          discard,
        restart: rpAlways,
        shutdownTimeout: 5000
      )

    let supervisor = newSupervisor(
      strategy = rsOneForOne,
      intensity = RestartIntensity(maxRestarts: 3, withinMs: 60000)
    )

    supervisor.addChild(makeChild("child1"))
    supervisor.addChild(makeChild("child2"))
    supervisor.addChild(makeChild("child3"))

    # Simulate child1 failure
    let restarted = supervisor.handleChildFailure("child1")
    check restarted == @["child1"]

  test "oneForAll restarts all children on failure":
    let supervisor = newSupervisor(
      strategy = rsOneForAll,
      intensity = RestartIntensity(maxRestarts: 3, withinMs: 60000)
    )

    proc makeChild(name: string): ChildSpec =
      ChildSpec(
        id: name,
        start: proc(): Future[void] {.async.} = discard,
        restart: rpAlways,
        shutdownTimeout: 5000
      )

    supervisor.addChild(makeChild("child1"))
    supervisor.addChild(makeChild("child2"))
    supervisor.addChild(makeChild("child3"))

    let restarted = supervisor.handleChildFailure("child1")
    check restarted.len == 3
    check "child1" in restarted
    check "child2" in restarted
    check "child3" in restarted

  test "restForOne restarts failed and later children":
    let supervisor = newSupervisor(
      strategy = rsRestForOne,
      intensity = RestartIntensity(maxRestarts: 3, withinMs: 60000)
    )

    proc makeChild(name: string): ChildSpec =
      ChildSpec(
        id: name,
        start: proc(): Future[void] {.async.} = discard,
        restart: rpAlways,
        shutdownTimeout: 5000
      )

    supervisor.addChild(makeChild("child1"))
    supervisor.addChild(makeChild("child2"))
    supervisor.addChild(makeChild("child3"))

    # child2 fails - should restart child2 and child3
    let restarted = supervisor.handleChildFailure("child2")
    check restarted.len == 2
    check "child1" notin restarted
    check "child2" in restarted
    check "child3" in restarted

suite "Supervisor - Restart Policies":
  test "rpAlways restarts on any exit":
    let spec = ChildSpec(
      id: "test",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 5000
    )

    check shouldRestart(spec, normal = true)
    check shouldRestart(spec, normal = false)

  test "rpTemporary never restarts":
    let spec = ChildSpec(
      id: "test",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpTemporary,
      shutdownTimeout: 5000
    )

    check not shouldRestart(spec, normal = true)
    check not shouldRestart(spec, normal = false)

  test "rpTransient restarts only on abnormal exit":
    let spec = ChildSpec(
      id: "test",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpTransient,
      shutdownTimeout: 5000
    )

    check not shouldRestart(spec, normal = true)
    check shouldRestart(spec, normal = false)

suite "Supervisor - Restart Intensity":
  test "exceeding max restarts triggers escalation":
    let supervisor = newSupervisor(
      strategy = rsOneForOne,
      intensity = RestartIntensity(maxRestarts: 2, withinMs: 1000)
    )

    proc makeChild(name: string): ChildSpec =
      ChildSpec(
        id: name,
        start: proc(): Future[void] {.async.} = discard,
        restart: rpAlways,
        shutdownTimeout: 5000
      )

    supervisor.addChild(makeChild("crashy"))

    # First 2 restarts OK
    check not supervisor.intensityExceeded("crashy")
    discard supervisor.handleChildFailure("crashy")

    check not supervisor.intensityExceeded("crashy")
    discard supervisor.handleChildFailure("crashy")

    # Third restart should trigger escalation
    check supervisor.intensityExceeded("crashy")

  test "restart count resets after window":
    let supervisor = newSupervisor(
      strategy = rsOneForOne,
      intensity = RestartIntensity(maxRestarts: 2, withinMs: 100)  # 100ms window
    )

    proc makeChild(name: string): ChildSpec =
      ChildSpec(
        id: name,
        start: proc(): Future[void] {.async.} = discard,
        restart: rpAlways,
        shutdownTimeout: 5000
      )

    supervisor.addChild(makeChild("child"))

    # Two restarts
    discard supervisor.handleChildFailure("child")
    discard supervisor.handleChildFailure("child")

    # Wait for window to expire
    waitFor sleepAsync(150)

    # Reset should have happened
    supervisor.resetIntensity("child")
    check not supervisor.intensityExceeded("child")

suite "Supervisor - Child Management":
  test "addChild adds to supervisor":
    let supervisor = newSupervisor(
      strategy = rsOneForOne,
      intensity = RestartIntensity(maxRestarts: 3, withinMs: 60000)
    )

    let spec = ChildSpec(
      id: "myChild",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 5000
    )

    supervisor.addChild(spec)
    check supervisor.hasChild("myChild")
    check not supervisor.hasChild("otherChild")

  test "removeChild removes from supervisor":
    let supervisor = newSupervisor(
      strategy = rsOneForOne,
      intensity = RestartIntensity(maxRestarts: 3, withinMs: 60000)
    )

    let spec = ChildSpec(
      id: "myChild",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 5000
    )

    supervisor.addChild(spec)
    check supervisor.hasChild("myChild")

    supervisor.removeChild("myChild")
    check not supervisor.hasChild("myChild")

  test "childCount returns correct count":
    let supervisor = newSupervisor(
      strategy = rsOneForOne,
      intensity = RestartIntensity(maxRestarts: 3, withinMs: 60000)
    )

    check supervisor.childCount == 0

    supervisor.addChild(ChildSpec(
      id: "a",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 5000
    ))
    check supervisor.childCount == 1

    supervisor.addChild(ChildSpec(
      id: "b",
      start: proc(): Future[void] {.async.} = discard,
      restart: rpAlways,
      shutdownTimeout: 5000
    ))
    check supervisor.childCount == 2
