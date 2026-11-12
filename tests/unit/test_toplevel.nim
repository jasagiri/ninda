## `import ninda` gives the API its documentation shows, and its errors are
## the ones the library raises.

import std/[unittest, os, options]
import ../../src/ninda

suite "import ninda":
  test "Given only `import ninda` When writing and reading a tuple as the module doc shows Then it works":
    let manager = newSpaceManager()
    let space = manager.space()
    space.write(toTuple(toValue("task"), toValue(1'i64), toValue("pending")))
    let found = space.read(toPattern(toValue("task"), nilValue(), nilValue()))
    check found.len == 3

  test "Given only `import ninda` When a write fails after shutdown Then `except PersistenceError` catches what the WAL raises":
    let path = getTempDir() / "ninda_toplevel_after_shutdown.wal"
    removeFile(path)
    let manager = newSpaceManager(path)
    let space = manager.space("late")
    manager.shutdown()
    var caught = false
    try:
      space.write(toTuple(toValue("late")))
    except PersistenceError:
      caught = true
    check caught
    removeFile(path)

  test "Given a new subscription with no events When trying to receive Then nothing is there":
    let sub = newSubscription(1'u64, SubscriptionConfig())
    check sub.tryRecv().isNone
