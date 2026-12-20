# User Guide

Complete guide to using Ninda tuple space features.

## Table of Contents

1. [Basic Operations](#basic-operations)
2. [Async Operations](#async-operations)
3. [Pattern Matching](#pattern-matching)
4. [Named Spaces](#named-spaces)
5. [Bulk Operations](#bulk-operations)
6. [Event Notifications](#event-notifications)
7. [Tuple Expiration](#tuple-expiration)
8. [Persistence](#persistence)
9. [Fault Tolerance](#fault-tolerance)

## Basic Operations

The three fundamental Linda operations form the basis of all tuple space coordination:

```mermaid
flowchart LR
    subgraph Space["Tuple Space"]
        T1["('task', 1)"]
        T2["('task', 2)"]
        T3["('result', 42)"]
    end

    W[write] -->|add| Space
    R[read] -->|copy| Space
    T[take] -->|remove| Space
```

### Creating a Space Manager

```nim
import ninda

let manager = newSpaceManager()
let ts = manager.space()  # Default space
```

### Write (out)

Add a tuple to the space:

```nim
# Async version (recommended)
await ts.writeAsync(toTuple(strVal("task"), intVal(42)))

# With expiration (milliseconds)
await ts.writeAsync(toTuple(strVal("temp"), intVal(1)), expiresAt = now() + 5000)
```

### Read (rd)

Read a tuple without removing it (blocking):

```nim
let pattern = toPattern(strVal("task"), nilValue())
let result = await ts.readAsync(pattern)
echo result[1].intVal  # 42
```

### Take (in)

Read and remove a tuple (blocking):

```nim
let taken = await ts.takeAsync(toPattern(strVal("task"), nilValue()))
# Tuple is now removed from space
```

### TryRead / TryTake

Non-blocking variants:

```nim
let maybeResult = await ts.tryReadAsync(pattern)
if maybeResult.isSome:
  echo "Found: ", maybeResult.get()
else:
  echo "No match found"

let maybeTaken = await ts.tryTakeAsync(pattern)
if maybeTaken.isSome:
  echo "Taken: ", maybeTaken.get()
```

## Async Operations

All operations have async variants that work with Nim's `asyncdispatch`:

```nim
import std/asyncdispatch

proc worker(ts: TupleSpace) {.async.} =
  while true:
    let job = await ts.takeAsync(toPattern(strVal("job"), nilValue()))
    echo "Processing: ", job[1].intVal

proc main() {.async.} =
  let manager = newSpaceManager()
  let ts = manager.space()

  # Start multiple workers
  asyncCheck worker(ts)
  asyncCheck worker(ts)

  # Produce jobs
  for i in 1..100:
    await ts.writeAsync(toTuple(strVal("job"), intVal(i)))

  await sleepAsync(1000)

waitFor main()
```

### Timeouts

Read and take operations support timeouts:

```nim
# Timeout in milliseconds
let result = await ts.readAsync(pattern, timeout = 5000)
# Raises TimeoutError if no match within 5 seconds
```

## Pattern Matching

### Exact Matching

```nim
# Match exact values
let p = toPattern(strVal("task"), intVal(42))
# Only matches ("task", 42)
```

### Wildcards

```nim
# nilValue() matches any value
let p1 = toPattern(strVal("task"), nilValue())
# Matches ("task", 1), ("task", 100), etc.

let p2 = toPattern(nilValue(), nilValue())
# Matches any 2-element tuple
```

### First-Field Indexing

The first field is used as an index key for efficient lookups:

```nim
# Efficient - uses index
let p1 = toPattern(strVal("task"), nilValue())

# Less efficient - full scan
let p2 = toPattern(nilValue(), intVal(42))
```

## Named Spaces

Create isolated spaces for different contexts:

```mermaid
graph TB
    subgraph Manager["SpaceManager"]
        direction LR
        S1["orders"]
        S2["inventory"]
        S3["default"]
    end

    App1[Order Service] --> S1
    App2[Inventory Service] --> S2
    App3[Other] --> S3
```

```nim
let manager = newSpaceManager()

# Get or create named spaces
let orders = manager.space("orders")
let inventory = manager.space("inventory")
let default = manager.space()  # Default space

# Spaces are isolated
await orders.writeAsync(toTuple(strVal("order"), intVal(1)))
await inventory.writeAsync(toTuple(strVal("item"), intVal(100)))

# List all spaces
echo manager.spaceNames()  # @["orders", "inventory", "default"]
```

## Bulk Operations

### WriteAll

Write multiple tuples atomically:

```nim
let tuples = @[
  toTuple(strVal("item"), intVal(1)),
  toTuple(strVal("item"), intVal(2)),
  toTuple(strVal("item"), intVal(3))
]

let count = await ts.writeAllAsync(tuples)
echo "Wrote ", count, " tuples"

# With expirations
let expirations = @[1000'i64, 2000, 3000]
discard await ts.writeAllAsync(tuples, expirations)
```

### TakeAll

Take multiple matching tuples:

```nim
# Take all matching
let all = await ts.takeAllAsync(toPattern(strVal("item"), nilValue()))

# Take with limit
let limited = await ts.takeAllAsync(pattern, limit = 10)
```

### ReadAll

Read all matching tuples:

```nim
let all = await ts.readAllAsync(toPattern(strVal("item"), nilValue()))
for t in all:
  echo t[1].intVal
```

## Event Notifications

Subscribe to tuple space events:

```mermaid
sequenceDiagram
    participant Sub as Subscriber
    participant TS as TupleSpace
    participant Prod as Producer

    Sub->>TS: subscribe(pattern, {evWrite})
    Prod->>TS: write(tuple)
    TS->>Sub: TupleEvent(evWrite, tuple)
    Sub->>Sub: process event
```

```nim
# Subscribe to all writes
let sub = ts.subscribe(
  toPattern(nilValue(), nilValue()),
  {etWrite}
)

# Process events
while true:
  let event = await sub.receive()
  echo "Event: ", event.eventType
  echo "Tuple: ", event.tuple

# Unsubscribe when done
sub.unsubscribe()
```

### Event Types

- `etWrite` - Tuple was written
- `etTake` - Tuple was taken
- `etExpire` - Tuple expired

### Filtered Subscriptions

```nim
# Only task-related events
let sub = ts.subscribe(
  toPattern(strVal("task"), nilValue()),
  {etWrite, etTake}
)
```

## Tuple Expiration

Set expiration time when writing:

```nim
import std/times

# Expires in 5 seconds
let expiresAt = getTime().toUnix() * 1000 + 5000
await ts.writeAsync(toTuple(strVal("temp"), intVal(1)), expiresAt)

# Never expires (default)
await ts.writeAsync(toTuple(strVal("permanent"), intVal(2)))
```

## Persistence

Enable WAL (Write-Ahead Log) for durability:

```nim
let manager = newSpaceManager(
  walPath = "/path/to/data.wal"
)

# All writes are persisted
await ts.writeAsync(toTuple(strVal("important"), intVal(42)))

# Data survives restarts
```

### Recovery

Data is automatically recovered on restart, each tuple in the space it was written to.
After a crash, what was written since the last `manager.flush()` may be missing:

```nim
# Previous data is restored
let manager = newSpaceManager(walPath = "/path/to/data.wal")
let ts = manager.space()

# Previous tuples are available
let result = await ts.readAsync(toPattern(strVal("important"), nilValue()))
```

### Compaction

Compact the WAL to remove taken tuples:

```nim
await manager.compact()
```

## Fault Tolerance

Ninda provides fault-tolerant worker systems using tuple space based monitoring.

```mermaid
graph TB
    subgraph SupervisedSystem
        SV[Supervisor<br/>Restart Strategy]
        MON[WorkerMonitor<br/>Heartbeat Detection]
        TS["TupleSpace<br/>('_heartbeat', id, ts)"]

        SV --> MON
        MON --> TS
    end

    W1[Worker 1] -.->|heartbeat| TS
    W2[Worker 2] -.->|heartbeat| TS
    W3[Worker 3] -.->|heartbeat| TS

    MON -->|dead detected| SV
    SV -->|restart| W1
```

### SupervisedSystem

Create a supervised worker system with automatic heartbeat monitoring and restart:

```nim
import std/asyncdispatch
import ninda
import ninda/actor/supervised

proc main() {.async.} =
  let manager = newSpaceManager()
  let tasks = manager.space("tasks")
  let results = manager.space("results")

  # Create supervised system with custom config
  let sys = newSupervisedSystem(manager, SupervisedWorkerConfig(
    supervisor: (
      strategy: rsOneForOne,  # Restart only failed worker
      intensity: RestartIntensity(maxRestarts: 3, withinMs: 60_000)
    ),
    monitor: MonitorConfig(
      heartbeatInterval: 1000,
      suspectThreshold: 2,
      deadThreshold: 3,
      checkInterval: 500
    ),
    heartbeatInterval: 500
  ))

  # Add workers - heartbeat is automatic
  for i in 1..3:
    sys.addWorker(SupervisedWorker(
      id: "worker-" & $i,
      task: proc(): Future[void] {.async.} =
        let task = await tasks.tryTakeAsync(
          toPattern(strVal("task"), nilValue())
        )
        if task.isSome:
          let taskId = task.get()[1].intVal
          await results.writeAsync(
            toTuple(strVal("result"), intVal(taskId * 2))
          ),
      restart: rpAlways,
      shutdownTimeout: 5000
    ))

  # Start the system
  await sys.start()

  # Check worker states
  let states = sys.getWorkerStates()
  for id, state in states:
    echo id, ": ", state

  # Stop when done
  await sys.stop()

waitFor main()
```

### Manual Heartbeat Monitoring

For more control, use WorkerMonitor directly:

```nim
import ninda/actor/monitor

let manager = newSpaceManager()
let space = manager.space("heartbeats")

# Create monitor
let mon = newWorkerMonitor(space, MonitorConfig(
  heartbeatInterval: 1000,
  suspectThreshold: 2,
  deadThreshold: 3,
  checkInterval: 500
))

# Register workers
mon.registerWorker("worker-1")

# Set callback for dead workers
mon.onWorkerDead = proc(workerId: string) {.async.} =
  echo "Worker ", workerId, " is dead - restart it"

# Workers send heartbeats
proc worker() {.async.} =
  while true:
    await space.sendHeartbeat("worker-1")
    # Do work...
    await sleepAsync(500)

# Start monitoring
asyncCheck mon.start()
```

### Restart Strategies

| Strategy | Description |
|----------|-------------|
| `rsOneForOne` | Restart only the failed worker |
| `rsOneForAll` | Restart all workers when one fails |
| `rsRestForOne` | Restart failed worker and all started after it |

### Restart Policies

| Policy | Description |
|--------|-------------|
| `rpAlways` | Always restart on exit |
| `rpTemporary` | Never restart |
| `rpTransient` | Restart only on abnormal exit |

## Best Practices

### 1. Use Type Tags

Use the first field as a type tag:

```nim
# Good - enables indexing
toTuple(strVal("order"), intVal(id), strVal(customer))
toTuple(strVal("inventory"), intVal(sku), intVal(quantity))

# Less efficient
toTuple(intVal(id), strVal("order"))
```

### 2. Avoid Polling

Use blocking operations instead of polling:

```nim
# Good - blocks efficiently
let job = await ts.takeAsync(jobPattern)

# Bad - wastes CPU
while true:
  let job = await ts.tryTakeAsync(jobPattern)
  if job.isSome:
    break
  await sleepAsync(100)
```

### 3. Use Named Spaces

Separate concerns with named spaces:

```nim
let jobs = manager.space("jobs")
let results = manager.space("results")
let config = manager.space("config")
```

### 4. Handle Timeouts

Always consider timeout scenarios:

```nim
try:
  let result = await ts.readAsync(pattern, timeout = 5000)
  # Process result
except TimeoutError:
  # Handle timeout
  echo "No match found within timeout"
```

## Next Steps

- [Type-Safe API](./type-safe-api.md) - Compile-time type safety
- [Distributed Guide](./distributed.md) - Multi-node deployment
- [API Reference](./api-reference.md) - Complete API
