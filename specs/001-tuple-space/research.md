# Research: Ninda Tuple Space Library

**Feature**: 001-tuple-space
**Date**: 2025-12-07
**Updated**: 2025-12-07 (Actor model adoption)

## Technical Decisions

### 1. Tuple Representation

**Decision**: Use Nim object variants with a `TupleValueKind` enum for heterogeneous tuple elements.

**Rationale**:
- Nim's object variants are the idiomatic way to represent sum types
- Allows type-safe storage of different value types (int, float, string, bool, nested tuples)
- Pattern matching via case statements is built into the language
- Compiler enforces exhaustive matching

**Alternatives Considered**:
- `JsonNode` - Too generic, loses type safety, serialization overhead
- Generic tuples only - Cannot mix types in a single tuple
- `variant` library - External dependency, simpler to use stdlib

**Implementation**:
```nim
type
  TupleValueKind = enum
    tvkNil,      # Wildcard for pattern matching
    tvkInt,
    tvkFloat,
    tvkString,
    tvkBool,
    tvkTuple     # Nested tuple

  TupleValue = object
    case kind: TupleValueKind
    of tvkNil: discard
    of tvkInt: intVal: int64
    of tvkFloat: floatVal: float64
    of tvkString: strVal: string
    of tvkBool: boolVal: bool
    of tvkTuple: tupleVal: seq[TupleValue]

  Tuple = seq[TupleValue]
  Pattern = seq[TupleValue]  # tvkNil means "match any"
```

### 2. Concurrency Model: Actor-Based Architecture

**Decision**: Use Actor model with message passing instead of shared state with locks.

**Rationale**:
- **No shared state** = No locks, no contention, no deadlocks
- **Natural distribution** = Same message passing works locally and over network
- **Horizontal scalability** = Add actors to scale, not bigger locks
- **Simpler reasoning** = Each actor processes messages sequentially
- **Fault isolation** = Actor failure doesn't corrupt shared state
- **Performance** = No lock contention under high concurrency

**Alternatives Considered**:
- Lock-based (std/locks) - Contention bottleneck, hard to distribute, deadlock risk
- Lock-free structures - Complex, error-prone, still shared state
- STM (Software Transactional Memory) - Not available in Nim stdlib

**Architecture**:
```
┌─────────────────────────────────────────────────────────┐
│                    SpaceManagerActor                     │
│  - Routes messages to named TupleSpaceActors            │
│  - Creates new spaces on demand                         │
└──────────────────────┬──────────────────────────────────┘
                       │ routes by space name
        ┌──────────────┼──────────────────┐
        ▼              ▼                  ▼
┌───────────────┐ ┌───────────────┐ ┌───────────────┐
│TupleSpaceActor│ │TupleSpaceActor│ │TupleSpaceActor│
│ (default)     │ │ ("tasks")     │ │ ("results")   │
│               │ │               │ │               │
│ - tuples[]    │ │ - tuples[]    │ │ - tuples[]    │
│ - waiters[]   │ │ - waiters[]   │ │ - waiters[]   │
│ - subs[]      │ │ - subs[]      │ │ - subs[]      │
└───────────────┘ └───────────────┘ └───────────────┘
     No locks!        No locks!        No locks!
```

**Message Types**:
```nim
type
  SpaceMessage = object
    case kind: SpaceMessageKind
    of smkWrite:
      writeTuple: Tuple
      writeExpiration: Option[Duration]
      writeReply: AsyncChannel[WriteResult]
    of smkRead, smkTake:
      pattern: Pattern
      timeout: Option[Duration]
      readReply: AsyncChannel[Option[Tuple]]
    of smkTryRead, smkTryTake:
      tryPattern: Pattern
      tryReply: AsyncChannel[Option[Tuple]]
    of smkReadAll:
      allPattern: Pattern
      allReply: AsyncChannel[seq[Tuple]]
    of smkSubscribe:
      subPattern: Pattern
      subEvents: set[EventType]
      subChannel: AsyncChannel[TupleEvent]
    of smkUnsubscribe:
      subId: uint64
    of smkExpireCheck:
      discard  # Internal timer message
```

**Implementation**:
```nim
proc runSpaceActor(mailbox: AsyncChannel[SpaceMessage]) {.async.} =
  var tuples: seq[TupleEntry]
  var waiters: seq[Waiter]
  var subscriptions: seq[Subscription]

  while true:
    let msg = await mailbox.recv()

    case msg.kind
    of smkWrite:
      # Add tuple, check waiters, notify subscribers
      tuples.add(newEntry(msg.writeTuple, msg.writeExpiration))
      let delivered = tryDeliverToWaiters(waiters, msg.writeTuple)
      if not delivered:
        notifySubscribers(subscriptions, evWrite, msg.writeTuple)
      await msg.writeReply.send(WriteResult(ok: true))

    of smkTake:
      # Try immediate match or register waiter
      let match = findAndRemove(tuples, msg.pattern)
      if match.isSome:
        await msg.readReply.send(match)
      else:
        waiters.add(Waiter(
          pattern: msg.pattern,
          reply: msg.readReply,
          take: true,
          timeout: msg.timeout
        ))
    # ... other cases
```

### 3. Async Integration with Actors

**Decision**: Use `std/asyncdispatch` with async channels for actor communication.

**Rationale**:
- Async channels (`AsyncChannel`) provide non-blocking message passing
- Single-threaded async model avoids GC complexity
- Integrates naturally with network I/O (also async)
- Can scale to multiple OS threads if needed (each thread runs its own event loop)

**Alternatives Considered**:
- std/channels (blocking) - Would block event loop
- chronos - More modern but external dependency
- Multi-threaded actors - More complex, GC considerations

**Implementation Notes**:
```nim
# Async channel for actor mailboxes
type AsyncChannel[T] = ref object
  queue: Deque[T]
  waiters: seq[Future[void]]

proc send[T](ch: AsyncChannel[T], msg: T) {.async.} =
  ch.queue.addLast(msg)
  if ch.waiters.len > 0:
    let waiter = ch.waiters.pop()
    waiter.complete()

proc recv[T](ch: AsyncChannel[T]): Future[T] {.async.} =
  while ch.queue.len == 0:
    let fut = newFuture[void]("recv")
    ch.waiters.add(fut)
    await fut
  return ch.queue.popFirst()
```

### 4. Pattern Matching Algorithm

**Decision**: Linear scan with early termination, optional first-field indexing.

**Rationale**:
- Simple to implement and verify correct
- First-field indexing covers common use case (type tag as first element)
- Scales linearly up to 100k tuples (per spec requirement)
- Can add more sophisticated indexing later if needed

**Alternatives Considered**:
- Full indexing on all fields - Complex, may not improve common cases
- Hash-based matching - Requires exact matches, doesn't support wildcards well
- Trie structures - Over-engineered for initial version

**Implementation Notes**:
```nim
proc matches(pattern: Pattern, tuple: Tuple): bool =
  if pattern.len != tuple.len: return false
  for i in 0..<pattern.len:
    if pattern[i].kind == tvkNil: continue  # Wildcard
    if pattern[i] != tuple[i]: return false
  return true
```

### 5. Persistence Backend Interface

**Decision**: Trait-like interface using Nim concepts or method dispatch.

**Rationale**:
- Allows swapping storage without changing core logic
- In-memory backend for testing and ephemeral use
- File backend for durability
- Users can implement custom backends (Redis, SQLite, etc.)

**Alternatives Considered**:
- Compile-time generics only - Less flexible at runtime
- Single implementation - Doesn't meet pluggable requirement

**Implementation**:
```nim
type
  PersistenceBackend = ref object of RootObj

method load(b: PersistenceBackend): seq[Tuple] {.base.} =
  raise newException(CatchableError, "Not implemented")

method save(b: PersistenceBackend, tuple: Tuple) {.base.} =
  raise newException(CatchableError, "Not implemented")

method remove(b: PersistenceBackend, tuple: Tuple) {.base.} =
  raise newException(CatchableError, "Not implemented")

type
  MemoryBackend = ref object of PersistenceBackend
  FileBackend = ref object of PersistenceBackend
    path: string
```

### 6. Distributed Protocol

**Decision**: Simple binary protocol over TCP with length-prefixed messages.

**Rationale**:
- TCP provides reliable, ordered delivery
- Binary format is efficient (avoid JSON/text parsing overhead)
- Length-prefixed framing is simple and robust
- Custom protocol avoids external dependencies
- **Actor model makes this natural**: Remote messages are just serialized actor messages

**Alternatives Considered**:
- HTTP/REST - Too much overhead for coordination primitives
- gRPC - External dependency, code generation complexity
- MessagePack/CBOR - External dependency
- Raw JSON over TCP - Parsing overhead

**Message Format**:
```
[4 bytes: message length][1 byte: message type][payload]
```

**Message Types**:
- WRITE, READ, TAKE, TRY_READ, TRY_TAKE, READ_ALL
- RESULT_OK, RESULT_NONE, RESULT_ERROR
- SUBSCRIBE, UNSUBSCRIBE, EVENT

**Distributed Actor Architecture**:
```
┌────────────────┐         ┌────────────────┐
│  Client Node   │   TCP   │  Server Node   │
│                │◄───────►│                │
│ RemoteProxy    │         │ ConnectionActor│
│ Actor          │         │      │         │
└───────┬────────┘         └──────┼─────────┘
        │                         │
   sends SpaceMessage        routes to
   (serialized)              SpaceManagerActor
```

### 7. Expiration Implementation

**Decision**: Timer messages to actor + lazy expiration check on access.

**Rationale**:
- Fits naturally into actor model (timer sends ExpireCheck message)
- Lazy check is simple and always correct
- No background threads needed - just periodic async timer
- Actor processes expiration atomically with other operations

**Alternatives Considered**:
- Timer per tuple - Too many timers, resource intensive
- Only background cleanup - Delayed expiration visible to users
- Only lazy cleanup - Memory grows until access

**Implementation Notes**:
```nim
proc scheduleExpirationCheck(actor: ActorRef, interval: Duration) {.async.} =
  while true:
    await sleepAsync(interval.inMilliseconds)
    await actor.send(SpaceMessage(kind: smkExpireCheck))

# Inside actor loop:
of smkExpireCheck:
  let now = getTime()
  var expired: seq[Tuple]
  tuples.keepItIf:
    if it.expiresAt.isSome and it.expiresAt.get <= now:
      expired.add(it.tuple)
      false
    else:
      true
  for t in expired:
    notifySubscribers(subscriptions, evExpire, t)
```

### 8. Waiter Management (Lost-Tuple Bug Fix)

**Decision**: Actor-based waiter management with reply channels.

**Rationale**:
- Actor model inherently solves the lost-tuple bug
- Each waiter has a reply channel; if client disconnects, channel closes
- Actor can detect closed channels and clean up waiters
- No locks needed - actor processes waiters sequentially

**Why Actor Model Fixes Lost-Tuple Bug**:
```
Lock-based (Rinda):
  1. Client calls take()
  2. Server finds tuple, starts returning
  3. Client thread interrupted
  4. Tuple removed but never delivered = LOST

Actor-based (Ninda):
  1. Client sends TakeMsg with reply channel
  2. Actor finds tuple
  3. Actor sends to reply channel
  4. If channel closed (client gone), send fails
  5. Actor puts tuple back = NOT LOST
```

**Implementation**:
```nim
type
  Waiter = object
    pattern: Pattern
    reply: AsyncChannel[Option[Tuple]]
    take: bool
    registeredAt: Time
    timeout: Option[Duration]

proc tryDeliverToWaiter(w: Waiter, t: Tuple): Future[bool] {.async.} =
  if not matches(w.pattern, t):
    return false

  try:
    await w.reply.send(some(t))
    return true
  except ChannelClosedError:
    # Client disconnected - tuple not consumed
    return false
```

### 9. CLI Design

**Decision**: Single binary with subcommands, JSON and human-readable output.

**Rationale**:
- Follows constitution principle III (CLI Interface)
- Subcommands mirror API operations
- JSON output enables scripting and composition
- Human-readable default for interactive use

**Commands**:
```
ninda server --port 9999
ninda connect --host localhost --port 9999
ninda write '["task", 1, "pending"]'
ninda read '["task", null, null]'
ninda take '["task", 1, null]' --timeout 5
ninda subscribe '["task", null]' --event write
```

**Flags**:
- `--json` - Force JSON output
- `--timeout <seconds>` - Operation timeout
- `--space <name>` - Named space selection

### 10. Error Handling

**Decision**: Use Nim's exception system with typed exceptions.

**Rationale**:
- Idiomatic Nim error handling
- Typed exceptions allow granular catching
- Result types add complexity without clear benefit here

**Exception Hierarchy**:
```nim
type
  NindaError = object of CatchableError
  TimeoutError = object of NindaError
  ConnectionError = object of NindaError
  PersistenceError = object of NindaError
  InvalidPatternError = object of NindaError
```

### 11. First-Field Indexing for Pattern Matching

**Decision**: Index tuples by their first field value for O(n/k) average lookup.

**Rationale**:
- Most tuple space patterns use a "type tag" as the first element (e.g., `("task", ...)`, `("result", ...)`)
- Indexing by first field reduces search space by factor of k (number of unique first values)
- Simple to implement, significant improvement for common patterns
- Falls back to linear scan for wildcard-first patterns

**Alternatives Considered**:
- No indexing (linear scan only) - O(n) for all queries
- Multi-field indexing - Complex, diminishing returns
- Hash-based matching - Doesn't support wildcards

**Implementation**:
```nim
type
  IndexedTupleStore = object
    byFirstField: Table[TupleValue, seq[TupleEntry]]  # Indexed storage
    allTuples: seq[TupleEntry]  # For wildcard-first patterns

proc findMatches(store: IndexedTupleStore, pattern: Pattern): seq[TupleEntry] =
  if pattern.len > 0 and pattern[0].kind != tvkNil:
    # Use index - O(n/k) average
    let candidates = store.byFirstField.getOrDefault(pattern[0], @[])
    return candidates.filterIt(matches(pattern, it.tuple))
  else:
    # Wildcard first field - fall back to linear scan
    return store.allTuples.filterIt(matches(pattern, it.tuple))
```

### 12. Bounded Channels with Backpressure

**Decision**: All AsyncChannels have configurable capacity with backpressure strategies.

**Rationale**:
- Unbounded queues lead to memory exhaustion under load
- Backpressure propagates load information to producers
- Configurable strategies allow different use cases

**Strategies**:
- `Block` - Sender awaits until space available (default)
- `DropOldest` - Remove oldest message to make room
- `Error` - Return error immediately when full

**Implementation**:
```nim
type
  BackpressureStrategy = enum
    bpsBlock, bpsDropOldest, bpsError

  BoundedChannel[T] = ref object
    queue: Deque[T]
    maxSize: int
    strategy: BackpressureStrategy
    sendWaiters: seq[Future[void]]
    recvWaiters: seq[Future[void]]
    metrics: ChannelMetrics

  ChannelMetrics = object
    messagesEnqueued: uint64
    messagesDequeued: uint64
    backpressureEvents: uint64

proc send[T](ch: BoundedChannel[T], msg: T): Future[SendResult] {.async.} =
  if ch.queue.len >= ch.maxSize:
    ch.metrics.backpressureEvents.inc
    case ch.strategy
    of bpsBlock:
      while ch.queue.len >= ch.maxSize:
        let fut = newFuture[void]("send.wait")
        ch.sendWaiters.add(fut)
        await fut
    of bpsDropOldest:
      discard ch.queue.popFirst()
    of bpsError:
      return SendResult(ok: false, error: "Channel full")

  ch.queue.addLast(msg)
  ch.metrics.messagesEnqueued.inc
  wakeReceiver(ch)
  return SendResult(ok: true)
```

### 13. Type-Safe Tuple Macros

**Decision**: Provide compile-time macros for defining typed tuple schemas.

**Rationale**:
- Catches type errors at compile time, not runtime
- Better IDE support (autocomplete, type hints)
- Self-documenting code through schema definitions
- Zero runtime overhead (macros generate optimal code)

**Implementation**:
```nim
# Define a typed tuple schema
defineTuple(TaskTuple):
  kind: string
  id: int64
  status: string

# Macro expands to:
type
  TaskTuple = object
    kind: string
    id: int64
    status: string

proc toTuple(t: TaskTuple): Tuple = ...
proc fromTuple(T: typedesc[TaskTuple], t: Tuple): TaskTuple = ...

# Usage - compile-time type checking
let task = TaskTuple(kind: "task", id: 1, status: "pending")
space.write(task.toTuple())

# Type-safe pattern matching
let pattern = TaskTuple.pattern(kind = "task")  # id and status are wildcards
let result = space.read(pattern).fromTuple(TaskTuple)
echo result.id  # Strongly typed access
```

**Macro Definition**:
```nim
macro defineTuple(name: untyped, body: untyped): untyped =
  # Parse field definitions
  var fields: seq[(string, NimNode)]
  for field in body:
    fields.add((field[0].strVal, field[1]))

  # Generate type definition
  result = quote do:
    type `name` = object
      # ... fields

  # Generate toTuple/fromTuple procs
  # Generate pattern builder
```

### 14. WAL-Based Async Persistence

**Decision**: Use Write-Ahead Log (WAL) with async writes via dedicated actor.

**Rationale**:
- WAL provides durability without blocking main operations
- Append-only writes are fast and crash-safe
- Async actor decouples I/O latency from tuple operations
- Background compaction prevents unbounded log growth

**Architecture**:
```
TupleSpaceActor ──(async)──► PersistenceActor ──(sync)──► WAL File
       │                            │
       │                            ▼
       │                    Background Compaction
       │                            │
       └──────── Recovery ◄─────────┘
```

**WAL Format**:
```
[8 bytes: sequence number]
[1 byte: operation type (WRITE=1, TAKE=2)]
[4 bytes: payload length]
[N bytes: serialized tuple]
[4 bytes: CRC32 checksum]
```

**Implementation**:
```nim
type
  WALEntry = object
    seqNum: uint64
    op: WALOperation
    tuple: Tuple
    checksum: uint32

  PersistenceActor = ref object
    mailbox: BoundedChannel[PersistenceMessage]
    walFile: File
    nextSeqNum: uint64
    pendingWrites: int

proc runPersistenceActor(actor: PersistenceActor) {.async.} =
  while true:
    let msg = await actor.mailbox.recv()
    case msg.kind
    of pmkWrite:
      let entry = WALEntry(
        seqNum: actor.nextSeqNum,
        op: walWrite,
        tuple: msg.tuple,
        checksum: crc32(msg.tuple)
      )
      actor.walFile.write(entry.serialize())
      actor.nextSeqNum.inc
      # Don't wait for fsync - async durability

    of pmkCompact:
      # Read all entries, keep only latest state
      let currentState = rebuildState(actor.walFile)
      actor.walFile.truncate()
      for tuple in currentState:
        actor.walFile.write(WALEntry(op: walWrite, tuple: tuple))
```

### 15. Bulk Operations

**Decision**: Provide atomic batch operations for efficiency.

**Rationale**:
- Single network round-trip for multiple operations
- Atomic execution prevents partial failures
- Reduces message overhead in actor system

**Implementation**:
```nim
# New message types
of smkWriteAll:
  tuples: seq[Tuple]
  expirations: seq[Option[Duration]]
  reply: AsyncChannel[WriteAllResult]

of smkTakeAll:
  pattern: Pattern
  limit: int
  reply: AsyncChannel[seq[Tuple]]

# Actor handling
of smkWriteAll:
  var written: seq[TupleEntry]
  for i, t in msg.tuples:
    let entry = newEntry(t, msg.expirations[i])
    tuples.add(entry)
    written.add(entry)

  # Check waiters for all new tuples
  for entry in written:
    discard tryDeliverToWaiters(waiters, entry.tuple)

  await msg.reply.send(WriteAllResult(count: written.len))

of smkTakeAll:
  var taken: seq[Tuple]
  var remaining = msg.limit
  var i = 0
  while i < tuples.len and remaining > 0:
    if matches(msg.pattern, tuples[i].tuple):
      taken.add(tuples[i].tuple)
      tuples.delete(i)
      remaining.dec
    else:
      i.inc

  await msg.reply.send(taken)
```

### 16. Supervision Tree

**Decision**: Implement Erlang-style supervision for fault tolerance.

**Rationale**:
- Automatic recovery from actor failures
- Hierarchical error handling
- Configurable restart strategies
- Essential for production reliability

**Supervision Strategies**:
- `OneForOne` - Only restart failed child
- `OneForAll` - Restart all children if one fails
- `RestForOne` - Restart failed child and all children started after it

**Architecture**:
```
RootSupervisor (OneForOne)
├── SpaceManagerActor
│   └── Supervisor (OneForOne)
│       ├── TupleSpaceActor "default"
│       ├── TupleSpaceActor "tasks"
│       └── TupleSpaceActor "results"
├── PersistenceActor
└── ServerActor (if distributed)
    └── Supervisor (OneForOne)
        ├── ConnectionActor client-1
        └── ConnectionActor client-2
```

**Implementation**:
```nim
type
  RestartStrategy = enum
    rsOneForOne, rsOneForAll, rsRestForOne

  RestartIntensity = object
    maxRestarts: int
    withinSeconds: int

  ChildSpec = object
    id: string
    start: proc(): Future[ActorRef]
    restart: RestartPolicy  # always, temporary, transient
    shutdown: Duration

  Supervisor = ref object
    strategy: RestartStrategy
    intensity: RestartIntensity
    children: seq[ChildSpec]
    running: Table[string, ActorRef]
    restartHistory: seq[Time]

proc supervise(sup: Supervisor) {.async.} =
  # Start all children
  for spec in sup.children:
    sup.running[spec.id] = await spec.start()

  while true:
    # Monitor for child failures
    let (childId, error) = await waitForChildFailure(sup.running)

    if shouldRestart(sup, childId):
      case sup.strategy
      of rsOneForOne:
        await restartChild(sup, childId)
      of rsOneForAll:
        await restartAllChildren(sup)
      of rsRestForOne:
        await restartChildAndFollowing(sup, childId)
    else:
      # Exceeded restart intensity - escalate to parent
      raise newException(SupervisorEscalation, "Restart limit exceeded")
```

## Actor Model Benefits Summary

| Aspect | Lock-Based | Actor Model (Chosen) |
|--------|------------|----------------------|
| Shared State | Requires careful synchronization | None - each actor owns its state |
| Deadlocks | Possible with multiple locks | Impossible - no locks |
| Contention | Lock contention under load | No contention - message queue |
| Distribution | Different code for local/remote | Same messages locally and over network |
| Lost-Tuple Bug | Complex fix with port state | Naturally solved via channels |
| Scalability | Limited by lock granularity | Linear with actor count |
| Reasoning | Complex concurrent state | Sequential per-actor logic |
| Testing | Hard to test race conditions | Deterministic message order |

## Dependencies

| Dependency | Purpose | Version |
|------------|---------|---------|
| std/asyncdispatch | Async/await, event loop | stdlib |
| std/deques | Message queues | stdlib |
| std/net | TCP networking | stdlib |
| std/times | Expiration timestamps | stdlib |
| std/options | Optional values | stdlib |
| std/json | CLI JSON parsing | stdlib |

**Note**: All dependencies are from Nim's standard library. No external packages required.
Lock-related imports (std/locks) are no longer needed.

## References

- [Patty - Pattern Matching Library](https://github.com/andreaferretti/patty)
- [Nim Pattern Matching Blog Post](https://nim-lang.org/blog/2021/03/10/fusion-and-pattern-matching.html)
- [Nim Object Variants RFC](https://github.com/nim-lang/RFCs/issues/525)
- [Actor Model - Wikipedia](https://en.wikipedia.org/wiki/Actor_model)
- [Erlang/OTP Design Principles](https://www.erlang.org/doc/design_principles/des_princ.html)
