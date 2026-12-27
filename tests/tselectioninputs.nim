import std/[assertions, math, strutils]
import nimvcl
import nimvcl/dsl/nfm

Application.init()

block checkListBoxTest:
  let f = newForm(width = 300, height = 240)
  defer: f.free()
  let clb = newCheckListBox(f, 10, 10, 200, 160)
  clb.name = "CheckList1"
  var checkEvents = 0
  clb.onCheckChange = proc(s: Control) = inc checkEvents
  clb.items = @["Alpha", "Beta", "Gamma"]
  doAssert clb.itemCount == 3
  doAssert clb.checkedIndices.len == 0
  clb.setChecked(1, true)
  doAssert clb.isChecked(1)
  doAssert clb.checkedItems == @["Beta"]
  doAssert clb.checkedIndexLines == @["1"]
  doAssert checkEvents == 1
  clb.toggle(1)
  doAssert not clb.isChecked(1)
  clb.checkAll(true)
  doAssert clb.checkedIndices == @[0, 1, 2]
  clb.checkedIndexLines = @["2", "0", "2", "99", "bad", "-1"]
  doAssert clb.checkedIndices == @[0, 2]
  clb.itemIndex = 0
  var k = keySpace
  clb.doKeyDown(k, {})
  doAssert k == Key(0) and not clb.isChecked(0)

block checkListBoxIsAListBox:
  let f = newForm(width = 300, height = 240)
  defer: f.free()
  let clb = newCheckListBox(f, 10, 10, 200, 100)
  var names: seq[string]
  for i in 0 ..< 40: names.add "Item " & $i
  clb.items = names
  f.show()
  Application.processMessages()
  proc press(k: Key) =
    var key = k
    clb.doKeyDown(key, {})
  proc rowShown(i: int): bool =
    let r = clb.itemRect(i)
    r.y >= clb.viewport.y - 0.5 and r.bottom <= clb.viewport.bottom + 0.5
  clb.itemIndex = 0
  for i in 0 ..< 12: press(keyDown)
  doAssert clb.itemIndex == 12 and rowShown(12)
  press(keyPageDown)
  doAssert clb.itemIndex > 12 and rowShown(clb.itemIndex)
  press(keyEnd)
  doAssert clb.itemIndex == 39 and rowShown(39)
  clb.itemIndex = 99
  doAssert clb.itemIndex == 39

  # a click selects and toggles the row under the pointer, not a disabled one
  let r = clb.itemRect(38)
  clb.doMouseDown(mbLeft, {}, r.x + 40, r.y + 4)
  clb.doMouseUp(mbLeft, {}, r.x + 40, r.y + 4)
  doAssert clb.itemIndex == 38 and clb.isChecked(38)
  f.enabled = false
  clb.doMouseDown(mbLeft, {}, r.x + 40, r.y + 4)
  press(keySpace)
  doAssert clb.isChecked(38)
  f.enabled = true

  # checks stay with their items
  clb.items = @["b", "a", "c", "a"]
  doAssert clb.checkedIndices.len == 0
  clb.checkedIndexLines = @["1", "2"]
  clb.insert(0, "z")
  doAssert clb.checkedIndices == @[2, 3]
  clb.delete(0)
  clb.sorted = true
  doAssert clb.items == @["a", "a", "b", "c"] and clb.checkedIndices == @[0, 3]
  clb.add("bb", checked = true)
  doAssert clb.checkedItems == @["a", "bb", "c"]
  clb.sorted = false
  clb.items = @["new", "c", "a", "a"]
  doAssert clb.checkedIndices == @[1, 2]
  clb.clear()
  doAssert clb.itemCount == 0 and clb.checkedItems.len == 0

  let cg = newCheckGroup(f, "", 10, 120, 100, 100)
  cg.items = @["one", "two"]
  cg.setChecked(0, true)
  cg.items = @["zero", "one", "two"]
  doAssert cg.checkedIndices == @[1]
  doAssert CheckBox(cg.children[1]).checked and not CheckBox(cg.children[0]).checked
  cg.items = @["two"]
  doAssert cg.checkedIndices.len == 0

block radioAndCheckGroupTest:
  let f = newForm(width = 400, height = 300)
  defer: f.free()
  let rg = newRadioGroup(f, "Mode", 10, 10, 180, 120)
  rg.name = "ModeGroup"
  var rgChanges = 0
  rg.onChange = proc(s: Control) = inc rgChanges
  rg.items = @["Fast", "Balanced", "Thorough"]
  rg.columns = 2
  doAssert rg.children.len == 3
  # drive each child RadioButton directly
  RadioButton(rg.children[0]).checked = true
  doAssert rg.itemIndex == 0
  doAssert rgChanges == 1
  RadioButton(rg.children[1]).checked = true
  doAssert rg.itemIndex == 1
  doAssert rgChanges == 2
  RadioButton(rg.children[2]).checked = true
  doAssert rg.itemIndex == 2
  doAssert rgChanges == 3
  rg.itemIndex = 1
  doAssert rg.itemIndex == 1
  doAssert rgChanges == 4
  # a shorter list does not choose another item on its own
  rg.items = @["Fast"]
  doAssert rg.itemIndex == -1 and rgChanges == 4
  doAssert not RadioButton(rg.children[0]).checked
  rg.items = @["Fast", "Balanced", "Thorough"]
  rg.itemIndex = 1
  doAssert rgChanges == 5
  rgChanges = 4

  let cg = newCheckGroup(f, "Flags", 200, 10, 180, 120)
  cg.name = "FlagsGroup"
  var cgChanges = 0
  cg.onChange = proc(s: Control) = inc cgChanges
  cg.items = @["Verbose", "Color", "Strict"]
  doAssert cg.children.len == 3
  # drive each child CheckBox directly
  CheckBox(cg.children[0]).checked = true
  doAssert cg.checkedIndices == @[0]
  doAssert cgChanges == 1
  CheckBox(cg.children[1]).checked = true
  doAssert cg.checkedIndices == @[0, 1]
  doAssert cgChanges == 2
  CheckBox(cg.children[2]).checked = true
  doAssert cg.checkedIndices == @[0, 1, 2]
  doAssert cgChanges == 3
  CheckBox(cg.children[1]).checked = false
  doAssert cg.checkedIndices == @[0, 2]
  doAssert cgChanges == 4
  cg.checkedIndexLines = @["1", "1", "9", "oops"]
  doAssert cg.checkedIndices == @[1]
  doAssert CheckBox(cg.children[1]).checked
  doAssert not CheckBox(cg.children[0]).checked
  cg.setChecked(0, true)
  cg.setChecked(2, true)
  cg.setChecked(1, false)
  doAssert cg.checkedIndices == @[0, 2]

  # two round-trips preserve child counts, selection, and checked state
  let clb = newCheckListBox(f, 10, 150, 180, 120)
  clb.name = "CheckListRT"
  clb.items = @["One", "Two", "Three"]
  clb.setChecked(0, true)
  clb.setChecked(2, true)
  clb.itemIndex = 1

  var saved = formToNfm(f)
  for cycle in 1 .. 2:
    let loaded = loadNfm(saved)
    defer: loaded.free()
    let rg2 = RadioGroup(loaded.findComponent("ModeGroup"))
    let cg2 = CheckGroup(loaded.findComponent("FlagsGroup"))
    let clb2 = CheckListBox(loaded.findComponent("CheckListRT"))
    doAssert rg2 != nil and rg2.children.len == 3 and rg2.itemIndex == 1
    RadioButton(rg2.children[0]).checked = true
    doAssert rg2.itemIndex == 0
    rg2.itemIndex = 1
    doAssert cg2 != nil and cg2.children.len == 3 and cg2.checkedIndices == @[0, 2]
    doAssert CheckBox(cg2.children[0]).checked and not CheckBox(cg2.children[1]).checked and
             CheckBox(cg2.children[2]).checked
    doAssert clb2 != nil and clb2.itemCount == 3 and clb2.checkedIndices == @[0, 2] and
             clb2.itemIndex == 1
    saved = formToNfm(loaded)

block pathAndFloatSpinEdits:
  let f = newForm(width = 400, height = 300)
  defer: f.free()
  let fe = newFileNameEdit(f, "", 10, 10, 220, 28)
  fe.name = "InputFile"
  fe.onBrowse = proc(sender: FileNameEdit, chosen: var string): bool =
    chosen = "/tmp/sample.nim"
    true
  doAssert fe.browse()
  doAssert fe.fileName == "/tmp/sample.nim"

  # filter trimming & validation errors without throwing out of button callback
  doAssert parseFilterLines("Nim|nim;nims\n\n  All|*  \n") == @["Nim|nim;nims", "All|*"]
  for bad in ["NoPipe", "Label|", "|pattern", "  |  "]:
    var raised = false
    try:
      discard parseFilterLines(bad)
    except ValueError:
      raised = true
    doAssert raised, "expected ValueError for filter: " & bad

  let feVal = newFileNameEdit(f, "", 10, 130, 220, 28)
  feVal.name = "ValidatedFile"
  let beforeCount = feVal.componentCount
  var errMsg = ""
  feVal.onValidationError = proc(sender: FileNameEdit, msg: string) =
    errMsg = msg
  feVal.filter = "Nim|nim\nBrokenLine\n"
  doAssert not feVal.browse()
  doAssert feVal.lastError.len > 0 and errMsg == feVal.lastError
  doAssert feVal.componentCount == beforeCount
  errMsg = ""
  feVal.button.doClick()
  doAssert errMsg.len > 0 and feVal.componentCount == beforeCount

  let de = newDirectoryEdit(f, "", 10, 50, 220, 28)
  de.name = "OutDir"
  de.onBrowse = proc(sender: DirectoryEdit, chosen: var string): bool =
    chosen = "/tmp/out"
    true
  doAssert de.browse()
  doAssert de.directory == "/tmp/out"

  let fs = newFloatSpinEdit(f, 1.5'f32, 10, 90, 120, 28)
  fs.name = "ScaleSpin"
  fs.minValue = 0.5'f32
  fs.maxValue = 5.0'f32
  fs.increment = 0.25'f32
  fs.decimals = 2
  var fsChanges = 0
  fs.onChange = proc(s: Control) = inc fsChanges
  fs.step(2)
  doAssert abs(fs.value - 2.0'f32) < 1e-4'f32
  doAssert fs.edit.text == "2.00"
  doAssert fsChanges == 1
  fs.value = 99.0'f32
  doAssert abs(fs.value - 5.0'f32) < 1e-4'f32

  # reject non-finite inputs and preserve high-precision values across round-trips
  let fsPrec = newFloatSpinEdit(f, 0'f32, 150, 90, 120, 28)
  fsPrec.name = "PrecSpin"
  fsPrec.minValue = 0'f32
  fsPrec.maxValue = 1000'f32
  fsPrec.decimals = 4
  fsPrec.value = 500.125'f32
  doAssert fsPrec.value == 500.125'f32
  fsPrec.value = NaN
  doAssert fsPrec.value == 500.125'f32
  fsPrec.value = Inf
  doAssert fsPrec.value == 500.125'f32
  fsPrec.minValue = NaN
  fsPrec.maxValue = Inf
  fsPrec.increment = NaN
  doAssert fsPrec.minValue == 0'f32 and fsPrec.maxValue == 1000'f32 and fsPrec.increment > 0'f32
  for bad in ["NaN", "inf", "-inf"]:
    fsPrec.edit.text = bad
    fsPrec.commitText()
    doAssert fsPrec.value == 500.125'f32
    doAssert fsPrec.edit.text == "500.1250"

  # two save/load cycles keep exact child counts and exact float value
  var saved = formToNfm(f)
  doAssert "(object :InputFile FileNameEdit" in saved
  doAssert "(object :OutDir DirectoryEdit" in saved
  doAssert "(object :ScaleSpin FloatSpinEdit" in saved
  doAssert "(object :PrecSpin FloatSpinEdit" in saved
  for cycle in 1 .. 2:
    let loaded = loadNfm(saved)
    defer: loaded.free()
    let fe2 = FileNameEdit(loaded.findComponent("InputFile"))
    let de2 = DirectoryEdit(loaded.findComponent("OutDir"))
    let fs2 = FloatSpinEdit(loaded.findComponent("ScaleSpin"))
    let fp2 = FloatSpinEdit(loaded.findComponent("PrecSpin"))
    doAssert fe2 != nil and fe2.children.len == 2 and fe2.fileName == "/tmp/sample.nim"
    doAssert de2 != nil and de2.children.len == 2 and de2.directory == "/tmp/out"
    doAssert fs2 != nil and fs2.children.len == 3 and abs(fs2.value - 5.0'f32) < 1e-4'f32
    fs2.step(-2)
    doAssert abs(fs2.value - 4.5'f32) < 1e-4'f32
    fs2.value = 5.0'f32
    doAssert fp2 != nil and fp2.children.len == 3
    doAssert fp2.decimals == 4
    doAssert fp2.maxValue == 1000'f32
    doAssert fp2.value == 500.125'f32
    saved = formToNfm(loaded)

block floatSpinRounding:
  let f = newForm(width = 200, height = 100)
  defer: f.free()
  let fs = newFloatSpinEdit(f)
  fs.minValue = 0.25'f32
  fs.maxValue = 0.75'f32
  fs.decimals = 1
  fs.value = 0.75'f32
  doAssert fs.value <= 0.75'f32 and abs(fs.value - 0.7'f32) < 1e-6
  fs.value = 0'f32
  doAssert fs.value >= 0.25'f32 and abs(fs.value - 0.3'f32) < 1e-6
  # no rounded value fits: the limit itself
  fs.decimals = 0
  doAssert fs.value in 0.25'f32 .. 0.75'f32
  # fewer decimals round the value, not only the text
  let g = newFloatSpinEdit(f, 1.25'f32)
  var changes = 0
  g.onChange = proc(s: Control) = inc changes
  g.decimals = 0
  doAssert g.value == 1'f32 and g.edit.text == "1" and changes == 1

block floatSpinLimits:
  # a limit set past the other one moves it, so the value loads as it was saved
  let f = newForm(width = 200, height = 100)
  defer: f.free()
  f.name = "Limits"
  let fs = newFloatSpinEdit(f)
  fs.name = "Spin"
  fs.maxValue = -5
  doAssert fs.minValue == -5 and fs.maxValue == -5 and fs.value == -5
  fs.minValue = 10
  doAssert fs.minValue == 10 and fs.maxValue == 10 and fs.value == 10
  fs.minValue = -20
  fs.maxValue = 0
  fs.value = 0
  let g = loadNfm(formToNfm(f))
  defer: g.free()
  let spin = FloatSpinEdit(g.findComponent("Spin"))
  doAssert spin.minValue == -20 and spin.maxValue == 0 and spin.value == 0

block floatSpinWheelAndPages:
  let f = newForm(width = 200, height = 100)
  defer: f.free()
  let fs = newFloatSpinEdit(f, 5.0)
  fs.increment = 0.5
  proc press(k: Key) =
    var key = k
    fs.edit.doKeyDown(key, {})
  var handled = false
  fs.doMouseWheel({}, 0, 1, handled)
  doAssert fs.value == 5.0 and not handled          # only with the focus
  f.activeControl = fs.edit
  fs.doMouseWheel({}, 0, 1, handled)
  doAssert fs.value == 5.5 and handled
  handled = false
  fs.doMouseWheel({}, 0, -3, handled)
  doAssert fs.value == 4.0
  press(keyPageUp)
  doAssert fs.value == 9.0
  press(keyPageDown)
  doAssert fs.value == 4.0
  fs.edit.readOnly = true
  handled = false
  fs.doMouseWheel({}, 0, 1, handled)
  press(keyPageUp)
  doAssert fs.value == 4.0 and not handled

block floatSpinSixDecimals:
  let f = newForm()
  defer: f.free()
  let fs = newFloatSpinEdit(f)
  fs.decimals = 6
  fs.increment = 0.000001
  var changes = 0
  fs.onChange = proc(s: Control) = inc changes
  fs.step(1)
  doAssert fs.value == 0.000001 and changes == 1
  fs.value = 0.000001
  doAssert changes == 1

block floatSpinPrecision:
  # an amount with cents does not fit a float32
  let f = newForm(width = 200, height = 100)
  defer: f.free()
  f.name = "Amounts"
  let fs = newFloatSpinEdit(f)
  fs.name = "Amount"
  fs.maxValue = 1e12
  fs.increment = 0.01
  fs.value = 1234567.89
  doAssert fs.edit.text == "1234567.89"
  fs.step(1)
  doAssert fs.value == 1234567.90
  fs.edit.text = "98765432109.87"
  fs.commitText()
  let text = formToNfm(f)
  doAssert "(value 98765432109.87)" in text and "(increment 0.01)" in text, text
  let g = loadNfm(text)
  defer: g.free()
  doAssert FloatSpinEdit(g.findComponent("Amount")).value == 98765432109.87
  doAssert formatNumber(float64(0.1'f32)) == "0.1" and formatNumber(16777217) == "16777217"

block checkListBoxHandlerMovesItems:
  let f = newForm(width = 300, height = 240)
  defer: f.free()
  let clb = newCheckListBox(f, 10, 10, 200, 160)
  proc clickSecond(change: proc()) =
    clb.onChange = nil
    clb.items = @["first", "second", "third"]
    clb.checkAll(false)
    clb.itemIndex = -1
    clb.onChange = proc(s: Control) =
      clb.onChange = nil
      change()
    let r = clb.itemRect(1)
    clb.doMouseDown(mbLeft, {}, r.x + 40, r.y + 4)
  clickSecond(proc() = clb.delete(0))
  doAssert clb.checkedItems == @["second"]
  clickSecond(proc() = clb.insert(0, "zero"))
  doAssert clb.checkedItems == @["second"]
  clickSecond(proc() = clb.delete(1))
  doAssert clb.checkedItems.len == 0
  # of two items with the same text the clicked one goes: the other stays as it is
  clb.items = @["same", "same"]
  clb.onChange = proc(s: Control) =
    clb.onChange = nil
    clb.delete(0)
  let r = clb.itemRect(0)
  clb.doMouseDown(mbLeft, {}, r.x + 40, r.y + 4)
  doAssert clb.count == 1 and clb.checkedItems.len == 0

block clickWithHandlers:
  let f = newForm(width = 300, height = 240)
  defer: f.free()
  let clb = newCheckListBox(f)
  clb.add "a"
  clb.add "b"
  template click(i: int) =
    let r = clb.itemRect(i)
    clb.doMouseDown(mbLeft, {}, r.x + 40, r.y + 4)
  clb.onChange = proc(s: Control) = clb[1] = "renamed"
  click 1
  doAssert clb.isChecked(1)
  clb.onChange = proc(s: Control) = clb.enabled = false
  click 0
  doAssert not clb.isChecked(0)

block spinSteps:
  let f = newForm(width = 300, height = 240)
  defer: f.free()
  let s = newSpinEdit(f)
  s.maxValue = 100
  s.value = 50
  s.stepBy(1, -2)
  doAssert s.value == 48
  s.stepBy(-1, -2)
  doAssert s.value == 50
  s.stepBy(low(int))
  doAssert s.value == s.minValue

block readOnlyButtons:
  let f = newForm(width = 300, height = 240)
  defer: f.free()
  let fs = newFloatSpinEdit(f, 5.0)
  let fe = newFileNameEdit(f, "/orig.txt")
  let de = newDirectoryEdit(f, "/orig")
  fe.onBrowse = proc(s: FileNameEdit, chosen: var string): bool =
    chosen = "/new.txt"
    true
  de.onBrowse = proc(s: DirectoryEdit, chosen: var string): bool =
    chosen = "/new"
    true
  for ro in [true, false]:
    fs.edit.readOnly = ro
    fe.edit.readOnly = ro
    de.edit.readOnly = ro
    fs.upButton.click()
    fe.button.click()
    de.button.click()
    doAssert (fs.value == 5.0) == ro
    doAssert (fe.fileName == "/orig.txt") == ro
    doAssert (de.directory == "/orig") == ro
