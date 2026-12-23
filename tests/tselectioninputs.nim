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
  doAssert checkEvents == 1
  clb.toggle(1)
  doAssert not clb.isChecked(1)
  clb.checkAll(true)
  doAssert clb.checkedIndices == @[0, 1, 2]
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
  rg.itemIndex = 1
  doAssert rg.itemIndex == 1
  doAssert rgChanges == 1

  let cg = newCheckGroup(f, "Flags", 200, 10, 180, 120)
  cg.name = "FlagsGroup"
  var cgChanges = 0
  cg.onChange = proc(s: Control) = inc cgChanges
  cg.items = @["Verbose", "Color", "Strict"]
  cg.setChecked(0, true)
  cg.setChecked(2, true)
  doAssert cg.checkedIndices == @[0, 2]
  doAssert cgChanges == 2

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
