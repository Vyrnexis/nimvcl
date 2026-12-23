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

type
  FailingComp = ref object of Component
    releases: int
    errMsg: string

method releaseResources(c: FailingComp) =
  inc c.releases
  if c.errMsg.len > 0:
    raise newException(IOError, c.errMsg)

block destroyExceptionCleanup:
  let owner = newComponent()
  let dm = newDataModule(owner)
  let t = newTimer(dm, 5000)
  t.enabled = true
  var destroyCalls = 0
  dm.onDestroy = proc(sender: DataModule) =
    inc destroyCalls
    raise newException(ValueError, "boom")
  var gotErr: ref Exception = nil
  try:
    dm.free()
  except Exception as e:
    gotErr = e
  doAssert gotErr != nil and gotErr of ValueError and gotErr.msg == "boom"
  doAssert destroyCalls == 1
  doAssert not t.enabled
  doAssert t.owner == nil
  doAssert dm.components.len == 0
  doAssert dm.owner == nil
  doAssert owner.components.len == 0
  # Second free is a no-op and does not re-run onDestroy or raise.
  dm.free()
  doAssert destroyCalls == 1

block childReleaseFailureContinuesAndFirstErrorWins:
  let owner = newComponent()
  let dm = newDataModule(owner)
  let t = newTimer(dm, 5000)
  t.enabled = true
  let c1 = FailingComp(errMsg: "child-first")
  c1.initComponent(dm)
  let c2 = FailingComp(errMsg: "child-second")
  c2.initComponent(dm)
  var gotErr: ref Exception = nil
  try:
    dm.free()
  except Exception as e:
    gotErr = e
  # Reverse order: c2 releases first, then c1, then t.
  doAssert gotErr != nil and gotErr of IOError and gotErr.msg == "child-second"
  doAssert c2.releases == 1 and c1.releases == 1
  doAssert not t.enabled
  doAssert t.owner == nil and c1.owner == nil and c2.owner == nil
  doAssert dm.owner == nil and owner.components.len == 0

  # When onDestroy raises before a child also raises, onDestroy's error wins.
  let dm2 = newDataModule(owner)
  let t2 = newTimer(dm2, 5000)
  t2.enabled = true
  let c3 = FailingComp(errMsg: "child-later")
  c3.initComponent(dm2)
  dm2.onDestroy = proc(sender: DataModule) =
    raise newException(ValueError, "destroy-first")
  gotErr = nil
  try:
    dm2.free()
  except Exception as e:
    gotErr = e
  doAssert gotErr != nil and gotErr of ValueError and gotErr.msg == "destroy-first"
  doAssert c3.releases == 1
  doAssert not t2.enabled and t2.owner == nil
  doAssert dm2.owner == nil and owner.components.len == 0

block formOwnedDataModuleFinalizesOnce:
  let f = newForm()
  let dm = newDataModule(f)
  let probe = FailingComp()
  probe.initComponent(dm)
  let t = newTimer(dm, 5000)
  t.enabled = true
  var destroyCalls = 0
  dm.onDestroy = proc(sender: DataModule) =
    inc destroyCalls
  f.free()
  doAssert probe.releases == 1
  doAssert destroyCalls == 1
  doAssert not t.enabled
  doAssert t.owner == nil
  doAssert dm.owner == nil
  doAssert f.components.len == 0
  # Calling free again on the module does not re-run onDestroy.
  dm.free()
  doAssert destroyCalls == 1

block nestedDataModuleFinalizesOnce:
  let parent = newDataModule()
  let child = newDataModule(parent)
  let t = newTimer(child, 5000)
  t.enabled = true
  var parentDestroys, childDestroys = 0
  parent.onDestroy = proc(sender: DataModule) = inc parentDestroys
  child.onDestroy = proc(sender: DataModule) = inc childDestroys
  parent.free()
  doAssert parentDestroys == 1 and childDestroys == 1
  doAssert not t.enabled and t.owner == nil
  doAssert child.owner == nil and parent.components.len == 0
  child.free()
  parent.free()
  doAssert parentDestroys == 1 and childDestroys == 1
