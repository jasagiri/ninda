# Core Concepts

This document explains the fundamental concepts behind Ninda and the Linda tuple space model.

## The Linda Model

Linda is a coordination language developed by David Gelernter at Yale University in the 1980s. It provides a simple but powerful model for parallel and distributed computing.

```mermaid
graph TB
    subgraph Processes
        P1[Process A]
        P2[Process B]
        P3[Process C]
    end

    subgraph TS["Tuple Space"]
        T1["('task', 1)"]
        T2["('task', 2)"]
        T3["('result', 42)"]
    end

    P1 -->|write| TS
    P2 -->|read/take| TS
    P3 -->|read/take| TS
```

### Tuple Space

A **tuple space** is a shared, associative memory that processes can use to communicate and coordinate. Unlike traditional message passing:

- Tuples exist independently of processes
- Communication is anonymous (no explicit sender/receiver)
- Tuples persist until explicitly removed
- Pattern matching enables flexible coordination

### Tuples

A **tuple** is an ordered sequence of typed values:

```
("task", 42, true)
("worker", "node-1", 3.14)
("result", 100)
```

In Ninda:

```nim
let t1 = toTuple(strVal("task"), intVal(42), boolVal(true))
let t2 = toTuple(strVal("worker"), strVal("node-1"), floatVal(3.14))
```

### Patterns

A **pattern** is a tuple with wildcards that matches tuples in the space:

```
("task", ?)      # Matches any task tuple
(?, 42, ?)       # Matches any tuple with 42 as second element
(?, ?, ?)        # Matches any 3-element tuple
```

In Ninda, `nilValue()` represents wildcard:

```nim
let p1 = toPattern(strVal("task"), nilValue())
let p2 = toPattern(nilValue(), intVal(42), nilValue())
```

## Linda Operations

### out (write)

Adds a tuple to the space. Non-blocking.

```nim
# Linda: out("task", 42)
await ts.writeAsync(toTuple(strVal("task"), intVal(42)))
```

### rd (read)

Reads a matching tuple without removing it. Blocks until a match is found.

```nim
# Linda: rd("task", ?x)
let result = await ts.readAsync(toPattern(strVal("task"), nilValue()))
```

### in (take)

Reads and removes a matching tuple. Blocks until a match is found.

```nim
# Linda: in("task", ?x)
let result = await ts.takeAsync(toPattern(strVal("task"), nilValue()))
```

### rdp/inp (tryRead/tryTake)

Non-blocking variants that return immediately:

```nim
# tryRead - returns Option[Tuple]
let maybeResult = await ts.tryReadAsync(pattern)

# tryTake - returns Option[Tuple]
let maybeTaken = await ts.tryTakeAsync(pattern)
```

## Coordination Patterns

### Producer-Consumer

```mermaid
sequenceDiagram
    participant P as Producer
    participant TS as Tuple Space
    participant C1 as Consumer 1
    participant C2 as Consumer 2

    P->>TS: out("job", data1)
    P->>TS: out("job", data2)
    C1->>TS: in("job", ?)
    TS->>C1: ("job", data1)
    C2->>TS: in("job", ?)
    TS->>C2: ("job", data2)
```

Multiple consumers automatically load-balance work.

### Rendezvous

```mermaid
sequenceDiagram
    participant A as Process A
    participant TS as Tuple Space
    participant B as Process B

    A->>TS: out("sync", "A")
    B->>TS: out("sync", "B")
    A->>TS: in("sync", "B")
    TS->>A: ("sync", "B")
    B->>TS: in("sync", "A")
    TS->>B: ("sync", "A")
```

Both processes wait for the other.

### Barrier Synchronization

```mermaid
sequenceDiagram
    participant P1 as Process 1
    participant P2 as Process 2
    participant TS as Tuple Space

    P1->>TS: out("barrier", 1)
    P2->>TS: out("barrier", 2)
    P1->>TS: in("barrier", ?)
    P1->>TS: in("barrier", ?)
    P2->>TS: in("barrier", ?)
    P2->>TS: in("barrier", ?)
    Note over P1,P2: All synchronized
```

### Master-Worker

```mermaid
sequenceDiagram
    participant M as Master
    participant TS as Tuple Space
    participant W as Worker

    M->>TS: out("task", data)
    W->>TS: in("task", ?)
    TS->>W: ("task", data)
    W->>W: process(data)
    W->>TS: out("result", result)
    M->>TS: in("result", ?)
    TS->>M: ("result", result)
```

### Blackboard

```mermaid
graph LR
    subgraph BB["Blackboard (Tuple Space)"]
        F1["('fact', 'sky', 'blue')"]
        F2["('fact', 'grass', 'green')"]
    end

    KS1[Knowledge Source 1] -->|write| BB
    KS2[Knowledge Source 2] -->|read| BB
    KS3[Knowledge Source 3] -->|read/write| BB
```

## Value Types

Ninda supports these value types:

| Type | Constructor | Access |
|------|-------------|--------|
| String | `strVal("hello")` | `.strVal` |
| Integer | `intVal(42)` | `.intVal` |
| Float | `floatVal(3.14)` | `.floatVal` |
| Boolean | `boolVal(true)` | `.boolVal` |
| Nested Tuple | `tupleVal(t)` | `.tupleVal` |
| Nil/Wildcard | `nilValue()` | N/A |

## Comparison with Other Models

### vs Message Passing (Actor Model)

```mermaid
graph TB
    subgraph Linda["Linda Model"]
        direction TB
        P1L[Process 1]
        P2L[Process 2]
        TSL["Tuple Space<br/>(shared)"]
        P1L --> TSL
        P2L --> TSL
    end

    subgraph Actor["Actor Model"]
        direction TB
        A1[Actor 1]
        A2[Actor 2]
        A1 -->|message| A2
        A2 -->|message| A1
    end
```

| Aspect | Linda | Actor Model |
|--------|-------|-------------|
| Addressing | Anonymous | Explicit addresses |
| Coupling | Loose (space) | Tight (mailboxes) |
| Persistence | Tuples persist | Messages consumed |
| Matching | Pattern-based | Order-based |

### vs Shared Memory

| Aspect | Linda | Shared Memory |
|--------|-------|---------------|
| Access | Associative | Address-based |
| Synchronization | Built-in | Manual locks |
| Distribution | Natural | Complex |

## Space Semantics

### Atomicity

- Each operation (write, read, take) is atomic
- Pattern matching is atomic
- Multiple readers can see the same tuple
- Only one taker gets a tuple

### Ordering

- No guaranteed order for tuple retrieval
- First-field indexing optimizes lookups
- FIFO not guaranteed (but often observed)

### Persistence

- Tuples remain until taken or expired
- Expiration can be set on write
- Named spaces provide isolation

## Next Steps

- [User Guide](./user-guide.md) - Practical usage guide
- [API Reference](./api-reference.md) - Complete API documentation
