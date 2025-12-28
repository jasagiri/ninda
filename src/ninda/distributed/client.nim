## Ninda Client - TCP client for distributed tuple space
##
## Uses POSIX sockets for synchronous networking

import std/[posix, options, asyncdispatch]
import ./protocol
import ../types
import ../errors

type
  NindaClient* = ref object
    ## TCP client for remote tuple space
    host: string
    port: int
    socketFd: SocketHandle
    connected: bool
    nextRequestId: uint64

  RemoteTupleSpace* = ref object
    ## Remote tuple space handle
    client: NindaClient

  NindaConnectionError* = object of NindaError

proc newNindaClient*(host: string, port: int): NindaClient =
  ## Create a new Ninda client
  NindaClient(
    host: host,
    port: port,
    socketFd: SocketHandle(-1),
    connected: false,
    nextRequestId: 0
  )

proc connect*(client: NindaClient) {.async.} =
  ## Connect to the server
  client.socketFd = socket(AF_INET, SOCK_STREAM, 0)
  if client.socketFd.cint < 0:
    raise newException(NindaConnectionError, "Failed to create socket")

  var serverAddr: Sockaddr_in
  serverAddr.sin_family = AF_INET.TSa_Family
  serverAddr.sin_port = htons(client.port.uint16)
  serverAddr.sin_addr.s_addr = htonl(INADDR_LOOPBACK.uint32)  # localhost

  if connect(client.socketFd, cast[ptr SockAddr](addr serverAddr), sizeof(serverAddr).SockLen) < 0:
    discard close(client.socketFd)
    client.socketFd = SocketHandle(-1)
    raise newException(NindaConnectionError, "Failed to connect to server")

  client.connected = true
  await sleepAsync(10)  # Small delay for connection to stabilize

proc disconnect*(client: NindaClient) =
  ## Disconnect from the server
  client.connected = false
  if client.socketFd.cint >= 0:
    discard close(client.socketFd)
    client.socketFd = SocketHandle(-1)

proc sendRequest(client: NindaClient, msg: ProtocolMessage): ProtocolMessage =
  ## Send a request and wait for response (synchronous)
  if not client.connected:
    raise newException(NindaConnectionError, "Not connected to server")

  inc client.nextRequestId
  var reqMsg = msg
  reqMsg.requestId = client.nextRequestId

  let data = reqMsg.serialize()
  let sent = send(client.socketFd, unsafeAddr data[0], data.len, 0)
  if sent != data.len:
    raise newException(NindaConnectionError, "Failed to send request")

  # Receive response
  var buffer: array[65536, char]
  var responseData = ""

  while true:
    let received = recv(client.socketFd, addr buffer[0], buffer.len, 0)
    if received <= 0:
      client.connected = false
      raise newException(NindaConnectionError, "Connection lost")

    for i in 0..<received:
      responseData.add(buffer[i])

    let (response, bytesRead) = deserializeMessage(responseData)
    if bytesRead > 0:
      return response
    # Need more data, loop again

proc space*(client: NindaClient): RemoteTupleSpace =
  ## Get a remote tuple space handle
  RemoteTupleSpace(client: client)

# RemoteTupleSpace API - mirrors local TupleSpace

proc writeAsync*(ts: RemoteTupleSpace, tup: Tuple, expiration: int64 = 0): Future[void] {.async.} =
  ## Write a tuple to the remote space
  let msg = ProtocolMessage(
    msgType: mtWrite,
    tupleData: tup
  )
  let response = ts.client.sendRequest(msg)
  if response.msgType == mtResultError:
    raise newException(NindaError, response.errorMsg)

proc readAsync*(ts: RemoteTupleSpace, pattern: Pattern, timeout: int64 = -1): Future[Tuple] {.async.} =
  ## Read a matching tuple (blocking)
  let msg = ProtocolMessage(
    msgType: mtRead,
    pattern: pattern,
    timeout: timeout
  )
  let response = ts.client.sendRequest(msg)
  case response.msgType
  of mtResultOk:
    return response.tupleData
  of mtResultNone:
    raise newException(errors.TimeoutError, "Read timed out")
  of mtResultError:
    raise newException(NindaError, response.errorMsg)
  else:
    raise newException(NindaError, "Unexpected response type")

proc takeAsync*(ts: RemoteTupleSpace, pattern: Pattern, timeout: int64 = -1): Future[Tuple] {.async.} =
  ## Take a matching tuple (blocking)
  let msg = ProtocolMessage(
    msgType: mtTake,
    pattern: pattern,
    timeout: timeout
  )
  let response = ts.client.sendRequest(msg)
  case response.msgType
  of mtResultOk:
    return response.tupleData
  of mtResultNone:
    raise newException(errors.TimeoutError, "Take timed out")
  of mtResultError:
    raise newException(NindaError, response.errorMsg)
  else:
    raise newException(NindaError, "Unexpected response type")

proc tryReadAsync*(ts: RemoteTupleSpace, pattern: Pattern): Future[Option[Tuple]] {.async.} =
  ## Non-blocking read
  let msg = ProtocolMessage(
    msgType: mtTryRead,
    pattern: pattern
  )
  let response = ts.client.sendRequest(msg)
  case response.msgType
  of mtResultOk:
    return some(response.tupleData)
  of mtResultNone:
    return none(Tuple)
  of mtResultError:
    raise newException(NindaError, response.errorMsg)
  else:
    raise newException(NindaError, "Unexpected response type")

proc tryTakeAsync*(ts: RemoteTupleSpace, pattern: Pattern): Future[Option[Tuple]] {.async.} =
  ## Non-blocking take
  let msg = ProtocolMessage(
    msgType: mtTryTake,
    pattern: pattern
  )
  let response = ts.client.sendRequest(msg)
  case response.msgType
  of mtResultOk:
    return some(response.tupleData)
  of mtResultNone:
    return none(Tuple)
  of mtResultError:
    raise newException(NindaError, response.errorMsg)
  else:
    raise newException(NindaError, "Unexpected response type")

proc readAllAsync*(ts: RemoteTupleSpace, pattern: Pattern): Future[seq[Tuple]] {.async.} =
  ## Read all matching tuples
  let msg = ProtocolMessage(
    msgType: mtReadAll,
    pattern: pattern
  )
  let response = ts.client.sendRequest(msg)
  case response.msgType
  of mtResultTuples:
    return response.tuples
  of mtResultError:
    raise newException(NindaError, response.errorMsg)
  else:
    raise newException(NindaError, "Unexpected response type")

proc writeAllAsync*(ts: RemoteTupleSpace, tuples: seq[Tuple], expirations: seq[int64] = @[]): Future[int] {.async.} =
  ## Write multiple tuples
  let msg = ProtocolMessage(
    msgType: mtWriteAll,
    tuples: tuples,
    expirations: expirations
  )
  let response = ts.client.sendRequest(msg)
  case response.msgType
  of mtResultCount:
    return response.count
  of mtResultError:
    raise newException(NindaError, response.errorMsg)
  else:
    raise newException(NindaError, "Unexpected response type")

proc takeAllAsync*(ts: RemoteTupleSpace, pattern: Pattern, limit: int = high(int)): Future[seq[Tuple]] {.async.} =
  ## Take all matching tuples
  let msg = ProtocolMessage(
    msgType: mtTakeAll,
    pattern: pattern,
    limit: limit
  )
  let response = ts.client.sendRequest(msg)
  case response.msgType
  of mtResultTuples:
    return response.tuples
  of mtResultError:
    raise newException(NindaError, response.errorMsg)
  else:
    raise newException(NindaError, "Unexpected response type")
