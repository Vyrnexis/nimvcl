import std/[unittest, strutils]
import nimvcl/prelude
import nimvcl/controls/[colordialog, fontdialog, dialogs, trayicon, diffview,
                        findbar, flowpanel, frame, pagecontrol, docking, button]
import nimvcl/controls/inspector
import nimvcl/dsl/nfm

loadForm PaletteForm, "nfm/palette.nif"

suite "designer components":
  Application.init()
  test "compiled form creates the registered controls and docks named panels":
    let f = newPaletteForm()
    check not f.picker.showAlpha
    check f.swatches.columns == 4
    check f.colour.title == "Choose"
    check f.fonts.previewText == "Example"
    check f.files.multiSelect
    check f.saveAs.initialDir == "docs"
    check f.folder.title == "Folder"
    check f.tray.tooltip == "Test"
    check not f.tray.visible
    check f.ins.sortedFlat and f.searchBar.replaceMode
    check f.tools.dockSite == f.workspace
    check f.tools.group != nil
    check f.child.parent == f.tools
    check not f.outputPanel.closable
    f.free()
  test "design and runtime trees round trip without internal children":
    let opt = newNfmOptions()
    opt.designMode = true
    const source = staticRead("nfm/palette.nif")
    let f = loadNfm(source, nil, opt)
    let text = formToNfm(f)
    check text.count("(object ") == 19
    let copy = loadNfm(text)
    check formToNfm(copy).count("(object ") == 19
    let reopened = loadNfm(text, nil, opt)
    check formToNfm(reopened) == text
    reopened.free()
    copy.free()
    f.free()
