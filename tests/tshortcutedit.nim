## Tests for `ShortcutEdit` (K3, THotKey).

import std/unittest
import nimvcl

proc keyDown(f: Form, key: Key, shift: ShiftState = {}): bool =
  f.ui.handle(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: key, shift: shift))

proc keyUp(f: Form, key: Key, shift: ShiftState = {}): bool =
  f.ui.handle(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: key, shift: shift))

suite "ShortcutEdit":
  test "records combinations including Ctrl+S, Alt+F4 and F1 before menu shortcuts":
    let f = newForm(width = 360, height = 160)
    defer: f.free()
    let menu = newMainMenu(f)
    let file = menu.addItem("&File")
    var saved = false
    file.addItem("&Save", proc(m: MenuItem) = saved = true, shortcut("Ctrl+S"))
    var closed = false
    file.addItem("E&xit", proc(m: MenuItem) = closed = true, shortcut("Alt+F4"))
    var helped = false
    file.addItem("&Help", proc(m: MenuItem) = helped = true, shortcut("F1"))

    let se = newShortcutEdit(f, left = 10, top = 40, width = 200)
    f.show()
    f.syncMetrics()
    f.activeControl = se

    var changes = 0
    se.onChange = proc(s: Control) = inc changes

    discard f.keyDown(key('s'), {ssCtrl})
    check not saved
    check se.text == "Ctrl+S"
    check changes == 1

    discard f.keyDown(keyF4, {ssAlt})
    check not closed
    check se.text == "Alt+F4"
    check changes == 2

    discard f.keyDown(keyF1, {})
    check not helped
    check se.text == "F1"
    check changes == 3

  test "modifier preview, release without key, requireModifier and validate":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newShortcutEdit(f, left = 10, top = 10, width = 200)
    f.show()
    f.syncMetrics()
    f.activeControl = se

    discard f.keyDown(keyLCtrl, {})
    discard f.keyDown(keyLShift, {ssCtrl})
    discard f.keyUp(keyLShift, {ssCtrl})
    discard f.keyUp(keyLCtrl, {})
    check se.text == ""

    # Plain letter rejected when requireModifier = true
    discard f.keyDown(key('a'), {})
    check se.text == ""

    # Plain letter allowed when requireModifier = false
    se.requireModifier = false
    discard f.keyDown(key('a'), {})
    check se.text == "A"

    # Veto via onValidateShortcut
    se.onValidateShortcut = proc(sender: ShortcutEdit, sc: Shortcut, accept: var bool) =
      if sc == shortcut("Ctrl+X"): accept = false
    discard f.keyDown(key('x'), {ssCtrl})
    check se.text == "A"

  test "Backspace/Delete clear; Tab/Escape/Enter pass through; readOnly blocks":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newShortcutEdit(f, shortcut = shortcut("Ctrl+K"), left = 10, top = 10)
    let btn = newButton(f, "OK", 10, 50)
    btn.isDefault = true
    var okClicked = false
    btn.onClick = proc(s: Control) = okClicked = true
    f.show()
    f.syncMetrics()
    f.activeControl = se

    check se.editCommands == {cmdDelete}
    discard f.keyDown(keyBackspace, {})
    check se.text == ""
    check se.editCommands == {}

    se.shortcut = shortcut("Ctrl+M")
    discard f.keyDown(keyDelete, {})
    check se.text == ""

    # Enter without modifiers still activates the default button
    discard f.keyDown(keyEnter, {})
    check okClicked

    # Tab moves focus
    discard f.keyDown(keyTab, {})
    check f.activeControl == btn

    # readOnly prevents recording and clearing
    f.activeControl = se
    se.shortcut = shortcut("Ctrl+P")
    se.readOnly = true
    discard f.keyDown(key('q'), {ssCtrl})
    check se.text == "Ctrl+P"
    discard f.keyDown(keyBackspace, {})
    check se.text == "Ctrl+P"
    check se.editCommands == {}

  test "value interface":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let se = newShortcutEdit(f)
    check se.hasValue
    check se.setValueText("Ctrl+Shift+Z")
    check se.valueText == "Ctrl+Shift+Z"
    check not se.setValueText("not-a-key-combo-xyz")
    check se.setValueText("")
    check se.valueText == ""
