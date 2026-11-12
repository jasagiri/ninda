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
##   # Read with pattern matching (`nilValue()` matches anything)
##   let result = space.read(toPattern(toValue("task"), nilValue(), nilValue()))
##   ```
##
## The errors are those of `ninda/errors`, so `except PersistenceError` here
## catches what the library raises. This module used to declare its own copies
## of them, which nothing raised.

import ninda/[types, matching, manager, events, errors]

export types, matching, manager, events, errors
