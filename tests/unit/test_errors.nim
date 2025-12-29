## Tests for errors module

import unittest
import ../../src/ninda/errors

suite "NindaError":
  test "newTimeoutError":
    let e = newTimeoutError()
    check e.msg == "Operation timed out"

  test "newTimeoutError with message":
    let e = newTimeoutError("Custom timeout")
    check e.msg == "Custom timeout"

  test "newBackpressureError":
    let e = newBackpressureError()
    check e.msg == "Channel full"

  test "newBackpressureError with message":
    let e = newBackpressureError("Queue overflow")
    check e.msg == "Queue overflow"

  test "newConnectionError":
    let e = newConnectionError("Connection refused")
    check e.msg == "Connection refused"

  test "newPersistenceError":
    let e = newPersistenceError("Disk full")
    check e.msg == "Disk full"

  test "newInvalidPatternError":
    let e = newInvalidPatternError("Invalid wildcard")
    check e.msg == "Invalid wildcard"

  test "newChannelClosedError":
    let e = newChannelClosedError()
    check e.msg == "Channel is closed"

  test "newChannelClosedError with message":
    let e = newChannelClosedError("Already terminated")
    check e.msg == "Already terminated"

  test "newSupervisorEscalation":
    let e = newSupervisorEscalation("Max restarts exceeded")
    check e.msg == "Max restarts exceeded"

suite "Error Hierarchy":
  test "TimeoutError is NindaError":
    let e = newTimeoutError()
    check e of TimeoutError
    check e of NindaError

  test "BackpressureError is NindaError":
    let e = newBackpressureError()
    check e of BackpressureError
    check e of NindaError

  test "ConnectionError is NindaError":
    let e = newConnectionError("test")
    check e of ConnectionError
    check e of NindaError

  test "PersistenceError is NindaError":
    let e = newPersistenceError("test")
    check e of PersistenceError
    check e of NindaError

  test "InvalidPatternError is NindaError":
    let e = newInvalidPatternError("test")
    check e of InvalidPatternError
    check e of NindaError

  test "ChannelClosedError is NindaError":
    let e = newChannelClosedError()
    check e of ChannelClosedError
    check e of NindaError

  test "SupervisorEscalation is NindaError":
    let e = newSupervisorEscalation("test")
    check e of SupervisorEscalation
    check e of NindaError
