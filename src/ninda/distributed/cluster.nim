## Distributed Cluster Management for Ninda
##
## Coordinates multiple nodes running CRDT tuple spaces
## with gossip-based synchronization and partition routing.

import std/[tables, options, asyncdispatch, times, random, posix, strutils]
import ./partition
import ./crdt_space
import ./protocol
import ../types
import ../errors

type
  NodeStatus* = enum
    nsUnknown
    nsAlive
    nsSuspect
    nsDead

  PeerInfo* = object
    nodeId*: NodeId
    host*: string
    port*: int
    status*: NodeStatus
    lastSeen*: int64
    vclock*: VectorClock

  GossipConfig* = object
    intervalMs*: int      ## Gossip interval in milliseconds
    fanout*: int          ## Number of peers to contact per round
    suspectTimeout*: int  ## Time before marking as suspect (ms)
    deadTimeout*: int     ## Time before marking as dead (ms)

  ClusterNode* = ref object
    nodeId*: NodeId
    host*: string
    port*: int
    ring*: HashRing
    space*: CRDTTupleSpace
    peers*: Table[NodeId, PeerInfo]
    gossipConfig*: GossipConfig
    running*: bool
    serverFd: SocketHandle

const
  DefaultGossipConfig* = GossipConfig(
    intervalMs: 1000,
    fanout: 3,
    suspectTimeout: 5000,
    deadTimeout: 30000
  )

proc newClusterNode*(nodeId: NodeId, host: string, port: int,
                     gossipConfig: GossipConfig = DefaultGossipConfig): ClusterNode =
  ## Create a new cluster node
  result = ClusterNode(
    nodeId: nodeId,
    host: host,
    port: port,
    ring: newHashRing(),
    space: newCRDTTupleSpace(nodeId),
    peers: initTable[NodeId, PeerInfo](),
    gossipConfig: gossipConfig,
    running: false,
    serverFd: SocketHandle(-1)
  )
  # Add self to ring
  result.ring.addNode(nodeId)

proc addPeer*(node: ClusterNode, peerId: NodeId, host: string, port: int) =
  ## Add a peer node to the cluster
  node.peers[peerId] = PeerInfo(
    nodeId: peerId,
    host: host,
    port: port,
    status: nsUnknown,
    lastSeen: 0,
    vclock: newVectorClock()
  )
  node.ring.addNode(peerId)

proc removePeer*(node: ClusterNode, peerId: NodeId) =
  ## Remove a peer from the cluster
  if peerId in node.peers:
    node.peers.del(peerId)
    node.ring.removeNode(peerId)

proc selectGossipPeers(node: ClusterNode): seq[NodeId] =
  ## Select random peers for gossip
  var alivePeers: seq[NodeId] = @[]
  for peerId, info in node.peers.pairs:
    if info.status in {nsAlive, nsUnknown, nsSuspect}:
      alivePeers.add(peerId)

  if alivePeers.len == 0:
    return @[]

  randomize()
  shuffle(alivePeers)

  let count = min(node.gossipConfig.fanout, alivePeers.len)
  return alivePeers[0..<count]

proc updatePeerStatus(node: ClusterNode) =
  ## Update peer status based on last seen time
  let now = getTime().toUnix() * 1000

  for peerId, info in node.peers.mpairs:
    if info.lastSeen == 0:
      continue

    let elapsed = now - info.lastSeen

    if elapsed > node.gossipConfig.deadTimeout:
      if info.status != nsDead:
        info.status = nsDead
        node.ring.removeNode(peerId)
    elif elapsed > node.gossipConfig.suspectTimeout:
      info.status = nsSuspect
    else:
      if info.status == nsDead:
        node.ring.addNode(peerId)
      info.status = nsAlive

# Gossip message types
type
  GossipMsgType* = enum
    gmPing
    gmPong
    gmDelta
    gmDeltaRequest
    gmJoin
    gmLeave

  GossipMessage* = object
    msgType*: GossipMsgType
    senderId*: NodeId
    senderVclock*: VectorClock
    delta*: Option[CRDTDelta]
    peerList*: seq[PeerInfo]

proc serializeGossip(msg: GossipMessage): string =
  ## Simple serialization for gossip messages
  result = $ord(msg.msgType) & "|" & msg.senderId & "|"
  # Add more fields as needed
  # This is simplified - real implementation would use proper serialization

proc deserializeGossip(data: string): GossipMessage =
  ## Deserialize gossip message
  let parts = data.split('|')
  if parts.len >= 2:
    result.msgType = GossipMsgType(parseInt(parts[0]))
    result.senderId = parts[1]

proc connectToPeer(node: ClusterNode, peer: PeerInfo): SocketHandle =
  ## Connect to a peer node
  let sockFd = socket(AF_INET, SOCK_STREAM, 0)
  if sockFd.cint < 0:
    return SocketHandle(-1)

  var serverAddr: Sockaddr_in
  serverAddr.sin_family = AF_INET.TSa_Family
  serverAddr.sin_port = htons(peer.port.uint16)
  serverAddr.sin_addr.s_addr = htonl(INADDR_LOOPBACK.uint32)

  if connect(sockFd, cast[ptr SockAddr](addr serverAddr), sizeof(serverAddr).SockLen) < 0:
    discard close(sockFd)
    return SocketHandle(-1)

  return sockFd

proc sendGossip(node: ClusterNode, peerId: NodeId, msg: GossipMessage) =
  ## Send a gossip message to a peer
  if peerId notin node.peers:
    return

  let peer = node.peers[peerId]
  let sockFd = node.connectToPeer(peer)
  if sockFd.cint < 0:
    return

  # Send delta if available
  let delta = node.space.getDelta(peer.vclock)

  # Create protocol message
  var protoMsg = ProtocolMessage(
    msgType: mtWrite,  # Reuse for gossip
    requestId: 0
  )

  # Send data
  let data = protoMsg.serialize()
  discard send(sockFd, unsafeAddr data[0], data.len, 0)
  discard close(sockFd)

  # Update peer last seen on successful send
  if peerId in node.peers:
    node.peers[peerId].lastSeen = getTime().toUnix() * 1000

proc gossipRound(node: ClusterNode) {.async.} =
  ## Perform one round of gossip
  let peers = node.selectGossipPeers()

  for peerId in peers:
    let msg = GossipMessage(
      msgType: gmPing,
      senderId: node.nodeId,
      senderVclock: node.space.vclock
    )
    node.sendGossip(peerId, msg)

proc startGossip(node: ClusterNode) {.async.} =
  ## Start the gossip loop
  while node.running:
    await gossipRound(node)
    node.updatePeerStatus()
    await sleepAsync(node.gossipConfig.intervalMs)

# High-level tuple space operations with routing
proc write*(node: ClusterNode, tup: Tuple, expiration: int64 = 0) {.async.} =
  ## Write a tuple to the distributed space
  let targetNodes = node.ring.getNodesForTuple(tup)

  if node.nodeId in targetNodes:
    # We are responsible
    discard node.space.add(tup, expiration)

  # Propagate to other responsible nodes
  for targetId in targetNodes:
    if targetId != node.nodeId and targetId in node.peers:
      # Send to peer (simplified - would use proper RPC)
      discard

proc read*(node: ClusterNode, pattern: Pattern, timeout: int64 = -1): Future[Option[Tuple]] {.async.} =
  ## Read a tuple from the distributed space
  let targetNodes = node.ring.getNodesForPattern(pattern)

  # Check local first if we're responsible
  if node.nodeId in targetNodes:
    let result = node.space.findFirst(pattern)
    if result.isSome:
      return some(result.get().data)

  # Query other nodes (simplified)
  # Real implementation would parallel query and merge results

  return none(Tuple)

proc take*(node: ClusterNode, pattern: Pattern, timeout: int64 = -1): Future[Option[Tuple]] {.async.} =
  ## Take a tuple from the distributed space (claim-based)
  let targetNodes = node.ring.getNodesForPattern(pattern)

  # Try to find and claim locally first
  if node.nodeId in targetNodes:
    let found = node.space.findFirst(pattern)
    if found.isSome:
      let entry = found.get()
      if node.space.claim(entry.uid, node.nodeId):
        # Wait for claim to propagate (simplified)
        await sleepAsync(100)

        # Confirm claim
        let confirmed = node.space.confirmClaim(entry.uid, node.nodeId)
        if confirmed.isSome:
          return some(confirmed.get().data)

  return none(Tuple)

proc tryRead*(node: ClusterNode, pattern: Pattern): Future[Option[Tuple]] {.async.} =
  ## Non-blocking read
  return await node.read(pattern, 0)

proc tryTake*(node: ClusterNode, pattern: Pattern): Future[Option[Tuple]] {.async.} =
  ## Non-blocking take
  return await node.take(pattern, 0)

# Server operations
proc handleClusterRequest(node: ClusterNode, msg: ProtocolMessage): ProtocolMessage =
  ## Handle incoming cluster request
  result = ProtocolMessage(requestId: msg.requestId)

  case msg.msgType
  of mtWrite:
    discard node.space.add(msg.tupleData)
    result.msgType = mtResultOk
    result.tupleData = msg.tupleData

  of mtTryRead:
    let found = node.space.findFirst(msg.pattern)
    if found.isSome:
      result.msgType = mtResultOk
      result.tupleData = found.get().data
    else:
      result.msgType = mtResultNone

  of mtTryTake:
    let found = node.space.findFirst(msg.pattern)
    if found.isSome:
      let entry = found.get()
      if node.space.claim(entry.uid, node.nodeId):
        let confirmed = node.space.confirmClaim(entry.uid, node.nodeId)
        if confirmed.isSome:
          result.msgType = mtResultOk
          result.tupleData = confirmed.get().data
        else:
          result.msgType = mtResultNone
      else:
        result.msgType = mtResultNone
    else:
      result.msgType = mtResultNone

  else:
    result.msgType = mtResultError
    result.errorMsg = "Unsupported operation"

proc handleClient(node: ClusterNode, clientFd: SocketHandle) =
  ## Handle a client connection
  var buffer: array[65536, char]
  var data = ""

  while node.running:
    let received = recv(clientFd, addr buffer[0], buffer.len, 0)
    if received <= 0:
      break

    for i in 0..<received:
      data.add(buffer[i])

    while data.len > 0:
      let (msg, bytesRead) = deserializeMessage(data)
      if bytesRead == 0:
        break

      data = data[bytesRead..^1]
      let response = node.handleClusterRequest(msg)
      let respData = response.serialize()
      discard send(clientFd, unsafeAddr respData[0], respData.len, 0)

  discard close(clientFd)

proc acceptLoop(node: ClusterNode) =
  ## Accept incoming connections
  while node.running:
    var clientAddr: Sockaddr_in
    var clientLen = sizeof(clientAddr).SockLen
    let clientFd = accept(node.serverFd, cast[ptr SockAddr](addr clientAddr), addr clientLen)
    if clientFd.cint < 0:
      if node.running:
        continue
      else:
        break

    node.handleClient(clientFd)

proc start*(node: ClusterNode) {.async.} =
  ## Start the cluster node
  # Create server socket
  node.serverFd = socket(AF_INET, SOCK_STREAM, 0)
  if node.serverFd.cint < 0:
    raise newException(NindaError, "Failed to create server socket")

  var optval: cint = 1
  discard setsockopt(node.serverFd, SOL_SOCKET, SO_REUSEADDR, addr optval, sizeof(optval).SockLen)

  var serverAddr: Sockaddr_in
  serverAddr.sin_family = AF_INET.TSa_Family
  serverAddr.sin_port = htons(node.port.uint16)
  serverAddr.sin_addr.s_addr = htonl(INADDR_ANY.uint32)

  if bindSocket(node.serverFd, cast[ptr SockAddr](addr serverAddr), sizeof(serverAddr).SockLen) < 0:
    discard close(node.serverFd)
    raise newException(NindaError, "Failed to bind server socket")

  if listen(node.serverFd, 64) < 0:
    discard close(node.serverFd)
    raise newException(NindaError, "Failed to listen on server socket")

  node.running = true

  # Start accept loop in thread
  var acceptThread: Thread[ClusterNode]
  createThread(acceptThread, proc(n: ClusterNode) {.thread.} =
    {.cast(gcsafe).}:
      n.acceptLoop()
  , node)

  # Start gossip loop
  asyncCheck node.startGossip()

  await sleepAsync(50)

proc stop*(node: ClusterNode) =
  ## Stop the cluster node
  node.running = false
  if node.serverFd.cint >= 0:
    discard close(node.serverFd)
    node.serverFd = SocketHandle(-1)

# Cluster statistics
proc stats*(node: ClusterNode): tuple[tuples: int, peers: int, alive: int] =
  ## Get cluster statistics
  var alive = 0
  for _, info in node.peers.pairs:
    if info.status == nsAlive:
      alive.inc

  (tuples: node.space.len, peers: node.peers.len, alive: alive)
