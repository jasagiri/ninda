## Raft-based Consensus for Strong Consistency
##
## Provides linearizable operations for cases where eventual
## consistency is not acceptable. Uses simplified Raft protocol.
##
## Use cases:
## - Distributed locks
## - Leader election
## - Exactly-once job queue processing
## - Sequence number generation
## - Barrier synchronization

import std/[tables, options, asyncdispatch, times, random, strutils, algorithm]
import ../types

type
  RaftState* = enum
    rsFollower
    rsCandidate
    rsLeader

  LogEntry* = object
    term*: uint64
    index*: uint64
    command*: ConsensusCommand

  CommandType* = enum
    ctWrite          ## Strongly consistent write
    ctTake           ## Strongly consistent take (exactly-once)
    ctLock           ## Acquire distributed lock
    ctUnlock         ## Release distributed lock
    ctBarrierJoin    ## Join a barrier
    ctSequenceNext   ## Get next sequence number

  ConsensusCommand* = object
    cmdType*: CommandType
    key*: string
    data*: Tuple
    clientId*: string
    requestId*: uint64

  CommitResult* = object
    success*: bool
    index*: uint64
    data*: Option[Tuple]
    sequenceNum*: uint64
    errorMsg*: string

  PeerState* = object
    nextIndex*: uint64
    matchIndex*: uint64
    lastContact*: int64

  RaftNode* = ref object
    nodeId*: string
    state*: RaftState

    ## Persistent state
    currentTerm*: uint64
    votedFor*: Option[string]
    log*: seq[LogEntry]

    ## Volatile state
    commitIndex*: uint64
    lastApplied*: uint64

    ## Leader state
    peers*: Table[string, PeerState]

    ## Election
    electionTimeout*: int64
    lastHeartbeat*: int64
    votesReceived*: int

    ## Configuration
    heartbeatInterval*: int
    minElectionTimeout*: int
    maxElectionTimeout*: int

    ## State machine
    locks*: Table[string, string]         ## lockKey -> holder
    sequences*: Table[string, uint64]     ## sequenceName -> value
    barriers*: Table[string, seq[string]] ## barrierName -> participants
    tuples*: Table[string, Tuple]         ## key -> tuple (for strong writes)

    pendingRequests*: Table[uint64, proc(res: CommitResult)]  ## Pending requests

    running*: bool

const
  DefaultHeartbeatInterval = 150
  DefaultMinElectionTimeout = 300
  DefaultMaxElectionTimeout = 500

proc newRaftNode*(nodeId: string): RaftNode =
  randomize()
  RaftNode(
    nodeId: nodeId,
    state: rsFollower,
    currentTerm: 0,
    votedFor: none(string),
    log: @[],
    commitIndex: 0,
    lastApplied: 0,
    peers: initTable[string, PeerState](),
    electionTimeout: 0,
    lastHeartbeat: getTime().toUnix() * 1000,
    votesReceived: 0,
    heartbeatInterval: DefaultHeartbeatInterval,
    minElectionTimeout: DefaultMinElectionTimeout,
    maxElectionTimeout: DefaultMaxElectionTimeout,
    locks: initTable[string, string](),
    sequences: initTable[string, uint64](),
    barriers: initTable[string, seq[string]](),
    tuples: initTable[string, Tuple](),
    pendingRequests: initTable[uint64, proc(result: CommitResult)](),
    running: false
  )

proc resetElectionTimeout(node: RaftNode) =
  let range = node.maxElectionTimeout - node.minElectionTimeout
  node.electionTimeout = int64(node.minElectionTimeout + rand(range))
  node.lastHeartbeat = getTime().toUnix() * 1000

proc lastLogIndex(node: RaftNode): uint64 =
  if node.log.len == 0: 0
  else: node.log[^1].index

proc lastLogTerm(node: RaftNode): uint64 =
  if node.log.len == 0: 0
  else: node.log[^1].term

proc addPeer*(node: RaftNode, peerId: string) =
  if peerId != node.nodeId and peerId notin node.peers:
    node.peers[peerId] = PeerState(
      nextIndex: node.lastLogIndex() + 1,
      matchIndex: 0,
      lastContact: 0
    )

proc removePeer*(node: RaftNode, peerId: string) =
  node.peers.del(peerId)

# Apply committed commands to state machine
proc applyCommand*(node: RaftNode, entry: LogEntry): CommitResult =
  result.success = true
  result.index = entry.index

  case entry.command.cmdType
  of ctWrite:
    node.tuples[entry.command.key] = entry.command.data
    result.data = some(entry.command.data)

  of ctTake:
    if entry.command.key in node.tuples:
      result.data = some(node.tuples[entry.command.key])
      node.tuples.del(entry.command.key)
    else:
      result.success = false
      result.errorMsg = "Tuple not found"

  of ctLock:
    let lockKey = entry.command.key
    if lockKey notin node.locks:
      node.locks[lockKey] = entry.command.clientId
      result.success = true
    elif node.locks[lockKey] == entry.command.clientId:
      # Already held by same client (reentrant)
      result.success = true
    else:
      result.success = false
      result.errorMsg = "Lock held by " & node.locks[lockKey]

  of ctUnlock:
    let lockKey = entry.command.key
    if lockKey in node.locks and node.locks[lockKey] == entry.command.clientId:
      node.locks.del(lockKey)
      result.success = true
    else:
      result.success = false
      result.errorMsg = "Lock not held by client"

  of ctBarrierJoin:
    let barrierKey = entry.command.key
    if barrierKey notin node.barriers:
      node.barriers[barrierKey] = @[]
    if entry.command.clientId notin node.barriers[barrierKey]:
      node.barriers[barrierKey].add(entry.command.clientId)
    result.success = true

  of ctSequenceNext:
    let seqKey = entry.command.key
    if seqKey notin node.sequences:
      node.sequences[seqKey] = 0
    node.sequences[seqKey].inc
    result.sequenceNum = node.sequences[seqKey]
    result.success = true

proc applyCommitted(node: RaftNode) =
  while node.lastApplied < node.commitIndex:
    node.lastApplied.inc
    let idx = int(node.lastApplied - 1)
    if idx >= 0 and idx < node.log.len:
      let entry = node.log[idx]
      let commitRes = node.applyCommand(entry)

      # Notify pending request
      if entry.index in node.pendingRequests:
        node.pendingRequests[entry.index](commitRes)
        node.pendingRequests.del(entry.index)

# Append entry (leader only)
proc appendEntry*(node: RaftNode, command: ConsensusCommand): Future[CommitResult] {.async.} =
  if node.state != rsLeader:
    return CommitResult(
      success: false,
      errorMsg: "Not leader"
    )

  let entry = LogEntry(
    term: node.currentTerm,
    index: node.lastLogIndex() + 1,
    command: command
  )
  node.log.add(entry)

  # Create promise for result
  let future = newFuture[CommitResult]("appendEntry")

  node.pendingRequests[entry.index] = proc(res: CommitResult) =
    future.complete(res)

  # Wait for commit (with timeout)
  let timeoutFuture = sleepAsync(5000)

  await future or timeoutFuture

  if future.finished:
    return future.read()
  else:
    node.pendingRequests.del(entry.index)
    return CommitResult(
      success: false,
      errorMsg: "Commit timeout"
    )

# Vote request handling
type
  VoteRequest* = object
    term*: uint64
    candidateId*: string
    lastLogIndex*: uint64
    lastLogTerm*: uint64

  VoteResponse* = object
    term*: uint64
    voteGranted*: bool

proc handleVoteRequest*(node: RaftNode, req: VoteRequest): VoteResponse =
  result.term = node.currentTerm
  result.voteGranted = false

  # Update term if needed
  if req.term > node.currentTerm:
    node.currentTerm = req.term
    node.state = rsFollower
    node.votedFor = none(string)

  if req.term < node.currentTerm:
    return

  # Check if we can vote for this candidate
  let canVote = node.votedFor.isNone or node.votedFor.get() == req.candidateId

  # Check log is up-to-date
  let logOk = req.lastLogTerm > node.lastLogTerm() or
    (req.lastLogTerm == node.lastLogTerm() and req.lastLogIndex >= node.lastLogIndex())

  if canVote and logOk:
    node.votedFor = some(req.candidateId)
    node.resetElectionTimeout()
    result.voteGranted = true

# Append entries handling
type
  AppendEntriesRequest* = object
    term*: uint64
    leaderId*: string
    prevLogIndex*: uint64
    prevLogTerm*: uint64
    entries*: seq[LogEntry]
    leaderCommit*: uint64

  AppendEntriesResponse* = object
    term*: uint64
    success*: bool
    matchIndex*: uint64

proc handleAppendEntries*(node: RaftNode, req: AppendEntriesRequest): AppendEntriesResponse =
  result.term = node.currentTerm
  result.success = false

  # Update term if needed
  if req.term > node.currentTerm:
    node.currentTerm = req.term
    node.state = rsFollower
    node.votedFor = none(string)

  if req.term < node.currentTerm:
    return

  # Valid heartbeat from leader
  node.resetElectionTimeout()
  node.state = rsFollower

  # Check log consistency
  if req.prevLogIndex > 0:
    if req.prevLogIndex > node.lastLogIndex():
      return
    let idx = int(req.prevLogIndex - 1)
    if idx >= 0 and idx < node.log.len:
      if node.log[idx].term != req.prevLogTerm:
        return

  # Append new entries
  var logIndex = req.prevLogIndex
  for entry in req.entries:
    logIndex.inc
    let idx = int(logIndex - 1)

    if idx < node.log.len:
      if node.log[idx].term != entry.term:
        # Conflict - delete from here
        node.log.setLen(idx)
        node.log.add(entry)
    else:
      node.log.add(entry)

  result.success = true
  result.matchIndex = node.lastLogIndex()

  # Update commit index
  if req.leaderCommit > node.commitIndex:
    node.commitIndex = min(req.leaderCommit, node.lastLogIndex())
    node.applyCommitted()

# Election
proc startElection(node: RaftNode) =
  node.state = rsCandidate
  node.currentTerm.inc
  node.votedFor = some(node.nodeId)
  node.votesReceived = 1  # Vote for self
  node.resetElectionTimeout()

  # Request votes from all peers
  # (In real implementation, this would send network messages)

proc becomeLeader(node: RaftNode) =
  node.state = rsLeader

  # Initialize peer state
  for peerId in node.peers.keys:
    node.peers[peerId].nextIndex = node.lastLogIndex() + 1
    node.peers[peerId].matchIndex = 0

  # Send initial heartbeat
  # (In real implementation, this would send AppendEntries)

proc updateCommitIndex(node: RaftNode) =
  ## Called by leader to update commit index based on peer acknowledgments
  if node.state != rsLeader:
    return

  # Find highest N where majority have matchIndex >= N
  var matchIndices: seq[uint64] = @[node.lastLogIndex()]
  for _, peer in node.peers.pairs:
    matchIndices.add(peer.matchIndex)

  matchIndices.sort()

  let majorityIdx = matchIndices.len div 2
  let newCommitIndex = matchIndices[majorityIdx]

  # Only commit entries from current term
  if newCommitIndex > node.commitIndex:
    let idx = int(newCommitIndex - 1)
    if idx >= 0 and idx < node.log.len and node.log[idx].term == node.currentTerm:
      node.commitIndex = newCommitIndex
      node.applyCommitted()

# Tick - called periodically
proc tick*(node: RaftNode) {.async.} =
  let now = getTime().toUnix() * 1000

  case node.state
  of rsFollower, rsCandidate:
    # Check election timeout
    if now - node.lastHeartbeat > node.electionTimeout:
      node.startElection()

  of rsLeader:
    # Send heartbeats
    # (In real implementation, this would send AppendEntries to all peers)
    node.updateCommitIndex()

# High-level API for strong consistency operations

proc strongWrite*(node: RaftNode, key: string, data: Tuple,
                  clientId: string, requestId: uint64): Future[CommitResult] {.async.} =
  ## Write with strong consistency (linearizable)
  let cmd = ConsensusCommand(
    cmdType: ctWrite,
    key: key,
    data: data,
    clientId: clientId,
    requestId: requestId
  )
  return await node.appendEntry(cmd)

proc strongTake*(node: RaftNode, key: string,
                 clientId: string, requestId: uint64): Future[CommitResult] {.async.} =
  ## Take with exactly-once semantics
  let cmd = ConsensusCommand(
    cmdType: ctTake,
    key: key,
    clientId: clientId,
    requestId: requestId
  )
  return await node.appendEntry(cmd)

proc acquireLock*(node: RaftNode, lockKey: string,
                  clientId: string, requestId: uint64): Future[CommitResult] {.async.} =
  ## Acquire a distributed lock
  let cmd = ConsensusCommand(
    cmdType: ctLock,
    key: lockKey,
    clientId: clientId,
    requestId: requestId
  )
  return await node.appendEntry(cmd)

proc releaseLock*(node: RaftNode, lockKey: string,
                  clientId: string, requestId: uint64): Future[CommitResult] {.async.} =
  ## Release a distributed lock
  let cmd = ConsensusCommand(
    cmdType: ctUnlock,
    key: lockKey,
    clientId: clientId,
    requestId: requestId
  )
  return await node.appendEntry(cmd)

proc nextSequence*(node: RaftNode, sequenceName: string,
                   clientId: string, requestId: uint64): Future[CommitResult] {.async.} =
  ## Get next sequence number (guaranteed unique)
  let cmd = ConsensusCommand(
    cmdType: ctSequenceNext,
    key: sequenceName,
    clientId: clientId,
    requestId: requestId
  )
  return await node.appendEntry(cmd)

proc joinBarrier*(node: RaftNode, barrierName: string,
                  clientId: string, requestId: uint64): Future[CommitResult] {.async.} =
  ## Join a barrier synchronization point
  let cmd = ConsensusCommand(
    cmdType: ctBarrierJoin,
    key: barrierName,
    clientId: clientId,
    requestId: requestId
  )
  return await node.appendEntry(cmd)

proc barrierCount*(node: RaftNode, barrierName: string): int =
  ## Get current barrier participant count
  if barrierName in node.barriers:
    return node.barriers[barrierName].len
  return 0

proc isLockHolder*(node: RaftNode, lockKey: string, clientId: string): bool =
  ## Check if client holds a lock
  if lockKey in node.locks:
    return node.locks[lockKey] == clientId
  return false

proc isLeader*(node: RaftNode): bool =
  node.state == rsLeader

proc leaderId*(node: RaftNode): Option[string] =
  if node.state == rsLeader:
    return some(node.nodeId)
  # In follower state, we'd track leader from AppendEntries
  return none(string)
