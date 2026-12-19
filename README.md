# Ninda

A Linda-style tuple space implementation in Nim with actor-based concurrency, distributed networking, and type-safe macros.

## Features

- **Core Tuple Space Operations**: write, read, take with blocking and non-blocking variants
- **Pattern Matching**: Wildcard patterns for flexible tuple retrieval
- **Actor Model**: Thread-safe concurrent access via message passing
- **Async Support**: Full async/await API with timeout support
- **Named Spaces**: Multiple isolated tuple spaces
- **Event Notifications**: Subscribe to tuple events (write, take, expire)
- **Bulk Operations**: writeAll, readAll, takeAll for batch processing
- **Tuple Expiration**: TTL-based automatic tuple removal
- **Persistence**: Write-Ahead Log (WAL) for durability
- **Type-Safe Macros**: Compile-time checked tuple operations
- **Distributed Networking**: TCP client/server for remote tuple spaces
- **Supervisor**: Erlang-style fault tolerance with restart strategies
- **CLI Interface**: Command-line tool for server and tuple operations

## Installation

```nim
requires "ninda"
```

## Quick Start

### Programmatic Usage

```nim
import ninda

# Create a tuple space
let ts = newTupleSpace()

# Write a tuple
await ts.writeAsync(toTuple(strVal("task"), intVal(42), boolVal(true)))

# Read a tuple (non-destructive)
let result = await ts.tryReadAsync(toPattern(strVal("task"), nilValue(), nilValue()))
if result.isSome:
  echo "Found: ", result.get()

# Take a tuple (destructive)
let taken = await ts.takeAsync(toPattern(strVal("task"), nilValue(), nilValue()))
```

### Type-Safe Macros

```nim
import ninda/macros/typed

# Define a typed tuple space
typedSpace(TaskSpace):
  Task = (string, int, bool)
  Result = (string, float)

let ts = newTaskSpace()

# Type-checked operations
ts.write(Task, "compute", 42, true)
let task = ts.take(Task, _, _, _)
ts.write(Result, "done", 3.14)
```

### CLI Usage

Start a server:
```bash
ninda server --port 9999
```

Write tuples:
```bash
ninda write "task" 42 true
```

Read tuples:
```bash
ninda read "task" _ _
```

Take tuples:
```bash
ninda take "task" _ _
```

## API Reference

### TupleSpace

```nim
# Core operations
proc writeAsync(ts: TupleSpace, tup: Tuple, expiration: int64 = 0): Future[void]
proc readAsync(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Future[Tuple]
proc takeAsync(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Future[Tuple]

# Non-blocking variants
proc tryReadAsync(ts: TupleSpace, pattern: Pattern): Future[Option[Tuple]]
proc tryTakeAsync(ts: TupleSpace, pattern: Pattern): Future[Option[Tuple]]

# Bulk operations
proc writeAllAsync(ts: TupleSpace, tuples: seq[Tuple]): Future[int]
proc readAllAsync(ts: TupleSpace, pattern: Pattern): Future[seq[Tuple]]
proc takeAllAsync(ts: TupleSpace, pattern: Pattern, limit: int = high(int)): Future[seq[Tuple]]
```

### Pattern Matching

Patterns support exact values and wildcards (`nilValue()`):

```nim
# Match any tuple starting with "task"
let pattern = toPattern(strVal("task"), nilValue(), nilValue())

# Match exact values
let exact = toPattern(strVal("task"), intVal(42), boolVal(true))
```

### Events

```nim
# Subscribe to events
ts.subscribe(TupleWritten, proc(event: TupleEvent) =
  echo "Tuple written: ", event.tuple
)

ts.subscribe(TupleTaken, proc(event: TupleEvent) =
  echo "Tuple taken: ", event.tuple
)

ts.subscribe(TupleExpired, proc(event: TupleEvent) =
  echo "Tuple expired: ", event.tuple
)
```

### Named Spaces

```nim
let manager = newSpaceManager()

# Get or create named spaces
let tasks = manager.space("tasks")
let results = manager.space("results")
```

### Distributed Networking

Server:
```nim
let server = newNindaServer(9999)
await server.start()
```

Client:
```nim
let client = newNindaClient("localhost", 9999)
await client.connect()
let ts = client.space()

await ts.writeAsync(toTuple(strVal("hello"), intVal(42)))
let result = await ts.tryReadAsync(toPattern(strVal("hello"), nilValue()))
```

### Supervisor

```nim
let supervisor = newSupervisor(
  strategy = rsOneForOne,
  intensity = RestartIntensity(maxRestarts: 3, withinMs: 60000)
)

supervisor.addChild(ChildSpec(
  id: "worker1",
  start: proc(): Future[void] = workerProc(),
  restart: rpAlways,
  shutdownTimeout: 5000
))

await supervisor.startAll()
```

## Architecture

```
src/ninda/
  types.nim          # Core types (TupleValue, Tuple, Pattern)
  matching.nim       # Pattern matching logic
  index.nim          # Tuple indexing for fast lookups
  errors.nim         # Exception types

  actor/
    channel.nim      # Thread-safe message channels
    messages.nim     # Actor message definitions
    space.nim        # TupleSpaceActor implementation

  macros/
    typed.nim        # Type-safe tuple macros

  persistence/
    wal.nim          # Write-Ahead Log

  distributed/
    protocol.nim     # Binary wire protocol
    server.nim       # TCP server
    client.nim       # TCP client

  manager.nim        # Named space management
  cli.nim            # Command-line interface
```

## Building

```bash
# Build library
nim c -d:release src/ninda.nim

# Build CLI (needs https://github.com/GodsGolemInc/nim-cli-tier cloned beside this repository)
nim c -d:release src/ninda/cli.nim

# Run tests
nim c -r tests/unit/test_tuple.nim
nim c -r tests/unit/test_matching.nim
nim c -r tests/contract/test_space_api.nim
nim c -r tests/integration/test_distributed_simple.nim
```

## License

MIT
