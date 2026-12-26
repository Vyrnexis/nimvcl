## `TextView`: base of the read-only views whose text can be selected and copied
## (`RichView`, `DiffView`).
##
## Mouse: drag, Shift+click, double click for a word, triple click for a line;
## dragging past an edge scrolls. Keyboard: Shift with the arrows (Ctrl for
## words), Home and End extends, Ctrl+A selects all, Ctrl+C copies. A right click
## shows the standard edit menu. On Linux a finished selection is also the primary
## selection, which a middle click pastes.
##
## `find` marks all matches and selects the next one; `findBar.textView = view`
## links a `FindBar`. F3 and Shift+F3 go to the next and previous match.
##
## A position is a line and a byte index in the plain text of that line. A
## descendant decides what a line is and overrides `lineTotal`, `lineText`,
## `textPosAt` and `rectOfPos`; it paints what `selectedCols` returns.

import std/[monotimes, times]
import ../core/timer
import ../graphics/[canvas, color, geometry]
import ./[common, scrolling, textutil, edit, findbar, search]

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
    fSearch: Searcher              ## nil: nothing to find
    fFindText: string
    fFindOpts: SearchOptions
    fBar: FindBar
    onSelectionChange*: NotifyEvent

const
  DragScrollMs = 45
  DragStart = 4'f32                ## px before a press becomes a drag
  MatchColor = hex"#f59e0b"         ## as in `CodeEdit`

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

proc clearSelection*(v: TextView) =
  if v.hasSelection: v.setSelection(v.fCaret, v.fCaret)

proc stopDrag(v: TextView) =
  v.fPressed = false
  v.fDragging = false
  if v.fDragTimer != nil: v.fDragTimer.enabled = false

proc forgetSelection*(v: TextView) =
  ## For a descendant whose text was replaced.
  v.stopDrag()
  v.setSelection((0, 0), (0, 0))
  v.fHasCaret = false

proc dropLines*(v: TextView, count: int) =
  ## For a descendant that removed its first `count` lines: the selection stays
  ## on its text.
  func moved(p: TextPos): TextPos =
    if p.line < count: (0, 0) else: (p.line - count, p.col)
  v.fPivot = [moved(v.fPivot[0]), moved(v.fPivot[1])]
  # A lone caret goes with its line; else Shift with an arrow key would later
  # start from the first line.
  if not v.hasSelection and v.fCaret.line < count: v.fHasCaret = false
  if not v.fHasCaret:
    v.fAnchor = (0, 0)
    v.fCaret = (0, 0)
    return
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

proc `textView=`*(b: FindBar, v: TextView)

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
  if v.fBar != nil: v.fBar.textView = nil
  if v.fDragTimer != nil: v.fDragTimer.free()
  v.fDragTimer = nil
  procCall releaseResources(ScrollingControl(v))

# --------------------------------------------------------------------- find

proc revealPos(v: TextView, p: TextPos)

iterator matchesOf*(v: TextView, line: int): Slice[int] =
  ## The found text in a line, for a descendant to paint.
  if v.fSearch != nil:
    for m in v.fSearch.matchesIn(v.lineText(line)): yield m.a .. m.b - 1

proc paintMatch*(c: Canvas, r: RectF) =
  ## Marks found text, over it.
  c.fillRect(r, MatchColor.withAlpha(70))
  c.frameRect(r, MatchColor.withAlpha(150), 1)

func hasMatches*(v: TextView): bool = v.fSearch != nil
  ## Whether there is a search, so matches may have to be painted.

proc updateFindStatus*(v: TextView) =
  ## Counts the matches for the linked bar. For a descendant whose text was
  ## replaced.
  if v.fBar == nil: return
  if v.fSearch == nil:
    let bad = v.fFindText.len > 0
    v.fBar.setStatus(if bad: "Invalid pattern" else: "", bad)
    return
  var count, current = 0
  let a = v.selStartPos
  let b = v.selEndPos
  for line in 0 ..< v.lineTotal:
    for m in v.matchesOf(line):
      inc count
      if a == (line, m.a) and b == (line, m.b + 1): current = count
  if count == 0: v.fBar.setStatus("No results", true)
  elif current > 0: v.fBar.setStatus($current & " of " & $count)
  else: v.fBar.setStatus($count & " found")

proc stepMatch(v: TextView, forward: bool, start: TextPos): bool =
  ## Selects the first match from `start` on, or the last one that ends there;
  ## goes on at the other end of the text.
  let n = v.lineTotal
  if v.fSearch == nil or n == 0: return false
  for i in 0 .. n:                         # the first line twice, for its other part
    let line = (start.line + (if forward: i else: n - i mod n)) mod n
    var hit = 0 .. -1
    for m in v.matchesOf(line):
      if forward:
        if i > 0 or m.a >= start.col:
          hit = m
          break
      elif i > 0 or m.b < start.col: hit = m
    if hit.b >= hit.a:
      v.setSelection((line, hit.a), (line, hit.b + 1))
      v.revealPos((line, hit.b + 1))
      v.revealPos((line, hit.a))
      return true
  result = false

proc findNext*(v: TextView, forward = true): bool {.discardable.} =
  ## Selects the next or previous match of the last `find`; false without one.
  result = v.stepMatch(forward, if forward: v.selEndPos else: v.selStartPos)
  v.updateFindStatus()

proc find*(v: TextView, text: string, opts = SearchOptions(ignoreCase: true)): bool {.discardable.} =
  ## Marks every place where `text` occurs and selects the first one from the
  ## selection on; "" ends the search. False when nothing was found or, with
  ## `opts.regex`, when the pattern is invalid.
  v.fFindText = text
  v.fFindOpts = opts
  v.fSearch = nil
  if text.len > 0:
    try: v.fSearch = newSearcher(text, opts)
    except RegexError: discard             # the bar shows it
  v.invalidate()
  result = v.stepMatch(true, v.selStartPos)
  if not result: v.clearSelection()
  v.updateFindStatus()

func findText*(v: TextView): string = v.fFindText

type
  TextViewLink = ref object of FindTargetLink
    bar: FindBar
    view: TextView

proc findFromBar(l: TextViewLink) =
  if l.view == nil: return
  l.view.find(l.bar.findText, SearchOptions(ignoreCase: not l.bar.matchCase,
                                            wholeWord: l.bar.wholeWord,
                                            regex: l.bar.useRegex))

method targetFindChange(l: TextViewLink) = l.findFromBar()
method targetOptionsChange(l: TextViewLink) = l.findFromBar()
method targetStep(l: TextViewLink, forward: bool) =
  if l.view != nil: l.view.findNext(forward)
method targetClose(l: TextViewLink) =
  if l.view == nil: return
  l.bar.visible = false
  if l.view.canFocus: l.view.setFocus()
method targetVisibilityChanged(l: TextViewLink) =
  # A closed bar takes the marks away; opened again it brings them back.
  if l.view == nil: return
  if l.bar.visible: l.findFromBar()
  else: l.view.find("")
method targetRelease(l: TextViewLink) =
  let v = l.view
  l.view = nil
  if v == nil: return
  v.fBar = nil
  v.find("")

proc textView*(b: FindBar): TextView =
  ## The `RichView` or `DiffView` this bar searches, or nil.
  if b.targetLink != nil and b.targetLink of TextViewLink: TextViewLink(b.targetLink).view
  else: nil

proc `textView=`*(b: FindBar, v: TextView) =
  ## Links a standalone bar to a view (nil unlinks): the find field, the options,
  ## the steps and the counter work on it. A view has one bar; the replace part
  ## does nothing. Show the bar and focus `findEdit` to start a search.
  if b.textView == v and (v != nil or b.targetLink == nil or not (b.targetLink of TextViewLink)): return
  if b.targetLink != nil:
    let old = b.targetLink
    b.targetLink = nil
    old.targetRelease()
  b.setStatus("")
  if v == nil: return
  if v.fBar != nil: v.fBar.textView = nil
  let link = TextViewLink(bar: b, view: v)
  b.targetLink = link
  v.fBar = b
  if b.visible: link.findFromBar()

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
    let hit = v.rectOfPos(v.textPosAt(r.x, y))
    # Again inside that line, as a gap counts as the end of the line above it.
    if hit.y != r.y: return v.textPosAt(r.x, hit.y + hit.h / 2)
  # The gap is larger, such as the filler rows of a `DiffView`.
  let line = p.line + int(dir)
  if line >= 0 and line < v.lineTotal:
    let next = v.rectOfPos((line, if dir < 0: v.lineText(line).len else: 0))
    result = v.textPosAt(r.x, next.y + next.h / 2)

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
  if key == keyF3 and not ctrl and v.fSearch != nil:
    v.findNext(ssShift notin shift)
    key = Key(0)
  elif ssShift in shift:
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
