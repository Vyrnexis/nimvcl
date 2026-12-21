## Standalone `FindBar` optional `editor: CodeEdit` linking tests (headless SDL).

import std/[unittest, strutils, importutils]
import nimvcl
import nimvcl/controls/[codeedit, findbar]
privateAccess(CodeEdit)

proc newShown(): Form =
  result = newForm(nil, 700, 500)
  result.show()

proc mkEdit(f: Form, text = "", top = 60'f32): CodeEdit =
  result = newCodeEdit(f, "", 10, top, 660, 200)
  result.setBounds(10, top, 660, 200)
  if text.len > 0: result.text = text

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))

proc ctrl(f: Form, c: char, extra: ShiftState = {}) =
  f.key(c.key, {ssCtrl} + extra)

proc typeText(f: Form, s: string) =
  Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s))

proc clickControl(f: Form, c: Control) =
  let p = c.clientToForm(pointF(c.width / 2, c.height / 2))
  Application.dispatch(PlatformEvent(kind: ekMouseDown, windowId: f.win.id,
                                     x: p.x, y: p.y, button: mbLeft, clicks: 1))
  Application.dispatch(PlatformEvent(kind: ekMouseUp, windowId: f.win.id,
                                     x: p.x, y: p.y, button: mbLeft, clicks: 1))

proc settle(f: Form) =
  discard f.paintIfDirty()

suite "standalone FindBar editor links":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "unlinked FindBar uses manual handlers and FindStepEvent":
    let f = newShown()
    let bar = newFindBar(f, 10, 10)
    check bar.editor == nil

    var findChanges, optChanges, replaces, replaceAlls, closes = 0
    var steps: seq[bool]
    let stepHandler: FindStepEvent = proc(forward: bool) = steps.add forward
    bar.onFindChange = proc(s: Control) = inc findChanges
    bar.onOptionsChange = proc(s: Control) = inc optChanges
    bar.onStep = stepHandler
    bar.onReplace = proc(s: Control) = inc replaces
    bar.onReplaceAll = proc(s: Control) = inc replaceAlls
    bar.onClose = proc(s: Control) = inc closes

    bar.findEdit.setFocus()
    f.typeText("abc")
    check findChanges == 1
    f.key(keyEnter)
    f.key(keyEnter, {ssShift})
    f.clickControl(bar.nextBtn)
    f.clickControl(bar.prevBtn)
    check steps == @[true, false, true, false]
    f.clickControl(bar.caseBtn)
    f.key('w'.key, {ssAlt})
    check optChanges == 2
    bar.replaceMode = true
    bar.replaceEdit.setFocus()
    f.key(keyEnter)
    f.key(keyEnter, {ssCtrl})
    f.clickControl(bar.replaceBtn)
    f.clickControl(bar.replaceAllBtn)
    check replaces == 2 and replaceAlls == 2
    f.key(keyEscape)
    f.clickControl(bar.closeBtn)
    check closes == 2 and bar.visible

  test "linked FindBar drives search, step, options, highlights and status":
    let f = newShown()
    let ed = f.mkEdit("alpha beta\nAlpha gamma\nalpha_two alpha")
    let bar = newFindBar(f, 10, 10)
    bar.editor = ed
    check bar.editor == ed
    bar.editor = ed                                  # idempotent
    settle(f)

    bar.findEdit.setFocus()
    f.typeText("alpha")
    settle(f)
    check ed.selectedText == "alpha" and ed.caretPos == (0, 5)
    check bar.status == "1 of 4" and not bar.statusBad
    check ed.fVisMatches.len == 4

    # step via keyboard and buttons (with wrap-around)
    f.key(keyEnter)
    check ed.selectedText == "Alpha" and ed.caretPos.line == 1
    check bar.status == "2 of 4"
    f.clickControl(bar.nextBtn)
    check ed.caretPos.line == 2 and bar.status == "3 of 4"
    f.key(keyF3)
    check ed.caretPos == (2, 15) and bar.status == "4 of 4"
    f.key(keyF3)
    check ed.caretPos == (0, 5) and bar.status == "1 of 4"
    f.clickControl(bar.prevBtn)
    check ed.caretPos == (2, 15) and bar.status == "4 of 4"
    f.key(keyEnter, {ssShift})
    check ed.caretPos == (2, 5) and bar.status == "3 of 4"

    # options: match case, whole word, regex + invalid pattern
    f.clickControl(bar.caseBtn)
    check not ed.searchOptions.ignoreCase
    check bar.status.endsWith("of 3")
    f.clickControl(bar.wordBtn)
    check ed.searchOptions.wholeWord
    check bar.status.endsWith("of 2")
    f.key('w'.key, {ssAlt})
    f.key('c'.key, {ssAlt})
    f.key('r'.key, {ssAlt})
    check ed.searchOptions.regex
    bar.findEdit.text = "alp[h]a"
    check bar.status.endsWith("of 4")
    bar.findEdit.text = "alp(h"
    check bar.status == "Invalid pattern" and bar.statusBad
    f.clickControl(bar.regexBtn)

    # clearing find text clears status and visible highlights
    bar.findEdit.text = ""
    settle(f)
    check bar.status == "" and not bar.statusBad
    check ed.fVisMatches.len == 0

    # editing the editor updates linked bar status and matches
    bar.findEdit.text = "beta"
    settle(f)
    check bar.status == "1 of 1" and ed.fVisMatches.len == 1
    discard ed.model.insert((2, 15), " beta")
    ed.touched()
    settle(f)
    check bar.status == "2 found" and ed.fVisMatches.len == 2

  test "linked FindBar drives replace, replace-all and respects readOnly":
    let f = newShown()
    let ed = f.mkEdit("foo bar foo\nfoo baz\nbar")
    let bar = newFindBar(f, 10, 10)
    bar.replaceMode = true
    bar.editor = ed
    settle(f)

    bar.findEdit.setFocus()
    f.typeText("foo")
    check ed.selection == sel((0, 0), (0, 3))
    check bar.status == "1 of 3"

    bar.replaceEdit.setFocus()
    f.typeText("qux")
    f.key(keyEnter)                                  # replace current
    check ed.lineAt(0) == "qux bar foo"
    check ed.selectedText == "foo" and bar.status == "1 of 2"

    f.key(keyEnter, {ssCtrl})                        # replace all
    check ed.lineAt(0) == "qux bar qux"
    check ed.lineAt(1) == "qux baz"
    check bar.status == "2 replaced" and not bar.statusBad
    ed.undo()                                        # one undo step for replace all
    check ed.lineAt(0) == "qux bar foo" and ed.lineAt(1) == "foo baz"

    # quiet setFindText + replaceBtn click syncs before replacing
    ed.caretPos = (0, 0)
    bar.setFindText("bar")
    bar.replaceEdit.text = "BAR"
    f.clickControl(bar.replaceBtn)                   # selects first "bar" on line 0
    f.clickControl(bar.replaceBtn)                   # replaces it and moves to line 2
    check ed.lineAt(0) == "qux BAR foo"
    check ed.selectedText == "bar" and ed.caretPos.line == 2

    # readOnly prevents edits
    ed.readOnly = true
    f.clickControl(bar.replaceAllBtn)
    check ed.lineAt(2) == "bar" and bar.status == "0 replaced"

  test "linked FindBar close, visibility toggle, switching editors and unlinking":
    let f = newShown()
    let ed1 = f.mkEdit("cat dog cat", top = 60)
    let ed2 = f.mkEdit("cat bird cat cat", top = 270)
    let bar = newFindBar(f, 10, 10)

    # pre-populated bar syncs into editor on link
    bar.setFindText("cat")
    bar.editor = ed1
    settle(f)
    check bar.status == "2 found" and ed1.fVisMatches.len == 2

    # close via Esc hides standalone bar, focuses editor and clears highlights
    bar.findEdit.setFocus()
    f.key(keyEscape)
    settle(f)
    check not bar.visible and ed1.focused and ed1.fVisMatches.len == 0

    # showing bar restores status and highlights
    bar.visible = true
    settle(f)
    check bar.status == "2 found" and ed1.fVisMatches.len == 2

    # switching editor clears old editor highlights and counts in new editor
    bar.editor = ed2
    settle(f)
    check bar.editor == ed2
    check ed1.fVisMatches.len == 0
    check ed2.fVisMatches.len == 3 and bar.status == "3 found"

    # stepping now drives ed2, not ed1
    f.clickControl(bar.nextBtn)
    check ed2.selectedText == "cat" and bar.status == "1 of 3"
    check not ed1.hasSelection

    # unlinking clears status and stops driving ed2
    bar.editor = nil
    settle(f)
    check bar.editor == nil and bar.status == "" and ed2.fVisMatches.len == 0
    let sel2 = ed2.selection
    f.clickControl(bar.nextBtn)
    check ed2.selection == sel2

    # empty bar linked to editor with an existing search adopts it
    ed1.setSearch("dog", SearchOptions(ignoreCase: false, wholeWord: true))
    let bar2 = newFindBar(f, 10, 40)
    bar2.editor = ed1
    check bar2.findText == "dog" and bar2.matchCase and bar2.wholeWord
    check bar2.status == "1 found"

  test "manual handlers still fire alongside linked editor and survive unlink":
    let f = newShown()
    let ed = f.mkEdit("one two one")
    let bar = newFindBar(f, 10, 10)
    bar.replaceMode = true

    var events: seq[string]
    var observedStatus = ""
    bar.onFindChange = proc(s: Control) =
      events.add "find"
      observedStatus = bar.status
    bar.onOptionsChange = proc(s: Control) = events.add "opts"
    bar.onStep = proc(forward: bool) =
      events.add(if forward: "next" else: "prev")
      observedStatus = bar.status
    bar.onReplace = proc(s: Control) = events.add "replace"
    bar.onReplaceAll = proc(s: Control) =
      events.add "replaceAll"
      observedStatus = bar.status
    bar.onClose = proc(s: Control) = events.add "close"

    # set editor AFTER manual handlers: handlers stay intact
    bar.editor = ed
    bar.findEdit.text = "one"
    check events[^1] == "find" and observedStatus == "1 of 2"
    check ed.selectedText == "one"

    f.clickControl(bar.nextBtn)
    check events[^1] == "next" and observedStatus == "2 of 2"
    check ed.caretPos == (0, 11)

    f.clickControl(bar.caseBtn)
    check events[^1] == "opts"

    bar.replaceEdit.text = "ONE"
    f.clickControl(bar.replaceBtn)                   # replaces second "one", wraps to first
    check events[^1] == "replace" and ed.lineAt(0) == "one two ONE"

    f.clickControl(bar.replaceAllBtn)
    check events[^1] == "replaceAll" and observedStatus == "1 replaced"
    check ed.lineAt(0) == "ONE two ONE"

    f.clickControl(bar.closeBtn)
    check events[^1] == "close" and not bar.visible and ed.focused

    # unlinking preserves manual handlers
    bar.visible = true
    bar.editor = nil
    let countBefore = events.len
    f.clickControl(bar.prevBtn)
    check events.len == countBefore + 1 and events[^1] == "prev"

  test "CodeEdit built-in FindBar is preserved alongside standalone FindBar":
    let f = newShown()
    let ed = f.mkEdit("foo bar foo")
    let standalone = newFindBar(f, 10, 10)
    standalone.editor = ed
    settle(f)

    ed.setFocus()
    f.ctrl('f')
    check ed.findBarVisible and ed.findBar != nil and ed.findBar != standalone
    check ed.findBar.editor == nil
    ed.findBar.editor = ed                           # guard: never double-wire built-in bar
    check ed.findBar.editor == nil

    f.typeText("foo")
    check ed.selectedText == "foo" and ed.findBar.status == "1 of 2"
    check standalone.findText == "foo" and standalone.status == "1 of 2"

    f.key(keyEnter)
    check ed.caretPos == (0, 11) and ed.findBar.status == "2 of 2"

    f.key(keyEscape)
    check not ed.findBarVisible and ed.focused
    check standalone.visible                         # built-in Esc does not hide standalone bar

  test "freeing editor or standalone FindBar detaches cleanly":
    let f = newShown()
    let ed1 = f.mkEdit("hello world")
    let bar1 = newFindBar(f, 10, 10)
    bar1.editor = ed1
    bar1.findEdit.text = "hello"
    check bar1.status == "1 of 1"

    ed1.free()
    check bar1.editor == nil and bar1.status == ""
    bar1.findEdit.text = "world"                     # safe after editor freed

    let ed2 = f.mkEdit("hello world")
    let bar2 = newFindBar(f, 10, 10)
    bar2.editor = ed2
    bar2.findEdit.text = "hello"
    settle(f)
    check ed2.fVisMatches.len == 1
    bar2.free()
    settle(f)
    check ed2.fVisMatches.len == 0
