## Drag and drop between controls, as in the VCL. What is dragged is a control,
## the `source`; the handlers ask it for the item, such as its `itemIndex`.
##
## * Start: `source.beginDrag()` in `onMouseDown`, or `dragMode = dmAutomatic`.
##   The drag begins once the mouse moved a few pixels, so a click stays a click.
## * The control under the mouse gets `onDragOver` and may refuse. One without
##   that handler does not count: its parent is asked instead.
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
  let o = Form(ui.root).windowOrigin
  let screen = pointF(o.x + p.x, o.y + p.y)
  # SDL does not tell which window is on top: those that stay there, the one
  # that has the mouse, the active one, then the others.
  var best = 0
  for f in openForms():
    if not f.visible or not f.acceptsInput: continue
    let o = f.windowOrigin
    let at = pointF(screen.x - o.x, screen.y - o.y)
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
  while c != nil and c.onDragOver == nil: c = Control(c.parent)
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
  if d.timer != nil: d.timer.free()
  if d.phase == dpPending: return
  setCursorShape(crArrow)
  if d.ui != nil: d.ui.refreshHover()
  let ui = uiOf(d.source)
  if ui != nil: ui.refreshHover()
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
  d.phase = dpActive
  if d.source.onStartDrag != nil: d.source.onStartDrag(d.source)
  if current != d: return
  # The press is over for the source: no click, no selecting along the way.
  let ui = uiOf(d.source)
  current = nil                            # this is not a lost drag
  try: ui.cancelInteraction()
  finally: current = d
  if d.source.root != Control(ui.root): finish(false)
  else: d.startTimer(ScrollMs, scrollTick)

proc beginDrag*(c: Control, immediate = false, threshold = 5'f32) =
  ## Drags `c` until the left button is released. Call it while that button is
  ## down, normally in `onMouseDown`; it does nothing otherwise. The drag
  ## begins when the mouse has moved `threshold` px, or at once with `immediate`.
  let ui = uiOf(c)
  if ui == nil or not ui.leftButtonDown or dragSource() != nil: return
  current = Drag(source: c, threshold: threshold, start: ui.mousePos, ui: ui, at: ui.mousePos)
  if immediate:
    let d = current
    d.activate()
    if current == d: d.update()

proc onEvent(ui: UiRoot, pe: PlatformEvent, p: PointF): bool {.nimcall.} =
  let d = current
  if d == nil: return false
  case pe.kind
  of ekMouseMove:
    d.shift = pe.shift
    if d.phase == dpPending:
      if ui != uiOf(d.source) or max(abs(p.x - d.start.x), abs(p.y - d.start.y)) < d.threshold:
        return true
      d.activate()
      if current != d: return true
    elif d.phase == dpLeftWindow:
      if ui == uiOf(d.source):
        finish(false)
        return false
      d.ui = ui
      d.at = p
      d.update()
      if current == d: finish(true)
      return false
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
    d.update()
    if current != d: return true
    if d.ui == nil and isWaylandDriver() and ui.root of Form:
      d.phase = dpLeftWindow
      d.startTimer(LeftWindowMs, proc(t: Timer) = finish(false))
    else: finish(true)
    result = true
  of ekMouseDown: result = d.phase == dpActive
  of ekKeyDown, ekKeyUp:
    if d.phase != dpActive: return false
    if pe.kind == ekKeyDown and pe.key == keyEscape: finish(false)
    elif d.shift != pe.shift:
      d.shift = pe.shift
      d.update()                           # Ctrl may change what is accepted
    result = pe.kind == ekKeyDown
  of ekTextInput: result = d.phase == dpActive
  else: result = false

proc onPress(c: Control, x, y: float32) {.nimcall.} =
  if current == nil and c.dragStartsAt(x, y): c.beginDrag()

proc onLost(c: Control) {.nimcall.} =
  let d = current
  if d == nil: return
  if inside(c, d.source): finish(false)
  elif inside(c, d.over): d.leave()

dragHook = onEvent
dragPressHook = onPress
dragLostHook = onLost
