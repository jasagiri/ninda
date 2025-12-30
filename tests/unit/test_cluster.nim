## Unit tests for Distributed Cluster module
##
## Tests ClusterNode, GossipConfig, peer management (non-network parts)

import std/[unittest, tables, options]
import ../../src/ninda/types
import ../../src/ninda/distributed/cluster
import ../../src/ninda/distributed/crdt_space
import ../../src/ninda/distributed/partition

suite "GossipConfig":
  test "default gossip config":
    let config = DefaultGossipConfig
    check config.intervalMs == 1000
    check config.fanout == 3
    check config.suspectTimeout == 5000
    check config.deadTimeout == 30000

  test "custom gossip config":
    let config = GossipConfig(
      intervalMs: 500,
      fanout: 5,
      suspectTimeout: 3000,
      deadTimeout: 15000
    )
    check config.intervalMs == 500
    check config.fanout == 5
    check config.suspectTimeout == 3000
    check config.deadTimeout == 15000

suite "NodeStatus":
  test "status values":
    check nsUnknown.ord >= 0
    check nsAlive.ord >= 0
    check nsSuspect.ord >= 0
    check nsDead.ord >= 0

  test "status values are distinct":
    check nsUnknown != nsAlive
    check nsAlive != nsSuspect
    check nsSuspect != nsDead

suite "PeerInfo":
  test "create peer info":
    let peer = PeerInfo(
      nodeId: "node-2",
      host: "localhost",
      port: 9998,
      status: nsUnknown,
      lastSeen: 0,
      vclock: newVectorClock()
    )
    check peer.nodeId == "node-2"
    check peer.host == "localhost"
    check peer.port == 9998
    check peer.status == nsUnknown
    check peer.lastSeen == 0

suite "ClusterNode - Creation":
  test "create cluster node":
    let node = newClusterNode("node-1", "localhost", 9999)
    check node.nodeId == "node-1"
    check node.host == "localhost"
    check node.port == 9999
    check node.running == false

  test "create with custom gossip config":
    let config = GossipConfig(
      intervalMs: 2000,
      fanout: 2,
      suspectTimeout: 10000,
      deadTimeout: 60000
    )
    let node = newClusterNode("node-1", "localhost", 9999, config)
    check node.gossipConfig.intervalMs == 2000
    check node.gossipConfig.fanout == 2

  test "node adds self to ring":
    let node = newClusterNode("self-node", "localhost", 9999)
    # Self should be in the ring - use partition module function
    let testTup: Tuple = @[strVal("test")]
    let nodes = getNodesForTuple(node.ring, testTup)
    check nodes.len > 0

suite "ClusterNode - Peer Management":
  test "add peer":
    let node = newClusterNode("node-1", "localhost", 9999)
    node.addPeer("node-2", "192.168.1.2", 9998)
    check "node-2" in node.peers
    check node.peers["node-2"].host == "192.168.1.2"
    check node.peers["node-2"].port == 9998
    check node.peers["node-2"].status == nsUnknown

  test "add multiple peers":
    let node = newClusterNode("node-1", "localhost", 9999)
    node.addPeer("node-2", "host2", 9998)
    node.addPeer("node-3", "host3", 9997)
    node.addPeer("node-4", "host4", 9996)
    check node.peers.len == 3

  test "remove peer":
    let node = newClusterNode("node-1", "localhost", 9999)
    node.addPeer("node-2", "host2", 9998)
    check "node-2" in node.peers
    node.removePeer("node-2")
    check "node-2" notin node.peers

  test "remove nonexistent peer":
    let node = newClusterNode("node-1", "localhost", 9999)
    # Should not raise exception
    node.removePeer("nonexistent")
    check node.peers.len == 0

suite "ClusterNode - Statistics":
  test "stats empty cluster":
    let node = newClusterNode("node-1", "localhost", 9999)
    let s = node.stats()
    check s.tuples == 0
    check s.peers == 0
    check s.alive == 0

  test "stats with peers":
    let node = newClusterNode("node-1", "localhost", 9999)
    node.addPeer("node-2", "host2", 9998)
    node.addPeer("node-3", "host3", 9997)
    let s = node.stats()
    check s.peers == 2
    # Peers start as unknown, not alive
    check s.alive == 0

suite "ClusterNode - CRDT Space Integration":
  test "node has crdt space":
    let node = newClusterNode("node-1", "localhost", 9999)
    check node.space != nil

  test "crdt space uses node id":
    let node = newClusterNode("my-node", "localhost", 9999)
    # Space should track writes with node id
    discard node.space.add(@[strVal("test")])
    let s = node.stats()
    check s.tuples == 1

suite "GossipMsgType":
  test "message types defined":
    check gmPing.ord >= 0
    check gmPong.ord >= 0
    check gmDelta.ord >= 0
    check gmDeltaRequest.ord >= 0
    check gmJoin.ord >= 0
    check gmLeave.ord >= 0

suite "GossipMessage":
  test "create ping message":
    let msg = GossipMessage(
      msgType: gmPing,
      senderId: "node-1",
      senderVclock: newVectorClock(),
      delta: none(CRDTDelta),
      peerList: @[]
    )
    check msg.msgType == gmPing
    check msg.senderId == "node-1"

  test "create delta message":
    let vclock = newVectorClock()
    vclock.increment("node-1")
    let msg = GossipMessage(
      msgType: gmDelta,
      senderId: "node-1",
      senderVclock: vclock,
      delta: none(CRDTDelta),
      peerList: @[]
    )
    check msg.msgType == gmDelta

  test "create join message":
    let msg = GossipMessage(
      msgType: gmJoin,
      senderId: "new-node",
      senderVclock: newVectorClock(),
      delta: none(CRDTDelta),
      peerList: @[]
    )
    check msg.msgType == gmJoin
    check msg.senderId == "new-node"

  test "create leave message":
    let msg = GossipMessage(
      msgType: gmLeave,
      senderId: "leaving-node",
      senderVclock: newVectorClock(),
      delta: none(CRDTDelta),
      peerList: @[]
    )
    check msg.msgType == gmLeave

suite "ClusterNode - Stop":
  test "stop sets running to false":
    let node = newClusterNode("node-1", "localhost", 9999)
    node.running = true
    node.stop()
    check node.running == false

echo "All cluster tests passed"
