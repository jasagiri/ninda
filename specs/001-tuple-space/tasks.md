# Tasks: Ninda Tuple Space Library

**Input**: Design documents from `/specs/001-tuple-space/`
**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/api.md

**Tests**: Test-First TDD required per constitution - tests MUST be written before implementation.

**Organization**: Tasks are grouped by user story to enable independent implementation and testing of each story.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- **Single project**: `src/`, `tests/` at repository root
- Uses Nim 2.0+ with testament test framework

---

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Project initialization and basic structure

- [ ] T001 Create project structure with src/ninda/, tests/unit/, tests/integration/, tests/contract/ directories
- [ ] T002 Initialize Nim project with ninda.nimble containing name, version 0.0.1, dependencies (std/asyncdispatch, std/deques, std/net, std/times, std/options, std/json, std/macros)
- [ ] T003 [P] Create src/ninda.nim main library export file with placeholder exports
- [ ] T004 [P] Configure testament test runner with tests/config.nims
- [ ] T005 [P] Create src/ninda/logging.nim with structured logging (info, debug, error, timing)

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core infrastructure that MUST be complete before ANY user story can be implemented

**CRITICAL**: No user story work can begin until this phase is complete

### Tests for Foundational

- [ ] T006 [P] Unit test for TupleValue/Tuple/Pattern types in tests/unit/test_tuple.nim
- [ ] T007 [P] Unit test for pattern matching algorithm in tests/unit/test_matching.nim
- [ ] T008 [P] Unit test for BoundedChannel in tests/unit/test_channel.nim

### Implementation for Foundational

- [ ] T009 [P] Implement TupleValue object variant with TupleValueKind enum (tvkNil, tvkInt, tvkFloat, tvkString, tvkBool, tvkTuple) in src/ninda/tuple.nim
- [ ] T010 [P] Implement Tuple and Pattern type aliases with constructors (toValue, toTuple, toPattern, nil) in src/ninda/tuple.nim
- [ ] T011 Implement pattern matching function `matches(pattern, tuple): bool` in src/ninda/matching.nim
- [ ] T012 Implement NindaError exception hierarchy (NindaError, TimeoutError, BackpressureError, ConnectionError, PersistenceError, InvalidPatternError) in src/ninda/errors.nim
- [ ] T013 Implement basic AsyncChannel[T] with send/recv/tryRecv in src/ninda/actor/channel.nim
- [ ] T014 Implement BoundedChannel[T] with maxSize, BackpressureStrategy enum (bpsBlock, bpsDropOldest, bpsError) in src/ninda/actor/channel.nim
- [ ] T015 Implement ChannelMetrics (messagesEnqueued, messagesDequeued, backpressureEvents, currentSize) in src/ninda/actor/channel.nim
- [ ] T016 Implement SpaceMessage variant type with all message kinds (smkWrite, smkRead, smkTake, smkTryRead, smkTryTake, smkReadAll, smkWriteAll, smkTakeAll, smkSubscribe, smkUnsubscribe, smkExpireCheck) in src/ninda/actor/messages.nim
- [ ] T017 Run foundational tests and verify all pass

**Checkpoint**: Foundation ready - user story implementation can now begin

---

## Phase 3: User Story 1 - Basic Tuple Operations (Priority: P1)

**Goal**: Write/read/take tuples with pattern matching for coordination between concurrent processes

**Independent Test**: Write tuples and verify they can be read/taken with matching patterns

### Tests for User Story 1

> **NOTE: Write these tests FIRST, ensure they FAIL before implementation**

- [ ] T018 [P] [US1] Contract test for write/read/take operations in tests/contract/test_api.nim (test write stores tuple, read returns without removing, take returns and removes)
- [ ] T019 [P] [US1] Integration test for actor-based tuple space in tests/integration/test_actor.nim (test message passing to TupleSpaceActor)

### Implementation for User Story 1

- [ ] T020 [P] [US1] Implement TupleEntry struct (id, tuple, createdAt, expiresAt) in src/ninda/tuple.nim
- [ ] T021 [P] [US1] Implement IndexedTupleStore with byFirstField Table and allTuples seq in src/ninda/index.nim
- [ ] T022 [US1] Implement IndexedTupleStore.add, remove, findMatches (using first-field index) in src/ninda/index.nim
- [ ] T023 [US1] Implement Waiter struct (id, pattern, reply channel, take flag, timeout) in src/ninda/actor/space.nim
- [ ] T024 [US1] Implement TupleSpaceActor with mailbox, IndexedTupleStore, waiters seq in src/ninda/actor/space.nim
- [ ] T025 [US1] Implement TupleSpaceActor.runLoop handling smkWrite (add tuple, check waiters) in src/ninda/actor/space.nim
- [ ] T026 [US1] Implement TupleSpaceActor.runLoop handling smkRead (find match or register waiter) in src/ninda/actor/space.nim
- [ ] T027 [US1] Implement TupleSpaceActor.runLoop handling smkTake (find and remove match or register waiter) in src/ninda/actor/space.nim
- [ ] T028 [US1] Implement lost-tuple prevention: detect closed reply channels and restore tuple in src/ninda/actor/space.nim
- [ ] T029 [US1] Implement SpaceManagerActor with routing to named TupleSpaceActors in src/ninda/actor/manager.nim
- [ ] T030 [US1] Implement TupleSpace ref object as user-facing handle with mailbox reference in src/ninda/space.nim
- [ ] T031 [US1] Implement TupleSpace.write(tuple, expiration) in src/ninda/space.nim
- [ ] T032 [US1] Implement TupleSpace.read(pattern, timeout) with blocking wait in src/ninda/space.nim
- [ ] T033 [US1] Implement TupleSpace.take(pattern, timeout) with blocking wait in src/ninda/space.nim
- [ ] T034 [US1] Implement SpaceManager ref object with space(name) method in src/ninda/manager.nim
- [ ] T035 [US1] Implement newSpaceManager() constructor in src/ninda/manager.nim
- [ ] T036 [US1] Run User Story 1 tests and verify all pass

**Checkpoint**: Basic write/read/take operations functional

---

## Phase 4: User Story 2 - Non-Blocking Operations (Priority: P1)

**Goal**: Check for tuples without waiting indefinitely using tryRead/tryTake

**Independent Test**: Attempt non-blocking operations on empty and populated spaces

### Tests for User Story 2

- [ ] T037 [P] [US2] Contract test for tryRead/tryTake returning none on empty space in tests/contract/test_api.nim
- [ ] T038 [P] [US2] Contract test for tryRead/tryTake returning match when available in tests/contract/test_api.nim

### Implementation for User Story 2

- [ ] T039 [US2] Implement TupleSpaceActor.runLoop handling smkTryRead (immediate return) in src/ninda/actor/space.nim
- [ ] T040 [US2] Implement TupleSpaceActor.runLoop handling smkTryTake (immediate return) in src/ninda/actor/space.nim
- [ ] T041 [US2] Implement TupleSpace.tryRead(pattern): Option[Tuple] in src/ninda/space.nim
- [ ] T042 [US2] Implement TupleSpace.tryTake(pattern): Option[Tuple] in src/ninda/space.nim
- [ ] T043 [US2] Run User Story 2 tests and verify all pass

**Checkpoint**: Non-blocking operations functional

---

## Phase 5: User Story 3 - Async/Await Support (Priority: P1)

**Goal**: Use tuple space efficiently in async applications without blocking threads

**Independent Test**: Use async operations within async contexts and verify non-blocking behavior

### Tests for User Story 3

- [ ] T044 [P] [US3] Contract test for writeAsync/readAsync/takeAsync in tests/contract/test_api.nim
- [ ] T045 [P] [US3] Integration test for concurrent async operations in tests/integration/test_concurrent.nim

### Implementation for User Story 3

- [ ] T046 [US3] Implement TupleSpace.writeAsync(tuple, expiration): Future[void] in src/ninda/space.nim
- [ ] T047 [US3] Implement TupleSpace.readAsync(pattern, timeout): Future[Tuple] in src/ninda/space.nim
- [ ] T048 [US3] Implement TupleSpace.takeAsync(pattern, timeout): Future[Tuple] in src/ninda/space.nim
- [ ] T049 [US3] Implement TupleSpace.tryReadAsync(pattern): Future[Option[Tuple]] in src/ninda/space.nim
- [ ] T050 [US3] Implement TupleSpace.tryTakeAsync(pattern): Future[Option[Tuple]] in src/ninda/space.nim
- [ ] T051 [US3] Implement TupleSpace.readAllAsync(pattern): Future[seq[Tuple]] in src/ninda/space.nim
- [ ] T052 [US3] Run User Story 3 tests and verify all pass

**Checkpoint**: Async operations functional - P1 MVP complete

---

## Phase 6: User Story 4 - Named Spaces (Priority: P2)

**Goal**: Organize tuples into named spaces to separate concerns and avoid pattern collisions

**Independent Test**: Write to different named spaces and verify isolation

### Tests for User Story 4

- [ ] T053 [P] [US4] Contract test for space isolation (write to "tasks", verify "results" doesn't see it) in tests/contract/test_api.nim
- [ ] T054 [P] [US4] Contract test for auto-creation of named spaces in tests/contract/test_api.nim

### Implementation for User Story 4

- [ ] T055 [US4] Implement SpaceManagerActor.spaces Table mapping names to TupleSpaceActor mailboxes in src/ninda/actor/manager.nim
- [ ] T056 [US4] Implement SpaceManagerActor auto-creation of new spaces on first access in src/ninda/actor/manager.nim
- [ ] T057 [US4] Implement SpaceManager.spaceNames(): seq[string] in src/ninda/manager.nim
- [ ] T058 [US4] Run User Story 4 tests and verify all pass

**Checkpoint**: Named spaces functional

---

## Phase 7: User Story 5 - Event Notifications (Priority: P2)

**Goal**: Subscribe to tuple space events (write, take, expire) to react to changes without polling

**Independent Test**: Subscribe to events and verify callbacks fire on corresponding operations

### Tests for User Story 5

- [ ] T059 [P] [US5] Contract test for subscribe/unsubscribe in tests/contract/test_api.nim
- [ ] T060 [P] [US5] Integration test for event delivery on write/take in tests/integration/test_actor.nim

### Implementation for User Story 5

- [ ] T061 [P] [US5] Implement EventType enum (evWrite, evTake, evExpire) in src/ninda/events.nim
- [ ] T062 [P] [US5] Implement TupleEvent struct (eventType, tuple, spaceName, timestamp) in src/ninda/events.nim
- [ ] T063 [US5] Implement Subscription struct (id, pattern, eventTypes, callback) in src/ninda/events.nim
- [ ] T064 [US5] Implement TupleSpaceActor.subscriptions seq with notification logic in src/ninda/actor/space.nim
- [ ] T065 [US5] Implement TupleSpaceActor.runLoop handling smkSubscribe/smkUnsubscribe in src/ninda/actor/space.nim
- [ ] T066 [US5] Implement TupleSpace.subscribe(pattern, events, callback): Subscription in src/ninda/space.nim
- [ ] T067 [US5] Implement Subscription.unsubscribe() in src/ninda/events.nim
- [ ] T068 [US5] Implement TupleSpace.events(pattern, events): AsyncIter[TupleEvent] iterator in src/ninda/space.nim
- [ ] T069 [US5] Run User Story 5 tests and verify all pass

**Checkpoint**: Event notifications functional

---

## Phase 8: User Story 6 - Tuple Expiration (Priority: P2)

**Goal**: Tuples automatically expire after specified time for cleanup without manual intervention

**Independent Test**: Write tuples with expiration and verify they disappear after specified time

### Tests for User Story 6

- [ ] T070 [P] [US6] Unit test for expiration handling in tests/unit/test_expiration.nim
- [ ] T071 [P] [US6] Integration test for expired tuple removal and events in tests/integration/test_actor.nim

### Implementation for User Story 6

- [ ] T072 [US6] Implement TupleSpaceActor.runLoop handling smkExpireCheck (remove expired, notify) in src/ninda/actor/space.nim
- [ ] T073 [US6] Implement scheduleExpirationCheck async timer sending smkExpireCheck periodically in src/ninda/expiration.nim
- [ ] T074 [US6] Implement SpaceConfig.expirationCheckInterval configuration in src/ninda/config.nim
- [ ] T075 [US6] Integrate expiration timer with TupleSpaceActor startup in src/ninda/actor/space.nim
- [ ] T076 [US6] Run User Story 6 tests and verify all pass

**Checkpoint**: Tuple expiration functional

---

## Phase 9: User Story 7 - Type-Safe Tuple API (Priority: P2)

**Goal**: Define tuple schemas at compile time so compiler catches type errors before runtime

**Independent Test**: Define typed tuples and verify compile-time errors for type mismatches

### Tests for User Story 7

- [ ] T077 [P] [US7] Unit test for defineTuple macro generating types in tests/unit/test_macros.nim
- [ ] T078 [P] [US7] Contract test for type-safe write/read/take in tests/contract/test_typed_api.nim

### Implementation for User Story 7

- [ ] T079 [US7] Implement defineTuple macro parsing field definitions in src/ninda/macros/typed.nim
- [ ] T080 [US7] Implement defineTuple macro generating object type in src/ninda/macros/typed.nim
- [ ] T081 [US7] Implement defineTuple macro generating toTuple(T): Tuple converter in src/ninda/macros/typed.nim
- [ ] T082 [US7] Implement defineTuple macro generating fromTuple(typedesc, Tuple): T parser in src/ninda/macros/typed.nim
- [ ] T083 [US7] Implement defineTuple macro generating pattern(T, ...): Pattern builder with wildcards in src/ninda/macros/typed.nim
- [ ] T084 [US7] Implement generic TupleSpace.write[T](t: T) for typed tuples in src/ninda/space.nim
- [ ] T085 [US7] Run User Story 7 tests and verify all pass

**Checkpoint**: Type-safe API functional

---

## Phase 10: User Story 8 - Bulk Operations (Priority: P2)

**Goal**: Write/take multiple tuples in single operation for efficient batch processing

**Independent Test**: Write/take batches and verify atomicity and performance

### Tests for User Story 8

- [ ] T086 [P] [US8] Contract test for writeAll atomicity in tests/contract/test_bulk.nim
- [ ] T087 [P] [US8] Contract test for takeAll with limit in tests/contract/test_bulk.nim

### Implementation for User Story 8

- [ ] T088 [US8] Implement TupleSpaceActor.runLoop handling smkWriteAll (atomic batch write) in src/ninda/actor/space.nim
- [ ] T089 [US8] Implement TupleSpaceActor.runLoop handling smkTakeAll (atomic batch take with limit) in src/ninda/actor/space.nim
- [ ] T090 [US8] Implement TupleSpace.writeAll(tuples, expirations): int in src/ninda/space.nim
- [ ] T091 [US8] Implement TupleSpace.takeAll(pattern, limit): seq[Tuple] in src/ninda/space.nim
- [ ] T092 [US8] Implement TupleSpace.writeAllAsync and takeAllAsync in src/ninda/space.nim
- [ ] T093 [US8] Implement TupleSpace.readAll(pattern): seq[Tuple] in src/ninda/space.nim
- [ ] T094 [US8] Run User Story 8 tests and verify all pass

**Checkpoint**: Bulk operations functional

---

## Phase 11: User Story 9 - Backpressure Control (Priority: P2)

**Goal**: System handles overload gracefully without crashing under high load

**Independent Test**: Send high volume and verify backpressure behavior

### Tests for User Story 9

- [ ] T095 [P] [US9] Unit test for BoundedChannel backpressure strategies in tests/unit/test_channel.nim
- [ ] T096 [P] [US9] Integration test for backpressure under load in tests/integration/test_backpressure.nim

### Implementation for User Story 9

- [ ] T097 [US9] Implement BoundedChannel.send with bpsBlock strategy (await until space) in src/ninda/actor/channel.nim
- [ ] T098 [US9] Implement BoundedChannel.send with bpsDropOldest strategy in src/ninda/actor/channel.nim
- [ ] T099 [US9] Implement BoundedChannel.send with bpsError strategy returning BackpressureError in src/ninda/actor/channel.nim
- [ ] T100 [US9] Implement SpaceManagerConfig with channelSize, backpressureStrategy in src/ninda/config.nim
- [ ] T101 [US9] Implement TupleSpace.metrics(): ChannelMetrics in src/ninda/space.nim
- [ ] T102 [US9] Run User Story 9 tests and verify all pass

**Checkpoint**: Backpressure control functional - P2 complete

---

## Phase 12: User Story 10 - Persistence with WAL (Priority: P3)

**Goal**: Tuple space contents persist across restarts without blocking operations

**Independent Test**: Write tuples, kill process, verify recovery

### Tests for User Story 10

- [ ] T103 [P] [US10] Unit test for WAL entry serialization/deserialization in tests/unit/test_wal.nim
- [ ] T104 [P] [US10] Integration test for crash recovery in tests/integration/test_persistence.nim

### Implementation for User Story 10

- [ ] T105 [P] [US10] Implement PersistenceBackend base type with load/save/remove/clear methods in src/ninda/persistence/backend.nim
- [ ] T106 [P] [US10] Implement MemoryBackend (no persistence) in src/ninda/persistence/memory.nim
- [ ] T107 [US10] Implement WALEntry struct (seqNum, op, tuple, checksum) in src/ninda/persistence/wal.nim
- [ ] T108 [US10] Implement WAL serialization format (8b seqnum, 1b op, 4b len, payload, 4b crc32) in src/ninda/persistence/wal.nim
- [ ] T109 [US10] Implement WALBackend with append-only writes in src/ninda/persistence/wal.nim
- [ ] T110 [US10] Implement WALBackend.load() for recovery in src/ninda/persistence/wal.nim
- [ ] T111 [US10] Implement WALBackend.compact() for log compaction in src/ninda/persistence/wal.nim
- [ ] T112 [US10] Implement PersistenceMessage variant type (pmkWrite, pmkTake, pmkCompact, pmkFlush) in src/ninda/persistence/actor.nim
- [ ] T113 [US10] Implement PersistenceActor with async WAL writes in src/ninda/persistence/actor.nim
- [ ] T114 [US10] Integrate PersistenceActor with TupleSpaceActor (async persistence on write/take) in src/ninda/actor/space.nim
- [ ] T115 [US10] Implement WALConfig and PersistenceConfig types in src/ninda/config.nim
- [ ] T116 [US10] Implement newSpaceManager(config) accepting persistence configuration in src/ninda/manager.nim
- [ ] T117 [US10] Run User Story 10 tests and verify all pass

**Checkpoint**: WAL persistence functional

---

## Phase 13: User Story 11 - Distributed Operation (Priority: P3)

**Goal**: Connect multiple processes to shared tuple space over network

**Independent Test**: Run server and multiple clients, verify they share tuple state

### Tests for User Story 11

- [ ] T118 [P] [US11] Integration test for client-server tuple sharing in tests/integration/test_distributed.nim
- [ ] T119 [P] [US11] Integration test for distributed take atomicity in tests/integration/test_distributed.nim

### Implementation for User Story 11

- [ ] T120 [P] [US11] Implement wire protocol message frame (4b length, 1b type, 8b requestId, payload) in src/ninda/distributed/protocol.nim
- [ ] T121 [P] [US11] Implement MessageType enum (WRITE, READ, TAKE, etc., RESULT_OK, RESULT_NONE, RESULT_ERROR, EVENT) in src/ninda/distributed/protocol.nim
- [ ] T122 [US11] Implement message serialization/deserialization in src/ninda/distributed/protocol.nim
- [ ] T123 [US11] Implement ConnectionActor handling single client connection in src/ninda/distributed/server.nim
- [ ] T124 [US11] Implement ServerActor accepting connections and spawning ConnectionActors in src/ninda/distributed/server.nim
- [ ] T125 [US11] Implement NindaServer with start/stop methods in src/ninda/distributed/server.nim
- [ ] T126 [US11] Implement RemoteProxyActor serializing requests over network in src/ninda/distributed/client.nim
- [ ] T127 [US11] Implement NindaClient with connect/disconnect methods in src/ninda/distributed/client.nim
- [ ] T128 [US11] Implement RemoteTupleSpace with same API as local TupleSpace in src/ninda/distributed/client.nim
- [ ] T129 [US11] Implement bulk operations in wire protocol (WRITE_ALL, TAKE_ALL) in src/ninda/distributed/protocol.nim
- [ ] T130 [US11] Run User Story 11 tests and verify all pass

**Checkpoint**: Distributed operation functional

---

## Phase 14: User Story 12 - Supervision and Fault Tolerance (Priority: P3)

**Goal**: System automatically recovers from actor failures for resilient applications

**Independent Test**: Cause actor failures and verify automatic restart

### Tests for User Story 12

- [ ] T131 [P] [US12] Unit test for supervisor restart strategies in tests/unit/test_supervisor.nim
- [ ] T132 [P] [US12] Integration test for actor crash recovery in tests/integration/test_actor.nim

### Implementation for User Story 12

- [ ] T133 [P] [US12] Implement RestartStrategy enum (rsOneForOne, rsOneForAll, rsRestForOne) in src/ninda/actor/supervisor.nim
- [ ] T134 [P] [US12] Implement RestartPolicy enum (rpAlways, rpTemporary, rpTransient) in src/ninda/actor/supervisor.nim
- [ ] T135 [US12] Implement RestartIntensity struct (maxRestarts, withinSeconds) in src/ninda/actor/supervisor.nim
- [ ] T136 [US12] Implement ChildSpec struct (id, start proc, restart policy, shutdown duration) in src/ninda/actor/supervisor.nim
- [ ] T137 [US12] Implement Supervisor with children, running table, restartHistory in src/ninda/actor/supervisor.nim
- [ ] T138 [US12] Implement Supervisor.start() spawning all children in src/ninda/actor/supervisor.nim
- [ ] T139 [US12] Implement Supervisor.supervise() loop monitoring for failures in src/ninda/actor/supervisor.nim
- [ ] T140 [US12] Implement restart logic per strategy (oneForOne, oneForAll, restForOne) in src/ninda/actor/supervisor.nim
- [ ] T141 [US12] Implement restart intensity checking and SupervisorEscalation in src/ninda/actor/supervisor.nim
- [ ] T142 [US12] Implement Supervisor.stop() for graceful shutdown in src/ninda/actor/supervisor.nim
- [ ] T143 [US12] Integrate RootSupervisor into SpaceManager startup in src/ninda/manager.nim
- [ ] T144 [US12] Implement SupervisionConfig in SpaceManagerConfig in src/ninda/config.nim
- [ ] T145 [US12] Run User Story 12 tests and verify all pass

**Checkpoint**: Supervision functional - P3 complete

---

## Phase 15: CLI & Polish

**Purpose**: CLI tool and cross-cutting improvements

### CLI Implementation

- [ ] T146 [P] Implement CLI argument parsing with subcommands (server, write, read, take, etc.) in src/cli/ninda_cli.nim
- [ ] T147 [P] Implement JSON tuple/pattern parsing for CLI input in src/cli/ninda_cli.nim
- [ ] T148 Implement `ninda server` command (--port, --persist, --sync) in src/cli/ninda_cli.nim
- [ ] T149 Implement `ninda write` command (--space, --expire, --host, --port) in src/cli/ninda_cli.nim
- [ ] T150 Implement `ninda read` command (--space, --timeout, --host, --port) in src/cli/ninda_cli.nim
- [ ] T151 Implement `ninda take` command (--space, --timeout, --host, --port) in src/cli/ninda_cli.nim
- [ ] T152 Implement `ninda try-read` and `ninda try-take` commands in src/cli/ninda_cli.nim
- [ ] T153 Implement `ninda read-all` and `ninda take-all` commands in src/cli/ninda_cli.nim
- [ ] T154 Implement `ninda write-all` command reading from file in src/cli/ninda_cli.nim
- [ ] T155 Implement `ninda subscribe` command with streaming output in src/cli/ninda_cli.nim
- [ ] T156 Implement `ninda info` and `ninda metrics` commands in src/cli/ninda_cli.nim
- [ ] T157 Implement --json flag for JSON output mode in src/cli/ninda_cli.nim
- [ ] T158 Implement CLI exit codes (0=success, 1=error, 2=timeout, 3=connection, 4=invalid, 5=backpressure) in src/cli/ninda_cli.nim

### Polish & Cross-Cutting

- [ ] T159 [P] Update src/ninda.nim with all public exports
- [ ] T160 [P] Add inline documentation comments to all public APIs
- [ ] T161 Run quickstart.md examples and verify all work
- [ ] T162 Run full test suite and verify all tests pass
- [ ] T163 Verify cross-platform compilation (Linux, macOS, Windows)

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies - can start immediately
- **Foundational (Phase 2)**: Depends on Setup - BLOCKS all user stories
- **User Stories (Phase 3-14)**: All depend on Foundational phase completion
  - P1 stories (US1-3) should complete first for MVP
  - P2 stories (US4-9) can proceed after P1
  - P3 stories (US10-12) can proceed after P2
- **Polish (Phase 15)**: Depends on all desired user stories being complete

### User Story Dependencies

| Story | Priority | Dependencies | Can Run In Parallel With |
|-------|----------|--------------|--------------------------|
| US1 Basic Ops | P1 | Foundational | - |
| US2 Non-Blocking | P1 | US1 | - |
| US3 Async | P1 | US2 | - |
| US4 Named Spaces | P2 | US3 | US5, US6, US7, US8, US9 |
| US5 Events | P2 | US3 | US4, US6, US7, US8, US9 |
| US6 Expiration | P2 | US3 | US4, US5, US7, US8, US9 |
| US7 Type-Safe | P2 | US3 | US4, US5, US6, US8, US9 |
| US8 Bulk Ops | P2 | US3 | US4, US5, US6, US7, US9 |
| US9 Backpressure | P2 | US3 | US4, US5, US6, US7, US8 |
| US10 WAL | P3 | US9 | US11, US12 |
| US11 Distributed | P3 | US8 | US10, US12 |
| US12 Supervision | P3 | US3 | US10, US11 |

### Within Each User Story

1. Tests MUST be written FIRST and verified to FAIL
2. Models/types before services
3. Actor handling before user-facing API
4. Core implementation before integration
5. Story tests pass before moving to next priority

### Parallel Opportunities

Within phases marked [P]:
- T003, T004, T005 (Setup)
- T006, T007, T008 (Foundational tests)
- T009, T010 (Types)
- All P2 user stories can run in parallel after P1 complete
- All P3 user stories can run in parallel after dependencies met

---

## Parallel Example: Phase 2 Foundational

```bash
# Launch all foundational tests together:
Task: "Unit test for TupleValue/Tuple/Pattern types in tests/unit/test_tuple.nim"
Task: "Unit test for pattern matching algorithm in tests/unit/test_matching.nim"
Task: "Unit test for BoundedChannel in tests/unit/test_channel.nim"

# Then launch type implementations together:
Task: "Implement TupleValue object variant in src/ninda/tuple.nim"
Task: "Implement Tuple and Pattern type aliases in src/ninda/tuple.nim"
```

---

## Implementation Strategy

### MVP First (P1 Only - User Stories 1-3)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational (CRITICAL - blocks all stories)
3. Complete Phase 3: User Story 1 (Basic Ops)
4. Complete Phase 4: User Story 2 (Non-Blocking)
5. Complete Phase 5: User Story 3 (Async)
6. **STOP and VALIDATE**: Test P1 independently - this is a working tuple space
7. Deploy/demo if ready

### Incremental Delivery

1. P1 Complete → Local tuple space with async support (MVP)
2. P2 Complete → Production-ready local with events, expiration, type-safety
3. P3 Complete → Full distributed system with persistence and fault tolerance

### Task Count Summary

| Phase | Task Count |
|-------|------------|
| Setup | 5 |
| Foundational | 12 |
| US1 Basic Ops | 19 |
| US2 Non-Blocking | 7 |
| US3 Async | 9 |
| US4 Named Spaces | 6 |
| US5 Events | 11 |
| US6 Expiration | 7 |
| US7 Type-Safe | 9 |
| US8 Bulk Ops | 9 |
| US9 Backpressure | 8 |
| US10 WAL | 15 |
| US11 Distributed | 13 |
| US12 Supervision | 15 |
| CLI & Polish | 18 |
| **Total** | **163** |

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps task to specific user story for traceability
- Each user story should be independently completable and testable
- Verify tests FAIL before implementing (TDD)
- Commit after each task or logical group
- Stop at any checkpoint to validate story independently
- Constitution requires Test-First TDD - tests are NOT optional
