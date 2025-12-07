## Ninda - Tuple Space Library for Nim
##
## A distributed coordination library implementing Linda-style tuple spaces
## with actor-based concurrency, type-safe APIs, and production-ready features.
##
## Basic usage:
##   ```nim
##   import ninda
##
##   let manager = newSpaceManager()
##   let space = manager.space()
##
##   # Write a tuple
##   space.write(toTuple(toValue("task"), toValue(1'i64), toValue("pending")))
##
##   # Read with pattern matching
##   let result = space.read(toPattern(toValue("task"), nil(), nil()))
##   ```

# Re-export core modules (to be implemented)
# import ninda/tuple
# import ninda/matching
# import ninda/space
# import ninda/manager
# import ninda/events
# import ninda/errors

# Placeholder exports - will be replaced as modules are implemented
type
  NindaError* = object of CatchableError
    ## Base exception for all Ninda errors

  TimeoutError* = object of NindaError
    ## Raised when an operation times out

  BackpressureError* = object of NindaError
    ## Raised when channel backpressure is applied (bpsError strategy)

  ConnectionError* = object of NindaError
    ## Raised when network connection fails

  PersistenceError* = object of NindaError
    ## Raised when persistence backend fails

  InvalidPatternError* = object of NindaError
    ## Raised when pattern format is invalid
