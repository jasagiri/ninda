# Feature Specification: Ninda - Tuple Space Library

**Feature Branch**: `001-tuple-space`
**Created**: 2025-12-07
**Updated**: 2025-12-07 (Added improvements: indexing, backpressure, type-safe API, WAL, bulk ops, supervision)
**Status**: Draft
**Input**: User description: "Lindaのようなタプルスペースベースの分散環境ライブラリをNimで実装。Rindaなど複数の実装を参考に使用上の問題点を洗い出し、解決する実装とする。"

## Background: Known Issues in Existing Implementations

Research into Linda, Rinda (Ruby), JavaSpaces, and other tuple space implementations revealed the following problems that this library MUST address:

| # | Issue | Source | Impact | Our Solution |
|---|-------|--------|--------|--------------|
| 1 | **Lack of Persistence** | Rinda | Data loss on crash/restart | WAL-based async persistence |
| 2 | **Lost-Tuple Bug** | Rinda | Tuples lost when threads interrupted | Actor model with channel failure detection |
| 3 | **No Non-Blocking Operations** | Rinda | Must use timeout workaround for inp/rdp | Native `tryTake`, `tryRead` operations |
| 4 | **Delayed Expiration** | Rinda | 60s keeper thread delay | Configurable immediate expiration |
| 5 | **Scalability Bottleneck** | JavaSpaces | Centralized matching limits throughput | First-field indexed pattern matching |
| 6 | **Serialization Overhead** | JavaSpaces | JVM memory/serialization costs | Zero-copy local, efficient binary remote |
| 7 | **Primitive Restrictions** | JavaSpaces | Objects only, no primitives | Support all Nim types + type-safe macros |
| 8 | **No Namespace Support** | Linda/Rinda | Flat tuple space, no organization | Named spaces and channels |
| 9 | **Synchronous Only** | Linda | Blocking operations limit concurrency | Actor-based async architecture |
| 10 | **No Fault Tolerance** | Linda/Rinda | No automatic recovery | Supervision tree with auto-restart |
| 11 | **No Backpressure** | General | Memory exhaustion under load | Bounded channels with flow control |
| 12 | **No Bulk Operations** | General | High overhead for batch processing | writeAll, takeAll operations |

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Basic Tuple Operations (Priority: P1)

As a developer, I want to write tuples to a shared space and read/take them using pattern matching, so that I can coordinate between concurrent processes without explicit message passing.

**Why this priority**: Core tuple space functionality is the foundation of the entire library. Without write/read/take, nothing else works.

**Independent Test**: Can be tested by writing tuples and verifying they can be read/taken with matching patterns.

**Acceptance Scenarios**:

1. **Given** an empty tuple space, **When** I write a tuple `("task", 1, "pending")`, **Then** the tuple is stored and retrievable
2. **Given** a tuple space with `("task", 1, "done")`, **When** I read with pattern `("task", nil, nil)`, **Then** I receive the matching tuple without removing it
3. **Given** a tuple space with `("task", 2, "pending")`, **When** I take with pattern `("task", 2, nil)`, **Then** I receive and remove the matching tuple
4. **Given** a tuple space with multiple tuples, **When** I read with a pattern matching several, **Then** I receive one of the matching tuples

---

### User Story 2 - Non-Blocking Operations (Priority: P1)

As a developer, I want non-blocking versions of read and take operations, so that my application can check for tuples without waiting indefinitely.

**Why this priority**: Blocking-only operations force timeout workarounds. Native non-blocking is essential for responsive applications.

**Independent Test**: Can be tested by attempting non-blocking operations on empty and populated spaces.

**Acceptance Scenarios**:

1. **Given** an empty tuple space, **When** I call `tryTake` with any pattern, **Then** I immediately receive `none` without blocking
2. **Given** a tuple space with matching tuples, **When** I call `tryRead`, **Then** I immediately receive the matching tuple
3. **Given** a tuple space, **When** I call `take` with a timeout, **Then** it returns after timeout if no match found

---

### User Story 3 - Async/Await Support (Priority: P1)

As a developer, I want async versions of all operations, so that I can use the tuple space efficiently in async applications without blocking threads.

**Why this priority**: Actor-based architecture is inherently async. This is core to the design.

**Independent Test**: Can be tested by using async operations within async contexts and verifying non-blocking behavior.

**Acceptance Scenarios**:

1. **Given** an async context, **When** I `await writeAsync(tuple)`, **Then** the operation completes without blocking the thread
2. **Given** an empty tuple space, **When** I `await takeAsync(pattern)`, **Then** the operation suspends until a matching tuple is written
3. **Given** multiple async take operations waiting, **When** a matching tuple is written, **Then** exactly one waiting operation receives it

---

### User Story 4 - Named Spaces (Priority: P2)

As a developer, I want to organize tuples into named spaces (channels), so that I can separate concerns and avoid pattern collisions.

**Why this priority**: Large applications need organization. Flat tuple spaces become unwieldy and cause accidental pattern matches.

**Independent Test**: Can be tested by writing to different named spaces and verifying isolation.

**Acceptance Scenarios**:

1. **Given** two named spaces "tasks" and "results", **When** I write to "tasks", **Then** reads from "results" do not see that tuple
2. **Given** a named space, **When** I perform operations on it, **Then** they behave identically to the default space
3. **Given** a space name that does not exist, **When** I access it, **Then** it is created automatically

---

### User Story 5 - Event Notifications (Priority: P2)

As a developer, I want to subscribe to tuple space events (write, take, expire), so that I can react to changes without polling.

**Why this priority**: Polling is inefficient. Event-driven patterns enable responsive, efficient applications.

**Independent Test**: Can be tested by subscribing to events and verifying callbacks fire on corresponding operations.

**Acceptance Scenarios**:

1. **Given** a subscription to "write" events with pattern `("task", nil)`, **When** a matching tuple is written, **Then** my callback receives the tuple
2. **Given** a subscription to "take" events, **When** a tuple is taken, **Then** my callback receives the taken tuple
3. **Given** a subscription, **When** I unsubscribe, **Then** I no longer receive notifications

---

### User Story 6 - Tuple Expiration (Priority: P2)

As a developer, I want tuples to automatically expire after a specified time, so that stale data is cleaned up without manual intervention.

**Why this priority**: Prevents memory leaks and stale data accumulation. Important for long-running systems.

**Independent Test**: Can be tested by writing tuples with expiration and verifying they disappear after the specified time.

**Acceptance Scenarios**:

1. **Given** a tuple written with 1-second expiration, **When** 1 second passes, **Then** the tuple is no longer readable
2. **Given** a tuple with expiration, **When** I read it before expiration, **Then** I receive the tuple normally
3. **Given** expired tuples, **When** expiration occurs, **Then** "expire" event notifications are sent

---

### User Story 7 - Type-Safe Tuple API (Priority: P2)

As a developer, I want to define tuple schemas at compile time, so that the compiler catches type errors before runtime.

**Why this priority**: Runtime type errors are hard to debug. Compile-time safety improves developer experience.

**Independent Test**: Can be tested by defining typed tuples and verifying compile-time errors for type mismatches.

**Acceptance Scenarios**:

1. **Given** a defined tuple type `TaskTuple(kind: string, id: int, status: string)`, **When** I write with correct types, **Then** compilation succeeds
2. **Given** a defined tuple type, **When** I write with wrong types, **Then** compilation fails with clear error
3. **Given** typed tuples, **When** I read/take with typed pattern, **Then** result is automatically typed

---

### User Story 8 - Bulk Operations (Priority: P2)

As a developer, I want to write/take multiple tuples in a single operation, so that batch processing is efficient.

**Why this priority**: Reduces network round-trips in distributed mode and improves throughput.

**Independent Test**: Can be tested by writing/taking batches and verifying atomicity and performance.

**Acceptance Scenarios**:

1. **Given** an empty space, **When** I call `writeAll` with 100 tuples, **Then** all tuples are written atomically
2. **Given** a space with matching tuples, **When** I call `takeAll(pattern, limit=10)`, **Then** I receive up to 10 matching tuples removed atomically
3. **Given** distributed operation, **When** I perform bulk operations, **Then** only one network round-trip occurs

---

### User Story 9 - Backpressure Control (Priority: P2)

As a developer, I want the system to handle overload gracefully, so that my application doesn't crash under high load.

**Why this priority**: Unbounded queues lead to memory exhaustion. Production systems need flow control.

**Independent Test**: Can be tested by sending high volume and verifying backpressure behavior.

**Acceptance Scenarios**:

1. **Given** a bounded channel with max size 1000, **When** 1001st message is sent, **Then** sender blocks or receives backpressure signal
2. **Given** backpressure applied, **When** consumer catches up, **Then** sender resumes automatically
3. **Given** configurable limits, **When** I set custom bounds, **Then** those limits are respected

---

### User Story 10 - Persistence with WAL (Priority: P3)

As a developer, I want tuple space contents to persist across restarts without blocking operations, so that I get durability without sacrificing performance.

**Why this priority**: Data durability is critical for production systems. Async WAL provides durability without latency impact.

**Independent Test**: Can be tested by writing tuples, killing process, and verifying recovery.

**Acceptance Scenarios**:

1. **Given** WAL persistence enabled, **When** I write tuples, **Then** writes complete without waiting for disk
2. **Given** WAL persistence, **When** process crashes and restarts, **Then** all acknowledged writes are recovered
3. **Given** WAL growing large, **When** compaction runs, **Then** log is compacted without blocking operations

---

### User Story 11 - Distributed Operation (Priority: P3)

As a developer, I want to connect multiple processes to a shared tuple space over the network, so that I can build distributed applications.

**Why this priority**: Distributed coordination is the ultimate goal of tuple spaces. Enables multi-process and multi-machine applications.

**Independent Test**: Can be tested by running a server and multiple clients, verifying they share tuple state.

**Acceptance Scenarios**:

1. **Given** a tuple space server, **When** a client connects and writes a tuple, **Then** other clients can read it
2. **Given** multiple clients, **When** one client takes a tuple, **Then** the tuple is no longer available to other clients
3. **Given** a network disconnection, **When** the client reconnects, **Then** operations resume without data loss

---

### User Story 12 - Supervision and Fault Tolerance (Priority: P3)

As a developer, I want the system to automatically recover from actor failures, so that my application is resilient.

**Why this priority**: Production systems need fault tolerance. Erlang-style supervision provides automatic recovery.

**Independent Test**: Can be tested by causing actor failures and verifying automatic restart.

**Acceptance Scenarios**:

1. **Given** a supervised tuple space actor, **When** it crashes due to an error, **Then** supervisor restarts it automatically
2. **Given** a restarted actor, **When** it recovers, **Then** persistence data is reloaded
3. **Given** supervision configuration, **When** restart limit exceeded, **Then** escalation occurs to parent supervisor

---

### Edge Cases

- What happens when multiple takes match the same tuple? Only one succeeds; others continue waiting
- What happens when a tuple is written and immediately taken? Write completes, waiting take receives it atomically
- How does the system handle very large tuples? Configurable size limits with clear error messages
- What happens when the persistence backend fails? Operations continue in memory; errors logged; recovery on restart
- How does pattern matching handle nil/wildcard in nested structures? Wildcards match any value at that position
- What happens when backpressure is triggered? Configurable: block, drop oldest, or return error
- What happens during WAL compaction? Operations continue normally; compaction is background process

## Requirements *(mandatory)*

### Functional Requirements

**Core Operations**:
- **FR-001**: System MUST provide `write(tuple, expiration?)` to add tuples to the space
- **FR-002**: System MUST provide `read(pattern, timeout?)` to retrieve matching tuples without removal
- **FR-003**: System MUST provide `take(pattern, timeout?)` to retrieve and remove matching tuples
- **FR-004**: System MUST provide `tryRead(pattern)` for non-blocking read (returns immediately)
- **FR-005**: System MUST provide `tryTake(pattern)` for non-blocking take (returns immediately)
- **FR-006**: System MUST provide `readAll(pattern)` to retrieve all matching tuples

**Bulk Operations**:
- **FR-007**: System MUST provide `writeAll(tuples)` to write multiple tuples atomically
- **FR-008**: System MUST provide `takeAll(pattern, limit?)` to take multiple matching tuples atomically
- **FR-009**: Bulk operations MUST execute in a single network round-trip for distributed mode

**Async Operations**:
- **FR-010**: System MUST provide async versions of all operations
- **FR-011**: Async operations MUST integrate with Nim's async/await system
- **FR-012**: System MUST use actor-based architecture internally

**Pattern Matching**:
- **FR-013**: Patterns MUST support exact value matching for each tuple element
- **FR-014**: Patterns MUST support wildcard (nil/any) matching for tuple elements
- **FR-015**: Patterns MUST support type-based matching (match any value of specified type)
- **FR-016**: System MUST support tuples of varying lengths
- **FR-017**: Pattern matching MUST use first-field indexing for O(n/k) average performance

**Type-Safe API**:
- **FR-018**: System MUST provide macros for compile-time tuple type definitions
- **FR-019**: Type-safe tuples MUST generate compile-time errors for type mismatches
- **FR-020**: Type-safe patterns MUST return strongly-typed results

**Named Spaces**:
- **FR-021**: System MUST support creating and accessing named tuple spaces
- **FR-022**: Named spaces MUST be isolated from each other and the default space
- **FR-023**: System MUST auto-create named spaces on first access

**Event Notifications**:
- **FR-024**: System MUST provide event subscription for write, take, and expire events
- **FR-025**: Event subscriptions MUST support pattern filtering
- **FR-026**: System MUST provide unsubscribe capability

**Tuple Expiration**:
- **FR-027**: System MUST support optional expiration time on write
- **FR-028**: Expired tuples MUST be automatically removed
- **FR-029**: Expiration checks MUST be configurable (immediate vs periodic)

**Backpressure**:
- **FR-030**: Actor mailboxes MUST support configurable size limits
- **FR-031**: System MUST provide configurable backpressure strategies (block, drop, error)
- **FR-032**: System MUST emit metrics when backpressure is applied

**Persistence (WAL)**:
- **FR-033**: System MUST support pluggable persistence backends
- **FR-034**: System MUST provide in-memory backend (default, no persistence)
- **FR-035**: System MUST provide WAL-based file persistence backend
- **FR-036**: WAL writes MUST be asynchronous (non-blocking to operations)
- **FR-037**: System MUST support automatic WAL compaction

**Distributed Operation**:
- **FR-038**: System MUST support server mode accepting client connections
- **FR-039**: System MUST support client mode connecting to remote servers
- **FR-040**: Distributed operations MUST maintain tuple space semantics (atomicity)

**Supervision**:
- **FR-041**: System MUST provide supervision tree for actor management
- **FR-042**: Supervisors MUST automatically restart failed actors
- **FR-043**: Supervisors MUST support configurable restart strategies (one-for-one, all-for-one)
- **FR-044**: Supervisors MUST support restart rate limiting

**Cancellation Safety**:
- **FR-045**: System MUST handle async cancellation without losing tuples
- **FR-046**: Interrupted operations MUST leave the tuple space in a consistent state
- **FR-047**: Actor model MUST detect channel closure for lost-tuple prevention

### Key Entities

- **Tuple**: An ordered sequence of typed values representing data in the space
- **Pattern**: A template for matching tuples, with exact values or wildcards
- **TupleSpaceActor**: Actor that owns and manages tuples sequentially
- **SpaceManagerActor**: Router actor managing named spaces
- **Supervisor**: Actor that monitors and restarts child actors
- **AsyncChannel**: Bounded async message queue with backpressure
- **Subscription**: An event listener registered for specific events and patterns
- **PersistenceActor**: Actor handling async WAL writes
- **WAL**: Write-ahead log for durable persistence

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Basic write/read/take operations complete in under 1ms for local in-memory spaces
- **SC-002**: System handles 10,000 concurrent operations without deadlock or data loss
- **SC-003**: Non-blocking operations return immediately (under 100 microseconds)
- **SC-004**: First-field indexed pattern matching achieves O(n/k) for type-tagged tuples
- **SC-005**: Distributed operations add less than 10ms latency over network round-trip time
- **SC-006**: WAL persistence does not increase operation latency by more than 10%
- **SC-007**: System recovers from crash with zero acknowledged tuple loss
- **SC-008**: All operations maintain tuple space semantics under concurrent access
- **SC-009**: Memory usage scales linearly with tuple count (no hidden allocations)
- **SC-010**: Library compiles and runs on Linux, macOS, and Windows
- **SC-011**: Bulk operations reduce network overhead by 90% vs individual operations
- **SC-012**: Supervision restarts failed actors within 100ms
- **SC-013**: Backpressure prevents memory growth beyond configured limits
- **SC-014**: Type-safe API catches 100% of type errors at compile time

## Assumptions

- Developers are familiar with tuple space concepts or will reference documentation
- Network communication uses reliable transport (connection handling is explicit)
- Tuple serialization format is implementation detail (not user-facing)
- Default behavior favors simplicity over performance (optimization is opt-in)
- Actors run on single-threaded async event loop (multi-thread is future enhancement)

## References

- [Ruby Rinda Documentation](https://docs.ruby-lang.org/en/3.3/Rinda/TupleSpace.html)
- [Rinda Lost-Tuple Bug Report](https://bugs.ruby-lang.org/issues/8125)
- [Linda (coordination language) - Wikipedia](https://en.wikipedia.org/wiki/Linda_(coordination_language))
- [Tuple Spaces Implementations and Their Efficiency](https://arxiv.org/pdf/1612.02979)
- [Tuple Space - Wikipedia](https://en.wikipedia.org/wiki/Tuple_space)
- [Actor Model - Wikipedia](https://en.wikipedia.org/wiki/Actor_model)
- [Erlang/OTP Design Principles](https://www.erlang.org/doc/design_principles/des_princ.html)
