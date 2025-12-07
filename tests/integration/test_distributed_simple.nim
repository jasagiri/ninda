## Simple distributed test

import std/[asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/distributed/server
import ../../src/ninda/distributed/client

const TestPort = 19997

proc main() {.async.} =
  echo "Starting server..."
  var server = newNindaServer(TestPort)
  await server.start()
  echo "Server started on port ", TestPort

  echo "Connecting client..."
  var client = newNindaClient("localhost", TestPort)
  await client.connect()
  echo "Client connected"

  let ts = client.space()

  echo "Writing tuple..."
  await ts.writeAsync(toTuple(strVal("test"), intVal(42)))
  echo "Tuple written"

  echo "Reading tuple..."
  let result = await ts.tryReadAsync(toPattern(strVal("test"), nilValue()))
  if result.isSome:
    let tup: Tuple = result.get()
    echo "Got tuple with ", tup.len, " elements"
  else:
    echo "No tuple found"

  echo "Cleaning up..."
  client.disconnect()
  server.stop()
  echo "Done"

waitFor main()
