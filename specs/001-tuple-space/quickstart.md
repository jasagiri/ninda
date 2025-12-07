# Quickstart: Ninda Tuple Space Library

**Feature**: 001-tuple-space
**Date**: 2025-12-07

## Installation

### From Nimble

```bash
nimble install ninda
```

### From Source

```bash
git clone https://github.com/your-org/ninda.git
cd ninda
nimble install
```

## Basic Usage

### Creating a Tuple Space

```nim
import ninda

# Create a space manager (handles multiple named spaces)
let manager = newSpaceManager()

# Get the default space
let space = manager.space()

# Or get a named space
let taskSpace = manager.space("tasks")
```

### Writing Tuples

```nim
import ninda

let space = newSpaceManager().space()

# Write a simple tuple
space.write(toTuple(
  toValue("task"),
  toValue(1'i64),
  toValue("pending")
))

# Write with expiration (auto-removes after 60 seconds)
space.write(
  toTuple(toValue("temp"), toValue("data")),
  expiration = initDuration(seconds = 60)
)
```

### Reading Tuples (Non-Destructive)

```nim
import ninda

let space = newSpaceManager().space()

# Blocking read - waits until a matching tuple exists
let result = space.read(toPattern(
  toValue("task"),
  nil(),  # Wildcard: matches any value
  nil()
))
echo result  # ["task", 1, "pending"]

# Non-blocking read - returns immediately
let maybe = space.tryRead(toPattern(toValue("task"), nil(), nil()))
if maybe.isSome:
  echo "Found: ", maybe.get()
else:
  echo "No match"

# Read all matching tuples
let all = space.readAll(toPattern(toValue("task"), nil(), nil()))
for t in all:
  echo t
```

### Taking Tuples (Destructive)

```nim
import ninda

let space = newSpaceManager().space()

# Blocking take - removes the tuple from space
let task = space.take(toPattern(
  toValue("task"),
  nil(),
  toValue("pending")
))
echo "Got task: ", task

# Non-blocking take
let maybe = space.tryTake(toPattern(toValue("task"), nil(), nil()))
if maybe.isSome:
  echo "Took: ", maybe.get()
```

### Timeouts

```nim
import ninda

let space = newSpaceManager().space()

try:
  # Wait up to 5 seconds for a match
  let result = space.read(
    toPattern(toValue("task"), nil(), nil()),
    timeout = initDuration(seconds = 5)
  )
  echo result
except TimeoutError:
  echo "No matching tuple found within timeout"
```

## Async Usage

```nim
import ninda
import std/asyncdispatch

proc main() {.async.} =
  let space = newSpaceManager().space()

  # Async write
  await space.writeAsync(toTuple(
    toValue("job"),
    toValue(42'i64)
  ))

  # Async take - suspends until match found
  let job = await space.takeAsync(toPattern(
    toValue("job"),
    nil()
  ))
  echo "Processing job: ", job

waitFor main()
```

## Concurrent Producer-Consumer Example

```nim
import ninda
import std/asyncdispatch

proc producer(space: TupleSpace) {.async.} =
  for i in 1..10:
    await space.writeAsync(toTuple(
      toValue("work"),
      toValue(i.int64)
    ))
    echo "Produced: ", i
    await sleepAsync(100)

proc consumer(space: TupleSpace, id: int) {.async.} =
  while true:
    let work = await space.takeAsync(toPattern(
      toValue("work"),
      nil()
    ))
    echo "Consumer ", id, " got: ", work

proc main() {.async.} =
  let space = newSpaceManager().space()

  # Start producer and consumers concurrently
  await all(
    producer(space),
    consumer(space, 1),
    consumer(space, 2)
  )

waitFor main()
```

## Event Notifications

```nim
import ninda

let space = newSpaceManager().space()

# Subscribe to write events for task tuples
let sub = space.subscribe(
  toPattern(toValue("task"), nil(), nil()),
  {evWrite, evTake},
  proc(event: TupleEvent) =
    echo "Event: ", event.eventType, " -> ", event.tuple
)

# Write a tuple - triggers the callback
space.write(toTuple(toValue("task"), toValue(1'i64), toValue("new")))

# Unsubscribe when done
sub.unsubscribe()
```

## Named Spaces

```nim
import ninda

let manager = newSpaceManager()

# Different spaces are isolated
let tasks = manager.space("tasks")
let results = manager.space("results")

tasks.write(toTuple(toValue("work"), toValue(1'i64)))
results.write(toTuple(toValue("done"), toValue(1'i64)))

# This finds nothing - different space
let maybe = results.tryRead(toPattern(toValue("work"), nil()))
assert maybe.isNone
```

## Persistence

```nim
import ninda
import ninda/persistence/file

# Create file-based persistence
let backend = newFileBackend("./data")

# Create manager with persistence
let manager = newSpaceManager(backend)
let space = manager.space()

# Tuples are persisted automatically
space.write(toTuple(toValue("important"), toValue("data")))

# On restart, tuples are restored
# (assuming new process creates manager with same backend path)
```

## Distributed Usage

### Server

```nim
import ninda
import ninda/distributed/server
import std/asyncdispatch

proc main() {.async.} =
  let manager = newSpaceManager()
  let server = newNindaServer(manager, port = 9999)

  echo "Server starting on port 9999..."
  await server.start()

waitFor main()
```

### Client

```nim
import ninda/distributed/client
import std/asyncdispatch

proc main() {.async.} =
  # Connect to remote server
  let client = await connect("localhost", 9999)
  let space = client.space()

  # Use the same API as local space
  await space.writeAsync(toTuple(
    toValue("remote"),
    toValue("tuple")
  ))

  let result = await space.readAsync(toPattern(
    toValue("remote"),
    nil()
  ))
  echo result

  await client.disconnect()

waitFor main()
```

## CLI Usage

```bash
# Start a server
$ ninda server --port 9999 --persist ./data

# In another terminal, write a tuple
$ ninda write '["task", 1, "pending"]' --port 9999
OK

# Read any task
$ ninda read '["task", null, null]' --port 9999
["task", 1, "pending"]

# Take a specific task
$ ninda take '["task", 1, null]' --port 9999 --timeout 5
["task", 1, "pending"]

# Subscribe to events
$ ninda subscribe '["task", null]' --events write --port 9999
EVENT: write ["task", 2, "pending"]
EVENT: write ["task", 3, "running"]
```

## Pattern Matching Examples

```nim
import ninda

let space = newSpaceManager().space()

# Write various tuples
space.write(toTuple(toValue("user"), toValue(1'i64), toValue("alice")))
space.write(toTuple(toValue("user"), toValue(2'i64), toValue("bob")))
space.write(toTuple(toValue("task"), toValue(1'i64), toValue("pending")))

# Match by exact values
let alice = space.read(toPattern(
  toValue("user"),
  toValue(1'i64),
  toValue("alice")
))

# Match with wildcards
let anyUser = space.read(toPattern(
  toValue("user"),
  nil(),  # Any ID
  nil()   # Any name
))

# Get all users
let allUsers = space.readAll(toPattern(
  toValue("user"),
  nil(),
  nil()
))
echo "Found ", allUsers.len, " users"
```

## Error Handling

```nim
import ninda

let space = newSpaceManager().space()

try:
  let result = space.read(
    toPattern(toValue("nonexistent"), nil()),
    timeout = initDuration(seconds = 1)
  )
except TimeoutError:
  echo "Timeout: no matching tuple found"
except NindaError as e:
  echo "Error: ", e.msg
```

## Next Steps

- See [API Reference](contracts/api.md) for complete API documentation
- See [Data Model](data-model.md) for entity details
- See [Research](research.md) for design decisions
