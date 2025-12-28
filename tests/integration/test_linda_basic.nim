## Linda Server/Client protocol tests (non-network)
## Tests protocol serialization, message handling, and API without actual networking

import std/[asyncdispatch, options, unittest]
import ../../src/ninda/types
import ../../src/ninda/distributed/protocol
import ../../src/ninda/manager
import ../../src/ninda/errors

# Test protocol message serialization
suite "Linda Protocol - Serialization":
  test "write message serialization":
    let msg = ProtocolMessage(
      msgType: mtWrite,
      requestId: 42,
      tupleData: toTuple(strVal("hello"), intVal(123))
    )
    let data = msg.serialize()
    let (decoded, bytesRead) = deserializeMessage(data)
    check bytesRead > 0
    check decoded.msgType == mtWrite
    check decoded.requestId == 42
    check decoded.tupleData[0].strVal == "hello"
    check decoded.tupleData[1].intVal == 123

  test "read message serialization":
    let msg = ProtocolMessage(
      msgType: mtRead,
      requestId: 100,
      pattern: toPattern(strVal("test"), nilValue()),
      timeout: 5000
    )
    let data = msg.serialize()
    let (decoded, bytesRead) = deserializeMessage(data)
    check bytesRead > 0
    check decoded.msgType == mtRead
    check decoded.timeout == 5000
    check decoded.pattern[0].strVal == "test"

  test "result ok serialization":
    let msg = ProtocolMessage(
      msgType: mtResultOk,
      requestId: 1,
      tupleData: toTuple(intVal(999))
    )
    let data = msg.serialize()
    let (decoded, bytesRead) = deserializeMessage(data)
    check bytesRead > 0
    check decoded.msgType == mtResultOk
    check decoded.tupleData[0].intVal == 999

  test "result none serialization":
    let msg = ProtocolMessage(
      msgType: mtResultNone,
      requestId: 5
    )
    let data = msg.serialize()
    let (decoded, bytesRead) = deserializeMessage(data)
    check bytesRead > 0
    check decoded.msgType == mtResultNone

  test "result tuples serialization":
    let msg = ProtocolMessage(
      msgType: mtResultTuples,
      requestId: 10,
      tuples: @[
        toTuple(strVal("a"), intVal(1)),
        toTuple(strVal("b"), intVal(2))
      ]
    )
    let data = msg.serialize()
    let (decoded, bytesRead) = deserializeMessage(data)
    check bytesRead > 0
    check decoded.msgType == mtResultTuples
    check decoded.tuples.len == 2

  test "result error serialization":
    let msg = ProtocolMessage(
      msgType: mtResultError,
      requestId: 99,
      errorMsg: "Something went wrong"
    )
    let data = msg.serialize()
    let (decoded, bytesRead) = deserializeMessage(data)
    check bytesRead > 0
    check decoded.msgType == mtResultError
    check decoded.errorMsg == "Something went wrong"

  test "bulk write serialization":
    let msg = ProtocolMessage(
      msgType: mtWriteAll,
      requestId: 7,
      tuples: @[
        toTuple(strVal("x"), intVal(10)),
        toTuple(strVal("y"), intVal(20)),
        toTuple(strVal("z"), intVal(30))
      ],
      expirations: @[1000'i64, 2000'i64, 0'i64]
    )
    let data = msg.serialize()
    let (decoded, bytesRead) = deserializeMessage(data)
    check bytesRead > 0
    check decoded.msgType == mtWriteAll
    check decoded.tuples.len == 3
    check decoded.expirations.len == 3

# Test SpaceManager directly (simulates server-side)
suite "Linda Manager - Operations":
  var manager: SpaceManager

  setup:
    manager = newSpaceManager()

  test "write and read tuple":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("test"), intVal(42)))
    let result = waitFor ts.tryReadAsync(toPattern(strVal("test"), nilValue()))
    check result.isSome
    check result.get()[0].strVal == "test"
    check result.get()[1].intVal == 42

  test "tryRead on empty space":
    let ts = manager.space()
    let result = waitFor ts.tryReadAsync(toPattern(strVal("nonexistent")))
    check result.isNone

  test "tryRead does not remove":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("persist"), intVal(1)))
    let r1 = waitFor ts.tryReadAsync(toPattern(strVal("persist"), nilValue()))
    let r2 = waitFor ts.tryReadAsync(toPattern(strVal("persist"), nilValue()))
    check r1.isSome
    check r2.isSome

  test "tryTake removes tuple":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("temp"), intVal(99)))
    let r1 = waitFor ts.tryTakeAsync(toPattern(strVal("temp"), nilValue()))
    check r1.isSome
    check r1.get()[1].intVal == 99
    let r2 = waitFor ts.tryTakeAsync(toPattern(strVal("temp"), nilValue()))
    check r2.isNone

  test "tryTake on empty space":
    let ts = manager.space()
    let result = waitFor ts.tryTakeAsync(toPattern(strVal("missing")))
    check result.isNone

suite "Linda Manager - Bulk Operations":
  var manager: SpaceManager

  setup:
    manager = newSpaceManager()

  test "writeAll writes multiple":
    let ts = manager.space()
    let tuples = @[
      toTuple(strVal("bulk"), intVal(1)),
      toTuple(strVal("bulk"), intVal(2)),
      toTuple(strVal("bulk"), intVal(3))
    ]
    let count = waitFor ts.writeAllAsync(tuples)
    check count == 3
    let results = waitFor ts.readAllAsync(toPattern(strVal("bulk"), nilValue()))
    check results.len == 3

  test "readAll returns all matches":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("item"), intVal(10)))
    waitFor ts.writeAsync(toTuple(strVal("item"), intVal(20)))
    waitFor ts.writeAsync(toTuple(strVal("other"), intVal(99)))
    let results = waitFor ts.readAllAsync(toPattern(strVal("item"), nilValue()))
    check results.len == 2

  test "readAll returns empty on no match":
    let ts = manager.space()
    let results = waitFor ts.readAllAsync(toPattern(strVal("nomatch")))
    check results.len == 0

  test "takeAll removes all matches":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("batch"), intVal(1)))
    waitFor ts.writeAsync(toTuple(strVal("batch"), intVal(2)))
    let taken = waitFor ts.takeAllAsync(toPattern(strVal("batch"), nilValue()))
    check taken.len == 2
    let remaining = waitFor ts.readAllAsync(toPattern(strVal("batch"), nilValue()))
    check remaining.len == 0

  test "takeAll with limit":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("ltd"), intVal(1)))
    waitFor ts.writeAsync(toTuple(strVal("ltd"), intVal(2)))
    waitFor ts.writeAsync(toTuple(strVal("ltd"), intVal(3)))
    let taken = waitFor ts.takeAllAsync(toPattern(strVal("ltd"), nilValue()), 2)
    check taken.len == 2
    let remaining = waitFor ts.readAllAsync(toPattern(strVal("ltd"), nilValue()))
    check remaining.len == 1

suite "Linda Manager - Pattern Matching":
  var manager: SpaceManager

  setup:
    manager = newSpaceManager()

  test "wildcard matches any":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("user"), strVal("alice"), intVal(25)))
    waitFor ts.writeAsync(toTuple(strVal("user"), strVal("bob"), intVal(30)))
    let results = waitFor ts.readAllAsync(toPattern(strVal("user"), nilValue(), nilValue()))
    check results.len == 2

  test "specific value matches exactly":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("flag"), boolVal(true)))
    waitFor ts.writeAsync(toTuple(strVal("flag"), boolVal(false)))
    let result = waitFor ts.tryReadAsync(toPattern(strVal("flag"), boolVal(true)))
    check result.isSome
    check result.get()[1].boolVal == true

suite "Linda Manager - Value Types":
  var manager: SpaceManager

  setup:
    manager = newSpaceManager()

  test "integer values":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(intVal(12345)))
    let result = waitFor ts.tryReadAsync(toPattern(intVal(12345)))
    check result.isSome

  test "float values":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(floatVal(3.14159)))
    let result = waitFor ts.tryReadAsync(toPattern(nilValue()))
    check result.isSome
    check abs(result.get()[0].floatVal - 3.14159) < 0.0001

  test "boolean values":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(boolVal(true)))
    let result = waitFor ts.tryReadAsync(toPattern(boolVal(true)))
    check result.isSome

  test "string values":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("test string")))
    let result = waitFor ts.tryReadAsync(toPattern(strVal("test string")))
    check result.isSome

  test "nested tuple values":
    let ts = manager.space()
    let nested = tupleVal(@[strVal("inner"), intVal(99)])
    waitFor ts.writeAsync(toTuple(strVal("outer"), nested))
    let result = waitFor ts.tryReadAsync(toPattern(strVal("outer"), nilValue()))
    check result.isSome
    check result.get()[1].kind == tvkTuple

suite "Linda Manager - Multiple Operations":
  var manager: SpaceManager

  setup:
    manager = newSpaceManager()

  test "multiple writes and reads":
    let ts = manager.space()
    for i in 1..10:
      waitFor ts.writeAsync(toTuple(strVal("seq"), intVal(i)))
    let results = waitFor ts.readAllAsync(toPattern(strVal("seq"), nilValue()))
    check results.len == 10

  test "mixed operations":
    let ts = manager.space()
    waitFor ts.writeAsync(toTuple(strVal("a"), intVal(1)))
    waitFor ts.writeAsync(toTuple(strVal("b"), intVal(2)))
    discard waitFor ts.tryTakeAsync(toPattern(strVal("a"), nilValue()))
    waitFor ts.writeAsync(toTuple(strVal("c"), intVal(3)))
    let all = waitFor ts.readAllAsync(toPattern(nilValue(), nilValue()))
    check all.len == 2

echo "All Linda tests passed"
