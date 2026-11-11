## Unit tests for Write-Ahead Log (WAL)
##
## Tests WAL entry serialization/deserialization, log operations, and compaction

import std/[unittest, os, times]
import ../../src/ninda/types
import ../../src/ninda/persistence/wal
import ../../src/ninda/errors
import ../../src/ninda/manager

suite "WAL Entry Serialization":
  test "serialize write entry":
    let entry = WALEntry(
      seqNum: 1'u64,
      op: walWrite,
      tupleData: toTuple(strVal("test"), intVal(42)),
      checksum: 0'u32
    )
    let data = entry.serialize()
    check data.len > 0
    # 8b seqnum + 1b op + 4b len + payload + 4b crc
    check data.len >= 17

  test "serialize take entry":
    let entry = WALEntry(
      seqNum: 2'u64,
      op: walTake,
      tupleData: toTuple(strVal("taken")),
      checksum: 0'u32
    )
    let data = entry.serialize()
    check data.len > 0

  test "deserialize write entry":
    let original = WALEntry(
      seqNum: 100'u64,
      op: walWrite,
      tupleData: toTuple(strVal("hello"), intVal(123), boolVal(true)),
      checksum: 0'u32
    )
    let data = original.serialize()
    let (entry, bytesRead) = deserializeWALEntry(data)
    check entry.seqNum == 100'u64
    check entry.op == walWrite
    check entry.tupleData.len == 3
    check bytesRead == data.len

  test "deserialize take entry":
    let original = WALEntry(
      seqNum: 200'u64,
      op: walTake,
      tupleData: toTuple(strVal("goodbye")),
      checksum: 0'u32
    )
    let data = original.serialize()
    let (entry, _) = deserializeWALEntry(data)
    check entry.seqNum == 200'u64
    check entry.op == walTake

  test "roundtrip preserves tuple data":
    let original = WALEntry(
      seqNum: 999'u64,
      op: walWrite,
      tupleData: toTuple(strVal("complex"), floatVal(3.14), intVal(-42)),
      checksum: 0'u32
    )
    let data = original.serialize()
    let (entry, _) = deserializeWALEntry(data)
    check entry.tupleData.len == original.tupleData.len
    for i in 0..<entry.tupleData.len:
      check entry.tupleData[i] == original.tupleData[i]

suite "WAL Entry Checksum":
  test "checksum detects corruption":
    let entry = WALEntry(
      seqNum: 1'u64,
      op: walWrite,
      tupleData: toTuple(strVal("data")),
      checksum: 0'u32
    )
    var data = entry.serialize()
    # Corrupt one byte in the middle
    data[10] = (data[10].uint8 xor 0xFF'u8).char
    expect WALCorruptionError:
      discard deserializeWALEntry(data)

  test "valid entry passes checksum":
    let entry = WALEntry(
      seqNum: 1'u64,
      op: walWrite,
      tupleData: toTuple(strVal("valid")),
      checksum: 0'u32
    )
    let data = entry.serialize()
    let (parsed, _) = deserializeWALEntry(data)
    check parsed.seqNum == entry.seqNum

suite "WAL Backend - Basic Operations":
  var walPath: string

  setup:
    walPath = getTempDir() / "test_wal_" & $epochTime().int & ".wal"

  teardown:
    if fileExists(walPath):
      removeFile(walPath)

  test "append and read entries":
    var wal = newWALBackend(walPath)

    wal.append(WALEntry(
      seqNum: 1,
      op: walWrite,
      tupleData: toTuple(strVal("first")),
      checksum: 0
    ))

    wal.append(WALEntry(
      seqNum: 2,
      op: walWrite,
      tupleData: toTuple(strVal("second")),
      checksum: 0
    ))

    wal.close()

    # Reopen and verify
    var wal2 = newWALBackend(walPath)
    let entries = wal2.load()
    check entries.len == 2
    check entries[0].seqNum == 1
    check entries[1].seqNum == 2
    wal2.close()

  test "empty WAL returns empty seq":
    var wal = newWALBackend(walPath)
    let entries = wal.load()
    check entries.len == 0
    wal.close()

  test "flush persists entries":
    var wal = newWALBackend(walPath)

    wal.append(WALEntry(
      seqNum: 1,
      op: walWrite,
      tupleData: toTuple(strVal("flushed")),
      checksum: 0
    ))
    wal.flush()

    # Should be readable even before close
    check fileExists(walPath)
    check getFileSize(walPath) > 0
    wal.close()

suite "WAL Backend - Recovery":
  var walPath: string

  setup:
    walPath = getTempDir() / "test_wal_recovery_" & $epochTime().int & ".wal"

  teardown:
    if fileExists(walPath):
      removeFile(walPath)

  test "recover after crash simulation":
    block:
      var wal = newWALBackend(walPath)
      for i in 1..10:
        wal.append(WALEntry(
          seqNum: i.uint64,
          op: walWrite,
          tupleData: toTuple(strVal("item" & $i)),
          checksum: 0
        ))
      wal.flush()
      # Simulate crash - don't call close()

    # Recovery
    var wal2 = newWALBackend(walPath)
    let entries = wal2.load()
    check entries.len == 10
    for i in 1..10:
      check entries[i-1].seqNum == i.uint64
    wal2.close()

  test "replay reconstructs state":
    block:
      var wal = newWALBackend(walPath)
      # Write 5 items
      for i in 1..5:
        wal.append(WALEntry(
          seqNum: (i * 2 - 1).uint64,
          op: walWrite,
          tupleData: toTuple(strVal("item" & $i), intVal(i)),
          checksum: 0
        ))
      # Take 2 items
      wal.append(WALEntry(
        seqNum: 10,
        op: walTake,
        tupleData: toTuple(strVal("item1"), intVal(1)),
        checksum: 0
      ))
      wal.append(WALEntry(
        seqNum: 11,
        op: walTake,
        tupleData: toTuple(strVal("item2"), intVal(2)),
        checksum: 0
      ))
      wal.flush()

    var wal2 = newWALBackend(walPath)
    let entries = wal2.load()
    # All 7 entries should be present (replay logic handles state)
    check entries.len == 7
    wal2.close()

suite "WAL Backend - Compaction":
  var walPath: string

  setup:
    walPath = getTempDir() / "test_wal_compact_" & $epochTime().int & ".wal"

  teardown:
    if fileExists(walPath):
      removeFile(walPath)
    let compactPath = walPath & ".compact"
    if fileExists(compactPath):
      removeFile(compactPath)

  test "compact removes taken entries":
    var wal = newWALBackend(walPath)

    # Write 5 items
    for i in 1..5:
      wal.append(WALEntry(
        seqNum: i.uint64,
        op: walWrite,
        tupleData: toTuple(strVal("item" & $i)),
        checksum: 0
      ))

    # Take 2 items
    wal.append(WALEntry(
      seqNum: 6,
      op: walTake,
      tupleData: toTuple(strVal("item1")),
      checksum: 0
    ))
    wal.append(WALEntry(
      seqNum: 7,
      op: walTake,
      tupleData: toTuple(strVal("item2")),
      checksum: 0
    ))

    wal.flush()
    let originalSize = getFileSize(walPath)

    wal.compact()

    # Reload and check
    let entries = wal.load()
    # After compaction, only 3 items remain (item3, item4, item5)
    var writeCount = 0
    for e in entries:
      if e.op == walWrite:
        inc writeCount
    check writeCount == 3
    wal.close()

  test "compact preserves remaining entries":
    var wal = newWALBackend(walPath)

    wal.append(WALEntry(seqNum: 1, op: walWrite, tupleData: toTuple(strVal("keep1")), checksum: 0))
    wal.append(WALEntry(seqNum: 2, op: walWrite, tupleData: toTuple(strVal("remove")), checksum: 0))
    wal.append(WALEntry(seqNum: 3, op: walWrite, tupleData: toTuple(strVal("keep2")), checksum: 0))
    wal.append(WALEntry(seqNum: 4, op: walTake, tupleData: toTuple(strVal("remove")), checksum: 0))

    wal.compact()

    var wal2 = newWALBackend(walPath)
    let entries = wal2.load()
    var remaining: seq[string] = @[]
    for e in entries:
      if e.op == walWrite and e.tupleData.len > 0:
        if e.tupleData[0].kind == tvkString:
          remaining.add(e.tupleData[0].strVal)

    check "keep1" in remaining
    check "keep2" in remaining
    check "remove" notin remaining
    wal2.close()

suite "WAL after close":
  test "Given a closed WAL When appending Then it raises PersistenceError instead of crashing":
    let path = getTempDir() / "ninda_wal_closed_append.wal"
    removeFile(path)
    let wal = newWALBackend(path)
    wal.close()
    expect PersistenceError:
      wal.append(WALEntry(op: walWrite, tupleData: toTuple(strVal("late"))))
    removeFile(path)

  test "Given a closed WAL When flushing Then it raises PersistenceError":
    let path = getTempDir() / "ninda_wal_closed_flush.wal"
    removeFile(path)
    let wal = newWALBackend(path)
    wal.close()
    expect PersistenceError:
      wal.flush()
    removeFile(path)

  test "Given a closed WAL When closing again Then nothing happens":
    let path = getTempDir() / "ninda_wal_closed_twice.wal"
    removeFile(path)
    let wal = newWALBackend(path)
    wal.close()
    wal.close()
    check wal.isClosed
    removeFile(path)

suite "SpaceManager after shutdown":
  test "Given a manager with a WAL that was shut down When writing Then it raises PersistenceError":
    let path = getTempDir() / "ninda_manager_after_shutdown.wal"
    removeFile(path)
    let mgr = newSpaceManager(path)
    let space = mgr.space("after-shutdown")
    mgr.shutdown()
    mgr.shutdown()  # a second shutdown does nothing more
    expect PersistenceError:
      space.write(toTuple(strVal("late")))
    removeFile(path)
