## Memo tests, headless (offscreen SDL): events go through Application.dispatch
## like the loop does.

import std/[unittest, strutils, monotimes, times]
import sdl3 except Color
import nimvcl/core/[types, control, form, application, input]
import nimvcl/platform/[events, window]
import nimvcl/graphics/[context, geometry, color]
import nimvcl/controls/[edit, memo, button, common]

var
  clip = ""
  changes = 0

editClipboardGet = proc(): string = clip
editClipboardSet = proc(s: string) = clip = s

proc newShown(): Form =
  result = newForm(nil, 400, 300)
  result.show()

proc mkMemo(f: Form, text = "", x = 10'f32, y = 10'f32, w = 240'f32, h = 120'f32): Memo =
  result = newMemo(f, text, x, y, w, h)
  result.setBounds(x, y, w, h)

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))
proc ctrl(f: Form, c: char, extra: ShiftState = {}) = f.key(c.key, {ssCtrl} + extra)
proc typeText(f: Form, s: string) =
  Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s))
proc compose(f: Form, s: string, start = -1, length = 0) =
  Application.dispatch(PlatformEvent(kind: ekTextEditing, windowId: f.win.id,
                                     text: s, editStart: start, editLength: length))
proc mouse(f: Form, kind: EventKind, x, y: float32, clicks = 1,
           shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: mbLeft, clicks: clicks, shift: shift))
proc settle(f: Form) = discard f.paintIfDirty()

proc widthOf(f: Form, m: Memo, s: string): float32 =
  f.ctx.measureDevice(s, m.font).w / f.ctx.scale

proc pt(f: Form, m: Memo, line, col: int): (float32, float32) =
  ## Form coordinates of the caret slot (line, col) of a non-wrapped, unscrolled
  ## memo.
  let rh = m.rowHeight
  (m.left + 7 + f.widthOf(m, m.lineAt(line)[0 ..< col]),
   m.top + 5 + float32(line) * rh + rh / 2)

proc clickAt(f: Form, x, y: float32, clicks = 1, shift: ShiftState = {}) =
  f.mouse(ekMouseDown, x, y, clicks, shift)
  f.mouse(ekMouseUp, x, y, 1, shift)

suite "memo":
  setup:
    Application.init()
    Application.forceScale = 0
    clip = ""
    changes = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "word wrap: row bookkeeping survives line inserts and deletes without a paint":
    let f = newShown()
    let m = f.mkMemo("", w = 120, h = 140)
    m.wordWrap = true
    settle(f)
    m.beginUpdate()
    for i in 0 ..< 300: m.lines.add "alpha beta gamma delta epsilon " & $i
    m.lines.insert(5, "x")
    m.lines.delete(0)
    m.endUpdate()
    settle(f)
    var sum = 0
    for i in 0 ..< m.lines.count:
      m.caretPos = (i, 0)
      sum += 1
    check m.lines.count == 300 and sum == 300
    check m.visualRowCount >= 300 * 2
    let rows = m.visualRowCount
    m.lines.delete(10)
    check m.visualRowCount < rows

  test "beginUpdate batches onChange; addStrings keeps caret and undo":
    let f = newShown()
    let m = f.mkMemo("one\ntwo")
    m.setFocus()
    var n = 0
    m.onChange = proc(s: Control) = inc n
    m.beginUpdate()
    m.beginUpdate()
    m.lines.add "three"
    m.lines.add "four"
    m.endUpdate()
    check n == 0
    m.endUpdate()
    check n == 1 and m.lines.count == 4
    m.caretPos = (1, 1)
    f.typeText("Z")
    check m.canUndo
    n = 0
    m.lines.addStrings(["five", "six\nseven"])
    check n == 1 and m.lines.count == 7 and m.lines[6] == "seven"
    check m.caretPos == (1, 2) and m.canUndo
    m.undo()
    check m.lines[1] == "two" and m.lines.count == 7
    let p = newMemo(nil)
    p.lines.addStrings(["a", "b"])
    check p.lines.count == 2

  test "lines.add splits at newlines on a pristine memo too":
    let m = newMemo(nil)
    m.lines.add "a\nb"
    check m.lines.count == 2 and m.lines[0] == "a" and m.lines[1] == "b"
    let n = newMemo(nil)
    n.lines.add "x"
    n.lines.add "a\nb"
    check n.lines.count == 3 and n.lines[2] == "b"

  test "typing and Enter make lines, onChange once per change":
    let f = newShown()
    let m = f.mkMemo()
    m.onChange = proc(s: Control) = inc changes
    m.setFocus()
    f.typeText("hello")
    check m.text == "hello" and m.caretPos == (0, 5) and changes == 1
    f.key(keyEnter)
    check m.text == "hello\n" and m.caretPos == (1, 0) and changes == 2
    f.typeText("wörld")
    check m.text == "hello\nwörld" and m.lines.count == 2
    check m.lines[1] == "wörld"
    check m.selStart == 12 and m.selLength == 0

  test "Enter does not reach the default button while wantReturns":
    let f = newShown()
    let m = f.mkMemo()
    let b = newButton(f, "OK", 10, 150)
    b.isDefault = true
    var clicks = 0
    b.onClick = proc(s: Control) = inc clicks
    m.setFocus()
    f.key(keyEnter)
    check clicks == 0 and m.lines.count == 2
    m.wantReturns = false
    f.key(keyEnter)
    check clicks == 1 and m.lines.count == 2
    f.typeText("a\nb")                  # line breaks in text input become spaces
    check m.text == "\na b"

  test "Tab: moves focus unless wantTabs":
    let f = newShown()
    let m = f.mkMemo()
    let b = newButton(f, "OK", 10, 150)
    m.setFocus()
    f.key(keyTab)
    check m.text == "" and f.activeControl == Control(b)
    m.setFocus()
    m.wantTabs = true
    f.key(keyTab)
    check m.text == "\t" and f.activeControl == Control(m)
    f.typeText("x")
    check m.text == "\tx"

  test "navigation and selection keys":
    let f = newShown()
    let m = f.mkMemo("one two\nthree\nfour five six")
    m.setFocus()
    f.key(keyHome, {ssCtrl})
    check m.caretPos == (0, 0)
    f.key(keyRight, {ssCtrl})
    check m.caretPos == (0, 4)
    f.key(keyDown)
    check m.caretPos == (1, 4)
    f.key(keyDown)
    f.key(keyUp)
    check m.caretPos.line == 1
    f.key(keyEnd)
    check m.caretPos == (1, 5)
    f.key(keyDown, {ssShift})
    check m.selText.startsWith("\nfour") or m.selText.len > 0
    f.key(keyLeft)
    check m.selLength == 0
    f.key(keyEnd, {ssCtrl})
    check m.caretPos == (2, 13)
    f.key(keyHome, {ssShift})
    check m.selText == "four five six"
    f.ctrl('a')
    check m.selText == m.text
    f.key(keyRight)
    check m.caretPos == (2, 13)

  test "up and down keep the pixel column across short lines":
    let f = newShown()
    let m = f.mkMemo("abcdefgh\nab\nabcdefgh")
    m.setFocus()
    m.caretPos = (0, 6)
    f.key(keyDown)
    check m.caretPos == (1, 2)
    f.key(keyDown)
    check m.caretPos == (2, 6)
    f.key(keyUp); f.key(keyUp)
    check m.caretPos == (0, 6)
    f.key(keyUp)
    check m.caretPos == (0, 0)
    f.key(keyDown, {ssCtrl, ssShift})
    f.key(keyDown); f.key(keyDown); f.key(keyDown)
    check m.caretPos == (2, 8)

  test "Shift+Backspace deletes like Backspace":
    let f = newShown()
    let m = f.mkMemo("abc")
    m.setFocus()
    m.caretPos = (0, 3)
    f.key(keyBackspace, {ssShift})
    check m.text == "ab"

  test "backspace joins lines, delete pulls the next line up":
    let f = newShown()
    let m = f.mkMemo("ab\ncd")
    m.setFocus()
    m.caretPos = (1, 0)
    f.key(keyBackspace)
    check m.text == "abcd" and m.caretPos == (0, 2)
    f.key(keyEnter)
    check m.text == "ab\ncd"
    f.key(keyLeft)
    f.key(keyDelete)
    check m.text == "abcd"

  test "undo and redo keys across line edits":
    let f = newShown()
    let m = f.mkMemo()
    m.setFocus()
    f.typeText("ab")
    f.key(keyEnter)
    f.typeText("cd")
    check m.text == "ab\ncd"
    f.ctrl('z')
    check m.text == "ab\n"
    f.ctrl('z')
    check m.text == "ab"
    f.ctrl('z')
    check m.text == ""
    f.ctrl('y')
    check m.text == "ab"
    f.ctrl('z', {ssShift})              # Ctrl+Shift+Z redoes
    check m.text == "ab\n"
    f.ctrl('y')
    check m.text == "ab\ncd"

  test "clipboard: copy, cut and paste multi-line text":
    let f = newShown()
    let m = f.mkMemo("one\ntwo\nthree")
    m.setFocus()
    m.select(2, 5)
    f.ctrl('c')
    check clip == "e\ntwo"
    f.ctrl('x')
    check m.text == "on\nthree"
    m.caretPos = (1, 5)
    clip = "x\r\ny\rz"
    f.ctrl('v')
    check m.text == "on\nthreex\ny\nz" and m.lines.count == 4
    f.key(keyInsert, {ssShift})
    check m.lines.count == 6
    m.readOnly = true
    f.ctrl('v')
    check m.lines.count == 6
    f.typeText("q")
    check m.lines.count == 6

  test "readOnly keeps navigation, maxLength limits":
    let f = newShown()
    let m = f.mkMemo("abc\ndef")
    m.setFocus()
    m.readOnly = true
    f.key(keyEnd, {ssCtrl})
    f.key(keyBackspace)
    f.typeText("x")
    f.key(keyEnter)
    check m.text == "abc\ndef" and m.caretPos == (1, 3)
    m.readOnly = false
    m.maxLength = 8
    f.typeText("ghi")
    check m.text == "abc\ndefg"
    m.text = "waytoolongtext"
    check m.text == "waytoolo"            # text= is cut to maxLength too
    m.maxLength = 0

  test "placeholder, selStart/selLength in byte offsets":
    let f = newShown()
    let m = f.mkMemo()
    m.placeholder = "type here"
    check m.showsPlaceholder
    m.text = "héllo\nwörld"
    check not m.showsPlaceholder
    m.select(0, "héllo\nwö".len)
    check m.selText == "héllo\nwö"
    check m.selStart == 0 and m.selLength == "héllo\nwö".len
    m.selStart = 3
    check m.caretPos == (0, 3) and m.selLength == 0
    m.selLength = 4
    check m.selText == "llo\n" or m.selText.len == 4
    m.selLength = high(int)
    check m.selText == "llo\nwörld"
    m.select(1, high(int))
    check m.selText == "éllo\nwörld"
    m.select(-1, 1)
    check m.selText == "h"
    settle(f)

  test "lines API":
    let f = newShown()
    let m = f.mkMemo()
    m.lines.add "a"
    check m.text == "a" and m.lines.count == 1
    m.lines.add "b"
    m.lines.insert(1, "x")
    check m.text == "a\nx\nb"
    m.lines[0] = "A"
    m.lines.delete(1)
    check m.text == "A\nb"
    var all: seq[string]
    for s in m.lines: all.add s
    check all == @["A", "b"]
    m.lines.clear()
    check m.text == "" and m.lines.count == 1

  test "mouse: click, shift+click, drag across lines, double and triple click":
    let f = newShown()
    let m = f.mkMemo("hello world\nsecond line\nthird")
    settle(f)
    let (x1, y1) = f.pt(m, 0, 5)
    f.clickAt(x1, y1)
    check m.caretPos == (0, 5)
    let (x2, y2) = f.pt(m, 1, 3)
    f.clickAt(x2, y2, shift = {ssShift})
    check m.selText == " world\nsec"
    # drag
    let (x3, y3) = f.pt(m, 0, 2)
    let (x4, y4) = f.pt(m, 2, 3)
    f.mouse(ekMouseDown, x3, y3)
    f.mouse(ekMouseMove, x4, y4, shift = {ssLeft})
    f.mouse(ekMouseUp, x4, y4)
    check m.selText == "llo world\nsecond line\nthi"
    # double click selects the word, triple the line
    let (x5, y5) = f.pt(m, 1, 9)
    f.mouse(ekMouseDown, x5, y5, 2, {ssDouble})
    f.mouse(ekMouseUp, x5, y5)
    check m.selText == "line"
    f.mouse(ekMouseDown, x5, y5)
    f.mouse(ekMouseUp, x5, y5)
    check m.selText == "second line\n"
    # click below the text goes to the end
    f.clickAt(m.left + 50, m.top + m.height - 3)
    check m.caretPos == (2, 5)

  test "word wrap: visual rows, Up/Down/Home/End by visual line":
    let f = newShown()
    let m = f.mkMemo("", w = 120, h = 140)
    m.text = "alpha beta gamma delta epsilon zeta eta theta\nshort"
    m.wordWrap = true
    settle(f)
    check m.visualRowCount > 2
    let rows = m.visualRowCount
    check m.hScrollBar.visible == false and m.contentSize.w == 0
    m.setFocus()
    f.key(keyHome, {ssCtrl})
    f.key(keyDown)
    check m.caretPos.line == 0 and m.caretPos.col > 0 and m.visualRowOfCaret == 1
    f.key(keyHome)
    let startOfRow1 = m.caretPos.col
    check startOfRow1 > 0
    f.key(keyEnd)
    check m.caretPos.line == 0 and m.visualRowOfCaret == 1 and m.caretPos.col > startOfRow1
    f.key(keyEnd, {ssCtrl})
    check m.caretPos == (1, 5) and m.visualRowOfCaret == rows - 1
    f.key(keyUp)
    check m.caretPos.line == 0
    # wrap off: one row per line and a horizontal bar for long lines
    m.wordWrap = false
    settle(f)
    check m.visualRowCount == 2
    check m.contentSize.w > m.width
    check m.hScrollBar.visible
    m.wordWrap = true
    check m.visualRowCount == rows

  test "wrapped caret and click hit the same slot":
    let f = newShown()
    let m = f.mkMemo("", w = 120, h = 140)
    m.wordWrap = true
    m.text = "alpha beta gamma delta epsilon zeta"
    settle(f)
    m.caretPos = (0, 14)               # inside "gamma"/"delta"
    let r = m.caretRect
    let p = m.posAtPoint(r.x, r.y + r.h / 2)
    check p == (0, 14)

  test "scrolling keeps the caret visible":
    let f = newShown()
    var s = ""
    for i in 0 ..< 200: s.add "line " & $i & "\n"
    let m = f.mkMemo(s)
    m.setFocus()
    settle(f)
    check m.vScrollBar.visible and m.scrollPos.y == 0
    f.key(keyEnd, {ssCtrl})
    var r = m.caretRect
    check m.scrollPos.y > 0
    check r.y >= m.viewport.y and r.bottom <= m.viewport.bottom + 0.5
    f.key(keyHome, {ssCtrl})
    check m.scrollPos.y == 0
    for _ in 0 ..< 30: f.key(keyDown)
    r = m.caretRect
    check r.y >= m.viewport.y and r.bottom <= m.viewport.bottom + 0.5
    f.key(keyPageDown)
    check m.caretPos.line > 30
    r = m.caretRect
    check r.y >= m.viewport.y and r.bottom <= m.viewport.bottom + 0.5
    f.key(keyPageUp)
    f.key(keyPageUp)
    check m.caretPos.line < 40
    # the wheel scrolls without moving the caret
    let c0 = m.caretPos
    Application.dispatch(PlatformEvent(kind: ekMouseWheel, windowId: f.win.id,
                                       x: m.left + 20, y: m.top + 20, dy: -1))
    check m.caretPos == c0 and m.scrollPos.y > 0

  test "scrollBars msNone: no bars; msVertical only":
    let f = newShown()
    var s = ""
    for i in 0 ..< 100: s.add "line " & $i & " " & "x".repeat(100) & "\n"
    let m = f.mkMemo(s)
    settle(f)
    check m.vScrollBar.visible and m.hScrollBar.visible
    m.scrollBars = msVertical
    settle(f)
    check m.vScrollBar.visible and not m.hScrollBar.visible
    m.scrollBars = msNone
    settle(f)
    check not m.vScrollBar.visible and not m.hScrollBar.visible

  test "IME composition is inline and does not touch the text":
    let f = newShown()
    let m = f.mkMemo("ab\ncd")
    m.setFocus()
    m.caretPos = (1, 1)
    let before = m.caretRect.x
    f.compose("にほ", 1, 0)
    check m.isComposing and m.compositionText == "にほ" and m.text == "ab\ncd"
    check m.caretRect.x > before
    check m.textInputRect.y == m.caretRect.y
    settle(f)
    f.typeText("日本")                  # commit
    check not m.isComposing and m.text == "ab\nc日本d"
    f.compose("x")
    f.compose("")
    check not m.isComposing
    m.readOnly = true
    f.compose("y")
    check not m.isComposing

  test "focus lost drops composition; unfocused memo draws without caret":
    let f = newShown()
    let m = f.mkMemo("ab")
    let o = newButton(f, "x", 10, 150)
    m.setFocus()
    f.compose("z")
    o.setFocus()
    check not m.isComposing and not m.caretVisible
    settle(f)

  test "text= clears IME composition even when line count shrinks":
    let f = newShown()
    let m = f.mkMemo("a\nb\nc")
    m.setFocus()
    m.caretPos = (2, 1)
    f.compose("にほ")
    check m.isComposing
    m.text = "one"
    check not m.isComposing and m.text == "one"
    settle(f)

  test "cut and paste fire onChange, repaint and follow the caret (review 5)":
    let f = newShown()
    let m = f.mkMemo(h = 60)
    var ch = 0
    m.onChange = proc(s: Control) = inc ch
    clip = "1\n2\n3\n4\n5\n6\n7\n8\n9"
    m.pasteFromClipboard()
    check ch == 1 and m.lineCount == 9
    settle f
    check m.scrollPos.y > 0                  # the caret line (last) is visible
    m.selectAll()
    ch = 0
    m.cutToClipboard()
    check ch == 1 and m.text == "" and clip.len > 0
    check m.scrollPos.y == 0

  test "lines.add fills only a pristine empty memo (review 20)":
    let f = newShown()
    let m = f.mkMemo()
    m.lines.add ""                           # first add into the pristine memo
    m.lines.add "b"
    check m.text == "\nb" and m.lines.count == 2
    let m2 = f.mkMemo()
    m2.text = "x"
    m2.lines[0] = ""
    m2.lines.add "y"                         # edited: appends
    check m2.text == "\ny"
    let m3 = f.mkMemo()
    m3.text = ""
    m3.lines.add "first"
    check m3.text == "first"
    m3.lines.clear()
    m3.lines.add "again"
    check m3.text == "again"

  test "text= compares the sanitised value (review 21)":
    let f = newShown()
    let m = f.mkMemo("ab")
    var ch = 0
    m.onChange = proc(s: Control) = inc ch
    m.text = "a\x01b"                        # sanitises to "ab"
    check ch == 0
    m.text = "a\r\nb"
    check ch == 1 and m.text == "a\nb"
    m.text = "a\rb"
    check ch == 1
    m.maxLength = 2
    m.text = "ab"
    check ch == 2 and m.text == "ab"
    m.text = "abcdef"                         # cut to "ab": same
    check ch == 2

  test "wantReturns = false: pasted, typed and IME breaks become spaces (review 25)":
    let f = newShown()
    let m = f.mkMemo()
    m.wantReturns = false
    m.setFocus()
    f.typeText("a\nb")
    check m.text == "a b"
    clip = "c\r\nd\ne"
    m.pasteFromClipboard()
    check m.text == "a bc d e" and m.lineCount == 1

  test "borderStyle = bsNone omits border and focus ring when focused":
    let f = newShown()
    let m = f.mkMemo(x = 20, y = 20, w = 120, h = 80)
    m.color = rgb(200, 220, 240)
    m.borderStyle = bsNone
    m.setFocus()
    settle(f)
    let raw = renderReadPixels(f.win.renderer, nil)
    doAssert raw != nil
    let surf = convertSurface(raw, PIXELFORMAT_RGBA32)
    destroySurface raw
    defer: destroySurface surf
    # Top edge of the memo (y = 20, x = 60) should be pure background, not focus ring
    let o = 20 * surf.pitch + 60 * 4
    let px = rgb(int(surf.pixels[o]), int(surf.pixels[o + 1]), int(surf.pixels[o + 2]))
    check px == rgb(200, 220, 240)

  test "selText=, insertText and replaceRange":
    let f = newShown()
    let m = f.mkMemo("hello world")
    var ch = 0
    m.onChange = proc(s: Control) = inc ch
    m.select(6, 5)
    m.selText = "nim"
    check m.text == "hello nim" and ch == 1 and m.canUndo
    check m.undo() and m.text == "hello world"
    m.caretPos = (0, 5)
    ch = 0
    check m.insertText("!")
    check m.text == "hello! world" and ch == 1
    ch = 0
    check m.replaceRange((0, 0), (0, 6), "hi")
    check m.text == "hi world" and ch == 1
    check m.undo() and m.text == "hello! world"
    # Works when readOnly
    m.readOnly = true
    m.select(0, 6)
    m.selText = "yo"
    check m.text == "yo world"
    check m.replaceRange((0, 3), (0, 8), "memo")
    check m.text == "yo memo"
    # Respects maxLength
    m.maxLength = 9
    m.caretPos = (0, 7)
    check m.insertText("12345")
    check m.text == "yo memo12"
    check not m.insertText("x")
    # Respects wantReturns = false
    m.maxLength = 0
    m.wantReturns = false
    m.caretPos = (0, 9)
    check m.insertText("\na\nb")
    check m.text == "yo memo12 a b"

  test "onSelectionChange fires once per change, never when unchanged":
    let f = newShown()
    let m = f.mkMemo("abc\ndef")
    var sc = 0
    m.onSelectionChange = proc(s: Control) = inc sc
    m.caretPos = (0, 0)                      # already at start: no fire
    check sc == 0
    m.setFocus()
    f.key(keyLeft)                           # already at start: no fire
    check sc == 0
    f.key(keyRight)                          # moves to (0, 1)
    check sc == 1
    m.caretPos = (0, 1)                      # same position: no fire
    check sc == 1
    m.select(0, 3)                           # selection changes
    check sc == 2
    m.select(0, 3)                           # same selection: no fire
    check sc == 2
    f.typeText("x")                          # typing moves caret
    check sc == 3
    m.selectAll()
    check sc == 4
    m.clearSelection()                       # collapses selection
    check sc == 5
    m.caretPos = (0, 0)
    sc = 0
    m.text = "new"                           # caret was already (0, 0)
    check sc == 0

  test "followEnd keeps scrolled to bottom unless user scrolled up":
    let f = newShown()
    let m = f.mkMemo(h = 60)
    m.followEnd = true
    for i in 1 .. 20:
      m.lines.add "line " & $i
    settle(f)
    check m.maxScrollY > 0
    check abs(m.scrollPosY - m.maxScrollY) < 1.0
    m.lines.add "line 21"
    settle(f)
    check abs(m.scrollPosY - m.maxScrollY) < 1.0
    # text= while at end stays at end
    m.text = m.text & "\nline 22"
    settle(f)
    check abs(m.scrollPosY - m.maxScrollY) < 1.0
    # insertText at end stays at end
    m.caretPos = (m.lineCount - 1, m.lineAt(m.lineCount - 1).len)
    m.insertText("\nline 23")
    settle(f)
    check abs(m.scrollPosY - m.maxScrollY) < 1.0
    # Scroll up: appending must not move the view
    m.scrollTo(0, 0)
    settle(f)
    m.lines.add "line 24"
    settle(f)
    check m.scrollPosY == 0

  test "alignment: caret, hit testing, wrap and overflow fallback":
    let f = newShown()
    let m = f.mkMemo("Hi", w = 240, h = 100)
    settle(f)
    m.caretPos = (0, 0)
    let xLeft = m.caretRect.x
    m.alignment = taCenter
    let xCenter = m.caretRect.x
    m.alignment = taRight
    let xRight = m.caretRect.x
    check xLeft < xCenter and xCenter < xRight
    for al in [taLeft, taCenter, taRight]:
      m.alignment = al
      m.caretPos = (0, 1)
      let cr = m.caretRect
      check m.posAtPoint(cr.x, cr.y + 2) == (0, 1)
    # Overflow line behaves as left aligned
    m.text = "this is a very long line that definitely overflows the memo viewport width"
    m.caretPos = (0, 0)
    m.alignment = taLeft
    let ol = m.caretRect.x
    m.alignment = taRight
    check m.caretRect.x == ol
    # Wrapped lines align per visual line
    m.wordWrap = true
    m.text = "alpha beta gamma delta epsilon zeta eta theta iota kappa"
    settle(f)
    m.alignment = taRight
    let rLast = m.posAtPoint(m.viewport.right - 10, m.viewport.y + m.rowHeight + 2)
    check rLast.line == 0 and rLast.col > 0

  test "modified tracks user edits and resets on text=":
    let f = newShown()
    let m = f.mkMemo("init")
    check not m.modified
    m.setFocus()
    f.typeText("!")
    check m.modified
    m.modified = false
    check not m.modified
    clip = "x"
    f.key('v'.key, {ssCtrl})
    check m.modified
    m.text = "reset"
    check not m.modified
    m.selectAll()
    f.key('x'.key, {ssCtrl})
    check m.modified
    m.modified = false
    f.key('z'.key, {ssCtrl})
    check m.modified
    m.modified = false
    f.key('y'.key, {ssCtrl})
    check m.modified

  test "hideSelection controls unfocused selection painting":
    let f = newShown()
    let m = f.mkMemo("selected", x = 20, y = 20, w = 160, h = 60)
    let other = f.mkMemo("other", x = 20, y = 100, w = 160, h = 40)
    check not m.hideSelection
    m.selectAll()
    other.setFocus()
    settle(f)
    proc pxAt(x, y: int): Color =
      let raw = renderReadPixels(f.win.renderer, nil)
      doAssert raw != nil
      let surf = convertSurface(raw, PIXELFORMAT_RGBA32)
      destroySurface raw
      defer: destroySurface surf
      let o = y * surf.pitch + x * 4
      rgb(int(surf.pixels[o]), int(surf.pixels[o + 1]), int(surf.pixels[o + 2]))
    let sx = int(m.left + 10)
    let sy = int(m.top + 6)
    check pxAt(sx, sy) == m.theme.selectionInactive
    m.hideSelection = true
    settle(f)
    check pxAt(sx, sy) == m.theme.surface

suite "memo large":
  setup:
    Application.init()
    Application.forceScale = 0
    clip = ""
  teardown:
    for f in openForms(): f.freeWindow()

  test "100,000 lines: open, edit, scroll, paint":
    let f = newShown()
    let m = f.mkMemo(w = 300, h = 200)
    var parts = newSeq[string](100_000)
    for i in 0 ..< parts.len: parts[i] = "line number " & $i & " with some more text"
    let big = parts.join("\n")
    var t0 = getMonoTime()
    m.text = big
    settle(f)
    let openMs = (getMonoTime() - t0).inMicroseconds.float / 1000
    check m.lines.count == 100_000
    m.setFocus()
    f.key(keyEnd, {ssCtrl})
    settle(f)
    check m.caretPos.line == 99_999
    check m.scrollPos.y > 1_000_000
    # typing in the middle of the document
    m.caretPos = (50_000, 4)
    settle(f)
    var worst = 0.0
    var total = 0.0
    const N = 40
    for i in 0 ..< N:
      t0 = getMonoTime()
      f.typeText("x")
      settle(f)
      let ms = (getMonoTime() - t0).inMicroseconds.float / 1000
      total += ms
      worst = max(worst, ms)
    check m.lines[50_000].startsWith("linexxxxxxxx")
    # Enter splits the line; Backspace joins it again (structural edits)
    var tn = 0.0
    for i in 0 ..< 10:
      t0 = getMonoTime()
      f.key(keyEnter)
      settle(f)
      f.key(keyBackspace)
      settle(f)
      tn = max(tn, (getMonoTime() - t0).inMicroseconds.float / 1000)
    check m.lines.count == 100_000
    # wheel scrolling paints
    t0 = getMonoTime()
    for i in 0 ..< 20:
      Application.dispatch(PlatformEvent(kind: ekMouseWheel, windowId: f.win.id,
                                         x: m.left + 20, y: m.top + 20, dy: -1))
      settle(f)
    let scrollMs = (getMonoTime() - t0).inMicroseconds.float / 1000 / 20
    echo "  100k lines: open+paint ", openMs.formatFloat(ffDecimal, 1), " ms; keystroke+paint avg ",
         (total / N).formatFloat(ffDecimal, 2), " ms, worst ", worst.formatFloat(ffDecimal, 2),
         " ms; Enter+Backspace pair worst ", tn.formatFloat(ffDecimal, 2),
         " ms; wheel+paint avg ", scrollMs.formatFloat(ffDecimal, 2), " ms"
    when defined(release):
      check worst < 50 and tn < 100
    else:
      check worst < 250 and tn < 400

  test "100,000 wrapped lines stay responsive":
    let f = newShown()
    let m = f.mkMemo(w = 200, h = 200)
    var parts = newSeq[string](100_000)
    for i in 0 ..< parts.len: parts[i] = "wrapped line " & $i & " that is long enough to wrap around"
    m.wordWrap = true
    var t0 = getMonoTime()
    m.text = parts.join("\n")
    settle(f)
    let openMs = (getMonoTime() - t0).inMicroseconds.float / 1000
    m.setFocus()
    m.caretPos = (60_000, 0)
    settle(f)
    var worst = 0.0
    for i in 0 ..< 20:
      t0 = getMonoTime()
      f.typeText("y")
      settle(f)
      worst = max(worst, (getMonoTime() - t0).inMicroseconds.float / 1000)
    check m.lines[60_000].startsWith("yyyyyyyyyyyyyyyyyyyywrapped")
    let r = m.caretRect
    check r.y >= m.viewport.y and r.bottom <= m.viewport.bottom + 0.5
    echo "  100k wrapped lines: open+paint ", openMs.formatFloat(ffDecimal, 1),
         " ms; keystroke+paint worst ", worst.formatFloat(ffDecimal, 2), " ms"
    when defined(release): check worst < 50
    else: check worst < 250
