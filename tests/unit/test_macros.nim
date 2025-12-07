## Unit tests for type-safe tuple macros
## US7: Type-Safe Tuple API

import std/[unittest, options]
import ../../src/ninda/types
import ../../src/ninda/macros/typed

# Define test tuple types
defineTuple(Task):
  name: string
  priority: int64

defineTuple(Point):
  x: float64
  y: float64

defineTuple(Config):
  enabled: bool
  name: string
  value: int64

suite "defineTuple - Type Generation":
  test "generates object type with fields":
    let task = Task(name: "work", priority: 1)
    check task.name == "work"
    check task.priority == 1

  test "generates type with float fields":
    let point = Point(x: 1.5, y: 2.5)
    check point.x == 1.5
    check point.y == 2.5

  test "generates type with bool fields":
    let config = Config(enabled: true, name: "test", value: 42)
    check config.enabled == true
    check config.name == "test"
    check config.value == 42

suite "defineTuple - toTuple Converter":
  test "converts typed object to Tuple":
    let task = Task(name: "job", priority: 5)
    let tup = task.toTuple()

    check tup.len == 2
    check tup[0].strVal == "job"
    check tup[1].intVal == 5

  test "converts float fields":
    let point = Point(x: 3.14, y: 2.71)
    let tup = point.toTuple()

    check tup.len == 2
    check tup[0].floatVal == 3.14
    check tup[1].floatVal == 2.71

  test "converts bool fields":
    let config = Config(enabled: false, name: "x", value: 0)
    let tup = config.toTuple()

    check tup.len == 3
    check tup[0].boolVal == false
    check tup[1].strVal == "x"
    check tup[2].intVal == 0

suite "defineTuple - fromTuple Parser":
  test "parses Tuple to typed object":
    let tup = @[toValue("task1"), toValue(10'i64)]
    let task = Task.fromTuple(tup)

    check task.name == "task1"
    check task.priority == 10

  test "parses float tuple":
    let tup = @[toValue(1.0), toValue(2.0)]
    let point = Point.fromTuple(tup)

    check point.x == 1.0
    check point.y == 2.0

  test "roundtrip: toTuple -> fromTuple":
    let original = Task(name: "roundtrip", priority: 99)
    let converted = Task.fromTuple(original.toTuple())

    check converted.name == original.name
    check converted.priority == original.priority

suite "defineTuple - Pattern Builder":
  test "creates pattern with all wildcards":
    let pat = TaskPattern()
    check pat.len == 2
    check pat[0].kind == tvkNil
    check pat[1].kind == tvkNil

  test "creates pattern with specific value":
    let pat = TaskPattern(name = some("specific"))
    check pat.len == 2
    check pat[0].strVal == "specific"
    check pat[1].kind == tvkNil

  test "creates pattern with multiple values":
    let pat = TaskPattern(name = some("test"), priority = some(5'i64))
    check pat.len == 2
    check pat[0].strVal == "test"
    check pat[1].intVal == 5

  test "creates float pattern":
    let pat = PointPattern(x = some(1.0))
    check pat.len == 2
    check pat[0].floatVal == 1.0
    check pat[1].kind == tvkNil
