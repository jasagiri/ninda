## Unit tests for TupleValue, Tuple, and Pattern types
## T006: Test tuple value creation and type discrimination

import std/[unittest, options]
import ../../src/ninda/types

suite "TupleValue":
  test "create nil value (wildcard)":
    let v = nilValue()
    check v.kind == tvkNil

  test "create int value":
    let v = toValue(42'i64)
    check v.kind == tvkInt
    check v.intVal == 42

  test "create float value":
    let v = toValue(3.14)
    check v.kind == tvkFloat
    check v.floatVal == 3.14

  test "create string value":
    let v = toValue("hello")
    check v.kind == tvkString
    check v.strVal == "hello"

  test "create bool value":
    let v = toValue(true)
    check v.kind == tvkBool
    check v.boolVal == true

  test "create nested tuple value":
    let inner = @[toValue(1'i64), toValue("nested")]
    let v = toValue(inner)
    check v.kind == tvkTuple
    check v.tupleVal.len == 2

  test "equality - same values":
    check toValue(42'i64) == toValue(42'i64)
    check toValue("test") == toValue("test")
    check toValue(true) == toValue(true)

  test "equality - different values":
    check toValue(42'i64) != toValue(43'i64)
    check toValue("test") != toValue("other")

  test "equality - different types":
    check toValue(42'i64) != toValue(42.0)
    check toValue("42") != toValue(42'i64)

suite "Tuple":
  test "create empty tuple":
    let t = toTuple()
    check t.len == 0

  test "create tuple with values":
    let t = toTuple(toValue("task"), toValue(1'i64), toValue("pending"))
    check t.len == 3
    check t[0].strVal == "task"
    check t[1].intVal == 1
    check t[2].strVal == "pending"

  test "create tuple with mixed types":
    let t = toTuple(
      toValue("mixed"),
      toValue(42'i64),
      toValue(3.14),
      toValue(true)
    )
    check t.len == 4
    check t[0].kind == tvkString
    check t[1].kind == tvkInt
    check t[2].kind == tvkFloat
    check t[3].kind == tvkBool

suite "Pattern":
  test "create pattern with exact values":
    let p = toPattern(toValue("task"), toValue(1'i64))
    check p.len == 2
    check p[0].strVal == "task"
    check p[1].intVal == 1

  test "create pattern with wildcards":
    let p = toPattern(toValue("task"), nilValue(), nilValue())
    check p.len == 3
    check p[0].kind == tvkString
    check p[1].kind == tvkNil  # wildcard
    check p[2].kind == tvkNil  # wildcard

  test "create all-wildcard pattern":
    let p = toPattern(nilValue(), nilValue())
    check p.len == 2
    check p[0].kind == tvkNil
    check p[1].kind == tvkNil
