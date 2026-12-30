## FormDesigner: Lock Controls, the tab order overlay and the stand-in label.
## Headless: events go through Application.dispatch, as the loop's do.

import std/[unittest, os, sequtils]
import nimvcl
import nimvcl/dsl/[nfm, props_std]

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: 1, shift: shift))
proc click(f: Form, x, y: float32) =
  f.feed(ekMouseDown, x, y)
  f.feed(ekMouseUp, x, y)
proc drag(f: Form, x0, y0, x1, y1: float32) =
  f.feed(ekMouseDown, x0, y0)
  f.feed(ekMouseMove, x1, y1, shift = {ssLeft})
  f.feed(ekMouseUp, x1, y1)
proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  for kind in [ekKeyDown, ekKeyUp]:
    Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, key: k,
                                       shift: shift))
proc mid(c: Control): tuple[x, y: float32] =
  (c.formOrigin.x + c.width / 2, c.formOrigin.y + c.height / 2)
proc clickOn(f: Form, c: Control) = f.click(c.mid.x, c.mid.y)

type Fixture = object
  f: Form
  d: FormDesigner
  a, b, c: Button
  p: Panel
  inner1, inner2: Button

proc build(): Fixture =
  Application.init()
  let f = newForm(nil, 500, 360)
  result.f = f
  result.a = newButton(f, "A", 20, 20, 90, 28)
  result.b = newButton(f, "B", 140, 20, 90, 28)
  result.c = newButton(f, "C", 260, 20, 90, 28)
  discard newLabel(f, "no tab stop", 20, 70)
  result.p = newPanel(f, "", 20, 120, 300, 100)
  result.inner1 = newButton(result.p, "In1", 20, 40, 90, 28)
  result.inner2 = newButton(result.p, "In2", 160, 40, 90, 28)
  f.show()
  discard f.paintIfDirty()
  result.d = newFormDesigner(f)

proc orders(x: Fixture): seq[int] = @[x.a.tabOrder, x.b.tabOrder, x.c.tabOrder, x.p.tabOrder]

suite "lock controls":
  test "mouse and keyboard select but never move or resize":
    let x = build()
    x.d.locked = true
    let before = x.a.boundsRect
    x.f.drag(x.a.mid.x, x.a.mid.y, x.a.mid.x + 60, x.a.mid.y + 60)
    check x.d.primary == Control(x.a)
    let corner = (x.a.left + x.a.width + 3, x.a.top + x.a.height + 3)
    x.f.drag(corner[0], corner[1], corner[0] + 40, corner[1] + 40)
    x.d.select(x.a)
    for k in [keyRight, keyDown]:
      x.f.tap(k)
      x.f.tap(k, {ssShift})
    check x.a.boundsRect == before
    x.f.drag(x.inner1.mid.x, x.inner1.mid.y, 400, 300)
    check x.inner1.parent == Container(x.p)
    x.d.locked = false
    x.d.select(x.a)
    x.f.tap(keyRight)
    check x.a.left == before.x + 1
    x.f.freeWindow()

  test "align and size commands do nothing, the rest still works":
    let x = build()
    x.b.top = 31
    x.d.locked = true
    x.d.select([Control(x.a), Control(x.b), Control(x.c)])
    let before = @[x.a.boundsRect, x.b.boundsRect, x.c.boundsRect]
    x.d.alignSelection(aeTops)
    x.d.makeSameSize(true, true)
    x.d.sizeSelection(50, 50)
    x.d.spaceEvenly(true)
    x.d.centerInParent(true, true)
    x.d.nudge(5, 5)
    check @[x.a.boundsRect, x.b.boundsRect, x.c.boundsRect] == before
    check not x.d.canUndo
    x.d.setProp(x.a, "width", pvFloat(70))
    check x.a.width == 70
    check x.d.undo()
    check x.a.width == 90
    x.d.select(x.a)
    check x.d.deleteSelection()
    check x.d.undo()
    x.f.freeWindow()

suite "tab order mode":
  test "tab order mode protects the current selection from edits":
    let x = build()
    defer: x.f.freeWindow()
    x.d.select(x.a)
    let bounds = x.a.boundsRect
    x.d.tabOrderMode = true
    x.f.tap(keyRight)
    x.f.tap(keyDelete)
    check x.a.parent == Container(x.f) and x.a.boundsRect == bounds

  test "clicks number the controls of a container, one undo step each":
    let x = build()
    var changes = 0
    x.d.onTabOrderModeChanged = proc(d: FormDesigner) = inc changes
    x.d.tabOrderMode = true
    check changes == 1
    let bounds = x.c.boundsRect
    x.f.clickOn(x.c)
    check x.orders == @[1, 2, 0, 3]
    x.f.drag(x.b.mid.x, x.b.mid.y, x.b.mid.x + 50, x.b.mid.y + 50)
    check x.orders == @[2, 1, 0, 3]
    x.f.clickOn(x.c)                  # numbered already
    check x.orders == @[2, 1, 0, 3]
    check x.c.boundsRect == bounds
    check x.d.undo()
    check x.orders == @[1, 2, 0, 3]
    check x.d.tabOrderMode
    x.f.clickOn(x.b)                  # the counting restarted
    check x.orders == @[2, 0, 1, 3]
    check x.d.redo() == false
    x.f.tap(keyEscape)
    check not x.d.tabOrderMode
    check changes == 2
    x.f.freeWindow()

  test "a nested container starts at 0, a badge is clickable":
    let x = build()
    x.d.tabOrderMode = true
    x.f.clickOn(x.inner2)
    check (x.inner1.tabOrder, x.inner2.tabOrder) == (1, 0)
    check x.orders == @[0, 0, 0, 0]   # the form's own are untouched
    # the panel's badge is in its top right corner
    let o = x.p.formOrigin
    x.f.click(o.x + x.p.width, o.y)
    check x.orders == @[1, 2, 3, 0]
    x.d.tabOrderMode = false
    x.f.clickOn(x.a)
    check x.d.primary == Control(x.a)
    x.f.freeWindow()

  test "screenshot of badges, a stand-in and locked handles":
    Application.init()
    discard registerStandIn("GaugeBadge", classByName("Panel"))
    let o = newNfmOptions()
    o.designMode = true
    let f = loadNfm("""(.nif27)
(form :F Form
  (width 420)
  (height 240)
  (object :badge1 GaugeBadge
    (left 16)
    (top 16)
    (width 200)
    (height 110)
    (object :okButton Button
      (left 16)
      (top 48)
      (width 90)
      (caption "OK")))
  (object :edit1 Edit
    (left 232)
    (top 16)
    (width 160))
  (object :check1 CheckBox
    (left 232)
    (top 56)
    (width 160)
    (caption "Check me")))
""", nil, o)
    f.show()
    discard f.paintIfDirty()
    let d = newFormDesigner(f)
    d.locked = true
    d.tabOrderMode = true
    f.click(f.findComponent("edit1").Control.mid.x, f.findComponent("edit1").Control.mid.y)
    d.select(Control(f.findComponent("check1")))
    discard f.paintIfDirty()
    let shot = getEnv("NIMVCL_SHOT")
    if shot.len > 0: check f.screenshot(shot, true)
    f.freeWindow()
