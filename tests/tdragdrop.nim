## Drag and drop between controls (core/dragdrop.nim).
import std/[os, strutils, unittest]
import nimvcl
import nimvcl/dsl/[props_std, nfm]

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          shift: ShiftState = {}, key = Key(0)) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: 1, shift: shift, key: key))
proc down(f: Form, x, y: float32) = f.feed(ekMouseDown, x, y)
proc move(f: Form, x, y: float32) = f.feed(ekMouseMove, x, y)
proc up(f: Form, x, y: float32) = f.feed(ekMouseUp, x, y)

type DropBox = ref object of Control
  got: string
method acceptsDrag(c: DropBox): bool = true
method dragDrop(c: DropBox, source: Control, x, y: float32) = c.got = $x & "," & $y

suite "drag and drop":
  setup:
    Application.init()
    Application.forceScale = 1
    let f = newForm(nil, 400, 300)
    f.show()
    let a = newPanel(f, "", 0, 0, 100, 100)
    let b = newPanel(f, "", 200, 0, 100, 100)
    var log: seq[string]
    a.onStartDrag = proc(s: Control) = log.add "start"
    a.onEndDrag = proc(s, target: Control, x, y: float32) =
      log.add "end " & (if target == nil: "nil" else: $x & "," & $y)
    a.onClick = proc(s: Control) = log.add "click"
    b.onDragOver = proc(s, source: Control, x, y: float32, state: DragState,
                        accept: var bool) =
      check source == a and accept or state == dsDragLeave
      log.add ($state)[6 .. ^1].toLowerAscii
      if x > 50 and state != dsDragLeave: accept = false
    b.onDragDrop = proc(s, source: Control, x, y: float32) = log.add "drop " & $x & "," & $y

  teardown:
    f.free()

  test "a drag from press to drop":
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(12, 12)
    check dragSource() == nil
    f.move(20, 20)
    check a.dragging and log == @["start"]
    f.move(210, 20)
    f.move(215, 20)
    f.up(220, 25)
    check log == @["start", "enter", "move", "move", "drop 20.0,25.0", "end 20.0,25.0"]
    check dragSource() == nil and f.ui.captured == nil

  test "a click stays a click":
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(12, 12)
    f.up(12, 12)
    check log == @["click"]

  test "refused, left and cancelled":
    a.onMouseDown = proc(s: Control, button: MouseButton, shift: ShiftState, x, y: float32) =
      a.beginDrag(immediate = true)
    f.down(10, 10)
    f.move(270, 20)
    f.up(270, 20)
    check log == @["start", "enter", "move", "leave", "end nil"]
    log.setLen 0
    f.down(10, 10)
    f.move(210, 20)
    f.move(350, 20)
    check log == @["start", "enter", "leave"]
    f.move(210, 20)
    log.setLen 0
    f.feed(ekKeyDown, key = keyEscape)
    check log == @["leave", "end nil"]
    f.move(212, 20)
    f.up(212, 20)
    check log == @["leave", "end nil"]
    # without the button down nothing starts
    a.beginDrag(immediate = true)
    check dragSource() == nil

  test "the parent takes what a child has no handler for":
    let inner = newButton(b, "x", 10, 10, 30, 30)
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(20, 10)
    f.move(215, 15)
    f.up(215, 15)
    check log[^2] == "drop 15.0,15.0"
    check inner.onDragOver == nil

  test "Ctrl is known and asks again":
    a.dragMode = dmAutomatic
    var ctrl = false
    b.onDragOver = proc(s, source: Control, x, y: float32, state: DragState,
                        accept: var bool) = ctrl = ssCtrl in dragShift()
    f.down(10, 10)
    f.move(210, 20)
    check not ctrl
    f.feed(ekKeyDown, key = keyLCtrl, shift = {ssCtrl})
    check ctrl
    f.feed(ekKeyUp, key = keyLCtrl)
    check not ctrl
    f.up(210, 20)

  test "controls that go away":
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(210, 20)
    b.visible = false
    check log[^1] == "leave"
    f.up(210, 20)
    check log[^1] == "end nil"
    b.visible = true
    log.setLen 0
    f.down(10, 10)
    f.move(210, 20)
    a.free()
    check dragSource() == nil
    check log[^1] == "end nil"
    f.up(210, 20)

  test "a handler may end the drag, or raise":
    a.dragMode = dmAutomatic
    a.onStartDrag = proc(s: Control) = endDrag(false)
    f.down(10, 10)
    f.move(210, 20)
    check dragSource() == nil
    check log == @["end nil"]
    f.up(10, 10)
    a.onStartDrag = nil
    b.onDragDrop = proc(s, source: Control, x, y: float32) = raise newException(ValueError, "no")
    log.setLen 0
    f.down(10, 10)
    f.move(210, 20)
    expect ValueError: f.up(210, 20)
    check log[^1] == "end 10.0,20.0"
    check dragSource() == nil

  test "handlers that raise do not leave a drag behind":
    a.dragMode = dmAutomatic
    b.onDragOver = proc(s, source: Control, x, y: float32, state: DragState,
                        accept: var bool) = raise newException(ValueError, "no")
    f.down(10, 10)
    f.move(20, 10)
    expect ValueError: f.up(210, 20)
    check dragSource() == nil and log == @["start", "end nil"]
    a.onStartDrag = proc(s: Control) = raise newException(ValueError, "no")
    f.down(10, 10)
    expect ValueError: f.move(20, 10)
    check dragSource() == nil and f.ui.captured == nil and not f.ui.leftButtonDown

  test "the mouse is where the drag ended":
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(210, 20)
    f.up(215, 25)
    Application.processMessages()
    check f.ui.mousePos == pointF(215, 25) and f.ui.hovered == b

  test "an immediate drag begins after the press":
    let m = newMemo(f, "one two", 0, 120, 200, 100)
    var hide = false
    m.onMouseDown = proc(s: Control, button: MouseButton, shift: ShiftState, x, y: float32) =
      m.beginDrag(immediate = true)
      check not m.dragging
      if hide: m.visible = false
    f.down(20, 130)
    check dragSource() == m and f.ui.captured == nil
    f.move(100, 130)
    f.up(100, 130)
    check m.selLength == 0 and dragSource() == nil
    hide = true
    f.down(20, 130)
    check dragSource() == nil
    f.up(20, 130)

  test "a control class as target, and forms with other scales":
    let t = DropBox()
    t.initControl(f)
    t.parent = f
    t.setBounds(0, 120, 100, 100)
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(20, 130)
    f.up(20, 130)
    check t.got == "20.0,10.0"
    let g = newForm(nil, 700, 500)
    g.show()
    defer: g.free()
    g.win.forcedScale = 2
    let (fx, fy) = f.win.position
    let (gx, gy) = g.win.position
    let p = pointF(600, 400)               # and the same place seen from `f`
    let q = pointF(p.x * 2 + float32(gx - fx), p.y * 2 + float32(gy - fy))
    check g.win.coordScale == 2 and not f.clientRect.contains(q)
    var got = pointF(0, 0)
    g.onDragOver = proc(s, source: Control, x, y: float32, state: DragState,
                        accept: var bool) = discard
    g.onDragDrop = proc(s, source: Control, x, y: float32) = got = pointF(x, y)
    f.down(10, 10)
    f.move(20, 10)
    f.up(q.x, q.y)
    check got == p

  test "holding near an edge scrolls":
    let box = newScrollBox(f, 0, 120, 200, 100)
    discard newPanel(box, "", 0, 0, 100, 600)
    f.ui.root.layout()
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(50, 212)
    for i in 1 .. 60:
      sleep(5)
      Application.processMessages()
    check box.scrollPosY > 30
    f.feed(ekKeyDown, key = keyEscape)
    let at = box.scrollPosY
    sleep(100)
    Application.processMessages()
    check box.scrollPosY == at
    f.up(50, 212)

  test "onto another form":
    let g = newForm(nil, 700, 500)
    g.show()
    defer: g.free()
    # the test driver places windows itself; a point right of `f` is in `g` alone
    let p = pointF(450 + f.windowOrigin.x - g.windowOrigin.x,
                   150 + f.windowOrigin.y - g.windowOrigin.y)
    check g.clientRect.contains(p)
    var got = ""
    g.onDragOver = proc(s, source: Control, x, y: float32, state: DragState,
                        accept: var bool) = discard
    g.onDragDrop = proc(s, source: Control, x, y: float32) = got = $x & "," & $y
    a.dragMode = dmAutomatic
    f.down(10, 10)
    f.move(20, 10)
    f.move(450, 150)
    f.up(450, 150)
    check got == $p.x & "," & $p.y
    check log == @["start", "end " & got]

  test "in form files":
    a.name = "Source"
    f.name = "Drag"
    a.dragMode = dmAutomatic
    a.dragCursor = crHand
    let text = formToNfm(f)
    check "dmAutomatic" in text and "crHand" in text
    let g = loadNfm(text)
    defer: g.free()
    let c = Control(g.findComponent("Source"))
    check c.dragMode == dmAutomatic and c.dragCursor == crHand
