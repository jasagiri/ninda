## Contract tests for Ninda public API
## T018: Test write/read/take operations contract

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/space
import ../../src/ninda/manager

suite "API Contract - Write":
  test "write stores tuple in space":
    proc testWrite() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      let tup = toTuple(toValue("task"), toValue(1'i64), toValue("pending"))
      await space.writeAsync(tup)

      # Verify tuple is stored by reading it back
      let result = space.tryRead(toPattern(toValue("task"), nilValue(), nilValue()))
      check result.isSome
      check result.get() == tup

    waitFor testWrite()

  test "write with expiration stores tuple":
    proc testWriteExpire() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      let tup = toTuple(toValue("temp"), toValue(42'i64))
      await space.writeAsync(tup, expiration = 60000)  # 60 seconds

      let result = space.tryRead(toPattern(toValue("temp"), nilValue()))
      check result.isSome

    waitFor testWriteExpire()

  test "write wakes waiting readers":
    proc testWriteWakes() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      # Start a read that will wait
      var readCompleted = false
      let readFut = space.readAsync(toPattern(toValue("task"), nilValue()))
      readFut.addCallback(proc(f: Future[Tuple]) = readCompleted = true)

      # Give time for read to register as waiter
      await sleepAsync(10)
      check not readCompleted

      # Write should wake the reader
      await space.writeAsync(toTuple(toValue("task"), toValue(1'i64)))
      await sleepAsync(10)

      check readCompleted

    waitFor testWriteWakes()

suite "API Contract - Read":
  test "read returns matching tuple without removing":
    proc testRead() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      let tup = toTuple(toValue("task"), toValue(1'i64), toValue("done"))
      await space.writeAsync(tup)

      # Read should return the tuple
      let result = await space.readAsync(toPattern(toValue("task"), nilValue(), nilValue()))
      check result == tup

      # Tuple should still be in space (read is non-destructive)
      let again = space.tryRead(toPattern(toValue("task"), nilValue(), nilValue()))
      check again.isSome
      check again.get() == tup

    waitFor testRead()

  test "read blocks until match found":
    proc testReadBlocks() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      var result: Tuple
      var completed = false

      # Start async read
      let fut = space.readAsync(toPattern(toValue("delayed"), nilValue()))
      fut.addCallback(proc(f: Future[Tuple]) =
        result = f.read()
        completed = true
      )

      await sleepAsync(50)
      check not completed

      # Now write the matching tuple
      await space.writeAsync(toTuple(toValue("delayed"), toValue(42'i64)))
      await sleepAsync(50)

      check completed
      check result[1].intVal == 42

    waitFor testReadBlocks()

  test "read with pattern matches correctly":
    proc testReadPattern() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      await space.writeAsync(toTuple(toValue("task"), toValue(1'i64), toValue("pending")))
      await space.writeAsync(toTuple(toValue("result"), toValue(1'i64), toValue("done")))

      # Pattern should only match "task" tuples
      let result = await space.readAsync(toPattern(toValue("task"), nilValue(), nilValue()))
      check result[0].strVal == "task"

    waitFor testReadPattern()

suite "API Contract - Take":
  test "take returns and removes matching tuple":
    proc testTake() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      let tup = toTuple(toValue("task"), toValue(2'i64), toValue("pending"))
      await space.writeAsync(tup)

      # Take should return the tuple
      let result = await space.takeAsync(toPattern(toValue("task"), toValue(2'i64), nilValue()))
      check result == tup

      # Tuple should be removed from space
      let again = space.tryTake(toPattern(toValue("task"), toValue(2'i64), nilValue()))
      check again.isNone

    waitFor testTake()

  test "take blocks until match found":
    proc testTakeBlocks() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      var completed = false
      let fut = space.takeAsync(toPattern(toValue("work"), nilValue()))
      fut.addCallback(proc(f: Future[Tuple]) = completed = true)

      await sleepAsync(50)
      check not completed

      await space.writeAsync(toTuple(toValue("work"), toValue(99'i64)))
      await sleepAsync(50)

      check completed

    waitFor testTakeBlocks()

  test "multiple takes - only one gets the tuple":
    proc testMultipleTakes() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      var count = 0

      # Start multiple takes
      let fut1 = space.takeAsync(toPattern(toValue("single"), nilValue()))
      let fut2 = space.takeAsync(toPattern(toValue("single"), nilValue()))

      fut1.addCallback(proc(f: Future[Tuple]) = count.inc)
      fut2.addCallback(proc(f: Future[Tuple]) = count.inc)

      await sleepAsync(10)

      # Write only one tuple
      await space.writeAsync(toTuple(toValue("single"), toValue(1'i64)))
      await sleepAsync(50)

      # Only one take should have completed
      check count == 1

      # Write another to complete the second take
      await space.writeAsync(toTuple(toValue("single"), toValue(2'i64)))
      await sleepAsync(50)

      check count == 2

    waitFor testMultipleTakes()

suite "API Contract - TryRead/TryTake":
  test "tryRead returns none on empty space":
    let manager = newSpaceManager()
    let space = manager.space()

    let result = space.tryRead(toPattern(toValue("nothing"), nilValue()))
    check result.isNone

  test "tryTake returns none on empty space":
    let manager = newSpaceManager()
    let space = manager.space()

    let result = space.tryTake(toPattern(toValue("nothing"), nilValue()))
    check result.isNone

  test "tryRead returns match immediately":
    proc testTryRead() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      await space.writeAsync(toTuple(toValue("quick"), toValue(42'i64)))

      let result = space.tryRead(toPattern(toValue("quick"), nilValue()))
      check result.isSome
      check result.get()[1].intVal == 42

    waitFor testTryRead()

  test "tryTake returns and removes match immediately":
    proc testTryTake() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      await space.writeAsync(toTuple(toValue("quick"), toValue(42'i64)))

      let result = space.tryTake(toPattern(toValue("quick"), nilValue()))
      check result.isSome
      check result.get()[1].intVal == 42

      # Should be gone now
      let again = space.tryTake(toPattern(toValue("quick"), nilValue()))
      check again.isNone

    waitFor testTryTake()

suite "API Contract - ReadAll":
  test "readAll returns all matching tuples":
    proc testReadAll() {.async.} =
      let manager = newSpaceManager()
      let space = manager.space()

      await space.writeAsync(toTuple(toValue("task"), toValue(1'i64)))
      await space.writeAsync(toTuple(toValue("task"), toValue(2'i64)))
      await space.writeAsync(toTuple(toValue("task"), toValue(3'i64)))
      await space.writeAsync(toTuple(toValue("other"), toValue(99'i64)))

      let results = space.readAll(toPattern(toValue("task"), nilValue()))
      check results.len == 3

      # Tuples should still be in space
      let again = space.readAll(toPattern(toValue("task"), nilValue()))
      check again.len == 3

    waitFor testReadAll()

  test "readAll returns empty seq when no matches":
    let manager = newSpaceManager()
    let space = manager.space()

    let results = space.readAll(toPattern(toValue("nothing"), nilValue()))
    check results.len == 0
