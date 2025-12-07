## Integration tests for persistence and crash recovery
##
## Tests WAL integration with TupleSpace for durable tuple operations

import std/[unittest, asyncdispatch, os, times, options]
import ../../src/ninda/types
import ../../src/ninda/manager
import ../../src/ninda/persistence/wal

suite "Persistence - WAL Integration":
  var walPath: string

  setup:
    walPath = getTempDir() / "test_ts_wal_" & $epochTime().int & ".wal"

  teardown:
    if fileExists(walPath):
      removeFile(walPath)

  test "tuples persist across manager restart":
    # First session - write tuples
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      waitFor ts.writeAsync(toTuple(strVal("task"), intVal(1)))
      waitFor ts.writeAsync(toTuple(strVal("task"), intVal(2)))
      waitFor ts.writeAsync(toTuple(strVal("task"), intVal(3)))

      mgr.shutdown()

    # Second session - verify tuples are recovered
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      let all = waitFor ts.readAllAsync(toPattern(strVal("task"), nilValue()))
      check all.len == 3
      mgr.shutdown()

  test "taken tuples not recovered":
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      waitFor ts.writeAsync(toTuple(strVal("keep"), intVal(1)))
      waitFor ts.writeAsync(toTuple(strVal("remove"), intVal(2)))

      # Take one tuple
      let taken = waitFor ts.takeAsync(toPattern(strVal("remove"), nilValue()))
      check taken[0].strVal == "remove"

      mgr.shutdown()

    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      let all = waitFor ts.readAllAsync(toPattern(nilValue(), nilValue()))
      check all.len == 1
      check all[0][0].strVal == "keep"
      mgr.shutdown()

  test "large batch recovery":
    let count = 100

    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      for i in 1..count:
        waitFor ts.writeAsync(toTuple(strVal("batch"), intVal(i)))

      mgr.shutdown()

    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      let all = waitFor ts.readAllAsync(toPattern(strVal("batch"), nilValue()))
      check all.len == count
      mgr.shutdown()

  test "recovery after incomplete write":
    # Simulate crash during batch write
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      for i in 1..5:
        waitFor ts.writeAsync(toTuple(strVal("safe"), intVal(i)))

      # Flush to ensure writes are persisted
      mgr.flush()
      # Don't call shutdown - simulating crash

    # Recovery should have the flushed tuples
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      let all = waitFor ts.readAllAsync(toPattern(strVal("safe"), nilValue()))
      check all.len == 5
      mgr.shutdown()

suite "Persistence - Compaction":
  var walPath: string

  setup:
    walPath = getTempDir() / "test_ts_compact_" & $epochTime().int & ".wal"

  teardown:
    if fileExists(walPath):
      removeFile(walPath)
    let compactPath = walPath & ".compact"
    if fileExists(compactPath):
      removeFile(compactPath)

  test "compaction reduces WAL size":
    var originalSize: int64

    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      # Write many tuples
      for i in 1..50:
        waitFor ts.writeAsync(toTuple(strVal("item"), intVal(i)))

      # Take most of them
      for i in 1..45:
        discard waitFor ts.takeAsync(toPattern(strVal("item"), nilValue()))

      mgr.flush()
      originalSize = getFileSize(walPath)

      # Compact
      mgr.compact()

      mgr.shutdown()

    # Verify reduced size and correct state
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      let all = waitFor ts.readAllAsync(toPattern(strVal("item"), nilValue()))
      check all.len == 5  # 50 - 45 = 5 remaining

      let newSize = getFileSize(walPath)
      check newSize < originalSize

      mgr.shutdown()

  test "compaction preserves data integrity":
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      waitFor ts.writeAsync(toTuple(strVal("a"), intVal(1)))
      waitFor ts.writeAsync(toTuple(strVal("b"), intVal(2)))
      waitFor ts.writeAsync(toTuple(strVal("c"), intVal(3)))

      discard waitFor ts.takeAsync(toPattern(strVal("b"), nilValue()))

      mgr.compact()
      mgr.shutdown()

    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()

      let a = waitFor ts.tryReadAsync(toPattern(strVal("a"), nilValue()))
      let b = waitFor ts.tryReadAsync(toPattern(strVal("b"), nilValue()))
      let c = waitFor ts.tryReadAsync(toPattern(strVal("c"), nilValue()))

      check a.isSome
      check b.isNone  # Was taken
      check c.isSome

      mgr.shutdown()

suite "Persistence - Named Spaces":
  var walPath: string

  setup:
    walPath = getTempDir() / "test_ns_wal_" & $epochTime().int & ".wal"

  teardown:
    if fileExists(walPath):
      removeFile(walPath)

  test "default space persists":
    # Named spaces persistence is a future enhancement
    # For MVP, only default space is persisted
    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()  # Default space

      waitFor ts.writeAsync(toTuple(strVal("job1")))
      waitFor ts.writeAsync(toTuple(strVal("job2")))

      mgr.shutdown()

    block:
      var mgr = newSpaceManager(walPath = walPath)
      let ts = mgr.space()  # Default space

      let all = waitFor ts.readAllAsync(toPattern(nilValue()))
      check all.len == 2

      mgr.shutdown()
