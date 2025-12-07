# API Contract: Ninda Tuple Space Library

**Feature**: 001-tuple-space
**Date**: 2025-12-07
**Updated**: 2025-12-07 (Bulk ops, type-safe API, backpressure, supervision, WAL)

## Core API

### Module: ninda

Main library entry point.

#### Types

```nim
type
  TupleValueKind* = enum
    tvkNil, tvkInt, tvkFloat, tvkString, tvkBool, tvkTuple

  TupleValue* = object
    case kind*: TupleValueKind
    of tvkNil: discard
    of tvkInt: intVal*: int64
    of tvkFloat: floatVal*: float64
    of tvkString: strVal*: string
    of tvkBool: boolVal*: bool
    of tvkTuple: tupleVal*: seq[TupleValue]

  Tuple* = seq[TupleValue]
  Pattern* = seq[TupleValue]

  TupleSpace* = ref object
  SpaceManager* = ref object

  NindaError* = object of CatchableError
  TimeoutError* = object of NindaError
  BackpressureError* = object of NindaError
  SupervisorEscalation* = object of NindaError
```

#### Constructors

```nim
# Create tuple values
proc nil*(): TupleValue
proc toValue*(v: int64): TupleValue
proc toValue*(v: float64): TupleValue
proc toValue*(v: string): TupleValue
proc toValue*(v: bool): TupleValue
proc toValue*(v: seq[TupleValue]): TupleValue

# Create tuples
proc toTuple*(values: varargs[TupleValue]): Tuple

# Create pattern (nil = wildcard)
proc toPattern*(values: varargs[TupleValue]): Pattern

# Create space manager with configuration
proc newSpaceManager*(config: SpaceManagerConfig = defaultConfig()): SpaceManager

# Get space by name (auto-creates if not exists)
proc space*(manager: SpaceManager, name: string = ""): TupleSpace
```

#### Core Operations

```nim
# Write tuple to space
# Returns immediately
# Wakes any waiting readers/takers
proc write*(space: TupleSpace, t: Tuple, expiration: Duration = DurationZero)

# Read matching tuple (non-destructive)
# Blocks until match found or timeout
# Raises TimeoutError if timeout expires without match
proc read*(space: TupleSpace, pattern: Pattern,
           timeout: Duration = DurationInfinite): Tuple

# Take matching tuple (destructive)
# Blocks until match found or timeout
# Raises TimeoutError if timeout expires without match
proc take*(space: TupleSpace, pattern: Pattern,
           timeout: Duration = DurationInfinite): Tuple

# Non-blocking read
# Returns none if no match
proc tryRead*(space: TupleSpace, pattern: Pattern): Option[Tuple]

# Non-blocking take
# Returns none if no match
proc tryTake*(space: TupleSpace, pattern: Pattern): Option[Tuple]

# Read all matching tuples
# Returns immediately with all current matches
proc readAll*(space: TupleSpace, pattern: Pattern): seq[Tuple]
```

#### Bulk Operations

```nim
# Write multiple tuples atomically
# All tuples are written in a single actor message
proc writeAll*(space: TupleSpace, tuples: seq[Tuple],
               expirations: seq[Duration] = @[]): int

# Take multiple matching tuples atomically
# Returns up to `limit` matching tuples (default: all)
proc takeAll*(space: TupleSpace, pattern: Pattern,
              limit: int = int.high): seq[Tuple]

# Async bulk operations
proc writeAllAsync*(space: TupleSpace, tuples: seq[Tuple],
                    expirations: seq[Duration] = @[]): Future[int] {.async.}

proc takeAllAsync*(space: TupleSpace, pattern: Pattern,
                   limit: int = int.high): Future[seq[Tuple]] {.async.}
```

#### Async Operations

```nim
# Async versions of core operations
proc writeAsync*(space: TupleSpace, t: Tuple,
                 expiration: Duration = DurationZero): Future[void] {.async.}

proc readAsync*(space: TupleSpace, pattern: Pattern,
                timeout: Duration = DurationInfinite): Future[Tuple] {.async.}

proc takeAsync*(space: TupleSpace, pattern: Pattern,
                timeout: Duration = DurationInfinite): Future[Tuple] {.async.}

proc tryReadAsync*(space: TupleSpace, pattern: Pattern): Future[Option[Tuple]] {.async.}

proc tryTakeAsync*(space: TupleSpace, pattern: Pattern): Future[Option[Tuple]] {.async.}

proc readAllAsync*(space: TupleSpace, pattern: Pattern): Future[seq[Tuple]] {.async.}
```

#### Event Notifications

```nim
type
  EventType* = enum
    evWrite, evTake, evExpire

  TupleEvent* = object
    eventType*: EventType
    tuple*: Tuple
    spaceName*: string
    timestamp*: Time

  EventCallback* = proc(event: TupleEvent) {.gcsafe.}
  Subscription* = ref object

# Subscribe to events
proc subscribe*(space: TupleSpace,
                pattern: Pattern,
                events: set[EventType],
                callback: EventCallback): Subscription

# Unsubscribe
proc unsubscribe*(subscription: Subscription)

# Async event stream (alternative to callbacks)
proc events*(space: TupleSpace,
             pattern: Pattern,
             events: set[EventType]): AsyncIter[TupleEvent]
```

#### Space Management

```nim
# Get tuple count
proc len*(space: TupleSpace): int

# Check if empty
proc isEmpty*(space: TupleSpace): bool

# Clear all tuples
proc clear*(space: TupleSpace)

# Get all space names
proc spaceNames*(manager: SpaceManager): seq[string]

# Get channel metrics
proc metrics*(space: TupleSpace): ChannelMetrics
```

## Type-Safe API

### Module: ninda/macros/typed

```nim
# Define a typed tuple schema at compile time
# Generates: type, toTuple, fromTuple, pattern procs
macro defineTuple*(name: untyped, body: untyped): untyped

# Usage example:
defineTuple(TaskTuple):
  kind: string
  id: int64
  status: string

# Generated API:
type TaskTuple* = object
  kind*: string
  id*: int64
  status*: string

proc toTuple*(t: TaskTuple): Tuple
proc fromTuple*(T: typedesc[TaskTuple], t: Tuple): TaskTuple
proc pattern*(T: typedesc[TaskTuple],
              kind: string = "",
              id: Option[int64] = none(int64),
              status: string = ""): Pattern

# Type-safe operations
proc write*[T](space: TupleSpace, t: T) when T is TypedTuple
proc read*[T](space: TupleSpace, pattern: T.PatternType): T when T is TypedTuple
proc take*[T](space: TupleSpace, pattern: T.PatternType): T when T is TypedTuple
```

### Usage Example

```nim
import ninda
import ninda/macros/typed

defineTuple(TaskTuple):
  kind: string
  id: int64
  status: string

let manager = newSpaceManager()
let space = manager.space()

# Type-safe write - compile-time type checking
let task = TaskTuple(kind: "task", id: 1, status: "pending")
space.write(task)

# Type-safe pattern - wildcards for unspecified fields
let pattern = TaskTuple.pattern(kind = "task")

# Type-safe read - result is TaskTuple, not Tuple
let result = space.read(pattern)
echo result.id      # Strongly typed: int64
echo result.status  # Strongly typed: string
```

## Backpressure API

### Module: ninda/actor/channel

```nim
type
  BackpressureStrategy* = enum
    bpsBlock      # Block sender until space available (default)
    bpsDropOldest # Drop oldest message to make room
    bpsError      # Return error immediately when full

  ChannelConfig* = object
    maxSize*: int                    # Maximum queue capacity
    strategy*: BackpressureStrategy  # How to handle overflow

  ChannelMetrics* = object
    messagesEnqueued*: uint64
    messagesDequeued*: uint64
    backpressureEvents*: uint64
    currentSize*: int

  BoundedChannel*[T] = ref object

# Create bounded channel
proc newBoundedChannel*[T](config: ChannelConfig): BoundedChannel[T]

# Channel operations
proc send*[T](ch: BoundedChannel[T], msg: T): Future[SendResult] {.async.}
proc recv*[T](ch: BoundedChannel[T]): Future[T] {.async.}
proc tryRecv*[T](ch: BoundedChannel[T]): Option[T]
proc trySend*[T](ch: BoundedChannel[T], msg: T): SendResult
proc close*[T](ch: BoundedChannel[T])
proc metrics*[T](ch: BoundedChannel[T]): ChannelMetrics
```

### SpaceManager Configuration

```nim
type
  SpaceManagerConfig* = object
    channelSize*: int                   # Default: 10000
    backpressureStrategy*: BackpressureStrategy  # Default: bpsBlock
    persistence*: PersistenceConfig
    supervision*: SupervisionConfig

proc defaultConfig*(): SpaceManagerConfig
```

## Supervision API

### Module: ninda/actor/supervisor

```nim
type
  RestartStrategy* = enum
    rsOneForOne   # Only restart failed child
    rsOneForAll   # Restart all children if one fails
    rsRestForOne  # Restart failed child and all after it

  RestartPolicy* = enum
    rpAlways      # Always restart on termination
    rpTemporary   # Never restart
    rpTransient   # Restart only on abnormal termination

  RestartIntensity* = object
    maxRestarts*: int      # Max restarts allowed
    withinSeconds*: int    # Time window for counting

  ChildSpec* = object
    id*: string
    start*: proc(): Future[ActorRef]
    restart*: RestartPolicy
    shutdown*: Duration

  Supervisor* = ref object

  SupervisionConfig* = object
    strategy*: RestartStrategy
    intensity*: RestartIntensity

# Create supervisor
proc newSupervisor*(config: SupervisionConfig): Supervisor

# Add child specification
proc addChild*(sup: Supervisor, spec: ChildSpec)

# Start supervision
proc start*(sup: Supervisor): Future[void] {.async.}

# Stop all children gracefully
proc stop*(sup: Supervisor): Future[void] {.async.}

# Get child status
proc childStatus*(sup: Supervisor, id: string): ChildStatus
```

## WAL Persistence API

### Module: ninda/persistence/wal

```nim
type
  WALConfig* = object
    path*: string              # Directory for WAL files
    compactionThreshold*: int  # Bytes before compaction (default: 10MB)
    syncMode*: SyncMode        # When to fsync

  SyncMode* = enum
    smNone       # No sync (fastest, least durable)
    smPeriodic   # Sync every N writes (default)
    smAlways     # Sync every write (slowest, most durable)

  WALBackend* = ref object of PersistenceBackend

# Create WAL-based persistence
proc newWALBackend*(config: WALConfig): WALBackend

# Force immediate fsync
proc flush*(backend: WALBackend): Future[void] {.async.}

# Trigger manual compaction
proc compact*(backend: WALBackend): Future[void] {.async.}

# Get WAL statistics
proc stats*(backend: WALBackend): WALStats

type
  WALStats* = object
    logSize*: int64
    entryCount*: int
    lastCompaction*: Time
    pendingWrites*: int
```

### PersistenceConfig

```nim
type
  PersistenceConfig* = object
    backend*: PersistenceBackendKind
    walConfig*: WALConfig  # Used when backend = pbkWAL

  PersistenceBackendKind* = enum
    pbkNone     # No persistence (default)
    pbkMemory   # In-memory only
    pbkWAL      # Write-ahead log
```

## Distributed API

### Module: ninda/distributed/server

```nim
type
  NindaServer* = ref object

# Create and start server
proc newNindaServer*(manager: SpaceManager, port: int): NindaServer

proc start*(server: NindaServer): Future[void] {.async.}
proc stop*(server: NindaServer): Future[void] {.async.}

# Server info
proc port*(server: NindaServer): int
proc clientCount*(server: NindaServer): int
```

### Module: ninda/distributed/client

```nim
type
  NindaClient* = ref object

# Connect to remote server
proc connect*(host: string, port: int): Future[NindaClient] {.async.}
proc disconnect*(client: NindaClient): Future[void] {.async.}

# Remote space operations (same API as local TupleSpace)
proc space*(client: NindaClient, name: string = ""): RemoteTupleSpace

# RemoteTupleSpace has the same API as TupleSpace
# All operations are async and communicate over network
```

## CLI Interface

### Commands

```bash
# Start server
ninda server [--port PORT] [--persist PATH] [--sync MODE]

# Client operations
ninda write TUPLE [--space NAME] [--expire SECONDS] [--host HOST] [--port PORT]
ninda write-all FILE [--space NAME] [--host HOST] [--port PORT]
ninda read PATTERN [--space NAME] [--timeout SECONDS] [--host HOST] [--port PORT]
ninda take PATTERN [--space NAME] [--timeout SECONDS] [--host HOST] [--port PORT]
ninda try-read PATTERN [--space NAME] [--host HOST] [--port PORT]
ninda try-take PATTERN [--space NAME] [--host HOST] [--port PORT]
ninda read-all PATTERN [--space NAME] [--host HOST] [--port PORT]
ninda take-all PATTERN [--space NAME] [--limit N] [--host HOST] [--port PORT]

# Subscriptions (streaming)
ninda subscribe PATTERN [--space NAME] [--events write,take,expire] [--host HOST] [--port PORT]

# Info and metrics
ninda info [--space NAME] [--host HOST] [--port PORT]
ninda metrics [--host HOST] [--port PORT]
ninda --help
ninda --version
```

### Input/Output Formats

**Tuple/Pattern Format** (JSON array):
```
["string", 123, 45.6, true, null, ["nested"]]
```

**Output Modes**:
- Default: Human-readable
- `--json`: JSON output

**Exit Codes**:
- 0: Success
- 1: General error
- 2: Timeout
- 3: Connection error
- 4: Invalid input
- 5: Backpressure (queue full)

### Examples

```bash
# Write a task tuple
$ ninda write '["task", 1, "pending"]'
OK

# Bulk write from file (one JSON array per line)
$ ninda write-all tasks.jsonl --space tasks
Wrote 100 tuples

# Read any task (blocking)
$ ninda read '["task", null, null]'
["task", 1, "pending"]

# Take all pending tasks (up to 10)
$ ninda take-all '["task", null, "pending"]' --limit 10 --json
{"count": 5, "tuples": [["task", 1, "pending"], ...]}

# Subscribe to write events
$ ninda subscribe '["task", null]' --events write
EVENT: write ["task", 2, "running"]
EVENT: write ["task", 3, "pending"]
^C

# Server with WAL persistence
$ ninda server --port 9999 --persist ./data --sync periodic
Ninda server listening on port 9999
Persistence: WAL at ./data (sync: periodic)

# Get metrics
$ ninda metrics --port 9999 --json
{"spaces": 3, "tuples": 1523, "backpressure_events": 0, "wal_size": 102400}
```

## Error Responses

### Library Exceptions

| Exception | When |
|-----------|------|
| `TimeoutError` | Operation timeout expired |
| `ConnectionError` | Network connection failed |
| `PersistenceError` | Storage backend error |
| `InvalidPatternError` | Malformed pattern |
| `BackpressureError` | Channel full (when strategy = bpsError) |
| `SupervisorEscalation` | Restart limit exceeded |

### CLI Error Output

```json
{"error": "timeout", "message": "No matching tuple found within 5 seconds"}
{"error": "connection", "message": "Failed to connect to localhost:9999"}
{"error": "invalid", "message": "Invalid pattern: expected array"}
{"error": "backpressure", "message": "Channel full, try again later"}
```

## Wire Protocol

### Message Frame

```
[4 bytes: total length (big-endian)]
[1 byte: message type]
[8 bytes: request ID]
[remaining: payload]
```

### Message Types

| Code | Name | Direction | Payload |
|------|------|-----------|---------|
| 0x01 | WRITE | C→S | space_name, tuple, expiration |
| 0x02 | READ | C→S | space_name, pattern, timeout |
| 0x03 | TAKE | C→S | space_name, pattern, timeout |
| 0x04 | TRY_READ | C→S | space_name, pattern |
| 0x05 | TRY_TAKE | C→S | space_name, pattern |
| 0x06 | READ_ALL | C→S | space_name, pattern |
| 0x07 | WRITE_ALL | C→S | space_name, tuples[], expirations[] |
| 0x08 | TAKE_ALL | C→S | space_name, pattern, limit |
| 0x10 | SUBSCRIBE | C→S | space_name, pattern, event_types |
| 0x11 | UNSUBSCRIBE | C→S | subscription_id |
| 0x20 | METRICS | C→S | (empty) |
| 0x80 | RESULT_OK | S→C | tuple (or empty) |
| 0x81 | RESULT_NONE | S→C | (empty) |
| 0x82 | RESULT_ERROR | S→C | error_code, message |
| 0x83 | RESULT_LIST | S→C | count, tuples |
| 0x84 | RESULT_COUNT | S→C | count |
| 0x85 | RESULT_METRICS | S→C | metrics object |
| 0x90 | EVENT | S→C | event_type, tuple, space_name |
