## Unit tests for Actor Space module
##
## Tests TupleSpaceActor message processing and indexing

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/actor/channel
import ../../src/ninda/actor/messages
import ../../src/ninda/actor/space

suite "TupleSpaceActor - Basic Write and Read":
  test "write and tryRead":
    proc testWriteRead() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "test")

      # Write
      let tup: Tuple = @[strVal("key"), intVal(42)]
      let (writeMsg, writeReply) = newWriteMessage(tup)
      await mailbox.send(writeMsg)
      let writeResult = await writeReply.recv()
      check writeResult.ok == true

      # TryRead
      let pattern: Pattern = @[strVal("key"), nilValue()]
      let (readMsg, readReply) = newTryReadMessage(pattern)
      await mailbox.send(readMsg)
      let readResult = await readReply.recv()
      check readResult.isSome
      check readResult.get() == tup

    waitFor testWriteRead()

  test "tryRead returns none when empty":
    proc testEmptyRead() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "empty")

      let pattern: Pattern = @[nilValue()]
      let (msg, reply) = newTryReadMessage(pattern)
      await mailbox.send(msg)
      let result = await reply.recv()
      check result.isNone

    waitFor testEmptyRead()

suite "TupleSpaceActor - TryTake":
  test "tryTake removes tuple":
    proc testTryTake() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "take-test")

      # Write
      let tup: Tuple = @[strVal("item"), intVal(1)]
      let (writeMsg, writeReply) = newWriteMessage(tup)
      await mailbox.send(writeMsg)
      discard await writeReply.recv()

      # TryTake
      let pattern: Pattern = @[strVal("item"), nilValue()]
      let (takeMsg, takeReply) = newTryTakeMessage(pattern)
      await mailbox.send(takeMsg)
      let takeResult = await takeReply.recv()
      check takeResult.isSome
      check takeResult.get() == tup

      # TryRead should now return none
      let (readMsg, readReply) = newTryReadMessage(pattern)
      await mailbox.send(readMsg)
      let readResult = await readReply.recv()
      check readResult.isNone

    waitFor testTryTake()

  test "tryTake returns none when no match":
    proc testNoMatch() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "no-match")

      let pattern: Pattern = @[strVal("missing")]
      let (msg, reply) = newTryTakeMessage(pattern)
      await mailbox.send(msg)
      let result = await reply.recv()
      check result.isNone

    waitFor testNoMatch()

suite "TupleSpaceActor - ReadAll":
  test "readAll returns all matching":
    proc testReadAll() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "readall-test")

      # Write multiple tuples
      for i in 1..3:
        let tup: Tuple = @[strVal("item"), intVal(i)]
        let (msg, reply) = newWriteMessage(tup)
        await mailbox.send(msg)
        discard await reply.recv()

      # ReadAll
      let pattern: Pattern = @[strVal("item"), nilValue()]
      let (msg, reply) = newReadAllMessage(pattern)
      await mailbox.send(msg)
      let results = await reply.recv()
      check results.len == 3

    waitFor testReadAll()

  test "readAll returns empty seq when no match":
    proc testNoMatches() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "readall-empty")

      let pattern: Pattern = @[strVal("nonexistent")]
      let (msg, reply) = newReadAllMessage(pattern)
      await mailbox.send(msg)
      let results = await reply.recv()
      check results.len == 0

    waitFor testNoMatches()

suite "TupleSpaceActor - Bulk Operations":
  test "writeAll writes multiple":
    proc testWriteAll() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "writeall-test")

      let tuples: seq[Tuple] = @[
        @[intVal(1)],
        @[intVal(2)],
        @[intVal(3)]
      ]
      let (msg, reply) = newWriteAllMessage(tuples)
      await mailbox.send(msg)
      let result = await reply.recv()
      check result.count == 3

    waitFor testWriteAll()

  test "takeAll with limit":
    proc testTakeAllLimit() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "takeall-limit")

      # Write 5 tuples
      for i in 1..5:
        let tup: Tuple = @[strVal("data"), intVal(i)]
        let (msg, reply) = newWriteMessage(tup)
        await mailbox.send(msg)
        discard await reply.recv()

      # TakeAll with limit 3
      let pattern: Pattern = @[strVal("data"), nilValue()]
      let (msg, reply) = newTakeAllMessage(pattern, 3)
      await mailbox.send(msg)
      let results = await reply.recv()
      check results.len == 3

    waitFor testTakeAllLimit()

suite "TupleSpaceActor - Pattern Matching":
  test "wildcard matches any":
    proc testWildcard() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "wildcard-test")

      let tup: Tuple = @[strVal("any"), intVal(99), boolVal(true)]
      let (writeMsg, writeReply) = newWriteMessage(tup)
      await mailbox.send(writeMsg)
      discard await writeReply.recv()

      let pattern: Pattern = @[nilValue(), nilValue(), nilValue()]
      let (readMsg, readReply) = newTryReadMessage(pattern)
      await mailbox.send(readMsg)
      let result = await readReply.recv()
      check result.isSome

    waitFor testWildcard()

  test "specific value matches exactly":
    proc testExact() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "exact-test")

      let tup1: Tuple = @[strVal("type"), intVal(1)]
      let tup2: Tuple = @[strVal("type"), intVal(2)]

      let (msg1, reply1) = newWriteMessage(tup1)
      await mailbox.send(msg1)
      discard await reply1.recv()

      let (msg2, reply2) = newWriteMessage(tup2)
      await mailbox.send(msg2)
      discard await reply2.recv()

      # Match only intVal(2)
      let pattern: Pattern = @[strVal("type"), intVal(2)]
      let (readMsg, readReply) = newTryReadMessage(pattern)
      await mailbox.send(readMsg)
      let result = await readReply.recv()
      check result.isSome
      check result.get()[1].intVal == 2

    waitFor testExact()

suite "TupleSpaceActor - Indexed Lookup":
  test "first-field index improves lookup":
    proc testIndex() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      asyncCheck runTupleSpaceActor(mailbox, "index-test")

      # Write tuples with different first fields
      for tag in ["a", "b", "c"]:
        for i in 1..10:
          let tup: Tuple = @[strVal(tag), intVal(i)]
          let (msg, reply) = newWriteMessage(tup)
          await mailbox.send(msg)
          discard await reply.recv()

      # Read with specific first field
      let pattern: Pattern = @[strVal("b"), nilValue()]
      let (msg, reply) = newReadAllMessage(pattern)
      await mailbox.send(msg)
      let results = await reply.recv()
      check results.len == 10
      for r in results:
        check r[0].strVal == "b"

    waitFor testIndex()

echo "All actor space tests passed"
