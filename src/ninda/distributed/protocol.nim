## Wire Protocol for Distributed Tuple Space
##
## Message frame format:
##   4 bytes: payload length (little-endian)
##   1 byte:  message type
##   8 bytes: request ID (little-endian)
##   N bytes: payload (type-specific)

import std/[streams, strutils, enumutils]
import ../types

type
  MessageType* = enum
    ## Protocol message types
    mtWrite = 0x01
    mtRead = 0x02
    mtTake = 0x03
    mtTryRead = 0x04
    mtTryTake = 0x05
    mtReadAll = 0x06
    mtWriteAll = 0x07
    mtTakeAll = 0x08
    mtSubscribe = 0x09
    mtUnsubscribe = 0x0A
    mtEvent = 0x0B
    mtResultOk = 0x80
    mtResultNone = 0x81
    mtResultError = 0x82
    mtResultTuples = 0x83
    mtResultCount = 0x84

  ProtocolMessage* = object
    ## A protocol message for network communication
    msgType*: MessageType
    requestId*: uint64
    # Request fields (used based on msgType)
    tupleData*: Tuple
    pattern*: Pattern
    timeout*: int64
    limit*: int
    tuples*: seq[Tuple]
    expirations*: seq[int64]
    # Response fields
    errorMsg*: string
    count*: int

# Serialization helpers
proc writeUint32(s: Stream, val: uint32) =
  for i in 0..3:
    s.write(char((val shr (i * 8)) and 0xFF))

proc readUint32(s: Stream): uint32 =
  for i in 0..3:
    result = result or (s.readChar().uint32 shl (i * 8))

proc writeUint64(s: Stream, val: uint64) =
  for i in 0..7:
    s.write(char((val shr (i * 8)) and 0xFF))

proc readUint64(s: Stream): uint64 =
  for i in 0..7:
    result = result or (s.readChar().uint64 shl (i * 8))

proc writeInt64(s: Stream, val: int64) =
  s.writeUint64(cast[uint64](val))

proc readInt64(s: Stream): int64 =
  cast[int64](s.readUint64())

proc writeString(s: Stream, val: string) =
  s.writeUint32(val.len.uint32)
  if val.len > 0:
    s.write(val)

proc readString(s: Stream): string =
  let len = s.readUint32().int
  if len > 0:
    result = newString(len)
    discard s.readData(addr result[0], len)
  else:
    result = ""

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
    s.writeString(val.strVal)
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
    result = strVal(s.readString())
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

proc serializeTuples(s: Stream, tuples: seq[Tuple]) =
  s.writeUint32(tuples.len.uint32)
  for t in tuples:
    s.serializeTuple(t)

proc deserializeTuples(s: Stream): seq[Tuple] =
  let len = s.readUint32().int
  result = @[]
  for _ in 0..<len:
    result.add(s.deserializeTuple())

proc serializePayload(s: Stream, msg: ProtocolMessage) =
  ## Serialize message payload based on type
  case msg.msgType
  of mtWrite:
    s.serializeTuple(msg.tupleData)
    s.writeInt64(0)  # expiration (not used yet)
  of mtRead, mtTake:
    s.serializeTuple(msg.pattern)
    s.writeInt64(msg.timeout)
  of mtTryRead, mtTryTake:
    s.serializeTuple(msg.pattern)
  of mtReadAll:
    s.serializeTuple(msg.pattern)
  of mtWriteAll:
    s.serializeTuples(msg.tuples)
    s.writeUint32(msg.expirations.len.uint32)
    for exp in msg.expirations:
      s.writeInt64(exp)
  of mtTakeAll:
    s.serializeTuple(msg.pattern)
    s.writeUint32(msg.limit.uint32)
  of mtSubscribe, mtUnsubscribe, mtEvent:
    # TODO: implement subscription protocol
    discard
  of mtResultOk:
    s.serializeTuple(msg.tupleData)
  of mtResultNone:
    discard  # No payload
  of mtResultError:
    s.writeString(msg.errorMsg)
  of mtResultTuples:
    s.serializeTuples(msg.tuples)
  of mtResultCount:
    s.writeUint32(msg.count.uint32)

proc deserializePayload(s: Stream, msgType: MessageType): ProtocolMessage =
  ## Deserialize message payload based on type
  result.msgType = msgType
  case msgType
  of mtWrite:
    result.tupleData = s.deserializeTuple()
    discard s.readInt64()  # expiration
  of mtRead, mtTake:
    result.pattern = s.deserializeTuple()
    result.timeout = s.readInt64()
  of mtTryRead, mtTryTake:
    result.pattern = s.deserializeTuple()
  of mtReadAll:
    result.pattern = s.deserializeTuple()
  of mtWriteAll:
    result.tuples = s.deserializeTuples()
    let expCount = s.readUint32().int
    result.expirations = @[]
    for _ in 0..<expCount:
      result.expirations.add(s.readInt64())
  of mtTakeAll:
    result.pattern = s.deserializeTuple()
    result.limit = s.readUint32().int
  of mtSubscribe, mtUnsubscribe, mtEvent:
    # TODO: implement subscription protocol
    discard
  of mtResultOk:
    result.tupleData = s.deserializeTuple()
  of mtResultNone:
    discard
  of mtResultError:
    result.errorMsg = s.readString()
  of mtResultTuples:
    result.tuples = s.deserializeTuples()
  of mtResultCount:
    result.count = s.readUint32().int

proc serialize*(msg: ProtocolMessage): string =
  ## Serialize a protocol message to wire format
  # First serialize payload to get length
  let payloadStream = newStringStream()
  payloadStream.serializePayload(msg)
  payloadStream.setPosition(0)
  let payload = payloadStream.readAll()

  # Build frame: length + type + requestId + payload
  let frameStream = newStringStream()
  let frameLen = 1 + 8 + payload.len  # type + requestId + payload
  frameStream.writeUint32(frameLen.uint32)
  frameStream.write(char(msg.msgType.ord))
  frameStream.writeUint64(msg.requestId)
  frameStream.write(payload)

  frameStream.setPosition(0)
  result = frameStream.readAll()

proc messageTypeOf(b: int): MessageType =
  ## The message type a wire byte names. MessageType has holes, so the byte is
  ## matched, not converted: a converted unknown byte would be no member at all.
  for t in MessageType:
    if ord(t) == b: return t
  raise newException(ValueError, "unknown message type 0x" & toHex(b, 2))

proc deserializeMessage*(data: string): (ProtocolMessage, int) =
  ## Deserialize a protocol message from wire format
  ## Returns (message, bytes_consumed)
  ## If bytes_consumed is 0, more data is needed
  if data.len < 4:
    return (ProtocolMessage(), 0)

  let s = newStringStream(data)
  let frameLen = s.readUint32().int

  # Check if we have the full frame
  if data.len < 4 + frameLen:
    return (ProtocolMessage(), 0)

  let msgType = messageTypeOf(s.readChar().ord)
  let requestId = s.readUint64()

  var msg = s.deserializePayload(msgType)
  msg.requestId = requestId

  result = (msg, 4 + frameLen)
