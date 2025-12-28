# Distributed Guide

Guide to running Ninda in a distributed configuration.

## Table of Contents

1. [Overview](#overview)
2. [Consistency Models](#consistency-models)
3. [Cluster Setup](#cluster-setup)
4. [CRDT Operations](#crdt-operations)
5. [Consensus Operations](#consensus-operations)
6. [Partition Routing](#partition-routing)
7. [Gossip Protocol](#gossip-protocol)
8. [Failure Handling](#failure-handling)

## Overview

Ninda supports distributed deployment with two consistency models:

```mermaid
graph TB
    subgraph Cluster["Ninda Cluster"]
        N1((Node 1))
        N2((Node 2))
        N3((Node 3))

        N1 <-->|Gossip| N2
        N2 <-->|Gossip| N3
        N3 <-->|Gossip| N1
    end

    C1[Client] --> N1
    C2[Client] --> N2
```

| Model | Latency | Availability | Use Case |
|-------|---------|--------------|----------|
| Eventual (CRDT) | Low | High | General workloads |
| Strong (Raft) | Higher | Lower | Critical operations |

## Consistency Models

### Eventual Consistency (CRDT)

Uses Conflict-free Replicated Data Types for eventual consistency:

- **Writes**: Immediately visible locally
- **Reads**: May return stale data
- **Takes**: Claim-based protocol prevents conflicts
- **Convergence**: Guaranteed after gossip rounds

### Strong Consistency (Raft)

Uses Raft consensus for linearizable operations:

- **Writes**: Wait for leader + majority ACK
- **Reads**: Consistent after leader confirmation
- **Takes**: Atomic with consensus
- **Latency**: Network round-trips required

## Cluster Setup

### Creating a Node

```nim
import ninda/distributed/cluster

# Create cluster node
let node = newClusterNode(
  nodeId = "node-1",
  host = "127.0.0.1",
  port = 9000
)

# Configure gossip
let gossipConfig = GossipConfig(
  intervalMs: 1000,     # Gossip every second
  fanout: 3,            # Contact 3 peers per round
  suspectTimeout: 5000, # Mark suspect after 5s
  deadTimeout: 30000    # Mark dead after 30s
)

let node = newClusterNode("node-1", "0.0.0.0", 9000, gossipConfig)
```

### Adding Peers

```nim
# Add peer nodes
node.addPeer("node-2", "192.168.1.2", 9000)
node.addPeer("node-3", "192.168.1.3", 9000)

# Remove a peer
node.removePeer("node-2")
```

### Starting the Cluster

```nim
# Start node (begins accepting connections and gossip)
await node.start()

# Write to distributed space
await node.write(toTuple(strVal("task"), intVal(42)))

# Read from distributed space
let result = await node.read(toPattern(strVal("task"), nilValue()))

# Stop node
node.stop()
```

## CRDT Operations

### Vector Clocks

Track causality across nodes:

```nim
import ninda/distributed/crdt_space

# Vector clock operations
var vc1 = newVectorClock()
vc1.increment("node-1")

var vc2 = newVectorClock()
vc2.increment("node-2")

# Compare
vc1 < vc2   # false (concurrent)
vc1 == vc2  # false
vc1.concurrent(vc2)  # true

# Merge
vc1.merge(vc2)
```

### CRDT Tuple Space

```nim
let space = newCRDTTupleSpace("node-1")

# Add tuple (returns UID)
let uid = space.add(toTuple(strVal("data"), intVal(1)))

# Find tuple
let found = space.findFirst(toPattern(strVal("data"), nilValue()))
if found.isSome:
  echo found.get().data

# Find all
let all = space.findAll(toPattern(strVal("data"), nilValue()))

# Get delta for sync
let delta = space.getDelta(peerVectorClock)

# Apply delta from peer
space.applyDelta(receivedDelta)
```

### Claim Protocol (Take)

The claim protocol ensures only one node successfully takes a tuple:

```mermaid
sequenceDiagram
    participant A as Node A
    participant TS as Tuple Space
    participant B as Node B

    Note over A,B: 1. Claim Phase
    A->>TS: claim(tupleUid, nodeA)

    Note over A,B: 2. Propagation Phase
    A->>B: gossip(claim)
    B->>A: ack

    Note over A,B: 3. Confirmation Phase
    A->>TS: confirmClaim(tupleUid)
    TS->>A: tuple data
```

1. **Claim Phase**

```nim
# Node attempts to claim a tuple
let success = space.claim(tupleUid, myNodeId)
```

2. **Propagation Phase**

```nim
# Wait for claim to spread via gossip
await sleepAsync(gossipInterval * 2)
```

3. **Confirmation Phase**

```nim
# Confirm the claim
let result = space.confirmClaim(tupleUid, myNodeId)
if result.isSome:
  echo "Successfully took: ", result.get().data
```

## Consensus Operations

### Raft Consensus

For strong consistency:

```nim
import ninda/distributed/consensus

# Create Raft node
let raft = newRaftNode("node-1", @["node-2", "node-3"])

# Start consensus
await raft.start()

# Propose a write (strong consistency)
let result = await raft.proposeWrite(toTuple(strVal("critical"), intVal(1)))

# Propose a take (strong consistency)
let taken = await raft.proposeTake(toPattern(strVal("critical"), nilValue()))

# Check leadership
if raft.isLeader():
  echo "This node is the leader"
```

### Raft States

| State | Description |
|-------|-------------|
| Follower | Default state, follows leader |
| Candidate | Requesting votes for election |
| Leader | Handles client requests, replicates log |

### Leader Election

```mermaid
stateDiagram-v2
    [*] --> Follower

    Follower --> Candidate: election timeout
    Candidate --> Leader: receive majority votes
    Candidate --> Follower: discover higher term
    Leader --> Follower: discover higher term
    Candidate --> Candidate: election timeout

    Leader --> Leader: send heartbeats
```

## Partition Routing

### Hash Ring

Consistent hashing for tuple routing:

```mermaid
graph TB
    subgraph Ring["Hash Ring"]
        direction TB
        N1((Node1))
        N2((Node2))
        N3((Node3))
    end

    T1["key: 'user-123'"] -.->|hash| N1
    T2["key: 'order-456'"] -.->|hash| N2
    T3["key: 'item-789'"] -.->|hash| N3
```

```nim
import ninda/distributed/partition

# Create hash ring
var ring = newHashRing()

# Add nodes
ring.addNode("node-1")
ring.addNode("node-2")
ring.addNode("node-3")

# Get responsible node for a tuple
let nodes = ring.getNodesForTuple(toTuple(strVal("key"), intVal(1)))
echo "Responsible nodes: ", nodes

# Get nodes for a pattern
let nodes = ring.getNodesForPattern(toPattern(strVal("key"), nilValue()))

# Remove a node (tuples redistributed)
ring.removeNode("node-2")
```

### Replication Factor

```nim
# Default replication factor: 3
# Tuples stored on N nearest nodes in the ring

let nodes = ring.getNodesForTuple(tuple)
# Returns up to 3 node IDs for replication
```

### Virtual Nodes

Each physical node has multiple virtual positions on the ring for better distribution:

```
Physical Node     Virtual Nodes (positions on ring)
──────────────    ──────────────────────────────────
node-1            node-1_v0, node-1_v1, node-1_v2
node-2            node-2_v0, node-2_v1, node-2_v2
node-3            node-3_v0, node-3_v1, node-3_v2
```

## Gossip Protocol

```mermaid
sequenceDiagram
    participant A as Node A
    participant B as Node B
    participant C as Node C

    loop Every interval
        A->>B: gmPing
        B->>A: gmPong + delta
        A->>A: merge state

        B->>C: gmPing
        C->>B: gmPong + delta
        B->>B: merge state
    end
```

### Gossip Configuration

```nim
let config = GossipConfig(
  intervalMs: 1000,      # How often to gossip
  fanout: 3,             # Peers to contact per round
  suspectTimeout: 5000,  # Time before marking suspect
  deadTimeout: 30000     # Time before marking dead
)
```

### Gossip Message Types

| Type | Purpose |
|------|---------|
| `gmPing` | Health check request |
| `gmPong` | Health check response |
| `gmDelta` | State synchronization |
| `gmDeltaRequest` | Request state delta |
| `gmJoin` | New node joining |
| `gmLeave` | Node leaving |

### Peer Status

```mermaid
stateDiagram-v2
    [*] --> nsUnknown: discover

    nsUnknown --> nsAlive: heartbeat received
    nsAlive --> nsAlive: heartbeat received
    nsAlive --> nsSuspect: missed heartbeats
    nsSuspect --> nsAlive: heartbeat received
    nsSuspect --> nsDead: timeout exceeded

    nsDead --> [*]: remove from cluster
```

```nim
type NodeStatus* = enum
  nsUnknown   # Initial state
  nsAlive     # Recently seen
  nsSuspect   # Missed heartbeats
  nsDead      # Presumed failed
```

### Membership Protocol

```mermaid
sequenceDiagram
    participant New as New Node
    participant Cluster as Existing Cluster

    New->>Cluster: gmJoin
    Cluster->>New: peer list + state
    New->>Cluster: join hash ring
    loop Periodic
        New->>Cluster: gossip
        Cluster->>New: gossip
    end
```

## Failure Handling

### Node Failure Detection

1. **Missed heartbeats**: Node not seen for `suspectTimeout`
2. **Mark suspect**: Continue monitoring
3. **Confirm dead**: Not seen for `deadTimeout`
4. **Remove from ring**: Redistribute tuples

### Tuple Recovery

When a node fails:

1. Remaining replicas continue serving
2. New replicas created on healthy nodes
3. Gossip synchronizes state

### Split Brain Prevention

- Raft requires majority for consensus
- CRDT operations converge after partition heals
- Hash ring provides deterministic routing

### Example: Handling Node Failure

```nim
# Monitor cluster health
let (tuples, peers, alive) = node.stats()
echo "Tuples: ", tuples
echo "Total peers: ", peers
echo "Alive peers: ", alive

if alive < peers div 2:
  echo "Warning: Less than majority alive"
```

### Worker Supervision

For worker-level fault tolerance within a node, see the [User Guide - Fault Tolerance](./user-guide.md#fault-tolerance) section which covers:

- **SupervisedSystem**: Integrated supervisor + monitor
- **WorkerMonitor**: Tuple space based heartbeat monitoring
- **Supervisor**: Restart strategies (OneForOne, OneForAll, RestForOne)

## Wire Protocol

### Message Format

```
┌────────────┬────────────┬──────────────┬────────────┐
│  Length    │  MsgType   │   Payload    │  Checksum  │
│  (4 bytes) │  (1 byte)  │  (variable)  │  (4 bytes) │
└────────────┴────────────┴──────────────┴────────────┘
```

### Message Types

| Type | Code | Description |
|------|------|-------------|
| `mtWrite` | 0 | Write tuple |
| `mtRead` | 1 | Blocking read |
| `mtTake` | 2 | Blocking take |
| `mtTryRead` | 3 | Non-blocking read |
| `mtTryTake` | 4 | Non-blocking take |
| `mtResultOk` | 10 | Success response |
| `mtResultNone` | 11 | No match |
| `mtResultError` | 12 | Error response |

## Deployment Recommendations

### Minimum Cluster Size

- **CRDT mode**: 2+ nodes (no minimum for availability)
- **Raft mode**: 3+ nodes (requires majority)

### Network Configuration

- Use dedicated network for gossip
- Configure appropriate timeouts for network latency
- Consider firewall rules for cluster ports

### Monitoring

```nim
# Periodic health check
proc healthCheck(node: ClusterNode) {.async.} =
  while true:
    let stats = node.stats()
    log "tuples=", stats.tuples, " alive=", stats.alive, "/", stats.peers
    await sleepAsync(10000)
```
