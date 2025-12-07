## Pattern matching algorithm for Ninda tuple space
##
## Implements pattern matching with exact values and wildcards.
## Wildcards (tvkNil) match any value at that position.

import ./types

proc matchValue*(pattern: TupleValue, value: TupleValue): bool =
  ## Check if a single pattern value matches a tuple value
  ## Returns true if pattern is wildcard (nil) or values are equal

  # Wildcard matches anything
  if pattern.kind == tvkNil:
    return true

  # Different types don't match
  if pattern.kind != value.kind:
    return false

  # Same type - check equality
  case pattern.kind
  of tvkNil:
    return true  # Already handled above
  of tvkInt:
    return pattern.intVal == value.intVal
  of tvkFloat:
    return pattern.floatVal == value.floatVal
  of tvkString:
    return pattern.strVal == value.strVal
  of tvkBool:
    return pattern.boolVal == value.boolVal
  of tvkTuple:
    # Nested tuple matching
    if pattern.tupleVal.len != value.tupleVal.len:
      return false
    for i in 0..<pattern.tupleVal.len:
      if not matchValue(pattern.tupleVal[i], value.tupleVal[i]):
        return false
    return true

proc matches*(pattern: Pattern, t: Tuple): bool =
  ## Check if a pattern matches a tuple
  ##
  ## Matching rules:
  ## 1. Pattern length must equal tuple length
  ## 2. For each position i:
  ##    - If pattern[i].kind == tvkNil: matches any value (wildcard)
  ##    - Otherwise: pattern[i] must equal tuple[i]
  ##
  ## Examples:
  ##   matches(["task", nil, nil], ["task", 1, "pending"]) == true
  ##   matches(["task", 1], ["task", 2]) == false
  ##   matches(["task"], ["task", 1]) == false  # length mismatch

  # Length must match
  if pattern.len != t.len:
    return false

  # Empty pattern matches empty tuple
  if pattern.len == 0:
    return true

  # Check each position
  for i in 0..<pattern.len:
    if not matchValue(pattern[i], t[i]):
      return false

  return true

proc hasFirstFieldWildcard*(pattern: Pattern): bool =
  ## Check if pattern has a wildcard in the first position
  ## Used to determine if first-field indexing can be used
  if pattern.len == 0:
    return true  # Empty pattern treated as wildcard
  return pattern[0].kind == tvkNil

proc getFirstField*(t: Tuple): TupleValue =
  ## Get the first field of a tuple for indexing
  ## Returns nilValue if tuple is empty
  if t.len == 0:
    return nilValue()
  return t[0]

proc getPatternFirstField*(pattern: Pattern): TupleValue =
  ## Get the first field of a pattern for index lookup
  ## Returns nilValue if pattern is empty or has wildcard first
  if pattern.len == 0 or pattern[0].kind == tvkNil:
    return nilValue()
  return pattern[0]
