## Tests for `SearchEdit` (K2, TSearchBox).

import std/[os, unittest]
import nimvcl

proc typeText(f: Form, s: string) =
  discard f.ui.handle(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s))

proc keyEv(f: Form, key: Key, shift: ShiftState = {}): bool =
  f.ui.handle(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: key, shift: shift))

suite "SearchEdit":
  test "defaults and immediate searchDelay = 0":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newSearchEdit(f, left = 10, top = 10, width = 200)
    check se.placeholder == "Search"
    check se.searchDelay == 300
    f.show()
    f.syncMetrics()
    f.activeControl = se.edit

    var searched: seq[string]
    se.onSearch = proc(sender: Control) =
      searched.add SearchEdit(sender).text
    se.searchDelay = 0

    f.typeText("a")
    check searched == @["a"]
    f.typeText("b")
    check searched == @["a", "ab"]

    # Pressing Enter fires even for the same text
    discard f.keyEv(keyEnter)
    check searched == @["a", "ab", "ab"]

    # Calling searchNow fires explicitly
    se.searchNow()
    check searched == @["a", "ab", "ab", "ab"]

  test "Escape clears non-empty text and is left alone when empty":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newSearchEdit(f, left = 10, top = 10, width = 200)
    f.show()
    f.syncMetrics()
    f.activeControl = se.edit

    var searched: seq[string]
    se.onSearch = proc(sender: Control) =
      searched.add SearchEdit(sender).text

    se.text = "hello"
    var k = keyEscape
    se.edit.doKeyDown(k, {})
    check k == Key(0)
    check se.text == ""
    check searched == @[""]

    # Empty: Escape is left alone and does not fire again
    k = keyEscape
    se.edit.doKeyDown(k, {})
    check k == keyEscape
    check searched == @[""]

  test "readOnly does not clear by Escape":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newSearchEdit(f, left = 10, top = 10, width = 200)
    f.show()
    f.syncMetrics()
    f.activeControl = se.edit
    se.text = "keep"
    se.readOnly = true
    var k = keyEscape
    se.edit.doKeyDown(k, {})
    check k == keyEscape
    check se.text == "keep"

  test "clear button click clears and fires onSearch once":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newSearchEdit(f, left = 10, top = 10, width = 200)
    f.show()
    f.syncMetrics()
    f.activeControl = se.edit
    var searched: seq[string]
    se.onSearch = proc(sender: Control) =
      searched.add SearchEdit(sender).text
    se.text = "query"
    f.ui.root.layoutIfNeeded()
    let btn = se.controlAtPoint(pointF(se.width - 8, se.height / 2))
    check btn != nil
    let p = btn.clientToForm(pointF(btn.width / 2, btn.height / 2))
    discard f.ui.handle(PlatformEvent(kind: ekMouseDown, windowId: f.win.id,
                                      button: mbLeft, x: p.x, y: p.y, clicks: 1))
    discard f.ui.handle(PlatformEvent(kind: ekMouseUp, windowId: f.win.id,
                                      button: mbLeft, x: p.x, y: p.y))
    check se.text == ""
    check searched == @[""]

  test "value interface and suggestions reachable":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newSearchEdit(f, left = 10, top = 10, width = 200)
    check se.hasValue
    check se.setValueText("nim")
    check se.valueText == "nim"
    se.suggestions = @["nim", "nimble", "nimvcl"]
    f.show()
    f.syncMetrics()
    f.activeControl = se.edit
    se.text = ""
    f.typeText("n")
    check se.edit.suggestionsOpen
    check se.edit.suggestList.items.len == 3
    # the clear button that appears does not close them again
    f.ui.root.layoutIfNeeded()
    check se.edit.suggestionsOpen

  test "a text set by code stops the search of a typed one":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newSearchEdit(f, left = 10, top = 10, width = 200)
    f.show()
    f.syncMetrics()
    f.activeControl = se.edit
    var searched = 0
    se.onSearch = proc(sender: Control) = inc searched
    se.searchDelay = 20
    f.typeText("a")
    se.text = "b"
    f.typeText("c")
    se.text = "bc"                       # the same text as before
    sleep(60)
    Application.processMessages()
    check searched == 0
