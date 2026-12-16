## Headless unit tests for the SDL3 stale text & IME event guard.

import std/unittest
import sdl3 except Color, Cursor
import nimvcl
import nimvcl/core/input
import nimvcl/platform/events

suite "stale text & IME event guard":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "isTextControlEvent and isStaleTextControlEvent on PlatformEvent and SDL Event":
    let focusAt = 1000'u64

    for kind in [ekKeyDown, ekKeyUp, ekTextInput, ekTextEditing]:
      let pe = PlatformEvent(kind: kind, timestamp: 1000'u64)
      check isTextControlEvent(pe)
      check isStaleTextControlEvent(pe, focusAt)
      check isStaleTextControlEvent(PlatformEvent(kind: kind, timestamp: 999'u64), focusAt)
      check not isStaleTextControlEvent(PlatformEvent(kind: kind, timestamp: 1001'u64), focusAt)
      check not isStaleTextControlEvent(PlatformEvent(kind: kind, timestamp: 0'u64), focusAt)
      check not isStaleTextControlEvent(pe, 0'u64)

    for kind in [ekMouseMove, ekMouseDown, ekMouseUp, ekMouseWheel]:
      let pe = PlatformEvent(kind: kind, timestamp: 500'u64)
      check not isTextControlEvent(pe)
      check not isStaleTextControlEvent(pe, focusAt)

    var sdlKey: Event
    sdlKey.key.`type` = EVENT_KEY_DOWN
    sdlKey.key.timestamp = 900'u64
    sdlKey.key.key = Keycode(ord('a'))
    check isTextControlEvent(sdlKey)
    check isStaleTextControlEvent(sdlKey, focusAt)
    let translated = translate(sdlKey)
    check translated.timestamp == 900'u64
    check isStaleTextControlEvent(translated, focusAt)

    sdlKey.key.timestamp = 0'u64
    check not isStaleTextControlEvent(sdlKey, focusAt)

    var sdlMouse: Event
    sdlMouse.button.`type` = EVENT_MOUSE_BUTTON_DOWN
    sdlMouse.button.timestamp = 900'u64
    check not isTextControlEvent(sdlMouse)
    check not isStaleTextControlEvent(sdlMouse, focusAt)

  test "mouse focus switch drops stale text/key/IME events and delivers newer ones":
    let f = newForm(nil, 400, 200)
    f.show()

    let e1 = newEdit(f, "", 10, 10, 160)
    e1.setBounds(10, 10, 160, 28)
    let e2 = newEdit(f, "", 10, 60, 160)
    e2.setBounds(10, 60, 160, 28)

    var keyDowns = 0
    var keyUps = 0
    e2.onKeyDown = proc(sender: Control, key: var Key, shift: ShiftState) =
      inc keyDowns
    e2.onKeyUp = proc(sender: Control, key: var Key, shift: ShiftState) =
      inc keyUps

    e1.setFocus()
    check e1.focused

    # Click on e2 at timestamp 2000 -> focus switches to e2 and records focusChangedAt = 2000.
    Application.dispatch(PlatformEvent(
      kind: ekMouseDown, windowId: f.win.id, x: 20, y: 70,
      button: mbLeft, clicks: 1, timestamp: 2000'u64))
    Application.dispatch(PlatformEvent(
      kind: ekMouseUp, windowId: f.win.id, x: 20, y: 70,
      button: mbLeft, clicks: 1, timestamp: 2000'u64))
    check e2.focused
    check f.ui.focusChangedAt == 2000'u64

    # Stale events (<= 2000) must be dropped.
    Application.dispatch(PlatformEvent(
      kind: ekKeyDown, windowId: f.win.id, key: 'a'.key, timestamp: 1999'u64))
    Application.dispatch(PlatformEvent(
      kind: ekKeyUp, windowId: f.win.id, key: 'a'.key, timestamp: 2000'u64))
    Application.dispatch(PlatformEvent(
      kind: ekTextInput, windowId: f.win.id, text: "stale", timestamp: 2000'u64))
    Application.dispatch(PlatformEvent(
      kind: ekTextEditing, windowId: f.win.id, text: "ime", editStart: 0, editLength: 3,
      timestamp: 1995'u64))

    check e2.text == ""
    check keyDowns == 0
    check keyUps == 0

    # Newer events (> 2000) must be delivered normally.
    Application.dispatch(PlatformEvent(
      kind: ekKeyDown, windowId: f.win.id, key: 'b'.key, timestamp: 2001'u64))
    Application.dispatch(PlatformEvent(
      kind: ekKeyUp, windowId: f.win.id, key: 'b'.key, timestamp: 2002'u64))
    Application.dispatch(PlatformEvent(
      kind: ekTextInput, windowId: f.win.id, text: "fresh", timestamp: 2003'u64))

    check e2.text == "fresh"
    check keyDowns == 1
    check keyUps == 1

  test "tab focus switch and explicit focusControl timestamp guard stale text":
    let f = newForm(nil, 400, 200)
    f.show()

    let e1 = newEdit(f, "", 10, 10, 160)
    e1.setBounds(10, 10, 160, 28)
    let e2 = newEdit(f, "", 10, 60, 160)
    e2.setBounds(10, 60, 160, 28)

    f.ui.focusControl(e1, changedAt = 1000'u64)
    # Tab keyDown at timestamp 3000 (> 1000) switches focus to e2.
    Application.dispatch(PlatformEvent(
      kind: ekKeyDown, windowId: f.win.id, key: keyTab, timestamp: 3000'u64))
    check e2.focused
    check f.ui.focusChangedAt == 3000'u64

    # Stale text input from before/at the Tab switch is dropped.
    Application.dispatch(PlatformEvent(
      kind: ekTextInput, windowId: f.win.id, text: "leak", timestamp: 3000'u64))
    check e2.text == ""

    # Programmatic focusControl with explicit timestamp for deterministic testing.
    f.ui.focusControl(e1, changedAt = 4000'u64)
    check e1.focused
    check f.ui.focusChangedAt == 4000'u64

    Application.dispatch(PlatformEvent(
      kind: ekTextInput, windowId: f.win.id, text: "old", timestamp: 4000'u64))
    check e1.text == ""

    Application.dispatch(PlatformEvent(
      kind: ekTextInput, windowId: f.win.id, text: "ok", timestamp: 4001'u64))
    check e1.text == "ok"

  test "keys with a frozen timestamp still arrive after a focus change":
    # SDL3 on Wayland with an input method can stamp every key event alike.
    let f = newForm(nil, 400, 200)
    f.show()
    let e1 = newEdit(f, "", 10, 10, 160)
    e1.setBounds(10, 10, 160, 28)
    let e2 = newEdit(f, "", 10, 60, 160)
    e2.setBounds(10, 60, 160, 28)
    var keyDowns = 0
    e2.onKeyDown = proc(sender: Control, key: var Key, shift: ShiftState) =
      inc keyDowns

    f.ui.focusControl(e1, changedAt = 1000'u64)
    Application.dispatch(PlatformEvent(
      kind: ekKeyDown, windowId: f.win.id, key: 'a'.key, timestamp: 1500'u64))
    # focus moves later in time (a timer, say), then more keys come, all at 1500
    f.ui.focusControl(e2, changedAt = 5000'u64)
    for k in ['b'.key, keyBackspace, keyEnter]:
      Application.dispatch(PlatformEvent(
        kind: ekKeyDown, windowId: f.win.id, key: k, timestamp: 1500'u64))
    check keyDowns == 3

    # a focus change caused by such a key is stamped with the current time, so
    # text of the same key press, queued before it, is still dropped
    Application.dispatch(PlatformEvent(
      kind: ekKeyDown, windowId: f.win.id, key: keyTab, shift: {ssShift}, timestamp: 1500'u64))
    check e1.focused
    check f.ui.focusChangedAt > 5000'u64
    Application.dispatch(PlatformEvent(
      kind: ekTextInput, windowId: f.win.id, text: "leak", timestamp: 5001'u64))
    check e1.text == ""
