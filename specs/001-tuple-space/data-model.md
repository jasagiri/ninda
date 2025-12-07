# Data Model: Ninda Tuple Space Library

**Feature**: 001-tuple-space
**Date**: 2025-12-07
**Updated**: 2025-12-07 (Actor model, indexing, backpressure, WAL, supervision)

## Core Entities

### TupleValue

Represents a single element within a tuple. Uses object variants for type-safe heterogeneous values.

| Field | Type | Description |
|-------|------|-------------|
| kind | TupleValueKind | Discriminator for value type |
| intVal | int64 | Integer value (when kind = tvkInt) |
| floatVal | float64 | Float value (when kind = tvkFloat) |
| strVal | string | String value (when kind = tvkString) |
| boolVal | bool | Boolean value (when kind = tvkBool) |
| tupleVal | seq[TupleValue] | Nested tuple (when kind = tvkTuple) |

**TupleValueKind Enum**:
- `tvkNil` - Represents wildcard/any in patterns
- `tvkInt` - 64-bit integer
- `tvkFloat` - 64-bit float
- `tvkString` - UTF-8 string
- `tvkBool` - Boolean
- `tvkTuple` - Nested tuple (recursive)

### Tuple

An ordered sequence of `TupleValue` elements representing data stored in the space.

| Field | Type | Description |
|-------|------|-------------|
| elements | seq[TupleValue] | Ordered sequence of values |

**Validation Rules**:
- Minimum length: 1 element
- Maximum length: Configurable (default 256)
- Maximum total size: Configurable (default 1MB)

### Pattern

A template for matching tuples. Structurally identical to Tuple but `tvkNil` means "match any value".

| Field | Type | Description |
|-------|------|-------------|
| elements | seq[TupleValue] | Pattern elements (tvkNil = wildcard) |

**Matching Rules**:
1. Pattern length must equal tuple length
2. For each position i:
   - If pattern[i].kind == tvkNil: matches any value
   - Otherwise: pattern[i] must equal tuple[i]

### TupleEntry

Internal representation of a stored tuple with metadata.

| Field | Type | Description |
|-------|------|-------------|
| id | uint64 | Unique identifier for this entry |
| tuple | Tuple | The stored tuple data |
| createdAt | Time | Timestamp of insertion |
| expiresAt | Option[Time] | Optional expiration time |

**State Transitions**:
- Created → Active (on write)
- Active → Taken (on take, entry removed)
- Active → Expired (when expiresAt reached)

### TupleSpaceActor

Actor that owns and manages tuples. Processes messages sequentially (no locks needed).

| Field | Type | Description |
|-------|------|-------------|
| name | string | Space name (empty for default) |
| mailbox | BoundedChannel[SpaceMessage] | Incoming message queue with backpressure |
| store | IndexedTupleStore | Indexed tuple storage |
| waiters | seq[Waiter] | Pending read/take operations |
| subscriptions | seq[Subscription] | Event listeners |
| persistence | BoundedChannel[PersistenceMessage] | Async WAL actor mailbox |
| config | SpaceConfig | Configuration options |

**No locks**: Actor processes one message at a time, sequential access to state.

### IndexedTupleStore

First-field indexed storage for O(n/k) average pattern matching.

| Field | Type | Description |
|-------|------|-------------|
| byFirstField | Table[TupleValue, seq[TupleEntry]] | Index by first element |
| allTuples | seq[TupleEntry] | Full list for wildcard-first patterns |
| nextId | uint64 | Next entry ID |

**Operations**:
- `add(entry)` - Add to index and allTuples
- `remove(id)` - Remove from both structures
- `findMatches(pattern)` - Use index if pattern[0] is not wildcard

**SpaceConfig**:
| Field | Type | Default | Description |
|-------|------|---------|-------------|
| maxTupleSize | int | 1MB | Maximum bytes per tuple |
| maxTupleLength | int | 256 | Maximum elements per tuple |
| expirationCheckInterval | Duration | 1 second | Background cleanup interval |
| enableLogging | bool | false | Structured logging |

### Waiter

Represents a pending blocking operation waiting for a matching tuple.

| Field | Type | Description |
|-------|------|-------------|
| id | uint64 | Unique waiter ID |
| pattern | Pattern | Pattern to match |
| reply | AsyncChannel[Option[Tuple]] | Channel to send result back |
| take | bool | True if this is a take (vs read) |
| registeredAt | Time | When the wait started |
| timeout | Option[Duration] | Optional timeout |

**Note**: No state tracking needed. If client disconnects, reply channel closes.
Actor detects closed channel on send attempt and does not consume tuple (fixes lost-tuple bug).

### Subscription

Event listener registration.

| Field | Type | Description |
|-------|------|-------------|
| id | uint64 | Unique subscription ID |
| pattern | Pattern | Pattern filter for events |
| eventTypes | set[EventType] | Which events to receive |
| callback | EventCallback | Handler function |
| spaceName | string | Which space to monitor |

**EventType Enum**:
- `evWrite` - Tuple was written
- `evTake` - Tuple was taken
- `evExpire` - Tuple expired

### Event

Event notification payload.

| Field | Type | Description |
|-------|------|-------------|
| eventType | EventType | Type of event |
| tuple | Tuple | The affected tuple |
| spaceName | string | Which space |
| timestamp | Time | When event occurred |

### PersistenceBackend

Abstract interface for tuple storage.

| Method | Parameters | Returns | Description |
|--------|------------|---------|-------------|
| load | - | seq[TupleEntry] | Load all entries on startup |
| save | entry: TupleEntry | void | Persist a new entry |
| remove | id: uint64 | void | Remove an entry |
| clear | - | void | Remove all entries |

**Implementations**:
- `MemoryBackend` - No persistence (default)
- `FileBackend` - Append-only log file with compaction

### SpaceManagerActor

Router actor that manages multiple named tuple space actors.

| Field | Type | Description |
|-------|------|-------------|
| mailbox | AsyncChannel[ManagerMessage] | Incoming message queue |
| spaces | Table[string, AsyncChannel[SpaceMessage]] | Named space mailboxes |
| defaultSpace | AsyncChannel[SpaceMessage] | The unnamed default space mailbox |

**No locks**: Actor routes messages to appropriate space actors.

### BoundedChannel

Generic async message queue with configurable backpressure.

| Field | Type | Description |
|-------|------|-------------|
| queue | Deque[T] | Message buffer |
| maxSize | int | Maximum queue capacity |
| strategy | BackpressureStrategy | How to handle overflow |
| sendWaiters | seq[Future[void]] | Blocked senders |
| recvWaiters | seq[Future[void]] | Blocked receivers |
| closed | bool | Channel closed flag |
| metrics | ChannelMetrics | Performance counters |

**BackpressureStrategy Enum**:
- `bpsBlock` - Sender awaits until space available (default)
- `bpsDropOldest` - Remove oldest message to make room
- `bpsError` - Return error immediately when full

**Operations**:
- `send(msg)` - Add message with backpressure handling
- `recv()` - Await message, block if empty
- `tryRecv()` - Non-blocking receive, returns Option
- `trySend(msg)` - Non-blocking send, returns success/failure
- `close()` - Mark channel closed, wake all waiters

### ChannelMetrics

Performance counters for channel monitoring.

| Field | Type | Description |
|-------|------|-------------|
| messagesEnqueued | uint64 | Total messages added |
| messagesDequeued | uint64 | Total messages removed |
| backpressureEvents | uint64 | Times backpressure was applied |
| currentSize | int | Current queue length |

### SpaceMessage

Message types for TupleSpaceActor.

| Variant | Fields | Description |
|---------|--------|-------------|
| smkWrite | tuple, expiration, reply | Write tuple to space |
| smkWriteAll | tuples, expirations, reply | Bulk write (atomic) |
| smkRead | pattern, timeout, reply | Read matching tuple |
| smkTake | pattern, timeout, reply | Take matching tuple |
| smkTryRead | pattern, reply | Non-blocking read |
| smkTryTake | pattern, reply | Non-blocking take |
| smkReadAll | pattern, reply | Read all matches |
| smkTakeAll | pattern, limit, reply | Bulk take (atomic) |
| smkSubscribe | pattern, events, channel | Subscribe to events |
| smkUnsubscribe | subId | Remove subscription |
| smkExpireCheck | - | Trigger expiration check |

## Supervision Entities

### Supervisor

Monitors and restarts child actors on failure.

| Field | Type | Description |
|-------|------|-------------|
| strategy | RestartStrategy | How to handle failures |
| intensity | RestartIntensity | Restart rate limits |
| children | seq[ChildSpec] | Child actor specifications |
| running | Table[string, ActorRef] | Currently running children |
| restartHistory | seq[Time] | Recent restart timestamps |

**RestartStrategy Enum**:
- `rsOneForOne` - Only restart failed child
- `rsOneForAll` - Restart all children if one fails
- `rsRestForOne` - Restart failed child and all after it

### RestartIntensity

Rate limiting for restarts.

| Field | Type | Description |
|-------|------|-------------|
| maxRestarts | int | Maximum restarts allowed |
| withinSeconds | int | Time window for counting |

### ChildSpec

Specification for a supervised child actor.

| Field | Type | Description |
|-------|------|-------------|
| id | string | Unique child identifier |
| start | proc(): Future[ActorRef] | Factory function |
| restart | RestartPolicy | When to restart |
| shutdown | Duration | Graceful shutdown timeout |

**RestartPolicy Enum**:
- `rpAlways` - Always restart on termination
- `rpTemporary` - Never restart
- `rpTransient` - Restart only on abnormal termination

## WAL Persistence Entities

### PersistenceActor

Dedicated actor for async WAL writes.

| Field | Type | Description |
|-------|------|-------------|
| mailbox | BoundedChannel[PersistenceMessage] | Incoming operations |
| walFile | File | WAL file handle |
| nextSeqNum | uint64 | Next sequence number |
| compactionThreshold | int | Bytes before compaction |

### WALEntry

Single entry in the write-ahead log.

| Field | Type | Description |
|-------|------|-------------|
| seqNum | uint64 | Unique sequence number |
| op | WALOperation | Operation type |
| tuple | Tuple | Affected tuple data |
| checksum | uint32 | CRC32 for integrity |

**WALOperation Enum**:
- `walWrite` - Tuple was added
- `walTake` - Tuple was removed

### PersistenceMessage

Message types for PersistenceActor.

| Variant | Fields | Description |
|---------|--------|-------------|
| pmkWrite | tuple, entryId | Persist a write |
| pmkTake | entryId | Persist a removal |
| pmkCompact | - | Trigger log compaction |
| pmkFlush | reply | Force fsync and confirm |

## Type-Safe API Entities

### TypedTupleSchema

Compile-time tuple type definition (macro-generated).

| Field | Type | Description |
|-------|------|-------------|
| name | string | Type name |
| fields | seq[(string, TypeDesc)] | Field definitions |

**Generated Types** (per schema):
- Object type with typed fields
- `toTuple()` converter
- `fromTuple()` parser
- `pattern()` builder with optional wildcards

## Relationships

```
RootSupervisor
├── SpaceManagerActor 1 ─────┬──────── * TupleSpaceActor (via mailboxes)
│                            │
│   TupleSpaceActor 1 ───────┼──────── 1 IndexedTupleStore
│                            │              └── * TupleEntry
│   TupleSpaceActor 1 ───────┼──────── * Waiter
│                            │              └── 1 BoundedChannel (reply)
│   TupleSpaceActor 1 ───────┼──────── * Subscription
│                            │
│   TupleSpaceActor 1 ───────┴──────── 1 BoundedChannel → PersistenceActor
│
├── PersistenceActor 1 ───────────────── 1 WALFile
│                                            └── * WALEntry
│
└── ServerActor (optional, distributed mode)
    └── Supervisor ───────────────────── * ConnectionActor

TupleEntry 1 ──────────────────────────── 1 Tuple
Tuple 1 ───────────────────────────────── * TupleValue
Pattern 1 ─────────────────────────────── * TupleValue

Supervisor 1 ──────────────────────────── * ChildSpec
ChildSpec 1 ───────────────────────────── 1 ActorRef (when running)
```

## Distributed Entities

### ConnectionActor

Server-side actor handling a single client connection.

| Field | Type | Description |
|-------|------|-------------|
| id | uint64 | Unique connection ID |
| socket | AsyncSocket | Network connection |
| spaceManager | AsyncChannel[ManagerMessage] | Route to local spaces |
| subscriptions | seq[uint64] | Active subscription IDs |

**Behavior**: Deserializes network messages → sends to SpaceManagerActor → serializes responses.

### ServerActor

Network server managing connection actors.

| Field | Type | Description |
|-------|------|-------------|
| port | int | Listening port |
| spaceManager | AsyncChannel[ManagerMessage] | Local space manager mailbox |
| connections | seq[ConnectionActor] | Active connections |

### RemoteProxyActor

Client-side actor that proxies local API calls to remote server.

| Field | Type | Description |
|-------|------|-------------|
| socket | AsyncSocket | Network connection to server |
| pendingRequests | Table[uint64, AsyncChannel] | Awaiting responses |

**Behavior**: Serializes local messages → sends over network → routes responses to callers.

### Message

Wire protocol message.

| Field | Type | Description |
|-------|------|-------------|
| msgType | MessageType | Operation type |
| requestId | uint64 | Correlation ID |
| spaceName | string | Target space |
| payload | seq[byte] | Serialized data |

**MessageType Enum**:
- Request: `mtWrite`, `mtRead`, `mtTake`, `mtTryRead`, `mtTryTake`, `mtReadAll`
- Request: `mtSubscribe`, `mtUnsubscribe`
- Response: `mtResultOk`, `mtResultNone`, `mtResultError`
- Push: `mtEvent`

## Serialization

### Binary Format

Tuples are serialized for persistence and network transfer:

```
TupleValue:
  [1 byte: kind]
  [variable: value based on kind]
    tvkNil: (no data)
    tvkInt: [8 bytes: int64 little-endian]
    tvkFloat: [8 bytes: float64 IEEE 754]
    tvkString: [4 bytes: length][n bytes: UTF-8 data]
    tvkBool: [1 byte: 0 or 1]
    tvkTuple: [4 bytes: count][n TupleValues]

Tuple:
  [4 bytes: element count]
  [n TupleValues]

TupleEntry:
  [8 bytes: id]
  [8 bytes: createdAt (Unix timestamp ms)]
  [1 byte: hasExpiration]
  [8 bytes: expiresAt if hasExpiration]
  [Tuple]
```

### JSON Format (CLI)

For human-readable input/output:

```json
["task", 1, "pending", true, 3.14, ["nested", 2]]
```

Pattern with wildcards:
```json
["task", null, null]
```

Where `null` represents the wildcard (tvkNil).
