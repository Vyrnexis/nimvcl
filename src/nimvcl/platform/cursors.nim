## Mouse cursor shapes: SDL system cursors, created lazily and cached.

import ../core/types
from sdl3 as sdl import nil

var
  cache: array[Cursor, sdl.Cursor]
  made: array[Cursor, bool]
  current = crDefault
  haveCurrent = false
  wanted = crArrow            # what the control under the mouse asks for
  forced = crDefault          # for the whole application, else crDefault

proc systemId(c: Cursor): sdl.SystemCursor =
  case c
  of crDefault, crArrow: sdl.SYSTEM_CURSOR_DEFAULT
  of crIBeam: sdl.SYSTEM_CURSOR_TEXT
  of crWait: sdl.SYSTEM_CURSOR_WAIT
  of crCross: sdl.SYSTEM_CURSOR_CROSSHAIR
  of crHand: sdl.SYSTEM_CURSOR_POINTER
  of crSizeWE: sdl.SYSTEM_CURSOR_EW_RESIZE
  of crSizeNS: sdl.SYSTEM_CURSOR_NS_RESIZE
  of crSizeNWSE: sdl.SYSTEM_CURSOR_NWSE_RESIZE
  of crSizeNESW: sdl.SYSTEM_CURSOR_NESW_RESIZE
  of crSizeAll: sdl.SYSTEM_CURSOR_MOVE
  of crNo: sdl.SYSTEM_CURSOR_NOT_ALLOWED

proc setCursorShape*(c: Cursor) =
  ## Makes `c` the current cursor (no-op when it already is), or remembers it
  ## while `forceCursor` is on.
  wanted = if c == crDefault: crArrow else: c
  if sdl.wasInit(sdl.INIT_VIDEO) == 0: return      # a failed cursor would be cached
  let c = if forced != crDefault: forced else: wanted
  if haveCurrent and current == c: return
  if not made[c]:
    cache[c] = sdl.createSystemCursor(systemId(c))
    made[c] = true
  if cache[c] != nil:
    discard sdl.setCursor(cache[c])
    current = c
    haveCurrent = true

proc forcedCursor*(): Cursor = forced
proc forceCursor*(c: Cursor) =
  ## Shows `c` whatever control is under the mouse; `crDefault` ends that.
  if c == forced: return
  forced = c
  setCursorShape(wanted)
  if sdl.wasInit(sdl.INIT_VIDEO) != 0:
    sdl.pumpEvents()      # sends it now (Wayland): the caller is about to be busy

proc freeCursors*() =
  ## Destroys the cached cursors (call before SDL quits).
  for c in Cursor:
    if made[c] and cache[c] != nil: sdl.destroyCursor(cache[c])
    cache[c] = nil
    made[c] = false
  haveCurrent = false
  forced = crDefault
