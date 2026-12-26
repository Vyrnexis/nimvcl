## Grid editor kinds (G1): gekText, gekList, gekCombo, gekCheckBox, gekButton.
## Headless (offscreen SDL), events routed through Application.dispatch.

import std/[unittest, strutils]
import nimvcl
import nimvcl/controls/[scrolling, grids, edit, combobox, button]

var clip = ""
editClipboardGet = proc(): string = clip
editClipboardSet = proc(s: string) = clip = s

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          clicks = 1, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))

proc click(f: Form, x, y: float32, shift: ShiftState = {}, clicks = 1) =
  f.feed(ekMouseDown, x, y, shift = shift, clicks = clicks)
  f.feed(ekMouseUp, x, y, shift = shift)

proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k,
                                     shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: k,
                                     shift: shift))

proc typeText(f: Form, s: string) =
  Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: s))

proc settle(f: Form) =
  discard f.paintIfDirty()
  f.layoutIfNeeded()

proc cellCenter(g: DrawGrid, c, r: int): (float32, float32) =
  let rc = g.cellRect(c, r)
  let p = g.clientToForm(pointF(rc.x + rc.w / 2, rc.y + rc.h / 2))
  (p.x, p.y)

proc clickCell(f: Form, g: DrawGrid, c, r: int, shift: ShiftState = {}, clicks = 1) =
  let (x, y) = g.cellCenter(c, r)
  f.click(x, y, shift, clicks)

proc newShown(): Form =
  result = newForm(nil, 560, 360)
  result.show()

proc mkGrid(f: Form): StringGrid =
  result = newStringGrid(f, 10, 10, 480, 220)
  result.colCount = 6
  result.rowCount = 6
  result.options = {goThumbTracking, goColSizing, goColMoving, goRangeSelect, goEditing, goTabs}
  result.colWidths[1] = 80
  result.colWidths[2] = 80
  result.colWidths[3] = 60
  result.colWidths[4] = 100
  result.colEditors[1] = gekList
  result.colPickLists[1] = @["Red", "Green", "Blue"]
  result.colEditors[2] = gekCombo
  result.colPickLists[2] = @["Cat", "Dog", "Bird"]
  result.colEditors[3] = gekCheckBox
  result.colEditors[4] = gekButton
  result.cells[1, 1] = "Red"
  result.cells[2, 1] = "Cat"
  result.cells[3, 1] = "true"
  result.cells[4, 1] = "Pick..."
  result.cells[5, 1] = "Plain"
  f.settle()
  f.activeControl = result

suite "grid editor kinds":
  setup:
    Application.init()
    Application.forceScale = 0
    clip = ""
  teardown:
    closeAllPopups(nil)
    Application.theme = themeLight()
    for f in openForms(): f.freeWindow()

  test "colEditors and colPickLists follow moveColumn and trim on colCount":
    let f = newShown()
    let g = mkGrid(f)
    check g.colEditors[1] == gekList
    check g.colPickLists[1] == @["Red", "Green", "Blue"]
    g.moveColumn(1, 3)
    check g.colEditors[3] == gekList
    check g.colPickLists[3] == @["Red", "Green", "Blue"]
    check g.colEditors[1] == gekCombo
    check g.colEditors[2] == gekCheckBox
    check g.colEditorsText == "gekText, gekCombo, gekCheckBox, gekList, gekButton"
    check g.colPickListsLines[1] == "Cat\tDog\tBird"
    check g.colPickListsLines[3] == "Red\tGreen\tBlue"
    g.colCount = 3
    check g.colEditorsText == "gekText, gekCombo, gekCheckBox"
    check g.colPickListsLines.len == 2

  test "colEditorsText and colPickListsLines round-trip":
    let f = newShown()
    let g = newStringGrid(f, 10, 10, 320, 160)
    g.colCount = 5
    g.colEditorsText = "gekText, gekList, gekCombo, gekCheckBox, gekButton"
    g.colPickListsLines = @["", "A\tB\tC", "X\tY"]
    check g.colEditors[0] == gekText
    check g.colEditors[1] == gekList
    check g.colEditors[2] == gekCombo
    check g.colEditors[3] == gekCheckBox
    check g.colEditors[4] == gekButton
    check g.colPickLists[1] == @["A", "B", "C"]
    check g.colPickLists[2] == @["X", "Y"]
    check g.colEditorsText == "gekText, gekList, gekCombo, gekCheckBox, gekButton"
    check g.colPickListsLines == @["", "A\tB\tC", "X\tY"]
    g.colEditorsText = "gekText, gekUnknown, gekList"
    check g.colEditors[1] == gekText
    check g.colEditors[2] == gekList

  test "gekList: Enter opens popup, popup focus does not end edit, Escape closes list then edit":
    let f = newShown()
    let g = mkGrid(f)
    g.selectCell(1, 1)
    f.tap(keyEnter)
    check g.editing
    check g.editKind == gekList
    check g.editCombo != nil
    check g.editCombo.borderStyle == bsNone
    check g.editCombo.droppedDown
    # Escape closes popup first, keeps edit open
    f.tap(keyEscape)
    check g.editing
    check not g.editCombo.droppedDown
    # Second Escape cancels edit
    f.tap(keyEscape)
    check not g.editing
    check g.cells[1, 1] == "Red"

  test "gekList: pick commits and moves focus back":
    let f = newShown()
    let g = mkGrid(f)
    var committed = ""
    g.onSetEditText = proc(s: Control, col, row: int, val: string) =
      committed = val
    g.selectCell(1, 1)
    f.tap(keyF2)
    check g.editing and g.editCombo.droppedDown
    f.tap(keyDown)      # highlight Green
    f.tap(keyEnter)     # pick Green
    check not g.editing
    check g.cells[1, 1] == "Green"
    check committed == "Green"

  test "gekList: F4 and Alt+Down open list; Up/Down when closed move current cell":
    let f = newShown()
    let g = mkGrid(f)
    g.selectCell(1, 1)
    f.tap(keyEnter)
    check g.editCombo.droppedDown
    f.tap(keyEscape)
    check g.editing and not g.editCombo.droppedDown
    f.tap(keyF4)
    check g.editCombo.droppedDown
    f.tap(keyEscape)
    check g.editing and not g.editCombo.droppedDown
    f.tap(keyDown, {ssAlt})
    check g.editCombo.droppedDown
    f.tap(keyEscape)
    check g.editing and not g.editCombo.droppedDown
    # Down in closed combo moves to next row
    f.tap(keyDown)
    check g.row == 2
    check g.col == 1
    check not g.editing

  test "gekCombo: editor exposes combo edit, typing works, Up/Down move when closed":
    let f = newShown()
    let g = mkGrid(f)
    g.selectCell(2, 1)
    f.tap(keyEnter)
    check g.editing and g.editKind == gekCombo
    check g.editor == g.editCombo.edit
    check g.editCombo.droppedDown
    f.tap(keyEscape)
    check g.editing and not g.editCombo.droppedDown
    g.editor.text = "Fish"
    f.tap(keyDown)
    check g.cells[2, 1] == "Fish"
    check g.row == 2
    # Start typing directly on a gekCombo cell
    g.selectCell(2, 2)
    f.typeText("Z")
    check g.editing and g.editKind == gekCombo
    check not g.editCombo.droppedDown
    check g.editor.text == "Z"
    f.tap(keyEnter)
    check g.cells[2, 2] == "Z"
    check g.row == 3

  test "gekCheckBox: click on box and Space toggle; click elsewhere only selects":
    let f = newShown()
    let g = mkGrid(f)
    var seen: seq[string]
    g.onSetEditText = proc(s: Control, col, row: int, val: string) =
      seen.add val
    g.cells[3, 2] = "1"
    g.cells[3, 3] = "yes"
    g.cells[3, 4] = "maybe"
    f.settle()
    # Click near left edge (outside centered box): selects only
    let rc = g.cellRect(3, 1)
    let pEdge = g.clientToForm(pointF(rc.x + 3, rc.y + rc.h / 2))
    f.click(pEdge.x, pEdge.y)
    check (g.col, g.row) == (3, 1)
    check g.cells[3, 1] == "true"
    check seen.len == 0
    # Click center (on box): toggles
    f.clickCell(g, 3, 1)
    check g.cells[3, 1] == "false"
    check seen == @["false"]
    # Space toggles
    f.tap(keySpace)
    check g.cells[3, 1] == "true"
    check seen == @["false", "true"]
    # "1" and "yes" count as checked, "maybe" as unchecked
    f.clickCell(g, 3, 2)
    check g.cells[3, 2] == "false"
    f.clickCell(g, 3, 3)
    check g.cells[3, 3] == "false"
    f.clickCell(g, 3, 4)
    check g.cells[3, 4] == "true"
    # Without goEditing: nothing toggles
    g.options = g.options - {goEditing}
    f.clickCell(g, 3, 1)
    f.tap(keySpace)
    check g.cells[3, 1] == "true"
    # Disabled: nothing toggles and paints cleanly in both themes
    g.options = g.options + {goEditing}
    g.enabled = false
    Application.theme = themeDark()
    g.invalidate()
    f.settle()
    f.clickCell(g, 3, 1)
    check g.cells[3, 1] == "true"

  test "gekButton: button click and Ctrl+Enter fire event without committing and reflect new cell text":
    let f = newShown()
    let g = mkGrid(f)
    var clicks = 0
    var commits = 0
    g.onSetEditText = proc(s: Control, col, row: int, val: string) =
      inc commits
    g.onEditButtonClick = proc(s: Control, col, row: int) =
      inc clicks
      StringGrid(s).cells[col, row] = "Chosen " & $clicks
    g.selectCell(4, 1)
    f.tap(keyF2)
    check g.editing and g.editKind == gekButton
    check g.editButton != nil and g.editButton.visible
    let bc = g.editButton.clientToForm(pointF(g.editButton.width / 2, g.editButton.height / 2))
    f.click(bc.x, bc.y)
    check clicks == 1
    check commits == 0
    check g.editing
    check g.editor.text == "Chosen 1"
    # Ctrl+Enter triggers the button without committing
    f.tap(keyEnter, {ssCtrl})
    check clicks == 2
    check commits == 0
    check g.editing
    check g.editor.text == "Chosen 2"
    # Handler changing colCount / ending edit does not crash
    g.onEditButtonClick = proc(s: Control, col, row: int) =
      StringGrid(s).colCount = 5
    f.tap(keyEnter, {ssCtrl})
    check not g.editing

  test "onGetEditorKind and onGetPickList override per cell":
    let f = newShown()
    let g = newStringGrid(f, 10, 10, 320, 160)
    g.colCount = 3
    g.rowCount = 4
    g.onGetEditorKind = proc(s: Control, col, row: int, kind: var GridEditorKind) =
      if col == 1 and row == 2: kind = gekList
    g.onGetPickList = proc(s: Control, col, row: int, items: var seq[string]) =
      if col == 1 and row == 2: items = @["One", "Two"]
    f.settle()
    f.activeControl = g
    g.selectCell(1, 1)
    f.tap(keyEnter)
    check g.editing and g.editKind == gekText
    f.tap(keyEscape)
    g.selectCell(1, 2)
    f.tap(keyEnter)
    check g.editing and g.editKind == gekList
    check g.editCombo.count == 2
    check g.editCombo[0] == "One"

  test "hiding or disabling grid closes open combo popup":
    let f = newShown()
    let g = mkGrid(f)
    g.selectCell(1, 1)
    f.tap(keyEnter)
    check g.editing and g.editCombo.droppedDown
    g.visible = false
    check not g.editing
    check not g.editCombo.droppedDown
    g.visible = true
    f.activeControl = g
    g.selectCell(1, 1)
    f.tap(keyEnter)
    check g.editing and g.editCombo.droppedDown
    g.enabled = false
    check not g.editing
    check not g.editCombo.droppedDown

  test "goAlwaysShowEditor does not open dropdown on navigation":
    let f = newShown()
    let g = mkGrid(f)
    g.options = g.options + {goAlwaysShowEditor}
    g.selectCell(1, 2)
    check g.editing and g.editKind == gekList
    check not g.editCombo.droppedDown
    # Moving to checkbox cell has no editor control
    g.selectCell(3, 2)
    check not g.editing
    # Moving to button cell opens edit + button
    g.selectCell(4, 2)
    check g.editing and g.editKind == gekButton

suite "grid cell validation":
  setup:
    Application.init()
    Application.forceScale = 0
    clip = ""
  teardown:
    closeAllPopups(nil)
    Application.theme = themeLight()
    for f in openForms(): f.freeWindow()

  test "validateCell corrects value before storing":
    let f = newShown()
    let g = mkGrid(f)
    g.onValidateCell = proc(s: Control, col, row: int, val: var string, accept: var bool) =
      val = val.strip().toUpperAscii()
    g.selectCell(5, 1)
    f.tap(keyF2)
    g.editor.text = "  hello  "
    check g.endEdit(true)
    check g.cells[5, 1] == "HELLO"

  test "refused value keeps editor open with text selected on Enter/Tab/arrows/click":
    let f = newShown()
    let g = mkGrid(f)
    g.onValidateCell = proc(s: Control, col, row: int, val: var string, accept: var bool) =
      if col == 5 and val == "bad": accept = false
    g.selectCell(5, 1)
    f.tap(keyF2)
    g.editor.text = "bad"
    f.tap(keyEnter)
    check g.editing and (g.col, g.row) == (5, 1)
    check g.editor.selLength == 3
    f.tap(keyTab)
    check g.editing and (g.col, g.row) == (5, 1)
    f.tap(keyDown)
    check g.editing and (g.col, g.row) == (5, 1)
    f.tap(keyUp)
    check g.editing and (g.col, g.row) == (5, 1)
    f.clickCell(g, 5, 2)
    check g.editing and (g.col, g.row) == (5, 1)
    check g.cells[5, 1] == "Plain"
    check not g.endEdit(true)
    g.editor.text = "good"
    check g.endEdit(true)
    check not g.editing and g.cells[5, 1] == "good"

  test "focus leaving to another control cancels refused edit instead of trapping":
    let f = newShown()
    let g = mkGrid(f)
    let other = newEdit(f, "", 10, 260, 120, 24)
    f.settle()
    g.onValidateCell = proc(s: Control, col, row: int, val: var string, accept: var bool) =
      accept = false
    g.selectCell(5, 1)
    f.tap(keyF2)
    g.editor.text = "nope"
    other.setFocus()
    check other.focused
    check not g.editing
    check g.cells[5, 1] == "Plain"

  test "checkbox toggle, paste and delete respect validateCell":
    let f = newShown()
    let g = mkGrid(f)
    g.cells[5, 2] = "keep"
    g.cells[5, 3] = "drop"
    g.onValidateCell = proc(s: Control, col, row: int, val: var string, accept: var bool) =
      if col == 3 and row == 1: accept = false
      if col == 5 and row == 2: accept = false
    # checkbox toggle refused
    g.selectCell(3, 1)
    f.tap(keySpace)
    check g.cells[3, 1] == "true"
    # paste skips refused cell (5, 2) and writes (5, 3)
    g.selectCell(5, 2)
    check g.pasteText("new2\nnew3")
    check g.cells[5, 2] == "keep"
    check g.cells[5, 3] == "new3"
    # Delete skips refused cell (5, 2) and clears (5, 3)
    g.setSelection(5, 2, 5, 3)
    f.tap(keyDelete)
    check g.cells[5, 2] == "keep"
    check g.cells[5, 3] == ""

  test "raising onValidateCell leaves editor closed":
    let f = newShown()
    let g = mkGrid(f)
    g.onValidateCell = proc(s: Control, col, row: int, val: var string, accept: var bool) =
      raise newException(ValueError, "boom")
    g.selectCell(5, 1)
    f.tap(keyF2)
    g.editor.text = "changed"
    expect ValueError:
      g.endEdit(true)
    check not g.editing

suite "grid editors: review cases":
  setup:
    let f = newForm(nil, 500, 300)
    let g = newStringGrid(f, 0, 0, 400, 200)
    let other = newEdit(f, "", 410, 0, 60)
    g.colCount = 4
    g.rowCount = 5
    g.options = g.options + {goEditing}
    f.show()
    g.setFocus()
    g.selectCell(1, 1)

  test "a handler that takes the focus is asked once":
    var asked = 0
    g.onValidateCell = proc(s: Control, c, r: int, v: var string, ok: var bool) =
      inc asked
      other.setFocus()                    # as a message box does
      ok = false
    check g.startEdit("bad", true)
    check not g.endEdit(true)
    check asked == 1 and g.editing and g.editor.focused

  test "a refused click on another cell asks once and stays":
    var asked = 0
    g.onValidateCell = proc(s: Control, c, r: int, v: var string, ok: var bool) =
      inc asked
      ok = false
    check g.startEdit("bad", true)
    let to = g.cellRect(2, 3)
    g.setFocus()                          # what the router does for a press
    g.doMouseDown(mbLeft, {ssLeft}, to.x + 5, to.y + 5)
    check asked == 1
    check g.editing and g.col == 1 and g.row == 1 and g.editor.text == "bad"
    g.onValidateCell = nil
    check g.endEdit(true) and g.cells[1, 1] == "bad"

  test "hiding or disabling the grid keeps what was typed":
    check g.startEdit("one", true)
    g.visible = false
    check not g.editing and g.cells[1, 1] == "one"
    g.visible = true
    g.setFocus()
    check g.startEdit("two", true)
    g.enabled = false
    check not g.editing and g.cells[1, 1] == "two"

  test "a handler may shrink the grid":
    g.onSetEditText = proc(s: Control, c, r: int, v: string) = g.rowCount = 2
    check g.startEdit("x", true)
    check not g.moveCurrent(1, 4)
    check g.row < g.rowCount

  test "the button gives the focus back to the edit":
    g.colEditors[1] = gekButton
    g.onEditButtonClick = proc(s: Control, c, r: int) = g.cells[c, r] = "picked"
    check g.startEdit()
    g.editButton.setFocus()
    check g.editing
    g.editButton.click()
    check g.editing and g.editor.focused and g.editor.text == "picked"
    g.editButton.setFocus()
    other.setFocus()
    check not g.editing
