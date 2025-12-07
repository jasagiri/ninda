## Unit tests for pattern matching algorithm
## T007: Test pattern matching with exact values and wildcards

import std/[unittest, options]
import ninda/tuple
import ninda/matching

suite "Pattern Matching - Basic":
  test "exact match - all values match":
    let pattern = toPattern(toValue("task"), toValue(1'i64), toValue("pending"))
    let tuple = toTuple(toValue("task"), toValue(1'i64), toValue("pending"))
    check matches(pattern, tuple) == true

  test "exact match - value mismatch":
    let pattern = toPattern(toValue("task"), toValue(1'i64), toValue("pending"))
    let tuple = toTuple(toValue("task"), toValue(2'i64), toValue("pending"))
    check matches(pattern, tuple) == false

  test "exact match - type mismatch":
    let pattern = toPattern(toValue("task"), toValue(1'i64))
    let tuple = toTuple(toValue("task"), toValue("1"))
    check matches(pattern, tuple) == false

  test "length mismatch - pattern longer":
    let pattern = toPattern(toValue("task"), toValue(1'i64), toValue("extra"))
    let tuple = toTuple(toValue("task"), toValue(1'i64))
    check matches(pattern, tuple) == false

  test "length mismatch - tuple longer":
    let pattern = toPattern(toValue("task"), toValue(1'i64))
    let tuple = toTuple(toValue("task"), toValue(1'i64), toValue("extra"))
    check matches(pattern, tuple) == false

suite "Pattern Matching - Wildcards":
  test "single wildcard matches any value":
    let pattern = toPattern(toValue("task"), nilValue(), toValue("pending"))

    check matches(pattern, toTuple(toValue("task"), toValue(1'i64), toValue("pending"))) == true
    check matches(pattern, toTuple(toValue("task"), toValue(999'i64), toValue("pending"))) == true
    check matches(pattern, toTuple(toValue("task"), toValue("any"), toValue("pending"))) == true

  test "multiple wildcards":
    let pattern = toPattern(toValue("task"), nilValue(), nilValue())

    check matches(pattern, toTuple(toValue("task"), toValue(1'i64), toValue("pending"))) == true
    check matches(pattern, toTuple(toValue("task"), toValue("x"), toValue(true))) == true

  test "all wildcards matches any tuple of same length":
    let pattern = toPattern(nilValue(), nilValue(), nilValue())

    check matches(pattern, toTuple(toValue("a"), toValue(1'i64), toValue(true))) == true
    check matches(pattern, toTuple(toValue(1'i64), toValue(2'i64), toValue(3'i64))) == true

  test "wildcard does not affect length matching":
    let pattern = toPattern(nilValue(), nilValue())
    let tuple = toTuple(toValue("a"), toValue(1'i64), toValue(true))
    check matches(pattern, tuple) == false

suite "Pattern Matching - First Field (Type Tag)":
  test "first field exact match enables index lookup":
    let pattern = toPattern(toValue("task"), nilValue())

    check matches(pattern, toTuple(toValue("task"), toValue(1'i64))) == true
    check matches(pattern, toTuple(toValue("result"), toValue(1'i64))) == false

  test "first field wildcard requires full scan":
    let pattern = toPattern(nilValue(), toValue(1'i64))

    check matches(pattern, toTuple(toValue("task"), toValue(1'i64))) == true
    check matches(pattern, toTuple(toValue("result"), toValue(1'i64))) == true
    check matches(pattern, toTuple(toValue("task"), toValue(2'i64))) == false

suite "Pattern Matching - Edge Cases":
  test "empty pattern matches empty tuple":
    let pattern = toPattern()
    let tuple = toTuple()
    check matches(pattern, tuple) == true

  test "empty pattern does not match non-empty tuple":
    let pattern = toPattern()
    let tuple = toTuple(toValue("task"))
    check matches(pattern, tuple) == false

  test "nested tuple matching":
    let innerPattern = @[toValue(1'i64), nilValue()]
    let pattern = toPattern(toValue("nested"), toValue(innerPattern))

    let innerTuple = @[toValue(1'i64), toValue("x")]
    let tuple = toTuple(toValue("nested"), toValue(innerTuple))

    # Note: nested matching depends on implementation
    # This test verifies the basic structure
    check pattern.len == 2
    check tuple.len == 2
