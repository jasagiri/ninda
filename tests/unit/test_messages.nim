## Unit tests for Actor Messages module
##
## Tests message creation helpers and message type definitions

import std/[unittest, options]
import ../../src/ninda/types
import ../../src/ninda/actor/channel
import ../../src/ninda/actor/messages

suite "SpaceMessageKind":
  test "all message kinds defined":
    check smkWrite.ord >= 0
    check smkWriteAll.ord >= 0
    check smkRead.ord >= 0
    check smkTake.ord >= 0
    check smkTryRead.ord >= 0
    check smkTryTake.ord >= 0
    check smkReadAll.ord >= 0
    check smkTakeAll.ord >= 0
    check smkSubscribe.ord >= 0
    check smkUnsubscribe.ord >= 0
    check smkExpireCheck.ord >= 0
    check smkGetMetrics.ord >= 0
    check smkClear.ord >= 0

suite "EventType":
  test "event types defined":
    check evWrite.ord >= 0
    check evTake.ord >= 0
    check evExpire.ord >= 0

  test "event types are distinct":
    check evWrite != evTake
    check evTake != evExpire
    check evWrite != evExpire

suite "newWriteMessage":
  test "creates write message":
    let tup: Tuple = @[intVal(1), strVal("test")]
    let (msg, reply) = newWriteMessage(tup)
    check msg.kind == smkWrite
    check msg.writeTuple == tup
    check msg.writeExpiration == 0

  test "creates write message with expiration":
    let tup: Tuple = @[intVal(42)]
    let (msg, reply) = newWriteMessage(tup, 5000)
    check msg.kind == smkWrite
    check msg.writeExpiration == 5000

suite "newReadMessage":
  test "creates read message":
    let pattern: Pattern = @[nilValue(), intVal(10)]
    let (msg, reply) = newReadMessage(pattern)
    check msg.kind == smkRead
    check msg.readPattern == pattern
    check msg.readTimeout == -1

  test "creates read message with timeout":
    let pattern: Pattern = @[strVal("key")]
    let (msg, reply) = newReadMessage(pattern, 3000)
    check msg.kind == smkRead
    check msg.readTimeout == 3000

suite "newTakeMessage":
  test "creates take message":
    let pattern: Pattern = @[strVal("task"), nilValue()]
    let (msg, reply) = newTakeMessage(pattern)
    check msg.kind == smkTake
    check msg.readPattern == pattern
    check msg.readTimeout == -1

  test "creates take message with timeout":
    let pattern: Pattern = @[intVal(0)]
    let (msg, reply) = newTakeMessage(pattern, 1000)
    check msg.kind == smkTake
    check msg.readTimeout == 1000

suite "newTryReadMessage":
  test "creates try-read message":
    let pattern: Pattern = @[nilValue()]
    let (msg, reply) = newTryReadMessage(pattern)
    check msg.kind == smkTryRead
    check msg.tryPattern == pattern

suite "newTryTakeMessage":
  test "creates try-take message":
    let pattern: Pattern = @[boolVal(true)]
    let (msg, reply) = newTryTakeMessage(pattern)
    check msg.kind == smkTryTake
    check msg.tryPattern == pattern

suite "newReadAllMessage":
  test "creates read-all message":
    let pattern: Pattern = @[strVal("prefix"), nilValue()]
    let (msg, reply) = newReadAllMessage(pattern)
    check msg.kind == smkReadAll
    check msg.readAllPattern == pattern

suite "newWriteAllMessage":
  test "creates write-all message":
    let tuples: seq[Tuple] = @[
      @[intVal(1)],
      @[intVal(2)],
      @[intVal(3)]
    ]
    let (msg, reply) = newWriteAllMessage(tuples)
    check msg.kind == smkWriteAll
    check msg.writeTuples.len == 3
    check msg.writeExpirations.len == 0

  test "creates write-all message with expirations":
    let tuples: seq[Tuple] = @[@[intVal(1)], @[intVal(2)]]
    let expirations = @[1000'i64, 2000'i64]
    let (msg, reply) = newWriteAllMessage(tuples, expirations)
    check msg.kind == smkWriteAll
    check msg.writeTuples.len == 2
    check msg.writeExpirations == expirations

suite "newTakeAllMessage":
  test "creates take-all message":
    let pattern: Pattern = @[nilValue()]
    let (msg, reply) = newTakeAllMessage(pattern)
    check msg.kind == smkTakeAll
    check msg.takeAllPattern == pattern
    check msg.takeAllLimit == high(int)

  test "creates take-all message with limit":
    let pattern: Pattern = @[strVal("item")]
    let (msg, reply) = newTakeAllMessage(pattern, 10)
    check msg.kind == smkTakeAll
    check msg.takeAllLimit == 10

suite "newExpireCheckMessage":
  test "creates expire check message":
    let msg = newExpireCheckMessage()
    check msg.kind == smkExpireCheck

suite "newUnsubscribeMessage":
  test "creates unsubscribe message":
    let msg = newUnsubscribeMessage(12345'u64)
    check msg.kind == smkUnsubscribe
    check msg.unsubId == 12345'u64

suite "newSubscribeMessage":
  test "creates subscribe message":
    let pattern: Pattern = @[strVal("events"), nilValue()]
    let events = {evWrite, evTake}
    let eventChannel = newBoundedChannel[TupleEvent](10)
    let (msg, idReply) = newSubscribeMessage(pattern, events, eventChannel)
    check msg.kind == smkSubscribe
    check msg.subPattern == pattern
    check msg.subEvents == events

suite "WriteResult":
  test "success result":
    let result = WriteResult(ok: true, entryId: 42)
    check result.ok == true
    check result.entryId == 42

  test "failure result":
    let result = WriteResult(ok: false, entryId: 0)
    check result.ok == false

suite "WriteAllResult":
  test "count result":
    let result = WriteAllResult(count: 5)
    check result.count == 5

  test "zero count result":
    let result = WriteAllResult(count: 0)
    check result.count == 0

echo "All message tests passed"
