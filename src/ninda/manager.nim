## SpaceManager - Manages multiple named tuple spaces
##
## Routes operations to appropriate TupleSpaceActors.
## Creates new spaces on demand.

import std/[asyncdispatch, tables, options]
import ./actor/channel
import ./actor/messages
import ./actor/space
import ./types
import ./errors

type
  SpaceManagerConfig* = object
    ## Configuration for SpaceManager
    channelSize*: int
    # TODO: Add persistence, supervision config

  SpaceManager* = ref object
    ## Manages multiple named tuple spaces
    config: SpaceManagerConfig
    spaces: Table[string, BoundedChannel[SpaceMessage]]
    defaultSpace: BoundedChannel[SpaceMessage]

proc defaultConfig*(): SpaceManagerConfig =
  ## Default configuration
  SpaceManagerConfig(
    channelSize: 10000
  )

proc newSpaceManager*(config: SpaceManagerConfig = defaultConfig()): SpaceManager =
  ## Create a new SpaceManager
  result = SpaceManager(
    config: config,
    spaces: initTable[string, BoundedChannel[SpaceMessage]]()
  )

  # Create default space
  result.defaultSpace = newBoundedChannel[SpaceMessage](config.channelSize)
  asyncCheck runTupleSpaceActor(result.defaultSpace, "")

proc getOrCreateSpace(manager: SpaceManager, name: string): BoundedChannel[SpaceMessage] =
  ## Get or create a named space
  if name == "":
    return manager.defaultSpace

  if name notin manager.spaces:
    let mailbox = newBoundedChannel[SpaceMessage](manager.config.channelSize)
    asyncCheck runTupleSpaceActor(mailbox, name)
    manager.spaces[name] = mailbox

  return manager.spaces[name]

proc spaceNames*(manager: SpaceManager): seq[string] =
  ## Get all named space names (excluding default)
  result = @[]
  for name in manager.spaces.keys:
    result.add(name)


# TupleSpace - User-facing handle to a tuple space

type
  TupleSpace* = ref object
    ## User-facing handle to a tuple space
    mailbox: BoundedChannel[SpaceMessage]
    name: string

proc space*(manager: SpaceManager, name: string = ""): TupleSpace =
  ## Get a TupleSpace handle for the named space
  TupleSpace(
    mailbox: manager.getOrCreateSpace(name),
    name: name
  )

proc name*(ts: TupleSpace): string =
  ## Get the space name
  ts.name

# Async operations

proc writeAsync*(ts: TupleSpace, tup: Tuple, expiration: int64 = 0): Future[void] {.async.} =
  ## Write a tuple to the space asynchronously
  let (msg, reply) = newWriteMessage(tup, expiration)
  await ts.mailbox.send(msg)
  discard await reply.recv()

proc readAsync*(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Future[Tuple] {.async.} =
  ## Read a matching tuple (non-destructive, blocking)
  let (msg, reply) = newReadMessage(pattern, timeout)
  await ts.mailbox.send(msg)
  let result = await reply.recv()
  if result.isNone:
    raise newException(TimeoutError, "Read timed out")
  return result.get()

proc takeAsync*(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Future[Tuple] {.async.} =
  ## Take a matching tuple (destructive, blocking)
  let (msg, reply) = newTakeMessage(pattern, timeout)
  await ts.mailbox.send(msg)
  let result = await reply.recv()
  if result.isNone:
    raise newException(TimeoutError, "Take timed out")
  return result.get()

# Non-blocking async operations

proc tryReadAsync*(ts: TupleSpace, pattern: Pattern): Future[Option[Tuple]] {.async.} =
  ## Non-blocking read - returns immediately (async)
  let (msg, reply) = newTryReadMessage(pattern)
  await ts.mailbox.send(msg)
  return await reply.recv()

proc tryTakeAsync*(ts: TupleSpace, pattern: Pattern): Future[Option[Tuple]] {.async.} =
  ## Non-blocking take - returns immediately (async)
  let (msg, reply) = newTryTakeMessage(pattern)
  await ts.mailbox.send(msg)
  return await reply.recv()

proc readAllAsync*(ts: TupleSpace, pattern: Pattern): Future[seq[Tuple]] {.async.} =
  ## Read all matching tuples (async)
  let (msg, reply) = newReadAllMessage(pattern)
  await ts.mailbox.send(msg)
  return await reply.recv()

# Non-blocking sync operations

proc tryRead*(ts: TupleSpace, pattern: Pattern): Option[Tuple] =
  ## Non-blocking read - returns immediately
  var resultOpt: Option[Tuple]

  proc doTryRead() {.async.} =
    let (msg, reply) = newTryReadMessage(pattern)
    await ts.mailbox.send(msg)
    resultOpt = await reply.recv()

  waitFor doTryRead()
  return resultOpt

proc tryTake*(ts: TupleSpace, pattern: Pattern): Option[Tuple] =
  ## Non-blocking take - returns immediately
  var resultOpt: Option[Tuple]

  proc doTryTake() {.async.} =
    let (msg, reply) = newTryTakeMessage(pattern)
    await ts.mailbox.send(msg)
    resultOpt = await reply.recv()

  waitFor doTryTake()
  return resultOpt

proc readAll*(ts: TupleSpace, pattern: Pattern): seq[Tuple] =
  ## Read all matching tuples (non-destructive)
  var results: seq[Tuple]

  proc doReadAll() {.async.} =
    let (msg, reply) = newReadAllMessage(pattern)
    await ts.mailbox.send(msg)
    results = await reply.recv()

  waitFor doReadAll()
  return results

# Sync wrappers for async operations

proc write*(ts: TupleSpace, tup: Tuple, expiration: int64 = 0) =
  ## Write a tuple to the space (sync wrapper)
  waitFor ts.writeAsync(tup, expiration)

proc read*(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Tuple =
  ## Read a matching tuple (sync wrapper)
  waitFor ts.readAsync(pattern, timeout)

proc take*(ts: TupleSpace, pattern: Pattern, timeout: int64 = -1): Tuple =
  ## Take a matching tuple (sync wrapper)
  waitFor ts.takeAsync(pattern, timeout)
