## CodeEdit decorations (squiggles, underlines, backgrounds) and the hover
## callbacks, headless (offscreen SDL).

import std/[unittest, os, strutils]
import nimvcl
import nimvcl/controls/codeedit

proc newShown(): Form =
  result = newForm(nil, 640, 480)
  result.show()

proc mk(f: Form, text = ""): CodeEdit =
  result = newCodeEdit(f, "", 10, 10, 600, 400)
  result.setBounds(10, 10, 600, 400)
  if text.len > 0: result.text = text
  result.setFocus()

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))
proc typeText(f: Form, s: string) =
  Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s))
proc move(f: Form, x, y: float32) =
  Application.dispatch(PlatformEvent(kind: ekMouseMove, windowId: f.win.id, x: x, y: y))
proc settle(f: Form) = discard f.paintIfDirty()

proc pt(e: CodeEdit, line, col: int): (float32, float32) =
  ## Form coordinates inside the character at (line, col).
  let p = e.pointOfPos((line, col))
  (e.left + p.x + 2, e.top + p.y + e.rowHeight / 2)

proc deco(a, b: CodePos, kind = dkSquiggleError, tag = 0, tip = ""): Decoration =
  Decoration(startPos: a, endPos: b, kind: kind, tag: tag, tip: tip)

proc tags(ds: seq[Decoration]): seq[int] =
  for d in ds: result.add d.tag

suite "codeedit decorations":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "layers are independent; clear removes one":
    let f = newShown()
    let e = f.mk("let x = 1\nlet y = 2\n")
    e.setDecorations("lsp", @[deco((0, 4), (0, 5), tag = 1), deco((1, 4), (1, 5), tag = 2)])
    e.setDecorations("spell", @[deco((0, 0), (0, 3), dkUnderline, tag = 3)])
    check e.decorations("lsp").len == 2 and e.decorations("spell").len == 1
    e.clearDecorations("lsp")
    check e.decorations("lsp").len == 0 and e.decorations("spell").len == 1
    e.setDecorations("spell", @[])
    check e.decorations("spell").len == 0 and e.decorationsAt((0, 1)).len == 0

  test "decorationsAt: single line, multi-line, zero width, reversed":
    let f = newShown()
    let e = f.mk("abcdef\nghijkl\nmnop")
    e.setDecorations("a", @[deco((0, 1), (0, 3), tag = 1),           # "bc"
                            deco((0, 4), (2, 2), dkBackground, tag = 2),
                            deco((1, 2), (1, 2), dkSquiggleInfo, tag = 3),   # zero width: "i"
                            deco((2, 4), (2, 4), tag = 4)])           # zero width at EOL
    e.setDecorations("b", @[deco((1, 5), (1, 1), dkUnderline, tag = 5)])   # reversed
    check e.decorationsAt((0, 0)).tags == newSeq[int]()
    check e.decorationsAt((0, 1)).tags == @[1]
    check e.decorationsAt((0, 2)).tags == @[1]
    check e.decorationsAt((0, 3)).tags == newSeq[int]()                # end is exclusive
    check e.decorationsAt((0, 5)).tags == @[2]
    check e.decorationsAt((1, 0)).tags == @[2]
    check e.decorationsAt((1, 2)).tags == @[2, 3, 5]
    check e.decorationsAt((1, 3)).tags == @[2, 5]
    check e.decorationsAt((2, 1)).tags == @[2]
    check e.decorationsAt((2, 2)).tags == newSeq[int]()
    check e.decorationsAt((2, 4)).tags == @[4]
    check e.decorations("b")[0].startPos == (1, 1) and e.decorations("b")[0].endPos == (1, 5)

  test "edits move, shrink and drop decorations":
    let f = newShown()
    let e = f.mk("foo bar baz\nqux\n")
    e.setDecorations("d", @[deco((0, 4), (0, 7), tag = 1),     # bar
                            deco((0, 8), (0, 11), tag = 2),    # baz
                            deco((1, 0), (1, 3), tag = 3),     # qux
                            deco((1, 1), (1, 1), tag = 4)])    # zero width on "u"
    # typing before "bar" (at its start) pushes everything after it
    e.caretPos = (0, 4)
    f.typeText("XX")
    var d = e.decorations("d")
    check d[0].startPos == (0, 6) and d[0].endPos == (0, 9)
    check d[1].startPos == (0, 10) and d[3].startPos == (1, 1)
    # typing at the end of "bar" does not extend it
    e.caretPos = (0, 9)
    f.typeText("!")
    d = e.decorations("d")
    check d[0].endPos == (0, 9) and d[1].startPos == (0, 11)
    # a new line above "qux" shifts it down
    e.insertAt((0, 0), "top\n")
    d = e.decorations("d")
    check d[0].startPos == (1, 6) and d[2].startPos == (2, 0) and d[2].endPos == (2, 3)
    check d[3].startPos == (2, 1)
    # deleting part of "baz" shrinks it; deleting all of "bar" drops it
    e.replaceRange((1, 11), (1, 13), "")       # "ba" of baz
    d = e.decorations("d")
    check d.tags == @[1, 2, 3, 4]
    check d[1].startPos == (1, 11) and d[1].endPos == (1, 12)
    e.replaceRange((1, 6), (1, 9), "")
    check e.decorations("d").tags == @[2, 3, 4]
    # deleting the character of a zero-width decoration drops it
    e.replaceRange((2, 1), (2, 2), "")
    check e.decorations("d").tags == @[2, 3]
    # joining lines moves the decoration of the joined line
    e.replaceRange((1, e.lineAt(1).len), (2, 0), "")
    d = e.decorations("d")
    check d.tags == @[2, 3]
    check d[1].startPos.line == 1
    # undo keeps them aligned with the text that comes back
    check e.undo()
    check e.decorations("d")[1].startPos == (2, 0)

  test "reload clears decorations":
    let f = newShown()
    let e = f.mk("abc\ndef")
    e.setDecorations("d", @[deco((1, 0), (1, 2))])
    e.text = "other"
    check e.decorations("d").len == 0
    e.setDecorations("d", @[deco((0, 0), (0, 2))])
    let path = getTempDir() / "tcodeedit_lsp_reload.txt"
    writeFile(path, "x\ny\n")
    e.loadFromFile(path)
    removeFile(path)
    check e.decorations("d").len == 0
    # a load straight into the model (not an edit) drops the replaced lines
    e.setDecorations("d", @[deco((1, 0), (1, 1))])
    e.model.setText("new\ntext\nhere")
    check e.decorations("d").len == 0

  test "paint with every kind (no crash), clipped and scrolled":
    let f = newShown()
    var long = ""
    for i in 0 ..< 400: long.add "word "
    let e = f.mk("let x = 1\n\tlet é = 2\n" & long & "\nend")
    e.setDecorations("lsp", @[deco((0, 4), (0, 5), dkSquiggleError),
                              deco((1, 1), (1, 4), dkSquiggleWarning),
                              deco((1, 5), (1, 7), dkSquiggleInfo),
                              deco((0, 9), (0, 9), dkSquiggleError),     # at EOL
                              deco((2, 0), (2, 1990), dkSquiggleWarning),
                              deco((0, 2), (3, 1), dkBackground),
                              Decoration(startPos: (3, 0), endPos: (3, 3), kind: dkUnderline,
                                         color: rgba(255, 0, 255, 255))])
    f.settle()
    e.scrollTo(3000, 0)
    f.settle()
    e.scrollTo(0, 0)
    for s in [1.0'f32, 1.5, 2.0]:
      Application.forceScale = s
      e.invalidate()
      f.settle()
    Application.forceScale = 0
    e.enabled = false
    f.settle()
    check e.decorations("lsp").len == 7

suite "codeedit hover":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "fires once after the delay, again on another position, ends on move":
    let f = newShown()
    let e = f.mk("alpha beta\ngamma")
    var hovers: seq[(CodePos, HoverArea)]
    var ends = 0
    e.onHover = proc(e: CodeEdit, pos: CodePos, area: HoverArea, p: PointF) =
      hovers.add (pos, area)
    e.onHoverEnd = proc(e: CodeEdit) = inc ends
    e.hoverDelay = 0.05
    let (x, y) = e.pt(0, 6)
    f.move(x, y)
    e.checkHover()
    check hovers.len == 0                     # not yet
    sleep(80)
    e.checkHover()
    check hovers == @[((0, 6), haText)] and e.isHovering
    f.move(x + 1, y)                          # same character: nothing new
    sleep(80)
    e.checkHover()
    check hovers.len == 1 and ends == 0
    let (x2, y2) = e.pt(1, 2)
    f.move(x2, y2)
    check ends == 1 and not e.isHovering
    sleep(80)
    e.checkHover()
    check hovers[^1] == ((1, 2), haText)

  test "zero delay fires on the move; gutter; end on leave and keys":
    let f = newShown()
    let e = f.mk("one\ntwo\nthree" & "\nx".repeat(100))
    f.settle()                                # lays out the scroll bars
    var hovers: seq[(CodePos, HoverArea, PointF)]
    var ends = 0
    e.onHover = proc(e: CodeEdit, pos: CodePos, area: HoverArea, p: PointF) =
      hovers.add (pos, area, p)
    e.onHoverEnd = proc(e: CodeEdit) = inc ends
    e.hoverDelay = 0
    let (x, y) = e.pt(1, 1)
    f.move(x, y)
    check hovers.len == 1 and hovers[0][0] == (1, 1) and hovers[0][1] == haText
    check abs(hovers[0][2].x - (x - e.left)) < 0.01 and abs(hovers[0][2].y - (y - e.top)) < 0.01
    # leaving the control ends it
    f.move(635, 475)
    check ends == 1 and not e.isHovering
    # gutter
    f.move(e.left + e.viewport.x + 4, y)
    check hovers[^1][0] == (1, 0) and hovers[^1][1] == haGutter
    # a key ends it
    f.key(keyRight)
    check ends == 2
    # past the end of a line
    let (_, y3) = e.pt(0, 0)
    f.move(e.left + 500, y3)
    check hovers[^1][0] == (0, 3)
    # a scroll ends it
    e.scrollTo(0, 30)
    check ends == 3 and not e.isHovering
    e.scrollTo(0, 0)
    # typing ends it
    f.move(x, y)
    check e.isHovering
    f.typeText("z")
    check ends == 4 and not e.isHovering
    # without onHover nothing is tracked
    e.onHover = nil
    f.move(x + 20, y)
    check not e.isHovering and ends == 4

  test "free stops the hover timer":
    let f = newShown()
    let e = f.mk("abc")
    var hovers = 0
    e.onHover = proc(e: CodeEdit, pos: CodePos, area: HoverArea, p: PointF) = inc hovers
    let (x, y) = e.pt(0, 1)
    f.move(x, y)
    e.free()
    sleep(500)
    Application.processMessages()
    check hovers == 0
