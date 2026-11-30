## Unit tests for `nimvcl/controls/trayicon`.
## Headless-safe: does not require a desktop system tray daemon.

import std/[unittest, typedthreads]
import nimvcl/core/[component, application]
import nimvcl/controls/trayicon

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
    tray.show()
    tray.hide()
    check not tray.visible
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
    tray.destroy()
