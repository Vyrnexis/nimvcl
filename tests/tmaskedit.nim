## Tests for `MaskEdit` (K6, TMaskEdit).

import std/unittest
import nimvcl

proc typeText(f: Form, s: string) =
  discard f.ui.handle(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s))

proc keyDown(f: Form, key: Key, shift: ShiftState = {}): bool =
  f.ui.handle(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: key, shift: shift))

suite "MaskEdit":
  test "typing, literal jumping, backspace, delete and undo":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let me = newMaskEdit(f, "00:00;1;_", 10, 10, 160)
    f.show()
    f.syncMetrics()
    f.activeControl = me

    check me.editText == "__:__"
    check me.text == ""
    check me.valueText == ""
    check not me.isComplete

    f.typeText("12")
    check me.editText == "12:__"
    f.typeText("34")
    check me.editText == "12:34"
    check me.text == "12:34"
    check me.isComplete

    discard f.keyDown(keyBackspace)
    check me.editText == "12:3_"
    check not me.isComplete

    discard f.keyDown(key('z'), {ssCtrl})
    check me.editText == "12:34"
    check me.isComplete

  test "paste fills what fits and invalid mask reports maskError":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let me = newMaskEdit(f, "00-00;0;_", 10, 10, 160)
    me.pasteText("98-76")
    check me.editText == "98-76"
    check me.text == "9876"

    me.editMask = "00\\"
    check me.maskError.len > 0

  test "Validator.required treats unfilled mask as empty":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let me = newMaskEdit(f, "00/00/0000;1;_", 10, 10, 160)
    check me.hasValue
    check me.valueText == ""
    let v = newValidator(f)
    v.control = me
    v.required = true
    check not v.validate()
    me.text = "01/02/2026"
    check v.validate()

  test "readOnly ignores typing, backspace and paste":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let me = newMaskEdit(f, "00-00;1;_", 10, 10, 160)
    me.text = "12-34"
    me.readOnly = true
    f.show()
    f.syncMetrics()
    f.activeControl = me
    f.typeText("99")
    discard f.keyDown(keyBackspace)
    me.pasteText("0000")
    check me.editText == "12-34"
