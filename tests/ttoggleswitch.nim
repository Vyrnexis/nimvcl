## ToggleSwitch, Control/Button onPaint, Application.appId/stayAliveWhenHidden,
## and Form.bringToFront tests.

import std/[unittest, os]
import nimvcl
import nimvcl/controls/toggleswitch

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          clicks = 1, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))
proc click(f: Form, x, y: float32) =
  f.feed(ekMouseDown, x, y)
  f.feed(ekMouseUp, x, y)
proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k,
                                     shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: k,
                                     shift: shift))

proc newShown(w = 400'f32, h = 300'f32): Form =
  result = newForm(nil, w, h)
  result.show()

form SwitchDemoForm:
  width = 300
  height = 160
  ToggleSwitch sw:
    caption = "Enable feature"
    checked = true
    left = 12
    top = 12

suite "ToggleSwitch":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "click, Space, and Enter toggle checked and fire onChange":
    let f = newShown()
    let sw = newToggleSwitch(f, "Dark mode", false, 10, 10)
    var changes = 0
    sw.onChange = proc(s: Control) = inc changes
    check not sw.checked
    check sw.canFocus and sw.tabStop

    f.click(20, 20)
    check sw.checked and changes == 1
    check sw.focused

    f.tap(keySpace)
    check not sw.checked and changes == 2

    f.tap(keyEnter)
    check sw.checked and changes == 3

    sw.checked = true
    check changes == 3
    sw.checked = false
    check changes == 4

  test "disabled toggle switch ignores input":
    let f = newShown()
    let sw = newToggleSwitch(f, "Locked", false, 10, 10)
    var changes = 0
    sw.onChange = proc(s: Control) = inc changes
    sw.enabled = false
    check not sw.canFocus
    f.click(20, 20)
    check not sw.checked and changes == 0

  test "paints in both light and dark themes and works with form macro":
    let f = newSwitchDemoForm()
    f.show()
    check f.sw.checked
    check f.sw.caption == "Enable feature"
    f.activeControl = f.sw
    for t in [themeLight(), themeDark()]:
      f.theme = t
      check f.paintIfDirty()

suite "core fixes":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    Application.stayAliveWhenHidden = false
    for f in openForms(): f.freeWindow()

  test "base Control.paint and Button.paint invoke onPaint once":
    let f = newShown()
    let c = newControl(f)
    c.setBounds(10, 10, 50, 30)
    f.insertControl c
    var cCalls = 0
    c.onPaint = proc(s: Control, canvas: Canvas) = inc cCalls

    let b = newButton(f, "Icon", 80, 10, 80, 28)
    var bCalls = 0
    b.onPaint = proc(s: Control, canvas: Canvas) = inc bCalls

    check f.paintIfDirty()
    check cCalls == 1
    check bCalls == 1

  test "Application.appId and stayAliveWhenHidden":
    Application.appId = "org.example.nimvcltest"
    check Application.appId == "org.example.nimvcltest"
    Application.stayAliveWhenHidden = true
    check Application.stayAliveWhenHidden
    Application.stayAliveWhenHidden = false

  test "closing the main form hides it when it stays alive, a quit request ends the app":
    let f = newShown()
    Application.mainForm = f
    defer: Application.mainForm = nil
    Application.stayAliveWhenHidden = true
    # The close box only hides the form while the app stays alive (a tray app).
    Application.dispatch(PlatformEvent(kind: ekWindowClose, windowId: f.win.id))
    check not f.visible
    check not Application.terminated
    # SIGTERM / SIGINT arrive as a quit request: the app ends, the setting is not
    # changed for later, and onClose still runs.
    f.show()
    var closed = 0
    f.onClose = proc(s: Form, action: var CloseAction) = inc closed
    Application.dispatch(PlatformEvent(kind: ekQuit))
    check closed == 1
    check Application.terminated
    Application.init()  # clears the pending terminate

  test "a quit request that onCloseQuery refuses keeps the app and its setting":
    let f = newShown()
    Application.mainForm = f
    defer: Application.mainForm = nil
    Application.stayAliveWhenHidden = true
    f.onCloseQuery = proc(s: Form, can: var bool) = can = false
    Application.dispatch(PlatformEvent(kind: ekQuit))
    check f.visible
    check not Application.terminated
    check Application.stayAliveWhenHidden

  test "a quit request during a modal state waits, then runs the close query once":
    let f = newShown()
    Application.mainForm = f
    defer: Application.mainForm = nil
    var queries = 0
    f.onCloseQuery = proc(s: Form, can: var bool) =
      inc queries
      can = false
    beginModalState()
    Application.dispatch(PlatformEvent(kind: ekQuit))
    check queries == 0
    check not Application.terminated
    Application.processMessages(0)        # still modal: nothing happens
    check queries == 0
    endModalState()
    Application.processMessages(0)
    check queries == 1                    # vetoed: app keeps running
    check f.visible
    check not Application.terminated
    Application.processMessages(0)
    check queries == 1                    # asked once only

  test "beginModalState rolls the input gate back when its setup raises":
    let f = newShown()
    let saved = closePopupsProc
    closePopupsProc = proc(f: Form) = raise newException(ValueError, "boom")
    defer: closePopupsProc = saved
    expect ValueError: beginModalState()
    check f.acceptsInput
    check not modalActive()

  test "Form.bringToFront shows hidden form and restores XDG_ACTIVATION_TOKEN":
    let f = newForm(nil, 200, 120)
    check not f.visible
    let hadPrev = existsEnv("XDG_ACTIVATION_TOKEN")
    let prev = if hadPrev: getEnv("XDG_ACTIVATION_TOKEN") else: ""
    delEnv("XDG_ACTIVATION_TOKEN")
    f.bringToFront("test-token-123")
    check f.visible and f.hasWindow
    check not existsEnv("XDG_ACTIVATION_TOKEN")

    putEnv("XDG_ACTIVATION_TOKEN", "orig-token")
    f.hide()
    check not f.visible
    f.bringToFront("temp-token")
    check f.visible
    check getEnv("XDG_ACTIVATION_TOKEN") == "orig-token"

    if hadPrev: putEnv("XDG_ACTIVATION_TOKEN", prev)
    else: delEnv("XDG_ACTIVATION_TOKEN")
