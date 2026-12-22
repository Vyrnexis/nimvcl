## CodeEdit sticky scroll, headless (offscreen SDL).

import std/[unittest, strutils, importutils]
import nimvcl
import nimvcl/controls/[codeedit, highlight]
privateAccess(CodeEdit)

# 0 module:   1 outer:   2 inner:   3..12 body   13 tail of outer
# 14..19 tail of module   20 next:   21..50 body
proc sample(): string =
  var l = @["proc module() =", "  proc outer() =", "    proc inner() ="]
  for i in 0 ..< 10: l.add "      echo " & $i
  l.add "    echo \"outer\""
  for i in 0 ..< 6: l.add "  echo " & $i
  l.add "proc next() ="
  for i in 0 ..< 30: l.add "  echo " & $i
  l.join("\n")

proc mk(text: string): (Form, CodeEdit) =
  let f = newForm(nil, 640, 480)
  f.show()
  let e = newCodeEdit(f, "", 10, 10, 600, 200)
  e.setBounds(10, 10, 600, 200)
  e.language = "nim"
  e.text = text
  e.stickyScroll = true
  e.setFocus()
  discard f.paintIfDirty()
  (f, e)

proc scrollToRow(e: CodeEdit, row: int) =
  e.scrollTo(0, 4 + float64(row) * float64(e.rowHeight))

proc click(f: Form, e: CodeEdit, x, y: float32) =
  for kind in [ekMouseDown, ekMouseUp]:
    Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id,
      x: e.left + x, y: e.top + y, button: mbLeft, clicks: 1))

proc caretClear(e: CodeEdit): bool =
  e.caretRect.y >= e.viewport.y + float32(e.stickyHeaders.len) * e.rowHeight - 0.5

type
  UnguardedHl = ref object of Highlighter
    overlongCalls: int

method lexLine(h: UnguardedHl, line: string, state: LexState,
               tokens: var seq[Token]): LexState =
  if line.len > h.maxLineBytes: inc h.overlongCalls
  h.emit(tokens, 0, line.len, tkKeyword)
  state

suite "sticky scroll":
  test "off by default; 5 lines":
    let e = newCodeEdit(nil, sample())
    check not e.stickyScroll
    check e.stickyMaxLines == 5
    check e.stickyHeaders.len == 0

  test "nested headers stack, and leave when their block is scrolled past":
    let (f, e) = mk(sample())
    check e.stickyHeaders.len == 0
    e.scrollToRow(6)
    check e.topLine == 6
    check e.stickyHeaders == @[0, 1, 2]
    e.scrollToRow(11)                 # inner has no line left below the pins
    check e.stickyHeaders == @[0, 1]
    e.scrollToRow(12)                 # the line under the pins ends outer
    check e.stickyHeaders == @[0]
    e.scrollToRow(18)
    check e.stickyHeaders == @[0]
    e.scrollToRow(19)                 # module's last line would be hidden
    check e.stickyHeaders.len == 0
    e.scrollToRow(20)
    check e.stickyHeaders.len == 0
    e.scrollToRow(30)
    check e.stickyHeaders == @[20]
    f.invalidate()
    discard f.paintIfDirty()

  test "a block is pinned only while some of it shows below":
    var l = @["proc a() =", "  echo 1", "proc b() =", "  echo 2", "  echo 3"]
    for i in 0 ..< 30: l.add "echo " & $i
    let (_, e) = mk(l.join("\n"))
    e.scrollToRow(1)                  # a's only body line is at the top
    check e.stickyHeaders.len == 0
    e.scrollToRow(3)
    check e.stickyHeaders == @[2]
    e.scrollToRow(4)
    check e.stickyHeaders.len == 0

  test "stickyMaxLines keeps the outermost; folding off pins nothing":
    let (_, e) = mk(sample())
    e.scrollToRow(6)
    e.stickyMaxLines = 2
    check e.stickyHeaders == @[0, 1]
    e.stickyMaxLines = 0
    check e.stickyHeaders.len == 0
    e.stickyMaxLines = 5
    e.folding = false
    check e.stickyHeaders.len == 0

  test "rows are counted in the folded view":
    let (_, e) = mk(sample())
    e.toggleFold(2)
    e.scrollToRow(8)                  # below the folded inner
    check e.topLine == 18
    check e.stickyHeaders == @[0]

  test "the cache follows edits":
    let (_, e) = mk(sample())
    e.scrollToRow(6)
    check e.stickyHeaders == @[0, 1, 2]
    e.insertAt((0, 0), "# one\n# two\n")
    e.scrollToRow(8)
    check e.stickyHeaders == @[2, 3, 4]
    e.replaceRange((4, 0), (5, 0), "")    # the inner header is gone
    e.scrollToRow(8)
    check e.stickyHeaders == @[2, 3]

  test "the cache follows unfold and foldKinds":
    let (_, e) = mk(sample())
    e.toggleFold(2)
    e.scrollToRow(2)
    check e.stickyHeaders == @[0]
    e.toggleFold(2)
    e.scrollToRow(2)
    check e.stickyHeaders == @[0, 1, 2]
    e.foldKinds = {fkBrackets}
    check e.stickyHeaders.len == 0
    e.foldKinds = {fkIndent}
    check e.stickyHeaders == @[0, 1, 2]

  test "clicking a pinned header whose row is not its slot":
    let (f, e) = mk("# a\n# b\n" & sample())
    let vp = e.viewport
    e.scrollToRow(32)
    check e.stickyHeaders == @[22]
    f.click(e, e.pointOfPos((34, 2)).x + 1, vp.y + e.rowHeight * 0.5'f32)
    check e.caretLine == 22
    check e.topLine == 22             # row 22 in slot 0
    check abs(e.caretRect.y - vp.y) < 1
    e.scrollToRow(8)
    check e.stickyHeaders == @[2, 3, 4]
    f.click(e, e.pointOfPos((10, 4)).x + 1, vp.y + e.rowHeight * 1.5'f32)
    check e.caretLine == 3
    check e.topLine == 2              # row 3 in slot 1
    check abs(e.caretRect.y - (vp.y + e.rowHeight)) < 1

  test "a gutter click on a pinned row goes to column 0":
    let (f, e) = mk("proc wide(" & "a, ".repeat(100) & "b: int) =\n" &
                    "  echo 1\n".repeat(30))
    e.scrollTo(300, 4 + 5 * float64(e.rowHeight))
    check e.stickyHeaders == @[0]
    f.click(e, e.viewport.x + e.markerWidth + e.numbersWidth / 2,
            e.viewport.y + e.rowHeight * 0.5'f32)
    check (e.caretLine, e.caretCol) == (0, 0)

  test "without stickyScroll the top rows are ordinary text":
    let (f, e) = mk(sample())
    e.stickyScroll = false
    e.scrollToRow(8)
    let x = e.pointOfPos((8, 6)).x + 1
    let y = e.viewport.y + e.rowHeight * 1.5'f32
    check e.posAtPoint(x, y) == (9, 6)
    let top = e.scrollPosY
    f.click(e, x, y)
    check (e.caretLine, e.caretCol) == (9, 6)
    check e.scrollPosY == top

  test "clicking a pinned row goes to its header":
    let (f, e) = mk(sample())
    e.scrollToRow(8)
    let vp = e.viewport
    let x = e.pointOfPos((8, 9)).x + 1
    let y = vp.y + e.rowHeight * 1.5'f32
    check e.posAtPoint(x, y).line == 1
    f.click(e, x, y)
    check e.caretLine == 1
    check e.topLine == 0
    check e.stickyHeaders.len == 0
    check abs(e.caretRect.y - (vp.y + 4 + e.rowHeight)) < 1
    e.scrollToRow(8)
    f.click(e, x, vp.y + e.rowHeight * 0.5'f32)
    check e.caretLine == 0
    check e.topLine == 0

  test "a followed caret is never under the pinned rows":
    let (f, e) = mk(sample())
    e.scrollToRow(30)
    e.gotoLine(8)
    check e.caretClear
    e.caretPos = (12, 0)
    for _ in 0 ..< 10:
      Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: keyUp))
      check e.caretClear
    check e.caretLine == 2

  test "a large file":
    var l: seq[string]
    for i in 0 ..< 3000:
      l.add ["proc p" & $i & "() =", "  if true:", "    echo 1", "    echo 2", "    echo 3"]
    let (f, e) = mk(l.join("\n"))
    e.gotoLine(10_003)
    e.scrollToRow(10_002)
    check e.stickyHeaders == @[10_000, 10_001]
    discard f.paintIfDirty()

  test "far jump and sticky headers guard overlong lines for custom highlighters":
    let dense = "x+".repeat(20_000)
    var lines = newSeq[string](5500)
    for i in 0 ..< lines.len:
      if i mod 5 == 0: lines[i] = "proc p" & $i & "() ="
      else: lines[i] = "  echo " & $i
    lines[5201] = "  echo " & dense
    let (f, e) = mk(lines.join("\n"))
    let hl = UnguardedHl()
    hl.maxLineBytes = 1024
    e.foldKinds = {fkIndent}
    e.highlighter = hl

    e.gotoLine(5201, 0)
    e.scrollToRow(5201)
    check e.stickyHeaders == @[5200]
    # Lowering maxLineBytes invalidates the cache (cleanCount == 0), so both
    # sticky header 5200 (14 B) and visible line 5201 (40 KB) are overlong on a
    # far jump past ExactAhead.
    hl.maxLineBytes = 8
    f.invalidate()
    discard f.paintIfDirty()
    check e.fApprox
    check hl.overlongCalls == 0
    check e.lineAt(5201) == "  echo " & dense
    let k = e.fWinLines.find(5201)
    require k >= 0
    check e.fWinToks[k] == @[Token(start: 0, len: e.lineAt(5201).len, kind: tkText)]
    # navigation remains responsive on the overlong line
    e.caretPos = (5201, 0)
    Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: keyEnd))
    check e.caretCol == e.lineAt(5201).len
    Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: keyHome))
    check e.caretCol in [0, 2]
