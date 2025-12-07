## Integration tests for concurrent async operations
## US3: Async/Await Support

import std/[unittest, asyncdispatch, options, sequtils, algorithm]
import ../../src/ninda/types
import ../../src/ninda/manager

suite "Concurrent Async Operations":
  test "multiple concurrent reads get different tuples":
    proc testConcurrentReads() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Write 5 tuples
      for i in 1..5:
        await ts.writeAsync(toTuple(toValue("work"), toValue(i.int64)))

      # Launch 5 concurrent takes
      var futures: seq[Future[Tuple]] = @[]
      for _ in 1..5:
        futures.add(ts.takeAsync(toPattern(toValue("work"), nilValue()), -1))

      # Wait for all
      let results = await all(futures)

      # All should succeed
      check results.len == 5

      # All values should be unique
      var values: seq[int64] = @[]
      for tup in results:
        values.add(tup[1].intVal)
      check values.sorted() == @[1'i64, 2, 3, 4, 5]

    waitFor testConcurrentReads()

  test "concurrent writes are all persisted":
    proc testConcurrentWrites() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Launch 10 concurrent writes
      var futures: seq[Future[void]] = @[]
      for i in 1..10:
        futures.add(ts.writeAsync(toTuple(toValue("item"), toValue(i.int64))))

      await all(futures)

      # Read all
      let results = ts.readAll(toPattern(toValue("item"), nilValue()))
      check results.len == 10

    waitFor testConcurrentWrites()

  test "readers block until writers provide data":
    proc testReadBlocksForWrite() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Start a reader that will block
      let readFut = ts.readAsync(toPattern(toValue("delayed"), nilValue()), -1)

      # Give it a moment to register as waiter
      await sleepAsync(20)

      # Now write
      await ts.writeAsync(toTuple(toValue("delayed"), toValue(42'i64)))

      # Reader should now complete
      let result = await readFut
      check result[1].intVal == 42

    waitFor testReadBlocksForWrite()

  test "tryReadAsync returns immediately when no match":
    proc testTryReadNoMatch() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let result = await ts.tryReadAsync(toPattern(toValue("missing"), nilValue()))
      check result.isNone

    waitFor testTryReadNoMatch()

  test "tryTakeAsync removes tuple":
    proc testTryTakeRemoves() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      await ts.writeAsync(toTuple(toValue("data"), toValue(123'i64)))

      let result1 = await ts.tryTakeAsync(toPattern(toValue("data"), nilValue()))
      check result1.isSome
      check result1.get()[1].intVal == 123

      # Second take should return none
      let result2 = await ts.tryTakeAsync(toPattern(toValue("data"), nilValue()))
      check result2.isNone

    waitFor testTryTakeRemoves()

  test "readAllAsync returns all matches":
    proc testReadAllAsync() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      for i in 1..3:
        await ts.writeAsync(toTuple(toValue("multi"), toValue(i.int64)))

      let results = await ts.readAllAsync(toPattern(toValue("multi"), nilValue()))
      check results.len == 3

    waitFor testReadAllAsync()
