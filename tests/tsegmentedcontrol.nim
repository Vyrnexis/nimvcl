## SegmentedControl unit tests.

import std/unittest
import nimvcl
import nimvcl/controls/segmentedcontrol

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          clicks = 1, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))
proc moveTo(f: Form, x, y: float32) = f.feed(ekMouseMove, x, y)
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

form SegDemoForm:
  width = 320
  height = 120
  SegmentedControl seg:
    items = @["Day", "Week", "Month"]
    itemIndex = 1
    left = 10
    top = 10
    width = 240
    height = 30

suite "SegmentedControl":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "mouse click selects segment and fires onChange":
    let f = newShown()
    let sc = newSegmentedControl(f, @["One", "Two", "Three"], 0, 10, 10, 240, 30)
    var changes = 0
    sc.onChange = proc(s: Control) = inc changes
    check sc.itemIndex == 0
    check sc.canFocus and sc.tabStop

    # Click middle segment ("Two"): x in [90, 170]
    f.click(130, 25)
    check sc.itemIndex == 1 and changes == 1
    check sc.focused

    # Clicking already selected segment does not fire onChange
    f.click(130, 25)
    check sc.itemIndex == 1 and changes == 1

    # Click third segment ("Three")
    f.click(210, 25)
    check sc.itemIndex == 2 and changes == 2

  test "keyboard Left, Right, Home, End change itemIndex":
    let f = newShown()
    let sc = newSegmentedControl(f, @["A", "B", "C", "D"], 1, 10, 10, 240, 30)
    var changes = 0
    sc.onChange = proc(s: Control) = inc changes
    f.activeControl = sc

    f.tap(keyRight)
    check sc.itemIndex == 2 and changes == 1
    f.tap(keyEnd)
    check sc.itemIndex == 3 and changes == 2
    f.tap(keyRight) # clamped at end
    check sc.itemIndex == 3 and changes == 2
    f.tap(keyLeft)
    check sc.itemIndex == 2 and changes == 3
    f.tap(keyHome)
    check sc.itemIndex == 0 and changes == 4
    f.tap(keyLeft) # clamped at start
    check sc.itemIndex == 0 and changes == 4

  test "paints in both themes with hover and works with form macro":
    let f = newSegDemoForm()
    f.show()
    check f.seg.items == @["Day", "Week", "Month"]
    check f.seg.itemIndex == 1
    f.activeControl = f.seg
    f.moveTo(40, 25)
    for t in [themeLight(), themeDark()]:
      f.theme = t
      check f.paintIfDirty()
