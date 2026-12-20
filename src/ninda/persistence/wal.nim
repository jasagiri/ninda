## Write-Ahead Log (WAL) for Tuple Space Persistence
##
## Provides crash-recovery by logging all write/take operations
## to disk before applying them to memory.
##
## Format: 8b seqNum + 1b op + 4b payloadLen + payload + 4b crc32
## Payload: 4b length of the space name + the name + the tuple. Records of
## ninda 0.1.0 have the tuple only, and their op byte lacks the NamesSpace bit;
## the space they were written to is not known, so it reads as the default one.

import std/[deques, streams, os, tables]
import ../types
import ../errors
import ../logging

type
  WALOp* = enum
    walWrite = 0
    walTake = 1
    walExpire = 2

  WALEntry* = object
    seqNum*: uint64
    op*: WALOp
    space*: string  ## Name of the space; empty for the default one
    tupleData*: Tuple
    checksum*: uint32

  WALBackend* = ref object
    path*: string
    file: FileStream
    currentSeqNum: uint64

  WALCorruptionError* = object of NindaError

const
  NamesSpace = 0x80  ## Bit of the op byte: the payload begins with the space name
  HeaderLen = 8 + 1 + 4
  ChecksumLen = 4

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

proc payload(entry: WALEntry): string =
  ## The space and the tuple as bytes. Two records are of the same tuple in the
  ## same space exactly when these are equal. Why not compare the tuples: a NaN
  ## is not equal to itself, and different tuples can share a hash.
  let s = newStringStream()
  s.writeUint32(entry.space.len.uint32)
  s.write(entry.space)
  s.serializeTuple(entry.tupleData)
  s.data

proc serialize*(entry: WALEntry): string =
  ## Serialize WAL entry to binary format
  let payload = entry.payload
  let ss = newStringStream()
  ss.writeUint64(entry.seqNum)
  ss.write(char(entry.op.ord or NamesSpace))
  ss.writeUint32(payload.len.uint32)
  ss.write(payload)
  ss.writeUint32(crc32(ss.data))
  ss.data

proc deserializeWALEntry*(data: string, start = 0): (WALEntry, int) =
  ## Deserialize the WAL entry that begins at `start`.
  ## Returns the entry and number of bytes consumed. Raises WALCorruptionError
  ## when the bytes are not a whole record, and PersistenceError when they are
  ## one this version does not know.
  if data.len - start < HeaderLen + ChecksumLen:
    raise newException(WALCorruptionError, "Data too short for WAL entry")

  let header = newStringStream(data[start ..< start + HeaderLen])
  let seqNum = header.readUint64()
  let opByte = header.readChar().ord
  let payloadLen = header.readUint32().int
  if payloadLen > data.len - start - HeaderLen - ChecksumLen:
    raise newException(WALCorruptionError, "Payload length exceeds data")

  # The checksum comes first: nothing of a damaged record is interpreted
  let payloadEnd = start + HeaderLen + payloadLen
  let storedChecksum = newStringStream(data[payloadEnd ..< payloadEnd + ChecksumLen]).readUint32()
  let computedChecksum = crc32(data[start ..< payloadEnd])
  if storedChecksum != computedChecksum:
    raise newException(WALCorruptionError,
      "Checksum mismatch: stored=" & $storedChecksum & " computed=" & $computedChecksum)

  let opOrd = opByte and not NamesSpace
  if opOrd > WALOp.high.ord:
    raise newPersistenceError("WAL record " & $seqNum & " has an unknown operation " & $opByte &
      "; was it written by a newer ninda?")

  let payload = newStringStream(data[start + HeaderLen ..< payloadEnd])
  var entry = WALEntry(seqNum: seqNum, op: WALOp(opOrd), checksum: storedChecksum)
  if (opByte and NamesSpace) != 0:
    entry.space = payload.readStr(payload.readUint32().int)
  entry.tupleData = payload.deserializeTuple()
  result = (entry, HeaderLen + payloadLen + ChecksumLen)

proc readRecords(data: string): tuple[entries: seq[WALEntry], readable: int] =
  ## The entries up to the first damaged record, and how many bytes they take.
  while result.readable < data.len:
    try:
      let (entry, bytesRead) = deserializeWALEntry(data, result.readable)
      result.entries.add(entry)
      result.readable += bytesRead
    except WALCorruptionError:
      break

proc liveEntries*(entries: seq[WALEntry]): seq[WALEntry] =
  ## The writes whose tuple was not taken and has not expired, in the order
  ## they were written. A take ends one write of that tuple in that space: the
  ## earliest, which is the one a space hands out.
  var alive = newSeq[bool](entries.len)
  var writes: Table[string, Deque[int]]
  for i, entry in entries:
    case entry.op
    of walWrite:
      writes.mgetOrPut(entry.payload, initDeque[int]()).addLast(i)
      alive[i] = true
    of walTake, walExpire:
      writes.withValue(entry.payload, ended):
        if ended[].len > 0:
          alive[ended[].popFirst()] = false
  for i, entry in entries:
    if alive[i]:
      result.add(entry)

proc setAsideDamage(path: string) =
  ## Entries are appended at the end of the log and read up to the first
  ## damaged record, so a record cut short by a crash would hide everything
  ## written after it. Move what cannot be read to `path`.corrupt.
  let data = readFile(path)
  let readable = readRecords(data).readable
  if readable == data.len:
    return
  let permissions = getFilePermissions(path)
  let damaged = path & ".corrupt"
  let aside = open(damaged, fmAppend)
  try:
    setFilePermissions(damaged, permissions)
    aside.write(data[readable .. ^1])
  finally:
    aside.close()
  # Why not cut the log in place: a crash in the middle would lose the rest
  let recovered = path & ".recover"
  writeFile(recovered, data[0 ..< readable])
  setFilePermissions(recovered, permissions)
  moveFile(recovered, path)
  newLogger("wal").error("the end of the log could not be read and was set aside",
    ("log", path), ("bytes", $(data.len - readable)), ("kept_in", damaged))

proc newWALBackend*(path: string): WALBackend =
  ## Create a new WAL backend at the given path. The end of an existing log
  ## that cannot be read is moved to `path`.corrupt.
  result = WALBackend(
    path: path,
    currentSeqNum: 0
  )
  if fileExists(path):
    setAsideDamage(path)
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

  result = readRecords(file.readAll()).entries
  for entry in result:
    wal.currentSeqNum = max(wal.currentSeqNum, entry.seqNum)

proc compact*(wal: WALBackend) =
  ## Compact the WAL by removing taken entries
  ## Creates a new WAL with only remaining tuples
  wal.flush()
  wal.close()

  let entries = block:
    var w = WALBackend(path: wal.path, currentSeqNum: 0)
    let e = w.load()
    e

  # Write compacted entries
  let compactPath = wal.path & ".compact"
  removeFile(compactPath)  # one left by a crash would be appended to
  var newWal = newWALBackend(compactPath)
  var newSeqNum: uint64 = 0

  for entry in liveEntries(entries):
    inc newSeqNum
    newWal.append(WALEntry(
      seqNum: newSeqNum,
      op: walWrite,
      space: entry.space,
      tupleData: entry.tupleData,
      checksum: 0
    ))

  newWal.flush()
  newWal.close()

  # Atomic replace: moveFile overwrites, so there is always a log to open
  moveFile(compactPath, wal.path)

  # Reopen
  wal.file = newFileStream(wal.path, fmReadWriteExisting)
  if not wal.file.isNil:
    while not wal.file.atEnd():
      discard wal.file.readChar()
  else:
    wal.file = newFileStream(wal.path, fmWrite)
  wal.currentSeqNum = newSeqNum
