# Package

version       = "0.1.0"
author        = "jasagiri"
description   = "Tuple space library for distributed computing in Nim"
license       = "Apache-2.0"
srcDir        = "src"
bin           = @["cli/ninda_cli"]

# Dependencies

requires "nim >= 2.0.0"
requires "checksums >= 0.1.0"

# Tasks
task test, "Run tests":
  # Unit tests
  exec "nim c -r tests/unit/test_tuple.nim"
  exec "nim c -r tests/unit/test_matching.nim"
  exec "nim c -r tests/unit/test_channel.nim"
  exec "nim c -r tests/unit/test_macros.nim"
  exec "nim c -r tests/unit/test_wal.nim"
  exec "nim c -r tests/unit/test_supervisor.nim"
  exec "nim c -r tests/unit/test_protocol.nim"
  exec "nim c -r tests/unit/test_crdt_space.nim"
  exec "nim c -r tests/unit/test_partition.nim"
  exec "nim c -r tests/unit/test_consensus.nim"
  exec "nim c -r tests/unit/test_monitor.nim"
  exec "nim c -r tests/unit/test_errors.nim"
  exec "nim c -r tests/unit/test_events.nim"
  exec "nim c -r tests/unit/test_index.nim"
  exec "nim c -r tests/unit/test_logging.nim"
  exec "nim c -r tests/unit/test_cli.nim"
  exec "nim c -r tests/unit/test_messages.nim"
  exec "nim c -r tests/unit/test_supervised.nim"
  exec "nim c -r tests/unit/test_cluster.nim"
  exec "nim c -r tests/unit/test_actor_space.nim"
  exec "nim c -r tests/unit/test_error_cases.nim"
  exec "nim c -r tests/unit/test_toplevel.nim"
  # Persistence across restarts
  exec "nim c -r tests/external/test_restart.nim"
  exec "nim c -r tests/integration/test_persistence.nim"
  # Coordination tests
  exec "nim c -r tests/test_lease.nim"
  exec "nim c -r tests/test_barrier.nim"
  exec "nim c -r tests/test_rendezvous.nim"
  exec "nim c -r tests/test_capability.nim"
