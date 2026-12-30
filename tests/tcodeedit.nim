## CodeEdit tests, headless (offscreen SDL): events go through
## Application.dispatch like the loop does.

import std/[unittest, strutils, monotimes, times, os, importutils, sequtils]
import nimvcl
import nimvcl/controls/codeedit
privateAccess(CodeEdit)

const Sample = """proc foo(a: int): int =
  let x = a + 1
  if x > 2:
    result = x
  else:
    result = 0

type
  Point = object
    x, y: int

echo foo(3)
"""

var
  clip = ""
  primary = ""
  changes = 0
  moves: seq[CodePos]
  modEvents = 0

editClipboardGet = proc(): string = clip
editClipboardSet = proc(s: string) = clip = s
editPrimaryGet = proc(): string = primary
editPrimarySet = proc(s: string) = primary = s

proc newShown(): Form =
  result = newForm(nil, 640, 480)
  result.show()

proc mk(f: Form, text = "", lang = "", w = 600'f32, h = 400'f32): CodeEdit =
  result = newCodeEdit(f, "", 10, 10, w, h)
  result.setBounds(10, 10, w, h)
  if lang.len > 0: result.language = lang
  if text.len > 0: result.text = text
  result.setFocus()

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
           shift: ShiftState = {}, button = mbLeft) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))
proc settle(f: Form) = discard f.paintIfDirty()

proc pt(f: Form, e: CodeEdit, line, col: int): (float32, float32) =
  ## Form coordinates of the middle of the character at (line, col).
  let p = e.pointOfPos((line, col))
  (e.left + p.x + 2, e.top + p.y + e.rowHeight / 2)

proc clickAt(f: Form, x, y: float32, clicks = 1, shift: ShiftState = {}) =
  f.mouse(ekMouseDown, x, y, clicks, shift)
  f.mouse(ekMouseUp, x, y, 1, shift)

proc clickPos(f: Form, e: CodeEdit, line, col: int, shift: ShiftState = {}) =
  let (x, y) = f.pt(e, line, col)
  f.clickAt(x, y, 1, shift)

proc doubleClick(f: Form, x, y: float32) =
  f.mouse(ekMouseDown, x, y, 2, {ssDouble})
  f.mouse(ekMouseUp, x, y)

proc gutterX(e: CodeEdit, area: int): float32 =
  ## Form x inside the marker (0), number (1) or fold (2) column.
  let vp = e.viewport
  case area
  of 0: e.left + vp.x + e.markerWidth / 2
  of 1: e.left + vp.x + e.markerWidth + e.numbersWidth / 2
  else: e.left + vp.x + e.markerWidth + e.numbersWidth + e.foldWidth / 2

proc rowY(f: Form, e: CodeEdit, line: int): float32 =
  e.top + e.pointOfPos((line, 0)).y + e.rowHeight / 2

proc lines(e: CodeEdit): seq[string] =
  for i in 0 ..< e.lineCount: result.add e.lineAt(i)

suite "codeedit":
  setup:
    Application.init()
    Application.forceScale = 0
    clip = ""
    changes = 0
    modEvents = 0
    moves.setLen 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "typing, events and the modified flag":
    let f = newShown()
    let e = f.mk()
    e.onChange = proc(s: Control) = inc changes
    e.onCaretMove = proc(s: Control, l, c: int) = moves.add (l, c)
    e.onModifiedChanged = proc(s: Control) = inc modEvents
    f.typeText("hello")
    check e.text == "hello" and e.caretPos == (0, 5) and changes == 1
    check e.modified and modEvents == 1
    check moves[^1] == (0, 5)
    f.typeText("é世")
    check e.text == "helloé世" and e.caretPos == (0, 5 + 2 + 3)
    f.ctrl('z')
    check e.text == "hello"
    e.markSaved()
    check not e.modified and modEvents >= 2
    check e.lineCount == 1 and e.encoding == teUtf8

  test "modified= flags the text without a change, false is markSaved":
    let f = newShown()
    let e = f.mk()
    e.onModifiedChanged = proc(s: Control) = inc modEvents
    e.text = "abc"
    e.markSaved()
    let base = modEvents
    e.modified = true
    check e.modified and modEvents == base + 1 and e.text == "abc"
    f.typeText("x")
    f.ctrl('z')
    check e.text == "abc" and e.modified          # no saved state to come back to
    e.modified = false
    check not e.modified and modEvents == base + 2
    f.typeText("y")
    check e.modified
    f.ctrl('z')
    check not e.modified                          # back at the saved state

  test "read-only blocks editing but not navigation":
    let f = newShown()
    let e = f.mk("abc\ndef")
    e.readOnly = true
    f.typeText("x")
    f.key(keyBackspace)
    f.key(keyEnter)
    f.key(keyTab)
    check e.text == "abc\ndef"
    f.key(keyEnd, {ssCtrl})
    check e.caretPos == (1, 3)

  test "IME composition is inline and does not touch the text":
    let f = newShown()
    let e = f.mk("ab")
    e.caretPos = (0, 2)
    settle(f)
    let x0 = e.caretRect.x
    f.compose("にほ", 1, 0)
    check e.isComposing and e.compositionText == "にほ" and e.text == "ab"
    settle(f)
    check e.caretRect.x > x0
    f.compose("")
    check not e.isComposing and e.caretRect.x == x0
    f.compose("x")
    f.typeText("日本")
    check not e.isComposing and e.text == "ab日本"
    f.compose("k")
    e.setFocus()
    f.typeText("z")
    check e.text == "ab日本z"

  test "arrow keys, word moves, Home smart, End, Ctrl+Home/End":
    let f = newShown()
    let e = f.mk("  one two\nthree\n    four five")
    f.key(keyHome, {ssCtrl})
    check e.caretPos == (0, 0)
    f.key(keyHome)                                  # first non-blank
    check e.caretPos == (0, 2)
    f.key(keyHome)                                  # back to column 0
    check e.caretPos == (0, 0)
    f.key(keyEnd)
    check e.caretPos == (0, 9)
    f.key(keyLeft, {ssCtrl})
    check e.caretPos == (0, 6)
    f.key(keyRight, {ssCtrl})
    check e.caretPos == (0, 9)
    f.key(keyRight)
    check e.caretPos == (1, 0)
    f.key(keyLeft)
    check e.caretPos == (0, 9)
    f.key(keyDown)
    f.key(keyDown)
    check e.caretPos.line == 2
    f.key(keyUp)
    check e.caretPos.line == 1
    f.key(keyEnd, {ssCtrl})
    check e.caretPos == (2, 13)
    f.key(keyHome)
    check e.caretPos == (2, 4)

  test "Up and Down keep the visual column across short lines and tabs":
    let f = newShown()
    let e = f.mk("abcdefgh\nab\n\tabcdefgh")
    e.caretPos = (0, 6)
    f.key(keyDown)
    check e.caretPos == (1, 2)
    f.key(keyDown)
    check e.caretPos == (2, 3)                      # tab = 4 cells, column 6 -> 2 chars after it
    f.key(keyUp)
    f.key(keyUp)
    check e.caretPos == (0, 6)

  test "PageUp/PageDown move the caret and the view":
    let f = newShown()
    var s = ""
    for i in 0 ..< 300: s.add "line " & $i & "\n"
    let e = f.mk(s)
    settle(f)
    f.key(keyPageDown)
    check e.caretPos.line > 10
    let r = e.caretRect
    check r.y >= e.viewport.y - 0.5 and r.bottom <= e.viewport.bottom + 0.5
    let l1 = e.caretPos.line
    f.key(keyPageDown)
    check e.caretPos.line > l1 and e.scrollPos.y > 0
    f.key(keyPageUp)
    check e.caretPos.line == l1
    f.key(keyEnd, {ssCtrl})
    check e.caretPos.line == 300
    check e.topLine > 250

  test "Shift extends, Ctrl+A, selection collapse":
    let f = newShown()
    let e = f.mk("one two\nthree")
    f.key(keyRight, {ssShift})
    f.key(keyRight, {ssShift})
    check e.selectedText == "on"
    f.key(keyRight, {ssCtrl, ssShift})
    check e.selectedText == "one "
    f.key(keyDown, {ssShift})
    check e.selectedText == "one two\nthre"
    f.key(keyLeft)                                  # collapses to the start
    check e.caretPos == (0, 0) and not e.hasSelection
    f.ctrl('a')
    check e.selectedText == e.text
    f.key(keyRight)
    check e.caretPos == (1, 5)
    f.key(keyHome, {ssShift, ssCtrl})
    check e.selectedText == e.text

  test "undo, redo, Ctrl+Shift+Z":
    let f = newShown()
    let e = f.mk()
    f.typeText("abc")
    f.key(keyEnter)
    f.typeText("def")
    check e.text == "abc\ndef"
    f.ctrl('z')
    check e.text == "abc\n"
    f.ctrl('z')
    f.ctrl('z')
    check e.text == "" and not e.canUndo
    f.ctrl('y')
    check e.text == "abc"
    f.ctrl('z', {ssShift})
    check e.text == "abc\n"
    f.ctrl('z', {ssShift})
    check e.text == "abc\ndef"

  test "clipboard: copy, cut, paste, line copy and cut without selection":
    let f = newShown()
    let e = f.mk("one\ntwo\nthree")
    e.select((0, 0), (0, 3))
    f.ctrl('c')
    check clip == "one"
    f.ctrl('x')
    check e.text == "\ntwo\nthree"
    f.key(keyDown)
    f.ctrl('v')
    check e.text == "\nonetwo\nthree"
    e.caretPos = (2, 2)
    f.ctrl('c')                                     # whole line
    check clip == "three\n"
    f.ctrl('x')                                     # cut line
    check e.text == "\nonetwo"
    f.ctrl('v')                                     # pastes the line above the caret
    check e.lines == @["", "three", "onetwo"] and e.caretPos == (2, 2)
    f.key(keyInsert, {ssCtrl})
    f.key(keyInsert, {ssShift})
    check e.canUndo

  test "cut and paste preserve all lines of a collapsed block":
    let f = newShown()
    let original = "proc a() =\n  echo 1\n  echo 2\nlet x = 2"
    let e = f.mk(original, "nim")
    e.folding = true
    check e.foldMap.collapse(0)
    e.caretPos = (0, 2)
    e.cutToClipboard()
    check clip == "proc a() =\n  echo 1\n  echo 2\n"
    check e.text == "let x = 2"
    e.pasteFromClipboard()
    check e.text == original
    check e.caretPos == (3, 2)

  test "copying the same bytes as a selection cancels line paste":
    let f = newShown()
    let e = f.mk("abc\nxyz")
    e.caretPos = (0, 0)
    e.copyToClipboard()
    e.select((0, 0), (1, 0))
    e.copyToClipboard()
    e.caretPos = (1, 1)
    e.pasteFromClipboard()
    check e.text == "abc\nxabc\nyz"

  test "Ctrl+Shift+D duplicates, Ctrl+Shift+K deletes lines":
    let f = newShown()
    let e = f.mk("a\nb\nc")
    e.caretPos = (1, 1)
    f.ctrl('d', {ssShift})
    check e.lines == @["a", "b", "b", "c"] and e.caretPos == (2, 1)
    f.ctrl('z')
    check e.lines == @["a", "b", "c"]
    e.select((0, 0), (1, 1))
    f.ctrl('d', {ssShift})
    check e.lines == @["a", "b", "a", "b", "c"]
    f.ctrl('k', {ssShift})
    check e.lines == @["a", "b", "c"]
    e.caretPos = (2, 1)
    f.ctrl('k', {ssShift})                          # last line
    check e.lines == @["a", "b"] and e.caretPos.line == 1
    f.ctrl('k', {ssShift})
    f.ctrl('k', {ssShift})
    check e.lines == @[""]
    f.ctrl('z')
    check e.lines == @["a"]

  test "Alt+Up/Down move lines; one undo step":
    let f = newShown()
    let e = f.mk("one\ntwo\nthree\nfour")
    e.caretPos = (1, 2)
    f.key(keyUp, {ssAlt})
    check e.lines == @["two", "one", "three", "four"] and e.caretPos == (0, 2)
    f.key(keyUp, {ssAlt})                           # at the top: nothing
    check e.lines[0] == "two"
    e.select((1, 1), (2, 2))
    f.key(keyDown, {ssAlt})
    check e.lines == @["two", "four", "one", "three"]
    check e.selection == sel((2, 1), (3, 2))
    f.key(keyDown, {ssAlt})
    check e.lines == @["two", "four", "one", "three"]
    f.ctrl('z')
    check e.lines == @["two", "one", "three", "four"]
    check e.selection == sel((1, 1), (2, 2))
    f.ctrl('z')
    check e.lines == @["one", "two", "three", "four"]
    f.ctrl('y')
    check e.lines[0] == "two"

  test "Tab and Shift+Tab: caret, selection, TAB mode":
    let f = newShown()
    let e = f.mk("a\nb\n\nc")
    f.key(keyTab)
    check e.text.startsWith("    a")                 # spaces up to the next stop
    f.key(keyTab, {ssShift})
    check e.text.startsWith("a\n") and e.caretPos == (0, 0)
    e.caretPos = (0, 1)
    f.key(keyTab)
    check e.lineAt(0) == "a   "
    f.ctrl('z')
    e.selectAll()
    f.key(keyTab)
    check e.lines == @["    a", "    b", "", "    c"]
    check e.selection.startPos.line == 0 and e.selection.endPos.line == 3
    f.key(keyTab, {ssShift})
    check e.lines == @["a", "b", "", "c"]
    f.ctrl('z')
    check e.lines[0] == "    a"
    e.insertSpaces = false
    e.selectAll()
    f.key(keyTab, {ssShift})
    e.caretPos = (0, 0)
    e.select((0, 0), (0, 0))
    f.key(keyTab)
    check e.lineAt(0).startsWith("\t")

  test "Backspace in the indentation removes back to the tab stop":
    let f = newShown()
    let e = f.mk("          x")
    e.caretPos = (0, 10)
    f.key(keyBackspace)
    check e.caretPos == (0, 8)
    f.key(keyBackspace)
    check e.caretPos == (0, 4)
    f.typeText("a")
    f.key(keyBackspace)
    f.key(keyBackspace)
    check e.caretPos == (0, 0)
    check e.text == "x"

  test "Enter: auto-indent rules":
    let f = newShown()
    let e = f.mk("", "nim")
    f.typeText("proc f() =")
    f.key(keyEnter)
    check e.lines == @["proc f() =", "    "] and e.caretPos == (1, 4)
    f.typeText("if a == b:")
    f.key(keyEnter)
    check e.caretPos == (2, 8)
    f.typeText("x")
    f.key(keyEnter)                                 # keeps the indentation
    check e.caretPos == (3, 8)
    f.key(keyBackspace)                             # back to the previous tab stop
    check e.caretPos == (3, 4)
    f.typeText("let y = [")
    f.key(keyEnter)
    check e.caretPos == (4, 8)
    # == and += do not start a block; comments do not count
    e.text = ""
    f.typeText("a +=")
    f.key(keyEnter)
    check e.caretPos == (1, 0)
    f.typeText("x == ")
    f.key(keyEnter)
    check e.caretPos == (2, 0)
    f.typeText("y = 1 # note:")
    f.key(keyEnter)
    check e.caretPos == (3, 0)
    f.typeText("s = \"a:")
    f.key(keyEnter)
    check e.caretPos == (4, 0)
    f.typeText("if x:  # why")                     # a trailing comment is looked through
    f.key(keyEnter)
    check e.caretPos == (5, 4)
    e.text = ""
    f.typeText("if x:  # why")
    e.caretPos = (0, 10)                            # inside the comment: no extra indent
    f.key(keyEnter)
    check e.lineAt(1) == "hy" and e.caretPos == (1, 0)
    # between a bracket pair: three lines, caret in the middle
    e.text = "  call()"
    e.caretPos = (0, 7)
    f.key(keyEnter)
    check e.lines == @["  call(", "      ", "  )"] and e.caretPos == (1, 6)
    f.ctrl('z')
    check e.text == "  call()"
    # plain text: only brackets, `:` does nothing
    e.language = "text"
    e.text = "key:"
    e.caretPos = (0, 4)
    f.key(keyEnter)
    check e.caretPos == (1, 0)
    # a selection is replaced
    e.text = "ab cd"
    e.select((0, 2), (0, 3))
    f.key(keyEnter)
    check e.lines == @["ab", "cd"]
    # TAB indentation keeps TABs
    e.insertSpaces = false
    e.language = "nim"
    e.text = "if x:"
    e.caretPos = (0, 5)
    f.key(keyEnter)
    check e.lineAt(1) == "\t"

  test "Ctrl+/ toggles the line comment":
    let f = newShown()
    let e = f.mk("  a\n    b\n\n  c", "nim")
    e.selectAll()
    f.key('/'.key, {ssCtrl})
    check e.lines == @["  # a", "  #   b", "", "  # c"]
    f.key('/'.key, {ssCtrl})
    check e.lines == @["  a", "    b", "", "  c"]
    f.ctrl('z')
    check e.lines[0] == "  # a"
    f.ctrl('z')
    e.caretPos = (1, 5)
    f.key('/'.key, {ssCtrl})
    check e.lineAt(1) == "    # b" and e.caretPos == (1, 7)
    e.language = "text"
    f.key('/'.key, {ssCtrl})                        # no comment token: nothing
    check e.lineAt(1) == "    # b"
    e.lineComment = "//"
    f.key('/'.key, {ssCtrl})
    check e.lineAt(1) == "    // # b"

  test "Ctrl+K Ctrl+C only comments, Ctrl+K Ctrl+U only uncomments":
    let f = newShown()
    let e = f.mk("a\n# b\nc", "nim")
    e.selectAll()
    f.ctrl('k')
    f.ctrl('u')                                     # not all commented: nothing
    check e.lines == @["a", "# b", "c"]
    f.ctrl('k')
    f.ctrl('c')
    check e.lines == @["# a", "# # b", "# c"]
    f.ctrl('k')
    f.ctrl('c')                                     # all commented: nothing
    check e.lines == @["# a", "# # b", "# c"]
    f.ctrl('k')
    f.ctrl('u')
    check e.lines == @["a", "# b", "c"]

  test "redo restores the caret an edit followed by setCaret left (Enter between brackets)":
    let f = newShown()
    let e = f.mk("f()", "nim")
    e.caretPos = (0, 2)
    f.key(keyEnter)
    let after = e.caretPos
    check e.lines.len == 3 and after.line == 1
    e.undo()
    check e.lines == @["f()"]
    e.redo()
    check e.lines.len == 3 and e.caretPos == after

  test "replaceRange keeps the selection through undo and redo":
    let f = newShown()
    let e = f.mk("abc def")
    e.select((0, 4), (0, 7))
    e.replaceRange((0, 0), (0, 0), "XX", keepSelection = true)
    check e.selection == sel((0, 6), (0, 9))
    e.undo()
    check e.selection == sel((0, 4), (0, 7))
    e.redo()
    check e.selection == sel((0, 6), (0, 9))
    e.replaceRange((0, 0), (0, 0), "\xFF", keepSelection = true)   # repaired to U+FFFD
    check e.lineAt(0) == "\xEF\xBF\xBDXXabc def" and e.selection == sel((0, 9), (0, 12))

  test "Up and Down follow the pixel column across wide characters":
    let f = newShown()
    let e = f.mk("abcdefghijkl\n世界世界世界世界\nabcdefghijkl")
    e.caretPos = (0, 6)
    let x0 = e.pointOfPos((0, 6)).x
    f.key(keyDown)
    check e.caretPos.line == 1
    let dx = abs(e.pointOfPos(e.caretPos).x - x0)
    check dx <= e.charWidth * 2                     # the nearest slot, not the same cell count
    f.key(keyDown)
    check e.caretPos.line == 2
    check abs(e.pointOfPos(e.caretPos).x - x0) < 1
    f.key(keyUp)
    f.key(keyUp)
    check e.caretPos == (0, 6)

  test "F3 moves past an empty match; Replace can replace one":
    let f = newShown()
    let e = f.mk("ab\ncd\nef")
    check e.find("^", SearchOptions(regex: true))
    check e.caretPos == (0, 0)
    check e.findNext() and e.caretPos == (1, 0)
    check e.findNext() and e.caretPos == (2, 0)
    check e.findNext() and e.caretPos == (0, 0)     # wraps
    check e.replaceCurrent("> ")                    # replaces the empty match, selects the next
    check e.lines == @["> ab", "cd", "ef"] and e.caretPos == (1, 0)
    check e.find("$", SearchOptions(regex: true), forward = true)
    var last = e.caretPos
    var seen = 0
    for i in 0 ..< 3:
      check e.findNext()
      if e.caretPos != last: inc seen
      last = e.caretPos
    check seen == 3

  test "the background lexer starts again after an edit":
    let f = newShown()
    var s = ""
    for i in 0 ..< 3000: s.add "let v" & $i & " = 1\n"
    let e = f.mk(s, "nim")
    e.highlighter.lexAll()
    e.warmTimer.enabled = false                     # what it does once everything is lexed
    e.caretPos = (0, 0)
    f.typeText("x")
    check e.highlighter.cleanCount < e.lineCount
    check e.warmTimer.enabled

  test "Insert toggles overwrite mode (block caret)":
    let f = newShown()
    let e = f.mk("abcd")
    var ow = 0
    e.onOverwriteChange = proc(s: Control) = inc ow
    f.key(keyInsert)
    check e.overwrite and ow == 1
    check e.caretRect.w >= e.charWidth - 0.01
    f.typeText("XY")
    check e.text == "XYcd" and e.caretPos == (0, 2)
    e.caretPos = (0, 4)
    f.typeText("Z")
    check e.text == "XYcdZ"
    f.key(keyInsert)
    check not e.overwrite and ow == 2
    f.typeText("!")
    check e.text == "XYcdZ!"

  test "tabs and wide characters: caret x and click positions":
    let f = newShown()
    let e = f.mk("\tab\nxé世y")
    settle(f)
    let a = e.charWidth
    let o = e.pointOfPos((0, 0)).x
    check abs(e.pointOfPos((0, 1)).x - o - 4 * a) < 0.01
    check abs(e.pointOfPos((0, 3)).x - o - 6 * a) < 0.01
    check e.pointOfPos((1, 3)).x - e.pointOfPos((1, 1)).x > 0
    for col in [0, 1, 2, 3]:
      let p = e.pointOfPos((0, col))
      check e.posAtPoint(p.x + 1, p.y + 3) == (0, col)
    for col in [0, 1, 3, 6, 7]:                     # codepoint boundaries of "xé世y"
      let p = e.pointOfPos((1, col))
      check e.posAtPoint(p.x + 1, p.y + 3) == (1, col)
    e.tabWidth = 8
    check abs(e.pointOfPos((0, 1)).x - o - 8 * a) < 0.01

  test "a click between emoji and wide characters lands on the right one":
    # drawn as one run, which is not as wide as its characters one by one
    let f = newShown()
    let e = f.mk("")
    for text in ["世界👩\u200D💻世界x", "👩\u200D💻世👩\u200D💻é世y", "e\u0301世e\u0301界 z",
                 "世界é".repeat(60) & "end"]:
      e.text = text
      settle(f)
      var col = 0
      while true:
        let p = e.pointOfPos((0, col))
        checkpoint "col " & $col & " of " & text
        check e.posAtPoint(p.x + 0.1, p.y + 3) == (0, col)
        if col >= text.len: break
        col = nextCluster(text, col)

  test "mouse: click, shift+click, drag, double and triple click":
    let f = newShown()
    let e = f.mk("hello world\nsecond line\nthird")
    settle(f)
    f.clickPos(e, 0, 5)
    check e.caretPos == (0, 5)
    f.clickPos(e, 1, 3, {ssShift})
    check e.selectedText == " world\nsec"
    let (x3, y3) = f.pt(e, 0, 2)
    let (x4, y4) = f.pt(e, 2, 3)
    f.mouse(ekMouseDown, x3 - 2, y3)
    f.mouse(ekMouseMove, x4 - 2, y4, shift = {ssLeft})
    f.mouse(ekMouseUp, x4 - 2, y4)
    check e.selectedText == "llo world\nsecond line\nthi"
    let (x5, y5) = f.pt(e, 1, 9)
    f.doubleClick(x5, y5)
    check e.selectedText == "line"
    f.mouse(ekMouseDown, x5, y5)                    # third click: the line
    f.mouse(ekMouseUp, x5, y5)
    check e.selectedText == "second line\n"
    # double click, then drag extends by words
    let (x6, y6) = f.pt(e, 0, 1)
    sleep 650
    f.mouse(ekMouseDown, x6, y6, 2, {ssDouble})
    let (x7, y7) = f.pt(e, 1, 2)
    f.mouse(ekMouseMove, x7, y7, shift = {ssLeft})
    f.mouse(ekMouseUp, x7, y7)
    check e.selectedText == "hello world\nsecond"
    # below the text: the end of the last line
    f.clickAt(e.left + e.gutterWidth + 60, e.top + e.height - 6)
    check e.caretPos == (2, 5)
    # empty primary selection: a middle click does nothing
    primary = ""
    f.mouse(ekMouseDown, x5, y5, button = mbMiddle)
    f.mouse(ekMouseUp, x5, y5, button = mbMiddle)
    check e.caretPos == (2, 5)
    # non-empty primary selection: inserts at click without touching clipboard
    clip = "keep"
    primary = "XYZ"
    let before = e.text
    f.mouse(ekMouseDown, e.left + 4, y5, button = mbMiddle)     # the gutter
    f.mouse(ekMouseUp, e.left + 4, y5, button = mbMiddle)
    check e.text == before
    f.mouse(ekMouseDown, x5, y5, button = mbMiddle)
    f.mouse(ekMouseUp, x5, y5, button = mbMiddle)
    check "XYZ" in e.text and clip == "keep"
    f.ctrl('z')
    check "XYZ" notin e.text

  test "mouse: right click moves the caret unless inside the selection":
    let f = newShown()
    let e = f.mk("hello world\nsecond line")
    e.select((0, 0), (0, 5))
    let (x1, y1) = f.pt(e, 0, 2)
    f.mouse(ekMouseDown, x1, y1, button = mbRight)
    f.mouse(ekMouseUp, x1, y1, button = mbRight)
    check e.selectedText == "hello"
    closeAllPopups(f)                       # its edit menu
    let (x2, y2) = f.pt(e, 1, 3)
    f.mouse(ekMouseDown, x2, y2, button = mbRight)
    f.mouse(ekMouseUp, x2, y2, button = mbRight)
    check e.caretPos == (1, 3) and not e.hasSelection

  test "gutter: click selects the line, drag selects lines, onGutterClick":
    let f = newShown()
    let e = f.mk("aa\nbb\ncc\ndd")
    settle(f)
    f.clickAt(e.gutterX(1), f.rowY(e, 1))
    check e.selection == sel((1, 0), (2, 0))
    f.clickAt(e.gutterX(1), f.rowY(e, 3), 1, {ssShift})
    check e.selection.startPos == (1, 0) and e.selection.endPos == (3, 2)
    f.mouse(ekMouseDown, e.gutterX(1), f.rowY(e, 0))
    f.mouse(ekMouseMove, e.gutterX(1), f.rowY(e, 2), shift = {ssLeft})
    f.mouse(ekMouseUp, e.gutterX(1), f.rowY(e, 2))
    check e.selection.startPos == (0, 0) and e.selection.endPos == (3, 0)
    var got = (-1, gaNumbers)
    e.onGutterClick = proc(s: Control, line: int, area: GutterArea, b: MouseButton,
                           handled: var bool) =
      got = (line, area)
      handled = true
    e.caretPos = (0, 0)
    f.clickAt(e.gutterX(1), f.rowY(e, 2))
    check got == (2, gaNumbers) and e.caretPos == (0, 0)
    e.addMarker(1, mkBreakpoint)
    settle(f)
    f.clickAt(e.gutterX(0), f.rowY(e, 1))
    check got == (1, gaMarkers)

  test "onCtrlClick: Ctrl+click fires with (line, col); Ctrl+hover shows crHand":
    let f = newShown()
    let e = f.mk("foo bar\n  baz(qux)\n\nlast")
    settle(f)
    var hits: seq[(int, int)]
    # without a handler nothing changes: Ctrl+hover is an I-beam, Ctrl+click moves the caret
    var (x, y) = f.pt(e, 0, 1)
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl})
    check e.cursor == crIBeam
    f.clickAt(x, y, 1, {ssCtrl})
    check e.caretPos == (0, 1)
    e.onCtrlClick = proc(s: CodeEdit, line, col: int) = hits.add (line, col)
    # Ctrl+hover over an identifier character
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl})
    check e.cursor == crHand
    # over whitespace, past the line end and on an empty line: I-beam
    (x, y) = f.pt(e, 0, 3)                          # the space in "foo bar"
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl})
    check e.cursor == crIBeam
    (x, y) = f.pt(e, 0, 7)                          # the line end
    f.mouse(ekMouseMove, x + 40, y, shift = {ssCtrl})
    check e.cursor == crIBeam
    (x, y) = f.pt(e, 1, 0)                          # indentation
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl})
    check e.cursor == crIBeam
    (x, y) = f.pt(e, 1, 5)                          # "("
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl})
    check e.cursor == crIBeam
    # without Ctrl, or with Ctrl+Alt / Ctrl+Shift: I-beam over an identifier
    (x, y) = f.pt(e, 1, 4)
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl})
    check e.cursor == crHand
    f.mouse(ekMouseMove, x, y)
    check e.cursor == crIBeam
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl, ssAlt})
    check e.cursor == crIBeam
    f.mouse(ekMouseMove, x, y, shift = {ssCtrl, ssShift})
    check e.cursor == crIBeam
    # the gutter keeps its arrow even with Ctrl
    f.mouse(ekMouseMove, e.gutterX(1), f.rowY(e, 0), shift = {ssCtrl})
    check e.cursor == crArrow
    # Ctrl+click: exact (line, col), caret moves, selection and extra carets go
    e.select((0, 0), (0, 7))
    e.addCaret((3, 1))
    check e.hasMultipleCarets
    (x, y) = f.pt(e, 1, 4)
    f.clickAt(x, y, 1, {ssCtrl})
    check hits == @[(1, 4)]
    check e.caretPos == (1, 4) and not e.hasSelection and not e.hasMultipleCarets
    f.clickPos(e, 0, 5, {ssCtrl})
    check hits == @[(1, 4), (0, 5)]
    check e.caretPos == (0, 5)
    # no drag selection starts after a Ctrl+click
    f.mouse(ekMouseDown, x, y, 1, {ssCtrl})
    f.mouse(ekMouseMove, x + 60, y, shift = {ssCtrl, ssLeft})
    f.mouse(ekMouseUp, x + 60, y, shift = {ssCtrl})
    check not e.hasSelection and e.caretPos == (1, 4)
    check hits.len == 3
    # Ctrl+click on whitespace falls through to a normal click
    f.clickPos(e, 0, 3, {ssCtrl})
    check hits.len == 3 and e.caretPos == (0, 3)
    # the gutter ignores Ctrl+click
    f.clickAt(e.gutterX(1), f.rowY(e, 3), 1, {ssCtrl})
    check hits.len == 3
    # Ctrl+Alt / Ctrl+Shift / Alt / plain clicks never fire
    f.clickPos(e, 1, 4, {ssCtrl, ssAlt})
    f.clickPos(e, 1, 4, {ssCtrl, ssShift})
    f.clickPos(e, 1, 4, {ssAlt})
    f.clickPos(e, 1, 4)
    check hits.len == 3
    # right click is not a Ctrl+LeftClick
    (x, y) = f.pt(e, 3, 1)
    f.mouse(ekMouseDown, x, y, 1, {ssCtrl}, mbRight)
    f.mouse(ekMouseUp, x, y, 1, {ssCtrl}, mbRight)
    check hits.len == 3

  test "onCtrlClick set: normal click, drag and Alt+click are unaffected":
    let f = newShown()
    let e = f.mk("foo bar\nbaz qux\nlast line")
    settle(f)
    var fired = 0
    e.onCtrlClick = proc(s: CodeEdit, line, col: int) = inc fired
    f.clickPos(e, 1, 2)
    check e.caretPos == (1, 2) and not e.hasSelection
    # drag selection
    var (x0, y0) = f.pt(e, 0, 1)
    let (x1, y1) = f.pt(e, 0, 5)
    f.mouse(ekMouseDown, x0, y0)
    f.mouse(ekMouseMove, x1, y1, shift = {ssLeft})
    f.mouse(ekMouseUp, x1, y1)
    check e.selection.startPos == (0, 1) and e.selection.endPos == (0, 5)
    # Alt+click still adds (and removes) a caret
    e.caretPos = (0, 1)
    f.clickPos(e, 1, 4, {ssAlt})
    check e.extraCaretCount == 1 and e.extraCarets[0].pos == (1, 4)
    check e.caretPos == (0, 1)
    f.clickPos(e, 1, 4, {ssAlt})
    check e.extraCaretCount == 0
    # Shift+click extends, a double click selects the word
    e.caretPos = (0, 0)
    f.clickPos(e, 1, 3, {ssShift})
    check e.selection.startPos == (0, 0) and e.selection.endPos == (1, 3)
    (x0, y0) = f.pt(e, 2, 1)
    f.doubleClick(x0, y0)
    check e.selectedText == "last"
    # hovering without Ctrl is an I-beam
    f.mouse(ekMouseMove, x0, y0)
    check e.cursor == crIBeam
    check fired == 0

  test "wheel scrolls without moving the caret; line numbers follow the line count":
    let f = newShown()
    var s = ""
    for i in 0 ..< 500: s.add "line " & $i & "\n"
    let e = f.mk(s)
    settle(f)
    let w1 = e.gutterWidth
    e.text = s & s & s & s & s & s & s & s & s & s & s & s & s & s & s & s & s & s & s & s
    settle(f)
    check e.gutterWidth > w1                        # 5 digits
    let c0 = e.caretPos
    Application.dispatch(PlatformEvent(kind: ekMouseWheel, windowId: f.win.id,
                                       x: e.left + 100, y: e.top + 40, dy: -1))
    check e.caretPos == c0 and e.scrollPos.y > 0

  test "folding: gutter click, hidden rows, caret skips hidden lines":
    let f = newShown()
    let e = f.mk(Sample, "nim")
    settle(f)
    check e.canFold(0) and e.canFold(2) and e.canFold(7)
    f.clickAt(e.gutterX(2), f.rowY(e, 2))           # fold `if x > 2:` (hides line 3)
    check e.isFolded(2) and e.isLineVisible(2) and not e.isLineVisible(3)
    check e.isLineVisible(4)
    e.caretPos = (2, 3)
    f.key(keyDown)                                  # lands after the region
    check e.caretPos.line == 4
    f.key(keyUp)
    check e.caretPos.line == 2
    f.key(keyEnd)
    f.key(keyRight)                                 # skips the hidden lines
    check e.caretPos == (4, 0)
    f.key(keyLeft)
    check e.caretPos == (2, e.lineAt(2).len) and e.isFolded(2)
    # Home/Ctrl+End etc. never put the caret inside
    f.key(keyEnd, {ssCtrl})
    f.key(keyHome, {ssCtrl})
    check e.isFolded(2)
    # the pill expands
    let pr = e.pointOfPos((2, e.lineAt(2).len))
    f.clickAt(e.left + pr.x + e.charWidth * 2.4, e.top + pr.y + e.rowHeight / 2)
    check not e.isFolded(2)
    # clicking the chevron again folds, a second time unfolds
    f.clickAt(e.gutterX(2), f.rowY(e, 2))
    check e.isFolded(2)
    f.clickAt(e.gutterX(2), f.rowY(e, 2))
    check not e.isFolded(2)

  test "folding: keys, fold all, caret moves to the header, search hit expands":
    let f = newShown()
    let e = f.mk(Sample, "nim")
    settle(f)
    e.caretPos = (3, 4)
    f.key('['.key, {ssCtrl, ssShift})
    check e.isFolded(2) and e.caretPos.line == 2
    f.key(']'.key, {ssCtrl, ssShift})
    check not e.isFolded(2)
    f.ctrl('k')
    f.ctrl('0')
    check e.isFolded(0) and e.isFolded(7)
    check e.isLineVisible(0) and not e.isLineVisible(1)
    check e.caretPos.line == 0
    f.ctrl('k')
    f.ctrl('j')
    check not e.isFolded(0) and not e.isFolded(2)
    # a search hit inside a fold expands it
    e.foldAll()
    check not e.isLineVisible(3)
    check e.find("result = x")
    check e.caretPos.line == 3 and e.isLineVisible(3) and not e.isFolded(2)
    # goto line expands too
    e.foldAll()
    e.gotoLine(5)
    check e.isLineVisible(5) and e.caretPos == (5, 0)
    # editing a header keeps the fold bookkeeping sane
    e.foldAll()
    e.caretPos = (0, 0)
    f.typeText("x")
    check e.lineAt(0).startsWith("xproc")
    e.unfoldAll()
    check not e.isFolded(0)

  test "folding: Delete at the end of a folded header unfolds first":
    let f = newShown()
    let e = f.mk(Sample, "nim")
    e.toggleFold(2)
    e.caretPos = (2, e.lineAt(2).len)
    check e.isFolded(2)
    f.key(keyDelete)
    check not e.isFolded(2)
    check e.lineAt(2) == "  if x > 2:    result = x"

  test "folding: bracket kind for plain text and foldKinds":
    let f = newShown()
    let e = f.mk("{\n  a\n}\nx", "text")
    check e.canFold(0) and not e.canFold(1)
    e.foldKinds = {fkIndent}
    check e.canFold(0)
    e.folding = false
    check not e.canFold(0) and e.foldMap == nil
    e.foldAll()                                     # no-op
    check e.isLineVisible(1)

  test "Alt+Up/Down: markers swap with their lines, onLinesMove reports the swap":
    let f = newShown()
    let e = f.mk("a\nb\nc\nd")
    e.addMarker(1, mkBookmark)
    e.addMarker(2, mkBreakpoint)
    var got: seq[(int, int, int, int, bool)]
    e.onLinesMove = proc(c: CodeEdit, a, b, na, nb: int, up: bool) = got.add (a, b, na, nb, up)
    e.caretPos = (2, 0)
    f.key(keyUp, {ssAlt})                           # "c" above "b"
    check e.lines == @["a", "c", "b", "d"]
    check e.markerLines(mkBookmark) == @[2] and e.markerLines(mkBreakpoint) == @[1]
    check got == @[(2, 2, 1, 1, true)]
    f.key(keyDown, {ssAlt})
    check e.markerLines(mkBookmark) == @[1] and e.markerLines(mkBreakpoint) == @[2]
    check got[1] == (1, 1, 2, 2, false)

  test "markers follow their lines":
    let f = newShown()
    let e = f.mk("a\nb\nc\nd\ne")
    e.addMarker(1, mkBookmark)
    e.addMarker(3, mkBreakpoint)
    e.addMarker(3, mkError)
    e.addMarker(3, mkError)
    check e.markers.len == 3 and e.hasMarker(3, mkError)
    check e.markerLines(mkBreakpoint) == @[3]
    e.caretPos = (0, 1)
    f.key(keyEnter)                                 # a line above: markers shift
    check e.markerLines(mkBookmark) == @[2] and e.markerLines(mkError) == @[4]
    e.select((3, 0), (4, 0))                        # join lines 3 and 4: one line fewer
    f.key(keyDelete)
    check e.markerLines(mkBreakpoint) == @[3] and e.markerLines(mkError) == @[3]
    e.caretPos = (2, 0)
    f.ctrl('k', {ssShift})                          # deleting the line drops its markers
    check e.markerLines(mkBookmark) == @[] and e.markerLines(mkBreakpoint) == @[2]
    check e.toggleMarker(0, mkInfo) and not e.toggleMarker(0, mkInfo)
    e.removeMarker(2, mkError)
    check e.nextMarker(mkBreakpoint, 0) == 2 and e.nextMarker(mkBreakpoint, 2) == 2
    check e.nextMarker(mkBookmark, 0) == -1
    e.clearMarkers(mkBreakpoint)
    check e.markers.len == 0
    e.addMarker(0, mkWarning)
    e.clearMarkers()
    check e.markers.len == 0
    # the marker column appears with the first marker and settles
    settle(f)
    let w0 = e.gutterWidth
    e.addMarker(0)
    check e.gutterWidth > w0
    e.text = "new text"
    check e.markers.len == 0

  test "markers: deleted lines drop theirs, moved lines carry theirs, undo restores":
    let f = newShown()
    let e = f.mk("a\nb\nc\nd\ne\nf")
    e.addMarker(1, mkBookmark)
    e.addMarker(2, mkBreakpoint)
    e.addMarker(3, mkError)
    e.addMarker(4, mkInfo)
    e.select((1, 0), (3, 0))                        # lines 1 and 2 deleted whole
    f.key(keyDelete)
    check e.markers == @[Marker(line: 1, kind: mkError), Marker(line: 2, kind: mkInfo)]
    f.ctrl('z')
    check e.markerLines(mkBookmark) == @[1] and e.markerLines(mkBreakpoint) == @[2]
    check e.markerLines(mkError) == @[3] and e.markerLines(mkInfo) == @[4]
    f.ctrl('y')
    check e.markerLines(mkBookmark) == @[] and e.markerLines(mkError) == @[1]
    f.ctrl('z')
    e.caretPos = (2, 0)                             # Backspace joins "c" into "b"
    f.key(keyBackspace)
    check e.markerLines(mkBookmark) == @[1] and e.markerLines(mkBreakpoint) == @[]
    check e.markerLines(mkError) == @[2]
    f.ctrl('z')
    check e.markerLines(mkBreakpoint) == @[2]
    e.caretPos = (2, 0)                             # Alt+Down: line 2 below line 3
    f.key(keyDown, {ssAlt})
    check e.markerLines(mkBreakpoint) == @[3] and e.markerLines(mkError) == @[2]
    f.key(keyUp, {ssAlt})
    check e.markerLines(mkBreakpoint) == @[2] and e.markerLines(mkError) == @[3]
    f.ctrl('z')
    check e.markerLines(mkBreakpoint) == @[3] and e.markerLines(mkError) == @[2]

  test "markers: an identical manual edit never restores a stale snapshot":
    let f = newShown()
    let e = f.mk("a\nb\nc\nd")
    e.addMarker(1, mkBookmark)
    e.select((1, 0), (2, 0))
    f.key(keyDelete)
    check e.markers.len == 0
    f.ctrl('z')
    check e.markerLines(mkBookmark) == @[1]
    e.removeMarker(1, mkBookmark)                   # the user changes the markers ...
    e.addMarker(2, mkInfo)
    e.select((1, 0), (2, 0))                        # ... and repeats the same deletion
    f.key(keyDelete)
    check e.markers == @[Marker(line: 1, kind: mkInfo)]
    f.ctrl('z')                                     # undoing the new edit restores its own state
    check e.markers == @[Marker(line: 2, kind: mkInfo)]

  test "markers: clearing a shifted bookmark before undo keeps it cleared on redo":
    let f = newShown()
    let e = f.mk("a\nb\nc\nd")
    e.addMarker(1, mkBookmark)
    e.select((1, 0), (1, 0))
    f.key(keyEnter)                                 # the bookmark shifts down with its line
    check e.markers.len == 1
    let shifted = e.markers[0].line
    check shifted != 1
    e.clearMarkers()                                # the user clears it ...
    f.ctrl('z')                                     # ... and undoes the edit
    f.ctrl('y')                                     # redo brings back the state before the undo
    check e.markers.len == 0

  test "markers: every undoable marked deletion keeps its snapshot, dead history frees them":
    let f = newShown()
    var t = ""
    for i in 0 ..< 200: t.add "l" & $i & "\n"
    let e = f.mk(t)
    for i in 0 ..< 100: e.addMarker(i, mkBookmark)
    for i in 0 ..< 100:                             # 100 distinct deletions of a marked first line
      e.select((0, 0), (1, 0))
      f.key(keyDelete)
    check e.markers.len == 0
    for i in 0 ..< 100: f.ctrl('z')
    check e.markerLines(mkBookmark) == toSeq(0 ..< 100)
    for i in 0 ..< 100: f.ctrl('y')                 # redo drops them again
    check e.markers.len == 0
    for i in 0 ..< 100: f.ctrl('z')
    check e.markerLines(mkBookmark) == toSeq(0 ..< 100)
    # a bounded history forgets the snapshots of the steps it dropped
    let g = f.mk(t)
    g.model.maxUndoSteps = 10
    for i in 0 ..< 100: g.addMarker(i, mkBookmark)
    for i in 0 ..< 100:
      g.select((0, 0), (1, 0))
      f.key(keyDelete)
    check g.fMarkerStash.len < 80

  test "find bar: Ctrl+F, typing, Enter, Shift+Enter, options, Esc":
    let f = newShown()
    let e = f.mk(Sample, "nim")
    settle(f)
    f.ctrl('f')
    check e.findBarVisible and e.findBar.findEdit.focused
    f.typeText("result")
    check e.selectedText == "result" and e.caretPos.line == 3
    check e.findBar.status == "1 of 2"
    f.key(keyEnter)
    check e.caretPos.line == 5
    f.key(keyEnter, {ssShift})
    check e.caretPos.line == 3
    f.key(keyF3)                                    # F3 from the bar
    check e.caretPos.line == 5
    f.typeText("x")
    check e.findBar.status == "No results" and e.findBar.statusBad
    f.key(keyBackspace)
    check e.findBar.status == "2 of 2"
    # options
    e.findBar.findEdit.text = "Result"
    check e.findBar.status.endsWith("of 2")
    f.key('c'.key, {ssAlt})                         # match case
    check e.findBar.status == "No results" and e.searchOptions.ignoreCase == false
    f.key('c'.key, {ssAlt})
    f.key('w'.key, {ssAlt})                         # whole word
    check e.searchOptions.wholeWord
    f.key('w'.key, {ssAlt})
    f.key('r'.key, {ssAlt})
    check e.searchOptions.regex
    e.findBar.findEdit.text = "re[s]ult"
    check e.findBar.status.endsWith("of 2")
    e.findBar.findEdit.text = "re(s"
    check e.findBar.status == "Invalid pattern"
    f.key('r'.key, {ssAlt})
    f.key(keyEscape)
    check not e.findBarVisible and e.focused
    # F3 / Shift+F3 in the editor
    e.setSearch("result")
    e.caretPos = (0, 0)
    f.key(keyF3)
    check e.caretPos.line == 3
    f.key(keyF3)
    check e.caretPos.line == 5
    f.key(keyF3, {ssShift})
    check e.caretPos.line == 3
    # a selection seeds the field
    e.select((1, 6), (1, 7))
    f.ctrl('f')
    check e.findBar.findText == "x"
    f.key(keyEscape)

  test "find bar: highlights matches, replace and replace all":
    let f = newShown()
    let e = f.mk("foo bar foo\nfoo baz\nbar", "text")
    f.ctrl('h')
    check e.findBar.replaceMode
    f.typeText("foo")
    check e.selection == sel((0, 0), (0, 3))
    e.findBar.replaceEdit.text = "qux"
    settle(f)
    check e.findBar.status == "1 of 3"
    e.findBar.onReplace(e.findBar)
    check e.lineAt(0) == "qux bar foo" and e.selectedText == "foo"
    e.findBar.onReplaceAll(e.findBar)
    check e.lines == @["qux bar qux", "qux baz", "bar"]
    check e.findBar.status == "2 replaced"
    e.findBar.setOptions(true, false, true)
    e.findBar.onOptionsChange(e.findBar)
    e.findBar.findEdit.text = "[bad"
    check e.findBar.status == "Invalid pattern"
    e.findBar.onReplaceAll(e.findBar)
    check e.findBar.status == "Invalid pattern" and e.findBar.statusBad
    e.findBar.setOptions(true, false, false)
    e.findBar.onOptionsChange(e.findBar)
    e.undo()
    check e.lines == @["qux bar foo", "foo baz", "bar"]
    # programmatic API
    check e.replaceAll("ba", "BA", SearchOptions()) == 3
    check e.lines == @["qux BAr foo", "foo BAz", "BAr"]
    check not e.find("zzz")
    e.caretPos = e.model.docEnd
    check e.find("BA", SearchOptions(), forward = false) and e.caretPos.line == 2
    check e.replaceAll("(o+)", "<$1>", SearchOptions(regex: true)) == 2
    check e.lineAt(1) == "f<oo> BAz"
    e.readOnly = true
    check e.replaceAll("BA", "x") == 0

  test "replace all keeps the markers of lines between the matches; one undo step":
    let f = newShown()
    let e = f.mk("x a\nb\nc\nd\nx e")
    e.addMarker(2, mkBookmark)
    e.addMarker(3, mkBreakpoint)
    check e.replaceAll("x", "y\nz", SearchOptions()) == 2
    check e.lines == @["y", "z a", "b", "c", "d", "y", "z e"]
    check e.markerLines(mkBookmark) == @[3] and e.markerLines(mkBreakpoint) == @[4]
    e.undo()
    check e.lines == @["x a", "b", "c", "d", "x e"]
    check e.markerLines(mkBookmark) == @[2] and e.markerLines(mkBreakpoint) == @[3]

  test "deleting or moving the empty line after the last break keeps the trailing newline":
    let f = newShown()
    let e = f.mk("a\nb\n")
    e.caretPos = (2, 0)
    f.ctrl('k', {ssShift})
    check e.model.text == "a\nb\n"
    f.key(keyUp, {ssAlt})
    check e.model.text == "a\nb\n"
    e.caretPos = (1, 0)
    f.key(keyDown, {ssAlt})                         # "b" cannot go below the phantom line
    check e.model.text == "a\nb\n"
    e.select((0, 0), (2, 0))
    f.ctrl('k', {ssShift})                          # a selection that reaches it
    check e.model.text == ""

  test "Alt+Backspace deletes the word before the caret":
    let f = newShown()
    let e = f.mk("one two three")
    e.caretPos = (0, 7)
    f.key(keyBackspace, {ssAlt})
    check e.lineAt(0) == "one  three" and e.caretPos == (0, 4)

  test "find bar matches in view are cached per version and refreshed after an edit":
    let f = newShown()
    let e = f.mk("ab\nab\ncd")
    f.ctrl('f')
    e.setSearch("ab")
    settle(f)
    check e.fVisMatches.len == 2
    let key = e.fVisKey
    e.invalidate()
    settle(f)
    check e.fVisKey == key and e.fVisMatches.len == 2
    discard e.model.insert((2, 2), "ab")
    e.touched()
    settle(f)
    check e.fVisMatches.len == 3 and e.fVisKey != key

  test "find: no matches never changes the selection; wraps around":
    let f = newShown()
    let e = f.mk("a1\nb\na2")
    e.caretPos = (2, 2)
    check e.find("a")
    check e.caretPos == (0, 1)                      # wrapped to the top
    check e.find("a")
    check e.caretPos == (2, 1)
    let s0 = e.selection
    check not e.find("nothere")
    check e.selection == s0

  test "Ctrl+G uses gotoLineDialog; gotoLine clamps and centres":
    let f = newShown()
    var s = ""
    for i in 0 ..< 400: s.add "line " & $i & "\n"
    let e = f.mk(s)
    settle(f)
    var asked = 0
    e.gotoLineDialog = proc(c: CodeEdit) =
      inc asked
      c.gotoLine(250, 3)
    f.ctrl('g')
    check asked == 1 and e.caretPos == (250, 3)
    let r = e.caretRect
    check r.y >= e.viewport.y and r.bottom <= e.viewport.bottom + 1
    check abs(r.y - (e.viewport.y + e.viewport.h / 2)) < 2 * e.rowHeight   # centred
    e.gotoLine(100000)
    check e.caretPos.line == 400
    e.gotoLine(-5)
    check e.caretPos == (0, 0) and e.topLine == 0

  test "files: load, save, line endings, highlighter by extension":
    let f = newShown()
    let e = f.mk()
    let dir = getTempDir() / "nimvcl_codeedit_test"
    createDir dir
    let p = dir / "a.nim"
    writeFile(p, "let a = 1\r\nlet b = 2\r\n")
    let rep = e.loadFromFile(p)
    check rep.lineEnding == leCRLF and e.lineEnding == leCRLF and rep.lines == 3
    check e.fileName == p and e.language == "nim" and not e.modified
    check e.lineAt(0) == "let a = 1"
    e.caretPos = (1, 9)
    f.typeText("0")
    check e.modified
    e.saveToFile()
    check not e.modified
    check readFile(p) == "let a = 1\r\nlet b = 20\r\n"
    e.lineEnding = leLF
    check e.modified
    e.saveToFile(dir / "b.txt")
    check readFile(dir / "b.txt") == "let a = 1\nlet b = 20\n"
    check e.fileName == dir / "b.txt"
    e.fileName = dir / "c.nim"
    check e.language == "nim"
    e.fileName = dir / "c.txt"
    check e.language == "text"
    check e.loadFromFile(p).lines == 3 and e.language == "nim"
    removeDir dir
    expect IOError: e.saveToFile("")

  test "files: failed read or write changes nothing, saveCopyTo, no temp file left (N3, N4)":
    let f = newShown()
    let e = f.mk("keep me")
    let dir = getTempDir() / "nimvcl_codeedit_test2"
    createDir dir
    e.caretPos = (0, 7)
    f.typeText("!")
    e.fileName = dir / "old.txt"
    expect IOError: e.loadFromFile(dir / "missing.nim")
    check e.fileName == dir / "old.txt" and e.text == "keep me!" and e.language == "text"
    let p = dir / "out.txt"
    writeFile(p, "original")
    e.saveCopyTo(p)
    check readFile(p) == "keep me!" and e.fileName == dir / "old.txt" and e.modified
    # a target that cannot be replaced (a directory) fails and is not marked saved
    createDir(dir / "sub")
    expect IOError: e.saveToFile(dir / "sub")
    check e.modified and e.fileName == dir / "old.txt"
    check not fileExists(dir / "sub.nimvcl-tmp")
    removeDir dir

  test "theme switch repaints with the matching palette":
    let f = newShown()
    let e = f.mk("proc a() = discard # c", "nim")
    settle(f)
    check e.fStyles[tkKeyword].color == syntaxStylesFor(themeLight())[tkKeyword].color
    f.theme = themeDark()
    check f.ui.needsPaint
    settle(f)
    check e.fStyles[tkKeyword].color == syntaxStylesFor(themeDark())[tkKeyword].color
    check e.fStyles[tkText].color == themeDark().text
    f.theme = nil
    settle(f)
    check e.fStyles[tkKeyword].color == syntaxStylesFor(themeLight())[tkKeyword].color

  test "custom syntax styles survive theme changes until cleared":
    let f = newShown()
    let e = f.mk("proc a() = discard # c", "nim")
    settle(f)
    var st = syntaxStylesFor(themeLight())
    st[tkKeyword] = TokenStyle(color: rgb(1, 2, 3), style: {fsBold})
    e.setSyntaxStyles(st)
    check e.hasCustomSyntaxStyles
    check e.syntaxStyles[tkKeyword].color == rgb(1, 2, 3)
    check e.fFonts[tkKeyword].style == {fsBold}
    f.theme = themeDark()
    settle(f)
    check e.fStyles[tkKeyword].color == rgb(1, 2, 3)
    e.clearSyntaxStyles()
    check not e.hasCustomSyntaxStyles
    check e.syntaxStyles[tkKeyword].color == syntaxStylesFor(themeDark())[tkKeyword].color
    check e.fFonts[tkKeyword].style == syntaxStylesFor(themeDark())[tkKeyword].style
    f.theme = nil
    settle(f)

  test "caret blink repaints only the caret area":
    let f = newShown()
    let e = f.mk(Sample, "nim")
    e.setFocus()
    settle(f)
    check e.focused and e.blink != nil
    f.invalidate()
    settle(f)
    let on0 = e.caretOn
    e.blink.onTimer(e.blink)
    check e.caretOn != on0
    check f.ui.dirtyRects.len == 1 and not f.ui.dirty
    let r = f.ui.dirtyRects[0]
    check r.w <= 8 and r.h <= e.rowHeight + 4
    settle(f)
    check not f.ui.lastPaintFull and f.ui.lastPaintRects.len == 1
    # the partial repaint equals a full one
    let path = getTempDir() / "nimvcl_codeedit_blink.bmp"
    check f.screenshot(path, false)
    let partial = readFile(path)
    check f.screenshot(path, true)
    check partial == readFile(path)
    removeFile path

  test "scrolling to the end of a long file keeps the caret row visible":
    let f = newShown()
    var s = ""
    for i in 0 ..< 3000: s.add "let v" & $i & " = " & $i & "\n"
    let e = f.mk(s, "nim")
    settle(f)
    f.key(keyEnd, {ssCtrl})
    settle(f)
    check e.caretPos.line == 3000
    let r = e.caretRect
    check r.y >= e.viewport.y and r.bottom <= e.viewport.bottom + 1
    check e.scrollPos.y > 3000 * e.rowHeight - e.viewport.h - 20
    f.key(keyHome, {ssCtrl})
    settle(f)
    check e.scrollPos.y == 0

  test "long lines scroll horizontally and the caret stays in view":
    let f = newShown()
    let e = f.mk("x".repeat(400))
    settle(f)
    check e.hScrollBar.visible
    f.key(keyEnd)
    settle(f)
    check e.scrollPos.x > 0
    let r = e.caretRect
    check r.x >= e.viewport.x + e.gutterWidth - 1 and r.x <= e.viewport.right
    f.key(keyHome)
    check e.scrollPos.x == 0

  test "highlighting: exact near the top, approximate after a far jump":
    let f = newShown()
    var s = ""
    for i in 0 ..< 60_000: s.add "let v" & $i & " = \"s\" # c\n"
    let e = f.mk(s, "nim")
    settle(f)
    check not e.approximateHighlight
    e.gotoLine(50_000)
    settle(f)
    check e.approximateHighlight
    e.gotoLine(10)
    settle(f)
    check not e.approximateHighlight

  test "multi-cursor: Ctrl+D selects the word, then the next occurrences, wrapping":
    let f = newShown()
    let e = f.mk("foo bar foo\nbaz foo\nqux")
    e.caretPos = (0, 1)
    f.ctrl('d')                                     # no selection: the word
    check e.selection == sel((0, 0), (0, 3)) and not e.hasMultipleCarets
    f.ctrl('d')
    check e.extraCaretCount == 1 and e.hasMultipleCarets
    check e.extraCarets[0] == ExtraCaret(anchor: (0, 8), pos: (0, 11))
    check e.selection == sel((0, 0), (0, 3))        # the primary stays
    f.ctrl('d')
    check e.extraCaretCount == 2
    check e.extraCarets[1] == ExtraCaret(anchor: (1, 4), pos: (1, 7))
    check not e.selectNextOccurrence()              # every foo is selected
    check e.extraCaretCount == 2
    # from the last occurrence the search wraps to the start of the file
    e.caretPos = (1, 5)
    check not e.hasMultipleCarets
    f.ctrl('d')
    check e.selection == sel((1, 4), (1, 7))
    f.ctrl('d')
    check e.extraCarets == @[ExtraCaret(anchor: (0, 0), pos: (0, 3))]
    f.ctrl('d')
    check e.extraCaretCount == 2
    # no word under the caret: nothing to select
    e.caretPos = (2, 3)
    e.text = "a  b"
    e.caretPos = (0, 2)
    check not e.selectNextOccurrence()
    check not e.hasSelection
    # a one-off selection has no further occurrence
    e.text = "alpha beta"
    e.select((0, 0), (0, 5))
    check not e.selectNextOccurrence()
    # a selection made backwards works too; a multi-line text is found as a whole
    e.text = "x\ny\nz x\ny"
    e.select((1, 1), (0, 0))
    check e.hasSelection
    f.ctrl('d')
    check e.extraCarets == @[ExtraCaret(anchor: (2, 2), pos: (3, 1))]

  test "cancelChord clears a pending Ctrl+K chord":
    let f = newShown()
    let e = f.mk("abc")
    f.ctrl('k')
    check e.inChord
    e.cancelChord()
    check not e.inChord

  test "setExtraCarets replaces the extras in one pass; cancelChord clears a pending chord":
    let f = newShown()
    var t = ""
    for i in 0 ..< 6000: t.add "line é " & $i & "\n"
    let e = f.mk(t)
    var moves = 0
    e.onCaretMove = proc(s: Control, line, col: int) = inc moves
    var xs: seq[ExtraCaret]
    for i in 1 ..< 6000: xs.add ExtraCaret(pos: (i, 3), anchor: (i, 3))
    xs.add ExtraCaret(pos: (2, 3), anchor: (2, 3))    # a duplicate merges
    xs.add ExtraCaret(pos: (7, 6), anchor: (7, 6))    # inside the two-byte 'é': snapped
    let t0 = cpuTime()
    e.setExtraCarets(xs)
    check cpuTime() - t0 < 2.0
    check e.extraCaretCount == 6000                   # 5999 lines + the snapped one; (0,0) is primary
    check e.extraCarets[0].pos == (1, 3)
    check e.extraCarets[5999].pos == (5999, 3)
    check e.extraCarets[7].pos == (7, 5)              # snapped back to the boundary of 'é'
    e.setExtraCarets([ExtraCaret(pos: (1, 1), anchor: (1, 4))])
    check e.extraCarets == @[ExtraCaret(pos: (1, 1), anchor: (1, 4))]
    e.setExtraCarets([])
    check e.extraCaretCount == 0

  test "freeing the editor stops it listening to a model the client still holds":
    let f = newShown()
    let e = f.mk("a\nb\nc", "nim")
    let m = e.model
    e.addMarker(1)
    e.free()
    e.fSpliced = false
    discard m.insert((0, 0), "x\n")
    discard m.undo()
    check not e.fSpliced
    check m.onSelection == nil and m.onSplice == nil
    check e.markers == @[Marker(line: 1, kind: mkBookmark)]    # not shifted by the edit

  test "multi-cursor: typing, Enter, Tab, Backspace and Delete act on every caret; one undo":
    let f = newShown()
    let e = f.mk("foo\nfoo\nfoo")
    e.caretPos = (0, 3)
    e.addCaret((1, 3))
    e.addCaret((2, 3))
    check e.extraCaretCount == 2
    f.typeText("xy")
    check e.lines == @["fooxy", "fooxy", "fooxy"]
    check e.caretPos == (0, 5)
    check e.extraCarets == @[ExtraCaret(pos: (1, 5), anchor: (1, 5)),
                             ExtraCaret(pos: (2, 5), anchor: (2, 5))]
    f.typeText("z")                                 # keeps typing at every caret
    check e.lines == @["fooxyz", "fooxyz", "fooxyz"]
    check e.undo()                                  # one step reverts the three carets
    check e.lines == @["fooxy", "fooxy", "fooxy"]
    check e.extraCaretCount == 2
    check e.undo()
    check e.lines == @["foo", "foo", "foo"]
    check e.caretPos == (0, 3) and e.extraCaretCount == 2
    check e.redo()
    check e.lines == @["fooxy", "fooxy", "fooxy"]
    # Backspace
    f.key(keyBackspace)
    check e.lines == @["foox", "foox", "foox"]
    f.ctrl('z')
    check e.lines == @["fooxy", "fooxy", "fooxy"]
    # Delete at the start of each line
    e.clearExtraCarets()
    e.caretPos = (0, 0)
    e.addCaret((1, 0))
    e.addCaret((2, 0))
    f.key(keyDelete)
    check e.lines == @["ooxy", "ooxy", "ooxy"]
    f.ctrl('z')
    check e.lines == @["fooxy", "fooxy", "fooxy"]
    # Enter keeps the indentation of each line; Tab inserts a tab stop each
    e.text = "  a\n  b\n  c"
    e.caretPos = (0, 3)
    e.addCaret((1, 3))
    e.addCaret((2, 3))
    f.key(keyEnter)
    check e.lines == @["  a", "  ", "  b", "  ", "  c", "  "]
    check e.caretPos == (1, 2) and e.extraCarets[1].pos == (5, 2)
    f.key(keyTab)
    check e.lines == @["  a", "    ", "  b", "    ", "  c", "    "]
    f.ctrl('z')
    f.ctrl('z')
    check e.lines == @["  a", "  b", "  c"]
    check e.extraCaretCount == 2
    # selections are replaced; carets that end up together merge
    e.text = "one two\none two"
    e.select((0, 0), (0, 3))
    e.addCaret((1, 3), (1, 0))
    f.typeText("1")
    check e.lines == @["1 two", "1 two"]
    f.key(keyBackspace)
    check e.lines == @[" two", " two"]
    f.key(keyBackspace)                             # the first caret cannot, the second joins the lines
    check e.lines == @[" two two"] and e.caretPos == (0, 0) and e.extraCarets[0].pos == (0, 4)
    # a plain edit made some other way drops the extras
    e.text = "ab\nab"
    e.caretPos = (0, 2)
    e.addCaret((1, 2))
    e.replaceRange((0, 0), (0, 1), "Z")
    check not e.hasMultipleCarets

  test "multi-cursor: Backspace joins lines and merges carets that meet":
    let f = newShown()
    let e = f.mk("a\nb\nc")
    e.caretPos = (1, 0)
    e.addCaret((2, 0))
    f.key(keyBackspace)
    check e.lines == @["abc"] and e.caretPos == (0, 1) and e.extraCarets[0].pos == (0, 2)
    f.ctrl('z')
    check e.lines == @["a", "b", "c"]
    # the same position twice is one caret
    e.clearExtraCarets()
    e.caretPos = (0, 1)
    e.addCaret((0, 1))
    check not e.hasMultipleCarets
    # overlapping delete ranges (Ctrl+Backspace and soft-tab Backspace) do not eat text after
    e.clearExtraCarets()
    e.text = "abcdefghij"
    e.caretPos = (0, 5)
    e.addCaret((0, 7))
    f.key(keyBackspace, {ssCtrl})
    check e.text == "hij"
    f.ctrl('z')
    check e.text == "abcdefghij"
    e.clearExtraCarets()
    e.insertSpaces = true
    e.tabWidth = 4
    e.text = "        x"
    e.caretPos = (0, 6)
    e.addCaret((0, 8))
    f.key(keyBackspace)
    check e.text == "    x"

  test "multi-cursor: cut, copy and paste with several carets":
    let f = newShown()
    let e = f.mk("aa bb cc")
    e.select((0, 0), (0, 2))
    e.addCaret((0, 5), (0, 3))
    e.addCaret((0, 8), (0, 6))
    f.ctrl('c')
    check clip == "aa\nbb\ncc"
    f.ctrl('x')
    check e.lines == @["  "]
    check e.caretPos == (0, 0) and e.extraCaretCount == 2
    f.ctrl('z')
    check e.lines == @["aa bb cc"]
    check e.extraCaretCount == 2
    # as many clipboard lines as carets: one line each
    e.clearExtraCarets()
    e.text = "1 2 3"
    e.caretPos = (0, 1)
    e.addCaret((0, 3))
    e.addCaret((0, 5))
    clip = "x\ny\nz"
    f.ctrl('v')
    check e.lines == @["1x 2y 3z"]
    f.ctrl('z')
    # any other number of lines: the whole text at every caret
    clip = "q\nr"
    f.ctrl('v')
    check e.text == "1q\nr 2q\nr 3q\nr"
    f.ctrl('z')
    check e.text == "1 2 3"

  test "multi-cursor: addCaret merges overlaps; Alt+click toggles; Esc, click and Ctrl+A collapse":
    let f = newShown()
    let e = f.mk("hello world\nsecond line\nthird")
    e.caretPos = (0, 2)
    e.addCaret((0, 2))                              # on the primary: nothing
    check e.extraCaretCount == 0
    e.addCaret((1, 3))
    e.addCaret((2, 1))
    e.addCaret((1, 3))                              # again: still one
    check e.extraCaretCount == 2
    check e.extraCarets[0].pos == (1, 3) and e.extraCarets[1].pos == (2, 1)
    e.addCaret((1, 5), (1, 2))                      # overlaps (1, 3): merged
    check e.extraCaretCount == 2
    check e.extraCarets[0] == ExtraCaret(anchor: (1, 2), pos: (1, 5))
    e.select((0, 0), (0, 4))
    e.addCaret((2, 1))
    e.addCaret((0, 8), (0, 3))                      # overlaps the primary selection
    check e.extraCaretCount == 1 and e.selection == sel((0, 0), (0, 8))
    # Escape drops the extras and keeps the primary caret
    f.key(keyEscape)
    check not e.hasMultipleCarets and e.selection == sel((0, 0), (0, 8))
    # Alt+click adds a caret, and removes an extra one
    e.caretPos = (0, 1)
    var (x, y) = f.pt(e, 1, 4)
    f.clickAt(x, y, 1, {ssAlt})
    check e.extraCaretCount == 1 and e.extraCarets[0].pos == (1, 4)
    check e.caretPos == (0, 1)
    (x, y) = f.pt(e, 2, 2)
    f.clickAt(x, y, 1, {ssAlt})
    check e.extraCaretCount == 2
    (x, y) = f.pt(e, 1, 4)
    f.clickAt(x, y, 1, {ssAlt})
    check e.extraCaretCount == 1 and e.extraCarets[0].pos == (2, 2)
    # a plain click collapses
    f.clickPos(e, 0, 3)
    check not e.hasMultipleCarets and e.caretPos == (0, 3)
    e.addCaret((1, 1))
    f.ctrl('a')
    check not e.hasMultipleCarets
    e.caretPos = (0, 0)
    e.addCaret((1, 1))
    e.selectAll()
    check not e.hasMultipleCarets
    # painting with extra carets and selections works
    e.caretPos = (0, 0)
    e.addCaret((1, 6), (1, 2))
    e.addCaret((2, 3))
    settle(f)
    check e.hasMultipleCarets

  test "multi-cursor: Shift+Ctrl+L splits a selection into one caret per line":
    let f = newShown()
    let e = f.mk("alpha\nbe\n\ngamma delta")
    e.select((0, 2), (3, 5))
    f.ctrl('l', {ssShift})
    check e.caretPos == (3, 5)
    check e.extraCarets == @[ExtraCaret(pos: (0, 5), anchor: (0, 5)),
                             ExtraCaret(pos: (1, 2), anchor: (1, 2)),
                             ExtraCaret(pos: (2, 0), anchor: (2, 0))]
    check not e.hasSelection
    f.typeText("!")
    check e.lines == @["alpha!", "be!", "!", "gamma! delta"]
    f.ctrl('z')
    check e.lines == @["alpha", "be", "", "gamma delta"]
    # a selection that ends at column 0 leaves that line out
    e.select((0, 1), (2, 0))
    check e.splitSelectionIntoLines()
    check e.caretPos == (1, 2) and e.extraCaretCount == 1
    check e.extraCarets[0].pos == (0, 5)
    # a selection inside one line (or none): nothing to split
    e.clearExtraCarets()
    e.select((0, 1), (0, 3))
    check not e.splitSelectionIntoLines()
    e.caretPos = (1, 1)
    check not e.splitSelectionIntoLines()

  test "multi-cursor: arrow keys move every caret and merge the ones that meet":
    let f = newShown()
    let e = f.mk("abc\nabc\nab\n")
    e.caretPos = (0, 1)
    e.addCaret((1, 2))
    e.addCaret((2, 2))
    f.key(keyRight)
    check e.caretPos == (0, 2)
    check e.extraCarets.mapIt(it.pos) == @[(1, 3), (3, 0)]    # (2, 2) went over the line break
    f.key(keyRight)
    check e.caretPos == (0, 3)
    check e.extraCarets.mapIt(it.pos) == @[(2, 0), (3, 0)]
    f.key(keyDown)                                  # the last two meet at the end of the text
    check e.caretPos == (1, 3)
    check e.extraCarets.mapIt(it.pos) == @[(3, 0)]
    f.key(keyLeft, {ssShift})                       # Shift extends every selection
    check e.selection == sel((1, 3), (1, 2))
    check e.extraCarets == @[ExtraCaret(anchor: (3, 0), pos: (2, 2))]
    f.key(keyEscape)
    check not e.hasMultipleCarets and e.selection == sel((1, 3), (1, 2))
    # Home and End go to the ends of every line
    e.text = "abc\n  de\nfg"
    e.caretPos = (0, 1)
    e.addCaret((1, 3))
    e.addCaret((2, 1))
    f.key(keyEnd)
    check e.caretPos == (0, 3)
    check e.extraCarets.mapIt(it.pos) == @[(1, 4), (2, 2)]
    f.key(keyHome)                                  # smart Home: the first non-blank
    check e.caretPos == (0, 0)
    check e.extraCarets.mapIt(it.pos) == @[(1, 2), (2, 0)]
    f.key(keyUp)
    check e.caretPos == (0, 0)
    check e.extraCarets.mapIt(it.pos) == @[(0, 2), (1, 0)]
    f.key(keyUp)                                    # all of them reach the start: one caret
    check e.caretPos == (0, 0) and not e.hasMultipleCarets
    # Left merges carets that meet
    e.text = "ab\ncd"
    e.caretPos = (0, 1)
    e.addCaret((0, 2))
    f.key(keyRight)
    check e.caretPos == (0, 2) and e.extraCarets.mapIt(it.pos) == @[(1, 0)]
    f.key(keyLeft)
    f.key(keyLeft)
    check e.caretPos == (0, 0) and e.extraCarets.mapIt(it.pos) == @[(0, 1)]
    f.key(keyLeft)
    check e.caretPos == (0, 0) and not e.hasMultipleCarets

  test "large file: scroll to the end and paint time":
    let f = newShown()
    let n = when defined(release): 2_000_000 else: 200_000
    var parts = newSeq[string](n)
    for i in 0 ..< n: parts[i] = "  let value" & $i & " = foo(" & $i & ", \"text\") # comment"
    let big = parts.join("\n")
    let e = f.mk()
    var t0 = getMonoTime()
    e.text = big
    settle(f)
    let openMs = (getMonoTime() - t0).inMicroseconds.float / 1000
    e.language = "nim"
    settle(f)
    check e.lineCount == n
    check (e.foldMap == nil) == (n > FoldMaxLines)
    f.key(keyEnd, {ssCtrl})
    t0 = getMonoTime()
    settle(f)
    let endMs = (getMonoTime() - t0).inMicroseconds.float / 1000
    check e.caretPos.line == n - 1
    check e.scrollPos.y > float(n - 100) * e.rowHeight - e.viewport.h
    # paint cost while scrolling in the middle
    e.gotoLine(n div 2)
    settle(f)
    var worst = 0.0
    for i in 0 ..< 30:
      Application.dispatch(PlatformEvent(kind: ekMouseWheel, windowId: f.win.id,
                                         x: e.left + 100, y: e.top + 40, dy: -1))
      t0 = getMonoTime()
      settle(f)
      worst = max(worst, (getMonoTime() - t0).inMicroseconds.float / 1000)
    # typing in the middle
    e.gotoLine(n div 2, 5)
    var tw = 0.0
    for i in 0 ..< 10:
      t0 = getMonoTime()
      f.typeText("x")
      settle(f)
      tw = max(tw, (getMonoTime() - t0).inMicroseconds.float / 1000)
    check e.lineAt(n div 2).contains("xxxxxxxxxx")
    echo "  ", n, " lines: set text+paint ", openMs.formatFloat(ffDecimal, 0), " ms; paint after jump to the end ",
         endMs.formatFloat(ffDecimal, 1), " ms; wheel paint worst ", worst.formatFloat(ffDecimal, 2),
         " ms; keystroke+paint worst ", tw.formatFloat(ffDecimal, 1), " ms"
    when defined(release):
      check worst < 40 and endMs < 200
    else:
      check worst < 400 and endMs < 2000

  test "minimap: off by default, reserves its strip, paints and scrolls on click and drag":
    let f = newShown()
    var small = f.mk(Sample, "nim")
    f.settle()
    check not small.showMinimap
    check small.minimapWidth == 0
    # a long line gives a horizontal extent that shrinks with the text area
    small.text = repeat("x", 2000)
    f.settle()
    let extentOff = small.maxScrollX
    small.showMinimap = true
    f.settle()
    check small.showMinimap
    check small.minimapWidth == MinimapWidth
    check small.maxScrollX == extentOff + float64(MinimapWidth)
    small.showMinimap = false
    f.settle()
    check small.minimapWidth == 0
    check small.maxScrollX == extentOff
    # too narrow for a minimap: nothing is reserved
    let narrow = f.mk(Sample, "", 150, 200)
    narrow.showMinimap = true
    f.settle()
    check narrow.minimapWidth == 0
    narrow.visible = false

    # a short file paints cleanly
    small.text = Sample
    small.showMinimap = true
    f.settle()
    check small.minimapWidth > 0
    # a click in the strip is not a click in the text
    small.gotoLine(2, 3)
    let caret = small.caretPos
    let vp = small.viewport
    f.clickAt(small.left + vp.right - 10, small.top + vp.y + 3)
    check small.caretPos == caret

    # a 500-line file: paint, click to scroll, drag to scroll
    var big: seq[string]
    for i in 0 ..< 500: big.add "  let value" & $i & " = compute(" & $i & ") # note"
    let e = f.mk(big.join("\n"), "nim")
    e.showMinimap = true
    e.addMarker(300, mkError)
    f.settle()
    check e.scrollPos.y == 0
    let mx = e.left + e.viewport.right - e.minimapWidth / 2
    let top = e.top + e.viewport.y
    # the minimap shows a window of fewer rows than the file has: clicking its
    # middle centres a row around the middle of the window
    f.mouse(ekMouseDown, mx, top + e.viewport.h / 2)
    f.settle()
    let mid = e.scrollPos.y
    check mid > 0
    f.mouse(ekMouseMove, mx, top + e.viewport.h / 2 + 60, shift = {ssLeft})
    f.settle()
    check e.scrollPos.y > mid
    check e.dragging
    f.mouse(ekMouseUp, mx, top + e.viewport.h / 2 + 60)
    check not e.dragging
    let after = e.scrollPos.y
    # plain moves after the release do nothing
    f.mouse(ekMouseMove, mx, top + 10)
    check e.scrollPos.y == after
    # the caret never moved
    check e.caretPos == (0, 0)
    # a click at the top of the strip (the window has slid down) scrolls up
    f.clickAt(mx, top + 1)
    f.settle()
    check e.scrollPos.y < after

    # a very long file (sliding window) paints; a click near the bottom of the
    # strip scrolls into the window, dragging past it goes further
    var huge: seq[string]
    for i in 0 ..< 10_000: huge.add "line " & $i
    let h = f.mk(huge.join("\n"), "")
    h.showMinimap = true
    h.find "line 77"
    f.settle()
    h.scrollTo(0, 0)
    f.settle()
    let hx = h.left + h.viewport.right - h.minimapWidth / 2
    let hy = h.top + h.viewport.bottom - 2
    f.mouse(ekMouseDown, hx, hy)
    f.settle()
    let hClick = h.scrollPos.y
    check hClick > 0
    f.mouse(ekMouseMove, hx, hy + 40, shift = {ssLeft})
    f.settle()
    check h.scrollPos.y > hClick
    f.mouse(ekMouseUp, hx, hy + 40)
    check h.selectedText == "line 77"     # the strip never touches the selection

  test "Alt+Backspace updates UI, fires onChange/onCaretMove/onModifiedChanged":
    let f = newShown()
    let e = f.mk("hello world")
    e.caretPos = (0, 11)
    var changes, caretMoves, modChanges = 0
    e.onChange = proc(s: Control) = inc changes
    e.onCaretMove = proc(s: Control, line, col: int) = inc caretMoves
    e.onModifiedChanged = proc(s: Control) = inc modChanges
    f.key(keyBackspace, {ssAlt})
    check e.text == "hello "
    check e.caretPos == (0, 6)
    check e.modified
    check changes == 1
    check caretMoves == 1
    check modChanges == 1

  test "line commands guard negative first and inverted line ranges":
    let m = newCodeModel("a\nb")
    check not m.indentLines(-5, -1, "  ")
    check not m.outdentLines(-5, -1, 2)
    check not m.commentLines(-5, -1, "#")
    check not m.duplicateLines(-5, -1)
    check not m.duplicateLines(2, 0)
    check not m.deleteLines(-5, -1)
    check not m.moveLines(-5, -1, true)
    check m.text == "a\nb"
    check m.indentLines(-2, 0, "  ")
    check m.text == "  a\nb"

  test "typing or pasting the selected text moves behind it":
    let f = newShown()
    let e = f.mk("abc def")
    e.select((0, 0), (0, 1))
    f.typeText("a")
    f.typeText("x")
    check e.text == "axbc def"
    e.text = "abc def"
    e.select((0, 0), (0, 3))
    clip = "abc"
    f.ctrl('v')
    check e.caretPos == (0, 3)
    check e.selectedText == ""
    # the same with two carets
    e.text = "ab ab"
    e.select((0, 0), (0, 1))
    e.addCaret((0, 4), (0, 3))
    f.typeText("a")
    f.typeText("x")
    check e.text == "axb axb"
    f.freeWindow()

  test "overwriting a character with itself advances the caret":
    let f = newShown()
    let e = f.mk("abc def")
    e.overwrite = true
    f.typeText("ab")
    check e.text == "abc def"
    check e.caretPos == (0, 2)
    f.typeText("X")
    check e.text == "abX def"
    f.freeWindow()

  test "the end of the widest line can be scrolled into view":
    let f = newShown()
    let e = f.mk("")
    proc reach(e: CodeEdit, line: int): bool =
      Application.processMessages()
      e.caretPos = (line, e.model.lineLen(line))
      Application.processMessages()
      e.caretRect.x <= e.viewport.right
    # fewer bytes, but wider: tabs
    e.text = "x".repeat(100) & "\n" & "\t".repeat(60) & "end"
    check e.reach(1)
    e.tabWidth = 8
    check e.reach(1)
    e.tabWidth = 1
    check e.reach(0)
    e.text = "x".repeat(150) & "\n" & "世界".repeat(50)       # 150 bytes < 300, 200 cells
    check e.reach(1)
    # growing and shrinking the widest line
    e.select((1, 0), (1, 300))
    f.key(keyDelete)
    Application.processMessages()
    check e.contentSize.w < 155 * e.charWidth + 100
    f.freeWindow()

suite "moving folded blocks":
  test "a collapsed block stays collapsed when it moves":
    let f = newShown()
    let e = f.mk("let top = 1\nproc a() =\n  echo 1\n  echo 2\nlet x = 2", "nim")
    e.folding = true
    check e.foldMap.collapse(1)
    e.caretPos = (1, 0)
    e.moveLineUp()
    check e.lineAt(0) == "proc a() =" and e.lineAt(3) == "let top = 1"
    check e.foldMap.collapsedLines == @[0]
    e.moveLineDown()
    check e.lineAt(1) == "proc a() =" and e.foldMap.collapsedLines == @[1]
    e.caretPos = (4, 0)                      # another line over the folded block
    e.moveLineUp()
    check e.lineAt(1) == "let x = 2" and e.foldMap.collapsedLines == @[2]
    f.freeWindow()

suite "without the clipboard":
  test "deleteSelection and pasteText leave the clipboard alone":
    let f = newShown()
    let e = f.mk("one two\nthree four")
    let (oldGet, oldSet) = (editClipboardGet, editClipboardSet)
    defer: (editClipboardGet, editClipboardSet) = (oldGet, oldSet)
    var used = 0
    editClipboardGet = proc(): string = inc used
    editClipboardSet = proc(s: string) = inc used
    check not e.deleteSelection()
    e.select((0, 0), (0, 4))
    check e.deleteSelection() and e.text == "two\nthree four"
    e.undo()
    check e.text == "one two\nthree four"
    e.select((0, 0), (0, 3))
    e.pasteText("1\n2")
    check e.text == "1\n2 two\nthree four" and e.caretPos == (1, 1)
    e.undo()
    check e.text == "one two\nthree four"
    # several carets: one line each, and only what is selected goes
    e.caretPos = (0, 0)
    e.addCaret((1, 0))
    e.pasteText("a\nb")
    check e.text == "aone two\nbthree four"
    check not e.deleteSelection()
    check e.text == "aone two\nbthree four"
    f.key(keyRight, {ssShift})
    check e.deleteSelection() and e.text == "ane two\nbhree four"
    e.undo()
    check e.text == "aone two\nbthree four"
    e.selectAll()
    e.readOnly = true
    check not e.deleteSelection()
    e.pasteText("x")
    check e.text == "aone two\nbthree four" and used == 0
    f.freeWindow()
