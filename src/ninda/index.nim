## First-field indexed tuple storage for O(n/k) pattern matching
##
## Indexes tuples by their first field value for faster lookups
## when patterns have a non-wildcard first field.

import std/[tables, options, times]
import ./types
import ./matching

type
  IndexedTupleStore* = ref object
    ## Tuple storage with first-field indexing
    byFirstField: Table[TupleValue, seq[TupleEntry]]
    allEntries: seq[TupleEntry]
    nextId: uint64

proc newIndexedTupleStore*(): IndexedTupleStore =
  ## Create a new indexed tuple store
  IndexedTupleStore(
    byFirstField: initTable[TupleValue, seq[TupleEntry]](),
    allEntries: @[],
    nextId: 1
  )

proc add*(store: IndexedTupleStore, tup: Tuple, expiresAt: int64 = 0): TupleEntry =
  ## Add a tuple to the store, returning the created entry
  let entry = TupleEntry(
    id: store.nextId,
    data: tup,
    createdAt: getTime().toUnix() * 1000,
    expiresAt: expiresAt
  )
  store.nextId.inc

  # Add to all entries
  store.allEntries.add(entry)

  # Index by first field if present
  if tup.len > 0:
    let firstField = tup[0]
    if firstField notin store.byFirstField:
      store.byFirstField[firstField] = @[]
    store.byFirstField[firstField].add(entry)

  return entry

proc remove*(store: IndexedTupleStore, id: uint64): Option[TupleEntry] =
  ## Remove a tuple by ID, returning the removed entry if found
  # Find in allEntries
  var idx = -1
  for i, entry in store.allEntries:
    if entry.id == id:
      idx = i
      break

  if idx < 0:
    return none(TupleEntry)

  let entry = store.allEntries[idx]
  store.allEntries.delete(idx)

  # Remove from index
  if entry.data.len > 0:
    let firstField = entry.data[0]
    if firstField in store.byFirstField:
      var entries = store.byFirstField[firstField]
      for i, e in entries:
        if e.id == id:
          entries.delete(i)
          break
      store.byFirstField[firstField] = entries

  return some(entry)

proc findMatches*(store: IndexedTupleStore, pattern: Pattern): seq[TupleEntry] =
  ## Find all entries matching the pattern
  ## Uses first-field index when pattern[0] is not a wildcard
  result = @[]

  if pattern.len > 0 and pattern[0].kind != tvkNil:
    # Use index - O(n/k) average
    let firstField = pattern[0]
    if firstField in store.byFirstField:
      for entry in store.byFirstField[firstField]:
        if matches(pattern, entry.data):
          result.add(entry)
  else:
    # Wildcard first field - full scan O(n)
    for entry in store.allEntries:
      if matches(pattern, entry.data):
        result.add(entry)

proc findFirst*(store: IndexedTupleStore, pattern: Pattern): Option[TupleEntry] =
  ## Find the first entry matching the pattern
  if pattern.len > 0 and pattern[0].kind != tvkNil:
    # Use index
    let firstField = pattern[0]
    if firstField in store.byFirstField:
      for entry in store.byFirstField[firstField]:
        if matches(pattern, entry.data):
          return some(entry)
  else:
    # Full scan
    for entry in store.allEntries:
      if matches(pattern, entry.data):
        return some(entry)

  return none(TupleEntry)

proc takeFirst*(store: IndexedTupleStore, pattern: Pattern): Option[TupleEntry] =
  ## Find and remove the first matching entry
  let found = store.findFirst(pattern)
  if found.isSome:
    discard store.remove(found.get().id)
  return found

proc len*(store: IndexedTupleStore): int =
  ## Get the number of tuples in the store
  store.allEntries.len

proc isEmpty*(store: IndexedTupleStore): bool =
  ## Check if the store is empty
  store.allEntries.len == 0

proc clear*(store: IndexedTupleStore) =
  ## Remove all tuples from the store
  store.allEntries = @[]
  store.byFirstField.clear()

proc removeExpired*(store: IndexedTupleStore, now: int64): seq[TupleEntry] =
  ## Remove all expired entries, returning them for event notification
  result = @[]
  var toRemove: seq[uint64] = @[]

  for entry in store.allEntries:
    if entry.expiresAt > 0 and entry.expiresAt <= now:
      toRemove.add(entry.id)
      result.add(entry)

  for id in toRemove:
    discard store.remove(id)
