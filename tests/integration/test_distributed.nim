## Integration tests for distributed tuple space
##
## Tests client-server communication and tuple sharing

import std/[unittest, asyncdispatch, options, net]
import ../../src/ninda/types
import ../../src/ninda/distributed/server
import ../../src/ninda/distributed/client

const TestPort = 19999

suite "Distributed - Client-Server Basic":
  var server: NindaServer
  var client: NindaClient

  setup:
    server = newNindaServer(TestPort)
    waitFor server.start()
    client = newNindaClient("localhost", TestPort)
    waitFor client.connect()

  teardown:
    client.disconnect()
    server.stop()

  test "write and read tuple":
    let ts = client.space()

    waitFor ts.writeAsync(toTuple(strVal("task"), intVal(1)))

    let result = waitFor ts.readAsync(toPattern(strVal("task"), nilValue()))
    check result[0].strVal == "task"
    check result[1].intVal == 1

  test "write and take tuple":
    let ts = client.space()

    waitFor ts.writeAsync(toTuple(strVal("job"), intVal(42)))

    let taken = waitFor ts.takeAsync(toPattern(strVal("job"), nilValue()))
    check taken[1].intVal == 42

    # Tuple should be removed
    let tryResult = waitFor ts.tryReadAsync(toPattern(strVal("job"), nilValue()))
    check tryResult.isNone

  test "tryRead returns none when empty":
    let ts = client.space()

    let result = waitFor ts.tryReadAsync(toPattern(strVal("missing"), nilValue()))
    check result.isNone

  test "tryTake returns none when empty":
    let ts = client.space()

    let result = waitFor ts.tryTakeAsync(toPattern(strVal("missing"), nilValue()))
    check result.isNone

  test "readAll returns matching tuples":
    let ts = client.space()

    waitFor ts.writeAsync(toTuple(strVal("item"), intVal(1)))
    waitFor ts.writeAsync(toTuple(strVal("item"), intVal(2)))
    waitFor ts.writeAsync(toTuple(strVal("item"), intVal(3)))

    let results = waitFor ts.readAllAsync(toPattern(strVal("item"), nilValue()))
    check results.len == 3

suite "Distributed - Multiple Clients":
  var server: NindaServer
  var client1, client2: NindaClient

  setup:
    server = newNindaServer(TestPort + 1)
    waitFor server.start()
    client1 = newNindaClient("localhost", TestPort + 1)
    client2 = newNindaClient("localhost", TestPort + 1)
    waitFor client1.connect()
    waitFor client2.connect()

  teardown:
    client1.disconnect()
    client2.disconnect()
    server.stop()

  test "clients share tuple space":
    let ts1 = client1.space()
    let ts2 = client2.space()

    # Client 1 writes
    waitFor ts1.writeAsync(toTuple(strVal("shared"), intVal(100)))

    # Client 2 reads
    let result = waitFor ts2.readAsync(toPattern(strVal("shared"), nilValue()))
    check result[1].intVal == 100

  test "take atomicity - only one client gets tuple":
    let ts1 = client1.space()
    let ts2 = client2.space()

    waitFor ts1.writeAsync(toTuple(strVal("exclusive"), intVal(1)))

    # Both clients try to take
    let take1 = ts1.tryTakeAsync(toPattern(strVal("exclusive"), nilValue()))
    let take2 = ts2.tryTakeAsync(toPattern(strVal("exclusive"), nilValue()))

    let results = waitFor all(take1, take2)

    # Exactly one should succeed
    var successCount = 0
    if results[0].isSome: inc successCount
    if results[1].isSome: inc successCount
    check successCount == 1

suite "Distributed - Bulk Operations":
  var server: NindaServer
  var client: NindaClient

  setup:
    server = newNindaServer(TestPort + 2)
    waitFor server.start()
    client = newNindaClient("localhost", TestPort + 2)
    waitFor client.connect()

  teardown:
    client.disconnect()
    server.stop()

  test "writeAll writes multiple tuples":
    let ts = client.space()

    let tuples = @[
      toTuple(strVal("batch"), intVal(1)),
      toTuple(strVal("batch"), intVal(2)),
      toTuple(strVal("batch"), intVal(3))
    ]

    let count = waitFor ts.writeAllAsync(tuples)
    check count == 3

    let results = waitFor ts.readAllAsync(toPattern(strVal("batch"), nilValue()))
    check results.len == 3

  test "takeAll takes multiple tuples":
    let ts = client.space()

    for i in 1..5:
      waitFor ts.writeAsync(toTuple(strVal("take"), intVal(i)))

    let taken = waitFor ts.takeAllAsync(toPattern(strVal("take"), nilValue()), 3)
    check taken.len == 3

    let remaining = waitFor ts.readAllAsync(toPattern(strVal("take"), nilValue()))
    check remaining.len == 2

suite "Distributed - Error Handling":
  test "connection refused when server not running":
    let client = newNindaClient("localhost", 19998)
    expect OSError:
      waitFor client.connect()

  test "operation after disconnect fails gracefully":
    var server = newNindaServer(TestPort + 3)
    waitFor server.start()

    var client = newNindaClient("localhost", TestPort + 3)
    waitFor client.connect()

    let ts = client.space()
    waitFor ts.writeAsync(toTuple(strVal("before")))

    client.disconnect()
    server.stop()

    # Operations after disconnect should fail gracefully
    expect NindaConnectionError:
      waitFor ts.writeAsync(toTuple(strVal("after")))
