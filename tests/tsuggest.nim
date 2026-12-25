## Tests for `Edit` suggestions while typing (E3).

import std/[unittest, times, monotimes]
import nimvcl
import nimvcl/controls/suggest

proc keyEv(f: Form, key: Key, shift: ShiftState = {}): bool =
  let pe = PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: key, shift: shift)
  if handlePopupEvent(pe): true else: f.ui.handle(pe)

proc typeText(f: Form, s: string) =
  let pe = PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s)
  if not handlePopupEvent(pe):
    discard f.ui.handle(pe)

proc clickPopupRow(e: Edit, rowIdx: int) =
  let list = e.suggestList
  doAssert list != nil
  let y = list.theme.borderWidth + (float32(rowIdx) + 0.5'f32) * list.rowHeight
  let p = e.suggestionPopup
  doAssert p != nil
  discard p.ui.handle(PlatformEvent(kind: ekMouseDown, windowId: p.ui.win.id,
                                    button: mbLeft, x: 10, y: y, clicks: 1))

proc makeForm(): (Form, Edit) =
  let f = newForm(width = 400, height = 300)
  let e = newEdit(f, "", 20, 20, 200, 28)
  f.show()
  f.syncMetrics()
  f.activeControl = e
  (f, e)

suite "SuggestList matching":
  test "Unicode case-insensitive prefix and contains":
    let items = @["Äpfel", "Birne", "über", "Zebra", "Überraschung"]
    let p1 = filterSuggestions(items, "äp", smPrefix)
    check p1.len == 1
    check p1[0].index == 0
    check p1[0].text == "Äpfel"
    check p1[0].matchStart == 0
    check p1[0].matchLen == "Äp".len

    let c1 = filterSuggestions(items, "ra", smContains)
    check c1.len == 2
    check c1[0].text == "Zebra"
    check c1[0].matchStart == 3
    check c1[0].matchLen == 2
    check c1[1].text == "Überraschung"

  test "stops at limit with 100k items":
    var big = newSeq[string](100_000)
    for i in 0 ..< big.len:
      big[i] = "item_" & $i
    let t0 = getMonoTime()
    let m = filterSuggestions(big, "item_1", smPrefix)
    let ms = (getMonoTime() - t0).inMilliseconds
    check m.len == DefaultSuggestLimit
    check ms < 500

suite "Edit suggestions popup":
  test "opens only on user typing/deletion, not text=, paste or undo":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["alpha", "apricot", "banana"]
    e.text = "a"
    check not e.suggestionsOpen

    e.text = ""
    f.typeText("a")
    check e.suggestionsOpen
    check not e.suggestionPopup.takesFocus
    check e.suggestList.items.len == 2
    check e.suggestList.selected == -1

    # Escape closes only the popup on first press
    discard f.keyEv(keyEscape)
    check not e.suggestionsOpen
    check e.text == "a"

    # Backspace deletion refreshes/closes
    f.typeText("p")
    check e.suggestionsOpen
    check e.suggestList.items.len == 1
    discard f.keyEv(keyBackspace)
    check e.suggestionsOpen
    check e.suggestList.items.len == 2

    # Paste does not open suggestions
    e.closeSuggestions()
    e.text = ""
    editClipboardGet = proc(): string = "a"
    e.pasteFromClipboard()
    check not e.suggestionsOpen

    # Undo does not open suggestions
    e.undo()
    check not e.suggestionsOpen

  test "keyboard navigation, pick as one undo step, notifyValue done":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["alpha", "apricot", "avocado"]
    var pickedIdx = -1
    var pickedText = ""
    e.onSuggestionPicked = proc(sender: Edit, index: int, text: string) =
      pickedIdx = index
      pickedText = text

    f.typeText("a")
    check e.suggestionsOpen
    check e.suggestList.selected == -1

    # Enter without highlight is NOT consumed (default button still works)
    var k = keyEnter
    e.doKeyDown(k, {})
    check k == keyEnter and not e.suggestionsOpen
    e.text = ""
    f.typeText("a")

    # Down/Up highlight
    discard f.keyEv(keyDown)
    check e.suggestList.selected == 0
    discard f.keyEv(keyDown)
    check e.suggestList.selected == 1
    discard f.keyEv(keyUp)
    check e.suggestList.selected == 0

    # Enter picks highlighted item
    discard f.keyEv(keyEnter)
    check not e.suggestionsOpen
    check e.text == "alpha"
    check pickedIdx == 0
    check pickedText == "alpha"

    # One undo step restores "a"
    check e.undo()
    check e.text == "a"

    # Tab picks highlighted item
    f.typeText("p")
    check e.suggestionsOpen
    discard f.keyEv(keyDown)
    discard f.keyEv(keyTab)
    check not e.suggestionsOpen
    check e.text == "apricot"

  test "click picks suggestion and closes popup":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["cat", "car", "cup"]
    f.typeText("c")
    check e.suggestionsOpen
    e.clickPopupRow(1)
    check not e.suggestionsOpen
    check e.text == "car"

  test "onGetSuggestions supplies custom unfiltered list":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["ignored"]
    e.onGetSuggestions = proc(sender: Edit, text: string, items: var seq[string]) =
      items = @["zzz", "yyy"]
    f.typeText("x")
    check e.suggestionsOpen
    check e.suggestList.items.len == 2
    check e.suggestList.items[0].text == "zzz"

  test "no popup when password, readOnly, or composing IME":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["alpha", "beta"]

    e.password = true
    f.typeText("a")
    check not e.suggestionsOpen
    e.password = false

    e.readOnly = true
    f.typeText("a")
    check not e.suggestionsOpen
    e.readOnly = false

    e.text = ""
    e.doTextEditing("a", 1, 0)
    check not e.suggestionsOpen

  test "application onKeyDown runs first and can consume key":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["alpha", "apricot"]
    f.typeText("a")
    check e.suggestionsOpen
    var sawDown = false
    e.onKeyDown = proc(sender: Control, key: var Key, shift: ShiftState) =
      if key == keyDown:
        sawDown = true
        key = Key(0)
    discard f.keyEv(keyDown)
    check sawDown
    check e.suggestList.selected == -1

  test "closes on blur, hide, disable, resize, free":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["alpha", "apricot"]

    f.typeText("a")
    check e.suggestionsOpen
    f.activeControl = nil
    check not e.suggestionsOpen

    f.activeControl = e
    f.typeText("p")
    check e.suggestionsOpen
    e.visible = false
    check not e.suggestionsOpen
    e.visible = true

    f.activeControl = e
    e.text = ""
    f.typeText("a")
    check e.suggestionsOpen
    e.enabled = false
    check not e.suggestionsOpen
    e.enabled = true

    f.activeControl = e
    e.text = ""
    f.typeText("a")
    check e.suggestionsOpen
    e.width = 250
    check not e.suggestionsOpen

    e.text = ""
    f.typeText("a")
    check e.suggestionsOpen
    e.free()
    check not e.suggestionsOpen

  test "read-only and password edits close the list":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["alpha", "apricot"]
    f.typeText("a")
    check e.suggestionsOpen
    e.readOnly = true
    check not e.suggestionsOpen
    e.readOnly = false
    f.typeText("l")
    check e.suggestionsOpen
    e.password = true
    check not e.suggestionsOpen

  test "the list keeps its place beside the edit when its size changes":
    let (f, e) = makeForm()
    defer: f.free()
    e.suggestions = @["alpha", "apricot", "avocado"]
    f.typeText("a")
    let three = e.suggestionPopup.bounds.h
    f.typeText("l")
    let one = e.suggestionPopup
    check one.bounds.h < three and one.bounds.h == e.suggestList.desiredHeight
    discard f.keyEv(keyBackspace)
    check e.suggestionsOpen and e.suggestionPopup.bounds.h == three
    check e.suggestList.items.len == 3 and openPopups().len == 1
