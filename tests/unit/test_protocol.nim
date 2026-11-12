## Unit tests for distributed protocol
##
## Tests wire protocol message serialization/deserialization

import std/[unittest]
import ../../src/ninda/types
import ../../src/ninda/distributed/protocol

suite "Protocol - Message Types":
  test "all message types defined":
    check mtWrite.ord >= 0
    check mtRead.ord >= 0
    check mtTake.ord >= 0
    check mtTryRead.ord >= 0
    check mtTryTake.ord >= 0
    check mtReadAll.ord >= 0
    check mtWriteAll.ord >= 0
    check mtTakeAll.ord >= 0
    check mtResultOk.ord >= 0
    check mtResultNone.ord >= 0
    check mtResultError.ord >= 0
    check mtResultTuples.ord >= 0

suite "Protocol - Message Frame Serialization":
  test "serialize write message":
    let msg = ProtocolMessage(
      msgType: mtWrite,
      requestId: 123'u64,
      tupleData: toTuple(strVal("test"), intVal(42))
    )
    let data = msg.serialize()
    # Frame: 4b length + 1b type + 8b requestId + payload
    check data.len >= 13

  test "serialize read message with pattern":
    let msg = ProtocolMessage(
      msgType: mtRead,
      requestId: 456'u64,
      pattern: toPattern(strVal("task"), nilValue()),
      timeout: 5000
    )
    let data = msg.serialize()
    check data.len >= 13

  test "deserialize write message":
    let original = ProtocolMessage(
      msgType: mtWrite,
      requestId: 789'u64,
      tupleData: toTuple(strVal("hello"), intVal(123))
    )
    let data = original.serialize()
    let (msg, bytesRead) = deserializeMessage(data)
    check msg.msgType == mtWrite
    check msg.requestId == 789'u64
    check msg.tupleData.len == 2
    check bytesRead == data.len

  test "deserialize read message":
    let original = ProtocolMessage(
      msgType: mtRead,
      requestId: 100'u64,
      pattern: toPattern(nilValue(), intVal(42)),
      timeout: 10000
    )
    let data = original.serialize()
    let (msg, _) = deserializeMessage(data)
    check msg.msgType == mtRead
    check msg.requestId == 100'u64
    check msg.pattern.len == 2
    check msg.timeout == 10000

  test "roundtrip preserves data":
    let original = ProtocolMessage(
      msgType: mtTake,
      requestId: 999'u64,
      pattern: toPattern(strVal("job"), nilValue(), nilValue()),
      timeout: -1
    )
    let data = original.serialize()
    let (msg, _) = deserializeMessage(data)
    check msg.pattern.len == original.pattern.len
    check msg.pattern[0] == original.pattern[0]

suite "Protocol - Result Messages":
  test "serialize result ok with tuple":
    let msg = ProtocolMessage(
      msgType: mtResultOk,
      requestId: 1'u64,
      tupleData: toTuple(strVal("result"), intVal(100))
    )
    let data = msg.serialize()
    let (parsed, _) = deserializeMessage(data)
    check parsed.msgType == mtResultOk
    check parsed.tupleData.len == 2

  test "serialize result none":
    let msg = ProtocolMessage(
      msgType: mtResultNone,
      requestId: 2'u64
    )
    let data = msg.serialize()
    let (parsed, _) = deserializeMessage(data)
    check parsed.msgType == mtResultNone
    check parsed.requestId == 2'u64

  test "serialize result error":
    let msg = ProtocolMessage(
      msgType: mtResultError,
      requestId: 3'u64,
      errorMsg: "Connection timeout"
    )
    let data = msg.serialize()
    let (parsed, _) = deserializeMessage(data)
    check parsed.msgType == mtResultError
    check parsed.errorMsg == "Connection timeout"

  test "serialize result tuples":
    let msg = ProtocolMessage(
      msgType: mtResultTuples,
      requestId: 4'u64,
      tuples: @[
        toTuple(strVal("a"), intVal(1)),
        toTuple(strVal("b"), intVal(2)),
        toTuple(strVal("c"), intVal(3))
      ]
    )
    let data = msg.serialize()
    let (parsed, _) = deserializeMessage(data)
    check parsed.msgType == mtResultTuples
    check parsed.tuples.len == 3

suite "Protocol - Bulk Operations":
  test "serialize writeAll message":
    let msg = ProtocolMessage(
      msgType: mtWriteAll,
      requestId: 10'u64,
      tuples: @[
        toTuple(strVal("item1")),
        toTuple(strVal("item2"))
      ]
    )
    let data = msg.serialize()
    let (parsed, _) = deserializeMessage(data)
    check parsed.msgType == mtWriteAll
    check parsed.tuples.len == 2

  test "serialize takeAll message":
    let msg = ProtocolMessage(
      msgType: mtTakeAll,
      requestId: 11'u64,
      pattern: toPattern(nilValue()),
      limit: 50
    )
    let data = msg.serialize()
    let (parsed, _) = deserializeMessage(data)
    check parsed.msgType == mtTakeAll
    check parsed.limit == 50

suite "Protocol - Frame Boundaries":
  test "multiple messages in buffer":
    let msg1 = ProtocolMessage(msgType: mtWrite, requestId: 1, tupleData: toTuple(strVal("a")))
    let msg2 = ProtocolMessage(msgType: mtWrite, requestId: 2, tupleData: toTuple(strVal("b")))

    var buffer = msg1.serialize() & msg2.serialize()

    let (parsed1, bytes1) = deserializeMessage(buffer)
    check parsed1.requestId == 1

    buffer = buffer[bytes1..^1]
    let (parsed2, _) = deserializeMessage(buffer)
    check parsed2.requestId == 2

  test "incomplete frame returns zero bytes":
    let msg = ProtocolMessage(msgType: mtWrite, requestId: 1, tupleData: toTuple(strVal("test")))
    let data = msg.serialize()
    # Truncate the message
    let incomplete = data[0..10]
    let (_, bytesRead) = deserializeMessage(incomplete)
    check bytesRead == 0  # Indicates need more data

suite "Unknown message types":
  test "Given a frame whose type byte names no message type When deserializing Then it is refused":
    var frame = serialize(ProtocolMessage(msgType: mtWrite, requestId: 7))
    frame[4] = char(0x7F)
    expect ValueError:
      discard deserializeMessage(frame)
