## Coordination primitives for distributed systems
##
## Provides high-level coordination patterns built on tuple spaces:
## - Lease: Time-bounded resource ownership (v0.0.2)
## - Barrier: Synchronization point for multiple processes (v0.0.3)
## - Rendezvous: Two-party synchronization (v0.0.3)
## - Capability: Dynamic permission tokens (v0.0.4)

import ./coordination/lease
import ./coordination/barrier
import ./coordination/rendezvous
import ./coordination/capability

export lease
export barrier
export rendezvous
export capability
