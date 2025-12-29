## Tests for index module

import unittest
import std/[options, times]
import ../../src/ninda/types
import ../../src/ninda/index

suite "IndexedTupleStore - Basic":
  test "newIndexedTupleStore":
    let store = newIndexedTupleStore()
    check store.len == 0
    check store.isEmpty

  test "add tuple":
    let store = newIndexedTupleStore()
    let t = toTuple(strVal("test"), intVal(42))
    let entry = store.add(t)

    check entry.id == 1
    check entry.data == t
    check entry.createdAt > 0
    check store.len == 1

  test "add multiple tuples":
    let store = newIndexedTupleStore()
    discard store.add(toTuple(strVal("a"), intVal(1)))
    discard store.add(toTuple(strVal("b"), intVal(2)))
    discard store.add(toTuple(strVal("c"), intVal(3)))

    check store.len == 3
    check not store.isEmpty

  test "add with expiration":
    let store = newIndexedTupleStore()
    let expiry = getTime().toUnix() * 1000 + 60000  # 1 minute
    let entry = store.add(toTuple(strVal("expire")), expiry)

    check entry.expiresAt == expiry

suite "IndexedTupleStore - Remove":
  test "remove existing":
    let store = newIndexedTupleStore()
    let entry = store.add(toTuple(strVal("test")))
    let removed = store.remove(entry.id)

    check removed.isSome
    check removed.get().id == entry.id
    check store.len == 0

  test "remove non-existing":
    let store = newIndexedTupleStore()
    let removed = store.remove(999)
    check removed.isNone

  test "clear":
    let store = newIndexedTupleStore()
    discard store.add(toTuple(strVal("a")))
    discard store.add(toTuple(strVal("b")))

    store.clear()
    check store.len == 0
    check store.isEmpty

suite "IndexedTupleStore - Find":
  setup:
    let store = newIndexedTupleStore()
    discard store.add(toTuple(strVal("user"), strVal("alice"), intVal(25)))
    discard store.add(toTuple(strVal("user"), strVal("bob"), intVal(30)))
    discard store.add(toTuple(strVal("item"), strVal("pen"), intVal(10)))

  test "findMatches with indexed first field":
    let pattern = toPattern(strVal("user"), nilValue(), nilValue())
    let matches = store.findMatches(pattern)

    check matches.len == 2

  test "findMatches with wildcard first field":
    let pattern = toPattern(nilValue(), strVal("alice"), nilValue())
    let matches = store.findMatches(pattern)

    check matches.len == 1

  test "findMatches no match":
    let pattern = toPattern(strVal("nonexistent"))
    let matches = store.findMatches(pattern)

    check matches.len == 0

  test "findFirst with match":
    let pattern = toPattern(strVal("user"), nilValue(), nilValue())
    let found = store.findFirst(pattern)

    check found.isSome
    check found.get().data[0] == strVal("user")

  test "findFirst no match":
    let pattern = toPattern(strVal("other"))
    let found = store.findFirst(pattern)

    check found.isNone

  test "findFirst with wildcard":
    let pattern = toPattern(nilValue(), nilValue(), intVal(25))
    let found = store.findFirst(pattern)

    check found.isSome

suite "IndexedTupleStore - Take":
  test "takeFirst removes and returns":
    let store = newIndexedTupleStore()
    discard store.add(toTuple(strVal("take"), intVal(1)))
    discard store.add(toTuple(strVal("take"), intVal(2)))

    let pattern = toPattern(strVal("take"), nilValue())
    let taken = store.takeFirst(pattern)

    check taken.isSome
    check store.len == 1

  test "takeFirst no match":
    let store = newIndexedTupleStore()
    discard store.add(toTuple(strVal("keep")))

    let pattern = toPattern(strVal("take"))
    let taken = store.takeFirst(pattern)

    check taken.isNone
    check store.len == 1

suite "IndexedTupleStore - Expiration":
  test "removeExpired":
    let store = newIndexedTupleStore()
    let now = getTime().toUnix() * 1000

    # Add expired entry
    discard store.add(toTuple(strVal("expired")), now - 1000)
    # Add non-expired entry
    discard store.add(toTuple(strVal("valid")), now + 60000)
    # Add entry without expiration
    discard store.add(toTuple(strVal("permanent")), 0)

    let removed = store.removeExpired(now)

    check removed.len == 1
    check removed[0].data[0] == strVal("expired")
    check store.len == 2

  test "removeExpired none expired":
    let store = newIndexedTupleStore()
    let now = getTime().toUnix() * 1000

    discard store.add(toTuple(strVal("future")), now + 60000)

    let removed = store.removeExpired(now)

    check removed.len == 0
    check store.len == 1

suite "IndexedTupleStore - Edge Cases":
  test "empty tuple":
    let store = newIndexedTupleStore()
    let t: Tuple = @[]
    let entry = store.add(t)

    check store.len == 1
    check entry.data.len == 0

  test "find in empty store":
    let store = newIndexedTupleStore()
    let pattern = toPattern(strVal("test"))
    let matches = store.findMatches(pattern)

    check matches.len == 0

  test "empty pattern":
    let store = newIndexedTupleStore()
    discard store.add(@[])

    let pattern: Pattern = @[]
    let found = store.findFirst(pattern)

    check found.isSome
