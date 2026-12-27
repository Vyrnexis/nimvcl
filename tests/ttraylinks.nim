## Unit tests for TrayIcon image/ImageList/PopupMenu links and safe visibility.
## Headless-safe under SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=software.
## Live StatusNotifierItem checks are skipped when no tray host or `gdbus` is present.

import std/[unittest, os, osproc, streams, strutils, tables, monotimes, times, importutils]
from sdl3_image import nil
import nimvcl/core/[control, design, form, input, application]
import nimvcl/graphics/[color, image]
import nimvcl/platform/sni
import nimvcl/controls/[imagelist, menus, actions, panel]
import nimvcl/controls/trayicon {.all.}

proc gdbus(args: openArray[string]): tuple[code: int, output: string] =
  let p = startProcess("gdbus", args = @["call", "--session", "--timeout", "5"] & @args,
                       options = {poUsePath, poStdErrToStdOut})
  defer: p.close()
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while p.running and getMonoTime() < deadline:
    Application.processMessages(20)
  if p.running: p.kill()
  result.code = p.waitForExit()
  result.output = p.outputStream.readAll()

proc call(dest, path, meth: string, args: varargs[string]): tuple[code: int, output: string] =
  gdbus(@["--dest", dest, "--object-path", path, "--method", meth] & @args)

const
  PngMagic = "\x89PNG\r\n\x1a\n"
  IconDataPrefix = "'icon-data': <[byte 0x89, 0x50, 0x4e, 0x47"

proc writeTestPng(name: string, width, height: int, c: Color): string =
  result = getTempDir() / ("nimvcl_traylinks_" & $getCurrentProcessId() & "_" & name)
  let img = newImage(width, height, c)
  doAssert sdl3_image.savePNG(img.surface, result.cstring)

suite "tray menu entry changes":
  test "a menu icon is read again only when its file changes":
    Application.init()
    let png = writeTestPng("cache.png", 32, 32, rgb(255, 0, 0))
    defer: removeFile(png)
    let red = menuIconFor(png)
    check red.len > 0
    check menuIconFor(png) == red
    let known = menuIcons.len
    discard menuIconFor(png)
    check menuIcons.len == known
    doAssert sdl3_image.savePNG(newImage(32, 32, rgb(0, 0, 255)).surface, png.cstring)
    setLastModificationTime(png, getTime() + initDuration(seconds = 5))
    let blue = menuIconFor(png)
    check blue.len > 0 and blue != red
    removeFile(png)
    check menuIconFor(png).len == 0

  test "setting what an entry already has does not send the menu again":
    let t = newTrayIcon()
    privateAccess(TrayIcon)
    let item = t.addItem("One", nil)
    t.fMenuDirty = false
    item.setCaption("One")
    item.setEnabled(true)
    item.setChecked(false)
    item.setIcon("")
    check not t.fMenuDirty
    item.setCaption("Two")
    check t.fMenuDirty and item.caption == "Two"
    t.destroy()

suite "SNI in-memory image helpers":
  setup:
    Application.init()

  test "sniPixmaps encodes in-memory Image in ARGB order and scales down without mutating source":
    check sniPixmaps(nil).len == 0

    let small = newImage(2, 1, rgba(10, 20, 30, 40))
    small.setPixel(1, 0, rgba(50, 60, 70, 80))
    let pix = sniPixmaps(small)
    require pix.len == 1
    check pix[0].width == 2
    check pix[0].height == 1
    check pix[0].data == @[40'u8, 10, 20, 30, 80'u8, 50, 60, 70]
    # Source image remains intact and owned by `small`.
    check small.getPixel(0, 0) == rgba(10, 20, 30, 40)
    check small.getPixel(1, 0) == rgba(50, 60, 70, 80)

    let big = newImage(128, 64, rgb(200, 100, 50))
    let scaled = sniPixmaps(big)
    require scaled.len == 1
    check scaled[0].width == int32(SniIconSize)
    check scaled[0].height == int32(SniIconSize div 2)
    check scaled[0].data.len == SniIconSize * (SniIconSize div 2) * 4
    check (big.width, big.height) == (128, 64)
    check big.getPixel(0, 0) == rgb(200, 100, 50)

  test "menuIconPng encodes in-memory Image as scaled PNG without mutating source":
    check menuIconPng(nil).len == 0

    let big = newImage(96, 48, rgb(40, 120, 210))
    let png = menuIconPng(big)
    require png.len > PngMagic.len
    check cast[string](png).startsWith(PngMagic)
    let decoded = imageFromMemory(png)
    check (decoded.width, decoded.height) == (SniMenuIconSize, SniMenuIconSize div 2)
    check decoded.getPixel(4, 4) == rgb(40, 120, 210)
    check (big.width, big.height) == (96, 48)
    check big.getPixel(0, 0) == rgb(40, 120, 210)

suite "TrayIcon image and ImageList links":
  setup:
    Application.init()

  test "icon resolution order: images[imageIndex] > picture > iconPath":
    let tray = newTrayIcon(tooltip = "Icons", iconPath = "/tmp/fallback.png")
    defer: tray.destroy()
    check tray.picture == nil
    check tray.images == nil
    check tray.imageIndex == -1
    check tray.resolvedImage == nil
    check tray.iconPath == "/tmp/fallback.png"

    let il = newImageList(16, 16)
    let img0 = newImage(16, 16, rgb(10, 20, 30))
    let img1 = newImage(16, 16, rgb(40, 50, 60))
    let pic = newImage(16, 16, rgb(70, 80, 90))
    il.add(img0)
    il.add(img1)

    tray.images = il
    check tray.images == il
    # imageIndex defaults to -1 -> falls back to iconPath (resolvedImage is nil).
    check tray.resolvedImage == nil

    tray.imageIndex = 0
    check tray.resolvedImage == img0
    tray.imageIndex = 1
    check tray.resolvedImage == img1
    tray.imageIndex = 99
    check tray.resolvedImage == nil

    # Missing indexes fall back to the picture.
    tray.imageIndex = 0
    tray.picture = pic
    check tray.resolvedImage == img0
    tray.imageIndex = 99
    check tray.resolvedImage == pic
    tray.imageIndex = 0

    # Clearing picture falls back to images[imageIndex].
    tray.picture = nil
    check tray.resolvedImage == img0

    # Clearing images falls back to iconPath.
    tray.images = nil
    check tray.resolvedImage == nil
    check tray.iconPath == "/tmp/fallback.png"

  test "ImageList live updates and listener detach on replace, nil, destroy and releaseResources":
    let il1 = newImageList(16, 16)
    let il2 = newImageList(16, 16)
    let imgA = newImage(16, 16, rgb(1, 2, 3))
    let imgB = newImage(16, 16, rgb(4, 5, 6))
    let imgC = newImage(16, 16, rgb(7, 8, 9))
    il1.add(imgA)
    il2.add(imgC)

    let tray = newTrayIcon()
    tray.images = il1
    tray.imageIndex = 0
    check il1.listenerCount == 1
    check tray.resolvedImage == imgA

    # In-place replacement, deletion and clear.
    il1[0] = imgB
    check tray.resolvedImage == imgB
    il1.delete(0)
    check tray.resolvedImage == nil
    il1.add(imgA)
    check tray.resolvedImage == imgA
    il1.clear()
    check tray.resolvedImage == nil

    # Replacing ImageList detaches the previous list.
    tray.images = il2
    check il1.listenerCount == 0
    check il2.listenerCount == 1
    check tray.resolvedImage == imgC

    # Assigning nil detaches.
    tray.images = nil
    check il2.listenerCount == 0

    # destroy detaches.
    tray.images = il2
    check il2.listenerCount == 1
    tray.destroy()
    check il2.listenerCount == 0
    check tray.images == nil

    # releaseResources via owning Form.free detaches.
    let f = newForm()
    let ownedTray = newTrayIcon(f)
    ownedTray.images = il2
    check il2.listenerCount == 1
    f.free()
    check il2.listenerCount == 0

  test "in-memory picture and ImageList images retain surface ownership across show/hide/destroy":
    let png = writeTestPng("fallback.png", 16, 16, rgb(220, 20, 20))
    defer: removeFile(png)

    let pic = newImage(16, 16, rgb(12, 34, 56))
    let listImg = newImage(16, 16, rgb(78, 90, 123))
    let il = newImageList(16, 16)
    il.add(listImg)

    let tray = newTrayIcon(tooltip = "Ownership", iconPath = png)
    tray.picture = pic
    tray.images = il
    tray.imageIndex = 0
    tray.show()
    tray.picture = nil
    tray.imageIndex = -1
    tray.picture = pic
    tray.hide()
    tray.destroy()

    # Neither SNI nor SDL may destroy surfaces owned by `Image`.
    check pic.surface != nil
    check pic.getPixel(0, 0) == rgb(12, 34, 56)
    check listImg.surface != nil
    check listImg.getPixel(0, 0) == rgb(78, 90, 123)

suite "TrayIcon PopupMenu adapter":
  setup:
    Application.init()

  test "adapts items, mnemonics, separators, submenus, enabled/hidden and checked/radio states":
    let pm = newPopupMenu()
    defer: pm.free()

    var log: seq[string]
    let openMi = pm.addItem("&Open...", proc(s: MenuItem) = log.add("open"))
    let saveMi = pm.addItem("Save && &Exit", proc(s: MenuItem) = log.add("save"))
    saveMi.enabled = false
    let hiddenMi = pm.addItem("&Hidden", proc(s: MenuItem) = log.add("hidden"))
    hiddenMi.visible = false
    pm.addSeparator()

    let checkMi = pm.addItem("&Auto Check", proc(s: MenuItem) = log.add("check:" & $s.checked))
    checkMi.autoCheck = true

    let manualCheckMi = pm.addItem("Manual Checked", proc(s: MenuItem) = log.add("manual"))
    manualCheckMi.checked = true

    let radioA = pm.addItem("Mode &A", proc(s: MenuItem) = log.add("radioA"))
    radioA.radioItem = true
    radioA.groupIndex = 1
    radioA.checked = true

    let radioB = pm.addItem("Mode &B", proc(s: MenuItem) = log.add("radioB"))
    radioB.radioItem = true
    radioB.groupIndex = 1

    let toolsMi = pm.addItem("&Tools")
    let buildMi = toolsMi.addItem("&Build", proc(s: MenuItem) = log.add("build"))
    toolsMi.addSeparator()
    let deepMi = toolsMi.addItem("Deep")
    let leafMi = deepMi.addItem("&Leaf", proc(s: MenuItem) = log.add("leaf"))

    let tray = newTrayIcon()
    defer: tray.destroy()
    tray.popupMenu = pm
    check tray.popupMenu == pm

    # Hidden item is omitted: 8 top-level visible entries.
    require tray.items.len == 8
    check tray.items[0].caption == "Open..."
    check tray.items[0].enabled
    check not tray.items[0].isCheckbox
    check tray.items[1].caption == "Save & Exit"
    check not tray.items[1].enabled
    check tray.items[2].isSeparator
    check tray.items[3].caption == "Auto Check"
    check tray.items[3].isCheckbox and not tray.items[3].isRadio and not tray.items[3].checked
    check tray.items[4].caption == "Manual Checked"
    check tray.items[4].isCheckbox and tray.items[4].checked
    check tray.items[5].caption == "Mode A"
    check tray.items[5].isCheckbox and tray.items[5].isRadio and tray.items[5].checked
    check tray.items[6].caption == "Mode B"
    check tray.items[6].isCheckbox and tray.items[6].isRadio and not tray.items[6].checked
    check tray.items[7].caption == "Tools"
    check tray.items[7].isSubmenu
    require tray.items[7].children.len == 3
    check tray.items[7].children[0].caption == "Build"
    check tray.items[7].children[1].isSeparator
    check tray.items[7].children[2].isSubmenu
    require tray.items[7].children[2].children.len == 1
    check tray.items[7].children[2].children[0].caption == "Leaf"

    # Click plain item, disabled item (ignored), autoCheck, manualCheck, radioB, submenu leaves.
    tray.items[0].simulateClick()
    tray.items[1].simulateClick()
    tray.items[3].simulateClick()
    tray.items[4].simulateClick()
    tray.items[6].simulateClick()
    tray.items[7].children[0].simulateClick()
    tray.items[7].children[2].children[0].simulateClick()
    Application.processMessages(0)

    check log == @["open", "check:true", "manual", "radioB", "build", "leaf"]
    check checkMi.checked
    check tray.items[3].checked
    check manualCheckMi.checked
    check tray.items[4].checked
    check not radioA.checked
    check radioB.checked
    check not tray.items[5].checked
    check tray.items[6].checked

    # In-place mutation preserves item IDs; structural change rebuilds cleanly.
    let openId = tray.items[0].itemId
    openMi.caption = "&Open File"
    saveMi.enabled = true
    tray.refreshMenu()
    check tray.items[0].itemId == openId
    check tray.items[0].caption == "Open File"
    check tray.items[1].enabled

    hiddenMi.visible = true
    tray.refreshMenu()
    check tray.items.len == 9
    check tray.items[2].caption == "Hidden"
    discard buildMi
    discard leafMi

  test "adapts ActionList commands, autoCheck, radio actions, disabled and unhandled revert":
    let acts = newActionList()
    defer: acts.free()
    let il = newImageList(16, 16)
    il.add(newImage(16, 16, rgb(30, 140, 230)))
    acts.images = il

    var ran: seq[string]
    let actRun = newAction(acts, "&Run")
    actRun.imageIndex = 0
    actRun.onExecute = proc(a: Action) = ran.add("run")

    let actToggle = newAction(acts, "&Toggle")
    actToggle.autoCheck = true
    actToggle.onExecute = proc(a: Action) = ran.add("toggle:" & $a.checked)

    let actUnhandled = newAction(acts, "NoHandler")
    actUnhandled.autoCheck = true

    let actOpt1 = newAction(acts, "Opt 1")
    actOpt1.groupIndex = 2
    actOpt1.checked = true
    actOpt1.onExecute = proc(a: Action) = ran.add("opt1")

    let actOpt2 = newAction(acts, "Opt 2")
    actOpt2.groupIndex = 2
    actOpt2.onExecute = proc(a: Action) = ran.add("opt2")

    let pm = newPopupMenu()
    defer: pm.free()
    let mRun = pm.addItem("")
    mRun.action = actRun
    let mToggle = pm.addItem("")
    mToggle.action = actToggle
    let mUnhandled = pm.addItem("")
    mUnhandled.action = actUnhandled
    let mOpt1 = pm.addItem("")
    mOpt1.action = actOpt1
    let mOpt2 = pm.addItem("")
    mOpt2.action = actOpt2

    let tray = newTrayIcon()
    defer: tray.destroy()
    tray.popupMenu = pm

    require tray.items.len == 5
    check tray.items[0].caption == "Run"
    check tray.items[1].caption == "Toggle" and tray.items[1].isCheckbox
    check tray.items[2].caption == "NoHandler" and tray.items[2].isCheckbox
    check tray.items[3].isCheckbox and tray.items[3].isRadio and tray.items[3].checked
    check tray.items[4].isCheckbox and tray.items[4].isRadio and not tray.items[4].checked

    tray.items[0].simulateClick()
    tray.items[1].simulateClick()
    tray.items[2].simulateClick()
    tray.items[4].simulateClick()
    Application.processMessages(0)

    check ran == @["run", "toggle:true", "opt2"]
    check actToggle.checked and tray.items[1].checked
    # Unhandled autoCheck action reverts checked state.
    check not actUnhandled.checked and not tray.items[2].checked
    # Grouped radio actions update siblings across Action, MenuItem and TrayMenuItem.
    check not actOpt1.checked and not mOpt1.checked and not tray.items[3].checked
    check actOpt2.checked and mOpt2.checked and tray.items[4].checked

    # Action mutation propagates on refreshMenu.
    actRun.enabled = false
    actRun.caption = "&Running..."
    tray.refreshMenu()
    check not tray.items[0].enabled
    check tray.items[0].caption == "Running..."

    # Disabled action ignores clicks.
    tray.items[0].simulateClick()
    Application.processMessages(0)
    check ran == @["run", "toggle:true", "opt2"]

  test "attaching and detaching popupMenu preserves manual items and detaches ImageList":
    let il = newImageList(16, 16)
    il.add(newImage(16, 16, rgb(10, 10, 10)))
    let pm = newPopupMenu()
    defer: pm.free()
    pm.images = il
    let baseListeners = il.listenerCount
    var popupFired = 0
    let mi = pm.addItem("From Popup", proc(s: MenuItem) = inc popupFired)
    mi.imageIndex = 0

    let tray = newTrayIcon()
    var manualFired = 0
    let manual = tray.addItem("Manual", proc() = inc manualFired)
    check tray.items == @[manual]

    tray.popupMenu = pm
    check il.listenerCount == baseListeners + 1
    require tray.items.len == 1
    check tray.items[0].caption == "From Popup"

    let adapted = tray.items[0]
    adapted.simulateClick()
    # Detach before queued click runs -> stale adapted click must be ignored.
    tray.popupMenu = nil
    check il.listenerCount == baseListeners
    check tray.items == @[manual]
    Application.processMessages(0)
    check popupFired == 0

    # Manual item still works after detaching popupMenu.
    manual.simulateClick()
    Application.processMessages(0)
    check manualFired == 1

    # Reattach and destroy -> detaches popupMenu's ImageList listener cleanly.
    tray.popupMenu = pm
    check il.listenerCount == baseListeners + 1
    tray.destroy()
    check il.listenerCount == baseListeners
    check tray.popupMenu == nil

suite "TrayIcon safe visibility and design mode":
  setup:
    Application.init()

  test "prepareForDesign records visible without creating a native tray icon":
    let tray = newTrayIcon(tooltip = "Designer")
    defer: tray.destroy()
    tray.prepareForDesign()
    check not tray.visible
    check not tray.available

    tray.visible = true
    check tray.visible
    check not tray.available
    check tray.sniBusName == ""

    # Even explicit show() stays inert in design mode.
    tray.show()
    check tray.visible
    check not tray.available
    check tray.sniBusName == ""

    tray.visible = false
    check not tray.visible
    check not tray.available

  test "unshown Form owner defers visible=true so IDE and loadNfm never show a tray icon":
    let f = newForm()
    let tray = newTrayIcon(f, tooltip = "UnshownForm")
    tray.visible = true
    check tray.visible
    check not tray.available
    check tray.sniBusName == ""

    # Idle processing while form has no window must not create a native icon.
    Application.processMessages(0)
    check tray.visible
    check not tray.available
    check tray.sniBusName == ""

    tray.visible = false
    check not tray.visible
    check not tray.available
    f.free()

  test "DesignHook scope on a shown Form prevents visible=true from showing":
    let f = newForm()
    f.show()
    let hook = DesignHook(scope: Container(f))
    f.ui.addDesigner(hook)

    let tray = newTrayIcon(f, tooltip = "DesignedSurface")
    tray.visible = true
    Application.processMessages(0)
    check tray.visible
    check not tray.available
    check tray.sniBusName == ""

    f.ui.removeDesigner(hook)
    f.free()

  test "detached Control owner defers visible=true":
    let p = newPanel()
    let tray = newTrayIcon(p, tooltip = "DetachedPanel")
    tray.visible = true
    Application.processMessages(0)
    check tray.visible
    check not tray.available
    p.free()

  test "showing the owning Form realizes deferred visible=true on idle":
    let f = newForm()
    let tray = newTrayIcon(f, tooltip = "RuntimeForm")
    tray.visible = true
    check tray.visible
    check not tray.available

    f.show()
    Application.processMessages(0)
    # On systems with a tray host both are true; headlessly both degrade to false.
    check tray.visible == tray.available

    tray.visible = false
    check not tray.visible
    check not tray.available
    f.free()

  test "a waiting tray does not keep a form alive that is never shown":
    privateAccess(PendingLink)
    proc waiting(): int =
      var l = pendingTrays
      while l != nil:
        inc result
        l = l.next
    let before = waiting()
    proc drop() =
      for i in 0 ..< 5:
        let f = newForm()
        newTrayIcon(f, tooltip = "Never").visible = true
    drop()
    let hidden = newTrayIcon(newForm(), tooltip = "Hidden")
    hidden.visible = true
    check waiting() > before
    GC_fullCollect()
    GC_fullCollect()
    check waiting() == before + 1
    hidden.visible = false
    check waiting() == before and not hidden.visible

  test "nil TrayIcon operations for new properties are safe no-ops":
    var tray: TrayIcon = nil
    tray.picture = newImage(4, 4)
    tray.images = newImageList(16, 16)
    tray.imageIndex = 0
    tray.popupMenu = newPopupMenu()
    tray.visible = true
    tray.refreshMenu()
    check tray.picture == nil
    check tray.images == nil
    check tray.imageIndex == -1
    check tray.popupMenu == nil
    check tray.resolvedImage == nil
    check not tray.visible

suite "TrayIcon links live StatusNotifierItem":
  test "in-memory icons, live ImageList updates, PopupMenu AboutToShow/actions and direct click":
    Application.init()
    let f = newForm()
    defer: f.free()
    f.show()

    let il = newImageList(16, 16)
    let img0 = newImage(16, 16, rgb(10, 200, 30))
    let img1 = newImage(16, 16, rgb(200, 30, 10))
    let pic = newImage(8, 8, rgb(40, 80, 240))
    il.add(img0)

    let acts = newActionList(f)
    acts.images = il
    var toggleRuns = 0
    var updateRuns = 0
    let actToggle = newAction(acts, "&Mute")
    actToggle.autoCheck = true
    actToggle.imageIndex = 0
    actToggle.onExecute = proc(a: Action) = inc toggleRuns
    actToggle.onUpdate = proc(a: Action) =
      inc updateRuns
      if updateRuns == 1:
        a.caption = "&Muted Ready"

    let fallbackPng = writeTestPng("live_fallback.png", 12, 12, rgb(90, 90, 90))
    defer: removeFile(fallbackPng)

    let pm = newPopupMenu(f)
    var popupOpens = 0
    var radioClicks = 0
    let mToggle = pm.addItem("")
    mToggle.action = actToggle
    pm.addSeparator()
    let mRadioA = pm.addItem("Choice &1", proc(s: MenuItem) = inc radioClicks)
    mRadioA.radioItem = true
    mRadioA.groupIndex = 1
    mRadioA.checked = true
    let mRadioB = pm.addItem("Choice &2", proc(s: MenuItem) = inc radioClicks)
    mRadioB.radioItem = true
    mRadioB.groupIndex = 1
    pm.onPopup = proc(sender: PopupMenu) =
      inc popupOpens
      mRadioA.caption = "Choice &1 (" & $popupOpens & ")"

    var directClicks = 0
    let tray = newTrayIcon(f, tooltip = "LiveLinks", iconPath = fallbackPng)
    tray.onClick = proc() = inc directClicks
    tray.picture = pic
    tray.images = il
    tray.popupMenu = pm
    tray.visible = true
    let name = tray.sniBusName
    when defined(requireSessionBus):
      require name.len > 0 and findExe("gdbus").len > 0
    if name.len == 0 or findExe("gdbus").len == 0:
      skip()
    else:
      const
        item = "/StatusNotifierItem"
        menu = "/MenuBar"
        props = "org.freedesktop.DBus.Properties."

      # In-memory `picture` is exported as 8x8 IconPixmap with empty IconName.
      let picProp = call(name, item, props & "Get", "org.kde.StatusNotifierItem", "IconPixmap")
      check picProp.code == 0
      check "(8, 8," in picProp.output

      # Selecting a valid index switches live to ImageList[0] (16x16).
      tray.imageIndex = 0
      let ilProp = call(name, item, props & "Get", "org.kde.StatusNotifierItem", "IconPixmap")
      check ilProp.code == 0
      check "(16, 16," in ilProp.output

      # Mutating ImageList[0] updates IconPixmap live.
      il[0] = img1
      let ilProp2 = call(name, item, props & "Get", "org.kde.StatusNotifierItem", "IconPixmap")
      check ilProp2.code == 0
      check ilProp2.output != ilProp.output

      # Setting imageIndex = -1 falls back live to iconPath (12x12).
      tray.picture = nil
      tray.imageIndex = -1
      let fbProp = call(name, item, props & "Get", "org.kde.StatusNotifierItem", "IconPixmap")
      check fbProp.code == 0
      check "(12, 12," in fbProp.output

      # AboutToShow runs Action.onUpdate + PopupMenu.onPopup and reports update.
      let ats = call(name, menu, "com.canonical.dbusmenu.AboutToShow", "0")
      check ats.code == 0
      check "true" in ats.output
      check popupOpens >= 1
      check updateRuns >= 1

      let layout = call(name, menu, "com.canonical.dbusmenu.GetLayout", "0", "int32 -1", "[]")
      check layout.code == 0
      check "'Muted Ready'" in layout.output
      check "'Choice 1 (1)'" in layout.output
      check IconDataPrefix in layout.output
      check "'toggle-type': <'checkmark'>" in layout.output
      check "'toggle-type': <'radio'>" in layout.output

      # Clicking adapted Action item and radio item over D-Bus works end-to-end.
      check call(name, menu, "com.canonical.dbusmenu.Event", $tray.items[0].itemId,
                 "clicked", "<0>", "0").code == 0
      check toggleRuns == 1
      check actToggle.checked
      check call(name, menu, "com.canonical.dbusmenu.Event", $tray.items[3].itemId,
                 "clicked", "<0>", "0").code == 0
      check radioClicks == 1
      check mRadioB.checked and not mRadioA.checked

      # Linux-only direct left click still works.
      check call(name, item, "org.kde.StatusNotifierItem.Activate", "0", "0").code == 0
      check directClicks == 1
