## Consistent Hashing for Distributed Tuple Space
##
## Provides DHT-style partitioning of tuples across nodes
## using consistent hashing with virtual nodes for load balancing.

import std/[algorithm, hashes, tables, sequtils]
import ../types

const
  DefaultVirtualNodes* = 150  ## Virtual nodes per physical node

type
  NodeId* = string

  HashRing* = ref object
    ## Consistent hash ring for partition routing
    ring: seq[tuple[hash: uint64, nodeId: NodeId]]
    nodeVnodes: Table[NodeId, seq[uint64]]
    virtualNodes: int
    replicationFactor: int

proc hashKey*(key: string): uint64 =
  ## Hash a key to a position on the ring
  ## Using FNV-1a for good distribution
  var h: uint64 = 14695981039346656037'u64
  for c in key:
    h = h xor uint64(ord(c))
    h = h * 1099511628211'u64
  result = h

proc hashTuple*(tup: Tuple): uint64 =
  ## Hash a tuple for partition routing
  ## Uses first field as partition key (common pattern)
  if tup.len == 0:
    return 0

  case tup[0].kind
  of tvkString:
    return hashKey(tup[0].strVal)
  of tvkInt:
    return hashKey($tup[0].intVal)
  of tvkFloat:
    return hashKey($tup[0].floatVal)
  of tvkBool:
    return hashKey($tup[0].boolVal)
  of tvkNil:
    return 0  # Wildcard - broadcast to all
  of tvkTuple:
    # Nested tuple - hash recursively
    return hashTuple(tup[0].tupleVal)

proc newHashRing*(virtualNodes: int = DefaultVirtualNodes,
                  replicationFactor: int = 3): HashRing =
  ## Create a new hash ring
  HashRing(
    ring: @[],
    nodeVnodes: initTable[NodeId, seq[uint64]](),
    virtualNodes: virtualNodes,
    replicationFactor: replicationFactor
  )

proc sortRing(ring: var HashRing) =
  ## Sort ring by hash values
  ring.ring.sort(proc(a, b: tuple[hash: uint64, nodeId: NodeId]): int =
    if a.hash < b.hash: -1
    elif a.hash > b.hash: 1
    else: 0
  )

proc addNode*(ring: var HashRing, nodeId: NodeId) =
  ## Add a node to the hash ring with virtual nodes
  if nodeId in ring.nodeVnodes:
    return  # Already exists

  var vnodeHashes: seq[uint64] = @[]

  for i in 0..<ring.virtualNodes:
    let vnodeKey = nodeId & "#" & $i
    let h = hashKey(vnodeKey)
    ring.ring.add((hash: h, nodeId: nodeId))
    vnodeHashes.add(h)

  ring.nodeVnodes[nodeId] = vnodeHashes
  ring.sortRing()

proc removeNode*(ring: var HashRing, nodeId: NodeId) =
  ## Remove a node from the hash ring
  if nodeId notin ring.nodeVnodes:
    return

  let vnodeHashes = ring.nodeVnodes[nodeId]
  ring.ring = ring.ring.filterIt(it.nodeId != nodeId)
  ring.nodeVnodes.del(nodeId)

proc getNode*(ring: HashRing, key: uint64): NodeId =
  ## Get the primary node responsible for a key
  if ring.ring.len == 0:
    return ""

  # Binary search for first node with hash >= key
  var lo = 0
  var hi = ring.ring.len

  while lo < hi:
    let mid = (lo + hi) div 2
    if ring.ring[mid].hash < key:
      lo = mid + 1
    else:
      hi = mid

  # Wrap around if needed
  if lo >= ring.ring.len:
    lo = 0

  return ring.ring[lo].nodeId

proc getNodes*(ring: HashRing, key: uint64): seq[NodeId] =
  ## Get all replica nodes for a key (replication factor)
  if ring.ring.len == 0:
    return @[]

  result = @[]
  var seen: seq[NodeId] = @[]

  # Find starting position
  var pos = 0
  for i, entry in ring.ring:
    if entry.hash >= key:
      pos = i
      break

  # Collect unique nodes up to replication factor
  var checked = 0
  while result.len < ring.replicationFactor and checked < ring.ring.len:
    let nodeId = ring.ring[pos].nodeId
    if nodeId notin seen:
      result.add(nodeId)
      seen.add(nodeId)
    pos = (pos + 1) mod ring.ring.len
    checked.inc

proc getNodesForTuple*(ring: HashRing, tup: Tuple): seq[NodeId] =
  ## Get replica nodes for a tuple
  let h = hashTuple(tup)
  return ring.getNodes(h)

proc getNodesForPattern*(ring: HashRing, pattern: Pattern): seq[NodeId] =
  ## Get nodes that might have tuples matching pattern
  ## If first field is wildcard, returns all nodes
  if pattern.len == 0 or pattern[0].kind == tvkNil:
    # Wildcard - need to query all nodes
    var seen: seq[NodeId] = @[]
    for entry in ring.ring:
      if entry.nodeId notin seen:
        seen.add(entry.nodeId)
    return seen

  # Specific first field - use hash routing
  let h = hashTuple(@[pattern[0]])
  return ring.getNodes(h)

proc nodeCount*(ring: HashRing): int =
  ## Get number of physical nodes
  ring.nodeVnodes.len

proc allNodes*(ring: HashRing): seq[NodeId] =
  ## Get all node IDs
  toSeq(ring.nodeVnodes.keys)

proc isResponsible*(ring: HashRing, nodeId: NodeId, key: uint64): bool =
  ## Check if a node is responsible for a key
  let nodes = ring.getNodes(key)
  return nodeId in nodes
