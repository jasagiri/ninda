# Architecture

Internal architecture and design of Ninda.

## Table of Contents

1. [Overview](#overview)
2. [Core Components](#core-components)
3. [Actor Model](#actor-model)
4. [Index System](#index-system)
5. [Event System](#event-system)
6. [Persistence](#persistence)
7. [Fault Tolerance](#fault-tolerance)
8. [Distributed Architecture](#distributed-architecture)

## Overview

```mermaid
graph TB
    subgraph Application
        App[Application Code]
    end

    subgraph API["SpaceManager API"]
        SM[SpaceManager]
    end

    subgraph Spaces["Tuple Spaces"]
        TS1[TupleSpace<br/>default]
        TS2[TupleSpace<br/>orders]
        TS3[TupleSpace<br/>inventory]
    end

    subgraph Channel["Message Channel"]
        BC[BoundedChannel]
    end

    subgraph Actor["TupleSpaceActor"]
        IDX[Index]
        WAIT[Waiters]
        SUB[Subscriptions]
        EXP[Expiration]
    end

    subgraph Storage["Persistence"]
        WAL[WAL<br/>Optional]
    end

    App --> SM
    SM --> TS1
    SM --> TS2
    SM --> TS3
    TS1 --> BC
    TS2 --> BC
    TS3 --> BC
    BC --> Actor
    Actor --> WAL
```

## Core Components

### SpaceManager

- Manages multiple named tuple spaces
- Routes operations to appropriate actors
- Handles WAL initialization and recovery
- Provides user-facing API handles

```
src/ninda/manager.nim
```

### TupleSpace

- User-facing handle to a tuple space
- Thin wrapper over message passing
- Provides sync/async API variants

```
src/ninda/space.nim
```

### Types

- `TupleValue`: Discriminated union for values
- `Tuple`: Sequence of TupleValues
- `Pattern`: Tuple with wildcards
- `TupleEntry`: Internal storage format

```
src/ninda/types.nim
```

## Actor Model

Each tuple space is backed by a single actor (TupleSpaceActor) that processes messages sequentially, ensuring thread-safety without locks.

### Message Flow

```mermaid
sequenceDiagram
    participant User as User Code
    participant TS as TupleSpace
    participant BC as BoundedChannel
    participant Actor as TupleSpaceActor
    participant Reply as Reply Channel

    User->>TS: writeAsync()
    TS->>BC: send(WriteMessage)
    BC->>Actor: deliver message
    Actor->>Actor: Process write
    Actor->>Actor: Update index
    Actor->>Actor: Notify waiters
    Actor->>Actor: Emit events
    Actor->>Reply: send result
    Reply->>User: receive result
```

### Message Types

```nim
type SpaceMessage* = object
  case kind*: SpaceMessageKind
  of smkWrite:
    writeData*: Tuple
    writeExpiration*: int64
    writeReply*: BoundedChannel[WriteResult]
  of smkRead, smkTryRead:
    readPattern*: Pattern
    readTimeout*: int64
    readReply*: BoundedChannel[Option[Tuple]]
  of smkTake, smkTryTake:
    takePattern*: Pattern
    takeTimeout*: int64
    takeReply*: BoundedChannel[Option[Tuple]]
  # ... etc
```

### Bounded Channels

Custom implementation for message passing:

- Fixed capacity with backpressure
- Non-blocking try operations
- Async-compatible
- Thread-safe

```
src/ninda/actor/channel.nim
```

## Index System

First-field indexing for O(1) lookups on common patterns.

### Index Structure

```mermaid
graph LR
    subgraph Index["First-Field Index"]
        direction TB
        TASK["task"]
        ORDER["order"]
        CONFIG["config"]
        WILD["WILDCARD"]
    end

    subgraph Entries1["Entries"]
        E1["Entry1"]
        E2["Entry2"]
        E3["Entry3"]
    end

    subgraph Entries2["Entries"]
        E4["Entry4"]
        E5["Entry5"]
    end

    subgraph Entries3["Entries"]
        E6["Entry6"]
    end

    subgraph Entries4["Entries"]
        E7["Entry7"]
        E8["Entry8"]
    end

    TASK --> E1
    TASK --> E2
    TASK --> E3
    ORDER --> E4
    ORDER --> E5
    CONFIG --> E6
    WILD --> E7
    WILD --> E8
```

### Matching Algorithm

1. **Exact first field**: Direct lookup in index
2. **Wildcard first field**: Full scan required
3. **Nested matching**: Recursive value comparison

```nim
proc matchPattern(entry: Tuple, pattern: Pattern): bool =
  if entry.len != pattern.len:
    return false
  for i in 0..<entry.len:
    if pattern[i].kind != tvkNil:  # Not wildcard
      if entry[i] != pattern[i]:
        return false
  return true
```

## Event System

Reactive notifications for tuple space operations.

### Subscription Model

```mermaid
flowchart TB
    subgraph Actor["TupleSpaceActor"]
        subgraph Subs["Subscriptions"]
            S1["Pattern: ('task', *)<br/>Events: {evWrite, evTake}<br/>Channel: → Subscriber"]
        end
    end

    subgraph Subscriber["Subscriber"]
        Recv["recvEvent()"]
    end

    Actor -->|On matching event| EC["EventChannel.send(TupleEvent)"]
    EC --> Recv
```

### Event Types

| Event | Trigger |
|-------|---------|
| `evWrite` | Tuple written to space |
| `evTake` | Tuple removed from space |
| `evExpire` | Tuple TTL expired |

## Persistence

Write-Ahead Log (WAL) for durability.

### WAL Format

```mermaid
packet-beta
  0-63: "SeqNum (8 bytes)"
  64-71: "OpType (1 byte)"
  72-103: "PayloadLen (4 bytes)"
  104-167: "Payload (variable)"
  168-199: "Checksum (4 bytes)"
```

Alternative representation:

| Field | Size | Description |
|-------|------|-------------|
| SeqNum | 8 bytes | Sequence number |
| OpType | 1 byte | Operation type; bit `0x80` says that the payload begins with a space name |
| PayloadLen | 4 bytes | Length of the payload |
| Payload | variable | Length of the space name (4 bytes), the name, the serialized tuple |
| Checksum | 4 bytes | CRC32 checksum |

A log of ninda 0.1.0 has no space names. It is still read: its tuples go to the
default space. ninda 0.1.0 cannot read a log written by this version.

### Operations

| Op | Description |
|----|-------------|
| `walWrite` | Tuple written |
| `walTake` | Tuple taken |
| `walExpire` | Tuple expired |

### Recovery Process

1. Move what cannot be read at the end of the log (a record cut short by a crash) to `<log>.corrupt`
2. Load all WAL entries
3. Keep the writes that no take has ended. Each take ends one write of an equal tuple in the same space
4. Replay them, in the order written, to the space they were written to

Expiration times are not in the log: a restored tuple does not expire.

```nim
proc replayWAL(manager: SpaceManager) =
  for entry in liveEntries(manager.wal.load()):
    manager.space(entry.space).write(entry.tupleData)  # without logging it again
```

### Compaction

Removes obsolete entries:

```nim
manager.compact()  # Rewrite WAL with only live tuples
```

## Fault Tolerance

Ninda provides a "ninda way" of fault tolerance using the tuple space as the central coordination mechanism.

### Architecture Overview

```mermaid
graph TB
    subgraph SupervisedSystem
        subgraph Supervisor
            RS[Restart Strategy]
            IL[Intensity Limits]
            CS[Child Specs]
        end

        subgraph WorkerMonitor
            WR[Worker Registry]
            ST[State Tracking]
            DC[Dead Callback]
        end

        subgraph TupleSpace["TupleSpace ('_supervision')"]
            HB["('_heartbeat', workerId, timestamp)"]
        end

        WorkerMonitor --> TupleSpace
        Supervisor --> WorkerMonitor
    end
```

### Supervisor

Manages restart strategies without automatic monitoring:

```
src/ninda/actor/supervisor.nim
```

| Strategy | Behavior |
|----------|----------|
| `rsOneForOne` | Restart only the failed child |
| `rsOneForAll` | Restart all children on any failure |
| `rsRestForOne` | Restart failed child and children after it |

### WorkerMonitor

Tuple space based heartbeat monitoring:

```
src/ninda/actor/monitor.nim
```

**Heartbeat Flow:**

```mermaid
sequenceDiagram
    participant W as Worker
    participant TS as TupleSpace
    participant M as Monitor

    W->>TS: sendHeartbeat()
    Note over W,TS: write to space

    M->>TS: checkWorkers()
    Note over TS,M: read heartbeats

    TS->>M: state update
    Note over M: wsRunning / wsSuspected / wsDead
```

**State Transitions:**

```mermaid
stateDiagram-v2
    [*] --> wsRunning: registered

    wsRunning --> wsRunning: heartbeat received
    wsRunning --> wsSuspected: missed heartbeat

    wsSuspected --> wsRunning: heartbeat received
    wsSuspected --> wsDead: threshold exceeded

    wsDead --> [*]: onWorkerDead callback
```

### SupervisedSystem

Integrates Supervisor + WorkerMonitor:

```
src/ninda/actor/supervised.nim
```

- Wraps worker tasks with automatic heartbeat sending
- Monitors workers via tuple space
- Triggers Supervisor restart on worker death
- Respects intensity limits to prevent restart storms

## Distributed Architecture

### Components

```mermaid
graph TB
    subgraph ClusterNode
        subgraph HashRing
            HR[Consistent hashing<br/>for tuple routing]
        end

        subgraph CRDTTupleSpace
            LWW[LWW Register]
            VC[Vector Clock]
            CP[Claim Protocol]
        end

        subgraph Gossip
            GS[Peer discovery &<br/>state synchronization]
        end

        subgraph Consensus["Consensus (Raft)"]
            RF[Strong consistency<br/>for critical operations]
        end

        HashRing --> CRDTTupleSpace
        CRDTTupleSpace --> Gossip
        Consensus --> CRDTTupleSpace
    end
```

### Consistent Hashing

Hash ring for tuple routing:

```mermaid
graph TB
    subgraph Ring["Hash Ring"]
        N1((Node1))
        N2((Node2))
        N3((Node3))
        N4((Node4))

        N1 --- N2
        N2 --- N3
        N3 --- N4
        N4 --- N1
    end

    T1[Tuple A] -.-> N1
    T2[Tuple B] -.-> N2
    T3[Tuple C] -.-> N3
```

- Tuples hashed by first field
- Routed to N nearest nodes (replication)
- Handles node join/leave gracefully

### CRDT (Conflict-free Replicated Data Types)

Eventual consistency without coordination:

| Component | CRDT Type | Purpose |
|-----------|-----------|---------|
| Tuples | LWW-Element-Set | Add/remove with timestamp |
| Claims | Map[UID, NodeId] | Take ownership |
| Metadata | Vector Clock | Causality tracking |

### Claim Protocol (Take)

1. **Claim**: Node marks tuple as claimed
2. **Propagate**: Claim spreads via gossip
3. **Confirm**: After propagation delay, confirm ownership
4. **Remove**: Remove tuple from space

```mermaid
sequenceDiagram
    participant A as Node A
    participant B as Node B

    A->>B: claim(tuple)
    B->>A: sync claims
    A->>B: confirm(tuple)
    A->>B: remove(tuple)
```

### Raft Consensus

For strong consistency requirements:

- Leader election
- Log replication
- State machine application

See [Distributed Guide](./distributed.md) for details.

## Directory Structure

```
src/ninda/
├── types.nim           # Core types
├── matching.nim        # Pattern matching
├── index.nim           # First-field index
├── events.nim          # Event types
├── errors.nim          # Error types
├── logging.nim         # Logging utilities
├── space.nim           # TupleSpace API
├── manager.nim         # SpaceManager
├── cli.nim             # CLI tool
├── actor/
│   ├── channel.nim     # Bounded channels
│   ├── messages.nim    # Message types
│   ├── space.nim       # TupleSpaceActor
│   ├── supervisor.nim  # Restart strategies
│   ├── monitor.nim     # Heartbeat monitoring
│   └── supervised.nim  # Integrated supervision
├── persistence/
│   └── wal.nim         # Write-ahead log
├── distributed/
│   ├── protocol.nim    # Wire protocol
│   ├── client.nim      # TCP client
│   ├── server.nim      # TCP server
│   ├── partition.nim   # Hash ring
│   ├── crdt_space.nim  # CRDT space
│   ├── cluster.nim     # Cluster management
│   └── consensus.nim   # Raft consensus
└── macros/
    └── typed.nim       # Type-safe macros
```
