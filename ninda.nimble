# Package

version       = "0.0.4"
author        = "jasagiri"
description   = "Tuple space library for distributed computing in Nim"
license       = "MIT"
srcDir        = "src"
bin           = @["cli/ninda_cli"]

# Dependencies

requires "nim >= 2.0.0"
requires "checksums >= 0.1.0"

# Tasks
task test, "Run tests":
  exec "nim c -r tests/test_lease.nim"
  exec "nim c -r tests/test_barrier.nim"
  exec "nim c -r tests/test_rendezvous.nim"
  exec "nim c -r tests/test_capability.nim"
