## Tests for Raft-based consensus

import std/[unittest, asyncdispatch, options, tables, strutils]
import ../../src/ninda/types
import ../../src/ninda/distributed/consensus

suite "RaftNode State":
  test "initial state is follower":
    let node = newRaftNode("node1")
    check node.state == rsFollower
    check node.currentTerm == 0
    check node.votedFor.isNone

  test "add and remove peers":
    let node = newRaftNode("node1")
    node.addPeer("node2")
    node.addPeer("node3")

    check "node2" in node.peers
    check "node3" in node.peers
    check "node1" notin node.peers  # Can't add self

    node.removePeer("node2")
    check "node2" notin node.peers

suite "Vote Handling":
  test "grant vote for valid request":
    let node = newRaftNode("node1")

    let req = VoteRequest(
      term: 1,
      candidateId: "node2",
      lastLogIndex: 0,
      lastLogTerm: 0
    )

    let resp = node.handleVoteRequest(req)

    check resp.voteGranted
    check node.votedFor.get() == "node2"
    check node.currentTerm == 1

  test "reject vote for lower term":
    let node = newRaftNode("node1")
    node.currentTerm = 5

    let req = VoteRequest(
      term: 3,
      candidateId: "node2",
      lastLogIndex: 0,
      lastLogTerm: 0
    )

    let resp = node.handleVoteRequest(req)

    check not resp.voteGranted
    check resp.term == 5

  test "reject vote if already voted for different candidate":
    let node = newRaftNode("node1")
    node.votedFor = some("node3")
    node.currentTerm = 1

    let req = VoteRequest(
      term: 1,
      candidateId: "node2",
      lastLogIndex: 0,
      lastLogTerm: 0
    )

    let resp = node.handleVoteRequest(req)

    check not resp.voteGranted

suite "AppendEntries Handling":
  test "accept heartbeat from leader":
    let node = newRaftNode("node1")

    let req = AppendEntriesRequest(
      term: 1,
      leaderId: "leader",
      prevLogIndex: 0,
      prevLogTerm: 0,
      entries: @[],
      leaderCommit: 0
    )

    let resp = node.handleAppendEntries(req)

    check resp.success
    check node.state == rsFollower
    check node.currentTerm == 1

  test "append entries to log":
    let node = newRaftNode("node1")

    let entries = @[
      LogEntry(term: 1, index: 1, command: ConsensusCommand(cmdType: ctWrite)),
      LogEntry(term: 1, index: 2, command: ConsensusCommand(cmdType: ctWrite))
    ]

    let req = AppendEntriesRequest(
      term: 1,
      leaderId: "leader",
      prevLogIndex: 0,
      prevLogTerm: 0,
      entries: entries,
      leaderCommit: 0
    )

    let resp = node.handleAppendEntries(req)

    check resp.success
    check node.log.len == 2
    check resp.matchIndex == 2

  test "reject entries with inconsistent log":
    let node = newRaftNode("node1")
    node.log = @[LogEntry(term: 1, index: 1, command: ConsensusCommand(cmdType: ctWrite))]

    let req = AppendEntriesRequest(
      term: 1,
      leaderId: "leader",
      prevLogIndex: 2,  # Log doesn't have index 2
      prevLogTerm: 1,
      entries: @[],
      leaderCommit: 0
    )

    let resp = node.handleAppendEntries(req)

    check not resp.success

suite "State Machine":
  test "lock acquisition":
    let node = newRaftNode("node1")
    node.state = rsLeader
    node.currentTerm = 1

    # Add lock entry
    let entry = LogEntry(
      term: 1,
      index: 1,
      command: ConsensusCommand(
        cmdType: ctLock,
        key: "resource1",
        clientId: "client1"
      )
    )
    node.log.add(entry)
    node.commitIndex = 1

    # Apply
    let result = node.applyCommand(entry)

    check result.success
    check node.isLockHolder("resource1", "client1")
    check not node.isLockHolder("resource1", "client2")

  test "lock contention":
    let node = newRaftNode("node1")

    # First client acquires lock
    let entry1 = LogEntry(
      term: 1,
      index: 1,
      command: ConsensusCommand(
        cmdType: ctLock,
        key: "resource1",
        clientId: "client1"
      )
    )
    discard node.applyCommand(entry1)

    # Second client tries to acquire
    let entry2 = LogEntry(
      term: 1,
      index: 2,
      command: ConsensusCommand(
        cmdType: ctLock,
        key: "resource1",
        clientId: "client2"
      )
    )
    let result = node.applyCommand(entry2)

    check not result.success
    check "client1" in result.errorMsg

  test "sequence number generation":
    let node = newRaftNode("node1")

    let entry1 = LogEntry(
      term: 1,
      index: 1,
      command: ConsensusCommand(
        cmdType: ctSequenceNext,
        key: "order_id",
        clientId: "client1"
      )
    )
    let result1 = node.applyCommand(entry1)

    check result1.success
    check result1.sequenceNum == 1

    let entry2 = LogEntry(
      term: 1,
      index: 2,
      command: ConsensusCommand(
        cmdType: ctSequenceNext,
        key: "order_id",
        clientId: "client2"
      )
    )
    let result2 = node.applyCommand(entry2)

    check result2.success
    check result2.sequenceNum == 2

  test "barrier synchronization":
    let node = newRaftNode("node1")

    # Three clients join barrier
    for i in 1..3:
      let entry = LogEntry(
        term: 1,
        index: uint64(i),
        command: ConsensusCommand(
          cmdType: ctBarrierJoin,
          key: "barrier1",
          clientId: "client" & $i
        )
      )
      let result = node.applyCommand(entry)
      check result.success

    check node.barrierCount("barrier1") == 3

  test "strong write and take":
    let node = newRaftNode("node1")

    # Write
    let writeEntry = LogEntry(
      term: 1,
      index: 1,
      command: ConsensusCommand(
        cmdType: ctWrite,
        key: "job:123",
        data: toTuple(strVal("process"), intVal(42)),
        clientId: "client1"
      )
    )
    let writeResult = node.applyCommand(writeEntry)

    check writeResult.success
    check writeResult.data.isSome

    # Take
    let takeEntry = LogEntry(
      term: 1,
      index: 2,
      command: ConsensusCommand(
        cmdType: ctTake,
        key: "job:123",
        clientId: "worker1"
      )
    )
    let takeResult = node.applyCommand(takeEntry)

    check takeResult.success
    check takeResult.data.isSome
    check takeResult.data.get()[1].intVal == 42

    # Second take should fail
    let takeEntry2 = LogEntry(
      term: 1,
      index: 3,
      command: ConsensusCommand(
        cmdType: ctTake,
        key: "job:123",
        clientId: "worker2"
      )
    )
    let takeResult2 = node.applyCommand(takeEntry2)

    check not takeResult2.success  # Already taken

suite "Leader Election":
  test "leader status":
    let node = newRaftNode("node1")

    check not node.isLeader
    check node.leaderId.isNone

    node.state = rsLeader

    check node.isLeader
    check node.leaderId.get() == "node1"

echo "All consensus tests passed"
