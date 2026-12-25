## `TextView`: base of the read-only views whose text can be selected and copied
## (`RichView`, `DiffView`).
##
## Mouse: drag, Shift+click, double click for a word, triple click for a line;
## dragging past an edge scrolls. Keyboard: Shift with the arrows (Ctrl for
## words), Home and End extends, Ctrl+A selects all, Ctrl+C copies. A right click
## shows the standard edit menu. On Linux a finished selection is also the primary
## selection, which a middle click pastes.
##
## A position is a line and a byte index in the plain text of that line. A
## descendant decides what a line is and overrides `lineTotal`, `lineText`,
## `textPosAt` and `rectOfPos`; it paints what `selectedCols` returns.

import std/[monotimes, times]
import ../core/timer
import ./[common, scrolling, textutil, edit]

type
  TextPos* = tuple[line, col: int]

  SelectUnit = enum suChar, suWord, suLine

  TextView* = ref object of ScrollingControl
    fAnchor, fCaret: TextPos
    fHasCaret: bool                ## a click or key has placed the caret
    fPivot: array[2, TextPos]      ## the word or line a drag started with
    fUnit: SelectUnit
    fPressed, fDragging: bool
    fPressX, fPressY, fDragX, fDragY: float32
    fDoubleAt: MonoTime            ## to recognise a triple click
    fDragTimer: Timer
    onSelectionChange*: NotifyEvent

const
  DragScrollMs = 45
  DragStart = 4'f32                ## px before a press becomes a drag

# ------------------------------------------------------ for the descendants

method lineTotal*(v: TextView): int {.base.} = 0
  ## The number of lines of text.

method lineText*(v: TextView, line: int): string {.base.} = ""
  ## The plain text of a line.

method textPosAt*(v: TextView, x, y: float32): TextPos {.base.} = (0, 0)
  ## The position nearest to a point in client coordinates, which may lie
  ## outside the view.

method rectOfPos*(v: TextView, p: TextPos): RectF {.base.} = RectF()
  ## Where a caret at `p` would stand, in client coordinates.

method textArea*(v: TextView): RectF {.base.} = v.viewport
  ## The part of the view the text scrolls in. A press outside it does not select.

method scrollText*(v: TextView, dx, dy: float32) {.base.} =
  ## Moves the text by this many pixels.
  v.scrollBy(dx, dy)

proc indexAtX*(c: Control, s: string, f: FontSpec, x: float32): int =
  ## The byte index in `s` whose left edge is nearest to `x`.
  if x <= 0 or s.len == 0: return 0
  var a = 0
  var b = s.len
  var wa = 0'f32
  var wb = c.textWidth(s, f)
  if x >= wb: return s.len
  while true:
    var mid = snapCluster(s, (a + b) div 2)
    if mid <= a: mid = nextCluster(s, a)
    if mid >= b: break
    let w = c.textWidth(s[0 ..< mid], f)
    if w <= x:
      a = mid
      wa = w
    else:
      b = mid
      wb = w
  result = if x - wa <= wb - x: a else: b

# ---------------------------------------------------------------- selection

func selStartPos*(v: TextView): TextPos = min(v.fAnchor, v.fCaret)
func selEndPos*(v: TextView): TextPos = max(v.fAnchor, v.fCaret)
func hasSelection*(v: TextView): bool = v.fAnchor != v.fCaret

func selectedCols*(v: TextView, line: int): Slice[int] =
  ## The selected bytes of a line; empty when `b < a`. `b` is `high(int)` when
  ## the line break is selected too.
  result = 0 .. -1
  let a = v.selStartPos
  let b = v.selEndPos
  if a == b or line < a.line or line > b.line: return
  result.a = if line == a.line: a.col else: 0
  result.b = if line == b.line: b.col - 1 else: high(int)

proc selText*(v: TextView): string =
  ## The selected text; lines are separated by "\n".
  result = ""
  if not v.hasSelection: return
  let a = v.selStartPos
  let b = v.selEndPos
  for line in a.line .. min(b.line, v.lineTotal - 1):
    let s = v.lineText(line)
    let first = if line == a.line: min(a.col, s.len) else: 0
    let stop = if line == b.line: min(b.col, s.len) else: s.len
    if line > a.line: result.add '\n'
    if stop > first: result.add s[first ..< stop]

proc setSelection(v: TextView, anchor, caret: TextPos) =
  v.fHasCaret = true
  if anchor == v.fAnchor and caret == v.fCaret: return
  let was = (v.selStartPos, v.selEndPos)
  let had = v.hasSelection
  v.fAnchor = anchor
  v.fCaret = caret
  if not had and not v.hasSelection: return
  if (v.selStartPos, v.selEndPos) == was: return
  v.invalidate()
  if v.onSelectionChange != nil: v.onSelectionChange(v)

func clampPos(v: TextView, p: TextPos): TextPos =
  {.cast(noSideEffect).}:
    let n = v.lineTotal
    if n == 0 or p.line < 0: return (0, 0)
    let line = min(p.line, n - 1)
    let s = v.lineText(line)
    result = (line, if p.line > line: s.len else: snapIndex(s, p.col))

proc select*(v: TextView, first, last: TextPos) =
  ## Selects from `first` up to `last`.
  v.setSelection(v.clampPos(first), v.clampPos(last))

proc selectAll*(v: TextView) = v.select((0, 0), (high(int), 0))

proc clearSelection*(v: TextView) = v.setSelection(v.fCaret, v.fCaret)

proc forgetSelection*(v: TextView) =
  ## For a descendant whose text was replaced.
  v.fPressed = false
  v.fDragging = false
  v.setSelection((0, 0), (0, 0))
  v.fHasCaret = false

proc dropLines*(v: TextView, count: int) =
  ## For a descendant that removed its first `count` lines: the selection stays
  ## on its text.
  func moved(p: TextPos): TextPos =
    if p.line < count: (0, 0) else: (p.line - count, p.col)
  v.fPivot = [moved(v.fPivot[0]), moved(v.fPivot[1])]
  v.setSelection(moved(v.fAnchor), moved(v.fCaret))

proc copyToClipboard*(v: TextView) =
  ## Copies the selected text, if any.
  if v.hasSelection: editClipboardSet(v.selText)

proc publishPrimary(v: TextView) =
  if not v.hasSelection: return
  let s = v.selText
  if s.len <= MaxPrimarySelectionBytes: editPrimarySet(s)

method hasEditMenu*(v: TextView): bool = true

method editCommands*(v: TextView): set[EditCommand] =
  result = {}
  if v.hasSelection: result.incl cmdCopy
  if v.lineTotal > 0: result.incl cmdSelectAll

method runEditCommand*(v: TextView, cmd: EditCommand) =
  case cmd
  of cmdCopy: v.copyToClipboard()
  of cmdSelectAll: v.selectAll()
  else: discard

method textInputRect*(v: TextView): RectF =
  ## Where the edit menu opens by keyboard.
  let area = v.textArea
  if not v.fHasCaret or v.lineTotal == 0: return rectF(area.x, area.y, 1, 1)
  let r = v.rectOfPos(v.fCaret)
  rectF(clamp(r.x, area.x, max(area.right, area.x)),
        clamp(r.y, area.y, max(area.bottom - r.h, area.y)), 1, r.h)

# -------------------------------------------------------------------- mouse

proc stopDrag(v: TextView) =
  v.fPressed = false
  v.fDragging = false
  if v.fDragTimer != nil: v.fDragTimer.enabled = false

proc unitAt(v: TextView, p: TextPos): array[2, TextPos] =
  ## The word or line around `p`.
  let s = v.lineText(p.line)
  if v.fUnit == suLine: return [(p.line, 0), (p.line, s.len)]
  let (a, b) = wordRangeIn(s, p.col)
  [(p.line, a), (p.line, b)]

proc dragTo(v: TextView) =
  if v.lineTotal == 0: return
  let area = v.textArea
  let p = v.textPosAt(v.fDragX, clamp(v.fDragY, area.y, max(area.bottom - 1, area.y)))
  if v.fUnit == suChar:
    v.setSelection(v.fAnchor, p)
    return
  # Whole words or lines, always with the one the drag started on.
  let u = v.unitAt(p)
  if u[0] < v.fPivot[0]: v.setSelection(v.fPivot[1], u[0])
  else: v.setSelection(v.fPivot[0], max(u[1], v.fPivot[1]))

method doMouseDown*(v: TextView, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  procCall doMouseDown(ScrollingControl(v), button, shift, x, y)
  if button != mbLeft or not v.isEnabled or v.lineTotal == 0 or y < v.textArea.y: return
  let p = v.textPosAt(x, y)
  let now = getMonoTime()
  let near = abs(x - v.fPressX) <= DragStart and abs(y - v.fPressY) <= DragStart
  v.fPressed = true
  v.fDragging = false
  if ssDouble in shift:
    v.fUnit = suWord
    v.fDoubleAt = now
  elif near and (now - v.fDoubleAt).inMilliseconds < 600:
    v.fUnit = suLine                       # third click of a triple click
    v.fDoubleAt = MonoTime()
  else:
    v.fUnit = suChar
  v.fPressX = x
  v.fPressY = y
  if v.fUnit != suChar:
    v.fPivot = v.unitAt(p)
    v.setSelection(v.fPivot[0], v.fPivot[1])
  elif ssShift in shift and v.fHasCaret: v.setSelection(v.fAnchor, p)
  else: v.setSelection(p, p)

method doMouseMove*(v: TextView, shift: ShiftState, x, y: float32) =
  procCall doMouseMove(ScrollingControl(v), shift, x, y)
  if not v.fPressed: return
  if ssLeft notin shift:
    v.stopDrag()
    return
  if not v.fDragging:
    if abs(x - v.fPressX) < DragStart and abs(y - v.fPressY) < DragStart: return
    v.fDragging = true
  v.fDragX = x
  v.fDragY = y
  v.dragTo()
  let area = v.textArea
  let outside = y < area.y or y > area.bottom or x < area.x or x > area.right
  if outside and v.fDragTimer == nil:
    v.fDragTimer = newTimer(nil, DragScrollMs)
    v.fDragTimer.onTimer = proc(t: Timer) =
      if not v.fDragging: return
      let area = v.textArea
      let step = v.scrollLineSize
      let dx = if v.fDragX < area.x: -step.w elif v.fDragX > area.right: step.w else: 0
      let dy = if v.fDragY < area.y: -step.h elif v.fDragY > area.bottom: step.h else: 0
      v.scrollText(dx, dy)
      v.dragTo()
  if v.fDragTimer != nil: v.fDragTimer.enabled = outside

method doMouseUp*(v: TextView, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft:
    if v.fPressed: v.publishPrimary()
    v.stopDrag()
  procCall doMouseUp(ScrollingControl(v), button, shift, x, y)

method captureLost*(v: TextView) =
  v.stopDrag()
  procCall captureLost(ScrollingControl(v))

method visibilityChanged*(v: TextView) =
  if not v.isShowing: v.stopDrag()
  procCall visibilityChanged(ScrollingControl(v))

method doEnter*(v: TextView) =
  procCall doEnter(ScrollingControl(v))
  if v.hasSelection: v.invalidate()        # its colour changes

method doExit*(v: TextView) =
  v.stopDrag()
  if v.hasSelection: v.invalidate()
  procCall doExit(ScrollingControl(v))

method releaseResources*(v: TextView) =
  v.stopDrag()
  if v.fDragTimer != nil: v.fDragTimer.free()
  v.fDragTimer = nil
  procCall releaseResources(ScrollingControl(v))

# ----------------------------------------------------------------- keyboard

proc revealPos(v: TextView, p: TextPos) =
  let r = v.rectOfPos(p)
  let area = v.textArea
  let dx = if r.x < area.x: r.x - area.x elif r.x > area.right - 2: r.x - area.right + 2
           else: 0
  let dy = if r.y < area.y: r.y - area.y elif r.bottom > area.bottom: r.bottom - area.bottom
           else: 0
  if dx != 0 or dy != 0: v.scrollText(dx, dy)

proc verticalFrom(v: TextView, p: TextPos, dir: float32): TextPos =
  ## The position a visual line above or below `p`.
  let r = v.rectOfPos(p)
  result = p
  # In small steps, as the next line may have another height or a gap before it.
  for i in 1 .. 60:
    let y = (if dir < 0: r.y else: r.bottom) + dir * float32(i) * 3
    let q = v.textPosAt(r.x, y)
    if v.rectOfPos(q).y != r.y: return q

proc extendBy(v: TextView, key: Key, word: bool): bool =
  ## Shift with a movement key; false when the key is not one.
  if key notin [keyLeft, keyRight, keyUp, keyDown, keyHome, keyEnd]: return false
  if v.lineTotal == 0: return true
  if not v.fHasCaret:                      # start with what is on screen
    let area = v.textArea
    let p = v.textPosAt(area.x, area.y)
    v.fAnchor = p
    v.fCaret = p
  let c = v.fCaret
  let s = v.lineText(c.line)
  let last = v.lineTotal - 1
  var p = c
  case key
  of keyLeft:
    if c.col > 0: p.col = if word: wordLeftIn(s, c.col) else: prevCluster(s, c.col)
    elif c.line > 0: p = (c.line - 1, v.lineText(c.line - 1).len)
  of keyRight:
    if c.col < s.len: p.col = if word: wordRightIn(s, c.col) else: nextCluster(s, c.col)
    elif c.line < last: p = (c.line + 1, 0)
  of keyUp: p = v.verticalFrom(c, -1)
  of keyDown: p = v.verticalFrom(c, 1)
  of keyHome: p = if word: (0, 0) else: (c.line, 0)
  else: p = if word: (last, v.lineText(last).len) else: (c.line, s.len)
  v.setSelection(v.fAnchor, p)
  v.revealPos(p)
  v.publishPrimary()
  result = true

method doKeyDown*(v: TextView, key: var Key, shift: ShiftState) =
  procCall doKeyDown(ScrollingControl(v), key, shift)
  if key == Key(0) or not v.isEnabled or ssAlt in shift or ssSuper in shift: return
  let ctrl = ssCtrl in shift
  if ssShift in shift:
    if v.extendBy(key, ctrl): key = Key(0)
  elif ctrl and key == 'a'.key:
    v.selectAll()
    v.publishPrimary()
    key = Key(0)
  elif ctrl and (key == 'c'.key or key == keyInsert) and v.hasSelection:
    v.copyToClipboard()
    key = Key(0)

proc initTextView*(v: TextView, owner: Component = nil) =
  v.initScrollingControl(owner, scrollsChildren = false)
  v.tabStop = true
