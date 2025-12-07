## Structured logging for Ninda
##
## Provides consistent logging across all Ninda components with support for:
## - Log levels (DEBUG, INFO, WARN, ERROR)
## - Structured output (JSON or human-readable)
## - Timing measurements
## - Context propagation

import std/[times, json, strformat]

type
  LogLevel* = enum
    lvlDebug = "DEBUG"
    lvlInfo = "INFO"
    lvlWarn = "WARN"
    lvlError = "ERROR"

  Logger* = ref object
    name*: string
    minLevel*: LogLevel
    useJson*: bool

  TimingContext* = object
    name: string
    startTime: Time
    logger: Logger

var globalMinLevel* = lvlInfo
var globalUseJson* = false

proc newLogger*(name: string, minLevel = lvlInfo, useJson = false): Logger =
  ## Create a new logger with the given name
  Logger(name: name, minLevel: minLevel, useJson: useJson)

proc shouldLog(logger: Logger, level: LogLevel): bool =
  level >= logger.minLevel and level >= globalMinLevel

proc formatMessage(logger: Logger, level: LogLevel, msg: string,
                   fields: varargs[(string, string)]): string =
  let timestamp = now().format("yyyy-MM-dd'T'HH:mm:ss'.'fffzzz")

  if logger.useJson or globalUseJson:
    var obj = %*{
      "timestamp": timestamp,
      "level": $level,
      "logger": logger.name,
      "message": msg
    }
    for (key, value) in fields:
      obj[key] = %value
    return $obj
  else:
    var extra = ""
    for (key, value) in fields:
      extra.add fmt" {key}={value}"
    return fmt"[{timestamp}] [{level}] [{logger.name}] {msg}{extra}"

proc log*(logger: Logger, level: LogLevel, msg: string,
          fields: varargs[(string, string)]) =
  ## Log a message at the specified level
  if logger.shouldLog(level):
    let formatted = logger.formatMessage(level, msg, fields)
    if level == lvlError:
      stderr.writeLine(formatted)
    else:
      echo formatted

proc debug*(logger: Logger, msg: string, fields: varargs[(string, string)]) =
  ## Log a debug message
  logger.log(lvlDebug, msg, fields)

proc info*(logger: Logger, msg: string, fields: varargs[(string, string)]) =
  ## Log an info message
  logger.log(lvlInfo, msg, fields)

proc warn*(logger: Logger, msg: string, fields: varargs[(string, string)]) =
  ## Log a warning message
  logger.log(lvlWarn, msg, fields)

proc error*(logger: Logger, msg: string, fields: varargs[(string, string)]) =
  ## Log an error message
  logger.log(lvlError, msg, fields)

proc startTiming*(logger: Logger, name: string): TimingContext =
  ## Start a timing measurement
  result = TimingContext(name: name, startTime: getTime(), logger: logger)

proc finish*(ctx: TimingContext) =
  ## Finish timing and log the duration
  let duration = getTime() - ctx.startTime
  let ms = duration.inMilliseconds
  ctx.logger.debug(fmt"Timing: {ctx.name}", ("duration_ms", $ms))
