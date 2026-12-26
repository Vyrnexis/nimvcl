## Headless tests for `Memo` find & replace and `FindBar.memo` linking (M3).

import std/unittest
import nimvcl

suite "Memo find and replace":
  test "find, findNext, findPrev, wrap-around, case, wholeWord, regex":
    let f = newForm(nil, 400, 300)
    let m = newMemo(f, "Alpha beta alpha\ngamma alphabetical ALPHA", 0, 0, 380, 200)

    # Case-insensitive default
    check m.find("alpha")
    check m.findText == "alpha"
    check m.selText == "Alpha"
    check m.caretPos == (0, 5)

    check m.findNext(true)
    check m.selText == "alpha"
    check m.caretPos == (0, 16)

    check m.findNext(true)
    check m.selText == "alpha"
    check m.caretPos == (1, 11)

    check m.findNext(true)
    check m.selText == "ALPHA"
    check m.caretPos == (1, 24)

    # Wraps around to start
    check m.findNext(true)
    check m.selText == "Alpha"
    check m.caretPos == (0, 5)

    # Backward wraps around to end
    check m.findNext(false)
    check m.selText == "ALPHA"
    check m.caretPos == (1, 24)

    # Case-sensitive
    m.caretPos = (0, 0)
    check m.find("alpha", SearchOptions(ignoreCase: false))
    check m.selText == "alpha"
    check m.caretPos == (0, 16)

    # Whole word
    m.caretPos = (0, 0)
    check m.find("alpha", SearchOptions(ignoreCase: true, wholeWord: true))
    check m.findNext(true)
    check m.findNext(true)
    check m.selText == "ALPHA"   # skips "alphabetical"

    # Regex and invalid regex
    m.caretPos = (0, 0)
    check m.find(r"g\w+a", SearchOptions(regex: true))
    check m.selText == "gamma"
    check not m.find("unclosed(paren", SearchOptions(regex: true))

    # Clearing search
    discard m.find("")
    check m.findText == ""
    f.free()

  test "replaceCurrent and replaceAll with undo, capture groups, readOnly and maxLength":
    let f = newForm(nil, 400, 300)
    let m = newMemo(f, "id=10 foo id=20\nbar id=30", 0, 0, 380, 200)

    # Regex replaceCurrent with capture group
    check m.find(r"id=(\d+)", SearchOptions(regex: true))
    check m.selText == "id=10"
    check m.replaceCurrent("num:$1")
    check m.text == "num:10 foo id=20\nbar id=30"
    check m.selText == "id=20"
    check m.undo()
    check m.text == "id=10 foo id=20\nbar id=30"

    # replaceAll across lines is ONE undo step
    let n = m.replaceAll(r"id=(\d+)", "[$1]", SearchOptions(regex: true))
    check n == 3
    check m.text == "[10] foo [20]\nbar [30]"
    check m.undo()
    check m.text == "id=10 foo id=20\nbar id=30"

    # readOnly blocks replaceCurrent and replaceAll
    m.readOnly = true
    discard m.find("id=")
    check not m.replaceCurrent("x=")
    check m.replaceAll("id=", "x=") == 0
    check m.text == "id=10 foo id=20\nbar id=30"
    m.readOnly = false

    # maxLength is honoured
    m.text = "aa bb aa"
    m.maxLength = 10
    check m.replaceAll("aa", "XXXX") == 0       # all or nothing
    check m.text == "aa bb aa"
    f.free()

  test "F3 and Shift+F3 step matches while there is a search":
    let f = newForm(nil, 400, 300)
    let m = newMemo(f, "one two one three one", 0, 0, 380, 200)
    f.show()
    m.setFocus()
    check m.find("one")
    check m.caretPos == (0, 3)

    var k = keyF3
    m.doKeyDown(k, {})
    check k == Key(0)
    check m.caretPos == (0, 11)

    k = keyF3
    m.doKeyDown(k, {ssShift})
    check k == Key(0)
    check m.caretPos == (0, 3)
    f.free()

  test "FindBar.memo linking, status counter, Escape/hide, switching targets and freeing":
    let f = newForm(nil, 500, 300)
    let m = newMemo(f, "cat dog cat bird cat", 0, 0, 480, 180)
    let bar = newFindBar(f, 10, 10)
    f.show()

    bar.memo = m
    check bar.memo == m
    bar.setFindText("cat", report = true)
    check bar.status == "1 of 3"

    discard m.findNext(true)
    check bar.status == "2 of 3"

    # Replace and Replace All through FindBar
    bar.replaceMode = true
    bar.replaceEdit.text = "fox"
    bar.replaceBtn.onClick(bar.replaceBtn)
    check m.text == "cat dog fox bird cat"

    bar.replaceAllBtn.onClick(bar.replaceAllBtn)
    check m.text == "fox dog fox bird fox"
    check bar.status == "2 replaced"
    bar.setOptions(false, false, true)
    bar.setFindText("[bad")
    bar.replaceAllBtn.onClick(bar.replaceAllBtn)
    check bar.status == "Invalid pattern" and bar.statusBad
    bar.setOptions(false, false, false)
    bar.setFindText("cat")

    # Escape closes bar and returns focus to Memo
    bar.findEdit.setFocus()
    var esc = keyEscape
    bar.findEdit.doKeyDown(esc, {})
    check not bar.visible
    check m.focused
    check m.findText == ""

    # Switching FindBar from memo to RichView unlinks memo
    bar.visible = true
    bar.setFindText("fox", report = true)
    let rv = newRichView(f, 0, 180, 480, 100)
    bar.textView = rv
    check bar.textView == rv
    check bar.memo == nil
    check m.findText == ""

    # Switching back to memo unlinks textView
    bar.memo = m
    check bar.memo == m
    check bar.textView == nil

    # Freeing Memo detaches cleanly
    m.free()
    check bar.memo == nil

    # Freeing FindBar detaches cleanly
    let m2 = newMemo(f, "abc abc", 0, 0, 200, 100)
    bar.memo = m2
    bar.free()
    check m2.findText == ""
    f.free()

  test "wordWrap match spanning visual rows paints in light and dark themes":
    let f = newForm(nil, 240, 200)
    let m = newMemo(f, "supercalifragilisticexpialidocious end", 0, 0, 120, 150)
    m.wordWrap = true
    f.show()
    check m.find("supercalifragilisticexpialidocious")
    Application.theme = themeLight()
    discard f.paintIfDirty()
    m.enabled = false
    m.invalidate()
    discard f.paintIfDirty()
    Application.theme = themeDark()
    m.enabled = true
    m.invalidate()
    discard f.paintIfDirty()
    Application.theme = themeLight()
    f.free()

  test "Replace All that would pass maxLength changes nothing":
    let f = newForm(nil, 480, 320)
    let m = newMemo(f, "aKEEPa", 0, 0, 380, 200)
    m.maxLength = 6
    check m.replaceAll("a", "ZZZZ") == 0
    check m.text == "aKEEPa"
    m.maxLength = 12
    check m.replaceAll("a", "ZZZZ") == 2
    check m.text == "ZZZZKEEPZZZZ"
    f.free()
