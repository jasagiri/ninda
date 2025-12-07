## Contract tests for type-safe tuple API
## US7: Type-Safe Tuple API

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/macros/typed
import ../../src/ninda/manager

# Define typed tuples for testing
defineTuple(Task):
  name: string
  priority: int64

defineTuple(WorkItem):
  id: int64
  description: string
  completed: bool

suite "Type-Safe API - Basic Operations":
  test "write typed tuple":
    proc testWrite() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let task = Task(name: "compile", priority: 1)
      await ts.writeAsync(task.toTuple())

      let result = ts.tryRead(TaskPattern(name = some("compile")))
      check result.isSome

    waitFor testWrite()

  test "read typed tuple":
    proc testRead() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let task = Task(name: "test", priority: 5)
      await ts.writeAsync(task.toTuple())

      let tup = ts.tryRead(TaskPattern(name = some("test")))
      check tup.isSome

      let result = Task.fromTuple(tup.get())
      check result.name == "test"
      check result.priority == 5

    waitFor testRead()

  test "take typed tuple":
    proc testTake() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let task = Task(name: "deploy", priority: 10)
      await ts.writeAsync(task.toTuple())

      let tup = ts.tryTake(TaskPattern())
      check tup.isSome

      let result = Task.fromTuple(tup.get())
      check result.name == "deploy"
      check result.priority == 10

      # Should be gone now
      let again = ts.tryRead(TaskPattern())
      check again.isNone

    waitFor testTake()

suite "Type-Safe API - Pattern Matching":
  test "pattern matches specific field":
    proc testPatternMatch() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      await ts.writeAsync(Task(name: "a", priority: 1).toTuple())
      await ts.writeAsync(Task(name: "b", priority: 2).toTuple())
      await ts.writeAsync(Task(name: "a", priority: 3).toTuple())

      let results = ts.readAll(TaskPattern(name = some("a")))
      check results.len == 2

      for tup in results:
        let task = Task.fromTuple(tup)
        check task.name == "a"

    waitFor testPatternMatch()

  test "wildcard pattern matches all":
    proc testWildcard() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      await ts.writeAsync(Task(name: "x", priority: 1).toTuple())
      await ts.writeAsync(Task(name: "y", priority: 2).toTuple())

      let results = ts.readAll(TaskPattern())  # All wildcards
      check results.len == 2

    waitFor testWildcard()

suite "Type-Safe API - Complex Types":
  test "work item with multiple field types":
    proc testWorkItem() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      let item = WorkItem(id: 42, description: "Fix bug", completed: false)
      await ts.writeAsync(item.toTuple())

      let tup = ts.tryRead(WorkItemPattern(id = some(42'i64)))
      check tup.isSome

      let result = WorkItem.fromTuple(tup.get())
      check result.id == 42
      check result.description == "Fix bug"
      check result.completed == false

    waitFor testWorkItem()

  test "pattern matches bool field":
    proc testBoolPattern() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      await ts.writeAsync(WorkItem(id: 1, description: "done", completed: true).toTuple())
      await ts.writeAsync(WorkItem(id: 2, description: "pending", completed: false).toTuple())

      let completed = ts.readAll(WorkItemPattern(completed = some(true)))
      check completed.len == 1
      check WorkItem.fromTuple(completed[0]).id == 1

    waitFor testBoolPattern()
