## Tuple and Pattern types for Ninda tuple space
##
## Implements heterogeneous tuple values using Nim's object variants.
## Patterns use the same structure with tvkNil representing wildcards.

import std/hashes

type
  TupleValueKind* = enum
    ## Discriminator for tuple value types
    tvkNil      ## Wildcard for pattern matching
    tvkInt      ## 64-bit integer
    tvkFloat    ## 64-bit float
    tvkString   ## UTF-8 string
    tvkBool     ## Boolean
    tvkTuple    ## Nested tuple (recursive)

  TupleValue* = object
    ## A single element within a tuple
    case kind*: TupleValueKind
    of tvkNil:
      discard
    of tvkInt:
      intVal*: int64
    of tvkFloat:
      floatVal*: float64
    of tvkString:
      strVal*: string
    of tvkBool:
      boolVal*: bool
    of tvkTuple:
      tupleVal*: seq[TupleValue]

  Tuple* = seq[TupleValue]
    ## An ordered sequence of tuple values

  Pattern* = seq[TupleValue]
    ## A pattern for matching tuples (tvkNil = wildcard)

  TupleEntry* = object
    ## Internal representation of stored tuple with metadata
    id*: uint64
    data*: Tuple
    createdAt*: int64  # Unix timestamp in milliseconds
    expiresAt*: int64  # 0 = no expiration

# Constructors

proc nilValue*(): TupleValue =
  ## Create a nil/wildcard value for pattern matching
  TupleValue(kind: tvkNil)

proc toValue*(v: int64): TupleValue =
  ## Create an integer tuple value
  TupleValue(kind: tvkInt, intVal: v)

proc toValue*(v: float64): TupleValue =
  ## Create a float tuple value
  TupleValue(kind: tvkFloat, floatVal: v)

proc toValue*(v: string): TupleValue =
  ## Create a string tuple value
  TupleValue(kind: tvkString, strVal: v)

proc toValue*(v: bool): TupleValue =
  ## Create a boolean tuple value
  TupleValue(kind: tvkBool, boolVal: v)

proc toValue*(v: seq[TupleValue]): TupleValue =
  ## Create a nested tuple value
  TupleValue(kind: tvkTuple, tupleVal: v)

# Convenience constructors (aliases)
proc intVal*(v: int64): TupleValue =
  ## Alias for toValue(int64)
  TupleValue(kind: tvkInt, intVal: v)

proc intVal*(v: int): TupleValue =
  ## Alias for toValue(int)
  TupleValue(kind: tvkInt, intVal: v.int64)

proc floatVal*(v: float64): TupleValue =
  ## Alias for toValue(float64)
  TupleValue(kind: tvkFloat, floatVal: v)

proc strVal*(v: string): TupleValue =
  ## Alias for toValue(string)
  TupleValue(kind: tvkString, strVal: v)

proc boolVal*(v: bool): TupleValue =
  ## Alias for toValue(bool)
  TupleValue(kind: tvkBool, boolVal: v)

proc tupleVal*(v: seq[TupleValue]): TupleValue =
  ## Alias for toValue(seq[TupleValue])
  TupleValue(kind: tvkTuple, tupleVal: v)

proc toTuple*(values: varargs[TupleValue]): Tuple =
  ## Create a tuple from varargs of values
  result = @[]
  for v in values:
    result.add(v)

proc toPattern*(values: varargs[TupleValue]): Pattern =
  ## Create a pattern from varargs of values
  ## Use nilValue() for wildcards
  result = @[]
  for v in values:
    result.add(v)

# Equality

proc `==`*(a, b: TupleValue): bool =
  ## Check equality of two tuple values
  if a.kind != b.kind:
    return false

  case a.kind
  of tvkNil:
    return true
  of tvkInt:
    return a.intVal == b.intVal
  of tvkFloat:
    return a.floatVal == b.floatVal
  of tvkString:
    return a.strVal == b.strVal
  of tvkBool:
    return a.boolVal == b.boolVal
  of tvkTuple:
    if a.tupleVal.len != b.tupleVal.len:
      return false
    for i in 0..<a.tupleVal.len:
      if a.tupleVal[i] != b.tupleVal[i]:
        return false
    return true

# Hashing (for use in Tables)

proc hash*(v: TupleValue): Hash =
  ## Hash a tuple value for use in hash tables
  var h: Hash = 0
  h = h !& hash(v.kind.ord)

  case v.kind
  of tvkNil:
    discard
  of tvkInt:
    h = h !& hash(v.intVal)
  of tvkFloat:
    h = h !& hash(v.floatVal)
  of tvkString:
    h = h !& hash(v.strVal)
  of tvkBool:
    h = h !& hash(v.boolVal)
  of tvkTuple:
    for elem in v.tupleVal:
      h = h !& hash(elem)

  result = !$h

# String representation

proc `$`*(v: TupleValue): string =
  ## String representation of a tuple value
  case v.kind
  of tvkNil:
    result = "nil"
  of tvkInt:
    result = $v.intVal
  of tvkFloat:
    result = $v.floatVal
  of tvkString:
    result = "\"" & v.strVal & "\""
  of tvkBool:
    result = $v.boolVal
  of tvkTuple:
    result = "["
    for i, elem in v.tupleVal:
      if i > 0: result.add(", ")
      result.add($elem)
    result.add("]")

proc `$`*(t: Tuple): string =
  ## String representation of a tuple
  result = "("
  for i, v in t:
    if i > 0: result.add(", ")
    result.add($v)
  result.add(")")

proc `$`*(p: Pattern): string =
  ## String representation of a pattern
  result = "Pattern("
  for i, v in p:
    if i > 0: result.add(", ")
    if v.kind == tvkNil:
      result.add("*")
    else:
      result.add($v)
  result.add(")")
