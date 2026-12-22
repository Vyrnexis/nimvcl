## A registration key, never a pointer into reusable storage, crosses the SDL
## callback boundary. Only the UI thread allocates, resizes or clears tables.
import std/[locks, tables]

type
  Slot = object
    tag: int
    pending: bool
  Claim* = enum stopped, coalesced, post

var
  mutex: Lock
  slots: Table[uint, Slot]
  handles: Table[uint32, uint]
  lastKey: uint

initLock(mutex)

proc reserveTimer*(tag: int): uint =
  # Keep the counter across SDL restarts. Never hand out an old identity.
  if lastKey == high(uint): return 0
  inc lastKey
  result = lastKey
  withLock mutex:
    slots[result] = Slot(tag: tag)

proc bindTimer*(handle: uint32, key: uint) =
  if handle == 0:
    withLock mutex: slots.del(key)
  else:
    handles[handle] = key

proc claimTick*(key: uint, tag: var int): Claim {.gcsafe.} =
  ## The foreign thread only reads and writes scalar fields under the lock.
  ## Never keep a slot address or hold the lock across SDL calls.
  result = stopped
  {.cast(gcsafe).}:
    withLock mutex:
      slots.withValue(key, slot):
        if slot.pending:
          result = coalesced
        else:
          tag = slot.tag
          slot.pending = true
          result = post

proc releaseTick*(key: uint) {.gcsafe.} =
  {.cast(gcsafe).}:
    withLock mutex:
      slots.withValue(key, slot):
        slot.pending = false

proc acknowledgeTimer*(handle: uint32) =
  releaseTick(handles.getOrDefault(handle))

proc retireTimer*(handle: uint32) =
  var key = 0'u
  if handles.pop(handle, key):
    withLock mutex: slots.del(key)

proc clearTimers*() =
  handles = default(Table[uint32, uint])
  withLock mutex: slots = default(Table[uint, Slot])
