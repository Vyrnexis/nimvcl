## Unit tests for `nimvcl/controls/trayicon`.
## Headless-safe: does not require a desktop system tray daemon. The live
## StatusNotifierItem suite is skipped without a tray host or `gdbus`.

import std/[unittest, typedthreads, os, osproc, streams, strutils, monotimes, times]
from sdl3_image import nil
import nimvcl/core/[component, application]
import nimvcl/graphics/[color, image]
import nimvcl/platform/sni
import nimvcl/controls/trayicon

proc gdbus(args: openArray[string]): tuple[code: int, output: string] =
  ## Runs `gdbus call` while the application loop answers it.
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

proc writeTestPng(name: string, width, height: int): string =
  ## Writes a solid-color PNG into the temp directory and returns its path.
  result = getTempDir() / ("nimvcl_" & $getCurrentProcessId() & "_" & name)
  let img = newImage(width, height, rgb(200, 100, 50))
  doAssert sdl3_image.savePNG(img.surface, result.cstring)

suite "TrayIcon":
  setup:
    Application.init()

  test "construction, ownership, tooltip and iconPath":
    let owner = newComponent()
    let tray = newTrayIcon(owner, tooltip = "Sample App", iconPath = "/tmp/none.png")
    check tray.owner == owner
    check owner.componentCount == 1
    check tray.tooltip == "Sample App"
    check tray.iconPath == "/tmp/none.png"
    check not tray.visible
    check tray.items.len == 0

    tray.setTooltip("Updated Tooltip")
    check tray.tooltip == "Updated Tooltip"

    tray.setIcon("/tmp/other.svg")
    check tray.iconPath == "/tmp/other.svg"

    tray.destroy()
    check tray.owner == nil
    check owner.componentCount == 0

  test "menu building, separators, item mutation, and clearMenu":
    let tray = newTrayIcon(tooltip = "MenuTest")
    let openItem = tray.addItem("Open", proc() = discard)
    tray.addSeparator()
    let quitItem = tray.addItem("Quit", proc() = discard, enabled = false)

    check tray.items.len == 3
    check openItem.caption == "Open"
    check openItem.enabled
    check not openItem.isSeparator
    check openItem.itemId > 0

    check tray.items[1].isSeparator

    check quitItem.caption == "Quit"
    check not quitItem.enabled
    check not quitItem.isSeparator

    quitItem.setEnabled(true)
    check quitItem.enabled
    quitItem.setCaption("Exit")
    check quitItem.caption == "Exit"
    quitItem.setChecked(true)
    check quitItem.checked

    tray.clearMenu()
    check tray.items.len == 0
    check openItem.itemId == 0
    check quitItem.itemId == 0

    tray.destroy()

  test "callback dispatch marshals via runOnUi onto UI thread":
    let uiThread = getThreadId()
    var clicks: seq[string]
    var callbackThread = 0

    let tray = newTrayIcon(tooltip = "DispatchTest")
    let itemA = tray.addItem("Action A", proc() =
      callbackThread = getThreadId()
      clicks.add("A")
    )
    let itemDisabled = tray.addItem("Disabled", proc() =
      clicks.add("DISABLED")
    , enabled = false)
    let itemNil = tray.addItem("NoHandler", nil)

    # Simulate click from a background thread (like GTK/SDL tray thread)
    proc worker(id: int) {.thread.} =
      runOnUi(id, dispatchTrayItem)

    var th: Thread[int]
    createThread(th, worker, itemA.itemId)
    joinThread(th)

    # Simulate clicks via raw cdecl callback seam
    itemDisabled.simulateClick()
    itemNil.simulateClick()

    # Nothing has run yet until the UI loop pumps queued jobs
    check clicks.len == 0

    Application.processMessages(0)
    check clicks == @["A"]
    check callbackThread == uiThread

    tray.destroy()

  test "submenus: children, click dispatch and clearChildren":
    var clicks: seq[string]
    let tray = newTrayIcon()
    let recent = tray.addSubmenu("Recent")
    let first = tray.addItem(recent, "First", proc() = clicks.add("first"))
    tray.addSeparator(recent)
    let second = tray.addItem(recent, "Second", proc() = clicks.add("second"),
                              enabled = false)

    check tray.items == @[recent]
    check recent.isSubmenu
    check recent.itemId > 0
    check recent.children.len == 3
    check recent.children[1].isSeparator
    check first.itemId != second.itemId

    first.simulateClick()
    second.simulateClick()
    Application.processMessages(0)
    check clicks == @["first"]

    # Only submenus accept children.
    let plain = tray.addItem("Plain", nil)
    check tray.addItem(plain, "x", nil) == nil
    tray.addSeparator(plain)
    check plain.children.len == 0

    first.simulateClick()
    tray.clearChildren(recent)
    Application.processMessages(0)
    check clicks == @["first"]
    check recent.children.len == 0
    check first.itemId == 0
    check tray.addItem(recent, "Again", nil) != nil

    tray.clearMenu()
    check recent.itemId == 0
    check recent.children.len == 0
    check tray.addItem(recent, "Gone", nil) == nil
    tray.destroy()

  test "menu item icons: add, change and remove":
    let png = writeTestPng("item.png", 16, 16)
    defer: removeFile(png)
    let tray = newTrayIcon()
    let plain = tray.addItem("Plain", nil)
    let item = tray.addItem("Icon", nil, iconPath = png)
    let menu = tray.addSubmenu("Menu", iconPath = png)
    let child = tray.addItem(menu, "Child", nil, iconPath = png)
    check plain.iconPath == ""
    check item.iconPath == png
    check menu.iconPath == png
    check child.iconPath == png
    plain.setIcon(png)
    check plain.iconPath == png
    plain.setIcon("")
    check plain.iconPath == ""
    tray.addSeparator()
    tray.items[^1].setIcon(png)
    check tray.items[^1].iconPath == ""
    tray.destroy()

  test "stale callback after clearMenu or destroy is safely ignored":
    var fired = false
    let tray = newTrayIcon()
    let item = tray.addItem("Transient", proc() = fired = true)
    item.simulateClick()
    # Clear before UI loop processes the queued click
    tray.clearMenu()
    Application.processMessages(0)
    check not fired

    let item2 = tray.addItem("Transient2", proc() = fired = true)
    item2.simulateClick()
    tray.destroy()
    Application.processMessages(0)
    check not fired

  test "show, hide, destroy idempotence, and releaseResources":
    let owner = newComponent()
    let tray = newTrayIcon(owner, tooltip = "Lifecycle")
    discard tray.addItem("One", proc() = discard)
    tray.addSeparator()
    discard tray.addItem("Two", proc() = discard)

    # Headless-safe show/hide: preserves menu items across hide
    check not tray.available
    tray.show()
    check tray.available == tray.visible
    tray.show()
    tray.hide()
    check not tray.visible
    check not tray.available
    check tray.sniBusName == ""
    check tray.componentCount == 0      # the poll timer is gone
    check tray.items.len == 3

    # releaseResources cleans up like destroy
    tray.releaseResources()
    check tray.items.len == 0
    check tray.owner == nil
    check owner.componentCount == 0

    # Repeated destroy is idempotent
    tray.destroy()
    tray.destroy()

  test "nil TrayIcon operations are safe no-ops":
    var tray: TrayIcon = nil
    tray.setTooltip("x")
    tray.setIcon("y")
    check tray.addItem("z", nil) == nil
    check tray.addSubmenu("z") == nil
    check tray.addItem(TrayMenuItem(nil), "z", nil) == nil
    TrayMenuItem(nil).setIcon("y")
    check TrayMenuItem(nil).iconPath == ""
    tray.addSeparator()
    tray.addSeparator(TrayMenuItem(nil))
    tray.clearChildren(nil)
    tray.clearMenu()
    tray.show()
    tray.hide()
    tray.poll()
    check not tray.available
    tray.destroy()

suite "StatusNotifierItem helpers":
  test "GetLayout depth: negative means unlimited, no overflow":
    check layoutDepth(-1) == -1
    check layoutDepth(low(int32)) == -1
    check layoutDepth(0) == 0
    check layoutDepth(3) == 3
    check layoutDepth(high(int32)) == high(int32)

  test "GetGroupProperties ids are deduplicated and validated":
    let items = @[SniMenuItem(id: 1, label: "a"),
                  SniMenuItem(id: 2, label: "b",
                              children: @[SniMenuItem(id: 3, label: "c")])]
    check groupIds(items, @[]) == @[0'i32, 1, 2, 3]
    check groupIds(items, @[2'i32, 2, 2, 99, 0, 0, 3, 2]) == @[2'i32, 0, 3]
    var flood: seq[int32]
    for _ in 1 .. 100_000: flood.add 1'i32
    check groupIds(items, flood) == @[1'i32]
    # the same id twice in a menu is one answer
    check groupIds(@[SniMenuItem(id: 1, children: @[SniMenuItem(id: 1)])], @[]) == @[0'i32, 1]

  test "GetGroupProperties reply size is projected":
    var big = SniMenuItem(id: 1, label: "x")
    big.iconPng = newSeq[byte](1024 * 1024)
    let items = @[big]
    check groupReplyEstimate(items, @[1'i32]) > 1024 * 1024
    check groupReplyEstimate(items, @[0'i32]) < 1024
    check groupReplyEstimate(items, @[1'i32, 1, 1, 1, 1]) > 4 * 1024 * 1024

  test "ARGB byte order":
    check argbFromRgba([1'u8, 2, 3, 4, 5, 6, 7, 8]) == @[4'u8, 1, 2, 3, 8, 5, 6, 7]

  test "scaledImage fits within maxDim and keeps small images":
    let big = newImage(1024, 512, rgb(200, 100, 50))
    big.source = "big.png"
    let small = scaledImage(big, 64)
    check (small.width, small.height) == (64, 32)
    check small.source == "big.png"
    check small.getPixel(31, 15) == rgb(200, 100, 50)
    check (big.width, big.height) == (1024, 512)
    check big.getPixel(0, 0) == rgb(200, 100, 50)
    check scaledImage(small, 64) == small
    let thin = scaledImage(newImage(300, 1), 26)
    check (thin.width, thin.height) == (26, 1)

  test "scaledImage averages fine detail instead of aliasing":
    let checker = newImage(256, 256, rgb(0, 0, 0))
    for y in 0 ..< 256:
      for x in 0 ..< 256:
        if (x + y) mod 2 == 0: checker.setPixel(x, y, rgb(255, 255, 255))
    let small = scaledImage(checker, 48)
    for y in 0 ..< small.height:
      for x in 0 ..< small.width:
        check abs(small.getPixel(x, y).r.int - 128) <= 3

  test "downscaling ignores the color of transparent pixels":
    let src = [200'u8, 100, 50, 255,  0, 0, 0, 0,
               200'u8, 100, 50, 255,  0, 0, 0, 0]
    let px = scaledImage(imageFromRgba(2, 2, src), 1).getPixel(0, 0)
    check abs(px.r.int - 200) <= 2
    check abs(px.g.int - 100) <= 2
    check abs(px.b.int - 50) <= 2
    check abs(px.a.int - 127) <= 1

  test "menu icons are encoded as scaled PNG data":
    let png = writeTestPng("big.png", 128, 64)
    defer: removeFile(png)
    let data = loadMenuIconPng(png)
    require data.len > PngMagic.len
    check cast[string](data).startsWith(PngMagic)
    let img = imageFromMemory(data)
    check (img.width, img.height) == (32, 16)
    check img.getPixel(5, 5) == rgb(200, 100, 50)
    check imageFromMemory(loadMenuIconPng(png, 8)).width == 8

  test "unreadable menu icons give no data":
    check loadMenuIconPng("").len == 0
    check loadMenuIconPng("/nonexistent.png").len == 0
    let bad = getTempDir() / ("nimvcl_" & $getCurrentProcessId() & "_bad.png")
    writeFile(bad, "not an image")
    defer: removeFile(bad)
    check loadMenuIconPng(bad).len == 0

  test "missing icons give no pixmaps; nil Sni is inert":
    check loadSniPixmaps("").len == 0
    check loadSniPixmaps("/nonexistent.png").len == 0
    var s: Sni = nil
    s.setTitle("x")
    s.setItems(@[])
    s.poll()
    s.close()
    check s.busName == ""

suite "StatusNotifierItem live":
  test "registration, properties, layout, activate and menu events":
    Application.init()
    var activated, opened = 0
    let tray = newTrayIcon(tooltip = "nimvcl tray test")
    tray.onClick = proc () = inc activated
    let openItem = tray.addItem("Open_file", proc () = inc opened)
    tray.addSeparator()
    let quitItem = tray.addItem("Quit", nil, enabled = false)
    var picked = 0
    let more = tray.addSubmenu("More")
    let nested = tray.addItem(more, "Nested", proc () = inc picked)
    let empty = tray.addSubmenu("Empty")
    tray.show()
    defer: tray.destroy()
    let name = tray.sniBusName
    when defined(requireSessionBus):
      require name.len > 0 and findExe("gdbus").len > 0
    if name.len == 0 or findExe("gdbus").len == 0:
      skip()
    else:
      check tray.available
      check name.startsWith("org.kde.StatusNotifierItem-")
      const
        item = "/StatusNotifierItem"
        menu = "/MenuBar"
        props = "org.freedesktop.DBus.Properties."

      let registered = call("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
        props & "Get", "org.kde.StatusNotifierWatcher", "RegisteredStatusNotifierItems")
      check name in registered.output

      let all = call(name, item, props & "GetAll", "org.kde.StatusNotifierItem")
      check all.code == 0
      check "'Title': <'nimvcl tray test'>" in all.output
      check "'ItemIsMenu': <false>" in all.output
      check "objectpath '/MenuBar'" in all.output

      check call(name, menu, props & "GetAll", "com.canonical.dbusmenu").output.contains(
        "'Version': <uint32 3>")
      let invalid = call(name, menu, "com.canonical.dbusmenu.GetLayout", "2147483647", "0", "[]")
      check invalid.code != 0 and "InvalidArgs" in invalid.output
      let layout = call(name, menu, "com.canonical.dbusmenu.GetLayout", "0", "int32 -1", "[]")
      check layout.code == 0
      check "'children-display': <'submenu'>" in layout.output
      check "'Open__file'" in layout.output
      check "'separator'" in layout.output
      check "'Quit'" in layout.output

      check "'More'" in layout.output
      check "'Nested'" in layout.output
      # The root and both submenus announce their children.
      check layout.output.count("'children-display': <'submenu'>") == 3
      check "'Nested'" notin call(name, menu, "com.canonical.dbusmenu.GetLayout",
        "0", "int32 1", "[]").output
      let sub = call(name, menu, "com.canonical.dbusmenu.GetLayout",
        $more.itemId, "int32 -1", "[]")
      check sub.code == 0
      check "'Nested'" in sub.output
      check "'Quit'" notin sub.output
      check "'Nested'" in call(name, menu, "com.canonical.dbusmenu.GetGroupProperties",
        "[" & $nested.itemId & "]", "[]").output
      check call(name, menu, "com.canonical.dbusmenu.Event", $nested.itemId,
                 "clicked", "<0>", "0").code == 0
      check picked == 1

      # `icon-data` is sent only for the items that have an icon.
      check "icon-data" notin layout.output
      let png = writeTestPng("live.png", 16, 16)
      defer: removeFile(png)
      proc groupProps(id: int): string =
        call(name, menu, "com.canonical.dbusmenu.GetGroupProperties",
             "[" & $id & "]", "[]").output
      openItem.setIcon(png)
      let withIcon = call(name, menu, "com.canonical.dbusmenu.GetLayout",
        "0", "int32 -1", "[]")
      check withIcon.output.count(IconDataPrefix) == 1
      check IconDataPrefix in groupProps(openItem.itemId)
      let prop = call(name, menu, "com.canonical.dbusmenu.GetProperty",
        $openItem.itemId, "icon-data")
      check prop.code == 0
      check "0x89, 0x50, 0x4e, 0x47" in prop.output
      let pictured = tray.addItem(more, "Pictured", nil, iconPath = png)
      check IconDataPrefix in groupProps(pictured.itemId)
      openItem.setIcon("")
      check "icon-data" notin groupProps(openItem.itemId)

      tray.addItem(empty, "Late", nil)
      check "'Late'" in call(name, menu, "com.canonical.dbusmenu.GetLayout",
        $empty.itemId, "int32 -1", "[]").output
      tray.clearChildren(more)
      check "'Nested'" notin call(name, menu, "com.canonical.dbusmenu.GetLayout",
        "0", "int32 -1", "[]").output

      quitItem.setCaption("Exit")
      check "'Exit'" in call(name, menu, "com.canonical.dbusmenu.GetGroupProperties",
        "[" & $quitItem.itemId & "]", "[]").output

      check call(name, item, "org.kde.StatusNotifierItem.Activate", "0", "0").code == 0
      check activated == 1

      for id in [openItem.itemId, quitItem.itemId]:
        check call(name, menu, "com.canonical.dbusmenu.Event", $id, "clicked",
                   "<0>", "0").code == 0
      check opened == 1
      check call(name, menu, "com.canonical.dbusmenu.EventGroup",
        "[(" & $openItem.itemId & ", 'clicked', <0>, uint32 0)]").code == 0
      check opened == 2
      check "false" in call(name, menu, "com.canonical.dbusmenu.AboutToShow", "0").output
      check call(name, item, "org.freedesktop.DBus.Introspectable.Introspect").code == 0
      check call(name, item, "org.kde.StatusNotifierItem.Nope").code != 0

      tray.hide()
      check not tray.available
      check name notin call("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
        props & "Get", "org.kde.StatusNotifierWatcher",
        "RegisteredStatusNotifierItems").output

  when defined(requireSessionBus) and defined(nimvclDbusTest):
    test "SNI reports degraded watcher tracking when AddMatch fails":
      failWatcherMatch = true
      let degraded = newSni("degraded-id", "Degraded")
      failWatcherMatch = false
      require degraded != nil
      defer: degraded.close()
      check degraded.busName.len > 0
      check not degraded.watcherTrackingActive
      degraded.close()
      check not degraded.watcherTrackingActive

      let healthy = newSni("healthy-id", "Healthy")
      require healthy != nil
      defer: healthy.close()
      check healthy.watcherTrackingActive
      healthy.close()
      check not healthy.watcherTrackingActive
