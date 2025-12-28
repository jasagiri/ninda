## Tests for CRDT-based distributed tuple space

import std/[unittest, options, tables]
import ../../src/ninda/types
import ../../src/ninda/distributed/crdt_space

suite "VectorClock":
  test "increment and get":
    let vc = newVectorClock("node1")
    check vc.get("node1") == 0

    vc.increment()
    check vc.get("node1") == 1

    vc.increment()
    check vc.get("node1") == 2

  test "merge":
    let vc1 = newVectorClock("node1")
    let vc2 = newVectorClock("node2")

    vc1.increment()
    vc1.increment()
    vc2.increment()

    vc1.merge(vc2)

    check vc1.get("node1") == 2
    check vc1.get("node2") == 1

  test "comparison":
    let vc1 = newVectorClock("node1")
    let vc2 = newVectorClock("node2")

    vc1.increment()

    check vc1.compare(vc2) == Greater
    check vc2.compare(vc1) == Less

    vc2.increment()

    check vc1.compare(vc2) == Concurrent
    check vc1.concurrent(vc2)

suite "CRDTTupleSpace":
  test "add tuple":
    let space = newCRDTTupleSpace("node1")

    let entry = space.add(toTuple(strVal("task"), intVal(42)))

    check entry.data.len == 2
    check entry.data[0].strVal == "task"
    check space.len == 1

  test "find matches":
    let space = newCRDTTupleSpace("node1")

    discard space.add(toTuple(strVal("task"), intVal(1)))
    discard space.add(toTuple(strVal("task"), intVal(2)))
    discard space.add(toTuple(strVal("other"), intVal(3)))

    let matches = space.findMatches(toPattern(strVal("task"), nilValue()))

    check matches.len == 2

  test "claim and confirm":
    let space = newCRDTTupleSpace("node1")

    let entry = space.add(toTuple(strVal("task"), intVal(42)))

    # Claim the tuple
    check space.claim(entry.uid, "node1")

    # Can't claim again (already claimed)
    check not space.claim(entry.uid, "node2")

    # Confirm and remove
    let confirmed = space.confirmClaim(entry.uid, "node1")
    check confirmed.isSome
    check confirmed.get().data[1].intVal == 42

    check space.len == 0

  test "merge spaces":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    discard space1.add(toTuple(strVal("from1"), intVal(1)))
    discard space2.add(toTuple(strVal("from2"), intVal(2)))

    # Merge space2 into space1
    space1.merge(space2)

    check space1.len == 2

    let all = space1.findMatches(toPattern(nilValue(), nilValue()))
    check all.len == 2

  test "concurrent adds merge correctly":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    # Same logical tuple added on both nodes
    discard space1.add(toTuple(strVal("shared"), intVal(42)))
    discard space2.add(toTuple(strVal("shared"), intVal(42)))

    # Merge
    space1.merge(space2)

    # Should have 2 copies (different UIDs)
    let matches = space1.findMatches(toPattern(strVal("shared"), nilValue()))
    check matches.len == 2

  test "remove wins over concurrent add":
    let space1 = newCRDTTupleSpace("node1")

    let entry = space1.add(toTuple(strVal("task"), intVal(1)))

    # Clone to space2 before removal
    let space2 = newCRDTTupleSpace("node2")
    space2.merge(space1)

    # Remove on space1
    check space1.claim(entry.uid, "node1")
    discard space1.confirmClaim(entry.uid, "node1")

    check space1.len == 0

    # Merge back - removal should win
    space2.merge(space1)
    check space2.len == 0

  test "delta sync":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    discard space1.add(toTuple(strVal("task1"), intVal(1)))

    # Get initial state
    let initialVclock = space2.vclock.copy()

    # Add more to space1
    discard space1.add(toTuple(strVal("task2"), intVal(2)))
    discard space1.add(toTuple(strVal("task3"), intVal(3)))

    # Get delta
    let delta = space1.getDelta(initialVclock)

    # Apply delta to space2
    space2.applyDelta(delta)

    # Space2 should have the new tuples
    check space2.len >= 2

  test "claim conflict resolution":
    let space1 = newCRDTTupleSpace("node1")
    let space2 = newCRDTTupleSpace("node2")

    let entry = space1.add(toTuple(strVal("task"), intVal(42)))
    space2.merge(space1)

    # Both try to claim
    check space1.claim(entry.uid, "node1")
    check space2.claim(entry.uid, "node2")

    # Merge - lower replica ID wins (deterministic)
    space1.merge(space2)
    space2.merge(space1)

    # Both should agree on the winner
    # "node1" < "node2" lexicographically, so node1 wins
    let entry1 = space1.entries[entry.uid]
    let entry2 = space2.entries[entry.uid]

    check entry1.claimedBy.get() == "node1"
    check entry2.claimedBy.get() == "node1"

  test "expiration":
    let space = newCRDTTupleSpace("node1")

    # Add tuple that expires in the past
    let now = 1000'i64
    discard space.add(toTuple(strVal("expired"), intVal(1)), now - 100)
    discard space.add(toTuple(strVal("valid"), intVal(2)), now + 100)

    let expired = space.removeExpired(now)

    check expired.len == 1
    check expired[0].data[0].strVal == "expired"
    check space.len == 1

echo "All CRDT space tests passed"
