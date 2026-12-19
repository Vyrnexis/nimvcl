## SDL timers. The SDL callback runs on SDL's timer thread, so it only pushes
## a user event carrying an integer id; the UI thread looks the id up.
##
## A timer posts at most one event at a time: the callback skips the push while
## the previous tick is still unhandled (`ackPlatformTimer` clears the mark), so
## a handler slower than the interval cannot make the event queue grow.

import std/[atomics, deques, monotimes, tables, times]
import sdl3 except Color, Cursor
import ./events

const
  SlotQuarantineMs = 1000   ## wait before recycling a stopped slot so any in-flight callback finishes

type
  TimerSlot = object
    ## Shared (non-GC) memory: the SDL thread reads it.
    id: Atomic[int]             ## the tag the event carries (0 when stopped)
    pending: Atomic[bool]       ## an event for this timer is queued or running

var
  slots: Table[uint32, ptr TimerSlot]              # handle -> slot (UI thread only)
  retiredSlots: Deque[(ptr TimerSlot, MonoTime)]   # stopped slots quarantined before reuse

proc timerCallback(userdata: pointer, id: TimerID, interval: uint32): uint32 {.cdecl.} =
  let slot = cast[ptr TimerSlot](userdata)
  let tid = slot.id.load(moAcquire)
  if tid == 0: return 0'u32            # stopped: do not post or reschedule
  if not slot.pending.exchange(true, moAcquireRelease):   # no GC memory touched
    if not tryPushTimerEvent(tid):
      slot.pending.store(false, moRelease)   # never queued: do not silence the timer
  interval                              # repeat

proc startPlatformTimer*(intervalMs: uint32, tag: int): uint32 =
  ## Starts a repeating timer that posts `ekTimer` events with `timerId = tag`.
  ## Returns a handle (0 on failure).
  let now = getMonoTime()
  var slot: ptr TimerSlot = nil
  if retiredSlots.len > 0 and
     (now - retiredSlots.peekFirst()[1]).inMilliseconds >= SlotQuarantineMs:
    slot = retiredSlots.popFirst()[0]
  if slot == nil:
    slot = cast[ptr TimerSlot](createShared(TimerSlot))
  slot.pending.store(false, moRelaxed)
  slot.id.store(tag, moRelease)
  let h = uint32(addTimer(max(intervalMs, 1'u32), timerCallback, slot))
  if h == 0:
    slot.id.store(0, moRelease)
    retiredSlots.addLast (slot, now)
    return 0
  slots[h] = slot
  h

proc ackPlatformTimer*(handle: uint32) =
  ## The UI thread is about to handle the timer's event: lets it post the next.
  ## Unknown handles are ignored.
  let slot = slots.getOrDefault(handle)
  if slot != nil: slot.pending.store(false, moRelease)

proc stopPlatformTimer*(handle: uint32) =
  if handle == 0: return
  discard removeTimer(TimerID(handle))
  var slot: ptr TimerSlot
  if slots.pop(handle, slot):
    # Mark stopped atomically and quarantine before reuse so any callback
    # already in flight on SDL's timer thread sees 0 instead of a new timer's id.
    slot.id.store(0, moRelease)
    retiredSlots.addLast (slot, getMonoTime())
