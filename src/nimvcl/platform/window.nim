## `PlatformWindow`: an SDL window + renderer behind nimvcl-level procs.
## Core code (`Form`, `Host`) never calls SDL directly.
##
## "Points" are SDL window units. "Logical px" are nimvcl units: points divided
## by `coordScale`. The render scale (device px per logical px) is `scale`.
## Both come from `computeScales`: on Wayland and macOS the compositor already
## scales points (coordScale = userZoom); on X11 and Windows points are device
## pixels, so the display content scale goes into coordScale.

import std/[strutils, math, dynlib]
import sdl3 except Color, Cursor
from sdl3_image import nil
import ../graphics/[geometry, image]
import ./sdlutil

export sdl3.Window, sdl3.Renderer

type
  PlatformWindow* = ref object
    window*: Window
    renderer*: Renderer
    owned*: bool               ## destroy window and renderer in `destroy`
    forcedScale*: float32      ## 0 = use the real pixel density
    userZoom*: float32         ## extra application zoom on top of the display scale
    fCoordScale, fScale: float32   ## cached by `refreshScale`
    fKeyForced, fKeyZoom: float32  ## `forcedScale` / `userZoom` the cache was built for
    textInputOn: bool
    popup*: bool               ## created through `createPlatformPopup`
    popupFallback*: bool       ## a popup emulated with a borderless top-level window
    fIcon: Image               ## last icon passed to SDL, which has no getter
    backbuf: Texture           ## persistent render target (partial repaints), device px
    bbRetry: bool               ## one more attempt after an allocation failure
    bbW, bbH: cint             ## size the backbuffer was last (re)built for

func computeScales*(displayScale, pixelDensity, forcedScale,
                    userZoom: float32): tuple[coordScale, scale: float32] =
  ## Points per logical px (`coordScale`) and device px per logical px
  ## (`scale`) from SDL's window display scale and pixel density. A
  ## `forcedScale` > 0 fixes the render scale (and ignores `userZoom`).
  let pd = if pixelDensity > 0: pixelDensity else: 1'f32
  let ds = if displayScale > 0: displayScale else: pd
  let uz = if userZoom > 0: userZoom else: 1'f32
  if forcedScale > 0:
    (coordScale: forcedScale / pd, scale: forcedScale)
  else:
    let cs = (ds / pd) * uz
    (coordScale: cs, scale: cs * pd)

proc isWaylandDriver*(): bool = $getCurrentVideoDriver() == "wayland"

proc compositorScales(): bool =
  ## True when window points are already scaled by the compositor (Wayland,
  ## macOS), false when points are device pixels (X11, Windows).
  when defined(macosx): true
  else: isWaylandDriver()

proc expectedCoordScale(display: DisplayID, forcedScale, userZoom: float32): float32 =
  ## The `coordScale` a window on `display` will get (before it exists).
  let d = if display != 0: float32(getDisplayContentScale(display)) else: 0'f32
  let ds = if d > 0: d else: 1'f32
  let pd = if compositorScales(): ds else: 1'f32
  computeScales(ds, pd, forcedScale, userZoom).coordScale

proc pointSize*(w: PlatformWindow): tuple[w, h: int] =
  var a, b: cint
  discard getWindowSize(w.window, a, b)
  (int(a), int(b))

proc pixelSize*(w: PlatformWindow): tuple[w, h: int] =
  var a, b: cint
  discard getWindowSizeInPixels(w.window, a, b)
  (int(a), int(b))

proc refreshScale*(w: PlatformWindow) =
  ## Re-reads the display scale and pixel density of the window and recomputes
  ## `coordScale` and `scale` (after creation, a scale event, or a change of
  ## `forcedScale` / `userZoom`).
  var ds, pd = 0'f32
  if w.window != nil:
    ds = float32(getWindowDisplayScale(w.window))
    pd = float32(getWindowPixelDensity(w.window))
    if pd <= 0:
      let (pw, _) = w.pixelSize
      let (lw, _) = w.pointSize
      if lw > 0 and pw > 0: pd = float32(pw) / float32(lw)
  if pd <= 0: pd = 1'f32
  (w.fCoordScale, w.fScale) = computeScales(ds, pd, w.forcedScale, w.userZoom)
  w.fKeyForced = w.forcedScale
  w.fKeyZoom = w.userZoom

proc ensureScale(w: PlatformWindow) {.inline.} =
  ## Rebuilds the cache when it was never built or `forcedScale` / `userZoom`
  ## were changed directly.
  if w.fScale <= 0 or w.fCoordScale <= 0 or w.fKeyForced != w.forcedScale or
     w.fKeyZoom != w.userZoom:
    w.refreshScale()

proc coordScale*(w: PlatformWindow): float32 =
  ## Window points per logical px.
  w.ensureScale()
  if w.fCoordScale > 0: w.fCoordScale else: 1'f32

proc scale*(w: PlatformWindow): float32 =
  ## Device pixels per logical pixel.
  w.ensureScale()
  if w.fScale > 0: w.fScale else: 1'f32

proc wrapWindow*(window: Window, renderer: Renderer): PlatformWindow =
  ## Wraps a window and renderer owned by the caller (host mode).
  result = PlatformWindow(window: window, renderer: renderer, owned: false,
                          userZoom: 1'f32)
  result.refreshScale()

proc setLogicalSize*(w: PlatformWindow, lw, lh: float32) =
  let s = w.coordScale
  discard setWindowSize(w.window, cint(round(max(lw * s, 1'f32))),
                        cint(round(max(lh * s, 1'f32))))

proc createPlatformWindow*(title: string, logicalW, logicalH: float32,
                           resizable, borderless, stayOnTop: bool,
                           forcedScale: float32 = 0,
                           userZoom: float32 = 1'f32): PlatformWindow =
  ## Creates a hidden high-density window with a vsynced renderer.
  let initCoord = expectedCoordScale(getPrimaryDisplay(), forcedScale, userZoom)
  var flags = WINDOW_HIGH_PIXEL_DENSITY or WINDOW_HIDDEN
  if resizable: flags = flags or WINDOW_RESIZABLE
  if borderless: flags = flags or WINDOW_BORDERLESS
  if stayOnTop: flags = flags or WINDOW_ALWAYS_ON_TOP
  let w = createWindow(title.cstring, cint(round(max(logicalW * initCoord, 1'f32))),
                       cint(round(max(logicalH * initCoord, 1'f32))), flags)
  if w == nil: raise newException(IOError, "createWindow: " & sdlError())
  let r = createRenderer(w, nil)
  if r == nil:
    let e = sdlError()
    destroyWindow(w)
    raise newException(IOError, "createRenderer: " & e)
  discard setRenderVSync(r, 1)
  result = PlatformWindow(window: w, renderer: r, owned: true, forcedScale: forcedScale,
                          userZoom: (if userZoom > 0: userZoom else: 1'f32))
  result.refreshScale()
  if abs(result.coordScale - initCoord) > 0.001'f32:
    result.setLogicalSize(logicalW, logicalH)

proc dropBackbuffer*(w: PlatformWindow) =
  ## Frees the backbuffer texture (the next `ensureBackbuffer` rebuilds it).
  if w.backbuf != nil:
    destroyTexture(w.backbuf)
    w.backbuf = nil
  w.bbRetry = false
  w.bbW = 0
  w.bbH = 0

proc recreateRenderer*(w: PlatformWindow) =
  ## Replaces the renderer of an owned window after
  ## `SDL_EVENT_RENDER_DEVICE_LOST`. The `RenderContext` bound to the old
  ## renderer must be closed BEFORE this. Raises `IOError` when SDL cannot create
  ## a renderer; the window then has none, and this can be called again.
  doAssert w.owned, "recreateRenderer: the host app owns this renderer"
  w.dropBackbuffer()
  if w.renderer != nil:
    destroyRenderer(w.renderer)
    w.renderer = nil
  let r = createRenderer(w.window, nil)
  if r == nil: raise newException(IOError, "createRenderer: " & sdlError())
  discard setRenderVSync(r, 1)
  w.renderer = r

proc destroy*(w: PlatformWindow) =
  ## Destroys the renderer, then the window (when owned). The RenderContext
  ## bound to the renderer must be closed BEFORE this.
  if w.window == nil: return
  w.dropBackbuffer()
  if w.owned:
    if w.renderer != nil: destroyRenderer(w.renderer)
    destroyWindow(w.window)
  w.renderer = nil
  w.window = nil

func id*(w: PlatformWindow): uint32 =
  if w.window == nil: 0'u32 else: uint32(getWindowID(w.window))

proc toLogical*(w: PlatformWindow, points: float32): float32 =
  points / w.coordScale

proc logicalSize*(w: PlatformWindow): SizeF =
  let (a, b) = w.pointSize
  sizeF(float32(a) / w.coordScale, float32(b) / w.coordScale)

proc setTitle*(w: PlatformWindow, title: string) =
  discard setWindowTitle(w.window, title.cstring)

proc setIcon*(w: PlatformWindow, img: Image) =
  ## The window icon (the title bar / task bar picture). Failure is ignored: a
  ## platform without window icons (Wayland without the protocol) keeps its own.
  if w.window != nil and img != nil:
    w.fIcon = img
    discard setWindowIcon(w.window, img.surface)

func icon*(w: PlatformWindow): Image = w.fIcon
  ## The icon last requested with `setIcon`, nil when none was.

proc maximize*(w: PlatformWindow): bool =
  ## Asks the window manager to maximize the window (it must be resizable).
  ## Waits for the answer; false when the platform does not support it.
  result = maximizeWindow(w.window)
  if result: discard syncWindow(w.window)

proc minimize*(w: PlatformWindow): bool =
  ## Minimizes (iconifies) the window; false when the platform does not support it.
  result = minimizeWindow(w.window)
  if result: discard syncWindow(w.window)

proc restore*(w: PlatformWindow): bool =
  ## Undoes `maximize` / `minimize`; false when the platform does not support it.
  result = restoreWindow(w.window)
  if result: discard syncWindow(w.window)

proc isMaximized*(w: PlatformWindow): bool =
  w.window != nil and (getWindowFlags(w.window) and WINDOW_MAXIMIZED) != 0

proc isMinimized*(w: PlatformWindow): bool =
  w.window != nil and (getWindowFlags(w.window) and WINDOW_MINIMIZED) != 0

proc setMinSize*(w: PlatformWindow, lw, lh: float32) =
  ## The smallest size the window manager lets the user resize to (logical
  ## units; 0 = no limit).
  let s = w.coordScale
  discard setWindowMinimumSize(w.window, cint(ceil(max(lw, 0'f32) * s)),
                               cint(ceil(max(lh, 0'f32) * s)))

proc setMaxSize*(w: PlatformWindow, lw, lh: float32) =
  ## The largest size the window manager lets the user resize to (logical
  ## units; 0 = no limit).
  let s = w.coordScale
  discard setWindowMaximumSize(w.window, cint(floor(max(lw, 0'f32) * s)),
                               cint(floor(max(lh, 0'f32) * s)))

proc show*(w: PlatformWindow) = discard showWindow(w.window)
proc hide*(w: PlatformWindow) = discard hideWindow(w.window)
type SdlEnvironment = distinct pointer
{.push cdecl, dynlib: LibName.}
proc sdlEnvironment(): SdlEnvironment {.importc: "SDL_GetEnvironment".}
proc setSdlVariable(env: SdlEnvironment, name, value: cstring, overwrite: bool): bool
  {.importc: "SDL_SetEnvironmentVariable".}
proc unsetSdlVariable(env: SdlEnvironment, name: cstring): bool
  {.importc: "SDL_UnsetEnvironmentVariable".}
{.pop.}

proc setActivationToken*(token: string) =
  ## The token SDL gives the Wayland compositor with the next window it shows;
  ## "" for none. SDL reads its own copy of the environment, made when it starts,
  ## so `putEnv` would not reach it.
  if token.len > 0:
    discard setSdlVariable(sdlEnvironment(), "XDG_ACTIVATION_TOKEN", token.cstring, true)
  else: discard unsetSdlVariable(sdlEnvironment(), "XDG_ACTIVATION_TOKEN")

proc raiseWindow*(w: PlatformWindow) = discard sdl3.raiseWindow(w.window)

proc setOpacity*(w: PlatformWindow, v: float32) = discard setWindowOpacity(w.window, v)

proc setFullScreen*(w: PlatformWindow, v: bool): bool =
  ## Fills the display without changing its mode, or goes back. Waits for the
  ## answer; false when the platform does not support it.
  result = setWindowFullscreen(w.window, v)
  if result: discard syncWindow(w.window)

proc isFullScreen*(w: PlatformWindow): bool =
  w.window != nil and (getWindowFlags(w.window) and WINDOW_FULLSCREEN) != 0

when defined(windows):
  type LongPtr = int          # LONG_PTR
  proc getStyle(h: pointer, index: cint): LongPtr {.stdcall, dynlib: "user32",
    importc: (when sizeof(int) == 8: "GetWindowLongPtrW" else: "GetWindowLongW").}
  proc setStyle(h: pointer, index: cint, v: LongPtr): LongPtr {.stdcall, dynlib: "user32",
    importc: (when sizeof(int) == 8: "SetWindowLongPtrW" else: "SetWindowLongW").}
  proc setWindowPos(h, after: pointer, x, y, cx, cy: cint, flags: cuint): cint
    {.stdcall, dynlib: "user32", importc: "SetWindowPos".}

proc setTitleButtons*(w: PlatformWindow, minimize, maximize: bool) =
  ## Which of the minimise / maximise buttons the title bar has (Windows; elsewhere
  ## the window manager decides and this does nothing). SDL sets the style again
  ## with the border, the resizing and full screen: call it after those.
  when defined(windows):
    const
      GwlStyle = -16.cint
      MinBox = 0x20000
      MaxBox = 0x10000
      FrameChanged = 0x37.cuint     # NOSIZE, NOMOVE, NOZORDER, NOACTIVATE, FRAMECHANGED
    let h = getPointerProperty(getWindowProperties(w.window),
                               PROP_WINDOW_WIN32_HWND_POINTER.cstring, nil)
    if h == nil: return
    let old = getStyle(h, GwlStyle)
    var v = if minimize: old or MinBox else: old and not MinBox
    v = if maximize: v or MaxBox else: v and not MaxBox
    if v == old: return
    discard setStyle(h, GwlStyle, v)
    discard setWindowPos(h, nil, 0, 0, 0, 0, FrameChanged)

proc flash*(w: PlatformWindow, on: bool): bool =
  ## Marks the window's taskbar entry until the window gets the focus (or takes
  ## the mark away); false when the platform does not support it.
  flashWindow(w.window, if on: FLASH_UNTIL_FOCUSED else: FLASH_CANCEL)

type
  TaskbarState* = enum
    ## What a window's taskbar button says about a task that is running.
    tsNone, tsIndeterminate, tsNormal, tsPaused, tsError

  SetProgressState = proc(w: Window, state: ProgressState): bool {.cdecl, raises: [], gcsafe.}
  SetProgressValue = proc(w: Window, value: cfloat): bool {.cdecl, raises: [], gcsafe.}

var
  progressLoaded: bool
  setProgressState: SetProgressState
  setProgressValue: SetProgressValue

proc loadProgress(): bool =
  ## SDL has these since 3.4 only. Used through the binding, they would stop the
  ## program from starting with an older SDL.
  if not progressLoaded:
    progressLoaded = true
    let lib = when defined(macosx): loadLib()         # linked, see nim.cfg
              else: loadLib(LibName)
    if lib != nil:                                    # stays loaded: SDL is in use
      setProgressState = cast[SetProgressState](lib.symAddr("SDL_SetWindowProgressState"))
      setProgressValue = cast[SetProgressValue](lib.symAddr("SDL_SetWindowProgressValue"))
  setProgressState != nil and setProgressValue != nil

proc setTaskbarProgress*(w: PlatformWindow, state: TaskbarState, value: float32): bool =
  ## Shows `value` (0 .. 1) on the window's taskbar button; false when SDL or the
  ## platform cannot.
  if not loadProgress(): return false
  let st = case state
           of tsNone: PROGRESS_STATE_NONE
           of tsIndeterminate: PROGRESS_STATE_INDETERMINATE
           of tsNormal: PROGRESS_STATE_NORMAL
           of tsPaused: PROGRESS_STATE_PAUSED
           of tsError: PROGRESS_STATE_ERROR
  if state notin {tsNone, tsIndeterminate} and not setProgressValue(w.window, value): return false
  setProgressState(w.window, st)

proc setBordered*(w: PlatformWindow, v: bool) = discard setWindowBordered(w.window, v)
proc setResizable*(w: PlatformWindow, v: bool) = discard setWindowResizable(w.window, v)
proc setStayOnTop*(w: PlatformWindow, v: bool) = discard setWindowAlwaysOnTop(w.window, v)

proc setPosition*(w: PlatformWindow, x, y: int) =
  discard setWindowPosition(w.window, cint(x), cint(y))

proc position*(w: PlatformWindow): tuple[x, y: int] =
  var a, b: cint
  discard getWindowPosition(w.window, a, b)
  (int(a), int(b))

proc centerOnScreen*(w: PlatformWindow) =
  discard setWindowPosition(w.window, cint(WINDOWPOS_CENTERED),
                            cint(WINDOWPOS_CENTERED))

proc centerOn*(w, other: PlatformWindow) =
  ## Centers `w` over `other` (points).
  let (ox, oy) = other.position
  let (ow, oh) = other.pointSize
  let (sw, sh) = w.pointSize
  w.setPosition(ox + (ow - sw) div 2, oy + (oh - sh) div 2)

proc setModalFor*(w, parent: PlatformWindow) =
  ## Makes `w` a modal child of `parent` for the window manager (best effort;
  ## unsupported on some platforms and ignored there).
  discard setWindowParent(w.window, parent.window)
  discard setWindowModal(w.window, true)

proc clearModal*(w: PlatformWindow) =
  discard setWindowModal(w.window, false)
  discard setWindowParent(w.window, nil)

proc startTextInput*(w: PlatformWindow) =
  if not w.textInputOn:
    discard sdl3.startTextInput(w.window)
    w.textInputOn = true

proc stopTextInput*(w: PlatformWindow) =
  if w.textInputOn:
    discard sdl3.stopTextInput(w.window)
    w.textInputOn = false

proc setTextInputArea*(w: PlatformWindow, r: RectF) =
  ## IME candidate/composition area, in logical px of the window.
  let s = w.coordScale
  var rc = Rect(x: cint(r.x * s), y: cint(r.y * s), w: cint(r.w * s), h: cint(r.h * s))
  discard sdl3.setTextInputArea(w.window, addr rc, 0)

proc present*(w: PlatformWindow) = discard renderPresent(w.renderer)

# --------------------------------------------------------------- backbuffer

proc hasBackbuffer*(w: PlatformWindow): bool = w.backbuf != nil

when defined(nimvclBackbufferTest):
  var backbufferFailures*: int

proc allocateBackbuffer(renderer: Renderer, pw, ph: cint): Texture =
  when defined(nimvclBackbufferTest):
    if backbufferFailures > 0:
      dec backbufferFailures
      return nil
  result = createTexture(renderer, PIXELFORMAT_ARGB8888, TEXTUREACCESS_TARGET, pw, ph)

proc ensureBackbuffer*(w: PlatformWindow): bool =
  ## Makes sure a render-target texture the size of the window's output exists.
  ## True when it was (re)created, i.e. its content is undefined and the caller
  ## must repaint everything. When the renderer cannot make target textures
  ## `hasBackbuffer` stays false and the caller paints straight to the window.
  ## The renderer's current target must be the window.
  var pw, ph: cint
  discard getCurrentRenderOutputSize(w.renderer, pw, ph)
  if pw <= 0 or ph <= 0: return false
  # Retry on the next paint, then use direct painting until resize/reset
  # for renderers without target texture support.
  let sameSize = pw == w.bbW and ph == w.bbH
  if sameSize and not w.bbRetry: return false
  w.dropBackbuffer()
  w.bbW = pw
  w.bbH = ph
  w.backbuf = allocateBackbuffer(w.renderer, pw, ph)
  w.bbRetry = w.backbuf == nil and not sameSize
  if w.backbuf != nil:
    discard setTextureBlendMode(w.backbuf, BLENDMODE_NONE)
    discard setTextureScaleMode(w.backbuf, SCALEMODE_NEAREST)
  w.backbuf != nil

proc beginBackbuffer*(w: PlatformWindow) =
  ## Directs drawing into the backbuffer.
  discard setRenderTarget(w.renderer, w.backbuf)

proc endBackbuffer*(w: PlatformWindow) =
  ## Back to the window, then copies the whole backbuffer onto it (no
  ## blending). Does not present.
  discard setRenderTarget(w.renderer, nil)
  discard setRenderClipRect(w.renderer, nil)
  discard renderTexture(w.renderer, w.backbuf, nil, nil)

proc drawDebugRects*(w: PlatformWindow, rects: openArray[tuple[x, y, w, h: int]]) =
  ## Debug overlay on the window (not the backbuffer): a translucent red fill
  ## and an outline around each device-pixel rect. Gone with the next frame.
  discard setRenderDrawBlendMode(w.renderer, BLENDMODE_BLEND)
  for r in rects:
    var f = FRect(x: r.x.float32, y: r.y.float32, w: r.w.float32, h: r.h.float32)
    discard setRenderDrawColor(w.renderer, 255, 0, 0, 48)
    discard renderFillRect(w.renderer, f)
    discard setRenderDrawColor(w.renderer, 255, 0, 0, 255)
    discard renderRect(w.renderer, f)

proc rendererName*(w: PlatformWindow): string = $getRendererName(w.renderer)

proc writeImage*(w: PlatformWindow, path: string): bool =
  ## Reads back the renderer's current frame (call after drawing, before
  ## present) and writes it to `path`: a PNG when the name ends in `.png`
  ## (case-insensitive), a BMP otherwise. Used for headless screenshots.
  let s = renderReadPixels(w.renderer, nil)
  if s == nil: return false
  result =
    if path.toLowerAscii.endsWith(".png"): sdl3_image.savePNG(s, path.cstring)
    else: saveBMP(s, path.cstring)
  destroySurface s

proc writeBmp*(w: PlatformWindow, path: string): bool =
  ## Same as `writeImage` (kept for compatibility; the format follows the
  ## file extension).
  w.writeImage(path)

# ------------------------------------------------------------------ popups

type PopupStyle* = enum psMenu, psTooltip

proc createPlatformPopup*(parent: PlatformWindow, offX, offY, logicalW, logicalH: float32,
                          style: PopupStyle, forcedScale: float32 = 0,
                          focusable = true): PlatformWindow =
  ## Creates a hidden popup window (SDL_CreatePopupWindow: `xdg_popup` on
  ## Wayland, an override-redirect window on X11) at (`offX`, `offY`) logical px
  ## from the top-left of `parent`'s client area. When the video driver cannot
  ## make popups (for example `offscreen`) it falls back to a borderless,
  ## always-on-top, utility top-level window at the same place
  ## (`popupFallback` is set); tooltips are then also not focusable. The popup
  ## inherits the parent's `forcedScale` (unless one is given) and `userZoom`.
  ## A menu that is not `focusable` leaves the keyboard focus (and the input
  ## method) with `parent`: keys and text then arrive on the parent window.
  let fs = parent.coordScale
  # Offsets are parent-relative. Dimensions use the popup's own scale
  # at the parent's pixel density (device pixels per window point).
  let sizeScale = if forcedScale > 0: forcedScale * fs / parent.scale else: fs
  let w = cint(round(max(logicalW * sizeScale, 1'f32)))
  let h = cint(round(max(logicalH * sizeScale, 1'f32)))
  var kind = if style == psMenu: WINDOW_POPUP_MENU else: WINDOW_TOOLTIP
  if not focusable: kind = kind or WINDOW_NOT_FOCUSABLE
  var win = createPopupWindow(parent.window, cint(round(offX * fs)), cint(round(offY * fs)), w, h,
                              kind or WINDOW_HIGH_PIXEL_DENSITY or WINDOW_HIDDEN)
  var fallback = false
  if win == nil:
    fallback = true
    var flags = WINDOW_HIGH_PIXEL_DENSITY or WINDOW_HIDDEN or WINDOW_BORDERLESS or
                WINDOW_ALWAYS_ON_TOP or WINDOW_UTILITY
    if style == psTooltip or not focusable: flags = flags or WINDOW_NOT_FOCUSABLE
    win = createWindow("", w, h, flags)
    if win == nil: raise newException(IOError, "createPopup: " & sdlError())
    var px, py: cint
    discard getWindowPosition(parent.window, px, py)
    discard setWindowPosition(win, px + cint(round(offX * fs)), py + cint(round(offY * fs)))
  let r = createRenderer(win, nil)
  if r == nil:
    let e = sdlError()
    destroyWindow(win)
    raise newException(IOError, "createRenderer: " & e)
  discard setRenderVSync(r, 1)
  result = PlatformWindow(window: win, renderer: r, owned: true,
                          forcedScale: (if forcedScale > 0: forcedScale else: parent.forcedScale),
                          userZoom: parent.userZoom, popup: true, popupFallback: fallback)
  result.refreshScale()

proc keyboardFocusId*(): uint32 =
  ## ID of the window with keyboard focus, 0 when none.
  let w = getKeyboardFocus()
  if w == nil: 0'u32 else: uint32(getWindowID(w))

proc clampToDisplay*(w: PlatformWindow, r: RectF): RectF =
  ## Moves (and, if needed, shrinks) the screen rect `r` (logical px, the
  ## coordinates `position` reports) so that it lies inside the usable area of
  ## the display that holds most of it, or the nearest one. `r` is returned as
  ## it is when SDL knows no display (and on Wayland, where positions mean
  ## nothing to a client).
  result = r
  if isWaylandDriver() or w.window == nil: return
  let s = w.coordScale
  var pr = Rect(x: cint(r.x * s), y: cint(r.y * s), w: cint(max(r.w * s, 1)),
                h: cint(max(r.h * s, 1)))
  let id = getDisplayForRect(addr pr)
  var b: Rect
  if id == 0 or not getDisplayUsableBounds(id, b): return
  let bx = float32(b.x) / s
  let by = float32(b.y) / s
  let bw = float32(b.w) / s
  let bh = float32(b.h) / s
  if bw <= 0 or bh <= 0: return
  result.w = min(r.w, bw)
  result.h = min(r.h, bh)
  result.x = clamp(r.x, bx, bx + bw - result.w)
  result.y = clamp(r.y, by, by + bh - result.h)

proc displayUsableBounds*(w: PlatformWindow): tuple[ok: bool, x, y, w, h: float32] =
  ## Usable area of the display `w` is on, in global window points.
  var r: Rect
  if not getDisplayUsableBounds(getDisplayForWindow(w.window), r): return
  (true, float32(r.x), float32(r.y), float32(r.w), float32(r.h))

proc allDisplayUsableBounds*(forcedScale, userZoom: float32): seq[RectF] =
  ## Usable areas of all current displays, in the logical px that place a new
  ## window (it starts with the scale of the primary display).
  result = @[]
  var count: cint = 0
  let ids = getDisplays(count)
  if ids == nil: return
  defer: sdlFree(ids)
  let cs = expectedCoordScale(getPrimaryDisplay(), forcedScale, userZoom)
  for i in 0 ..< int(count):
    var r = Rect()
    if getDisplayUsableBounds(ids[i], r) and r.w > 0 and r.h > 0:
      result.add rectF(float32(r.x) / cs, float32(r.y) / cs, float32(r.w) / cs,
                       float32(r.h) / cs)

func clampWindowRect*(wx, wy, ww, wh, bx, by, bw, bh,
                      top, left, bottom, right: int): tuple[x, y, w, h: int] =
  ## Clamps a window's client rect `(wx, wy, ww, wh)` (in global window points)
  ## so its outer frame including `(top, left, bottom, right)` borders fits
  ## inside the usable display rect `(bx, by, bw, bh)`.
  let maxW = max(bw - left - right, 1)
  let maxH = max(bh - top - bottom, 1)
  let cw = min(max(ww, 1), maxW)
  let ch = min(max(wh, 1), maxH)
  let minX = bx + left
  let maxX = max(minX, bx + bw - right - cw)
  let minY = by + top
  let maxY = max(minY, by + bh - bottom - ch)
  (clamp(wx, minX, maxX), clamp(wy, minY, maxY), cw, ch)

proc clampToDisplay*(w: PlatformWindow): bool =
  ## Keeps a non-maximized window (including its title bar and borders) inside
  ## its display's usable area — e.g. when Windows HiDPI scaling enlarges a
  ## window beyond the monitor. Returns true when the size or position changed.
  if w.window == nil or w.popup or w.isMaximized or w.isMinimized: return false
  let drv = $getCurrentVideoDriver()
  if drv in ["wayland", "offscreen", "dummy"]: return false
  let b = w.displayUsableBounds
  if not b.ok or b.w <= 0 or b.h <= 0: return false
  var wx, wy, ww, wh, top, left, bottom, right: cint
  if not getWindowPosition(w.window, wx, wy): return false
  if not getWindowSize(w.window, ww, wh): return false
  discard getWindowBordersSize(w.window, top, left, bottom, right)
  let c = clampWindowRect(int(wx), int(wy), int(ww), int(wh),
                          int(b.x), int(b.y), int(b.w), int(b.h),
                          int(top), int(left), int(bottom), int(right))
  if c.w != int(ww) or c.h != int(wh):
    discard setWindowSize(w.window, cint(c.w), cint(c.h))
    result = true
  if c.x != int(wx) or c.y != int(wy):
    discard setWindowPosition(w.window, cint(c.x), cint(c.y))
    result = true

proc primaryScreenArea*(forcedScale, userZoom: float32): tuple[ok: bool, w, h: int] =
  ## Usable area of the primary display in logical px for a window with the
  ## given `forcedScale` / `userZoom`; ok = false when SDL knows no display.
  let id = getPrimaryDisplay()
  if id == 0: return
  var r: Rect
  if not getDisplayUsableBounds(id, r): return
  if r.w <= 0 or r.h <= 0: return
  let cs = expectedCoordScale(id, forcedScale, userZoom)
  (true, int(float32(r.w) / cs), int(float32(r.h) / cs))
