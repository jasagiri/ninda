# Getting Started

This guide will help you get started with Ninda, a Linda-style tuple space implementation in Nim.

## Prerequisites

- Nim 2.0 or later
- Git (for installation from source)

## Installation

### From Source

```bash
git clone https://github.com/yourusername/ninda.git
cd ninda
```

### As a Nimble Dependency

Add to your `.nimble` file:

```nim
requires "ninda >= 0.1.0"
```

## Quick Start

### 1. Import the Library

```nim
import ninda
```

### 2. Create a Tuple Space

```nim
import std/asyncdispatch
import ninda

proc main() {.async.} =
  let manager = newSpaceManager()
  let ts = manager.space()

  # Your code here

waitFor main()
```

### 3. Basic Operations

```nim
proc example() {.async.} =
  let manager = newSpaceManager()
  let ts = manager.space()

  # Write a tuple
  await ts.writeAsync(toTuple(strVal("task"), intVal(42)))

  # Read a tuple (non-destructive)
  let result = await ts.readAsync(toPattern(strVal("task"), nilValue()))
  echo "Read: ", result

  # Take a tuple (removes from space)
  let taken = await ts.takeAsync(toPattern(strVal("task"), nilValue()))
  echo "Taken: ", taken

waitFor example()
```

## Core Concepts

### Tuples

Tuples are ordered collections of values:

```nim
# Create a tuple with string and integer
let t1 = toTuple(strVal("hello"), intVal(42))

# Create a tuple with multiple types
let t2 = toTuple(strVal("task"), intVal(1), floatVal(3.14), boolVal(true))
```

### Patterns

Patterns are used to match tuples. Use `nilValue()` as a wildcard:

```nim
# Match exact values
let p1 = toPattern(strVal("task"), intVal(42))

# Match with wildcard (any integer)
let p2 = toPattern(strVal("task"), nilValue())

# All wildcards
let p3 = toPattern(nilValue(), nilValue())
```

### Operations

| Operation | Blocking | Removes Tuple | Description |
|-----------|----------|---------------|-------------|
| `write` | No | N/A | Add tuple to space |
| `read` | Yes | No | Find matching tuple |
| `take` | Yes | Yes | Find and remove tuple |
| `tryRead` | No | No | Non-blocking read |
| `tryTake` | No | Yes | Non-blocking take |

## Example: Producer-Consumer

```nim
import std/asyncdispatch
import ninda

proc producer(ts: TupleSpace) {.async.} =
  for i in 1..10:
    await ts.writeAsync(toTuple(strVal("job"), intVal(i)))
    echo "Produced job ", i

proc consumer(ts: TupleSpace, id: string) {.async.} =
  while true:
    let job = await ts.takeAsync(toPattern(strVal("job"), nilValue()))
    echo id, " processing job ", job[1].intVal

proc main() {.async.} =
  let manager = newSpaceManager()
  let ts = manager.space()

  # Start consumers
  asyncCheck consumer(ts, "Worker-1")
  asyncCheck consumer(ts, "Worker-2")

  # Start producer
  await producer(ts)

  # Wait for completion
  await sleepAsync(1000)

waitFor main()
```

## Next Steps

- [User Guide](./user-guide.md) - Complete feature guide
- [API Reference](./api-reference.md) - Detailed API documentation
- [Distributed Guide](./distributed.md) - Multi-node deployment
