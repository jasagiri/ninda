## Integration tests for actor-based tuple space
## T019: Test message passing to TupleSpaceActor

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/actor/channel
import ../../src/ninda/actor/messages
import ../../src/ninda/actor/space

suite "TupleSpaceActor - Message Handling":
  test "actor processes write message":
    proc testActorWrite() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      let actorFut = runTupleSpaceActor(mailbox, "test")

      # Send write message
      let (msg, reply) = newWriteMessage(
        toTuple(toValue("task"), toValue(1'i64))
      )
      await mailbox.send(msg)

      # Wait for reply
      let result = await reply.recv()
      check result.ok

      # Cleanup
      mailbox.close()

    waitFor testActorWrite()

  test "actor processes read message after write":
    proc testActorRead() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      let actorFut = runTupleSpaceActor(mailbox, "test")

      # Write a tuple
      let (writeMsg, writeReply) = newWriteMessage(
        toTuple(toValue("task"), toValue(42'i64))
      )
      await mailbox.send(writeMsg)
      discard await writeReply.recv()

      # Read it back
      let (readMsg, readReply) = newTryReadMessage(
        toPattern(toValue("task"), nilValue())
      )
      await mailbox.send(readMsg)

      let result = await readReply.recv()
      check result.isSome
      check result.get()[1].intVal == 42

      mailbox.close()

    waitFor testActorRead()

  test "actor processes take message":
    proc testActorTake() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      let actorFut = runTupleSpaceActor(mailbox, "test")

      # Write a tuple
      let (writeMsg, writeReply) = newWriteMessage(
        toTuple(toValue("task"), toValue(99'i64))
      )
      await mailbox.send(writeMsg)
      discard await writeReply.recv()

      # Take it
      let (takeMsg, takeReply) = newTryTakeMessage(
        toPattern(toValue("task"), nilValue())
      )
      await mailbox.send(takeMsg)

      let result = await takeReply.recv()
      check result.isSome
      check result.get()[1].intVal == 99

      # Try to take again - should be gone
      let (takeMsg2, takeReply2) = newTryTakeMessage(
        toPattern(toValue("task"), nilValue())
      )
      await mailbox.send(takeMsg2)

      let result2 = await takeReply2.recv()
      check result2.isNone

      mailbox.close()

    waitFor testActorTake()

  test "actor queues waiter when no match":
    proc testActorWaiter() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      let actorFut = runTupleSpaceActor(mailbox, "test")

      # Send read for non-existent tuple (will wait)
      let replyChannel = newBoundedChannel[Option[Tuple]](1)
      let readMsg = SpaceMessage(
        kind: smkRead,
        readPattern: toPattern(toValue("delayed"), nilValue()),
        readTimeout: -1,
        readReply: replyChannel
      )
      await mailbox.send(readMsg)

      # Give actor time to process and register waiter
      await sleepAsync(20)

      # Now write the matching tuple
      let (writeMsg, writeReply) = newWriteMessage(
        toTuple(toValue("delayed"), toValue(123'i64))
      )
      await mailbox.send(writeMsg)
      discard await writeReply.recv()

      # The waiting read should now complete
      let result = await replyChannel.recv()
      check result.isSome
      check result.get()[1].intVal == 123

      mailbox.close()

    waitFor testActorWaiter()

suite "TupleSpaceActor - Concurrency":
  test "multiple writes are processed in order":
    proc testMultipleWrites() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      let actorFut = runTupleSpaceActor(mailbox, "test")

      # Send multiple writes
      for i in 1..5:
        let (msg, reply) = newWriteMessage(
          toTuple(toValue("item"), toValue(i.int64))
        )
        await mailbox.send(msg)
        discard await reply.recv()

      # Read all
      let (readAllMsg, readAllReply) = newReadAllMessage(
        toPattern(toValue("item"), nilValue())
      )
      await mailbox.send(readAllMsg)

      let results = await readAllReply.recv()
      check results.len == 5

      mailbox.close()

    waitFor testMultipleWrites()

  test "concurrent readers get different tuples":
    proc testConcurrentReaders() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      let actorFut = runTupleSpaceActor(mailbox, "test")

      # Write two tuples
      for i in 1..2:
        let (msg, reply) = newWriteMessage(
          toTuple(toValue("work"), toValue(i.int64))
        )
        await mailbox.send(msg)
        discard await reply.recv()

      # Two concurrent takes
      let reply1 = newBoundedChannel[Option[Tuple]](1)
      let reply2 = newBoundedChannel[Option[Tuple]](1)

      await mailbox.send(SpaceMessage(
        kind: smkTake,
        readPattern: toPattern(toValue("work"), nilValue()),
        readTimeout: -1,
        readReply: reply1
      ))

      await mailbox.send(SpaceMessage(
        kind: smkTake,
        readPattern: toPattern(toValue("work"), nilValue()),
        readTimeout: -1,
        readReply: reply2
      ))

      let result1 = await reply1.recv()
      let result2 = await reply2.recv()

      check result1.isSome
      check result2.isSome
      # They should get different tuples
      check result1.get()[1].intVal != result2.get()[1].intVal

      mailbox.close()

    waitFor testConcurrentReaders()

suite "TupleSpaceActor - Index":
  test "first-field indexing improves lookup":
    proc testIndexLookup() {.async.} =
      let mailbox = newBoundedChannel[SpaceMessage](100)
      let actorFut = runTupleSpaceActor(mailbox, "test")

      # Write tuples with different first fields
      for i in 1..100:
        let tag = if i mod 2 == 0: "even" else: "odd"
        let (msg, reply) = newWriteMessage(
          toTuple(toValue(tag), toValue(i.int64))
        )
        await mailbox.send(msg)
        discard await reply.recv()

      # Read with specific first field - should use index
      let (readMsg, readReply) = newReadAllMessage(
        toPattern(toValue("even"), nilValue())
      )
      await mailbox.send(readMsg)

      let results = await readReply.recv()
      check results.len == 50  # Half should be "even"

      mailbox.close()

    waitFor testIndexLookup()
