## Coordination primitives for distributed systems
##
## Provides high-level coordination patterns built on tuple spaces:
## - Lease: Time-bounded resource ownership
## - Barrier: Synchronization point for multiple processes (v0.0.2)
## - Rendezvous: Two-party synchronization (v0.0.2)
## - Capability: Dynamic permission tokens (v0.0.3)

import ./coordination/lease
export lease
