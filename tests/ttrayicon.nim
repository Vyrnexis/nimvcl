## Unit tests for `nimvcl/controls/trayicon`.
## Headless-safe: does not require a desktop system tray daemon. The live
## StatusNotifierItem suite is skipped without a tray host or `gdbus`.

import std/[unittest, typedthreads, os, osproc, streams, strutils, monotimes, times]
import nimvcl/core/[component, application]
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

suite "TrayIcon":
  setup:
    Application.init()

  test "construction, ownership, tooltip and iconPath":
    let owner = newComponent()
    let tray = newTrayIcon(owner, tooltip = "AppGlider", iconPath = "/tmp/none.png")
    check tray.owner == owner
    check owner.componentCount == 1
    check tray.tooltip == "AppGlider"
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
    tray.addSeparator()
    tray.clearMenu()
    tray.show()
    tray.hide()
    tray.poll()
    check not tray.available
    tray.destroy()

suite "StatusNotifierItem helpers":
  test "ARGB byte order":
    check argbFromRgba([1'u8, 2, 3, 4, 5, 6, 7, 8]) == @[4'u8, 1, 2, 3, 8, 5, 6, 7]

  test "downscaling ignores the color of transparent pixels":
    let src = [200'u8, 100, 50, 255,  0, 0, 0, 0,
               200'u8, 100, 50, 255,  0, 0, 0, 0]
    check scaleRgba(src, 2, 2, 1, 1) == @[200'u8, 100, 50, 127]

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
    tray.show()
    defer: tray.destroy()
    let name = tray.sniBusName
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
      let layout = call(name, menu, "com.canonical.dbusmenu.GetLayout", "0", "int32 -1", "[]")
      check layout.code == 0
      check "'children-display': <'submenu'>" in layout.output
      check "'Open__file'" in layout.output
      check "'separator'" in layout.output
      check "'Quit'" in layout.output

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
