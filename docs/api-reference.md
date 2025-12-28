# API Reference

Complete API documentation for Ninda.

## Table of Contents

1. [Types](#types)
2. [SpaceManager](#spacemanager)
3. [TupleSpace](#tuplespace)
4. [Subscriptions](#subscriptions)
5. [Events](#events)
6. [Errors](#errors)
7. [Actor Module](#actor-module)
   - [Supervisor](#supervisor)
   - [WorkerMonitor](#workermonitor)
   - [SupervisedSystem](#supervisedsystem)

## Types

### TupleValueKind

```nim
type TupleValueKind* = enum
  tvkNil      ## Wildcard for pattern matching
  tvkInt      ## 64-bit integer
  tvkFloat    ## 64-bit float
  tvkString   ## UTF-8 string
  tvkBool     ## Boolean
  tvkTuple    ## Nested tuple (recursive)
```

### TupleValue

```nim
type TupleValue* = object
  case kind*: TupleValueKind
  of tvkNil: discard
  of tvkInt: intVal*: int64
  of tvkFloat: floatVal*: float64
  of tvkString: strVal*: string
  of tvkBool: boolVal*: bool
  of tvkTuple: tupleVal*: seq[TupleValue]
```

### Tuple

```nim
type Tuple* = seq[TupleValue]
```

An ordered sequence of tuple values.

### Pattern

```nim
type Pattern* = seq[TupleValue]
```

A pattern for matching tuples. Use `tvkNil` as wildcard.

### TupleEntry

```nim
type TupleEntry* = object
  id*: uint64
  data*: Tuple
  createdAt*: int64  # Unix timestamp (ms)
  expiresAt*: int64  # 0 = no expiration
```

## Value Constructors

### nilValue

```nim
proc nilValue*(): TupleValue
```

Create a nil/wildcard value for pattern matching.

### intVal

```nim
proc intVal*(v: int64): TupleValue
proc intVal*(v: int): TupleValue
```

Create an integer tuple value.

### floatVal

```nim
proc floatVal*(v: float64): TupleValue
```

Create a float tuple value.

### strVal

```nim
proc strVal*(v: string): TupleValue
```

Create a string tuple value.

### boolVal

```nim
proc boolVal*(v: bool): TupleValue
```

Create a boolean tuple value.

### tupleVal

```nim
proc tupleVal*(v: seq[TupleValue]): TupleValue
```

Create a nested tuple value.

### toTuple

```nim
proc toTuple*(values: varargs[TupleValue]): Tuple
```

Create a tuple from varargs of values.

```nim
let t = toTuple(strVal("task"), intVal(42))
```

### toPattern

```nim
proc toPattern*(values: varargs[TupleValue]): Pattern
```

Create a pattern from varargs of values. Use `nilValue()` for wildcards.

```nim
let p = toPattern(strVal("task"), nilValue())
```

## SpaceManager

### SpaceManagerConfig

```nim
type SpaceManagerConfig* = object
  channelSize*: int    ## Message queue size (default: 10000)
  walPath*: string     ## WAL path (empty = no persistence)
```

### newSpaceManager

```nim
proc newSpaceManager*(config: SpaceManagerConfig = defaultConfig()): SpaceManager
proc newSpaceManager*(walPath: string): SpaceManager
```

Create a new SpaceManager.

```nim
# Basic usage
let manager = newSpaceManager()

# With persistence
let manager = newSpaceManager("/path/to/data.wal")

# With custom config
let config = SpaceManagerConfig(
  channelSize: 50000,
  walPath: "/path/to/data.wal"
)
let manager = newSpaceManager(config)
```

### space

```nim
proc space*(manager: SpaceManager, name: string = ""): TupleSpace
```

Get a TupleSpace handle for the named space. Empty name returns default space.

```nim
let ts = manager.space()           # Default space
let orders = manager.space("orders")  # Named space
```

### spaceNames

```nim
proc spaceNames*(manager: SpaceManager): seq[string]
```

Get all named space names (excluding default).

### shutdown

```nim
proc shutdown*(manager: SpaceManager)
```

Shutdown manager and close WAL.

### flush

```nim
proc flush*(manager: SpaceManager)
```

Flush WAL to disk.

### compact

```nim
proc compact*(manager: SpaceManager)
```

Compact WAL to remove taken entries.

## TupleSpace

### Write Operations

#### writeAsync

```nim
proc writeAsync*(ts: TupleSpace, tup: Tuple, expiration: int64 = 0): Future[void]
```

Write a tuple asynchronously. Expiration is in Unix milliseconds (0 = never expires).

```nim
await ts.writeAsync(toTuple(strVal("task"), intVal(42)))

# With expiration
let expireAt = getTime().toUnix() * 1000 + 5000  # 5 seconds
await ts.writeAsync(toTuple(strVal("temp"), intVal(1)), expireAt)
```

#### write

```nim
proc write*(ts: TupleSpace, tup: Tuple, expiration: int64 = 0)
```

Synchronous wrapper for writeAsync.

#### writeAllAsync

```nim
proc writeAllAsync*(ts: TupleSpace, tuples: seq[Tuple],
                    expirations: seq[int64] = @[]): Future[int]
```

Write multiple tuples atomically. Returns count written.

```nim
let tuples = @[
  toTuple(strVal("item"), intVal(1)),
  toTuple(strVal("item"), intVal(2))
]
let count = await ts.writeAllAsync(tuples)
```

#### writeAll

```nim
proc writeAll*(ts: TupleSpace, tuples: seq[Tuple],
               expirations: seq[int64] = @[]): int
```

Synchronous wrapper for writeAllAsync.

### Read Operations

#### readAsync

```nim
proc readAsync*(ts: TupleSpace, pattern: Pattern,
                timeout: int64 = -1): Future[Tuple]
```

Read a matching tuple (non-destructive, blocking). Raises `TimeoutError` if timeout expires.

- `timeout = -1`: Wait forever
- `timeout = 0`: Return immediately
- `timeout > 0`: Wait up to timeout milliseconds

```nim
let result = await ts.readAsync(toPattern(strVal("task"), nilValue()))
```

#### read

```nim
proc read*(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Tuple
```

Synchronous wrapper for readAsync.

#### tryReadAsync

```nim
proc tryReadAsync*(ts: TupleSpace, pattern: Pattern): Future[Option[Tuple]]
```

Non-blocking read. Returns immediately.

```nim
let maybeResult = await ts.tryReadAsync(pattern)
if maybeResult.isSome:
  echo "Found: ", maybeResult.get()
```

#### tryRead

```nim
proc tryRead*(ts: TupleSpace, pattern: Pattern): Option[Tuple]
```

Synchronous wrapper for tryReadAsync.

#### readAllAsync

```nim
proc readAllAsync*(ts: TupleSpace, pattern: Pattern): Future[seq[Tuple]]
```

Read all matching tuples (non-destructive).

```nim
let all = await ts.readAllAsync(toPattern(strVal("item"), nilValue()))
```

#### readAll

```nim
proc readAll*(ts: TupleSpace, pattern: Pattern): seq[Tuple]
```

Synchronous wrapper for readAllAsync.

### Take Operations

#### takeAsync

```nim
proc takeAsync*(ts: TupleSpace, pattern: Pattern,
                timeout: int64 = -1): Future[Tuple]
```

Take a matching tuple (destructive, blocking). Raises `TimeoutError` if timeout expires.

```nim
let taken = await ts.takeAsync(toPattern(strVal("job"), nilValue()))
```

#### take

```nim
proc take*(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Tuple
```

Synchronous wrapper for takeAsync.

#### tryTakeAsync

```nim
proc tryTakeAsync*(ts: TupleSpace, pattern: Pattern): Future[Option[Tuple]]
```

Non-blocking take. Returns immediately.

```nim
let maybeTaken = await ts.tryTakeAsync(pattern)
```

#### tryTake

```nim
proc tryTake*(ts: TupleSpace, pattern: Pattern): Option[Tuple]
```

Synchronous wrapper for tryTakeAsync.

#### takeAllAsync

```nim
proc takeAllAsync*(ts: TupleSpace, pattern: Pattern,
                   limit: int = high(int)): Future[seq[Tuple]]
```

Take all matching tuples up to limit.

```nim
let all = await ts.takeAllAsync(pattern)
let limited = await ts.takeAllAsync(pattern, limit = 10)
```

#### takeAll

```nim
proc takeAll*(ts: TupleSpace, pattern: Pattern,
              limit: int = high(int)): seq[Tuple]
```

Synchronous wrapper for takeAllAsync.

### Utility

#### name

```nim
proc name*(ts: TupleSpace): string
```

Get the space name.

## Subscriptions

### subscribeAsync

```nim
proc subscribeAsync*(ts: TupleSpace, pattern: Pattern,
                     events: set[EventType],
                     bufferSize: int = 100): Future[Subscription]
```

Subscribe to events matching pattern.

```nim
let sub = await ts.subscribeAsync(
  toPattern(strVal("task"), nilValue()),
  {evWrite, evTake}
)
```

### subscribe

```nim
proc subscribe*(ts: TupleSpace, pattern: Pattern,
                events: set[EventType],
                bufferSize: int = 100): Subscription
```

Synchronous wrapper for subscribeAsync.

### unsubscribe

```nim
proc unsubscribe*(sub: Subscription)
```

Unsubscribe from events.

### recvEvent

```nim
proc recvEvent*(sub: Subscription): Future[TupleEvent]
```

Receive next event (blocking).

```nim
let event = await sub.recvEvent()
echo event.eventType, ": ", event.data
```

### tryRecvEvent

```nim
proc tryRecvEvent*(sub: Subscription): Option[TupleEvent]
```

Try to receive event (non-blocking).

### isActive

```nim
proc isActive*(sub: Subscription): bool
```

Check if subscription is still active.

## Events

### EventType

```nim
type EventType* = enum
  evWrite   ## Tuple was written
  evTake    ## Tuple was taken
  evExpire  ## Tuple expired
```

### TupleEvent

```nim
type TupleEvent* = object
  eventType*: EventType
  data*: Tuple
  spaceName*: string
  timestamp*: int64
```

## Errors

### TimeoutError

Raised when read/take operations timeout.

```nim
try:
  let result = await ts.readAsync(pattern, timeout = 5000)
except TimeoutError:
  echo "Operation timed out"
```

### NindaError

Base error type for Ninda-specific errors.

## Actor Module

### Supervisor

```mermaid
graph LR
    subgraph Supervisor
        RS["Restart<br/>Strategy"]
        RI["Restart<br/>Intensity"]
        CS["Child<br/>Specs"]
    end

    F[Failure] --> RS
    RS -->|rsOneForOne| C1[Restart failed only]
    RS -->|rsOneForAll| C2[Restart all]
    RS -->|rsRestForOne| C3[Restart failed + later]
```

Manages child worker restart strategies.

```nim
import ninda/actor/supervisor

# Create supervisor with restart strategy and intensity
let sv = newSupervisor(
  rsOneForOne,  # Restart only the failed child
  RestartIntensity(maxRestarts: 3, withinMs: 60_000)
)

# Add a child
sv.addChild(ChildSpec(
  id: "worker-1",
  start: proc(): Future[void] {.async.} =
    echo "Worker started"
    await sleepAsync(1000),
  restart: rpAlways,
  shutdownTimeout: 5000
))

# Start all children
await sv.startAll()

# Handle child failure
let toRestart = sv.handleChildFailure("worker-1")

# Check intensity limits
if sv.intensityExceeded("worker-1"):
  echo "Too many restarts"
```

#### RestartStrategy

| Strategy | Description |
|----------|-------------|
| `rsOneForOne` | Restart only the failed child |
| `rsOneForAll` | Restart all children on any failure |
| `rsRestForOne` | Restart failed child and children started after it |

#### RestartPolicy

| Policy | Description |
|--------|-------------|
| `rpAlways` | Always restart on exit |
| `rpTemporary` | Never restart |
| `rpTransient` | Restart only on abnormal exit |

### WorkerMonitor

```mermaid
stateDiagram-v2
    [*] --> wsRunning: register
    wsRunning --> wsRunning: heartbeat OK
    wsRunning --> wsSuspected: missed
    wsSuspected --> wsRunning: heartbeat OK
    wsSuspected --> wsDead: threshold
    wsDead --> [*]: callback
```

Tuple space based heartbeat monitoring.

```nim
import ninda/actor/monitor

let manager = newSpaceManager()
let space = manager.space("heartbeats")

# Create monitor with config
let mon = newWorkerMonitor(space, MonitorConfig(
  heartbeatInterval: 1000,
  suspectThreshold: 2,
  deadThreshold: 3,
  checkInterval: 500
))

# Register workers
mon.registerWorker("worker-1")

# Send heartbeat (from worker code)
await space.sendHeartbeat("worker-1")

# Check worker states
await mon.checkWorkers()

# Get worker state
let state = mon.getWorkerState("worker-1")
# Returns: Option[WorkerState] - wsRunning, wsSuspected, or wsDead

# Set callback for dead workers
mon.onWorkerDead = proc(workerId: string) {.async.} =
  echo "Worker ", workerId, " is dead"

# Start monitoring loop
asyncCheck mon.start()

# Stop monitoring
mon.stop()
```

#### WorkerState

| State | Description |
|-------|-------------|
| `wsRunning` | Worker is healthy |
| `wsSuspected` | Missed heartbeat, may be dead |
| `wsDead` | Confirmed dead (multiple missed heartbeats) |

### SupervisedSystem

Integrated Supervisor + WorkerMonitor for fault-tolerant worker systems.

```nim
import ninda/actor/supervised

let manager = newSpaceManager()

# Create supervised system
let sys = newSupervisedSystem(manager, SupervisedWorkerConfig(
  supervisor: (
    strategy: rsOneForOne,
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

# Add workers (heartbeat is automatic)
sys.addWorker(SupervisedWorker(
  id: "worker-1",
  task: proc(): Future[void] {.async.} =
    echo "Processing...",
  restart: rpAlways,
  shutdownTimeout: 5000
))

# Start the system
await sys.start()

# Get worker states
let states = sys.getWorkerStates()
for id, state in states:
  echo id, ": ", state

# Stop the system
await sys.stop()
```

## Complete Example

```nim
import std/asyncdispatch
import ninda

proc main() {.async.} =
  # Create manager with persistence
  let manager = newSpaceManager("/tmp/ninda.wal")
  let ts = manager.space()

  # Subscribe to events
  let sub = await ts.subscribeAsync(
    toPattern(nilValue(), nilValue()),
    {evWrite, evTake}
  )

  # Write tuples
  await ts.writeAsync(toTuple(strVal("task"), intVal(1)))
  await ts.writeAsync(toTuple(strVal("task"), intVal(2)))

  # Process events
  for _ in 0..1:
    let event = await sub.recvEvent()
    echo "Event: ", event.eventType

  # Read with pattern
  let result = await ts.tryReadAsync(toPattern(strVal("task"), nilValue()))
  if result.isSome:
    echo "Found: ", result.get()

  # Take all
  let all = await ts.takeAllAsync(toPattern(strVal("task"), nilValue()))
  echo "Took ", all.len, " tuples"

  # Cleanup
  sub.unsubscribe()
  manager.shutdown()

waitFor main()
```
