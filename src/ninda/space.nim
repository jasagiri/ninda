## Re-export TupleSpace API from manager module
##
## This module provides a convenient import for the TupleSpace type
## and its operations without exposing internal manager details.

import ./manager
export manager.TupleSpace
export manager.writeAsync, manager.readAsync, manager.takeAsync
export manager.tryReadAsync, manager.tryTakeAsync, manager.readAllAsync
export manager.tryRead, manager.tryTake, manager.readAll
export manager.write, manager.read, manager.take
export manager.name

# Subscription exports
export manager.Subscription
export manager.subscribeAsync, manager.subscribe
export manager.unsubscribe, manager.recvEvent, manager.tryRecvEvent
export manager.isActive

# Bulk operation exports
export manager.writeAllAsync, manager.writeAll
export manager.takeAllAsync, manager.takeAll
