## `Splitter` (VCL TSplitter): a draggable divider between aligned controls.
##
## Give it the same `align` as the control it resizes and add it right AFTER
## that control (layout stacks same-aligned siblings in child order): an
## `alLeft` panel, then an `alLeft` splitter, then an `alClient` control. The
## splitter resizes the previous visible sibling with the same `align`:
## width for alLeft/alRight, height for alTop/alBottom. Updating is live
## (VCL `rsUpdate`).
##
## The new size honours the neighbour's `constraints`, `minSize` (smallest
## size of the resized control, default 30) and keeps `minSize` px for the
## space that is left over for the rest of the parent (what an `alClient`
## sibling gets). Default `align` is alLeft, width 6. `onMoved` fires after a
## drag step or a key changed the size.
##
## With `tabStop = true` (default false) the keyboard can move it: the arrow keys
## move it by `SplitterKeyStep` pixels, with Ctrl by one, and Escape goes back to
## the size from before the first of these keys.

import ./common

const SplitterKeyStep* = 10'f32   ## pixels an arrow key moves a `Splitter`

type
  Splitter* = ref object of Control
    fMinSize: float32
    fSavedSize: float32
    fHot, fDrag: bool
    fCollapsible, fCollapsed: bool
    fStartPos: float32      # pointer position (form coords, main axis) at press
    fStartSize: float32
    fKeyMoved: bool         # moved with the keys; Escape goes back to fKeyStart
    fKeyStart: float32
    onMoved*: NotifyEvent
    onCollapsedChange*: NotifyEvent

func minSize*(s: Splitter): float32 = s.fMinSize
proc `minSize=`*(s: Splitter, v: float32) = s.fMinSize = max(v, 0)
func isDragging*(s: Splitter): bool = s.fDrag
func collapsible*(s: Splitter): bool = s.fCollapsible
  ## Allows the user to collapse/restore the neighbour (double-click, Enter).
func collapsed*(s: Splitter): bool = s.fCollapsed
func savedSize*(s: Splitter): float32 = s.fSavedSize
  ## The neighbour size remembered before collapsing.

func vertical(s: Splitter): bool = s.align in {alTop, alBottom}  ## a horizontal bar

proc neighbour*(s: Splitter): Control =
  ## The control this splitter resizes (nil when there is none).
  let p = s.parent
  if p == nil or s.align notin {alLeft, alRight, alTop, alBottom}: return nil
  let i = p.children.find(s)
  for j in countdown(i - 1, 0):
    let c = p.children[j]
    if c.visible and c.align == s.align: return c

proc sizeOf(c: Control, s: Splitter): float32 =
  if s.vertical: c.height else: c.width

proc maxAllowed(s: Splitter, n: Control): float32 =
  ## Largest size for `n`: what the parent has, minus the other aligned
  ## siblings, minus `minSize` kept for the remainder.
  let p = s.parent
  let pad = p.padding
  var avail = if s.vertical: p.height - pad.vertical else: p.width - pad.horizontal
  for c in p.children:
    if c == n or not c.visible: continue
    let onAxis = if s.vertical: c.align in {alTop, alBottom}
                 else: c.align in {alLeft, alRight}
    if onAxis:
      let m = c.margins
      avail -= (if s.vertical: c.height + m.vertical else: c.width + m.horizontal)
  let m = n.margins
  avail -= (if s.vertical: m.vertical else: m.horizontal)
  max(avail - s.fMinSize, s.fMinSize)

proc resizeTo*(s: Splitter, size: float32) =
  ## Sets the neighbour's size (clamped as described in the module comment).
  ## A size above 0 clears `collapsed` and fires `onCollapsedChange`.
  let n = s.neighbour
  if n == nil or (s.fCollapsed and size <= 0): return
  let target = clamp(round(size), s.fMinSize, s.maxAllowed(n))
  let before = sizeOf(n, s)
  let wasCollapsed = s.fCollapsed
  if wasCollapsed:
    s.fCollapsed = false
  if s.vertical: n.height = target else: n.width = target
  let h = s.onMoved         # copy: the handler may clear or replace itself
  if sizeOf(n, s) != before and h != nil: h(s)
  if wasCollapsed:
    let ch = s.onCollapsedChange
    if ch != nil: ch(s)
    s.invalidate()

proc `collapsed=`*(s: Splitter, v: bool) =
  ## Collapses (`true`) or restores (`false`) the neighbour. `collapsible` only
  ## governs user gestures (mouse and double-click); code may set `collapsed`
  ## without it. Stays false if the neighbour's constraints prevent size 0.
  if v == s.fCollapsed: return
  let n = s.neighbour
  if v:
    if n != nil:
      let cur = sizeOf(n, s)
      if s.vertical: n.height = 0 else: n.width = 0
      if sizeOf(n, s) > 0:
        if s.vertical: n.height = cur else: n.width = cur
        return
      if cur > 0: s.fSavedSize = cur
    s.fCollapsed = true
  else:
    s.fCollapsed = false
    if n != nil:
      let restore = if s.fSavedSize > 0: s.fSavedSize else: s.fMinSize
      let clamped = clamp(round(restore), s.fMinSize, s.maxAllowed(n))
      if s.vertical: n.height = clamped else: n.width = clamped
  s.invalidate()
  let h = s.onCollapsedChange
  if h != nil: h(s)

proc `collapsible=`*(s: Splitter, v: bool) =
  if v == s.fCollapsible: return
  s.fCollapsible = v
  if not v and s.fCollapsed: s.collapsed = false
  s.invalidate()

method doMouseEnter*(s: Splitter) =
  s.fHot = true
  s.invalidate()
  procCall doMouseEnter(Control(s))

method doMouseLeave*(s: Splitter) =
  s.fHot = false
  s.invalidate()
  procCall doMouseLeave(Control(s))

proc mainAxis(s: Splitter, x, y: float32): float32 =
  let p = s.clientToForm(pointF(x, y))
  if s.vertical: p.y else: p.x

method doMouseDown*(s: Splitter, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and ssDouble notin shift:
    let n = s.neighbour
    if n != nil:
      s.fDrag = true
      s.fKeyMoved = false
      s.fStartPos = s.mainAxis(x, y)
      s.fStartSize = sizeOf(n, s)
      s.invalidate()
  procCall doMouseDown(Control(s), button, shift, x, y)

method doMouseMove*(s: Splitter, shift: ShiftState, x, y: float32) =
  if s.fDrag:
    if ssLeft notin shift:
      s.fDrag = false
      s.invalidate()
    else:
      let d = s.mainAxis(x, y) - s.fStartPos
      # right/bottom aligned neighbours grow when the pointer moves left/up
      let delta = if s.align in {alLeft, alTop}: d else: -d
      if s.fCollapsed:
        if delta > 2:
          s.resizeTo(max(delta, s.fMinSize))
      else:
        s.resizeTo(s.fStartSize + delta)
  procCall doMouseMove(Control(s), shift, x, y)

method doDblClick*(s: Splitter) =
  s.fDrag = false
  if s.fCollapsible and s.isEnabled:
    s.collapsed = not s.fCollapsed
  procCall doDblClick(Control(s))

method canFocus*(s: Splitter): bool = s.isVisible and s.isEnabled and s.tabStop

proc moveByKey(s: Splitter, key: var Key, fine: bool) =
  ## Handles the arrow keys along the axis, and Escape after one of them. Escape
  ## is left to the dialog when there is nothing to take back.
  let n = s.neighbour
  if n == nil: return
  if key == keyEscape:
    if not s.fKeyMoved: return
    s.fKeyMoved = false
    key = Key(0)
    s.resizeTo(s.fKeyStart)
    return
  let (back, forward) = if s.vertical: (keyUp, keyDown) else: (keyLeft, keyRight)
  if key != back and key != forward: return
  # right/bottom aligned neighbours grow when the splitter moves left/up
  let grow = (key == forward) == (s.align in {alLeft, alTop})
  key = Key(0)
  if s.fCollapsed:
    if grow and s.fCollapsible: s.collapsed = false
    return
  let size = sizeOf(n, s)
  let step = if fine: 1'f32 else: SplitterKeyStep
  s.resizeTo(size + (if grow: step else: -step))
  if not s.fKeyMoved and sizeOf(n, s) != size:
    s.fKeyMoved = true
    s.fKeyStart = size

method doKeyDown*(s: Splitter, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(s), key, shift)
  if key == Key(0) or not s.isEnabled: return
  if s.fCollapsible and key == keyEnter:
    s.fKeyMoved = false
    s.collapsed = not s.fCollapsed
    key = Key(0)
  elif not s.fDrag and shift * {ssShift, ssAlt, ssSuper} == {}:
    s.moveByKey(key, ssCtrl in shift)

method doExit*(s: Splitter) =
  s.fKeyMoved = false
  procCall doExit(Control(s))

method doMouseUp*(s: Splitter, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft and s.fDrag:
    s.fDrag = false
    s.invalidate()
  procCall doMouseUp(Control(s), button, shift, x, y)

method captureLost*(s: Splitter) =
  if s.fDrag:
    s.fDrag = false
    s.invalidate()
  procCall captureLost(Control(s))

method paint*(s: Splitter, c: Canvas) =
  let t = s.theme
  # the resize cursor follows the orientation (align can change at any time)
  let want = if s.vertical: crSizeNS else: crSizeWE
  if s.cursor != want: s.cursor = want
  let r = s.clientRect
  if s.fDrag: c.fillRect(r, t.accent.withAlpha(60))
  elif s.fHot: c.fillRect(r, t.hover)
  if s.focused: drawFocusRing(c, r, t)
  let col = if s.fDrag: t.accent else: t.borderStrong
  # a hairline plus three grip dots
  if s.vertical:
    c.line(0, r.h / 2, r.w, r.h / 2, t.border, 1)
    for i in -1 .. 1:
      c.fillEllipse(rectF(r.w / 2 + float32(i) * 6 - 1, r.h / 2 - 1, 2, 2), col)
  else:
    c.line(r.w / 2, 0, r.w / 2, r.h, t.border, 1)
    for i in -1 .. 1:
      c.fillEllipse(rectF(r.w / 2 - 1, r.h / 2 + float32(i) * 6 - 1, 2, 2), col)
  procCall paint(Control(s), c)

proc initSplitter*(s: Splitter, owner: Component = nil) =
  s.initControl(owner)
  s.fMinSize = 30
  s.setBounds(0, 0, 6, 6)
  s.align = alLeft
  s.cursor = crSizeWE

proc newSplitter*(parent: Container = nil, align = alLeft,
                  left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): Splitter {.discardable.} =
  ## Convention note: the main property is `align` (the edge it splits at).
  new result
  result.initSplitter(parent)
  result.align = align
  result.placeControl(parent, left, top, width, height)
