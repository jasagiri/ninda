## Write-Ahead Log (WAL) for Tuple Space Persistence
##
## Provides crash-recovery by logging all write/take operations
## to disk before applying them to memory.
##
## Format: 8b seqNum + 1b op + 4b payloadLen + payload + 4b crc32

import std/[streams, os, tables, hashes]
import ../types
import ../errors

type
  WALOp* = enum
    walWrite = 0
    walTake = 1
    walExpire = 2

  WALEntry* = object
    seqNum*: uint64
    op*: WALOp
    tupleData*: Tuple
    checksum*: uint32

  WALBackend* = ref object
    path*: string
    file: FileStream
    currentSeqNum: uint64

  WALCorruptionError* = object of NindaError

# CRC32 implementation (simple polynomial-based)
const CRC32_TABLE: array[256, uint32] = block:
  var table: array[256, uint32]
  for i in 0'u32..255:
    var crc = i
    for _ in 0..7:
      if (crc and 1) != 0:
        crc = (crc shr 1) xor 0xEDB88320'u32
      else:
        crc = crc shr 1
    table[i] = crc
  table

proc crc32*(data: string): uint32 =
  result = 0xFFFFFFFF'u32
  for c in data:
    let idx = (result xor c.uint32) and 0xFF
    result = (result shr 8) xor CRC32_TABLE[idx]
  result = result xor 0xFFFFFFFF'u32

# Serialization helpers
proc writeUint64(s: Stream, val: uint64) =
  for i in 0..7:
    s.write(char((val shr (i * 8)) and 0xFF))

proc readUint64(s: Stream): uint64 =
  for i in 0..7:
    result = result or (s.readChar().uint64 shl (i * 8))

proc writeUint32(s: Stream, val: uint32) =
  for i in 0..3:
    s.write(char((val shr (i * 8)) and 0xFF))

proc readUint32(s: Stream): uint32 =
  for i in 0..3:
    result = result or (s.readChar().uint32 shl (i * 8))

proc writeInt64(s: Stream, val: int64) =
  s.writeUint64(cast[uint64](val))

proc readInt64(s: Stream): int64 =
  cast[int64](s.readUint64())

proc serializeTupleValue(s: Stream, val: TupleValue) =
  s.write(char(val.kind.ord))
  case val.kind
  of tvkNil:
    discard
  of tvkInt:
    s.writeInt64(val.intVal)
  of tvkFloat:
    var f = val.floatVal
    s.write(cast[array[8, char]](f))
  of tvkString:
    s.writeUint32(val.strVal.len.uint32)
    s.write(val.strVal)
  of tvkBool:
    s.write(if val.boolVal: '\x01' else: '\x00')
  of tvkTuple:
    s.writeUint32(val.tupleVal.len.uint32)
    for v in val.tupleVal:
      s.serializeTupleValue(v)

proc deserializeTupleValue(s: Stream): TupleValue =
  let kind = TupleValueKind(s.readChar().ord)
  case kind
  of tvkNil:
    result = nilValue()
  of tvkInt:
    result = intVal(s.readInt64())
  of tvkFloat:
    var bytes: array[8, char]
    discard s.readData(addr bytes, 8)
    result = floatVal(cast[float64](bytes))
  of tvkString:
    let len = s.readUint32().int
    var str = newString(len)
    if len > 0:
      discard s.readData(addr str[0], len)
    result = strVal(str)
  of tvkBool:
    result = boolVal(s.readChar() == '\x01')
  of tvkTuple:
    let len = s.readUint32().int
    var vals: seq[TupleValue] = @[]
    for _ in 0..<len:
      vals.add(s.deserializeTupleValue())
    result = tupleVal(vals)

proc serializeTuple(s: Stream, t: Tuple) =
  s.writeUint32(t.len.uint32)
  for v in t:
    s.serializeTupleValue(v)

proc deserializeTuple(s: Stream): Tuple =
  let len = s.readUint32().int
  result = @[]
  for _ in 0..<len:
    result.add(s.deserializeTupleValue())

proc serialize*(entry: WALEntry): string =
  ## Serialize WAL entry to binary format
  let ss = newStringStream()

  # Write header: seqNum + op
  ss.writeUint64(entry.seqNum)
  ss.write(char(entry.op.ord))

  # Serialize payload to get length
  let payloadStream = newStringStream()
  payloadStream.serializeTuple(entry.tupleData)
  payloadStream.setPosition(0)
  let payload = payloadStream.readAll()

  # Write payload length and payload
  ss.writeUint32(payload.len.uint32)
  ss.write(payload)

  # Calculate and write checksum over everything before it
  ss.setPosition(0)
  let dataForChecksum = ss.readAll()
  let checksum = crc32(dataForChecksum)
  ss.setPosition(ss.getPosition())
  ss.writeUint32(checksum)

  ss.setPosition(0)
  result = ss.readAll()

proc deserializeWALEntry*(data: string): (WALEntry, int) =
  ## Deserialize WAL entry from binary data
  ## Returns the entry and number of bytes consumed
  if data.len < 17:  # Minimum: 8 + 1 + 4 + 0 + 4
    raise newException(WALCorruptionError, "Data too short for WAL entry")

  let ss = newStringStream(data)

  # Read header
  let seqNum = ss.readUint64()
  let op = WALOp(ss.readChar().ord)

  # Read payload
  let payloadLen = ss.readUint32().int
  if ss.getPosition() + payloadLen + 4 > data.len:
    raise newException(WALCorruptionError, "Payload length exceeds data")

  let payloadStart = ss.getPosition()
  let tupleData = ss.deserializeTuple()

  # Read and verify checksum
  let storedChecksum = ss.readUint32()
  let bytesRead = ss.getPosition()

  # Verify checksum
  let dataForChecksum = data[0..<(bytesRead - 4)]
  let computedChecksum = crc32(dataForChecksum)
  if storedChecksum != computedChecksum:
    raise newException(WALCorruptionError,
      "Checksum mismatch: stored=" & $storedChecksum & " computed=" & $computedChecksum)

  result = (WALEntry(
    seqNum: seqNum,
    op: op,
    tupleData: tupleData,
    checksum: storedChecksum
  ), bytesRead)

proc newWALBackend*(path: string): WALBackend =
  ## Create a new WAL backend at the given path
  result = WALBackend(
    path: path,
    currentSeqNum: 0
  )
  if fileExists(path):
    result.file = newFileStream(path, fmReadWriteExisting)
    # Seek to end for appending
    result.file.setPosition(result.file.getPosition())
    while not result.file.atEnd():
      discard result.file.readChar()
  else:
    result.file = newFileStream(path, fmWrite)

proc isClosed*(wal: WALBackend): bool =
  ## True after `close`: the WAL accepts no more entries.
  wal.file.isNil

proc append*(wal: WALBackend, entry: WALEntry) =
  ## Append an entry to the WAL. Raises PersistenceError once it is closed:
  ## the entry would otherwise be lost (or the process crash on the closed
  ## stream).
  if wal.isClosed:
    raise newPersistenceError("WAL " & wal.path & " is closed; entry not written")
  var e = entry
  if e.seqNum == 0:
    inc wal.currentSeqNum
    e.seqNum = wal.currentSeqNum
  else:
    wal.currentSeqNum = max(wal.currentSeqNum, e.seqNum)

  let data = e.serialize()
  wal.file.write(data)

proc flush*(wal: WALBackend) =
  ## Flush WAL to disk. Raises PersistenceError once it is closed.
  if wal.isClosed:
    raise newPersistenceError("WAL " & wal.path & " is closed; nothing to flush")
  wal.file.flush()

proc close*(wal: WALBackend) =
  ## Close the WAL file
  if not wal.file.isNil:
    wal.file.close()
    wal.file = nil

proc load*(wal: WALBackend): seq[WALEntry] =
  ## Load all entries from WAL
  result = @[]

  if not fileExists(wal.path):
    return

  let file = newFileStream(wal.path, fmRead)
  if file.isNil:
    return

  defer: file.close()

  var data = file.readAll()
  var pos = 0

  while pos < data.len:
    try:
      let remaining = data[pos..^1]
      if remaining.len < 17:
        break
      let (entry, bytesRead) = deserializeWALEntry(remaining)
      result.add(entry)
      wal.currentSeqNum = max(wal.currentSeqNum, entry.seqNum)
      pos += bytesRead
    except WALCorruptionError:
      # Stop at first corrupted entry
      break

proc compact*(wal: WALBackend) =
  ## Compact the WAL by removing taken entries
  ## Creates a new WAL with only remaining tuples
  wal.flush()
  wal.close()

  let entries = block:
    var w = WALBackend(path: wal.path, currentSeqNum: 0)
    let e = w.load()
    e

  # Build set of tuples that have been taken
  var remaining: Table[Hash, WALEntry]

  for entry in entries:
    let h = hash(entry.tupleData)
    case entry.op
    of walWrite:
      remaining[h] = entry
    of walTake, walExpire:
      remaining.del(h)

  # Write compacted entries
  let compactPath = wal.path & ".compact"
  var newWal = newWALBackend(compactPath)
  var newSeqNum: uint64 = 0

  for _, entry in remaining:
    inc newSeqNum
    newWal.append(WALEntry(
      seqNum: newSeqNum,
      op: walWrite,
      tupleData: entry.tupleData,
      checksum: 0
    ))

  newWal.flush()
  newWal.close()

  # Atomic replace
  removeFile(wal.path)
  moveFile(compactPath, wal.path)

  # Reopen
  wal.file = newFileStream(wal.path, fmReadWriteExisting)
  if not wal.file.isNil:
    while not wal.file.atEnd():
      discard wal.file.readChar()
  else:
    wal.file = newFileStream(wal.path, fmWrite)
  wal.currentSeqNum = newSeqNum
