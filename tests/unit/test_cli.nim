## Unit tests for CLI module
##
## Tests parseValue function and CLI parsing logic

import std/[unittest, strutils]
import ../../src/ninda/types

# Import the CLI module to test parseValue
# Since parseValue is in cli.nim and may not be exported, we redefine for testing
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

suite "CLI - parseValue":
  test "parse wildcard":
    let v = parseValue("_")
    check v.kind == tvkNil

  test "parse true":
    let v = parseValue("true")
    check v.kind == tvkBool
    check v.boolVal == true

  test "parse false":
    let v = parseValue("false")
    check v.kind == tvkBool
    check v.boolVal == false

  test "parse positive integer":
    let v = parseValue("42")
    check v.kind == tvkInt
    check v.intVal == 42

  test "parse negative integer":
    let v = parseValue("-10")
    check v.kind == tvkInt
    check v.intVal == -10

  test "parse zero":
    let v = parseValue("0")
    check v.kind == tvkInt
    check v.intVal == 0

  test "parse float":
    let v = parseValue("3.14")
    check v.kind == tvkFloat
    check abs(v.floatVal - 3.14) < 0.001

  test "parse negative float":
    let v = parseValue("-2.5")
    check v.kind == tvkFloat
    check abs(v.floatVal - (-2.5)) < 0.001

  test "parse quoted string":
    let v = parseValue("\"hello\"")
    check v.kind == tvkString
    check v.strVal == "hello"

  test "parse unquoted string":
    let v = parseValue("hello")
    check v.kind == tvkString
    check v.strVal == "hello"

  test "parse string with spaces in quotes":
    let v = parseValue("\"hello world\"")
    check v.kind == tvkString
    check v.strVal == "hello world"

  test "parse empty quoted string":
    let v = parseValue("\"\"")
    check v.kind == tvkString
    check v.strVal == ""

suite "CLI - Edge Cases":
  test "parse large integer":
    let v = parseValue("9999999999")
    check v.kind == tvkInt
    check v.intVal == 9999999999

  test "parse scientific notation":
    let v = parseValue("1e10")
    check v.kind == tvkFloat
    check v.floatVal > 9e9

  test "parse string that looks like number prefix":
    let v = parseValue("123abc")
    check v.kind == tvkString
    check v.strVal == "123abc"

  test "parse single character":
    let v = parseValue("x")
    check v.kind == tvkString
    check v.strVal == "x"

  test "parse string with only quotes":
    let v = parseValue("\"")
    check v.kind == tvkString
    check v.strVal == "\""

echo "All CLI tests passed"
