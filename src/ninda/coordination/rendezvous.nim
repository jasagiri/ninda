## Rendezvous coordination for two-party synchronization
##
## A rendezvous is a synchronization point where exactly two processes
## meet and can exchange data. Useful for handoffs and producer-consumer patterns.
##
## Key concepts:
## - Rendezvous Point: Named meeting point for two parties
## - Offer: First party offers data and waits
## - Accept: Second party accepts and provides response data
## - Exchange: Both parties receive each other's data atomically

import std/[asyncdispatch, options, tables, times, strutils]
import ../types
import ../manager

type
  RendezvousId* = distinct string
    ## Unique identifier for a rendezvous

  RendezvousStatus* = enum
    ## Current state of a rendezvous
    rsWaitingForOffer    ## No one has offered yet
    rsWaitingForAccept   ## Offer made, waiting for accept
    rsCompleted          ## Both parties have exchanged
    rsTimedOut           ## Rendezvous timed out
    rsCancelled          ## Rendezvous was cancelled

  RendezvousEntry* = object
    ## Internal representation of a rendezvous
    id*: RendezvousId
    name*: string            ## Human-readable name
    offererId*: string       ## ID of the offering party
    offerData*: Tuple        ## Data offered by first party
    accepterId*: string      ## ID of the accepting party
    acceptData*: Tuple       ## Data provided by acceptor
    createdAt*: int64        ## Unix timestamp (ms) when created
    timeoutMs*: int64        ## Timeout in milliseconds (0 = no timeout)
    status*: RendezvousStatus

  RendezvousResult* = object
    ## Result of a rendezvous operation
    success*: bool           ## True if exchange completed
    partnerId*: string       ## ID of the other party
    receivedData*: Tuple     ## Data received from partner
    timedOut*: bool          ## True if timed out

  RendezvousManager* = ref object
    ## Manages rendezvous points using a tuple space
    space: TupleSpace
    rvCounter: int

  RendezvousError* = object of CatchableError
  RendezvousNotFoundError* = object of RendezvousError
  RendezvousAlreadyAcceptedError* = object of RendezvousError

const
  RendezvousTypeTag* = "rendezvous"
  RendezvousResponseTag* = "rv_response"
  RendezvousDefaultTimeoutMs* = 30_000'i64  ## 30 seconds default timeout

# RendezvousId helpers

proc `==`*(a, b: RendezvousId): bool {.borrow.}
proc `$`*(id: RendezvousId): string = "RV-" & string(id)

# Tuple conversion

proc toTuple*(entry: RendezvousEntry): Tuple =
  ## Convert rendezvous entry to tuple for storage
  toTuple(
    strVal(RendezvousTypeTag),
    strVal(string(entry.id)),
    strVal(entry.name),
    strVal(entry.offererId),
    tupleVal(entry.offerData),
    strVal(entry.accepterId),
    tupleVal(entry.acceptData),
    intVal(entry.createdAt),
    intVal(entry.timeoutMs),
    intVal(entry.status.ord.int64)
  )

proc fromTuple*(t: Tuple): RendezvousEntry =
  ## Convert tuple back to rendezvous entry
  if t.len < 10 or t[0].kind != tvkString or t[0].strVal != RendezvousTypeTag:
    raise newException(RendezvousError, "Invalid rendezvous tuple")

  result = RendezvousEntry(
    id: RendezvousId(t[1].strVal),
    name: t[2].strVal,
    offererId: t[3].strVal,
    offerData: if t[4].kind == tvkTuple: t[4].tupleVal else: @[],
    accepterId: t[5].strVal,
    acceptData: if t[6].kind == tvkTuple: t[6].tupleVal else: @[],
    createdAt: t[7].intVal,
    timeoutMs: t[8].intVal,
    status: RendezvousStatus(t[9].intVal)
  )

proc rvPattern*(name: string = ""): Pattern =
  ## Create a pattern to match rendezvous entries
  if name.len == 0:
    toPattern(
      strVal(RendezvousTypeTag),
      nilValue(),  # any id
      nilValue(),  # any name
      nilValue(),  # any offererId
      nilValue(),  # any offerData
      nilValue(),  # any accepterId
      nilValue(),  # any acceptData
      nilValue(),  # any createdAt
      nilValue(),  # any timeoutMs
      nilValue()   # any status
    )
  else:
    toPattern(
      strVal(RendezvousTypeTag),
      nilValue(),  # any id
      strVal(name),
      nilValue(),  # any offererId
      nilValue(),  # any offerData
      nilValue(),  # any accepterId
      nilValue(),  # any acceptData
      nilValue(),  # any createdAt
      nilValue(),  # any timeoutMs
      nilValue()   # any status
    )

proc waitingPattern*(name: string): Pattern =
  ## Pattern to match rendezvous waiting for accept
  toPattern(
    strVal(RendezvousTypeTag),
    nilValue(),  # any id
    strVal(name),
    nilValue(),  # any offererId
    nilValue(),  # any offerData
    strVal(""),  # no accepter yet
    nilValue(),  # any acceptData
    nilValue(),  # any createdAt
    nilValue(),  # any timeoutMs
    intVal(rsWaitingForAccept.ord.int64)
  )

proc responsePattern*(rvId: RendezvousId): Pattern =
  ## Pattern to match response for a specific rendezvous
  toPattern(
    strVal(RendezvousResponseTag),
    strVal(string(rvId)),
    nilValue()  # any response data
  )

proc nowMs(): int64 =
  ## Current time in milliseconds
  getTime().toUnix() * 1000 + getTime().nanosecond div 1_000_000

# RendezvousManager implementation

proc newRendezvousManager*(space: TupleSpace): RendezvousManager =
  ## Create a new rendezvous manager
  RendezvousManager(
    space: space,
    rvCounter: 0
  )

proc generateId(m: RendezvousManager): RendezvousId =
  ## Generate a unique rendezvous ID
  inc m.rvCounter
  result = RendezvousId($m.rvCounter)

proc offerAsync*(m: RendezvousManager, name: string, myId: string,
                 data: Tuple = @[],
                 timeoutMs: int64 = RendezvousDefaultTimeoutMs): Future[RendezvousResult] {.async.} =
  ## Offer data at a rendezvous point and wait for a partner
  ## Returns when another party accepts or timeout occurs

  let now = nowMs()
  let rvId = m.generateId()

  let entry = RendezvousEntry(
    id: rvId,
    name: name,
    offererId: myId,
    offerData: data,
    accepterId: "",
    acceptData: @[],
    createdAt: now,
    timeoutMs: timeoutMs,
    status: rsWaitingForAccept
  )

  # Write the offer to space
  let expiration = if timeoutMs > 0: now + timeoutMs else: 0'i64
  await m.space.writeAsync(entry.toTuple(), expiration)

  # Wait for acceptance
  let deadline = if timeoutMs > 0: now + timeoutMs else: int64.high

  while nowMs() < deadline:
    # Check if rendezvous was completed
    let checkOpt = m.space.tryRead(rvPattern(name))
    if checkOpt.isSome:
      let checkEntry = fromTuple(checkOpt.get())
      if checkEntry.id == rvId:
        if checkEntry.status == rsCompleted:
          return RendezvousResult(
            success: true,
            partnerId: checkEntry.accepterId,
            receivedData: checkEntry.acceptData,
            timedOut: false
          )
        elif checkEntry.status in {rsTimedOut, rsCancelled}:
          return RendezvousResult(
            success: false,
            partnerId: "",
            receivedData: @[],
            timedOut: checkEntry.status == rsTimedOut
          )

    await sleepAsync(50)  # Poll every 50ms

  # Timeout - try to mark as timed out
  let finalOpt = m.space.tryTake(rvPattern(name))
  if finalOpt.isSome:
    var finalEntry = fromTuple(finalOpt.get())
    if finalEntry.id == rvId and finalEntry.status == rsWaitingForAccept:
      finalEntry.status = rsTimedOut
      await m.space.writeAsync(finalEntry.toTuple(), 0)

  return RendezvousResult(
    success: false,
    partnerId: "",
    receivedData: @[],
    timedOut: true
  )

proc offer*(m: RendezvousManager, name: string, myId: string,
            data: Tuple = @[],
            timeoutMs: int64 = RendezvousDefaultTimeoutMs): RendezvousResult =
  ## Sync version of offerAsync
  waitFor m.offerAsync(name, myId, data, timeoutMs)

proc acceptAsync*(m: RendezvousManager, name: string, myId: string,
                  responseData: Tuple = @[],
                  timeoutMs: int64 = RendezvousDefaultTimeoutMs): Future[RendezvousResult] {.async.} =
  ## Accept a waiting offer at a rendezvous point
  ## Returns the offerer's data, or waits if no offer exists yet

  let deadline = nowMs() + timeoutMs

  while nowMs() < deadline:
    # Try to take a waiting offer
    let offerOpt = m.space.tryTake(waitingPattern(name))
    if offerOpt.isSome:
      var entry = fromTuple(offerOpt.get())

      # Mark as completed with our response
      entry.accepterId = myId
      entry.acceptData = responseData
      entry.status = rsCompleted

      # Write back completed rendezvous
      await m.space.writeAsync(entry.toTuple(), 0)

      return RendezvousResult(
        success: true,
        partnerId: entry.offererId,
        receivedData: entry.offerData,
        timedOut: false
      )

    await sleepAsync(50)  # Poll every 50ms

  return RendezvousResult(
    success: false,
    partnerId: "",
    receivedData: @[],
    timedOut: true
  )

proc accept*(m: RendezvousManager, name: string, myId: string,
             responseData: Tuple = @[],
             timeoutMs: int64 = RendezvousDefaultTimeoutMs): RendezvousResult =
  ## Sync version of acceptAsync
  waitFor m.acceptAsync(name, myId, responseData, timeoutMs)

proc exchangeAsync*(m: RendezvousManager, name: string, myId: string,
                    myData: Tuple = @[],
                    timeoutMs: int64 = RendezvousDefaultTimeoutMs): Future[RendezvousResult] {.async.} =
  ## Generic exchange - tries to accept first, then offers
  ## This allows any two parties to meet regardless of arrival order

  let halfTimeout = timeoutMs div 2

  # First try to accept (in case someone is already waiting)
  let acceptOpt = m.space.tryTake(waitingPattern(name))
  if acceptOpt.isSome:
    var entry = fromTuple(acceptOpt.get())
    entry.accepterId = myId
    entry.acceptData = myData
    entry.status = rsCompleted
    await m.space.writeAsync(entry.toTuple(), 0)

    return RendezvousResult(
      success: true,
      partnerId: entry.offererId,
      receivedData: entry.offerData,
      timedOut: false
    )

  # No one waiting, make an offer
  return await m.offerAsync(name, myId, myData, timeoutMs)

proc exchange*(m: RendezvousManager, name: string, myId: string,
               myData: Tuple = @[],
               timeoutMs: int64 = RendezvousDefaultTimeoutMs): RendezvousResult =
  ## Sync version of exchangeAsync
  waitFor m.exchangeAsync(name, myId, myData, timeoutMs)

proc cancelAsync*(m: RendezvousManager, name: string): Future[bool] {.async.} =
  ## Cancel a pending rendezvous
  let rvOpt = m.space.tryTake(rvPattern(name))
  if rvOpt.isNone:
    return false

  var entry = fromTuple(rvOpt.get())
  entry.status = rsCancelled
  await m.space.writeAsync(entry.toTuple(), 0)
  return true

proc cancel*(m: RendezvousManager, name: string): bool =
  ## Sync version of cancelAsync
  waitFor m.cancelAsync(name)

proc getRendezvousAsync*(m: RendezvousManager, name: string): Future[Option[RendezvousEntry]] {.async.} =
  ## Get the current state of a rendezvous point
  let existing = m.space.tryRead(rvPattern(name))
  if existing.isNone:
    return none(RendezvousEntry)
  return some(fromTuple(existing.get()))

proc getRendezvous*(m: RendezvousManager, name: string): Option[RendezvousEntry] =
  ## Sync version of getRendezvousAsync
  waitFor m.getRendezvousAsync(name)

proc getPendingRendezvousAsync*(m: RendezvousManager): Future[seq[RendezvousEntry]] {.async.} =
  ## Get all pending (waiting for accept) rendezvous points
  let pattern = toPattern(
    strVal(RendezvousTypeTag),
    nilValue(),
    nilValue(),
    nilValue(),
    nilValue(),
    strVal(""),
    nilValue(),
    nilValue(),
    nilValue(),
    intVal(rsWaitingForAccept.ord.int64)
  )
  let tuples = m.space.readAll(pattern)
  result = @[]
  for t in tuples:
    result.add(fromTuple(t))

proc getPendingRendezvous*(m: RendezvousManager): seq[RendezvousEntry] =
  ## Sync version of getPendingRendezvousAsync
  waitFor m.getPendingRendezvousAsync()
