## SDL timers. The SDL callback runs on SDL's timer thread, so it only pushes
## a user event carrying an integer id; the UI thread looks the id up.
##
## A timer posts at most one event at a time: the callback skips the push while
## the previous tick is still unhandled (`ackPlatformTimer` clears the mark), so
## a handler slower than the interval cannot make the event queue grow.

import sdl3 except Color, Cursor
import ../private/timerregistry
import ./events

proc timerCallback(userdata: pointer, id: TimerID, interval: uint32): uint32 {.cdecl.} =
  let key = cast[uint](userdata)
  var tag = 0
  case claimTick(key, tag)
  of stopped: return 0
  of coalesced: discard
  of post:
    if not tryPushTimerEvent(tag): releaseTick(key)
  result = interval

proc startPlatformTimer*(intervalMs: uint32, tag: int): uint32 =
  ## Starts a repeating timer that posts `ekTimer` events with `timerId = tag`.
  ## Returns a handle (0 on failure).
  let key = reserveTimer(tag)
  if key == 0: return 0
  result = uint32(addTimer(max(intervalMs, 1'u32), timerCallback, cast[pointer](key)))
  bindTimer(result, key)

proc ackPlatformTimer*(handle: uint32) =
  ## Allows the timer to post its next event. Unknown handles are ignored.
  acknowledgeTimer(handle)

proc stopPlatformTimer*(handle: uint32) =
  if handle == 0: return
  retireTimer(handle)
  discard removeTimer(TimerID(handle))
