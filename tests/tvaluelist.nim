## ValueListEditor (K4): key/value grid, keyOptions, per-key editors,
## auto-fill value column, and form file round-trip.

import std/[unittest, strutils]
import nimvcl
import nimvcl/controls/[grids, valuelist, edit]
import nimvcl/dsl/[props, props_std, nfm]

proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k,
                                     shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: k,
                                     shift: shift))

proc settle(f: Form) =
  discard f.paintIfDirty()
  f.layoutIfNeeded()

proc newShown(): Form =
  result = newForm(nil, 560, 360)
  result.show()

suite "ValueListEditor":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    closeAllPopups(nil)
    Application.theme = themeLight()
    for f in openForms(): f.freeWindow()

  test "strings, values, keys, showTitles, titleCaptions":
    let f = newShown()
    let v = newValueListEditor(f, 10, 10, 300, 180)
    var changes = 0
    v.onStringsChange = proc(s: Control) = inc changes
    check v.showTitles
    check v.titleCaptions == @["Key", "Value"]
    check v.cells[0, 0] == "Key" and v.cells[1, 0] == "Value"
    v.strings = @["Host=localhost", "Port=8080", "Expr=a=b"]
    check changes == 1
    check v.strings == @["Host=localhost", "Port=8080", "Expr=a=b"]
    check v.values["Host"] == "localhost"
    check v.values["Expr"] == "a=b"
    check v.values["Missing"] == ""
    check v.keys[1] == "Host"
    check v.keys[2] == "Port"
    # writing unknown key adds a row; writing "" keeps the row
    v.values["NewKey"] = "abc"
    check v.strings.len == 4
    check v.values["NewKey"] == "abc"
    v.values["Port"] = ""
    check v.strings.len == 4
    check v.findKey("Port") == 2
    check v.values["Port"] == ""
    # titleCaptions and showTitles toggle
    v.titleCaptions = @["Name", "Data"]
    check v.cells[0, 0] == "Name" and v.cells[1, 0] == "Data"
    v.showTitles = false
    check v.fixedRows == 0
    check v.strings == @["Host=localhost", "Port=", "Expr=a=b", "NewKey=abc"]
    v.showTitles = true
    check v.fixedRows == 1
    check v.cells[0, 0] == "Name" and v.cells[1, 0] == "Data"
    check v.strings.len == 4

  test "keyOptions: koEdit, koAdd, koDelete, koUnique":
    let f = newShown()
    let v = newValueListEditor(f, 10, 10, 300, 180)
    v.strings = @["A=1", "B=2"]
    f.settle()
    f.activeControl = v
    # without koEdit, col 0 is not editable
    check not v.canEditCell(0, 1)
    check v.canEditCell(1, 1)
    v.keyOptions = {koEdit, koAdd, koDelete, koUnique}
    check v.canEditCell(0, 1)
    # koUnique refuses duplicate and empty keys via validateCell
    v.selectCell(0, 1)
    f.tap(keyF2)
    check v.editing
    v.editor.text = "B"
    check not v.endEdit(true)
    check v.editing and v.keys[1] == "A"
    v.editor.text = ""
    check not v.endEdit(true)
    check v.editing and v.keys[1] == "A"
    v.editor.text = "C"
    check v.endEdit(true)
    check v.keys[1] == "C"
    # koAdd: Down on last row adds an empty row
    v.selectCell(1, 2)
    f.tap(keyDown)
    check v.rowCount == 4
    check v.row == 3
    f.tap(keyInsert)                      # not before the empty one has a key
    check v.rowCount == 4
    v.keys[3] = "D"
    # koAdd: Insert adds a row
    f.tap(keyInsert)
    check v.rowCount == 5
    # koDelete: Ctrl+Delete removes current row
    f.tap(keyDelete, {ssCtrl})
    check v.rowCount == 4

  test "itemEditors and itemPickLists follow keys across row moves":
    let f = newShown()
    let v = newValueListEditor(f, 10, 10, 300, 180)
    v.strings = @["Mode=fast", "Flag=true", "Name=app"]
    v.itemEditors["Mode"] = gekList
    v.itemPickLists["Mode"] = @["fast", "safe"]
    v.itemEditors["Flag"] = gekCheckBox
    f.settle()
    check v.getEditorKind(1, 1) == gekList
    check v.getPickList(1, 1) == @["fast", "safe"]
    check v.getEditorKind(1, 2) == gekCheckBox
    check v.getEditorKind(1, 3) == gekText
    # Reorder rows via strings= and check editors still match keys
    v.strings = @["Name=app", "Flag=true", "Mode=safe"]
    check v.getEditorKind(1, 1) == gekText
    check v.getEditorKind(1, 2) == gekCheckBox
    check v.getEditorKind(1, 3) == gekList
    check v.getPickList(1, 3) == @["fast", "safe"]
    # Dark theme paints cleanly
    Application.theme = themeDark()
    v.invalidate()
    f.settle()

  test "value column fills width until user sizes a column":
    let f = newShown()
    let v = newValueListEditor(f, 10, 10, 300, 180)
    f.settle()
    let w1 = v.colWidth(1)
    check w1 > 100
    v.width = 420
    f.settle()
    check v.colWidth(1) > w1
    # The user drags the border of the value column -> it stops filling
    let b = v.cellRect(1, 0)
    v.doMouseDown(mbLeft, {ssLeft}, b.x + b.w - 1, b.y + 5)
    v.doMouseMove({ssLeft}, b.x + b.w - 61, b.y + 5)
    v.doMouseUp(mbLeft, {}, b.x + b.w - 61, b.y + 5)
    check not v.stretchValue and v.colWidth(1) < b.w
    let w1After = v.colWidth(1)
    v.width = 500
    f.settle()
    check v.colWidth(1) == w1After

  test "form file saves strings and omits inapplicable grid properties":
    let f = newShown()
    let v = newValueListEditor(f, 10, 10, 300, 180)
    v.name = "vle"
    v.strings = @["Host=localhost", "Port=8080"]
    let text = formToNfm(f)
    check "(strings " in text
    check "Host=localhost" in text
    check "(colCount " notin text
    check "(rowCount " notin text
    check "(fixedCols " notin text
    check "(fixedRows " notin text
    check "(cells " notin text
    check "(colAlignments " notin text
    check "(colEditors " notin text
    check "(colPickLists " notin text
    check "(sortOnHeaderClick " notin text

suite "ValueListEditor: review cases":
  test "a loaded editor still fills the width, a dragged one does not":
    let f = newForm(nil, 400, 300)
    let v = newValueListEditor(f, 0, 0, 300, 100)
    v.name = "list"
    v.strings = @["a=1", "b=2"]
    v.setColWidth(0, 80)
    f.show()
    check abs(v.colWidth(0) + v.colWidth(1) - v.viewport.w) < 1
    let h = loadNfm(formToNfm(f))
    let w = ValueListEditor(h.findComponent("list"))
    w.width = 350
    check w.stretchValue and w.colWidth(0) == 80
    check abs(w.colWidth(0) + w.colWidth(1) - w.viewport.w) < 1
    v.stretchValue = false
    v.width = 200
    check v.colWidth(0) + v.colWidth(1) > v.viewport.w

  test "a viewport with no space left keeps the minimum value width":
    let f = newForm(nil)
    let v = newValueListEditor(f)
    v.name = "list"
    v.width = 0
    check v.colWidth(1) == v.minColWidth
    v.height = 24
    v.width = 10
    let back = ValueListEditor(loadNfm(formToNfm(f)).findComponent("list"))
    check back.colWidth(1) == v.colWidth(1)
    v.width = 400
    check abs(v.colWidth(0) + v.colWidth(1) - v.viewport.w) < 1
