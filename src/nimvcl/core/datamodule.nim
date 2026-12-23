## `DataModule` (VCL TDataModule): a non-visual container component that owns
## shared components (`ActionList`, `ImageList`, `Timer`, dialogs, menus...)
## across forms. It has no window and is not a `Control`; `width` and `height`
## store its designer surface size.

import ./component

type
  DataModule* = ref object of Component
    fWidth, fHeight: float32
    fCreated, fFreed: bool
    onCreate*: DataModuleEvent
    onDestroy*: DataModuleEvent

  DataModuleEvent* = proc(sender: DataModule)

func width*(dm: DataModule): float32 = dm.fWidth
proc `width=`*(dm: DataModule, v: float32) =
  dm.fWidth = max(v, 16'f32)

func height*(dm: DataModule): float32 = dm.fHeight
proc `height=`*(dm: DataModule, v: float32) =
  dm.fHeight = max(v, 16'f32)

proc initDataModule*(dm: DataModule, owner: Component = nil) =
  dm.initComponent(owner)
  dm.fWidth = 320'f32
  dm.fHeight = 240'f32

proc newDataModule*(owner: Component = nil): DataModule {.discardable.} =
  new result
  result.initDataModule(owner)

proc notifyCreated*(dm: DataModule) =
  ## Fires `onCreate` once (called by `loadForm` and `loadDataModule`).
  if dm.fCreated: return
  dm.fCreated = true
  let h = dm.onCreate
  if h != nil: h(dm)

method releaseResources*(dm: DataModule) =
  var i = dm.components.len - 1
  while i >= 0:
    if i < dm.components.len:
      dm.components[i].releaseResources()
    dec i
  procCall releaseResources(Component(dm))

proc free*(dm: DataModule) =
  ## Fires `onDestroy` once, releases owned components, and detaches from owner.
  if dm == nil or dm.fFreed: return
  dm.fFreed = true
  let h = dm.onDestroy
  dm.onCreate = nil
  dm.onDestroy = nil
  if h != nil: h(dm)
  let owned = dm.components
  dm.components.setLen(0)
  for i in countdown(owned.len - 1, 0):
    let c = owned[i]
    if c.owner == dm: c.owner = nil
    c.releaseResources()
  if dm.owner != nil:
    dm.owner.removeComponent(dm)
