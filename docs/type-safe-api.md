# Type-Safe API

Using compile-time type checking with Ninda.

## Table of Contents

1. [Overview](#overview)
2. [Defining Typed Tuples](#defining-typed-tuples)
3. [Converting Tuples](#converting-tuples)
4. [Pattern Building](#pattern-building)
5. [Complete Example](#complete-example)
6. [Best Practices](#best-practices)

## Overview

The type-safe API provides compile-time type checking for tuple operations. Instead of using generic `TupleValue` sequences, you define structured types that are automatically converted.

### Benefits

- **Compile-time errors**: Catch type mismatches before runtime
- **IDE support**: Autocomplete and type hints
- **Self-documenting**: Types describe tuple structure
- **Refactoring safety**: Rename fields with confidence

### Import

```nim
import ninda/macros/typed
```

## Defining Typed Tuples

Use the `defineTuple` macro to define typed tuple structures:

### Basic Definition

```nim
defineTuple(Task):
  name: string
  priority: int64
```

This generates:

```nim
# Object type
type Task* = object
  name*: string
  priority*: int64

# Tuple converter
proc toTuple*(obj: Task): Tuple

# Tuple parser
proc fromTuple*(T: typedesc[Task], tup: Tuple): Task

# Pattern builder
proc TaskPattern*(name: Option[string] = none(string),
                  priority: Option[int64] = none(int64)): Pattern
```

### Multiple Fields

```nim
defineTuple(Order):
  orderId: string
  customerId: int64
  total: float64
  shipped: bool

defineTuple(Inventory):
  sku: string
  quantity: int64
  location: string
```

### Supported Types

| Nim Type | TupleValue Kind |
|----------|-----------------|
| `string` | `tvkString` |
| `int64`, `int` | `tvkInt` |
| `float64`, `float` | `tvkFloat` |
| `bool` | `tvkBool` |

## Converting Tuples

### To Tuple (Write)

```nim
defineTuple(Task):
  name: string
  priority: int64

let task = Task(name: "important", priority: 1)

# Convert to generic Tuple
let tup = task.toTuple()
# Result: ("important", 1)

# Write to space
await ts.writeAsync(task.toTuple())
```

### From Tuple (Read)

```nim
# Read from space
let result = await ts.readAsync(TaskPattern())

# Convert to typed object
let task = Task.fromTuple(result)

# Access fields with type safety
echo task.name      # string
echo task.priority  # int64
```

## Pattern Building

The generated `TypePattern` procedure creates patterns with optional fields:

### Match All

```nim
# All fields as wildcards
let p = TaskPattern()
# Result: Pattern(*, *)
```

### Match Specific Field

```nim
# Match specific name, any priority
let p = TaskPattern(name = some("important"))
# Result: Pattern("important", *)

# Match specific priority, any name
let p = TaskPattern(priority = some(1'i64))
# Result: Pattern(*, 1)
```

### Match Multiple Fields

```nim
# Match both fields
let p = TaskPattern(
  name = some("important"),
  priority = some(1'i64)
)
# Result: Pattern("important", 1)
```

### With Order Type

```nim
defineTuple(Order):
  orderId: string
  customerId: int64
  total: float64
  shipped: bool

# Find all unshipped orders for customer 42
let p = OrderPattern(
  customerId = some(42'i64),
  shipped = some(false)
)

# Find all orders over $100
let p = OrderPattern(total = some(100.0))
```

## Complete Example

```nim
import std/[asyncdispatch, options]
import ninda
import ninda/macros/typed

# Define typed tuples
defineTuple(Job):
  jobType: string
  data: int64

defineTuple(Result):
  jobType: string
  output: int64

proc producer(ts: TupleSpace) {.async.} =
  for i in 1..10:
    let job = Job(jobType: "compute", data: i.int64)
    await ts.writeAsync(job.toTuple())
    echo "Produced: ", job

proc consumer(ts: TupleSpace) {.async.} =
  while true:
    # Take any compute job
    let pattern = JobPattern(jobType = some("compute"))
    let raw = await ts.takeAsync(pattern)
    let job = Job.fromTuple(raw)

    # Process and produce result
    let result = Result(
      jobType: job.jobType,
      output: job.data * 2
    )
    await ts.writeAsync(result.toTuple())
    echo "Processed: ", job.data, " -> ", result.output

proc collector(ts: TupleSpace) {.async.} =
  var collected = 0
  while collected < 10:
    # Take any result
    let pattern = ResultPattern(jobType = some("compute"))
    let raw = await ts.takeAsync(pattern)
    let result = Result.fromTuple(raw)
    echo "Collected result: ", result.output
    collected.inc

proc main() {.async.} =
  let manager = newSpaceManager()
  let ts = manager.space()

  # Start workers
  asyncCheck consumer(ts)
  asyncCheck collector(ts)

  # Produce jobs
  await producer(ts)

  await sleepAsync(1000)

waitFor main()
```

## Best Practices

### 1. Use Type Tags

Include a type tag as the first field for indexing:

```nim
# Good - enables efficient lookups
defineTuple(TaskMessage):
  msgType: string  # "task"
  taskId: int64
  data: string

defineTuple(ResultMessage):
  msgType: string  # "result"
  taskId: int64
  output: int64

# Efficient pattern
let p = TaskMessagePattern(msgType = some("task"))
```

### 2. Define Once, Use Everywhere

Define types in a shared module:

```nim
# types.nim
import ninda/macros/typed

defineTuple(Task):
  name: string
  priority: int64

defineTuple(Result):
  taskName: string
  success: bool

# producer.nim
import types
# ...

# consumer.nim
import types
# ...
```

### 3. Validate at Boundaries

Validate when converting from generic tuples:

```nim
proc safeFromTuple(T: typedesc[Task], tup: Tuple): Option[Task] =
  if tup.len != 2:
    return none(Task)
  if tup[0].kind != tvkString or tup[1].kind != tvkInt:
    return none(Task)
  return some(Task.fromTuple(tup))
```

### 4. Use Options for Queries

Leverage optional pattern fields for flexible queries:

```nim
defineTuple(Event):
  source: string
  severity: int64
  message: string

# All events from "server"
let p1 = EventPattern(source = some("server"))

# All critical events (severity >= 5)
let p2 = EventPattern(severity = some(5'i64))

# Specific event
let p3 = EventPattern(
  source = some("server"),
  severity = some(5'i64),
  message = some("shutdown")
)
```

### 5. Combine with Async

Type-safe API works seamlessly with async operations:

```nim
proc processEvents(ts: TupleSpace) {.async.} =
  while true:
    let pattern = EventPattern(severity = some(5'i64))
    let raw = await ts.takeAsync(pattern)
    let event = Event.fromTuple(raw)

    case event.source
    of "server":
      await handleServerEvent(event)
    of "network":
      await handleNetworkEvent(event)
    else:
      echo "Unknown source: ", event.source
```

## Limitations

- Nested tuples not directly supported in macro
- All fields must be provided in order when constructing
- Pattern matching is position-based (not named)

## Next Steps

- [User Guide](./user-guide.md) - Complete feature guide
- [API Reference](./api-reference.md) - Full API documentation
