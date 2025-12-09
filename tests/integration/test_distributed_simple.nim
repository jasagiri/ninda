## Simple distributed component tests (non-network)
## Tests the protocol serialization and local operations

import std/[unittest, options]
import ../../src/ninda/types
import ../../src/ninda/distributed/protocol

suite "Distributed Protocol - Message Types":
  test "write message roundtrip":
    let original = ProtocolMessage(
      msgType: mtWrite,
      requestId: 123,
      tupleData: toTuple(strVal("test"), intVal(42))
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtWrite
    check parsed.requestId == 123
    check parsed.tupleData.len == 2
    check parsed.tupleData[0].strVal == "test"
    check parsed.tupleData[1].intVal == 42

  test "read message with pattern":
    let original = ProtocolMessage(
      msgType: mtRead,
      requestId: 456,
      pattern: toPattern(strVal("task"), nilValue()),
      timeout: 5000
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtRead
    check parsed.pattern.len == 2
    check parsed.timeout == 5000

  test "result ok message":
    let original = ProtocolMessage(
      msgType: mtResultOk,
      requestId: 789,
      tupleData: toTuple(strVal("result"), intVal(100))
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtResultOk
    check parsed.tupleData[1].intVal == 100

  test "result none message":
    let original = ProtocolMessage(
      msgType: mtResultNone,
      requestId: 101
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtResultNone

  test "result error message":
    let original = ProtocolMessage(
      msgType: mtResultError,
      requestId: 102,
      errorMsg: "Test error message"
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtResultError
    check parsed.errorMsg == "Test error message"

suite "Distributed Protocol - Bulk Operations":
  test "writeAll message":
    let tuples = @[
      toTuple(strVal("item1"), intVal(1)),
      toTuple(strVal("item2"), intVal(2)),
      toTuple(strVal("item3"), intVal(3))
    ]

    let original = ProtocolMessage(
      msgType: mtWriteAll,
      requestId: 200,
      tuples: tuples,
      expirations: @[0'i64, 0, 0]
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtWriteAll
    check parsed.tuples.len == 3

  test "takeAll message with limit":
    let original = ProtocolMessage(
      msgType: mtTakeAll,
      requestId: 201,
      pattern: toPattern(nilValue(), nilValue()),
      limit: 10
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtTakeAll
    check parsed.limit == 10

  test "result tuples message":
    let tuples = @[
      toTuple(strVal("result1"), intVal(100)),
      toTuple(strVal("result2"), intVal(200))
    ]

    let original = ProtocolMessage(
      msgType: mtResultTuples,
      requestId: 202,
      tuples: tuples
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.msgType == mtResultTuples
    check parsed.tuples.len == 2

suite "Distributed Protocol - Edge Cases":
  test "empty tuple":
    let original = ProtocolMessage(
      msgType: mtWrite,
      requestId: 300,
      tupleData: toTuple()
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.tupleData.len == 0

  test "large request id":
    let original = ProtocolMessage(
      msgType: mtTryRead,
      requestId: uint64.high,
      pattern: toPattern(strVal("x"))
    )

    let serialized = original.serialize()
    let (parsed, bytesRead) = deserializeMessage(serialized)

    check bytesRead > 0
    check parsed.requestId == uint64.high

  test "incomplete message returns zero":
    let partial = "incomplete"
    let (_, bytesRead) = deserializeMessage(partial)
    check bytesRead == 0

echo "All distributed protocol tests passed"
