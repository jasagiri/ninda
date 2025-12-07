# Implementation Plan: Ninda Tuple Space Library

**Branch**: `001-tuple-space` | **Date**: 2025-12-07 | **Spec**: [spec.md](./spec.md)
**Input**: Feature specification from `/specs/001-tuple-space/spec.md`
**Updated**: 2025-12-07 (Actor model, indexing, backpressure, WAL, bulk ops, supervision, type-safe API)

## Summary

Implement a tuple space library for Nim that solves 12 known issues from existing implementations (Rinda, JavaSpaces, Linda). Core functionality includes write/read/take operations with pattern matching, non-blocking variants, async support, named spaces, event notifications, tuple expiration, pluggable persistence, and distributed operation via network.

**Architecture**: Actor-based with supervision tree (no locks, message passing for concurrency and distribution).

**Key Improvements**:
- First-field indexed pattern matching (O(n/k))
- Bounded channels with backpressure
- Type-safe tuple macros (compile-time checking)
- WAL-based async persistence
- Bulk operations (writeAll, takeAll)
- Erlang-style supervision tree

## Technical Context

**Language/Version**: Nim 2.0+
**Concurrency Model**: Actor model with async message passing (no locks)
**Primary Dependencies**: std/asyncdispatch (async/actors), std/deques (mailboxes), std/net (networking), std/macros (type-safe API)
**Storage**: WAL-based async persistence with pluggable backends
**Testing**: testament (Nim's test framework)
**Target Platform**: Linux, macOS, Windows (cross-platform)
**Project Type**: single (library with CLI)
**Performance Goals**: <1ms local ops, <100μs non-blocking, 10k concurrent ops, O(n/k) pattern matching
**Constraints**: Linear memory scaling, bounded memory via backpressure, no lock contention
**Scale/Scope**: Up to 100,000 tuples, multi-process distributed

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle | Status | Notes |
|-----------|--------|-------|
| I. Test-First | ✅ PASS | Tests will be written before implementation per TDD |
| II. Library-First | ✅ PASS | Ninda is a standalone library with clear boundaries |
| III. CLI Interface | ✅ PASS | CLI will be provided (ninda-cli) with JSON/text output |
| IV. Integration Testing | ✅ PASS | Contract tests for public API, integration tests for distributed |
| V. Observability | ✅ PASS | Structured logging, metrics (channel stats), timing |
| VI. Versioning | ✅ PASS | Semantic versioning, CHANGELOG maintained |
| VII. Simplicity | ✅ PASS | Actor model is simpler than locks; phased implementation |

**Security Compliance**:
- Input validation at API boundaries (tuple size, pattern format)
- No secrets in tuple space (user responsibility, documented)
- Distributed mode requires explicit connection setup

## Project Structure

### Documentation (this feature)

```text
specs/001-tuple-space/
├── plan.md              # This file
├── research.md          # Phase 0 output (16 technical decisions)
├── data-model.md        # Phase 1 output
├── quickstart.md        # Phase 1 output
├── contracts/           # Phase 1 output
└── tasks.md             # Phase 2 output (/speckit.tasks)
```

### Source Code (repository root)

```text
src/
├── ninda/
│   ├── tuple.nim           # Tuple and Pattern types
│   ├── matching.nim        # Pattern matching engine
│   ├── index.nim           # First-field indexing
│   ├── actor/
│   │   ├── channel.nim     # BoundedChannel with backpressure
│   │   ├── supervisor.nim  # Supervision tree
│   │   ├── space.nim       # TupleSpaceActor
│   │   └── manager.nim     # SpaceManagerActor (router)
│   ├── expiration.nim      # Tuple expiration handling
│   ├── events.nim          # Event notification system
│   ├── macros/
│   │   └── typed.nim       # defineTuple macro for type-safe API
│   ├── persistence/
│   │   ├── backend.nim     # Persistence interface
│   │   ├── memory.nim      # In-memory backend
│   │   ├── wal.nim         # WAL implementation
│   │   └── actor.nim       # PersistenceActor
│   ├── distributed/
│   │   ├── protocol.nim    # Wire protocol (serialized messages)
│   │   ├── server.nim      # Server mode (ConnectionActor)
│   │   └── client.nim      # Client mode (RemoteProxyActor)
│   └── logging.nim         # Structured logging
├── ninda.nim               # Main library export
└── cli/
    └── ninda_cli.nim       # CLI tool

tests/
├── unit/
│   ├── test_tuple.nim
│   ├── test_matching.nim
│   ├── test_index.nim
│   ├── test_channel.nim
│   ├── test_supervisor.nim
│   ├── test_wal.nim
│   ├── test_macros.nim
│   └── test_expiration.nim
├── integration/
│   ├── test_actor.nim
│   ├── test_backpressure.nim
│   ├── test_persistence.nim
│   ├── test_concurrent.nim
│   └── test_distributed.nim
└── contract/
    ├── test_api.nim
    ├── test_bulk.nim
    └── test_typed_api.nim
```

**Structure Decision**: Single project structure with Actor-based architecture. New modules: `index.nim` for first-field indexing, `supervisor.nim` for fault tolerance, `wal.nim` + `actor.nim` for async persistence, `macros/typed.nim` for type-safe API.

## Actor Architecture

```
RootSupervisor (OneForOne)
│
├── SpaceManagerActor
│   └── routes to TupleSpaceActors by name
│       │
│       ├── TupleSpaceActor "default"
│       │   ├── IndexedTupleStore (first-field index)
│       │   ├── Waiters (with reply channels)
│       │   └── Subscriptions
│       │
│       ├── TupleSpaceActor "tasks"
│       └── TupleSpaceActor "results"
│
├── PersistenceActor
│   └── WAL file (async writes, background compaction)
│
└── ServerActor (optional, distributed mode)
    └── Supervisor (OneForOne)
        ├── ConnectionActor client-1
        └── ConnectionActor client-2
```

**Key Features**:
- Supervision tree auto-restarts failed actors
- Bounded channels with configurable backpressure
- First-field indexing for O(n/k) pattern matching
- WAL persistence is async (non-blocking to operations)
- Bulk operations are atomic within actor

## Implementation Phases

| Phase | Priority | Features |
|-------|----------|----------|
| P1 | MVP | Basic ops, non-blocking, async, bounded channels, first-field index |
| P2 | Core | Named spaces, events, expiration, bulk ops, type-safe macros, backpressure |
| P3 | Production | WAL persistence, distributed, supervision tree |

## Complexity Tracking

> No violations. All added complexity serves identified problems from existing implementations.

| Feature | Why Needed | Simpler Alternative Rejected |
|---------|------------|------------------------------|
| First-field indexing | O(n) → O(n/k) for common patterns | Linear scan too slow at 100k tuples |
| Bounded channels | Prevent OOM under load | Unbounded queues cause crashes |
| Supervision tree | Auto-recovery from failures | Manual restart is error-prone |
| WAL persistence | Durability without blocking | Sync writes add latency |
| Type-safe macros | Compile-time error detection | Runtime errors hard to debug |
