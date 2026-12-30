## Platform events: SDL events translated into nimvcl-level events, plus the
## SDL init/quit lifecycle and the event pump. Only `platform/` and `graphics/`
## import sdl3.
##
## Coordinates in a `PlatformEvent` are WINDOW POINTS (what SDL reports); the
## input router converts them to logical pixels (they differ only when a scale
## is forced for headless testing).

import std/atomics
import sdl3 except Color, Cursor
import ../core/types
import ./sdlutil
import ../private/[postgate, timerregistry]

export sdl3.Event

type
  EventKind* = enum
    ekNone,            ## an event nimvcl does not care about
    ekQuit, ekWake, ekTimer,
    ekMouseMove, ekMouseDown, ekMouseUp, ekMouseWheel,
    ekKeyDown, ekKeyUp, ekTextInput, ekTextEditing,
    ekWindowClose, ekWindowResized, ekWindowPixelSize, ekWindowScale,
    ekWindowExposed, ekWindowShown, ekWindowHidden, ekWindowMoved,
    ekWindowMouseLeave, ekWindowFocusGained, ekWindowFocusLost,
    ekWindowFullScreenOn, ekWindowFullScreenOff,
    ekDropBegin, ekDropFile, ekDropText, ekDropComplete,
    ekRenderReset,       ## render target contents were lost (SDL_EVENT_RENDER_TARGETS_RESET; windowId or 0 for all)
    ekRenderDeviceReset, ## the render device was reset; all textures must be recreated (SDL_EVENT_RENDER_DEVICE_RESET)
    ekRenderDeviceLost,  ## the render device was lost; the renderer must be recreated (SDL_EVENT_RENDER_DEVICE_LOST)
    ekClipboardUpdate  ## the system clipboard changed, here or in another app (windowId 0)

  PlatformEvent* = object
    kind*: EventKind
    timestamp*: uint64      ## SDL event timestamp in nanoseconds (0 when unset)
    windowId*: uint32       ## 0 for events that belong to no window
    x*, y*: float32         ## mouse position (window points)
    dx*, dy*: float32       ## wheel delta
    button*: MouseButton
    clicks*: int            ## SDL click count (1 single, 2 double, 3 triple, ...)
    shift*: ShiftState      ## keyboard modifiers (+ mouse buttons for motion)
    key*: Key
    repeat*: bool
    text*: string           ## ekTextInput, ekTextEditing
    editStart*, editLength*: int  ## ekTextEditing: selected part of the composition (characters; start -1 = no cursor)
    timerId*: int           ## ekTimer

var
  evWake, evTimer: uint32   # registered user event types (0 until initEvents)
  sdlInitialised = false
  wakeWindow: Window       ## see `ensureWakeWindow`
  ttfInitialised = false
  wakePending: Atomic[bool]  # a wake event is queued and not yet translated

proc ensureTtf*() =
  ## Initialises SDL_ttf once (a host app may already have done so; that is fine).
  if not ttfInitialised:
    if not initTtf(): raise newException(IOError, "TTF_Init: " & sdlError())
    ttfInitialised = true

proc initPlatform*() =
  ## Idempotent: SDL video + events, SDL_ttf, the user event types.
  if sdlInitialised: return
  discard setHint(HINT_QUIT_ON_LAST_WINDOW_CLOSE, "0")  # the Application decides
  if not initSdl(): raise newException(IOError, "SDL_Init: " & sdlError())
  try:
    ensureTtf()
    let base = registerEvents(2)
    if base == 0'u32: raise newException(IOError, "registerEvents: " & sdlError())
    evWake = base
    evTimer = base + 1
  except CatchableError:
    if ttfInitialised:       # not half-initialised: a later call starts over
      quitTtf()
      ttfInitialised = false
    quitSdl()
    raise
  sdlInitialised = true
  openPosts()

proc ensureWakeWindow*() =
  ## Gives an application without windows (a tray icon) a hidden one. SDL can only
  ## sleep until an event when it has a window to wake; without one it looks for
  ## events every millisecond. The window is never shown and has no renderer.
  when defined(posix) and not defined(macosx):
    if wakeWindow == nil and sdlInitialised and hasDisplay():
      wakeWindow = createWindow("", 1, 1, WINDOW_HIDDEN)

proc quitPlatform*() =
  ## Quits SDL_ttf and SDL; a later `initPlatform` starts them again.
  closePosts()
  if ttfInitialised:
    quitTtf()
    ttfInitialised = false
  if sdlInitialised:
    quitSdl()
    clearTimers()
    wakeWindow = nil           # `quitSdl` destroyed it
    sdlInitialised = false
    evWake = 0
    evTimer = 0
    wakePending.store(false)

proc isPlatformInitialised*(): bool = sdlInitialised

proc pushUser(kind: uint32, data: int): bool =
  ## Thread safe. Allocates no GC memory (also called from SDL's timer thread).
  if kind == 0: return false
  var ev: Event
  ev.user.`type` = kind
  ev.user.data1 = cast[pointer](data)
  pushEvent(ev)

proc pushWake*() =
  ## Wakes a blocked `waitPlatformEvent`. Safe from any thread. One wake event
  ## is queued at a time (until it is translated), however often this is called.
  if not beginPost(): return
  defer: endPost()
  if wakePending.exchange(true): return
  {.cast(gcsafe).}:
    if not pushUser(evWake, 0): wakePending.store(false)

proc tryPushTimerEvent*(id: int): bool =
  ## Safe from any thread (used by the SDL timer callback). False when the
  ## event could not be queued.
  if not beginPost(): return false
  defer: endPost()
  {.cast(gcsafe).}:
    result = pushUser(evTimer, id)

proc pushTimerEvent*(id: int) =
  ## Safe from any thread. Like `tryPushTimerEvent`, without the result.
  discard tryPushTimerEvent(id)

# ---------------------------------------------------------------- translate

func mapKey*(code: uint32): Key =
  ## SDL keycode to Key. The numpad Enter (SDLK_KP_ENTER) is the Enter key;
  ## the other numpad keys already deliver their digits and operators as text.
  if code == 0x40000058'u32: keyEnter else: Key(code)

proc modsToShift*(m: uint32): ShiftState =
  if (m and KMOD_SHIFT) != 0: result.incl ssShift
  if (m and KMOD_CTRL) != 0: result.incl ssCtrl
  if (m and KMOD_ALT) != 0: result.incl ssAlt
  if (m and KMOD_GUI) != 0:
    # macOS: Command is the shortcut modifier (Cmd+C/V/A/Z ...), so it acts as Ctrl.
    when defined(macosx): result.incl ssCtrl
    else: result.incl ssSuper

proc buttonsToShift(b: uint32): ShiftState =
  if (b and BUTTON_LMASK) != 0: result.incl ssLeft
  if (b and BUTTON_RMASK) != 0: result.incl ssRight
  if (b and BUTTON_MMASK) != 0: result.incl ssMiddle

proc mapButton(b: uint8): MouseButton =
  case b
  of 1: mbLeft
  of 2: mbMiddle
  of 3: mbRight
  of 4: mbX1
  else: mbX2

proc translateRaw(ev: Event): PlatformEvent =
  let t = ev.common.`type`
  if evWake != 0 and t == evWake:
    wakePending.store(false)   # before the loop drains its queue: no wake is lost
    return PlatformEvent(kind: ekWake)
  if evTimer != 0 and t == evTimer:
    return PlatformEvent(kind: ekTimer, timerId: cast[int](ev.user.data1))
  template simple(k: EventKind): PlatformEvent =
    PlatformEvent(kind: k, windowId: ev.window.windowID)
  if t == uint32(EVENT_QUIT): return PlatformEvent(kind: ekQuit)
  elif t == uint32(EVENT_MOUSE_MOTION):
    let m = ev.motion
    return PlatformEvent(kind: ekMouseMove, windowId: m.windowID, x: m.x, y: m.y,
      shift: modsToShift(uint32(getModState())) + buttonsToShift(m.state))
  elif t == uint32(EVENT_MOUSE_BUTTON_DOWN) or t == uint32(EVENT_MOUSE_BUTTON_UP):
    let b = ev.button
    return PlatformEvent(
      kind: (if t == uint32(EVENT_MOUSE_BUTTON_DOWN): ekMouseDown else: ekMouseUp),
      windowId: b.windowID, x: b.x, y: b.y, button: mapButton(b.button),
      clicks: int(b.clicks), shift: modsToShift(uint32(getModState())))
  elif t == uint32(EVENT_MOUSE_WHEEL):
    let w = ev.wheel
    return PlatformEvent(kind: ekMouseWheel, windowId: w.windowID,
      x: w.mouse_x, y: w.mouse_y, dx: w.x, dy: w.y,
      shift: modsToShift(uint32(getModState())))
  elif t == uint32(EVENT_KEY_DOWN) or t == uint32(EVENT_KEY_UP):
    let k = ev.key
    return PlatformEvent(
      kind: (if t == uint32(EVENT_KEY_DOWN): ekKeyDown else: ekKeyUp),
      windowId: k.windowID, key: mapKey(uint32(k.key)), repeat: k.repeat,
      shift: modsToShift(uint32(k.`mod`)))
  elif t == uint32(EVENT_TEXT_INPUT):
    let s = if ev.text.text == nil: "" else: $ev.text.text
    return PlatformEvent(kind: ekTextInput, windowId: ev.text.windowID, text: s)
  elif t == uint32(EVENT_TEXT_EDITING):
    let e = ev.edit
    return PlatformEvent(kind: ekTextEditing, windowId: e.windowID,
      text: (if e.text == nil: "" else: $e.text),
      editStart: int(e.start), editLength: int(e.length))
  elif t == uint32(EVENT_RENDER_TARGETS_RESET):
    return PlatformEvent(kind: ekRenderReset, windowId: uint32(ev.render.windowID))
  elif t == uint32(EVENT_RENDER_DEVICE_RESET):
    return PlatformEvent(kind: ekRenderDeviceReset, windowId: uint32(ev.render.windowID))
  elif t == uint32(EVENT_RENDER_DEVICE_LOST):
    return PlatformEvent(kind: ekRenderDeviceLost, windowId: uint32(ev.render.windowID))
  elif t == uint32(EVENT_WINDOW_CLOSE_REQUESTED): return simple(ekWindowClose)
  elif t == uint32(EVENT_WINDOW_RESIZED): return simple(ekWindowResized)
  elif t == uint32(EVENT_WINDOW_PIXEL_SIZE_CHANGED): return simple(ekWindowPixelSize)
  elif t == uint32(EVENT_WINDOW_DISPLAY_SCALE_CHANGED): return simple(ekWindowScale)
  elif t == uint32(EVENT_WINDOW_EXPOSED): return simple(ekWindowExposed)
  elif t == uint32(EVENT_WINDOW_SHOWN): return simple(ekWindowShown)
  elif t == uint32(EVENT_WINDOW_HIDDEN): return simple(ekWindowHidden)
  elif t == uint32(EVENT_WINDOW_MOVED): return simple(ekWindowMoved)
  elif t == uint32(EVENT_WINDOW_MOUSE_LEAVE): return simple(ekWindowMouseLeave)
  elif t == uint32(EVENT_WINDOW_FOCUS_GAINED): return simple(ekWindowFocusGained)
  elif t == uint32(EVENT_WINDOW_FOCUS_LOST): return simple(ekWindowFocusLost)
  elif t == uint32(EVENT_WINDOW_ENTER_FULLSCREEN): return simple(ekWindowFullScreenOn)
  elif t == uint32(EVENT_WINDOW_LEAVE_FULLSCREEN): return simple(ekWindowFullScreenOff)
  elif t == uint32(EVENT_CLIPBOARD_UPDATE): return PlatformEvent(kind: ekClipboardUpdate)
  elif t == uint32(EVENT_DROP_BEGIN):
    return PlatformEvent(kind: ekDropBegin, windowId: ev.drop.windowID)
  elif t == uint32(EVENT_DROP_FILE) or t == uint32(EVENT_DROP_TEXT):
    let s = if ev.drop.data == nil: "" else: $ev.drop.data
    let kind = if t == uint32(EVENT_DROP_FILE): ekDropFile else: ekDropText
    return PlatformEvent(kind: kind, windowId: ev.drop.windowID,
      x: ev.drop.x, y: ev.drop.y, text: s)
  elif t == uint32(EVENT_DROP_COMPLETE):
    return PlatformEvent(kind: ekDropComplete, windowId: ev.drop.windowID)
  PlatformEvent(kind: ekNone)

proc translate*(ev: Event): PlatformEvent =
  ## Translates one SDL event. The kind is read as `common.type` (uint32) so
  ## registered user events do not become invalid enum values.
  result = translateRaw(ev)
  result.timestamp = ev.common.timestamp

proc eventTicksNs*(): uint64 =
  ## Current SDL nanosecond tick counter (for focus-change timestamping).
  getTicksNS()

func isTextControlEvent*(e: PlatformEvent): bool =
  ## True for keyboard and IME text/composition events routed to the focused control.
  e.kind in {ekKeyDown, ekKeyUp, ekTextInput, ekTextEditing}

func isTextControlEvent*(e: Event): bool =
  ## True for raw SDL keyboard and IME text/composition events.
  let t = e.common.`type`
  t == uint32(EVENT_KEY_DOWN) or t == uint32(EVENT_KEY_UP) or
    t == uint32(EVENT_TEXT_INPUT) or t == uint32(EVENT_TEXT_EDITING)

func isStaleTextControlEvent*(e: PlatformEvent, focusChangedAt: uint64): bool =
  ## True when `e` is a timestamped key/text/IME event created at or before
  ## `focusChangedAt`. Events with `timestamp == 0` (e.g. synthetic events) are
  ## never treated as stale.
  focusChangedAt != 0'u64 and e.timestamp != 0'u64 and
    e.isTextControlEvent() and e.timestamp <= focusChangedAt

func isStaleTextControlEvent*(e: Event, focusChangedAt: uint64): bool =
  ## True when raw SDL event `e` is a timestamped key/text/IME event created at
  ## or before `focusChangedAt`.
  let ts = e.common.timestamp
  focusChangedAt != 0'u64 and ts != 0'u64 and
    e.isTextControlEvent() and ts <= focusChangedAt

# --------------------------------------------------------------------- pump

proc waitPlatformEvent*(pe: var PlatformEvent, timeoutMs = -1): bool =
  ## Blocks for the next event (forever when `timeoutMs` < 0). False on timeout.
  var ev: Event
  let ok = if timeoutMs < 0: waitEvent(ev) else: waitEventTimeout(ev, int32(min(timeoutMs, int(high(int32)))))
  if not ok: return false
  pe = translate(ev)
  true

proc pollPlatformEvent*(pe: var PlatformEvent): bool =
  ## Next pending event without blocking; false when the queue is empty.
  var ev: Event
  if not pollEvent(ev): return false
  pe = translate(ev)
  true

proc pushPlatformEvent*(ev: var Event): bool =
  ## Pushes a raw SDL event (tests).
  pushEvent(ev)
