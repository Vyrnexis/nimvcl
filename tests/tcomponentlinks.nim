import std/[unittest, strutils]
import nimvcl
import nimvcl/dsl/nfm

loadForm ComponentLinks, "nfm/componentlinks.nif"
const source = staticRead("nfm/componentlinks.nif")

suite "component relationships":
  Application.init()
  test "ownership cycles are rejected before detaching the component":
    let root = newComponent()
    let child = newComponent(root)
    let leaf = newComponent(child)
    removeComponent(nil, child)
    removeComponent(root, nil)
    check child.owner == root and root.componentCount == 1
    expect ValueError: child.insertComponent(child)
    expect ValueError: leaf.insertComponent(child)
    check child.owner == root and root.componentCount == 1
    check leaf.owner == child and leaf.componentCount == 0
    root.insertComponent(leaf)
    check leaf.owner == root and child.componentCount == 0

  test "compiled form honours forward actions, overrides and property lists":
    let f = newComponentLinks()
    defer: f.free()
    check f.saveButton.caption == "Save"
    check f.otherButton.caption == "Alternate"
    check f.activeControl == f.input
    check f.openFile.filters == @[("Images", "png;jpg"), ("Text", "txt")]
    check f.picker.presets == @[hex"#112233", hex"#ff00aa80"]
    check f.cellLabel.gridRow == 1 and f.cellLabel.gridColumn == 2
    check f.cellLabel.gridColumnSpan == 3
    check f.searchBox.editor == f.sourceEdit
    check f.periodic.tag == 23

  test "editing a timer never starts SDL and preserves enabled across a save":
    let old = startTimerImpl
    defer: startTimerImpl = old
    startTimerImpl = proc(ms: uint32, tag: int): uint32 =
      raise newException(IOError, "started a live designer timer")
    let opt = newNfmOptions()
    opt.designMode = true
    let f = loadNfm(source.replace("(tag 23)", "(tag 23) (enabled (true))"), nil, opt)
    defer: f.free()
    let saved = formToNfm(f)
    check "(gridColumnSpan 3)" in saved
    check "(editor sourceEdit)" in saved
    check "(enabled (true))" in saved
    check "(caption \"Alternate\")" in saved
    check "(activeControl input)" in saved
    let copy = loadNfm(saved, nil, opt)
    defer: copy.free()
    check formToNfm(copy) == saved

  test "an override equal to the class default survives saving":
    let f = newComponentLinks()
    defer: f.free()
    f.saveAction.enabled = false
    f.otherButton.enabled = true
    f.otherButton.caption = ""
    let copy = loadNfm(formToNfm(f))
    defer: copy.free()
    check not Button(copy.findComponent("saveButton")).enabled
    check Button(copy.findComponent("otherButton")).enabled
    check Button(copy.findComponent("otherButton")).caption == ""

  test "orphan panels cannot load as form children":
    expect NfmError:
      discard loadNfm("(.nif27)\n(form :Example Form (object :Orphan DockPanel))")

  test "invalid preset and filter edits are rejected atomically":
    let d = newOpenDialog()
    d.filterItems = @["Text|txt"]
    expect ValueError: d.filterItems = @["All|*", "bad"]
    check d.filterItems == @["Text|txt"]
    let colors = newColorDialog()
    colors.presetColors = @["#123456"]
    expect ValueError: colors.presetColors = @["#222222", "invalid"]
    check colors.presetColors == @["#123456"]

loadForm TrayLinks, "nfm/traylinks.nif"
proc trayClicked(self: TrayLinks) = self.tray.tooltip = "Clicked"

suite "tray form":
  test "generated application embeds pictures, resolves forward links and binds a no-argument click":
    let f = newTrayLinks()
    defer: f.free()
    check f.tray.images == f.icons
    check f.tray.imageIndex == 0
    check f.tray.picture != nil
    check f.tray.resolvedImage == f.icons[0]
    check f.tray.popupMenu == f.commands
    f.tray.onClick()
    check f.tray.tooltip == "Clicked"
