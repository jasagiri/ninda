## Error types for Ninda tuple space
##
## Provides typed exceptions for all Ninda error conditions.

type
  NindaError* = object of CatchableError
    ## Base exception for all Ninda errors

  TimeoutError* = object of NindaError
    ## Raised when an operation times out waiting for a match

  BackpressureError* = object of NindaError
    ## Raised when channel backpressure is applied (bpsError strategy)

  ConnectionError* = object of NindaError
    ## Raised when network connection fails

  PersistenceError* = object of NindaError
    ## Raised when persistence backend fails

  InvalidPatternError* = object of NindaError
    ## Raised when pattern format is invalid

  ChannelClosedError* = object of NindaError
    ## Raised when attempting to use a closed channel

  SupervisorEscalation* = object of NindaError
    ## Raised when supervisor restart limit is exceeded

proc newTimeoutError*(msg: string = "Operation timed out"): ref TimeoutError =
  result = newException(TimeoutError, msg)

proc newBackpressureError*(msg: string = "Channel full"): ref BackpressureError =
  result = newException(BackpressureError, msg)

proc newConnectionError*(msg: string): ref ConnectionError =
  result = newException(ConnectionError, msg)

proc newPersistenceError*(msg: string): ref PersistenceError =
  result = newException(PersistenceError, msg)

proc newInvalidPatternError*(msg: string): ref InvalidPatternError =
  result = newException(InvalidPatternError, msg)

proc newChannelClosedError*(msg: string = "Channel is closed"): ref ChannelClosedError =
  result = newException(ChannelClosedError, msg)

proc newSupervisorEscalation*(msg: string): ref SupervisorEscalation =
  result = newException(SupervisorEscalation, msg)
