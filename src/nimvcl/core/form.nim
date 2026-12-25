## `Form`: a top-level window. It is a `Container` (children are laid out in
## its client area), and owns one SDL window, renderer and `RenderContext`,
## created lazily on first `show`.
##
## The form's input router/painter is a `UiRoot` (`form.ui`), which is the
## `RootHost` of the tree. (A Form cannot inherit from both Container and
## RootHost, so the form owns its host instead of being one.)
##
## Registry: forms register themselves while they own a window. `Application`
## (application.nim) drives the event loop; the two are linked through
## `modalLoopProc` / `terminateProc`, which application.nim installs.
##
## Closing: `close()` runs `onCloseQuery`, then `onClose` (which may change
## the `CloseAction`): `caHide` hides, `caFree` frees the window (the form can
## be shown again later), `caNone` aborts. Closing the main form ends the
## application, after the other open forms were closed the same way (a form
## that stays open, e.g. by a veto in its `onCloseQuery`, cancels the close of
## the main form). `caFree` fires `onHide` like `caHide`. A modal form that is
## closed gets `mrCancel` unless a result was set.
##
## Window state: `windowState` (wsNormal, wsMinimized, wsMaximized) and
## `maximize` / `minimize` / `restore`. Before the window exists, and while it
## is hidden, the state is only remembered and applied when the form is shown;
## it is kept when the window is released (`caFree`) and applied again on the
## next show. A platform without window states (some headless drivers) keeps the
## requested value without changing the window.
##
## `onCreate` fires once, when the form is fully constructed: at the end of the
## constructor of a form made with the `form` macro or `loadForm`, and after
## `loadNfm` / `loadNfmFile` built the tree. That is before the form has a
## window, so before the first `onShow`. A form built with `newForm` by hand
## fires it with `notifyCreated`.
##
## Freeing order (UI thread): RenderContext.close, renderer, window.

import std/[os, math, sets, strutils]
import ../graphics/[context, image]
import ../graphics/geometry
import ../platform/[window, events]
import ./component, ./control, ./input, ./timer
export input, TaskbarState

type
  CloseAction* = enum caNone, caHide, caFree
  ModalResult* = enum
    mrNone, mrOk, mrCancel, mrAbort, mrRetry, mrIgnore, mrYes, mrNo, mrClose
  FormPosition* = enum poDesigned, poScreenCenter, poMainFormCenter
  FormStyle* = enum fsNormal, fsStayOnTop
  WindowState* = enum wsNormal, wsMinimized, wsMaximized
  BorderIcon* = enum biMinimize, biMaximize
  BorderIcons* = set[BorderIcon]

  FormCloseEvent* = proc(sender: Form, action: var CloseAction)
  FormCloseQueryEvent* = proc(sender: Form, canClose: var bool)
  FormDropFilesEvent* = proc(sender: Form, files: seq[string])
  FormDropTextEvent* = proc(sender: Form, text: string)

  Form* = ref object of Container
    fUi: UiRoot
    fShown, fModal, fClosing: bool
    fModalResult: ModalResult
    fOwner: Form                 ## the form a modal form is owned by / centred on
    menuBar*: Control            ## the form's `MainMenu` (set by controls/menus.nim)
    popupMenus*: seq[RootRef]    ## `PopupMenu`s attached to controls of this form (menus.nim)
    fPosition: FormPosition
    fBorderStyle: BorderStyle
    fFormStyle: FormStyle
    fBorderIcons: BorderIcons
    fOpacity: float32
    fFullScreen: bool
    fTaskbarState: TaskbarState  ## kept for a window made later
    fTaskbarValue: float32
    fIcon: Image                 ## the window icon (nil: the platform's default)
    fWindowState: WindowState    ## requested state (applied when the window is shown)
    fStateNative: bool           ## the platform accepted the last state request
    fNormalBounds: RectF         ## last bounds while normal (not maximized/full screen)
    fHasNormalBounds: bool
    fFirstShown: bool
    fCreated: bool
    fDropActive: bool
    fDropBatch, fDropLines: seq[string]
    fDropPos: PointF
    onCreate*: NotifyEvent       ## once, after construction (see `notifyCreated`)
    onShow*, onHide*, onActivate*, onDeactivate*: NotifyEvent
    onClose*: FormCloseEvent
    onCloseQuery*: FormCloseQueryEvent
    onDropFiles*: FormDropFilesEvent
    onDropText*: FormDropTextEvent

var
  gForms: seq[Form]            # forms that currently own a window
  gMainForm: Form
  gModals: seq[Form]           # active modal forms, innermost last
  gGates: int                  # nested modal states without a form (beginModalState)
  gActive: Form
  gForcedScale: float32
  gUserZoom = 1'f32
  modalLoopProc*: proc(f: Form)   ## installed by application.nim
  terminateProc*: proc()          ## installed by application.nim
  stayAliveProc*: proc(): bool    ## installed by application.nim
  closePopupsProc*: proc(f: Form) ## installed by popup.nim; closes `f`'s popups (nil: all)

# --------------------------------------------------------------- registry

proc openForms*(): seq[Form] = gForms
  ## Forms that currently own a window.
proc mainForm*(): Form = gMainForm

proc applyIcon(f: Form) =
  ## Gives the window its effective icon: the form's own, else the main form's.
  ## `fIcon` is left alone, so an inherited icon is never read back or saved.
  if f.fUi.win == nil: return
  let icon = if f.fIcon != nil: f.fIcon
             elif gMainForm != nil: gMainForm.fIcon
             else: nil
  if icon != nil: f.fUi.win.setIcon(icon)   # SDL cannot remove an icon

proc applyInheritedIcons() =
  ## After the main form or its icon changed.
  for f in gForms:
    if f.fIcon == nil: f.applyIcon()

proc setMainForm*(f: Form) =
  gMainForm = f
  applyInheritedIcons()

proc activeForm*(): Form = gActive
proc modalForm*(): Form =
  ## Innermost modal form, or nil.
  if gModals.len > 0: gModals[^1] else: nil

proc findForm*(windowId: uint32): Form =
  if windowId == 0: return nil
  for f in gForms:
    if f.fUi.win != nil and f.fUi.win.id == windowId: return f

proc acceptsInput*(f: Form): bool =
  ## False while another form is modal, or while a form-less modal state
  ## (`beginModalState`) is active.
  gGates == 0 and (gModals.len == 0 or gModals[^1] == f)

proc modalActive*(): bool =
  ## True while any modal form or form-less modal state (`beginModalState`) is
  ## active.
  gGates > 0 or gModals.len > 0

proc beginModalState*() =
  ## Gates the input of every form (a nested loop with no form of its own, e.g.
  ## waiting for a native file dialog). Pair with `endModalState`; prefer
  ## `runModalLoop` (application.nim), which does both. If the setup raises
  ## (a popup's close handler), the gate is rolled back.
  inc gGates
  try:
    if closePopupsProc != nil: closePopupsProc(nil)
    for f in openForms(): f.fUi.cancelInteraction()   # their button release will not arrive
  except CatchableError, Defect:
    if gGates > 0: dec gGates
    raise

proc endModalState*() =
  if gGates > 0: dec gGates
  for f in openForms(): f.fUi.refreshHover()

proc resetModalState*() =
  ## Forgets every modal form and gate (application shutdown).
  for f in gModals:
    f.fModal = false
    f.fOwner = nil
  gModals.setLen 0
  gGates = 0
  gActive = nil

func modalOwner*(f: Form): Form = f.fOwner
  ## The form a modal form is owned by (set by `showModal`), else nil.

func ui*(f: Form): UiRoot = f.fUi
func ctx*(f: Form): RenderContext = f.fUi.ctx
func win*(f: Form): PlatformWindow = f.fUi.win
func hasWindow*(f: Form): bool = f.fUi.win != nil

proc windowOrigin*(f: Form): PointF =
  ## Where the form's client area is on the screen, in logical px. Wayland does
  ## not tell; it is (0, 0) there.
  if not f.hasWindow: return pointF(0, 0)
  let (x, y) = f.win.position
  pointF(f.win.toLogical(float32(x)), f.win.toLogical(float32(y)))

func hasNormalBounds*(f: Form): bool = f.fHasNormalBounds
  ## True once the form has recorded its normal (unmaximized) bounds.

func normalBounds*(f: Form): RectF =
  ## The last recorded bounds while in `wsNormal` and not full screen.
  if f.fHasNormalBounds: f.fNormalBounds
  else: rectF(f.left, f.top, f.width, f.height)

proc recordNormalBounds*(f: Form)

# ------------------------------------------------------------ construction

proc initForm*(f: Form, owner: Component = nil) =
  ## For subclass constructors.
  f.initContainer(owner)
  f.fUi = newUiRoot(f)
  f.fUi.hidden = true
  f.fUi.rootGetsMouse = true
  f.fUi.autoSizeRoot = true
  f.fPosition = poScreenCenter
  f.fBorderIcons = {biMinimize, biMaximize}
  f.fOpacity = 1
  Control(f).caption = "Form"
  f.setBounds(0, 0, 640, 480)

proc newForm*(owner: Component = nil, width = 640'f32, height = 480'f32): Form =
  new result
  result.initForm(owner)
  result.setBounds(0, 0, width, height)

# --------------------------------------------------------------- properties

method `caption=`*(f: Form, v: string) =
  ## Also sets the window title. (Overrides `Control.caption=`, so it applies
  ## through a `Control` reference too.)
  procCall `caption=`(Control(f), v)
  if f.fUi.win != nil: f.fUi.win.setTitle(v)

func position*(f: Form): FormPosition = f.fPosition
proc `position=`*(f: Form, v: FormPosition) = f.fPosition = v

proc applyBorderIcons(f: Form) =
  if f.fUi.win != nil and f.fBorderStyle != bsNone and not f.fFullScreen:
    f.fUi.win.setTitleButtons(biMinimize in f.fBorderIcons,
                              biMaximize in f.fBorderIcons and f.fBorderStyle == bsSizeable)

func borderIcons*(f: Form): BorderIcons = f.fBorderIcons
proc `borderIcons=`*(f: Form, v: BorderIcons) =
  ## Which of the minimise and maximise buttons the title bar has (both by
  ## default). Windows only: on Linux and macOS the window manager decides, but
  ## `borderStyle = bsSingle` takes the maximise button away on most of them.
  if v == f.fBorderIcons: return
  f.fBorderIcons = v
  f.applyBorderIcons()

func opacity*(f: Form): float32 = f.fOpacity
proc `opacity=`*(f: Form, v: float32) =
  ## 1 (opaque, the default) to 0 (invisible), for the whole window. Ignored
  ## where the desktop cannot do it.
  let v = if v >= 0'f32: min(v, 1'f32) else: 0'f32
  if v == f.fOpacity: return
  f.fOpacity = v
  if f.fUi.win != nil: f.fUi.win.setOpacity(v)

func fullScreen*(f: Form): bool = f.fFullScreen
proc applyFullScreen(f: Form) =
  let w = f.fUi.win
  if w == nil or not f.fShown or w.isFullScreen == f.fFullScreen: return
  if not w.setFullScreen(f.fFullScreen): f.fFullScreen = w.isFullScreen
proc `fullScreen=`*(f: Form, v: bool) =
  ## Covers the whole display, without title bar, until set to false again. The
  ## form gets its old size back. Give the user a key to leave it.
  if v == f.fFullScreen: return
  if v: f.recordNormalBounds()
  f.fFullScreen = v
  f.applyFullScreen()
proc handleFullScreen*(f: Form, on: bool) =
  ## The window entered or left full screen, perhaps by the window manager.
  f.fFullScreen = on
  if not on: f.applyBorderIcons()

func borderStyle*(f: Form): BorderStyle = f.fBorderStyle
proc `borderStyle=`*(f: Form, v: BorderStyle) =
  f.fBorderStyle = v
  let w = f.fUi.win
  if w != nil:
    w.setBordered(v != bsNone)
    w.setResizable(v == bsSizeable)
    f.applyBorderIcons()

func formStyle*(f: Form): FormStyle = f.fFormStyle
proc `formStyle=`*(f: Form, v: FormStyle) =
  f.fFormStyle = v
  if f.fUi.win != nil: f.fUi.win.setStayOnTop(v == fsStayOnTop)

func icon*(f: Form): Image = f.fIcon
proc `icon=`*(f: Form, v: Image) =
  ## The window icon (a form file stores its path as `icon = 'images/app.png'`).
  ## nil (the default): the window uses the main form's icon, if it has one,
  ## while `icon` still reads nil. Changes apply to open windows at once; the
  ## main form's icon also updates the open windows that inherit it. SDL cannot
  ## remove an icon, so with none to fall back on an open window keeps its last.
  f.fIcon = v
  f.applyIcon()
  if f == gMainForm: applyInheritedIcons()

func keyPreview*(f: Form): bool = f.fUi.keyPreview
proc `keyPreview=`*(f: Form, v: bool) = f.fUi.keyPreview = v

# Overrides of `Control.visible`, `visible=` and `bringToFront` (see
# control.nim): a form shows/hides its window and raises it.
method visible*(f: Form): bool = f.fShown
func isModal*(f: Form): bool = f.fModal

func modalResult*(f: Form): ModalResult = f.fModalResult
proc `modalResult=`*(f: Form, v: ModalResult) =
  ## While the form is modal, a value other than `mrNone` closes it (the modal
  ## loop notices on its next iteration).
  f.fModalResult = v

func activeControl*(f: Form): Control = f.fUi.focusedControl
proc `activeControl=`*(f: Form, c: Control) = f.fUi.focusControl(c)

proc theme*(f: Form): Theme = Control(f).theme
proc `theme=`*(f: Form, t: Theme) =
  ## Per-form theme override (nil = the global theme).
  f.fUi.theme = t
  f.relayoutAll()
  f.invalidate()

# ------------------------------------------------------------- key handlers

proc addKeyHandler*(f: Form, id: string, hook: KeyHook, onRepeat = true) =
  ## Same as `f.ui.addKeyHandler` (input.nim): one chain per UiRoot, shared by
  ## forms and hosts.
  f.fUi.addKeyHandler(id, hook, onRepeat)

proc removeKeyHandler*(f: Form, id: string) = f.fUi.removeKeyHandler(id)

# ----------------------------------------------------------------- window

proc centerOnOwner(f: Form): bool =
  let o = f.fOwner
  if o != nil and o.fUi.win != nil and f.fUi.win != nil and f.fPosition != poDesigned:
    f.fUi.win.centerOn(o.fUi.win)
    result = true

proc applyPosition(f: Form) =
  let w = f.fUi.win
  if f.centerOnOwner(): return
  case f.fPosition
  of poScreenCenter: w.centerOnScreen()
  of poMainFormCenter:
    if gMainForm != nil and gMainForm != f and gMainForm.fUi.win != nil:
      w.centerOn(gMainForm.fUi.win)
    else: w.centerOnScreen()
  of poDesigned:
    let cs = w.coordScale
    w.setPosition(int(round(f.left * cs)), int(round(f.top * cs)))

proc applyConstraints(f: Form) =
  let w = f.fUi.win
  if w == nil: return
  let k = f.constraints
  w.setMinSize(k.minWidth, k.minHeight)
  w.setMaxSize(k.maxWidth, k.maxHeight)

method constraintsChanged*(f: Form) =
  f.applyConstraints()

func nativeState(f: Form): WindowState =
  let w = f.fUi.win
  if w.isMinimized: wsMinimized
  elif w.isMaximized: wsMaximized
  else: wsNormal

func windowState*(f: Form): WindowState =
  ## The state of the window; the requested one while it does not exist (or the
  ## platform has no window states).
  if f.fUi.win != nil and (f.fStateNative or f.fWindowState == wsNormal):
    f.nativeState
  else: f.fWindowState

proc recordNormalBounds*(f: Form) =
  ## Remembers the form's current bounds when it is normal (not maximized,
  ## minimized, or full screen).
  if f.fFullScreen or f.windowState != wsNormal: return
  let x = if f.hasWindow: f.windowOrigin.x else: f.left
  let y = if f.hasWindow: f.windowOrigin.y else: f.top
  f.fNormalBounds = rectF(x, y, f.width, f.height)
  f.fHasNormalBounds = true

proc applyWindowState(f: Form) =
  let w = f.fUi.win
  if w == nil or not f.fShown: return
  f.fStateNative =
    case f.fWindowState
    of wsMaximized: w.maximize()
    of wsMinimized: w.minimize()
    of wsNormal: w.restore() or f.nativeState == wsNormal

proc `windowState=`*(f: Form, v: WindowState) =
  if v != wsNormal and f.windowState == wsNormal and not f.fFullScreen:
    f.recordNormalBounds()
  f.fWindowState = v
  f.applyWindowState()

proc maximize*(f: Form) = f.windowState = wsMaximized
proc minimize*(f: Form) = f.windowState = wsMinimized
proc restore*(f: Form) = f.windowState = wsNormal
func isMaximized*(f: Form): bool = f.windowState == wsMaximized
func isMinimized*(f: Form): bool = f.windowState == wsMinimized

proc notifyCreated*(f: Form) =
  ## Fires `onCreate` once (the form macro, `loadForm` and `loadNfm` call it
  ## when the construction is complete).
  if f.fCreated: return
  f.fCreated = true
  let h = f.onCreate
  if h != nil: h(f)

proc ensureWindow(f: Form) =
  if f.fUi.win != nil: return
  initPlatform()
  let w = createPlatformWindow(f.caption, f.width, f.height,
    resizable = f.fBorderStyle == bsSizeable, borderless = f.fBorderStyle == bsNone,
    stayOnTop = f.fFormStyle == fsStayOnTop, forcedScale = gForcedScale,
    userZoom = gUserZoom)
  f.fUi.win = w
  try:
    f.fUi.ctx = newRenderContext(w.renderer, w.scale)
  except IOError:
    w.destroy()
    f.fUi.win = nil
    raise
  if f.fBorderStyle == bsSingle: w.setResizable(false)
  f.applyBorderIcons()
  if f.fOpacity < 1: w.setOpacity(f.fOpacity)
  f.applyIcon()
  f.applyConstraints()
  if f.fTaskbarState != tsNone:
    discard w.setTaskbarProgress(f.fTaskbarState, f.fTaskbarValue)
  f.fUi.useBackbuffer = true      # partial repaints into a persistent target
  gForms.add f
  f.fUi.dirty = true

proc stopTimers(c: Component, seen: var HashSet[Component]) =
  ## Stops the timers owned by `c` and everything below it, visiting each
  ## component once (children are normally also in their parent's `components`).
  if c == nil or seen.containsOrIncl(c): return
  if c of Timer: Timer(c).free()
  let owned = c.components
  for x in owned: stopTimers(x, seen)
  if c of Container:
    let kids = Container(c).children
    for k in kids: stopTimers(k, seen)

proc stopTimers(c: Component) =
  var seen = initHashSet[Component]()
  stopTimers(c, seen)

proc dropWindow(f: Form) =
  ## The part of `releaseWindow` that always runs.
  let ui = f.fUi
  if ui.win == nil: return             # a handler closed the form meanwhile
  ui.closeContext()
  ui.win.destroy()
  ui.win = nil
  let i = gForms.find(f)
  if i >= 0: gForms.delete(i)
  if gActive == f: gActive = nil
  if gMainForm == f: gMainForm = nil
  let wasShown = f.fShown
  f.fShown = false
  ui.hidden = true
  if wasShown: Control(f).notifyVisibility()

proc releaseWindow(f: Form) =
  ## Frees renderer-bound resources, then the renderer and window. The timers
  ## the form owns are stopped (a closed form must not keep ticking).
  ## A handler that raises on the way (`onExit`, a popup's `onClosed`) does not
  ## keep the window open: its exception goes on once the window is gone.
  let ui = f.fUi
  if ui.win == nil: return
  f.fWindowState = f.windowState       # kept for the next window
  stopTimers(f)
  try:
    if closePopupsProc != nil: closePopupsProc(f)
  finally:
    try: ui.cancelInteraction()
    finally:
      try: ui.focusControl(nil)
      finally: f.dropWindow()

proc freeWindow*(f: Form) =
  ## Destroys the window without running `close` events (application shutdown).
  releaseWindow(f)

proc shutdownOrder*(): seq[Form] =
  ## The forms that own a window in the order to free them at shutdown: modal
  ## forms first (innermost first), then the others in reverse registration
  ## order, so a window is never destroyed before the windows that depend on it.
  for i in countdown(gModals.high, 0):
    if gModals[i].fUi.win != nil and gModals[i] notin result: result.add gModals[i]
  for i in countdown(gForms.high, 0):
    if gForms[i] notin result: result.add gForms[i]

proc syncMetrics*(f: Form) =
  ## Re-reads window size and scale (after a resize/scale event).
  f.fUi.syncMetrics()

proc rescale(f: Form, oldCoord: float32): bool =
  ## After the window's scale inputs changed: recomputes its scales; when the
  ## points per logical px changed, keeps the logical size (the window follows,
  ## unless maximized), re-applies the constraints and closes the popups.
  ## True when the coordinate scale changed.
  let w = f.fUi.win
  w.refreshScale()
  if abs(w.coordScale - oldCoord) <= 0.001'f32: return false
  if not w.isMaximized and not w.isFullScreen:
    w.setLogicalSize(f.width, f.height)
    if f.fBorderStyle == bsSizeable and w.clampToDisplay():
      f.syncMetrics()
  f.applyConstraints()
  if closePopupsProc != nil: closePopupsProc(f)
  true

proc setForcedScale*(s: float32) =
  ## Forces the render scale (headless testing); 0 restores the real density.
  gForcedScale = s
  for f in gForms:
    let w = f.fUi.win
    if w == nil: continue
    let old = w.coordScale
    w.forcedScale = s
    discard f.rescale(old)
    f.fUi.syncScale()

proc forcedScale*(): float32 = gForcedScale

proc setUserZoom*(z: float32) =
  ## Application zoom on top of the display scale (0.5 .. 3; <= 0 resets to
  ## 1). Open windows keep their logical size; the window and the render scale
  ## follow. Ignored while a forced scale is set.
  gUserZoom = if z > 0: clamp(z, 0.5'f32, 3.0'f32) else: 1'f32
  for f in gForms:
    let w = f.fUi.win
    if w == nil: continue
    let old = w.coordScale
    w.userZoom = gUserZoom
    discard f.rescale(old)
    f.fUi.syncScale()

proc userZoom*(): float32 = gUserZoom

proc handleScaleChange*(f: Form) =
  ## A window geometry or display scale event: re-derives the scales, keeps
  ## the logical size when the coordinate scale moved, then re-syncs scale and
  ## size. A maximized window keeps its pixel size and re-derives its logical
  ## size from it.
  let w = f.fUi.win
  if w == nil: return
  if f.rescale(w.coordScale) and not w.isMaximized and not w.isFullScreen:
    f.fUi.syncScale()        # the new window size arrives with its resize event
  else:
    f.syncMetrics()

method doResize*(f: Form) =
  procCall doResize(Container(f))
  let w = f.fUi.win
  if w != nil:               # a size that came from the window is already there
    let s = w.coordScale
    let want = (int(round(max(f.width * s, 1'f32))), int(round(max(f.height * s, 1'f32))))
    if w.pointSize != want: w.setLogicalSize(f.width, f.height)
  if not f.fFullScreen and f.windowState == wsNormal:
    f.recordNormalBounds()

# ----------------------------------------------------------- show and hide

proc show*(f: Form) =
  if f.fShown: return
  if not f.fFirstShown:
    f.fFirstShown = true
    let owned = f.components
    for c in owned:
      if c != nil: c.beforeFormShow()
  f.ensureWindow()
  if gMainForm == nil and not f.fModal: setMainForm(f)
  let w = f.fUi.win
  f.syncMetrics()
  f.applyPosition()
  w.show()
  if f.fBorderStyle == bsSizeable and f.fWindowState == wsNormal and
     w.clampToDisplay():
    f.syncMetrics()
  f.fShown = true
  f.fUi.hidden = false
  f.fUi.dirty = true
  if f.fWindowState != wsNormal: f.applyWindowState()
  f.applyFullScreen()            # may have been changed while hidden
  Control(f).notifyVisibility()
  let h = f.onShow
  try:
    if h != nil: h(f)
  finally:
    discard f.centerOnOwner()    # onShow may have resized the form
    f.fUi.updateTextInput()      # start SDL text input if activeControl was set before show()

proc hide*(f: Form) =
  if not f.fShown: return
  f.fShown = false
  f.fUi.hidden = true
  Control(f).notifyVisibility()
  if closePopupsProc != nil: closePopupsProc(f)
  f.fUi.cancelInteraction()
  if f.fUi.win != nil: f.fUi.win.hide()
  if gActive == f: gActive = nil
  let h = f.onHide
  if h != nil: h(f)

method `visible=`*(f: Form, v: bool) =
  if v: f.show() else: f.hide()

proc bringToFront*(f: Form, activationToken: string) =
  ## Shows `f` if hidden and raises its window. When `activationToken` is
  ## non-empty, sets `XDG_ACTIVATION_TOKEN` temporarily around show/raise and
  ## restores or clears it afterwards.
  let hasToken = activationToken.len > 0
  let hadPrev = if hasToken: existsEnv("XDG_ACTIVATION_TOKEN") else: false
  let prev = if hadPrev: getEnv("XDG_ACTIVATION_TOKEN") else: ""
  if hasToken:
    putEnv("XDG_ACTIVATION_TOKEN", activationToken)
  try:
    if not f.fShown: f.show()
    if f.fUi.win != nil: f.fUi.win.raiseWindow()
  finally:
    if hasToken:
      if hadPrev: putEnv("XDG_ACTIVATION_TOKEN", prev)
      else: delEnv("XDG_ACTIVATION_TOKEN")

method bringToFront*(f: Form) =
  f.bringToFront("")

proc flash*(f: Form, on = true): bool {.discardable.} =
  ## Asks for the user's attention, without taking the focus: the taskbar button
  ## flashes or is highlighted until the form is activated. `on = false` ends it
  ## early. False when the form is not shown or the platform cannot do it; does
  ## nothing while the form is active.
  if not f.fShown or f.fUi.win == nil or (on and gActive == f): return false
  f.fUi.win.flash(on)

func taskbarState*(f: Form): TaskbarState = f.fTaskbarState
func taskbarValue*(f: Form): float32 = f.fTaskbarValue

proc setTaskbarProgress*(f: Form, state: TaskbarState, value = 0'f32): bool {.discardable.} =
  ## Shows how far a task has come on the form's taskbar button. `value` is
  ## 0 .. 1 and does not count for `tsNone` (takes the bar away) and
  ## `tsIndeterminate`. Works on Windows, on macOS (the Dock icon) and on Linux
  ## desktops whose taskbar supports it, there only for a program with a
  ## `.desktop` file named after `Application.appId`. False when SDL is older than
  ## 3.4 or cannot do it. Without a window it is remembered. `ProgressBar.showInTaskbar` does this for you.
  f.fTaskbarState = state
  f.fTaskbarValue = if value > 0: min(value, 1'f32) else: 0'f32      # also NaN
  if f.fUi.win == nil: return false
  f.fUi.win.setTaskbarProgress(state, f.fTaskbarValue)

proc close*(f: Form) =
  ## Closes the form (see the module comment). No-op while closing or hidden.
  if f.fClosing or not f.fShown: return
  f.fClosing = true
  try:
    var can = true
    let hq = f.onCloseQuery
    if hq != nil: hq(f, can)
    if not can:
      if f.fModal: f.fModalResult = mrNone
      return
    if f == gMainForm and not f.fModal:
      # the main form takes the others with it: each is closed properly
      # (onCloseQuery, onClose) and any that stays open cancels this close
      for o in openForms():
        if o != f and o.fShown: o.close()
      for o in openForms():
        if o != f and o.fShown:
          return
    var action = caHide
    let hc = f.onClose
    if hc != nil: hc(f, action)
    if action == caNone:
      if f.fModal: f.fModalResult = mrNone
      return
    let wasMain = f == gMainForm and not f.fModal
    let owned = f.components
    for c in owned:
      if c != nil: c.beforeFormClose()
    if f.fModal and f.fModalResult == mrNone: f.fModalResult = mrCancel
    if action == caFree:
      let wasShown = f.fShown
      f.releaseWindow()
      let hh = f.onHide
      if wasShown and hh != nil: hh(f)
    else: f.hide()
    if wasMain and terminateProc != nil and
        not (action == caHide and stayAliveProc != nil and stayAliveProc()):
      terminateProc()
  finally:
    f.fClosing = false

proc showModal*(f: Form): ModalResult =
  ## Shows the form modally: other forms ignore input and a nested event loop
  ## runs until `modalResult` is set to something other than `mrNone` (or the
  ## form is closed, giving `mrCancel`). Returns the result. Handler errors in
  ## the nested loop are shown and the loop goes on, so tests that drive modal
  ## dialogs should set `Application.reraiseErrors = true`.
  if f.fModal: return f.fModalResult
  f.fModalResult = mrNone
  f.ensureWindow()
  func usable(o: Form): bool = o != nil and o != f and o.fShown and o.fUi.win != nil
  let parent =                       # active form, else innermost modal, else main
    if usable(gActive): gActive
    elif gModals.len > 0 and usable(gModals[^1]): gModals[^1]
    elif usable(gMainForm): gMainForm
    else: nil
  f.fOwner = parent
  if closePopupsProc != nil: closePopupsProc(nil)   # menus of the form below
  for o in openForms():             # a press that opened the dialog never ends
    if o != f: o.fUi.cancelInteraction()
  f.fModal = true
  gModals.add f
  let gates = gGates           # a form opened inside `runModalLoop` gets input
  gGates = 0
  try:
    if parent != nil and parent.fUi.win != nil: f.fUi.win.setModalFor(parent.fUi.win)
    f.show()
    if modalLoopProc != nil: modalLoopProc(f)
    if f.fModalResult == mrNone: f.fModalResult = mrCancel
    result = f.fModalResult
  finally:
    # always restore the modal state, also when show/onShow/a handler raised
    gGates = gates
    let i = gModals.find(f)
    if i >= 0: gModals.delete(i)
    f.fModal = false
    f.fOwner = nil
    if f.fUi.win != nil:
      f.fUi.win.clearModal()
      if f.fShown: f.hide()
    f.fModalResult = mrNone
    for o in openForms(): o.fUi.refreshHover()
    if parent != nil and parent.fShown and parent.fUi.win != nil: parent.bringToFront()

proc executeModalForm*(f: Form): ModalResult {.discardable.} =
  ## `showModal`, then frees the form's window (also when a handler raised),
  ## and returns the modal result. The form object and its controls stay, so
  ## their values can still be read; a dialog built per use needs no cleanup.
  try:
    result = f.showModal()
  finally:
    f.freeWindow()

template withModal*(f: Form, body: untyped) =
  ## Shows `f` modally, runs `body` once it is closed (with `dlgResult`, the
  ## `ModalResult`, in scope) and frees the window afterwards, also when `body`
  ## raises or the dialog's handlers do:
  ##
  ## .. code-block:: nim
  ##   withModal(dlg):
  ##     if dlgResult == mrOk: name = edit.text
  let frm = f
  try:
    let dlgResult {.inject.} = frm.showModal()
    body
  finally:
    frm.freeWindow()

# --------------------------------------------------------- loop integration

proc windowActivated*(f: Form, active: bool) =
  ## Called by the application for focus gained/lost events.
  f.fUi.setWindowActive(active)
  if active:
    gActive = f
    let h = f.onActivate
    if h != nil: h(f)
  else:
    if gActive == f: gActive = nil
    f.fUi.cancelInteraction()
    let h = f.onDeactivate
    if h != nil: h(f)

func dropPos*(f: Form): PointF = f.fDropPos
  ## Where the last files or text were dropped, in the form's coordinates. In
  ## `onDropFiles` or `onDropText`, `f.controlAtPoint(f.dropPos)` is the control
  ## under it.

proc handleDropBegin*(f: Form) =
  ## Begins a drop from the platform event loop.
  f.fDropActive = true
  f.fDropBatch.setLen(0)
  f.fDropLines.setLen(0)

proc handleDropComplete*(f: Form) =
  ## Finishes a drop: fires `onDropFiles` and `onDropText` for what it brought.
  f.fDropActive = false
  let files = move(f.fDropBatch)
  let lines = move(f.fDropLines)
  if files.len > 0 and f.onDropFiles != nil: f.onDropFiles(f, files)
  if lines.len > 0 and f.onDropText != nil: f.onDropText(f, lines.join("\n"))

proc moveDrop(f: Form, pos: PointF) =
  if f.fUi.win != nil:
    f.fDropPos = pointF(f.fUi.win.toLogical(pos.x), f.fUi.win.toLogical(pos.y))

proc handleDropFile*(f: Form, path: string, pos = pointF(0, 0)) =
  ## Records a dropped file path; delivers immediately when no drop is open.
  ## `pos` is in window points.
  if path.len == 0: return
  f.moveDrop(pos)
  f.fDropBatch.add path
  if not f.fDropActive: f.handleDropComplete()

proc handleDropText*(f: Form, text: string, pos = pointF(0, 0)) =
  ## The same for dropped text, which SDL hands over line by line on Linux.
  if text.len == 0: return
  f.moveDrop(pos)
  f.fDropLines.add text
  if not f.fDropActive: f.handleDropComplete()

proc paintIfDirty*(f: Form): bool =
  ## Layout + paint + present when needed. Returns true if a frame was drawn.
  if not f.fShown or f.fUi.win == nil or not f.fUi.needsPaint: return false
  f.fUi.paintFrame(clear = true, present = true)
  true

proc screenshot*(f: Form, path: string, full = false): bool =
  ## Headless helper: shows the form, lays out, paints one frame (without
  ## presenting) and saves it as a PNG when `path` ends in `.png`, else as a BMP.
  ## The image is the form's backbuffer, so it shows what a window would show:
  ## pending dirty regions are repainted first. `full = true` discards the
  ## backbuffer content and repaints the whole form (a reference image).
  f.show()
  f.syncMetrics()
  if full: f.fUi.invalidateAll()
  f.fUi.paintFrame(clear = true, present = false)
  f.fUi.win.writeImage(path)
