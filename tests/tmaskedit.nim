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

  test "typing is not a finished change, and handlers see each change once":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    let me = newMaskEdit(f, "00/00;1;_", 10, 10, 160)
    let src = newDataSource(f, newDataList(@[(day: "01/02",)]))
    me.dataSource = src
    me.dataField = "day"
    check me.editText == "01/02"
    f.show()
    f.activeControl = me
    var changes, keys, presses = 0
    me.onChange = proc(s: Control) = inc changes
    me.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) = inc keys
    me.onKeyPress = proc(s: Control, text: var string) = inc presses
    me.selectAll()
    f.typeText("9")
    check me.editText == "9_/__" and changes == 1 and presses == 1
    check src.fieldText("day") == "01/02"
    f.typeText("/")                      # ends the group
    f.typeText("3")
    check me.editText == "9_/3_" and changes == 2
    discard f.keyDown(keyBackspace)
    check me.editText == "9_/__" and keys == 1 and changes == 3
    check src.commit() and src.fieldText("day") == "9_/__"

  test "cut, delete and writing past the mask keep it whole":
    let f = newForm(width = 320, height = 120)
    defer: f.free()
    var clip = ""
    let oldSet = editClipboardSet
    editClipboardSet = proc(s: string) = clip = s
    defer: editClipboardSet = oldSet
    let me = newMaskEdit(f, "00-00;0;_", 10, 10, 160)
    me.text = "1234"
    me.select(0, 2)
    me.runEditCommand(cmdCut)
    check clip == "12" and me.editText == "__-34" and cmdUndo in me.editCommands
    me.runEditCommand(cmdUndo)
    check me.editText == "12-34" and cmdRedo in me.editCommands
    Edit(me).text = "56"
    check me.editText == "56-__" and me.text == "56"

  test "a new mask keeps what fits, none shows the plain text":
    let me = newMaskEdit(nil)
    me.text = "12345"
    me.editMask = "+1 000-00;0;_"         # a digit among the literals
    check me.editText == "+1 123-45" and me.text == "12345"
    me.editMask = "00\\"
    check me.maskError.len > 0 and me.editText == "12345"
    me.editMask = ""
    check me.editText == "12345" and me.maskError == ""

  test "a value that does not fit is refused and the old one stays":
    let me = newMaskEdit(nil, "000")
    me.text = "123"
    check not me.setValueText("abc")
    check me.text == "123"
    check me.setValueText("456") and me.text == "456"
    check me.setValueText("") and me.text == ""
