## Drag and drop between controls, as in the VCL. What is dragged is a control,
## the `source`; the handlers ask it for the item, such as its `itemIndex`.
##
## * Start: `source.beginDrag()` in `onMouseDown`, or `dragMode = dmAutomatic`.
##   The drag begins once the mouse moved a few pixels, so a click stays a click.
## * The control under the mouse gets `onDragOver` and may refuse. One without
##   that handler does not count: its parent is asked instead (`acceptsDrag`).
## * On release the control that accepted gets `onDragDrop`. Then the source gets
##   `onEndDrag`, also when nothing took the drop (`target` is nil).
## * Escape cancels, and so does another window that takes the focus. Near the
##   edge of a scrolling control the content scrolls.
## * It works between the forms of the application. Wayland does not tell where
##   windows are: there another form only learns of the drag when it is dropped.
##   Its `onDragOver` and `onDragDrop` then come right after each other.

import ../graphics/geometry
import ../platform/[window, events, cursors]
import ./types, ./control, ./input, ./form, ./timer

type
  DragPhase = enum
    dpPending       ## pressed; not moved far enough yet
    dpActive
    dpLeftWindow    ## Wayland: released outside; the form there sees the mouse next

  Drag = ref object
    source: Control
    phase: DragPhase
    threshold: float32
    immediate: bool         ## begin as soon as the press has been handled
    start: PointF           ## of the press, in the source's form
    ui: UiRoot              ## where the mouse is: its form (nil: in none)
    at: PointF              ## and the position in it
    over: Control           ## has had `dsDragEnter`
    accepted: bool
    shift: ShiftState
    timer: Timer

const
  ScrollMs = 60
  LeftWindowMs = 300        ## how long a drop on another Wayland window may take

var current: Drag

proc dragSource*(): Control =
  ## The control that is being dragged, or nil.
  if current != nil and current.phase != dpPending: current.source else: nil

proc dragShift*(): ShiftState =
  ## The modifier keys held during the drag, for example Ctrl to copy.
  if current != nil: current.shift * {ssShift, ssCtrl, ssAlt, ssSuper} else: {}

proc dragging*(c: Control): bool = c != nil and dragSource() == c
  ## `c` is being dragged.

proc uiOf(c: Control): UiRoot =
  let h = c.host
  if h of UiRoot: UiRoot(h) else: nil

proc locate(ui: UiRoot, p: PointF): tuple[ui: UiRoot, at: PointF] =
  ## The form under the mouse, given a position relative to the form `ui`.
  result = (nil, p)
  let own = ui.root.clientRect.contains(p)
  if not (ui.root of Form) or isWaylandDriver():
    if own: result.ui = ui
    return
  # In SDL's points: forms on displays with other scales have other logical px.
  let own0 = Form(ui.root)
  let (ox, oy) = own0.win.position
  let sx = float32(ox) + p.x * own0.win.coordScale
  let sy = float32(oy) + p.y * own0.win.coordScale
  # SDL does not tell which window is on top: those that stay there, the one
  # that has the mouse, the active one, then the others.
  var best = 0
  for f in openForms():
    if not f.visible or not f.acceptsInput or not f.hasWindow or f.win.isMinimized: continue
    let (x, y) = f.win.position
    let at = pointF(f.win.toLogical(sx - float32(x)), f.win.toLogical(sy - float32(y)))
    if not f.clientRect.contains(at): continue
    let rank = if f.formStyle == fsStayOnTop: 4
               elif f.ui == ui: 3
               elif f == activeForm(): 2
               else: 1
    if rank >= best:
      best = rank
      result = (f.ui, at)

proc showCursor(d: Drag) =
  let known = d.ui != nil or not isWaylandDriver()
  setCursorShape(if d.accepted or not known:
                   (if d.source.dragCursor == crDefault: crSizeAll else: d.source.dragCursor)
                 else: crNo)

proc leave(d: Drag) =
  let c = d.over
  d.over = nil
  d.accepted = false
  if c == nil: return
  let p = if d.ui == uiOf(c): c.formToClient(d.at) else: pointF(-1, -1)
  var accept = false
  c.dragOver(d.source, p.x, p.y, dsDragLeave, accept)

proc update(d: Drag) =
  ## Asks the control under the mouse. A handler may end the drag.
  var c = if d.ui == nil: nil else: d.ui.mouseTargetAt(d.at)
  while c != nil and not c.acceptsDrag: c = Control(c.parent)
  var state = dsDragMove
  if c != d.over:
    d.leave()
    if current != d: return
    d.over = c
    state = dsDragEnter
  if c != nil:
    let p = c.formToClient(d.at)
    var accept = true
    c.dragOver(d.source, p.x, p.y, state, accept)
    if current != d: return
    d.accepted = accept and d.over == c    # it may have been hidden meanwhile
  d.showCursor()

proc finish(drop: bool) =
  let d = current
  if d == nil: return
  current = nil
  dragHook = nil
  if d.timer != nil: d.timer.free()
  if d.phase == dpPending: return
  setCursorShape(crArrow)
  let ui = uiOf(d.source)
  if ui != nil: ui.placeMouse(d.at, d.ui == ui)
  if d.ui != nil and d.ui != ui: d.ui.placeMouse(d.at, true)
  let target = if drop and d.accepted: d.over else: nil
  var p = pointF(0, 0)
  try:
    if target == nil: d.leave()
    else:
      p = target.formToClient(d.at)
      target.dragDrop(d.source, p.x, p.y)
  finally:
    if d.source.onEndDrag != nil: d.source.onEndDrag(d.source, target, p.x, p.y)

proc endDrag*(drop: bool) =
  ## Ends the drag from code; `drop = false` cancels it.
  finish(drop)

proc release(d: Drag) =
  ## The button is up: the drag ends here, also when a handler raises.
  try: d.update()
  except Exception:
    if current == d: finish(false)
    raise

proc startTimer(d: Drag, ms: int, tick: proc(t: Timer)) =
  if d.timer != nil: d.timer.free()
  d.timer = newTimer(nil, ms)
  d.timer.onTimer = tick
  d.timer.enabled = true

proc scrollTick(t: Timer) =
  let d = current
  if d == nil or d.ui == nil: return
  var c = d.ui.mouseTargetAt(d.at)
  while c != nil:
    let p = c.formToClient(d.at)
    if c.dragScroll(p.x, p.y):
      if current == d: d.update()
      return
    c = Control(c.parent)

proc activate(d: Drag) =
  # The press is over for the source: no click, no selecting along the way.
  let ui = uiOf(d.source)
  current = nil                            # this is not a lost drag
  try: ui.cancelInteraction()
  except Exception:
    dragHook = nil
    raise
  if current != nil: return
  if d.source.root != Control(ui.root) or ui.hidden or not d.source.isVisible or
      not d.source.isEnabled:
    dragHook = nil
    return
  current = d
  d.phase = dpActive
  if d.source.onStartDrag != nil:
    try: d.source.onStartDrag(d.source)
    except Exception:
      if current == d: finish(false)
      raise
  if current == d: d.startTimer(ScrollMs, scrollTick)

proc onEvent(ui: UiRoot, pe: PlatformEvent, p: PointF): bool {.nimcall.}

proc beginDrag*(c: Control, immediate = false, threshold = 5'f32) =
  ## Drags `c` until the left button is released. Call it while that button is
  ## down, normally in `onMouseDown`; it does nothing otherwise. The drag
  ## begins when the mouse has moved `threshold` px. With `immediate` it begins
  ## at once, or in `onMouseDown` as soon as the control has handled the press.
  let ui = uiOf(c)
  if ui == nil or not ui.leftButtonDown or dragSource() != nil: return
  let d = Drag(source: c, threshold: (if immediate: 0'f32 else: threshold),
               immediate: immediate, start: ui.mousePos, ui: ui, at: ui.mousePos)
  current = d
  dragHook = onEvent
  if immediate and not ui.pressing:
    d.activate()
    if current == d: d.update()

proc onEvent(ui: UiRoot, pe: PlatformEvent, p: PointF): bool {.nimcall.} =
  let d = current
  if d == nil: return false
  case pe.kind
  of ekMouseMove:
    d.shift = pe.shift
    if d.phase == dpPending:
      if ui != uiOf(d.source): return false
      if max(abs(p.x - d.start.x), abs(p.y - d.start.y)) < d.threshold:
        return true                        # nothing is selected along the way
      d.activate()
      if current != d: return true
    elif d.phase == dpLeftWindow:
      if ui == uiOf(d.source):
        finish(false)
        return false
      d.ui = ui
      d.at = p
      d.release()
      if current == d: finish(true)
      return ui.hidden or ui.win == nil    # a handler may have closed the form
    (d.ui, d.at) = locate(ui, p)
    d.update()
    result = true
  of ekMouseUp:
    if pe.button != mbLeft: return d.phase != dpPending
    if d.phase == dpPending:
      finish(false)
      return false
    if d.phase == dpLeftWindow: return true
    d.shift = pe.shift
    (d.ui, d.at) = locate(ui, p)
    d.release()
    if current != d: return true
    if d.ui == nil and isWaylandDriver() and ui.root of Form:
      d.phase = dpLeftWindow
      d.startTimer(LeftWindowMs, proc(t: Timer) = finish(false))
    else: finish(true)
    result = true
  of ekMouseDown:
    if d.phase == dpLeftWindow: finish(false)      # a new press, not the drop
    result = d.phase == dpActive
  of ekKeyDown, ekKeyUp:
    if d.phase == dpLeftWindow and pe.kind == ekKeyDown and pe.key == keyEscape:
      finish(false)
      return true
    if d.phase != dpActive: return false
    if pe.kind == ekKeyDown and pe.key == keyEscape: finish(false)
    elif d.shift != pe.shift:
      d.shift = pe.shift
      d.update()                           # Ctrl may change what is accepted
    result = pe.kind == ekKeyDown
  of ekTextInput: result = d.phase == dpActive
  else: result = false

proc onPress(c: Control, x, y: float32, automatic: bool) {.nimcall.} =
  let d = current
  if d == nil:
    if automatic and c.dragStartsAt(x, y): c.beginDrag()
  elif d.phase == dpPending and d.immediate:
    d.activate()
    if current == d: d.update()

proc onLost(c: Control) {.nimcall.} =
  let d = current
  if d == nil: return
  if inside(c, d.source): finish(false)
  elif inside(c, d.over):
    d.leave()
    if current == d and d.phase == dpActive: d.showCursor()

dragPressHook = onPress
dragLostHook = onLost
