## Headless tests for `completion.nim` and `CodeEdit` completion list (C3).

import std/[unittest, strutils, monotimes, times]
import nimvcl
import nimvcl/core/popup
import nimvcl/controls/completion

proc sendKey(c: Control, k: Key, shift: ShiftState = {}): Key =
  result = k
  c.doKeyDown(result, shift)

proc sendText(c: Control, s: string) =
  var t = s
  c.doKeyPress(t)

proc makeEditorForm(w = 480'f32, h = 320'f32): tuple[f: Form, e: CodeEdit] =
  let f = newForm(nil, w, h)
  f.caption = "CompletionTest"
  let e = newCodeEdit(f, "", 0, 0, w, h)
  e.align = alClient
  f.show()
  e.setFocus()
  (f, e)

suite "completion filtering":
  test "case-insensitive prefix before subsequence and stable ordering":
    let items = @[
      CompletionItem(text: "my_alpha_beta", kind: ckVariable),
      CompletionItem(text: "AlphaFirst", kind: ckFunction),
      CompletionItem(text: "alphaSecond", kind: ckType),
      CompletionItem(text: "a_l_p_h_a_sub", kind: ckField),
      CompletionItem(text: "unrelated", kind: ckText),
    ]
    let m = filterCompletionItems(items, "alpha")
    check m.len == 4
    check items[m[0].index].text == "AlphaFirst"
    check m[0].prefix == true
    check items[m[1].index].text == "alphaSecond"
    check m[1].prefix == true
    check items[m[2].index].text == "my_alpha_beta"
    check m[2].prefix == false
    check items[m[3].index].text == "a_l_p_h_a_sub"
    check m[3].prefix == false

  test "empty prefix returns all items in order":
    let items = @[
      CompletionItem(text: "one", kind: ckKeyword),
      CompletionItem(text: "two", kind: ckConstant),
    ]
    let m = filterCompletionItems(items, "")
    check m.len == 2
    check m[0].index == 0
    check m[1].index == 1

suite "CodeEdit completion":
  test "defaults and Ctrl+Space left alone without handler or wordCompletion":
    let (f, e) = makeEditorForm()
    defer: f.free()
    check not e.autoComplete
    check e.autoCompleteMin == 3
    check e.completionTriggers == "."
    check not e.wordCompletion
    check not e.completionVisible

    var k = sendKey(e, keySpace, {ssCtrl})
    check k == keySpace            # left alone for the application
    check not e.completionVisible

  test "keyboard navigation, accept in one undo step, onCompletionAccept":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.text = "pr"
    e.caretPos = (0, 2)
    var accepted = ""
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      check prefix == "pr"
      items.add CompletionItem(text: "print", detail: "proc", kind: ckFunction)
      items.add CompletionItem(text: "printf", insertText: "printf()", detail: "c", kind: ckFunction)
      items.add CompletionItem(text: "process", kind: ckVariable)
    e.onCompletionAccept = proc(ed: CodeEdit, item: CompletionItem) =
      accepted = item.text

    let k = sendKey(e, keySpace, {ssCtrl})
    check k == Key(0)
    check e.completionVisible

    check sendKey(e, keyDown) == Key(0)
    check sendKey(e, keyEnter) == Key(0)
    check not e.completionVisible
    check e.text == "printf()"
    check accepted == "printf"

    # One undo reverts the whole accepted word
    check e.undo()
    check e.text == "pr"

  test "Escape closes only completion, not find bar":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.showFindBar(false)
    check e.findBarVisible
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      items.add CompletionItem(text: "hello", kind: ckVariable)
    e.showCompletion()
    check e.completionVisible

    check sendKey(e, keyEscape) == Key(0)
    check not e.completionVisible
    check e.findBarVisible

  test "typing filters, non-ident closes and types normally, no-match closes":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      items.add CompletionItem(text: "alpha", kind: ckVariable)
      items.add CompletionItem(text: "alpine", kind: ckVariable)
      items.add CompletionItem(text: "beta", kind: ckVariable)
    e.text = "a"
    e.caretPos = (0, 1)
    e.showCompletion()
    check e.completionVisible

    sendText(e, "l")
    check e.completionVisible
    sendText(e, "z")
    check not e.completionVisible      # no match closes

    e.text = "a"
    e.caretPos = (0, 1)
    e.showCompletion()
    check e.completionVisible
    sendText(e, "(")
    check not e.completionVisible      # non-ident closes
    check e.text == "a("               # typed normally

  test "the key presses that come with typed letters keep the list open":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      items.add CompletionItem(text: "my_Value", kind: ckVariable)
      items.add CompletionItem(text: "myth", kind: ckVariable)
    e.text = "m"
    e.caretPos = (0, 1)
    e.showCompletion()
    discard sendKey(e, Key(ord('y')))
    sendText(e, "y")
    check e.completionVisible
    discard sendKey(e, keyLShift, {ssShift})
    discard sendKey(e, Key(ord('-')), {ssShift})
    sendText(e, "_")
    check e.completionVisible
    check sendKey(e, keyEnter) == Key(0)
    check e.text == "my_Value"
    check e.caretPos == (0, 8)
    e.showCompletion()
    check e.completionVisible
    discard sendKey(e, keyLeft)
    check not e.completionVisible

  test "a list shown without a handler narrows too":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.text = "a"
    e.caretPos = (0, 1)
    e.showCompletion(@[CompletionItem(text: "alpha"), CompletionItem(text: "abc")])
    check e.completionVisible
    let p = topPopup(f)
    let h = p.bounds.h
    sendText(e, "l")
    check e.completionVisible
    check topPopup(f).bounds.h < h
    sendText(e, "x")
    check not e.completionVisible

  test "a late answer is dropped after a click or Escape":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      discard
    e.text = "foo bar"
    e.caretPos = (0, 3)
    e.showCompletion()
    e.hideCompletion()
    e.showCompletion(@[CompletionItem(text: "foobar")])
    check not e.completionVisible


  test "Escape drops an answer still on its way; a request closes the old list":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      discard
    e.text = "pr"
    e.caretPos = (0, 2)
    e.showCompletion()
    discard sendKey(e, keyEscape)
    e.showCompletion(@[CompletionItem(text: "print")])
    check not e.completionVisible
    e.showCompletion()
    e.showCompletion(@[CompletionItem(text: "print")])
    check e.completionVisible
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      ed.replaceRange((0, 0), (0, 2), "unrelated")
    e.showCompletion()
    check not e.completionVisible
    check e.text == "unrelated"

  test "no accept event for an editor its onChange freed":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.text = "pr"
    e.caretPos = (0, 2)
    var accepts = 0
    e.onChange = proc(s: Control) = s.free()
    e.onCompletionAccept = proc(ed: CodeEdit, item: CompletionItem) = inc accepts
    e.showCompletion(@[CompletionItem(text: "print")])
    discard sendKey(e, keyTab)
    check accepts == 0

  test "Enter goes to the text when code moved the caret off the word":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.text = "foo bar"
    e.caretPos = (0, 3)
    e.showCompletion(@[CompletionItem(text: "foobar")])
    e.caretPos = (0, 7)
    discard sendKey(e, keyEnter)
    check not e.completionVisible
    check e.text == "foo bar\n"

  test "the list is as wide and high as its painted rows":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.text = "W"
    e.caretPos = (0, 1)
    e.showCompletion(@[CompletionItem(text: "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWW", detail: "x")])
    let p = topPopup(f)
    let list = CompletionList(p.content.controls[0])
    check list.canMeasure
    check list.desiredSize == sizeF(p.bounds.w, p.bounds.h)

  test "words: nearest first, Unicode, not the word being typed, bounded":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.wordCompletion = true
    var t = ""
    for i in 0 ..< 1000: t.add "zfar" & $i & "\n"
    t.add "zünde 9zno\nz"
    e.text = t
    e.caretPos = (1001, 1)
    e.showCompletion()
    check e.completionVisible
    let list = CompletionList(topPopup(f).content.controls[0])
    check list.items[0].text == "zünde"
    check list.items[1].text == "zfar999"
    check list.items.len <= 200
    e.text = repeat("long_word ", 300_000) & "lo"
    e.caretPos = (0, e.lineAt(0).len)
    let t0 = getMonoTime()
    e.showCompletion()
    check (getMonoTime() - t0).inMilliseconds < 500
    check e.completionVisible

  test "async showCompletion(items) accepted in word, ignored after caret moves":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.text = "foo bar"
    e.caretPos = (0, 3)
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      discard                         # async: returns empty now
    e.showCompletion()
    check not e.completionVisible

    # Move caret away to "bar"
    e.caretPos = (0, 7)
    e.showCompletion(@[CompletionItem(text: "foobar", kind: ckVariable)])
    check not e.completionVisible     # ignored: caret left the word

    # Now trigger again and deliver while caret stays
    e.showCompletion()
    e.showCompletion(@[CompletionItem(text: "barista", kind: ckVariable)])
    check e.completionVisible
    e.hideCompletion()
    check not e.completionVisible

  test "autoComplete, autoCompleteMin and completionTriggers":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.autoComplete = true
    e.autoCompleteMin = 3
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      items.add CompletionItem(text: "abcd", kind: ckVariable)
      items.add CompletionItem(text: "member", kind: ckField)

    sendText(e, "a")
    check not e.completionVisible
    sendText(e, "b")
    check not e.completionVisible
    sendText(e, "c")
    check e.completionVisible
    e.hideCompletion()

    sendText(e, ".")
    check e.completionVisible

  test "wordCompletion collects nearby identifiers":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.wordCompletion = true
    e.text = "myUniqueSymbol = 1\nanotherValue = 2\nmyU"
    e.caretPos = (2, 3)
    e.showCompletion()
    check e.completionVisible
    check sendKey(e, keyTab) == Key(0)
    check e.lineAt(2) == "myUniqueSymbol"

  test "multi-caret does not open completion":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.text = "aaa\nbbb"
    e.caretPos = (0, 3)
    e.addCaret((1, 3))
    e.wordCompletion = true
    e.showCompletion()
    check not e.completionVisible

  test "closes on undo, text=, readOnly, losing focus, hiding, click":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      items.add CompletionItem(text: "itemOne", kind: ckVariable)
    e.text = "it"
    e.caretPos = (0, 2)

    e.showCompletion()
    check e.completionVisible
    e.doMouseDown(mbLeft, {}, 200, 200)
    check not e.completionVisible

    e.showCompletion()
    check e.completionVisible
    e.readOnly = true
    check not e.completionVisible
    e.readOnly = false

    e.showCompletion()
    check e.completionVisible
    e.text = "reset"
    check not e.completionVisible

    e.text = "item"
    e.caretPos = (0, 2)
    sendText(e, "e")
    e.showCompletion()
    check e.completionVisible
    discard e.undo()
    check not e.completionVisible

    e.text = "item"
    e.caretPos = (0, 2)
    e.showCompletion()
    check e.completionVisible
    e.doExit()
    check not e.completionVisible

    e.setFocus()
    e.text = "item"
    e.caretPos = (0, 2)
    e.showCompletion()
    check e.completionVisible
    e.visible = false
    check not e.completionVisible

  test "word-wrapped line positions popup using pointOfPos and rowHeight":
    let (f, e) = makeEditorForm(w = 240, h = 240)
    defer: f.free()
    e.wordWrap = true
    e.text = "word1 word2 word3 word4 word5 word6 word7 word8 word9 word10 word11 word12 tail"
    e.caretPos = (0, e.lineAt(0).len)
    check e.rowsOfLine(0) >= 2
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      items.add CompletionItem(text: "tailEnd", kind: ckVariable)
    e.showCompletion()
    check e.completionVisible
    let p = topPopup(f)
    check p != nil
    let pt0 = e.pointOfPos((0, 0))
    let ptTail = e.pointOfPos((0, e.lineAt(0).len - 4))
    check ptTail.y > pt0.y
    check p.bounds.y >= ptTail.y

  test "mouse hover selects, click accepts, wheel scrolls, light and dark paint":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      for i in 0 ..< 15:
        items.add CompletionItem(text: "item_" & $i, detail: "int", kind: ckVariable)
    e.text = "item"
    e.caretPos = (0, 4)
    e.showCompletion()
    check e.completionVisible
    let p = topPopup(f)
    check p != nil and p.content != nil and p.content.controls.len == 1
    let list = CompletionList(p.content.controls[0])
    check list.matchCount == 15

    # Paint in light and dark themes
    f.theme = themeLight()
    discard p.paintIfDirty()
    f.theme = themeDark()
    p.ui.invalidateAll()
    discard p.paintIfDirty()

    # Wheel scrolls
    var handled = false
    list.doMouseWheel({}, 0, -1, handled)
    check handled
    check list.scrollTop > 0

    # Hover selects row 1 visible
    let rh = list.rowHeight
    list.doMouseMove({}, 20, rh * 1.5'f32)
    check list.selected == list.scrollTop + 1

    # Click accepts
    var accepted = ""
    e.onCompletionAccept = proc(ed: CodeEdit, item: CompletionItem) =
      accepted = item.text
    let expected = "item_" & $(list.scrollTop + 1)
    list.doMouseDown(mbLeft, {}, 20, rh * 1.5'f32)
    check not e.completionVisible
    check accepted == expected

  test "a resize closes the list":
    let (f, e) = makeEditorForm()
    defer: f.free()
    e.onCompletion = proc(ed: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
      items = @[CompletionItem(text: "alpha"), CompletionItem(text: "alps")]
    sendText(e, "al")
    e.showCompletion()
    check e.completionVisible
    e.align = alNone
    e.setBounds(50, 50, 200, 100)
    check not e.completionVisible
