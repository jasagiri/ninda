## Contract tests for bulk operations
## US8: Bulk Operations

import std/[unittest, asyncdispatch, options, sequtils]
import ../../src/ninda/types
import ../../src/ninda/manager

suite "Bulk Operations - WriteAll":
  test "writeAll writes multiple tuples atomically":
    proc testWriteAll() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let tuples = @[
        toTuple(toValue("item"), toValue(1'i64)),
        toTuple(toValue("item"), toValue(2'i64)),
        toTuple(toValue("item"), toValue(3'i64))
      ]

      let count = await ts.writeAllAsync(tuples)
      check count == 3

      let results = ts.readAll(toPattern(toValue("item"), nilValue()))
      check results.len == 3

    waitFor testWriteAll()

  test "writeAll with expirations":
    proc testWriteAllExpire() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let tuples = @[
        toTuple(toValue("temp"), toValue(1'i64)),
        toTuple(toValue("temp"), toValue(2'i64))
      ]
      let expirations = @[1000'i64, 2000'i64]

      let count = ts.writeAll(tuples, expirations)
      check count == 2

    waitFor testWriteAllExpire()

suite "Bulk Operations - TakeAll":
  test "takeAll takes all matching tuples":
    proc testTakeAll() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Write tuples
      for i in 1..5:
        await ts.writeAsync(toTuple(toValue("work"), toValue(i.int64)))

      # Take all
      let taken = await ts.takeAllAsync(toPattern(toValue("work"), nilValue()))
      check taken.len == 5

      # Verify all are gone
      let remaining = ts.readAll(toPattern(toValue("work"), nilValue()))
      check remaining.len == 0

    waitFor testTakeAll()

  test "takeAll with limit":
    proc testTakeAllLimit() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Write 10 tuples
      for i in 1..10:
        await ts.writeAsync(toTuple(toValue("job"), toValue(i.int64)))

      # Take only 3
      let taken = ts.takeAll(toPattern(toValue("job"), nilValue()), 3)
      check taken.len == 3

      # 7 should remain
      let remaining = ts.readAll(toPattern(toValue("job"), nilValue()))
      check remaining.len == 7

    waitFor testTakeAllLimit()

  test "takeAll returns empty seq when no match":
    proc testTakeAllEmpty() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let taken = ts.takeAll(toPattern(toValue("missing"), nilValue()))
      check taken.len == 0

    waitFor testTakeAllEmpty()

suite "Bulk Operations - Mixed":
  test "writeAll then takeAll":
    proc testMixed() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Bulk write
      var tuples: seq[Tuple] = @[]
      for i in 1..100:
        tuples.add(toTuple(toValue("batch"), toValue(i.int64)))

      let written = ts.writeAll(tuples)
      check written == 100

      # Bulk take
      let taken = ts.takeAll(toPattern(toValue("batch"), nilValue()))
      check taken.len == 100

    waitFor testMixed()
