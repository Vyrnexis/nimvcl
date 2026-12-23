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

  # NIF serialization round-trip
  let saved = formToNfm(f)
  doAssert "(object :InputFile FileNameEdit" in saved
  doAssert "(object :OutDir DirectoryEdit" in saved
  doAssert "(object :ScaleSpin FloatSpinEdit" in saved
  let loaded = loadNfm(saved)
  defer: loaded.free()
  let fs2 = FloatSpinEdit(loaded.findComponent("ScaleSpin"))
  doAssert fs2 != nil and abs(fs2.value - 5.0'f32) < 1e-4'f32
