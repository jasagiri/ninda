# Ninda Documentation

Ninda is a Linda-style tuple space implementation in Nim, providing coordination primitives for concurrent and distributed systems.

## Documentation Structure (MECE)

This documentation is organized using MECE (Mutually Exclusive, Collectively Exhaustive) principles:

### 1. Getting Started
- [Getting Started Guide](./getting-started.md) - Installation, setup, and first steps

### 2. Core Concepts
- [Concepts](./concepts.md) - Tuple space model, Linda operations, coordination patterns

### 3. User Guide
- [User Guide](./user-guide.md) - Complete guide to using Ninda features
- [Type-Safe API](./type-safe-api.md) - Using compile-time type safety

### 4. Distributed Systems
- [Distributed Guide](./distributed.md) - CRDT, consensus, and cluster operations

### 5. API Reference
- [API Reference](./api-reference.md) - Complete API documentation

### 6. Architecture
- [Architecture](./architecture.md) - System design and internal components

### 7. Development
- [Development Guide](./development.md) - Contributing, testing, and building

## Quick Links

| Topic | Description |
|-------|-------------|
| [Installation](./getting-started.md#installation) | How to install Ninda |
| [Basic Operations](./user-guide.md#basic-operations) | write, read, take |
| [Async API](./user-guide.md#async-operations) | Non-blocking operations |
| [Fault Tolerance](./user-guide.md#fault-tolerance) | Worker supervision & monitoring |
| [Distributed](./distributed.md) | Multi-node deployment |
| [Strong Consistency](./distributed.md#consensus) | Raft-based operations |
| [Testing](./development.md#testing) | Running tests |

## Version

Current version: 0.1.0 (Development)
