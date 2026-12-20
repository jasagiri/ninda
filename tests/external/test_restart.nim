## What a tuple space holds after its manager is closed and opened again on the same log.
## Only the public entry is used, so these tests change only when that promise does.

import std/[options, os, random, sequtils, unittest]
import ../../src/ninda

proc freshLog(name: string): string =
  result = getTempDir() / ("ninda_restart_" & name & "_" & $getCurrentProcessId() & ".wal")
  for f in [result, result & ".compact", result & ".corrupt", result & ".recover"]: removeFile(f)

proc cleanUp(log: string) =
  for f in [log, log & ".compact", log & ".corrupt", log & ".recover"]: removeFile(f)

proc one(v: int): Tuple = toTuple(intVal(v))
let anyOne = toPattern(nilValue())

proc held(m: SpaceManager, space: string): seq[int] =
  m.space(space).readAll(anyOne).mapIt(it[0].intVal.int)

# SPEC: specs/001-tuple-space US10 scenario 2 (all acknowledged writes are recovered), FR-022
suite "Restart restores what each space held":
  test "Given tuples in two named spaces When the manager restarts Then each space holds its own":
    let log = freshLog("named")
    let a = newSpaceManager(log)
    a.space("red").write(one(1))
    a.space("blue").write(one(2))
    a.space().write(one(3))
    a.shutdown()
    let b = newSpaceManager(log)
    check b.held("red") == @[1]
    check b.held("blue") == @[2]
    check b.held("") == @[3]
    b.shutdown()
    cleanUp(log)

  test "Given equal tuples in two spaces When one is taken and the manager restarts Then the other stays":
    let log = freshLog("equal")
    let a = newSpaceManager(log)
    a.space("red").write(one(7))
    a.space("blue").write(one(7))
    discard a.space("red").take(anyOne)
    a.shutdown()
    let b = newSpaceManager(log)
    check b.held("red").len == 0
    check b.held("blue") == @[7]
    b.shutdown()
    cleanUp(log)

  test "Given the same tuple three times When one is taken and the manager restarts Then two remain":
    let log = freshLog("duplicates")
    let a = newSpaceManager(log)
    for i in 1 .. 3: a.space("jobs").write(one(5))
    discard a.space("jobs").take(anyOne)
    a.shutdown()
    let b = newSpaceManager(log)
    check b.held("jobs") == @[5, 5]
    b.shutdown()
    cleanUp(log)

  test "Given a tuple taken without blocking When the manager restarts Then it does not come back":
    let log = freshLog("trytake")
    let a = newSpaceManager(log)
    a.space("jobs").write(one(1))
    check a.space("jobs").tryTake(anyOne).isSome
    a.shutdown()
    let b = newSpaceManager(log)
    check b.held("jobs").len == 0
    b.shutdown()
    cleanUp(log)

  test "Given any writes and takes in three spaces When restarted or compacted Then contents and order are the same":
    var rng = initRand(20261220)
    for round in 1 .. 30:
      let log = freshLog("model")
      let names = ["", "red", "blue"]
      var m = newSpaceManager(log)
      for step in 1 .. 40:
        let s = m.space(names[rng.rand(2)])
        case rng.rand(9)
        of 0 .. 4: s.write(one(rng.rand(4)))       # few values, so equal tuples are common
        of 5: discard s.writeAll(@[one(rng.rand(4)), one(rng.rand(4))])
        of 6, 7: discard s.tryTake(one(rng.rand(4)))
        of 8: discard s.takeAll(one(rng.rand(4)), limit = 2)
        else: m.compact()
      let before = names.mapIt(m.held(it))
      m.shutdown()
      m = newSpaceManager(log)
      check names.mapIt(m.held(it)) == before
      m.compact()
      m.shutdown()
      m = newSpaceManager(log)
      check names.mapIt(m.held(it)) == before
      m.shutdown()
      cleanUp(log)

# SPEC: specs/001-tuple-space US10 scenario 2 (all acknowledged writes are recovered), FR-022
suite "Restart after a crash":
  test "Given a log cut at any byte When opened, written to and restarted Then whole records and the new tuple are held":
    let log = freshLog("cut")
    let a = newSpaceManager(log)
    for i in 1 .. 3: a.space("jobs").write(one(i))
    a.shutdown()
    let whole = readFile(log)
    let record = whole.len div 3                    # the three records are of one length
    for cut in 0 .. whole.len:
      cleanUp(log)
      writeFile(log, whole[0 ..< cut])
      let b = newSpaceManager(log)
      b.space("jobs").write(one(100))
      b.shutdown()
      let c = newSpaceManager(log)
      check c.held("jobs") == toSeq(1 .. cut div record) & @[100]
      c.shutdown()
      # what could not be read is kept beside the log, not thrown away
      let rest = whole[cut - cut mod record ..< cut]
      check (if fileExists(log & ".corrupt"): readFile(log & ".corrupt") else: "") == rest
    cleanUp(log)

  test "Given a .compact file left by a crash When compacting again Then its tuples do not come back":
    let log = freshLog("leftover")
    let a = newSpaceManager(log)
    a.space("jobs").write(one(1))
    a.flush()
    copyFile(log, log & ".compact")
    a.compact()
    a.shutdown()
    let b = newSpaceManager(log)
    check b.held("jobs") == @[1]
    b.shutdown()
    cleanUp(log)

# SPEC: specs/001-tuple-space US10 scenario 2 (all acknowledged writes are recovered), FR-022
suite "Logs of ninda 0.1.0 without space names":
  test "Given such a log When opened Then its tuples are in the default space, as before":
    # seqNum 1, walWrite, a payload of one integer 42, CRC-32
    const old = "\x01\0\0\0\0\0\0\0" & "\0" & "\x0D\0\0\0" &
                "\x01\0\0\0" & "\x01" & "\x2A\0\0\0\0\0\0\0" &
                "\xEF\x08\x14\xF8"
    let log = freshLog("old")
    writeFile(log, old)
    let a = newSpaceManager(log)
    check a.held("") == @[42]
    a.space("red").write(one(1))
    discard a.space().take(anyOne)
    a.shutdown()
    let b = newSpaceManager(log)
    check b.held("").len == 0
    check b.held("red") == @[1]
    b.shutdown()
    cleanUp(log)
