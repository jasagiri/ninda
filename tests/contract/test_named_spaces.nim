## Contract tests for named tuple spaces
## US4: Named Spaces

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/manager

suite "Named Spaces - Isolation":
  test "tuples in different spaces are isolated":
    proc testIsolation() {.async.} =
      let manager = newSpaceManager()
      let tasks = manager.space("tasks")
      let results = manager.space("results")

      # Write to tasks space
      await tasks.writeAsync(toTuple(toValue("job"), toValue(1'i64)))

      # Read from results space should find nothing
      let found = results.tryRead(toPattern(toValue("job"), nilValue()))
      check found.isNone

      # Read from tasks space should find it
      let taskFound = tasks.tryRead(toPattern(toValue("job"), nilValue()))
      check taskFound.isSome
      check taskFound.get()[1].intVal == 1

    waitFor testIsolation()

  test "same name returns same space":
    proc testSameSpace() {.async.} =
      let manager = newSpaceManager()
      let space1 = manager.space("shared")
      let space2 = manager.space("shared")

      await space1.writeAsync(toTuple(toValue("data"), toValue(42'i64)))

      let found = space2.tryRead(toPattern(toValue("data"), nilValue()))
      check found.isSome
      check found.get()[1].intVal == 42

    waitFor testSameSpace()

  test "default space is separate from named spaces":
    proc testDefaultSeparate() {.async.} =
      let manager = newSpaceManager()
      let defaultSpace = manager.space()  # empty name = default
      let namedSpace = manager.space("named")

      await defaultSpace.writeAsync(toTuple(toValue("key"), toValue(100'i64)))

      let foundInNamed = namedSpace.tryRead(toPattern(toValue("key"), nilValue()))
      check foundInNamed.isNone

      let foundInDefault = defaultSpace.tryRead(toPattern(toValue("key"), nilValue()))
      check foundInDefault.isSome

    waitFor testDefaultSeparate()

suite "Named Spaces - Auto Creation":
  test "spaces are created automatically on first access":
    proc testAutoCreate() {.async.} =
      let manager = newSpaceManager()

      # Access a new space - should be created automatically
      let newSpace = manager.space("auto-created")

      # Write and read should work
      await newSpace.writeAsync(toTuple(toValue("test"), toValue(1'i64)))
      let found = newSpace.tryRead(toPattern(toValue("test"), nilValue()))
      check found.isSome

    waitFor testAutoCreate()

  test "spaceNames returns created space names":
    let manager = newSpaceManager()
    discard manager.space("alpha")
    discard manager.space("beta")
    discard manager.space("gamma")

    let names = manager.spaceNames()
    check "alpha" in names
    check "beta" in names
    check "gamma" in names
    # Default space is not included in spaceNames
    check "" notin names

  test "space name is accessible":
    let manager = newSpaceManager()
    let ts = manager.space("my-space")
    check ts.name == "my-space"

    let defaultTs = manager.space()
    check defaultTs.name == ""
