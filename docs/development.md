# Development Guide

Guide for contributing to and developing Ninda.

## Table of Contents

1. [Prerequisites](#prerequisites)
2. [Building](#building)
3. [Testing](#testing)
4. [Code Style](#code-style)
5. [Project Structure](#project-structure)
6. [Contributing](#contributing)

## Prerequisites

### Required

- **Nim 2.0+**: Install from https://nim-lang.org/install.html
- **Git**: For version control

### Verify Installation

```bash
nim --version
# Nim Compiler Version 2.0.x

git --version
```

## Building

### Clone Repository

```bash
git clone https://github.com/yourusername/ninda.git
cd ninda
```

### Compile Library

```bash
# Compile main library
nim c src/ninda.nim

# Compile with optimizations
nim c -d:release src/ninda.nim
```

### Compile CLI

```bash
nim c src/ninda/cli.nim

# Run CLI
./src/ninda/cli --help
```

### Build Options

| Flag | Description |
|------|-------------|
| `-d:release` | Release build with optimizations |
| `-d:danger` | Maximum optimizations (no checks) |
| `--threads:on` | Enable threading support |
| `--gc:arc` | Use ARC garbage collector |
| `--gc:orc` | Use ORC garbage collector (recommended) |

### Recommended Build

```bash
nim c -d:release --gc:orc --threads:on src/ninda.nim
```

## Testing

### Test Structure

```
tests/
├── unit/           # Unit tests (isolated components)
├── contract/       # Contract tests (API behavior)
└── integration/    # Integration tests (component interaction)
```

### Run All Tests

```bash
# Run all unit tests
for f in tests/unit/test_*.nim; do
  nim c -r "$f"
done

# Run all contract tests
for f in tests/contract/test_*.nim; do
  nim c -r "$f"
done

# Run all integration tests
for f in tests/integration/test_*.nim; do
  nim c -r "$f"
done
```

### Run Specific Test

```bash
# Run single test file
nim c -r tests/unit/test_tuple.nim
```

### Test Categories

| Category | Location | Purpose |
|----------|----------|---------|
| Unit | `tests/unit/` | Test individual functions |
| Contract | `tests/contract/` | Test API contracts |
| Integration | `tests/integration/` | Test component interaction |

### Current Tests

- `test_tuple.nim` - Tuple value types
- `test_matching.nim` - Pattern matching
- `test_channel.nim` - Bounded channels
- `test_macros.nim` - Type-safe macros
- `test_wal.nim` - Write-ahead log
- `test_protocol.nim` - Wire protocol
- `test_supervisor.nim` - Supervision
- `test_partition.nim` - Hash ring
- `test_crdt_space.nim` - CRDT operations
- `test_consensus.nim` - Raft consensus

### Writing Tests

```nim
# tests/unit/test_example.nim
import std/unittest
import ../../src/ninda/types

suite "Example Tests":
  test "example test":
    let val = intVal(42)
    check val.kind == tvkInt
    check val.intVal == 42

  test "another test":
    let t = toTuple(strVal("hello"), intVal(1))
    check t.len == 2
```

### BDD Style

Follow t-wada BDD approach:

```nim
suite "TupleSpace write operations":
  setup:
    let manager = newSpaceManager()
    let ts = manager.space()

  test "should store tuple and make it readable":
    # Given
    let tuple = toTuple(strVal("task"), intVal(42))

    # When
    waitFor ts.writeAsync(tuple)
    let result = waitFor ts.tryReadAsync(toPattern(strVal("task"), nilValue()))

    # Then
    check result.isSome
    check result.get()[1].intVal == 42

  test "should remove tuple on take":
    # Given
    waitFor ts.writeAsync(toTuple(strVal("item"), intVal(1)))

    # When
    let taken = waitFor ts.tryTakeAsync(toPattern(strVal("item"), nilValue()))

    # Then
    check taken.isSome
    let remaining = waitFor ts.tryReadAsync(toPattern(strVal("item"), nilValue()))
    check remaining.isNone
```

## Code Style

### Nim Conventions

- Use `camelCase` for variables and procedures
- Use `PascalCase` for types
- Use `SCREAMING_SNAKE_CASE` for constants

### Documentation

```nim
proc writeAsync*(ts: TupleSpace, tup: Tuple, expiration: int64 = 0): Future[void] {.async.} =
  ## Write a tuple to the space asynchronously.
  ##
  ## Parameters:
  ##   - tup: The tuple to write
  ##   - expiration: Expiration time in milliseconds (0 = never)
  ##
  ## Example:
  ##   await ts.writeAsync(toTuple(strVal("key"), intVal(42)))
```

### Error Handling

```nim
# Raise specific errors
raise newException(TimeoutError, "Operation timed out")
raise newException(NindaError, "Invalid operation")

# Check conditions
doAssert condition, "Error message"
```

### Async Code

```nim
# Always use async procs with {.async.}
proc myAsyncProc(): Future[int] {.async.} =
  await someOtherAsync()
  return 42

# Use waitFor for sync wrappers
proc mySyncProc(): int =
  waitFor myAsyncProc()
```

## Project Structure

```
ninda/
├── src/
│   └── ninda/
│       ├── types.nim           # Core types
│       ├── matching.nim        # Pattern matching
│       ├── index.nim           # First-field index
│       ├── events.nim          # Event system
│       ├── errors.nim          # Error types
│       ├── logging.nim         # Logging
│       ├── space.nim           # TupleSpace API
│       ├── manager.nim         # SpaceManager
│       ├── cli.nim             # CLI tool
│       ├── actor/
│       │   ├── channel.nim     # Bounded channels
│       │   ├── messages.nim    # Message types
│       │   └── space.nim       # TupleSpaceActor
│       ├── persistence/
│       │   └── wal.nim         # Write-ahead log
│       ├── distributed/
│       │   ├── protocol.nim    # Wire protocol
│       │   ├── client.nim      # TCP client
│       │   ├── server.nim      # TCP server
│       │   ├── partition.nim   # Hash ring
│       │   ├── crdt_space.nim  # CRDT space
│       │   ├── cluster.nim     # Cluster management
│       │   └── consensus.nim   # Raft consensus
│       └── macros/
│           └── typed.nim       # Type-safe macros
├── tests/
│   ├── unit/
│   ├── contract/
│   └── integration/
├── docs/
│   ├── README.md
│   ├── getting-started.md
│   ├── concepts.md
│   ├── user-guide.md
│   ├── type-safe-api.md
│   ├── distributed.md
│   ├── api-reference.md
│   ├── architecture.md
│   └── development.md
└── ninda.nimble              # Package file
```

## Contributing

### Workflow

1. Fork the repository
2. Create a feature branch
3. Make changes
4. Run tests
5. Submit pull request

### Git Commits

Follow conventional commits:

```
feat(scope): add new feature
fix(scope): fix bug description
docs(scope): update documentation
test(scope): add tests
refactor(scope): refactor code
```

### Pull Request Checklist

- [ ] Tests pass locally
- [ ] New tests added for new features
- [ ] Documentation updated
- [ ] Code follows style guidelines
- [ ] Commit messages follow convention

### Running CI Locally

```bash
# Compile all modules
nim c src/ninda.nim
nim c src/ninda/cli.nim

# Run all tests
for f in tests/unit/test_*.nim tests/contract/test_*.nim tests/integration/test_*.nim; do
  echo "Testing: $f"
  nim c -r "$f" || exit 1
done

echo "All tests passed!"
```

### Debugging

```nim
# Enable debug output
import std/logging
addHandler(newConsoleLogger(lvlDebug))

# Use echo for quick debugging
echo "Debug: ", variable

# Use assert for invariants
assert condition, "Invariant violated"
```

## Release Process

1. Update version in `ninda.nimble`
2. Update CHANGELOG.md
3. Create git tag
4. Push to repository

```bash
git tag v0.1.0
git push origin v0.1.0
```
