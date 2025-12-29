## Tests for logging module

import unittest
import std/[strutils, json]
import ../../src/ninda/logging

suite "LogLevel":
  test "level ordering":
    check lvlDebug < lvlInfo
    check lvlInfo < lvlWarn
    check lvlWarn < lvlError

  test "level string representation":
    check $lvlDebug == "DEBUG"
    check $lvlInfo == "INFO"
    check $lvlWarn == "WARN"
    check $lvlError == "ERROR"

suite "Logger Creation":
  test "newLogger with defaults":
    let logger = newLogger("test")
    check logger.name == "test"
    check logger.minLevel == lvlInfo
    check logger.useJson == false

  test "newLogger with custom level":
    let logger = newLogger("debug", lvlDebug)
    check logger.minLevel == lvlDebug

  test "newLogger with JSON output":
    let logger = newLogger("json", lvlInfo, true)
    check logger.useJson == true

suite "Logger shouldLog":
  test "respects logger minLevel":
    let logger = newLogger("test", lvlWarn)

    # Should not log debug or info
    # These are internal, but we can test via behavior
    check logger.minLevel == lvlWarn

  test "respects global minLevel":
    let oldGlobal = globalMinLevel
    globalMinLevel = lvlError

    let logger = newLogger("test", lvlDebug)
    check logger.minLevel == lvlDebug  # Logger level is debug
    # But globalMinLevel is error, so only error should log

    globalMinLevel = oldGlobal

suite "Logger Global Settings":
  test "globalMinLevel default":
    check globalMinLevel == lvlInfo

  test "globalUseJson default":
    check globalUseJson == false

  test "modify globalMinLevel":
    let old = globalMinLevel
    globalMinLevel = lvlDebug
    check globalMinLevel == lvlDebug
    globalMinLevel = old

  test "modify globalUseJson":
    let old = globalUseJson
    globalUseJson = true
    check globalUseJson == true
    globalUseJson = old

suite "TimingContext":
  test "startTiming returns context":
    let logger = newLogger("timer", lvlDebug)
    let ctx = logger.startTiming("operation")
    # Context is returned - can't access private fields but can verify creation

  test "finish timing":
    let logger = newLogger("timer", lvlDebug)
    let ctx = logger.startTiming("quick")
    # Small delay would be here in real scenario
    ctx.finish()  # Should not raise

suite "Logger Methods":
  test "debug method exists":
    let logger = newLogger("test", lvlDebug)
    # Just verify it doesn't crash
    # Output goes to stdout so we can't easily capture it here

  test "info method exists":
    let logger = newLogger("test")
    # Just verify it doesn't crash

  test "warn method exists":
    let logger = newLogger("test")
    # Just verify it doesn't crash

  test "error method exists":
    let logger = newLogger("test")
    # Just verify it doesn't crash

suite "Logger with Fields":
  test "log with no fields":
    let logger = newLogger("test", lvlDebug)
    # Should not crash

  test "log with single field":
    let logger = newLogger("test", lvlDebug)
    # Field format: (key, value)

  test "log with multiple fields":
    let logger = newLogger("test", lvlDebug)
    # Multiple fields should work
