## Ninda CLI - Command-line interface for tuple space operations
##
## Usage:
##   ninda server [--port PORT]      Start a tuple space server
##   ninda write VALUE...            Write a tuple
##   ninda read PATTERN...           Read a matching tuple
##   ninda take PATTERN...           Take a matching tuple
##   ninda --help                    Show help

import std/[os, strutils, parseopt, asyncdispatch, options]
import ./types
import ./distributed/server
import ./distributed/client

const
  DefaultPort = 9999
  Version = "0.1.0"

proc showHelp() =
  echo """
ninda - Tuple Space CLI v""" & Version & """

Usage:
  ninda server [--port PORT]      Start a tuple space server (default: 9999)
  ninda write VALUE...            Write a tuple to the server
  ninda read PATTERN...           Read a matching tuple (non-blocking)
  ninda take PATTERN...           Take a matching tuple (non-blocking)
  ninda --help                    Show this help
  ninda --version                 Show version

Values:
  42, -10         Integer values
  3.14            Float values
  "hello"         String values (use quotes)
  true, false     Boolean values
  _               Wildcard (for patterns only)

Examples:
  ninda server --port 8888
  ninda write "task" 42 true
  ninda read "task" _ _
  ninda take "task" _ _
"""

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

proc main() =
  var
    command = ""
    port = DefaultPort
    host = "localhost"
    args: seq[string] = @[]

  var p = initOptParser(commandLineParams())
  var pendingPort = false
  var pendingHost = false
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdShortOption, cmdLongOption:
      case p.key
      of "help", "h":
        showHelp()
        quit(0)
      of "version", "v":
        echo "ninda v" & Version
        quit(0)
      of "port", "p":
        if p.val.len > 0:
          port = parseInt(p.val)
        else:
          pendingPort = true
      of "host":
        if p.val.len > 0:
          host = p.val
        else:
          pendingHost = true
      else:
        echo "Unknown option: ", p.key
        quit(1)
    of cmdArgument:
      if pendingPort:
        port = parseInt(p.key)
        pendingPort = false
      elif pendingHost:
        host = p.key
        pendingHost = false
      elif command == "":
        command = p.key
      else:
        args.add(p.key)

  case command
  of "":
    showHelp()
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
    showHelp()
    quit(1)

when isMainModule:
  main()
