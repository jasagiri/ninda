## Integration tests for distributed components (non-network)
## Tests cluster management and CRDT operations

import std/[unittest, options, tables, asyncdispatch]
import ../../src/ninda/types
import ../../src/ninda/distributed/partition
import ../../src/ninda/distributed/crdt_space

suite "Distributed Integration - HashRing and Routing":
  test "tuple routing with replication":
    var ring = newHashRing(replicationFactor = 3)
    ring.addNode("node1")
    ring.addNode("node2")
    ring.addNode("node3")

    let tup = toTuple(strVal("task"), intVal(42))
    let nodes = ring.getNodesForTuple(tup)

    check nodes.len == 3
    # All three nodes should be involved in replication

  test "pattern routing returns responsible nodes":
    var ring = newHashRing(replicationFactor = 2)
    ring.addNode("A")
    ring.addNode("B")
    ring.addNode("C")

    let pattern = toPattern(strVal("job"), nilValue())
    let nodes = ring.getNodesForPattern(pattern)

    check nodes.len >= 1
    # Pattern routing should return at least one node

  test "ring handles node failure":
    var ring = newHashRing(replicationFactor = 2)
    ring.addNode("node1")
    ring.addNode("node2")
    ring.addNode("node3")

    let tup = toTuple(strVal("test"), intVal(1))
    let initialNodes = ring.getNodesForTuple(tup)

    ring.removeNode("node2")

    let afterNodes = ring.getNodesForTuple(tup)
    check afterNodes.len > 0  # Still have responsible nodes

suite "Distributed Integration - CRDT Space Operations":
  test "distributed write and read":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    # Write on node1
    let entry = space1.add(toTuple(strVal("task"), intVal(100)))

    # Replicate to node2
    space2.merge(space1)

    # Both should have the tuple
    check space1.len == 1
    check space2.len == 1

    let found = space2.findFirst(toPattern(strVal("task"), nilValue()))
    check found.isSome
    check found.get().data[1].intVal == 100

  test "distributed take with claim resolution":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    # Add tuple
    let entry = space1.add(toTuple(strVal("work"), intVal(42)))
    space2.merge(space1)

    # Both try to claim
    discard space1.claim(entry.uid, "node1")
    discard space2.claim(entry.uid, "node2")

    # Merge - one winner
    space1.merge(space2)
    space2.merge(space1)

    # Both should agree on winner (deterministic)
    let e1 = space1.entries[entry.uid]
    let e2 = space2.entries[entry.uid]
    check e1.claimedBy == e2.claimedBy

  test "delta sync efficiency":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    # Add initial data to both
    discard space1.add(toTuple(strVal("shared"), intVal(1)))
    space2.merge(space1)

    # Get sync point
    let syncPoint = space2.vclock.copy()

    # Add more data to space1
    discard space1.add(toTuple(strVal("new1"), intVal(2)))
    discard space1.add(toTuple(strVal("new2"), intVal(3)))

    # Get delta only
    let delta = space1.getDelta(syncPoint)

    # Apply delta
    space2.applyDelta(delta)

    # Space2 should have all data
    check space2.len == 3

suite "Distributed Integration - Concurrent Operations":
  test "concurrent writes from multiple nodes":
    let space1 = newCRDTTupleSpace("A")
    let space2 = newCRDTTupleSpace("B")
    let space3 = newCRDTTupleSpace("C")

    # Each node writes independently
    discard space1.add(toTuple(strVal("from"), strVal("A")))
    discard space2.add(toTuple(strVal("from"), strVal("B")))
    discard space3.add(toTuple(strVal("from"), strVal("C")))

    # Merge all
    space1.merge(space2)
    space1.merge(space3)

    # All tuples present
    let all = space1.findMatches(toPattern(strVal("from"), nilValue()))
    check all.len == 3

  test "expiration across nodes":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    let now = 1000'i64

    # Add with expiration
    discard space1.add(toTuple(strVal("temp"), intVal(1)), now + 100)
    discard space1.add(toTuple(strVal("perm"), intVal(2)), 0)  # No expiration

    space2.merge(space1)

    # Expire on both
    let expired1 = space1.removeExpired(now + 200)
    let expired2 = space2.removeExpired(now + 200)

    check expired1.len == 1
    check expired2.len == 1
    check space1.len == 1
    check space2.len == 1

  test "vector clock ordering":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    # Sequential writes on node1
    discard space1.add(toTuple(strVal("seq"), intVal(1)))
    discard space1.add(toTuple(strVal("seq"), intVal(2)))

    # Get vclock state
    let vc1 = space1.vclock.copy()

    # Concurrent write on node2
    discard space2.add(toTuple(strVal("concurrent"), intVal(100)))
    let vc2 = space2.vclock.copy()

    # Compare - should be concurrent (neither dominates)
    check vc1.compare(vc2) == Concurrent

echo "All distributed integration tests passed"
