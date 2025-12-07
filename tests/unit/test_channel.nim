## Unit tests for BoundedChannel with backpressure
## T008: Test channel operations and backpressure strategies

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/actor/channel

suite "BoundedChannel - Basic Operations":
  test "create channel with capacity":
    let ch = newBoundedChannel[int](maxSize = 10)
    check ch.maxSize == 10
    check ch.len == 0
    check ch.isEmpty

  test "send and receive single message":
    let ch = newBoundedChannel[int](maxSize = 10)

    proc testSendRecv() {.async.} =
      await ch.send(42)
      let result = await ch.recv()
      check result == 42

    waitFor testSendRecv()

  test "send multiple messages":
    let ch = newBoundedChannel[int](maxSize = 10)

    proc testMultiple() {.async.} =
      await ch.send(1)
      await ch.send(2)
      await ch.send(3)

      check ch.len == 3
      check (await ch.recv()) == 1
      check (await ch.recv()) == 2
      check (await ch.recv()) == 3
      check ch.len == 0

    waitFor testMultiple()

  test "tryRecv returns none when empty":
    let ch = newBoundedChannel[int](maxSize = 10)
    check ch.tryRecv().isNone

  test "tryRecv returns value when available":
    let ch = newBoundedChannel[int](maxSize = 10)

    proc testTryRecv() {.async.} =
      await ch.send(42)
      let result = ch.tryRecv()
      check result.isSome
      check result.get() == 42

    waitFor testTryRecv()

  test "trySend succeeds when space available":
    let ch = newBoundedChannel[int](maxSize = 10)
    let result = ch.trySend(42)
    check result.isOk
    check ch.len == 1

suite "BoundedChannel - Backpressure Block Strategy":
  test "send blocks when channel full":
    let ch = newBoundedChannel[int](maxSize = 2, strategy = bpsBlock)

    proc testBlock() {.async.} =
      await ch.send(1)
      await ch.send(2)
      # Channel is now full
      check ch.len == 2

      # Start a blocked send
      var sendCompleted = false
      let sendFut = ch.send(3)
      sendFut.addCallback(proc(f: Future[void]) = sendCompleted = true)

      # Should not complete immediately
      await sleepAsync(10)
      check not sendCompleted

      # Receive one to make room
      let _ = await ch.recv()
      await sleepAsync(10)

      # Now send should complete
      check sendCompleted

    waitFor testBlock()

suite "BoundedChannel - Backpressure DropOldest Strategy":
  test "drops oldest when full":
    let ch = newBoundedChannel[int](maxSize = 2, strategy = bpsDropOldest)

    proc testDrop() {.async.} =
      await ch.send(1)
      await ch.send(2)
      await ch.send(3)  # Should drop 1

      check ch.len == 2
      check (await ch.recv()) == 2  # 1 was dropped
      check (await ch.recv()) == 3

    waitFor testDrop()

suite "BoundedChannel - Backpressure Error Strategy":
  test "returns error when full":
    let ch = newBoundedChannel[int](maxSize = 2, strategy = bpsError)

    proc testError() {.async.} =
      await ch.send(1)
      await ch.send(2)

      let result = ch.trySend(3)
      check not result.isOk
      check ch.len == 2

    waitFor testError()

suite "BoundedChannel - Metrics":
  test "tracks enqueue count":
    let ch = newBoundedChannel[int](maxSize = 10)

    proc testMetrics() {.async.} =
      await ch.send(1)
      await ch.send(2)
      await ch.send(3)

      let metrics = ch.metrics
      check metrics.messagesEnqueued == 3

    waitFor testMetrics()

  test "tracks dequeue count":
    let ch = newBoundedChannel[int](maxSize = 10)

    proc testDequeueMetrics() {.async.} =
      await ch.send(1)
      await ch.send(2)
      discard await ch.recv()
      discard await ch.recv()

      let metrics = ch.metrics
      check metrics.messagesDequeued == 2

    waitFor testDequeueMetrics()

  test "tracks backpressure events":
    let ch = newBoundedChannel[int](maxSize = 2, strategy = bpsDropOldest)

    proc testBackpressureMetrics() {.async.} =
      await ch.send(1)
      await ch.send(2)
      await ch.send(3)  # triggers backpressure

      let metrics = ch.metrics
      check metrics.backpressureEvents == 1

    waitFor testBackpressureMetrics()

  test "tracks current size":
    let ch = newBoundedChannel[int](maxSize = 10)

    proc testSizeMetrics() {.async.} =
      await ch.send(1)
      await ch.send(2)
      check ch.metrics.currentSize == 2

      discard await ch.recv()
      check ch.metrics.currentSize == 1

    waitFor testSizeMetrics()

suite "BoundedChannel - Close":
  test "close prevents new sends":
    let ch = newBoundedChannel[int](maxSize = 10)
    ch.close()

    let result = ch.trySend(42)
    check not result.isOk

  test "close allows draining existing messages":
    let ch = newBoundedChannel[int](maxSize = 10)

    proc testCloseDrain() {.async.} =
      await ch.send(1)
      await ch.send(2)
      ch.close()

      check (await ch.recv()) == 1
      check (await ch.recv()) == 2

    waitFor testCloseDrain()
