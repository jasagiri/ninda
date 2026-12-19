## Ninda CLI - Command-line interface for tuple space operations
##
## Declared with tiers in `spec` below; `ninda --help` shows the everyday
## commands and `ninda --help=all` everything.

import std/[os, strutils, asyncdispatch, options]
import cli_tier
import ./types
import ./distributed/server
import ./distributed/client

const
  DefaultPort = 9999
  Version = "0.1.0"

# Declared only here: --help shows T1, --help=all up to T3, --help=json is for a machine.
const spec = CliSpec(
  name: "ninda", summary: "Tuple Space CLI v" & Version,
  global: @[
    opt("port", t1, "Port of the server (server: where it listens)", value = "<n>",
        default = $DefaultPort, short = 'p'),
    opt("host", t1, "Host of the server (write, read, take)", value = "<host>", default = "localhost"),
    opt("version", t2, "Show version", short = 'v')],
  commands: @[
    cmd("server", t1, "Start a tuple space server"),
    cmd("write", t1, "Write a tuple to the server. Values: 42 -10 (integer), 3.14 (float), \"hello\" (string, use quotes), true false, _ (wildcard, for patterns only)",
        args = "<value>..."),
    cmd("read", t1, "Read a matching tuple (non-blocking). Pattern values as in write",
        args = "<pattern>..."),
    cmd("take", t1, "Take a matching tuple (non-blocking). Pattern values as in write",
        args = "<pattern>...")],
  exits: @[exitCode(0, "done, or help or version was shown"),
           exitCode(1, "the command ran and failed (no values, no server, a port that is not a number)"),
           exitCode(2, "the command line was wrong; nothing was done")])

assertSpec(spec)

proc parseValue(s: string): TupleValue =
  ## Parse a string into a TupleValue
  if s == "_":
    return nilValue()
  if s == "true":
    return boolVal(true)
  if s == "false":
    return boolVal(false)

  # Try integer
  try:
    return intVal(parseInt(s))
  except ValueError:
    discard

  # Try float
  try:
    return floatVal(parseFloat(s))
  except ValueError:
    discard

  # String (strip quotes if present)
  var str = s
  if str.len >= 2 and str[0] == '"' and str[^1] == '"':
    str = str[1..^2]
  return strVal(str)

proc runServer(port: int) {.async.} =
  echo "Starting Ninda server on port ", port, "..."
  let server = newNindaServer(port)
  await server.start()
  echo "Server running. Press Ctrl+C to stop."

  # Keep running
  while true:
    await sleepAsync(1000)

proc runWrite(host: string, port: int, values: seq[string]) {.async.} =
  if values.len == 0:
    echo "Error: No values provided"
    quit(1)

  var tup: Tuple = @[]
  for v in values:
    tup.add(parseValue(v))

  let client = newNindaClient(host, port)
  await client.connect()

  let ts = client.space()
  await ts.writeAsync(tup)

  echo "Wrote: (", values.join(", "), ")"
  client.disconnect()

proc runRead(host: string, port: int, values: seq[string]) {.async.} =
  if values.len == 0:
    echo "Error: No pattern provided"
    quit(1)

  var pattern: Pattern = @[]
  for v in values:
    pattern.add(parseValue(v))

  let client = newNindaClient(host, port)
  await client.connect()

  let ts = client.space()
  let result = await ts.tryReadAsync(pattern)

  if result.isSome:
    var parts: seq[string] = @[]
    for v in result.get():
      case v.kind
      of tvkNil: parts.add("nil")
      of tvkInt: parts.add($v.intVal)
      of tvkFloat: parts.add($v.floatVal)
      of tvkString: parts.add("\"" & v.strVal & "\"")
      of tvkBool: parts.add($v.boolVal)
      of tvkTuple: parts.add("<tuple>")
    echo "Found: (", parts.join(", "), ")"
  else:
    echo "No matching tuple found"

  client.disconnect()

proc runTake(host: string, port: int, values: seq[string]) {.async.} =
  if values.len == 0:
    echo "Error: No pattern provided"
    quit(1)

  var pattern: Pattern = @[]
  for v in values:
    pattern.add(parseValue(v))

  let client = newNindaClient(host, port)
  await client.connect()

  let ts = client.space()
  let result = await ts.tryTakeAsync(pattern)

  if result.isSome:
    var parts: seq[string] = @[]
    for v in result.get():
      case v.kind
      of tvkNil: parts.add("nil")
      of tvkInt: parts.add($v.intVal)
      of tvkFloat: parts.add($v.floatVal)
      of tvkString: parts.add("\"" & v.strVal & "\"")
      of tvkBool: parts.add($v.boolVal)
      of tvkTuple: parts.add("<tuple>")
    echo "Took: (", parts.join(", "), ")"
  else:
    echo "No matching tuple found"

  client.disconnect()

proc intOpt(p: Parsed; name: string; default: int): int =
  ## --name as a number, or the default when it is not given.
  let s = p.get(name)
  if s.len == 0: return default
  try:
    result = parseInt(s)
  except ValueError:
    echo "Error: --", name, " is not a number: ", s
    quit(1)

proc main() =
  let p = spec.handle(commandLineParams())
  if p.has("version"):
    echo "ninda v" & Version
    quit(0)
  let command = p.command
  let port = intOpt(p, "port", DefaultPort)
  let host = p.get("host", "localhost")
  let args = p.positionals

  case command
  of "":
    echo spec.render(hvHuman)
    quit(0)
  of "server":
    waitFor runServer(port)
  of "write":
    waitFor runWrite(host, port, args)
  of "read":
    waitFor runRead(host, port, args)
  of "take":
    waitFor runTake(host, port, args)
  else:
    echo "Unknown command: ", command
    quit(2)

when isMainModule:
  main()
