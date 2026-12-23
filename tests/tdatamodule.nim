import std/[assertions, os, strutils]
import nimvcl
import nimvcl/dsl/[formload, nfm, nifform]

var
  createdCount = 0
  destroyedCount = 0
  savedCount = 0

loadForm AppData, "nfm/datamodule/appdata.nif"

proc dataCreated(self: AppData, sender: DataModule) =
  inc createdCount

proc dataDestroyed(self: AppData, sender: DataModule) =
  inc destroyedCount

proc saveExecute(self: AppData, sender: Action) =
  inc savedCount

const folder = currentSourcePath().parentDir() / "nfm" / "datamodule"

Application.init()

block compiledDataModule:
  let dm = newAppData()
  doAssert dm of DataModule
  doAssert dm.name == "AppData"
  doAssert dm.width == 360'f32
  doAssert dm.height == 220'f32
  doAssert createdCount == 1
  doAssert destroyedCount == 0
  doAssert dm.SharedActions != nil
  doAssert dm.ActSave != nil
  doAssert dm.SharedImages != nil
  doAssert dm.RefreshTimer != nil
  doAssert dm.RefreshTimer.interval == 2500

  # Share DataModule action and image list with a Form's controls
  let f = newForm()
  defer: f.free()
  let tb = newToolBar(f)
  tb.images = dm.SharedImages
  let btn = newButton(f, "Go")
  btn.action = dm.ActSave
  doAssert btn.caption == "Save"
  btn.click()
  doAssert savedCount == 1

  dm.free()
  doAssert destroyedCount == 1
  dm.free()  # idempotent
  doAssert destroyedCount == 1

block runtimeDataModule:
  let src = readFile(folder / "appdata.nif")
  let opt = newNfmOptions(strict = true)
  opt.designMode = true
  let dm = loadDataModule(src, nil, opt, folder / "appdata.nif")
  defer: dm.free()
  doAssert dm.name == "AppData"
  doAssert dm.width == 360'f32
  doAssert dm.height == 220'f32
  doAssert dm.components.len == 3

  # Round-trip through formToNfmNode (used by IDE designer)
  var kids: seq[Obj] = @[]
  for comp in dm.components: kids.add Obj(comp)
  let node = formToNfmNode(dm, kids)
  doAssert node.className == "DataModule"
  doAssert node.name == "AppData"
  let written = writeNifForm(node)
  doAssert "(form :AppData DataModule" in written
  doAssert "(object :SharedActions ActionList" in written
  doAssert "(object :SharedImages ImageList" in written
  doAssert "(object :RefreshTimer Timer" in written
  doAssert "(designLeft 24)" in written

  # loadNfmDesignRoot accepts DataModule
  let rootComp = loadNfmDesignRoot(written, nil, newNfmOptions(strict = true), folder / "appdata.nif")
  doAssert rootComp of DataModule
  DataModule(rootComp).free()

  # Reject visual control inside DataModule
  let bad = """(.nif27)
(form :BadData DataModule
  (object :Button1 Button (caption "Nope")))
"""
  doAssertRaises NfmError:
    discard loadDataModule(bad)
