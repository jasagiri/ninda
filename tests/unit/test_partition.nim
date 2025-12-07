## Tests for consistent hashing / partition routing

import std/[unittest, sequtils]
import ../../src/ninda/types
import ../../src/ninda/distributed/partition

suite "HashRing":
  test "add and remove nodes":
    var ring = newHashRing()

    ring.addNode("node1")
    ring.addNode("node2")
    ring.addNode("node3")

    check ring.nodeCount == 3
    check "node1" in ring.allNodes
    check "node2" in ring.allNodes
    check "node3" in ring.allNodes

    ring.removeNode("node2")
    check ring.nodeCount == 2
    check "node2" notin ring.allNodes

  test "get node for key":
    var ring = newHashRing()
    ring.addNode("node1")
    ring.addNode("node2")
    ring.addNode("node3")

    let key1 = hashKey("test1")
    let key2 = hashKey("test2")
    let key3 = hashKey("test3")

    # Should get consistent results
    check ring.getNode(key1) == ring.getNode(key1)
    check ring.getNode(key2) == ring.getNode(key2)
    check ring.getNode(key3) == ring.getNode(key3)

  test "get replica nodes":
    var ring = newHashRing(replicationFactor = 3)
    ring.addNode("node1")
    ring.addNode("node2")
    ring.addNode("node3")

    let key = hashKey("test")
    let nodes = ring.getNodes(key)

    check nodes.len == 3
    check "node1" in nodes
    check "node2" in nodes
    check "node3" in nodes

  test "tuple routing":
    var ring = newHashRing()
    ring.addNode("node1")
    ring.addNode("node2")

    let tup1 = toTuple(strVal("task"), intVal(42))
    let tup2 = toTuple(strVal("task"), intVal(99))  # Same first field

    let nodes1 = ring.getNodesForTuple(tup1)
    let nodes2 = ring.getNodesForTuple(tup2)

    # Same first field = same partition
    check nodes1 == nodes2

  test "pattern routing with wildcard":
    var ring = newHashRing()
    ring.addNode("node1")
    ring.addNode("node2")
    ring.addNode("node3")

    # Wildcard pattern - should return all nodes
    let wildcardPattern = toPattern(nilValue(), nilValue())
    let allNodes = ring.getNodesForPattern(wildcardPattern)

    check allNodes.len == 3

    # Specific pattern - should route to subset
    let specificPattern = toPattern(strVal("task"), nilValue())
    let someNodes = ring.getNodesForPattern(specificPattern)

    check someNodes.len <= 3

  test "distribution balance":
    var ring = newHashRing(virtualNodes = 200)  # More vnodes for better distribution
    ring.addNode("node1")
    ring.addNode("node2")
    ring.addNode("node3")

    var counts: array[3, int]

    for i in 0..999:
      let key = hashKey("key" & $i)
      let node = ring.getNode(key)
      case node
      of "node1": counts[0].inc
      of "node2": counts[1].inc
      of "node3": counts[2].inc
      else: discard

    # All nodes should have some keys
    for c in counts:
      check c > 0  # At least some keys

    # Total should be 1000
    check counts[0] + counts[1] + counts[2] == 1000

echo "All partition tests passed"
