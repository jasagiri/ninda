## Ninda Server - TCP server for distributed tuple space
##
## Uses synchronous sockets with thread-per-client model
## for reliable cross-platform networking

import std/[posix, options, asyncdispatch]
import ./protocol
import ../types
import ../manager
import ../errors

type
  NindaServer* = ref object
    ## TCP server for tuple space
    port: int
    serverFd: SocketHandle
    manager: SpaceManager
    running*: bool

proc newNindaServer*(port: int): NindaServer =
  ## Create a new Ninda server
  result = NindaServer(
    port: port,
    serverFd: SocketHandle(-1),
    manager: newSpaceManager(),
    running: false
  )

proc handleRequest(server: NindaServer, msg: ProtocolMessage): ProtocolMessage =
  ## Handle a single request and return response (synchronous)
  let ts = server.manager.space()
  result = ProtocolMessage(requestId: msg.requestId)

  try:
    case msg.msgType
    of mtWrite:
      waitFor ts.writeAsync(msg.tupleData)
      result.msgType = mtResultOk
      result.tupleData = msg.tupleData

    of mtRead:
      let r = waitFor ts.readAsync(msg.pattern, msg.timeout)
      result.msgType = mtResultOk
      result.tupleData = r

    of mtTake:
      let r = waitFor ts.takeAsync(msg.pattern, msg.timeout)
      result.msgType = mtResultOk
      result.tupleData = r

    of mtTryRead:
      let r = waitFor ts.tryReadAsync(msg.pattern)
      if r.isSome:
        result.msgType = mtResultOk
        result.tupleData = r.get()
      else:
        result.msgType = mtResultNone

    of mtTryTake:
      let r = waitFor ts.tryTakeAsync(msg.pattern)
      if r.isSome:
        result.msgType = mtResultOk
        result.tupleData = r.get()
      else:
        result.msgType = mtResultNone

    of mtReadAll:
      let results = waitFor ts.readAllAsync(msg.pattern)
      result.msgType = mtResultTuples
      result.tuples = results

    of mtWriteAll:
      let count = waitFor ts.writeAllAsync(msg.tuples, msg.expirations)
      result.msgType = mtResultCount
      result.count = count

    of mtTakeAll:
      let results = waitFor ts.takeAllAsync(msg.pattern, msg.limit)
      result.msgType = mtResultTuples
      result.tuples = results

    of mtSubscribe, mtUnsubscribe, mtEvent:
      result.msgType = mtResultError
      result.errorMsg = "Subscriptions not yet implemented over network"

    of mtResultOk, mtResultNone, mtResultError, mtResultTuples, mtResultCount:
      result.msgType = mtResultError
      result.errorMsg = "Invalid request type"

  except TimeoutError:
    result.msgType = mtResultNone
  except NindaError as e:
    result.msgType = mtResultError
    result.errorMsg = e.msg
  except CatchableError as e:
    result.msgType = mtResultError
    result.errorMsg = "Server error: " & e.msg

proc handleClient(server: NindaServer, clientFd: SocketHandle) =
  ## Handle a single client connection
  var buffer: array[65536, char]
  var data = ""

  while server.running:
    let received = recv(clientFd, addr buffer[0], buffer.len, 0)
    if received <= 0:
      break  # Client disconnected or error

    # Append received data
    for i in 0..<received:
      data.add(buffer[i])

    # Process complete messages
    while data.len > 0:
      let (msg, bytesRead) = deserializeMessage(data)
      if bytesRead == 0:
        break  # Need more data

      data = data[bytesRead..^1]

      let response = server.handleRequest(msg)
      let respData = response.serialize()
      discard send(clientFd, unsafeAddr respData[0], respData.len, 0)

  discard close(clientFd)

proc acceptLoop(server: NindaServer) =
  ## Accept incoming connections
  while server.running:
    var clientAddr: Sockaddr_in
    var clientLen = sizeof(clientAddr).SockLen
    let clientFd = accept(server.serverFd, cast[ptr SockAddr](addr clientAddr), addr clientLen)
    if clientFd.cint < 0:
      if server.running:
        continue
      else:
        break

    # Handle client directly in accept loop (simple approach)
    # For better scalability, we'd spawn threads, but for now keep it simple
    server.handleClient(clientFd)

proc start*(server: NindaServer) {.async.} =
  ## Start the server
  # Create socket
  server.serverFd = socket(AF_INET, SOCK_STREAM, 0)
  if server.serverFd.cint < 0:
    raise newException(NindaError, "Failed to create server socket")

  # Set reuse addr
  var optval: cint = 1
  discard setsockopt(server.serverFd, SOL_SOCKET, SO_REUSEADDR, addr optval, sizeof(optval).SockLen)

  # Bind
  var serverAddr: Sockaddr_in
  serverAddr.sin_family = AF_INET.TSa_Family
  serverAddr.sin_port = htons(server.port.uint16)
  serverAddr.sin_addr.s_addr = htonl(INADDR_ANY.uint32)

  if bindSocket(server.serverFd, cast[ptr SockAddr](addr serverAddr), sizeof(serverAddr).SockLen) < 0:
    discard close(server.serverFd)
    raise newException(NindaError, "Failed to bind server socket")

  if listen(server.serverFd, 64) < 0:
    discard close(server.serverFd)
    raise newException(NindaError, "Failed to listen on server socket")

  server.running = true

  # Start accept loop in a separate thread
  var acceptThread: Thread[NindaServer]
  createThread(acceptThread, proc(s: NindaServer) {.thread.} =
    {.cast(gcsafe).}:
      s.acceptLoop()
  , server)

  # Give time for accept loop to start
  await sleepAsync(50)

proc stop*(server: NindaServer) =
  ## Stop the server
  server.running = false
  if server.serverFd.cint >= 0:
    discard close(server.serverFd)
    server.serverFd = SocketHandle(-1)
