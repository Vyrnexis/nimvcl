## CodeEdit with `wordWrap`, headless (offscreen SDL).

import std/[unittest, strutils, monotimes, times, importutils, random]
import nimvcl
import nimvcl/controls/codeedit {.all.}
import nimvcl/controls/[wrapmap, textutil]
privateAccess(CodeEdit)

editClipboardGet = proc(): string = ""
editClipboardSet = proc(s: string) = discard
editPrimaryGet = proc(): string = ""
editPrimarySet = proc(s: string) = discard

const Long = "    let words = \"" & "alpha beta gamma delta ".repeat(12) & "\""

proc mk(text: string, w = 300'f32, h = 200'f32): (Form, CodeEdit) =
  let f = newForm(nil, 640, 480)
  let e = newCodeEdit(f, "", 10, 10, w, h)
  e.text = text
  e.wordWrap = true
  f.show()
  e.setFocus()
  discard f.paintIfDirty()
  (f, e)

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k, shift: shift))
proc typeText(f: Form, s: string) =
  Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s))
proc compose(f: Form, s: string) =
  Application.dispatch(PlatformEvent(kind: ekTextEditing, windowId: f.win.id, text: s,
                                     editStart: -1, editLength: 0))
proc mouse(f: Form, kind: EventKind, x, y: float32, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: mbLeft, clicks: 1, shift: shift))
proc yOf(e: CodeEdit, line, col: int): float32 = e.pointOfPos((line, col)).y
proc xOf(e: CodeEdit, line, col: int): float32 = e.pointOfPos((line, col)).x

proc rowStarts(e: CodeEdit, line: int): seq[int] =
  ## The columns where the rows of `line` begin, from the positions on screen.
  result = @[0]
  for c in 1 .. e.lineAt(line).len:
    if e.yOf(line, c) > e.yOf(line, c - 1) + 1: result.add c

suite "word wrap: rows":
  test "off by default, one row per line":
    let f = newForm(nil, 640, 480)
    let e = newCodeEdit(f, Long & "\nx", 10, 10, 300, 200)
    f.show()
    check not e.wordWrap and e.rowsOfLine(0) == 1
    check e.maxScrollX > 0
    f.free()

  test "a long line takes several rows inside the view, indented like the line":
    let (f, e) = mk("a\n" & Long & "\nz")
    check e.rowsOfLine(0) == 1 and e.rowsOfLine(1) > 3
    check e.maxScrollX == 0
    let starts = e.rowStarts(1)
    check starts.len == e.rowsOfLine(1)
    for s in starts[1 .. ^1]:
      check e.lineAt(1)[s - 1] == ' '
      check abs(e.xOf(1, s) - e.xOf(1, 4)) < 0.01
    for c in 0 .. e.lineAt(1).len:
      check e.xOf(1, c) + 2 <= e.viewport.right
    check abs(e.yOf(2, 0) - (e.yOf(0, 0) + float32(1 + starts.len) * e.rowHeight)) < 0.01
    f.free()

  test "typing, a new line and undo change the rows":
    let (f, e) = mk("one\ntwo\nthree")
    e.caretPos = (1, 3)
    for _ in 0 ..< 12: f.typeText(" more")
    let n = e.rowsOfLine(1)
    check n > 1
    check abs(e.yOf(2, 0) - e.yOf(1, 0) - float32(n) * e.rowHeight) < 0.01
    f.key(keyEnter)
    check e.rowsOfLine(1) == n and e.rowsOfLine(2) == 1
    while e.canUndo: e.undo()
    check e.text == "one\ntwo\nthree" and e.rowsOfLine(1) == 1
    check e.contentH == float64(8 + 3 * e.rowHeight)
    f.free()

  test "a narrower view breaks again and keeps its top row":
    let (f, e) = mk((Long & "\n").repeat(60), 400)
    e.ensureVisible(40)
    let top = e.topLine
    check top > 10
    e.width = 260
    discard f.paintIfDirty()
    check e.topLine == top
    e.width = 560
    discard f.paintIfDirty()
    check e.topLine == top
    e.wordWrap = false
    check e.topLine == top and e.maxScrollX > 0
    e.wordWrap = true
    check e.topLine == top and e.maxScrollX == 0
    f.free()

  test "folded lines take no rows, the others all of theirs":
    let (f, e) = mk("proc a() =\n" & Long & "\n" & Long & "\n\nproc b() =\n  discard")
    e.language = "nim"
    let n = e.rowsOfLine(1) + e.rowsOfLine(2)
    let y = e.yOf(4, 0)
    e.toggleFold(0)
    check abs(y - e.yOf(4, 0) - float32(n) * e.rowHeight) < 0.01
    discard f.paintIfDirty()
    e.toggleFold(0)
    check abs(y - e.yOf(4, 0)) < 0.01
    f.free()

suite "word wrap: caret and mouse":
  test "Up and Down go by rows and keep their column":
    let (f, e) = mk(Long & "\nend of it, and some more")
    let starts = e.rowStarts(0)
    e.caretPos = (0, 10)
    let x = e.xOf(0, 10)
    for k in 1 ..< starts.len:
      f.key(keyDown)
      check e.caretLine == 0 and e.caretCol >= starts[k]
      check e.rowStarts(0).len == starts.len
    f.key(keyDown)
    check e.caretLine == 1
    check abs(e.xOf(1, e.caretCol) - x) < e.charWidth
    for k in 0 ..< starts.len: f.key(keyUp)
    check e.caretPos == (line: 0, col: 10)
    f.free()

  test "End and Home stop at the row first":
    let (f, e) = mk(Long)
    let starts = e.rowStarts(0)
    e.caretPos = (0, starts[1] + 3)
    f.key(keyEnd)
    check e.caretCol == starts[2] - 1
    f.key(keyEnd)
    check e.caretCol == Long.len
    e.caretPos = (0, starts[1] + 3)
    f.key(keyHome)
    check e.caretCol == starts[1]
    f.key(keyHome)
    check e.caretCol == 4
    f.key(keyHome)
    check e.caretCol == 0
    f.free()

  test "a click lands on the row clicked, also past its end":
    let (f, e) = mk(Long)
    let starts = e.rowStarts(0)
    let y = 10 + e.yOf(0, starts[1]) + e.rowHeight / 2
    f.mouse(ekMouseDown, 10 + e.xOf(0, starts[1] + 5), y)
    f.mouse(ekMouseUp, 10 + e.xOf(0, starts[1] + 5), y)
    check e.caretCol == starts[1] + 5
    f.mouse(ekMouseDown, 10 + e.viewport.right - 1, y)
    f.mouse(ekMouseUp, 10 + e.viewport.right - 1, y)
    check e.caretCol == starts[2] - 1
    f.free()

  test "dragging past the end of a cut word selects the whole row":
    let (f, e) = mk("x".repeat(200))
    let starts = e.rowStarts(0)
    let y = 10 + e.yOf(0, 0) + e.rowHeight / 2
    f.mouse(ekMouseDown, 10 + e.xOf(0, 0), y)
    f.mouse(ekMouseMove, 10 + e.viewport.right - 1, y, {ssLeft})
    f.mouse(ekMouseUp, 10 + e.viewport.right - 1, y)
    check e.selectedText.len == starts[1]
    f.free()

  test "hover past the end of a row is not the next word":
    let (f, e) = mk(Long)
    var hits: seq[CodePos] = @[]
    e.hoverDelay = 0
    e.onHover = proc(e: CodeEdit, pos: CodePos, area: HoverArea, pt: PointF) = hits.add pos
    let starts = e.rowStarts(0)
    f.mouse(ekMouseMove, 10 + e.viewport.right - 1, 10 + e.yOf(0, 0) + 3)
    check hits.len > 0 and hits[^1].col == Long.len and hits[^1].col != starts[1]
    f.free()

  test "several carets move by rows":
    let (f, e) = mk(Long & "\n" & Long)
    e.caretPos = (0, 6)
    e.addCaret((1, 6))
    f.key(keyDown)
    check e.extraCarets.len == 1
    check e.caretLine == 0 and e.extraCarets[0].pos.line == 1
    check e.caretCol == e.extraCarets[0].pos.col and e.caretCol > 6
    discard f.paintIfDirty()
    f.free()

  test "a composition wraps with the line and leaves no row behind":
    let (f, e) = mk("some words in a line that", 330)
    e.caretPos = (0, e.lineAt(0).len)
    check e.rowsOfLine(0) == 1
    f.compose(" composed text that is long")
    check e.rowsOfLine(0) > 1
    discard f.paintIfDirty()
    check e.caretRect.y > e.yOf(0, 0)
    f.compose("")
    check e.rowsOfLine(0) == 1
    f.compose(" composed text that is long")
    f.typeText("!")
    check e.rowsOfLine(0) == 1 and e.lineAt(0).endsWith("!")
    f.free()

  test "text set before the form is shown wraps with the real font":
    let f = newForm(nil, 640, 480)
    let e = newCodeEdit(f, "", 10, 10, 300, 200)
    e.wordWrap = true
    e.text = "世界".repeat(30)
    check e.rowsOfLine(0) >= 1
    f.show()
    discard f.paintIfDirty()
    let starts = e.rowStarts(0)
    check starts.len == e.rowsOfLine(0)
    for s in starts[1 .. ^1]:
      check e.xOf(0, prevCluster(e.lineAt(0), s)) + 14 <= e.viewport.right
    f.free()

  test "find scrolls to the row of the match and paints it":
    let (f, e) = mk((Long & "\n").repeat(20) & "x".repeat(300) & "needle", 300)
    check e.find("needle")
    discard f.paintIfDirty()
    let y = e.yOf(20, e.selection.startPos.col)
    check y >= 0 and y + e.rowHeight <= e.viewport.bottom + 1
    f.free()

suite "word wrap: everything together":
  test "random edits, folds and sizes keep rows and positions consistent":
    var rng = initRand(5)
    let (f, e) = mk("", 300, 220)
    e.language = "nim"
    e.stickyScroll = true
    e.showMinimap = true
    e.showWhitespace = true
    e.setSearch("a")
    const parts = ["proc a() =\n", "  let x = 1\n", "alpha beta ", "世界 ", "\t", "x".repeat(60),
                   "\n", "  if a:\n    b\n", "👩‍💻", "é", "(", ")"]
    for step in 0 ..< 250:
      let line = rng.rand(e.lineCount - 1)
      case rng.rand(9)
      of 0 .. 4:
        e.caretPos = (line, rng.rand(e.lineAt(line).len))
        f.typeText(parts[rng.rand(parts.high)].replace("\n", ""))
        if rng.rand(1) == 0: f.key(keyEnter)
      of 5:
        e.select((line, 0), (min(line + rng.rand(3), e.lineCount - 1), 2))
        f.key(keyBackspace)
      of 6: e.undo()
      of 7: (if e.canFold(line): e.toggleFold(line))
      of 8: e.width = float32(200 + rng.rand(400))
      else:
        f.key(if rng.rand(1) == 0: keyPageDown else: keyUp)
        e.setDecorations("d", @[Decoration(startPos: (line, 0), endPos: (line, 40),
                                           kind: dkSquiggleError)])
      discard f.paintIfDirty()
      # the counts are those of a fresh count
      var total = 0
      var starts: seq[int] = @[]
      var indent = 0'f32
      for l in 0 ..< e.lineCount:
        wrapLine(e.lineAt(l), e.wrapRule, starts, indent)
        check e.rowsOfLine(l) == starts.len + 1
        if e.isLineVisible(l): total += starts.len + 1
      check e.contentH == 8 + float64(total) * float64(e.rowHeight)
      let l = e.topLine
      # (joined emoji next to other wide characters measure differently as a run)
      if e.isLineVisible(l) and e.stickyHeaders.len == 0 and "👩" notin e.lineAt(l):
        for c in [0, e.lineAt(l).len div 2, e.lineAt(l).len]:
          var col = 0                 # the caret stop at or before c
          while col < c and nextCluster(e.lineAt(l), col) <= c:
            col = nextCluster(e.lineAt(l), col)
          let p: CodePos = (l, col)
          let at = e.pointOfPos(p)
          if at.y >= 0 and at.y < e.viewport.bottom:
            check e.posAtPoint(at.x + 0.1, at.y + 2) == p
    f.free()

  test "big files":
    const N = when defined(release): 500_000 else: 20_000
    let (f, e) = mk("")
    var s = ""
    for i in 0 ..< N:
      s.add (if i mod 10 == 0: Long[0 .. 150] else: "  let value = compute(a, b)")
      s.add '\n'
    template ms(body: untyped): float =
      let t0 = getMonoTime()
      body
      float((getMonoTime() - t0).inMicroseconds) / 1000
    let load = ms: e.text = s
    let resize = ms:
      e.width = 420
      discard f.paintIfDirty()
    e.ensureVisible(N div 2)
    discard f.paintIfDirty()
    e.caretPos = (N div 2, 3)
    var worst = 0.0
    for _ in 0 ..< 20:
      worst = max(worst, ms do:
        f.typeText("q")
        discard f.paintIfDirty())
    let enter = ms:
      f.key(keyEnter)
      discard f.paintIfDirty()
    echo "  ", N, " lines: load ", load, ", new width ", resize, ", key ", worst,
         ", Enter ", enter, " ms"
    when defined(release): check resize < 500 and worst < 60
    f.free()

  test "one line of 2 MB":
    let (f, e) = mk("")
    let t0 = getMonoTime()
    e.text = "word ".repeat(400_000)
    e.ensureVisible(0, 1_000_000)
    discard f.paintIfDirty()
    e.caretPos = (0, 1_000_000)
    f.typeText("q")
    discard f.paintIfDirty()
    f.key(keyDown)
    discard f.paintIfDirty()
    echo "  ", (getMonoTime() - t0).inMilliseconds, " ms"
    check e.caretCol > 1_000_000
    f.free()
