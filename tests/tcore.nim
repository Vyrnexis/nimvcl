## Regression tests for the code-review findings in core/, graphics/, platform/
## and the spinedit/scrollbar/splitter/trackbar/flowpanel controls. Headless.

import std/[sequtils, unittest, strutils, importutils]
import sdl3 except Color, Cursor
import nimvcl
import nimvcl/core/popup
import nimvcl/platform/[dialogs, timers, sdlutil]
from nimvcl/platform/window import keyboardFocusId
import nimvcl/controls/[spinedit, flowpanel, rowview]
privateAccess(SpinEdit)
privateAccess(ScrollBar)
privateAccess(GridPanel)
privateAccess(Timer)
privateAccess(SpinButtons)
privateAccess(Edit)
privateAccess(Memo)
privateAccess(CodeEdit)
privateAccess(ListBox)
privateAccess(ListView)
privateAccess(DrawGrid)
privateAccess(DragScroll)
import std/[tables, os, math]

type
  Probe = ref object of Container
    focusable: bool
    downs, captureLosts: int
    sawRepeat: seq[bool]
  Boom = ref object of Control          # paint raises
  Counted = object                      # counts live destructions
    live: bool
  LayoutBoom = ref object of Container
    fail: bool
  Relayouter = ref object of Container  # re-flags a sibling after its own layout
    other: Container
  CountLayout = ref object of Container
    passes: int

var destroyed: int

proc `=destroy`(c: Counted) =
  if c.live: inc destroyed
proc `=copy`(a: var Counted, b: Counted) {.error.}

method canFocus(p: Probe): bool = p.focusable and p.isVisible and p.isEnabled
method doMouseDown(p: Probe, b: MouseButton, s: ShiftState, x, y: float32) =
  inc p.downs
  procCall doMouseDown(Container(p), b, s, x, y)
method captureLost(p: Probe) =
  inc p.captureLosts
  procCall captureLost(Container(p))
method doKeyDown(p: Probe, key: var Key, s: ShiftState) =
  p.sawRepeat.add p.keyIsRepeat
  procCall doKeyDown(Container(p), key, s)
method paint(b: Boom, c: Canvas) = raise newException(ValueError, "paint boom")
method arrangeChildren(c: LayoutBoom, area: RectF): bool =
  if c.fail: raise newException(ValueError, "layout boom")
  false
method beforeLayout(c: CountLayout) = inc c.passes
method afterLayout(c: Relayouter) =
  if c.other != nil:
    let o = c.other
    c.other = nil
    o.relayout()                        # flags a sibling visited earlier

proc probe(parent: Container, x, y, w, h: float32, focusable = false): Probe =
  result = Probe(focusable: focusable)
  result.initContainer()
  result.setBounds(x, y, w, h)
  result.tabStop = focusable
  parent.insertControl(result)

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, shift: ShiftState = {},
          key = Key(0), repeat = false) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: mbLeft, clicks: 1, shift: shift,
                                     key: key, repeat: repeat))
proc settle(f: Form) =
  discard f.paintIfDirty()
  f.layoutIfNeeded()

template queued(body: untyped) =
  Application.queue(proc() {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      body)

proc onUiString(s: string) = discard
proc onUiNothing() {.nimcall.} = discard

suite "handlers that clear themselves (finding 1)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "onClick/onKeyDown/onMouseDown clearing themselves keep their captures alive":
    let c = newControl()
    var seen: seq[string]
    block:
      var big = "captured-" & $12345
      c.onClick = proc(sender: Control) =
        sender.onClick = nil
        var junk: seq[string]
        for i in 0 ..< 100: junk.add "overwrite" & $i
        seen.add big
      c.onKeyDown = proc(sender: Control, key: var Key, s: ShiftState) =
        sender.onKeyDown = proc(sender: Control, key: var Key, s: ShiftState) = discard
        var junk: seq[string]
        for i in 0 ..< 100: junk.add "overwrite" & $i
        seen.add big
    c.doClick()
    c.doClick()                          # the handler is gone now
    var k = key('a')
    c.doKeyDown(k, {})
    check seen == @["captured-12345", "captured-12345"]

  test "key chain handler that removes or replaces itself":
    let f = newForm(nil, 200, 100)
    f.show()
    var log: seq[string]
    f.addKeyHandler("a", proc(k: var Key, s: ShiftState) =
      f.addKeyHandler("a", proc(k: var Key, s: ShiftState) = log.add "a2")
      var junk: seq[string]
      for i in 0 ..< 100: junk.add "overwrite" & $i
      log.add "a1")
    f.feed(ekKeyDown, key = key('x'))
    f.feed(ekKeyDown, key = key('x'))
    check log == @["a1", "a2"]
    f.freeWindow()

  test "Timer handler that clears itself, Form handlers, popup onClosed":
    let t = newTimer(nil, 1000)
    var n = 0
    t.onTimer = proc(s: Timer) =
      s.onTimer = nil
      inc n
    t.enabled = true
    discard dispatchTimer(t.fId)
    discard dispatchTimer(t.fId)
    t.enabled = false
    check n == 1
    let f = newForm(nil, 200, 100)
    var shown = 0
    f.onShow = proc(s: Control) =
      f.onShow = nil
      inc shown
    f.show()
    check shown == 1
    let content = newContainer()
    content.setBounds(0, 0, 50, 30)
    let p = showPopup(f, content, rectF(10, 10, 40, 20))
    var closed = 0
    p.onClosed = proc(q: PopupWindow) =
      q.onClosed = nil
      inc closed
    closePopup(p)
    check closed == 1
    f.freeWindow()

suite "queue robustness (finding 2)":
  setup:
    Application.init()
  teardown:
    Application.onException = nil

  test "a raising job does not drop the rest (reraiseErrors)":
    Application.onException = nil
    var ran: seq[int]
    queued: (ran.add 1; raise newException(ValueError, "boom"))
    queued: ran.add 2
    queued: ran.add 3
    expect ValueError: Application.processMessages()
    check ran == @[1]
    Application.processMessages()
    check ran == @[1, 2, 3]

  test "with onException every job runs in one pass":
    var errors = 0
    Application.onException = proc(e: ref Exception) = inc errors
    var ran: seq[int]
    queued: (ran.add 1; raise newException(ValueError, "boom"))
    queued: ran.add 2
    Application.processMessages()
    check ran == @[1, 2] and errors == 1

  test "without reraiseErrors the loop goes on after an error or a Defect (N1)":
    Application.onException = nil
    Application.reraiseErrors = false
    defer: Application.reraiseErrors = true
    var ran: seq[int]
    queued: (ran.add 1; raise newException(IndexDefect, "defect boom"))
    queued: (ran.add 2; raise newException(ValueError, "boom"))
    queued: ran.add 3
    Application.processMessages()
    check ran == @[1, 2, 3]

  test "reraiseErrors re-raises Defects too (N1)":
    Application.onException = nil
    queued: raise newException(IndexDefect, "defect boom")
    expect IndexDefect: Application.processMessages()

  test "onException sees Defects (N1)":
    var errors = 0
    Application.onException = proc(e: ref Exception) = inc errors
    queued: raise newException(AssertionDefect, "assert boom")
    Application.processMessages()
    check errors == 1

  test "a job that runs a nested loop does not hold back the next jobs (N8)":
    var ran: seq[int]
    queued:
      ran.add 1
      Application.processMessages()     # what a modal dialog's loop does
      ran.add 10
    queued: ran.add 2
    Application.processMessages()
    check ran == @[1, 2, 10]

  test "boxed jobs left over at shutdown are freed":
    destroyed = 0
    Application.queue(Counted(live: true), proc(c: Counted) = discard)
    Application.shutdown()
    check destroyed == 1
    Application.init()
    Application.processMessages()        # nothing left to run
    check destroyed == 1

suite "modal state and loop guards (findings 3, 4)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    Application.onException = nil
    for f in openForms(): f.freeWindow()

  test "showModal restores the modal state when onShow raises":
    let o = newForm(nil, 100, 100)
    o.show()
    let m = newForm(nil, 100, 100)
    m.onShow = proc(s: Control) = raise newException(ValueError, "onShow boom")
    expect ValueError: discard m.showModal()
    check modalForm() == nil
    check not m.isModal
    check o.acceptsInput
    check not m.visible                  # hidden again

  test "showModal restores the state when the loop raises":
    let o = newForm(nil, 100, 100)
    o.show()
    let m = newForm(nil, 100, 100)
    Application.onException = nil
    queued: raise newException(ValueError, "in loop")
    expect ValueError: discard m.showModal()
    check modalForm() == nil and o.acceptsInput and not m.isModal

  test "showModal does not re-show a parent that was hidden while modal was open":
    let parent = newForm(nil, 300, 200)
    let dlg = newForm(nil, 200, 120)
    parent.show()
    dlg.onShow = proc(s: Control) =
      parent.hide()
      dlg.modalResult = mrOk
    check dlg.showModal() == mrOk
    check not parent.visible
    dlg.freeWindow()
    parent.freeWindow()

  test "paint and layout errors go to onException":
    var errors: seq[string]
    Application.onException = proc(e: ref Exception) = errors.add e.msg
    let f = newForm(nil, 200, 100)
    f.show()
    let b = Boom()
    b.initControl(f)
    f.insertControl b
    Application.processMessages()
    check "paint boom" in errors
    f.freeWindow()

  test "a layout that raises does not leave `layouting` stuck":
    let f = newForm(nil, 200, 100)
    let c = LayoutBoom(fail: true)
    c.initContainer()
    f.insertControl c
    expect ValueError: layout(c)
    check not c.layouting and c.needsLayout
    c.fail = false
    layout(c)
    check not c.needsLayout

  test "leaving a modal loop after reset does not restore old input gates":
    let saved = modalLoopProc
    let f = newForm()
    defer:
      modalLoopProc = saved
      resetModalState()
      f.freeWindow()
    beginModalState()
    modalLoopProc = proc(m: Form) = resetModalState()
    discard f.showModal()
    check not modalActive() and f.acceptsInput

  test "shutdown resets modal gates, run shuts down after an error":
    beginModalState()
    let f0 = newForm(nil, 100, 100)
    check not f0.acceptsInput
    Application.shutdown()
    Application.init()
    check f0.acceptsInput
    let f = newForm(nil, 100, 100)
    Application.onException = nil
    queued: raise newException(ValueError, "in run")
    expect ValueError: Application.run(f)
    check openForms().len == 0            # the finally ran `shutdown`
    check not f.hasWindow

  test "an idle hook raising on the first call goes to onException":
    var errors = 0
    Application.init()
    Application.onException = proc(e: ref Exception) = inc errors
    Application.addIdleHook("t", proc() = raise newException(ValueError, "idle"))
    let f = newForm(nil, 100, 100)
    queued: Application.terminate()
    Application.run(f)
    check errors >= 1
    Application.removeIdleHook("t")

suite "errors shown to the user":
  var shown: seq[string]
  setup:
    Application.init()
    Application.reraiseErrors = false
    shown.setLen(0)
    Application.onShowError = proc(message, details: string) =
      shown.add(if details.len > 0: message & "|" & details else: message)
  teardown:
    Application.reraiseErrors = true
    Application.onShowError = nil
    Application.onIdle = nil
    for f in openForms(): f.freeWindow()

  test "an exception shows its message, a Defect advises to save":
    queued: raise newException(ValueError, "no such file")
    queued: raise newException(IndexDefect, "index 3")
    queued: raise newException(IOError, "")
    Application.processMessages()
    check shown.len == 3
    check shown[0] == "no such file" and shown[2] == "IOError"
    check "IndexDefect: index 3" in shown[1] and "restart" in shown[1]

  test "one box at a time, and never for an error of the box itself":
    Application.onShowError = proc(message, details: string) =
      shown.add message
      Application.showError("nested")
      queued: raise newException(ValueError, "while shown")
      Application.processMessages()       # what a box with its own loop does
      raise newException(ValueError, "the box failed")
    queued: Application.showError("first")
    Application.processMessages()
    check shown == @["first"]

  test "the same error again within a second is only logged":
    for i in 0 .. 3:
      queued: raise newException(ValueError, "again")
    queued: raise newException(ValueError, "another")
    Application.processMessages()
    check shown == @["again", "another"]
    # an error the program reports itself is always shown
    Application.showError("saved nothing")
    Application.showError("saved nothing")
    check shown.len == 4

  test "a paint that keeps failing is shown once, until one succeeds":
    let f = newForm(nil, 200, 100)
    let b = Boom()
    b.initControl(f)
    b.setBounds(0, 0, 50, 50)
    f.insertControl b
    f.show()
    for i in 0 .. 3:
      queued: raise newException(ValueError, "between " & $i)   # not a repeat in a row
      Application.processMessages()
    check shown.count("paint boom") == 1
    b.visible = false
    Application.processMessages()
    b.visible = true
    Application.processMessages()
    check shown.count("paint boom") == 2

  test "an idle handler that keeps failing is shown once, until it succeeds":
    var fail = true
    Application.onIdle = proc() =
      if fail: raise newException(ValueError, "idle boom")
    for i in 0 .. 3:
      queued: raise newException(ValueError, "between " & $i)
      Application.processMessages()
    check shown.count("idle boom") == 1
    fail = false
    Application.processMessages()
    fail = true
    Application.processMessages()
    check shown.count("idle boom") == 2

  test "popups close and a press ends before the box":
    let f = newForm(nil, 200, 100)
    f.show()
    let b = newButton(f, "Go", 0, 0, 80, 30)
    f.feed(ekMouseDown, 10, 10)
    check b.isPressed
    let content = newContainer()
    content.setBounds(0, 0, 50, 30)
    let p = showPopup(f, content, rectF(10, 10, 40, 20))
    Application.showError("stop")
    check not p.isOpen and not b.isPressed and f.ui.captured == nil

  test "without a display and during shutdown it is only logged":
    Application.onShowError = nil
    Application.showError("no display", "logged")          # returns
    Application.onShowError = proc(message, details: string) = shown.add message
    let f = newForm(nil, 200, 100)
    f.onHide = proc(s: Control) = Application.showError("hiding")
    f.show()
    f.hide()
    check shown == @["hiding"]
    f.show()
    Application.shutdown()
    check shown == @["hiding"]                  # not the one from closing `f`
    Application.showError("again")               # a new form may be shown now
    check shown == @["hiding", "again"]

  test "from another thread the box comes later on the UI thread":
    var t: Thread[void]
    createThread(t, proc() {.thread.} =
      {.cast(gcsafe).}: Application.showError("from a worker", "details"))
    joinThread(t)
    check shown.len == 0
    Application.processMessages()
    check shown == @["from a worker|details"]

suite "font, layout (findings 5, 10, 18)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "a font change re-measures auto-sized descendants":
    let f = newForm(nil, 400, 300)
    let p = newPanel(f, "", 0, 0, 300, 200)
    let l = newLabel(p, "Hello world", 5, 5)
    f.show()
    Application.processMessages()
    let w0 = l.width
    f.font = font("", 30)
    Application.processMessages()
    check l.width > w0

  test "a container flagged during the parent's pass is not lost":
    let f = newForm(nil, 300, 200)
    let b = CountLayout()
    b.initContainer()
    let a = Relayouter(other: b)
    a.initContainer()
    f.insertControl b                    # visited first
    f.insertControl a
    f.show()
    f.settle()
    check b.passes >= 2
    check not b.needsLayout and not f.childNeedsLayout

  test "FlowPanel children are auto-sized":
    let f = newForm(nil, 400, 240)
    f.show()
    let fp = newFlowPanel(f, 0, 0, 300, 100)
    let l = newLabel(fp, "A rather long label caption here")
    let ref1 = newLabel(f, "A rather long label caption here", 0, 150)
    f.settle()
    check l.autoSize
    check l.width == ref1.width and l.width > 75

  test "GridPanel auto-sizes children before arranging; dropped cells are forgotten":
    let f = newForm(nil, 400, 240)
    let g = newGridPanel(f, 0, 0, 300, 100)
    let l = newLabel(g, "x")
    g.setCell(l, 0, 0)
    check g.fCells.len == 1
    g.removeControl(l)
    check g.fCells.len == 0

suite "keys and focus (findings 6, 7, 9, 12)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "removeKeyHandler during the chain does not skip the next handler":
    let f = newForm(nil, 200, 100)
    f.show()
    var log: seq[string]
    f.addKeyHandler("a", proc(k: var Key, s: ShiftState) =
      log.add "a"; f.removeKeyHandler("a"))
    f.addKeyHandler("b", proc(k: var Key, s: ShiftState) = log.add "b")
    f.feed(ekKeyDown, key = key('x'))
    check log == @["a", "b"]
    f.feed(ekKeyDown, key = key('x'))
    check log == @["a", "b", "b"]

  test "a handler removed by an earlier one is not called":
    let f = newForm(nil, 200, 100)
    f.show()
    var log: seq[string]
    f.addKeyHandler("a", proc(k: var Key, s: ShiftState) =
      log.add "a"; f.removeKeyHandler("b"))
    f.addKeyHandler("b", proc(k: var Key, s: ShiftState) = log.add "b")
    f.addKeyHandler("c", proc(k: var Key, s: ShiftState) = log.add "c")
    f.feed(ekKeyDown, key = key('x'))
    check log == @["a", "c"]

  test "auto-repeat skips handlers registered with onRepeat = false and is visible to controls":
    let f = newForm(nil, 200, 100)
    f.show()
    var dialog = 0
    var other = 0
    proc countDialog(k: var Key, s: ShiftState) = inc dialog
    f.addKeyHandler("dialog", countDialog, onRepeat = false)
    f.addKeyHandler("other", proc(k: var Key, s: ShiftState) = inc other)
    f.feed(ekKeyDown, key = keyEnter)
    f.feed(ekKeyDown, key = keyEnter, repeat = true)
    check dialog == 1 and other == 2
    let p = f.probe(0, 0, 50, 50, focusable = true)
    p.setFocus()
    f.feed(ekKeyDown, key = key('a'))
    f.feed(ekKeyDown, key = key('a'), repeat = true)
    f.feed(ekKeyDown, key = key('a'))
    check p.sawRepeat == @[false, true, false]

  test "a press whose focus change hid the target is not delivered":
    let f = newForm(nil, 300, 200)
    f.show()
    let a = f.probe(0, 0, 100, 100, focusable = true)
    let b = f.probe(150, 0, 100, 100, focusable = true)
    a.setFocus()
    a.onExit = proc(s: Control) = b.visible = false
    f.settle()
    f.feed(ekMouseDown, 160, 10)
    check b.downs == 0
    check f.ui.captured == nil
    f.feed(ekMouseUp, 160, 10)

  test "Tab from a focused non-tab-stop continues from its place":
    let f = newForm(nil, 300, 200)
    f.show()
    let a = f.probe(0, 0, 50, 50, focusable = true)
    let b = f.probe(60, 0, 50, 50, focusable = true)
    let c = f.probe(120, 0, 50, 50, focusable = true)
    b.tabStop = false
    b.setFocus()
    check f.activeControl == Control(b)
    f.feed(ekKeyDown, key = keyTab)
    check f.activeControl == Control(c)
    b.setFocus()
    f.feed(ekKeyDown, key = keyTab, shift = {ssShift})
    check f.activeControl == Control(a)

suite "scale, context, canvas (findings 8, 11, 16)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "setScale quantises: tiny changes keep the caches, real ones flush":
    let f = newForm(nil, 200, 100)
    f.show()
    let ctx = f.ctx
    discard ctx.fontMetrics(font("", 14))
    check ctx.fontCount > 0
    let s0 = ctx.scale
    ctx.setScale(s0 + 0.002)
    check ctx.fontCount > 0 and ctx.scale == s0
    ctx.setScale(s0 * 1.5)
    check ctx.fontCount == 0

  test "window scale comes from the pixel density":
    let f = newForm(nil, 200, 100)
    f.show()
    check f.win.scale == getWindowPixelDensity(f.win.window)

  test "font registry changes flush the caches only at the frame start":
    let f = newForm(nil, 200, 100)
    f.show()
    let ctx = f.ctx
    let spec = font("", 14)
    let t1 = ctx.getText("hi", spec)
    check ctx.textCount == 1
    registerFontFamily("treview", assetsDir() / "fonts" / "NotoSans-Regular.ttf")
    let t2 = ctx.getText("hi", spec)     # mid-frame: same cached text, still valid
    check t1 == t2 and ctx.textCount == 1
    ctx.beginFrameTick()
    check ctx.textCount == 0 and ctx.fontCount == 0

  test "beginFrame/endFrame restore the renderer clip rect and blend mode":
    let f = newForm(nil, 200, 100)
    f.show()
    let r = f.win.renderer
    var rc = Rect(x: 3, y: 4, w: 50, h: 40)
    discard setRenderClipRect(r, addr rc)
    discard setRenderDrawBlendMode(r, BLENDMODE_NONE)
    let cv = beginFrame(f.ctx)
    cv.pushClip(rectF(0, 0, 10, 10))
    cv.endFrame()
    var back: Rect
    check renderClipEnabled(r)
    check getRenderClipRect(r, back)
    check back.x == 3 and back.y == 4 and back.w == 50 and back.h == 40
    var bm: BlendMode
    check getRenderDrawBlendMode(r, bm)
    check bm == BLENDMODE_NONE
    discard setRenderClipRect(r, nil)    # no clip before: none after
    let cv2 = beginFrame(f.ctx)
    cv2.endFrame()
    check not renderClipEnabled(r)

  test "forceScale re-syncs open windows and keeps their logical size":
    let f = newForm(nil, 200, 100)
    f.show()
    Application.forceScale = 2
    check f.ctx.scale == 2
    check f.win.pointSize == (400, 200)
    check f.width == 200 and f.height == 100
    Application.forceScale = 0
    check f.ctx.scale == f.win.scale

suite "display scale and user zoom":
  setup:
    Application.init()
    Application.forceScale = 0
    Application.userZoom = 1
  teardown:
    Application.forceScale = 0
    Application.userZoom = 1
    for f in openForms(): f.freeWindow()

  proc near(a, b: float32): bool = abs(a - b) < 1e-4

  test "computeScales: Wayland points are already scaled":
    for d in [1'f32, 1.5, 2]:
      let r = computeScales(d, d, 0, 1)
      check near(r.coordScale, 1) and near(r.scale, d)

  test "computeScales: X11 points are device pixels":
    for d in [1'f32, 1.5, 2]:
      let r = computeScales(d, 1, 0, 1)
      check near(r.coordScale, d) and near(r.scale, d)

  test "computeScales: forcedScale fixes the render scale":
    var r = computeScales(1, 1, 2, 1)
    check near(r.coordScale, 2) and near(r.scale, 2)
    r = computeScales(2, 2, 2, 1)
    check near(r.coordScale, 1) and near(r.scale, 2)
    r = computeScales(2, 2, 1.5, 1.25)          # zoom ignored when forced
    check near(r.coordScale, 0.75) and near(r.scale, 1.5)

  test "computeScales: userZoom multiplies both scales":
    for z in [0.75'f32, 1.25, 1.5]:
      let x = computeScales(2, 1, 0, z)           # X11 2x
      check near(x.coordScale, 2 * z) and near(x.scale, 2 * z)
      let wl = computeScales(2, 2, 0, z)          # Wayland 2x
      check near(wl.coordScale, z) and near(wl.scale, 2 * z)

  test "computeScales: bad inputs fall back to 1":
    let r = computeScales(0, 0, 0, 0)
    check near(r.coordScale, 1) and near(r.scale, 1)
    let p = computeScales(0, 2, 0, 1)            # no display scale: density
    check near(p.coordScale, 1) and near(p.scale, 2)

  test "userZoom rescales open windows and keeps their logical size":
    let f = newForm(nil, 200, 100)
    f.show()
    Application.userZoom = 1.5
    check Application.userZoom == 1.5
    check f.win.userZoom == 1.5
    check near(f.ctx.scale, 1.5) and near(f.win.coordScale, 1.5)
    check f.win.pointSize == (300, 150)
    check f.width == 200 and f.height == 100
    Application.dispatch(PlatformEvent(kind: ekWindowScale, windowId: f.win.id))
    check f.width == 200 and f.height == 100
    check f.win.pointSize == (300, 150)
    Application.userZoom = 0.75
    check near(f.ctx.scale, 0.75) and f.win.pointSize == (150, 75)
    Application.userZoom = 10                    # clamped
    check Application.userZoom == 3
    Application.userZoom = 0                     # reset
    check Application.userZoom == 1
    check near(f.ctx.scale, 1) and f.win.pointSize == (200, 100)
    check f.width == 200 and f.height == 100

  test "new windows and popups pick up the user zoom":
    Application.userZoom = 1.25
    let f = newForm(nil, 200, 100)
    f.show()
    check f.win.pointSize == (250, 125)
    check near(f.ctx.scale, 1.25)
    let pw = createPlatformPopup(f.win, 10, 10, 40, 20, psMenu)
    check pw.userZoom == 1.25 and near(pw.coordScale, 1.25)
    check pw.pointSize == (50, 25)
    pw.destroy()

  test "popup scale overrides preserve logical dimensions":
    Application.userZoom = 1.25
    let f = newForm(nil, 200, 100)
    f.show()
    for parentScale in [0'f32, 1, 2]:
      f.win.forcedScale = parentScale
      for scale in [1'f32, 1.25, 2]:
        let pw = createPlatformPopup(f.win, 10, 10, 100, 40, psMenu, forcedScale = scale)
        check near(pw.scale, scale)
        check near(pw.logicalSize.w, 100) and near(pw.logicalSize.h, 40)
        pw.destroy()

  test "forcedScale set directly on the window is picked up":
    let f = newForm(nil, 200, 100)
    f.show()
    f.win.forcedScale = 2
    check near(f.win.scale, 2) and near(f.win.coordScale, 2)
    f.win.forcedScale = 0
    check near(f.win.scale, 1)

  test "fractional scales: resizes round and do not drift":
    for fs in [1.5'f32, 1.6]:
      Application.forceScale = fs
      let f = newForm(nil, 201, 99)
      f.show()
      let want = (int(round(201 * fs)), int(round(99 * fs)))
      check f.win.pointSize == want
      for i in 0 ..< 5:
        Application.dispatch(PlatformEvent(kind: ekWindowResized, windowId: f.win.id))
        f.width = 201                            # same size: no window resize
        check f.win.pointSize == want
      check abs(f.width - 201) < 1 and abs(f.height - 99) < 1
      f.width = 333
      check f.win.pointSize[0] == int(round(333 * fs))
      f.freeWindow()

  test "primaryScreenArea reports a logical usable area":
    let a = primaryScreenArea()
    if a.ok:
      check a.w > 0 and a.h > 0
      Application.forceScale = 2
      let b = primaryScreenArea()
      check b.ok and abs(b.w - a.w div 2) <= 1 and abs(b.h - a.h div 2) <= 1

suite "capture lost (finding 17)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "base hook: focus loss, hiding and removal call captureLost; a release does not":
    let f = newForm(nil, 300, 200)
    f.show()
    let a = f.probe(0, 0, 100, 100)
    f.feed(ekMouseDown, 10, 10)
    f.feed(ekMouseUp, 10, 10)
    check a.captureLosts == 0
    f.feed(ekMouseDown, 10, 10)
    f.feed(ekWindowFocusLost)
    check a.captureLosts == 1
    f.feed(ekMouseUp, 10, 10)
    check a.captureLosts == 1
    f.feed(ekMouseDown, 10, 10)
    a.visible = false
    check a.captureLosts == 2
    a.visible = true
    f.feed(ekMouseDown, 10, 10)
    f.removeControl a
    check a.captureLosts == 3

  test "SpinEdit stops auto-repeat when the press ends without a release":
    let f = newForm(nil, 400, 240)
    f.show()
    let s = newSpinEdit(f, 5, 10, 10, 100)
    f.settle()
    let bp = s.buttons.clientToForm(pointF(5, 3))
    f.feed(ekMouseMove, bp.x, bp.y)
    f.feed(ekMouseDown, bp.x, bp.y)
    check s.repeat.enabled and s.repeatDir == 1
    f.feed(ekWindowFocusLost)
    check not s.repeat.enabled and s.repeatDir == 0
    check s.buttons.pressedDir == 0
    f.feed(ekMouseUp, 500, 500)
    check not s.repeat.enabled

  test "SpinEdit repeatTick stops when no button is held":
    let f = newForm(nil, 400, 240)
    f.show()
    let s = newSpinEdit(f, 5, 10, 10, 100)
    s.repeatDir = 1
    s.repeat.enabled = true
    s.repeatTick()
    check s.value == 5 and s.repeatDir == 0 and not s.repeat.enabled

  test "SpinEdit stops the repeat when the edit loses focus":
    let f = newForm(nil, 400, 240)
    f.show()
    let s = newSpinEdit(f, 5, 10, 10, 100)
    s.edit.setFocus()
    s.repeatDir = 1
    s.repeat.enabled = true
    f.activeControl = nil
    check s.repeatDir == 0 and not s.repeat.enabled

  test "ScrollBar and TrackBar drop their drag":
    let f = newForm(nil, 400, 240)
    f.show()
    let sb = newScrollBar(f, sbVertical, 300, 10, 12, 100)
    sb.setRange(0, 100, 20)
    let tb = newTrackBar(f, 10, 100, 150, 32)
    f.settle()
    f.feed(ekMouseDown, 306, 13)
    check sb.fDragging
    f.feed(ekWindowFocusLost)
    check not sb.fDragging
    f.feed(ekMouseUp, 306, 13)
    # the thumb of position 0 is centred at x = 8
    f.feed(ekMouseDown, 18, 100 + 13)
    check tb.isDragging
    f.feed(ekWindowFocusLost)
    check not tb.isDragging
    f.feed(ekMouseUp, 18, 113)

  test "ScrollBar wheel step honours wheelLines":
    let f = newForm(nil, 400, 240)
    f.show()
    let sb = newScrollBar(f, sbVertical, 300, 10, 12, 100)
    sb.setRange(0, 1000, 20)
    sb.smallChange = 10
    f.settle()
    check sb.wheelLines == 3
    var h = false
    sb.doMouseWheel({}, 0, -1, h)
    check sb.position == 30 and h
    sb.wheelLines = 5
    h = false
    sb.doMouseWheel({}, 0, -1, h)
    check sb.position == 80
    sb.wheelLines = 0                       # clamped to 1
    check sb.wheelLines == 1
    let sc = newScrollBox(f, 10, 10, 100, 100)
    sc.wheelLines = 7
    check sc.vScrollBar.wheelLines == 7 and sc.hScrollBar.wheelLines == 7

  test "Splitter drops its drag":
    let f = newForm(nil, 400, 240)
    f.show()
    let left = newPanel(f, "", 0, 0, 100, 50)
    left.align = alLeft
    let sp = newSplitter(f, alLeft)
    let rest = newPanel(f, "", 0, 0, 10, 10)
    rest.align = alClient
    f.settle()
    f.feed(ekMouseDown, sp.left + 3, 100)
    check sp.isDragging
    f.feed(ekWindowFocusLost)
    check not sp.isDragging
    f.feed(ekMouseUp, sp.left + 3, 100)

  test "Edit, Memo, CodeEdit, ListBox, ListView and DrawGrid stop drag timers on captureLost":
    let f = newForm(nil, 400, 300)
    f.show()

    # Edit: drag past right edge starts dragTimer; focus loss stops it
    let ed = newEdit(f, "abcdefghijklmnopqrstuvwxyz0123456789", 10, 10, 80, 26)
    f.settle()
    f.feed(ekMouseDown, 20, 20)
    f.feed(ekMouseMove, 200, 20, shift = {ssLeft})
    check ed.dragging and ed.dragTimer != nil and ed.dragTimer.enabled
    f.feed(ekWindowFocusLost)
    check not ed.dragging and not ed.dragTimer.enabled
    ed.visible = false

    # Memo: drag below bottom starts dragTimer; focus loss stops it
    let mo = newMemo(f, "a\nb\nc\nd\ne\nf\ng\nh\ni\nj", 10, 10, 120, 60)
    f.settle()
    f.feed(ekMouseDown, 30, 25)
    f.feed(ekMouseMove, 30, 150, shift = {ssLeft})
    check mo.dragging and mo.dragTimer != nil and mo.dragTimer.enabled
    f.feed(ekWindowFocusLost)
    check not mo.dragging and not mo.dragTimer.enabled
    mo.visible = false

    # CodeEdit: drag below bottom starts dragTimer; focus loss stops it
    let ce = newCodeEdit(f, "a\nb\nc\nd\ne\nf\ng\nh\ni\nj", 10, 10, 180, 60)
    f.settle()
    f.feed(ekMouseDown, 80, 25)
    f.feed(ekMouseMove, 80, 150, shift = {ssLeft})
    check ce.dragging and ce.dragTimer != nil and ce.dragTimer.enabled
    f.feed(ekWindowFocusLost)
    check not ce.dragging and not ce.dragTimer.enabled
    ce.visible = false

    # ListBox: drag below bottom starts fDragScroll; focus loss stops it
    let lb = newListBox(f, 10, 10, 120, 60)
    lb.multiSelect = true
    for i in 0 ..< 10: lb.add "Row " & $i
    f.settle()
    f.feed(ekMouseDown, 30, 25)
    f.feed(ekMouseMove, 30, 150, shift = {ssLeft})
    check lb.fDragging and lb.fDragScroll.timer != nil and lb.fDragScroll.timer.enabled
    f.feed(ekWindowFocusLost)
    check not lb.fDragging and not lb.fDragScroll.timer.enabled
    lb.visible = false

    # ListView: drag below bottom starts fDragScroll; focus loss stops it and header resize
    let lv = newListView(f, 10, 10, 200, 80)
    lv.viewStyle = vsReport
    lv.multiSelect = true
    discard lv.columns.add("Name", 80)
    discard lv.columns.add("Val", 80)
    for i in 0 ..< 10: discard lv.items.add("Item " & $i)
    f.settle()
    f.feed(ekMouseDown, 30, 45)
    f.feed(ekMouseMove, 30, 160, shift = {ssLeft})
    check lv.fDragging and lv.fDragScroll.timer != nil and lv.fDragScroll.timer.enabled
    f.feed(ekWindowFocusLost)
    check not lv.fDragging and not lv.fDragScroll.timer.enabled
    # Column resize drag cancelled by focus loss
    f.feed(ekMouseDown, 10 + 80, 20)
    check lv.fResizeCol == 0
    f.feed(ekWindowFocusLost)
    check lv.fResizeCol == -1
    lv.visible = false

    # DrawGrid: column move drag cancelled by focus loss
    let dg = newDrawGrid(f, 10, 10, 250, 100)
    dg.options = dg.options + {goColMoving}
    f.settle()
    f.feed(ekMouseDown, 10 + 64 + 20, 20)
    f.feed(ekMouseMove, 10 + 64 + 60, 20, shift = {ssLeft})
    check ord(dg.fDrag) != 0 and dg.fMoveStarted
    f.feed(ekWindowFocusLost)
    check ord(dg.fDrag) == 0 and not dg.fMoveStarted

suite "misc (findings 13, 14, 15, 19, 20)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    startTimerImpl = startPlatformTimer
    for f in openForms(): f.freeWindow()

  test "an onIdle that fails in a nested loop is reported":
    let was = Application.reraiseErrors
    let handler = Application.onException       # another test's
    Application.reraiseErrors = false
    Application.onException = nil
    var shown: seq[string]
    Application.onShowError = proc(message, details: string) = shown.add message
    var depth = 0
    Application.onIdle = proc() =
      inc depth
      if depth == 1: Application.processMessages()
      elif depth == 2: raise newException(ValueError, "nested idle")
    defer:
      Application.onIdle = nil
      Application.onShowError = nil
      Application.onException = handler
      Application.reraiseErrors = was
    Application.processMessages()
    check shown.len == 1

  test "Application.cursor and withWaitCursor":
    check Application.cursor == crDefault
    expect ValueError:
      Application.withWaitCursor:
        check Application.cursor == crWait
        raise newException(ValueError, "x")
    check Application.cursor == crDefault
    Application.cursor = crCross
    Application.withWaitCursor: check Application.cursor == crWait
    check Application.cursor == crCross
    Application.cursor = crDefault

  test "onActivate and onDeactivate of the application":
    Application.processMessages()
    var log: seq[string]
    Application.onActivate = proc() = log.add "on"
    Application.onDeactivate = proc() = log.add "off"
    defer:
      Application.onActivate = nil
      Application.onDeactivate = nil
    let a = newForm(nil, 200, 100)
    let b = newForm(nil, 200, 100)
    a.show()
    b.show()
    Application.processMessages()
    log.setLen 0
    let was = Application.active
    a.windowActivated(true)
    Application.processMessages()
    check Application.active and log == (if was: newSeq[string]() else: @["on"])
    log.setLen 0
    a.windowActivated(false)            # on to another window of ours
    b.windowActivated(true)
    Application.processMessages()
    check log.len == 0
    b.windowActivated(false)
    if keyboardFocusId() == 0:          # else the video driver gave one the focus
      Application.processMessages()
      check log == @["off"] and not Application.active

  test "openUrl and openFile":
    let real = openUrlImpl
    var got: seq[string]
    openUrlImpl = proc(url: string): bool =
      got.add url
      true
    defer: openUrlImpl = real
    check Application.openUrl("https://nim-lang.org/?a=1&b=2")
    check not Application.openUrl("")
    let dir = getTempDir() / "nimvcl open"
    createDir dir
    let name = dir / "a#b ü.txt"
    writeFile(name, "")
    defer: removeDir dir
    check Application.openFile(name)
    check not Application.openFile(dir / "missing")
    check got[0] == "https://nim-lang.org/?a=1&b=2" and got.len == 2
    check got[1].startsWith("file:///") and got[1].endsWith("/nimvcl%20open/a%23b%20%C3%BC.txt")

  test "a raising dialog callback does not escape":
    let done: FileDialogDone = proc(token: int, ok: bool, files: seq[string],
                                 filter = -1) {.nimcall, gcsafe.} =
      raise newException(ValueError, "done boom")
    deliver(done, 1, true, @["a"])       # must not raise

  test "a popup whose first paint fails is unregistered and releases its content":
    let f = newForm(nil, 200, 100)
    f.show()
    let content = newContainer()
    content.setBounds(0, 0, 50, 30)
    let b = Boom()
    b.initControl(content)
    content.insertControl b
    expect ValueError: discard showPopup(f, content, rectF(10, 10, 40, 20))
    check openPopups().len == 0
    check content.host == nil

  test "open menu popup swallows IME ekTextEditing and Defect in first paint cleans up":
    let f = newForm(nil, 240, 160)
    let ed = newEdit(f, "abc", 10, 10, 120, 26)
    f.show()
    f.settle()
    ed.setFocus()
    let menu = newContainer()
    menu.setBounds(0, 0, 60, 40)
    let pop = showPopup(f, menu, rectF(10, 40, 40, 20), plBelow, pkMenu)
    Application.dispatch(PlatformEvent(kind: ekTextEditing, windowId: f.win.id,
                                       text: "kanji", editStart: 0, editLength: 5))
    check ed.composition.len == 0
    closePopup(pop)
    # Defect during first paint cleans up the popup
    let bad = newContainer()
    bad.setBounds(0, 0, 50, 30)
    bad.onPaint = proc(s: Control, c: Canvas) =
      raise newException(IndexDefect, "paint defect")
    expect IndexDefect: discard showPopup(f, bad, rectF(10, 10, 40, 20))
    check openPopups().len == 0
    check bad.host == nil

  test "paintPopups paints a copy and reports errors per popup":
    let f = newForm(nil, 200, 100)
    f.show()
    let c1 = newContainer()
    c1.setBounds(0, 0, 50, 30)
    let p1 = showPopup(f, c1, rectF(10, 10, 40, 20))
    c1.invalidate()
    var errors = 0
    paintPopups(proc(e: ref CatchableError) = inc errors)
    check errors == 0 and not p1.ui.needsPaint
    closeAllPopups(f)

  test "Timer.enabled stays false when the platform timer cannot start":
    startTimerImpl = proc(ms: uint32, tag: int): uint32 = 0
    let t = newTimer(nil, 100)
    expect IOError: t.enabled = true
    check not t.enabled
    startTimerImpl = proc(ms: uint32, tag: int): uint32 =
      raise newException(IOError, "start failed")
    expect IOError: t.enabled = true
    check not t.enabled and t.fId == 0 and t.fHandle == 0
    startTimerImpl = startPlatformTimer
    t.enabled = true
    check t.enabled
    t.enabled = false

  test "TrackBar min=/max= re-clamp through position= (onChange fires)":
    let tb = newTrackBar()
    tb.max = 10
    tb.position = 8
    var changes = 0
    tb.onChange = proc(s: Control) = inc changes
    tb.max = 5
    check tb.position == 5 and changes == 1
    tb.min = 7                           # max follows
    check tb.position == 7 and tb.max == 7 and changes == 2

  test "Form behaves through a Control reference":
    let f = newForm(nil, 200, 100)
    let c: Control = f
    check not c.visible
    c.visible = true
    check f.visible and c.visible and f.hasWindow
    c.caption = "via control"
    check $getWindowTitle(f.win.window) == "via control"
    check f.caption == "via control"
    c.bringToFront()                     # raises the window, no crash
    c.visible = false
    check not f.visible and not c.visible

suite "fitPrefix (coordinator follow-up)":
  test "a width below one device pixel fits nothing":
    Application.init()
    let f = newForm(nil, 100, 50)
    f.show()
    check f.ctx.fitPrefix("hello", font("", 14), 0) == 0
    check f.ctx.fitPrefix("hello", font("", 14), 0.5) == 0
    check f.ctx.fitPrefix("hello", font("", 14), 1000) == 5
    f.freeWindow()

suite "interaction and lifetime fixes":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "a modal state cancels the press that opened it":
    let f = newForm(nil, 300, 200)
    f.show()
    let a = f.probe(0, 0, 100, 100, focusable = true)
    let b = f.probe(150, 0, 100, 100, focusable = true)
    f.feed(ekMouseDown, 10, 10)
    check f.ui.captured == a
    beginModalState()
    check f.ui.captured == nil
    endModalState()
    f.feed(ekMouseDown, 160, 10)       # goes to what is under the pointer
    check b.downs == 1 and a.downs == 1

  test "showModal cancels the capture of the form below":
    let f = newForm(nil, 300, 200)
    f.show()
    let a = f.probe(0, 0, 100, 100, focusable = true)
    f.feed(ekMouseDown, 10, 10)
    let d = newForm(nil, 100, 80)
    d.onShow = proc(s: Control) = d.modalResult = mrOk
    discard d.showModal()
    check f.ui.captured == nil
    d.freeWindow()

  test "no click for a control the mouse-up handler removed":
    let f = newForm(nil, 300, 200)
    f.show()
    let a = f.probe(0, 0, 100, 100)
    var clicks = 0
    a.onClick = proc(s: Control) = inc clicks
    a.onMouseUp = proc(s: Control, b: MouseButton, sh: ShiftState, x, y: float32) =
      s.parent = nil
    f.feed(ekMouseDown, 10, 10)
    f.feed(ekMouseUp, 10, 10)
    check clicks == 0

  test "freeing a control stops the timers it owns":
    let f = newForm(nil, 300, 200)
    let p = newPanel(f, "", 0, 0, 100, 100)
    startTimerImpl = proc(ms: uint32, tag: int): uint32 = 7
    defer: startTimerImpl = startPlatformTimer
    let t = newTimer(p, 10)
    t.enabled = true
    check t.enabled
    p.free()
    check not t.enabled
    check not dispatchTimer(1_000_000)

  test "a timer posts one event until it is handled":
    let id = 4242
    let h = startPlatformTimer(1, id)
    check h != 0
    sleep(60)
    var n = 0
    var pe: PlatformEvent
    while pollPlatformEvent(pe):
      if pe.kind == ekTimer and pe.timerId == id: inc n
    check n == 1                       # not one per millisecond
    ackPlatformTimer(h)
    sleep(30)
    n = 0
    while pollPlatformEvent(pe):
      if pe.kind == ekTimer and pe.timerId == id: inc n
    stopPlatformTimer(h)
    check n == 1
    while pollPlatformEvent(pe): discard

  test "stopping a fast timer and starting a slow one does not reuse its slot into a spurious tick":
    var handles: seq[uint32]
    for i in 0 ..< 15:
      let fast = startPlatformTimer(1, 7000 + i)
      check fast != 0
      sleep(2)
      stopPlatformTimer(fast)
      let slow = startPlatformTimer(5000, 8000 + i)
      check slow != 0
      handles.add slow
    sleep(20)
    var pe: PlatformEvent
    var spurious = 0
    while pollPlatformEvent(pe):
      if pe.kind == ekTimer:
        if pe.timerId == 0 or pe.timerId >= 8000:
          inc spurious
    for h in handles: stopPlatformTimer(h)
    while pollPlatformEvent(pe): discard
    check spurious == 0

  test "many queued jobs wake the loop once":
    pushWake()
    pushWake()
    pushWake()
    var n = 0
    var pe: PlatformEvent
    while pollPlatformEvent(pe):
      if pe.kind == ekWake: inc n
    check n == 1

suite "numpad keys":
  test "numpad Enter maps to Enter, other keys pass through":
    check mapKey(0x40000058'u32) == keyEnter
    check mapKey(0x0d'u32) == keyEnter
    check mapKey(uint32(keyLeft)) == keyLeft

suite "form close stops timers":
  test "caFree releases the window and stops the form's timers":
    startTimerImpl = proc(ms: uint32, tag: int): uint32 = 7
    defer: startTimerImpl = startPlatformTimer
    let f = newForm(nil, 300, 200)
    let p = newPanel(f, "", 0, 0, 100, 100)
    let t1 = newTimer(f, 10)
    let t2 = newTimer(p, 10)
    t1.enabled = true
    t2.enabled = true
    f.onClose = proc(s: Form, a: var CloseAction) = a = caFree
    f.show()
    f.close()
    check not f.hasWindow
    check not t1.enabled and not t2.enabled

  test "stopTimers visits deeply nested containers in linear time":
    startTimerImpl = proc(ms: uint32, tag: int): uint32 = 7
    defer: startTimerImpl = startPlatformTimer
    let f = newForm(nil, 300, 200)
    var cur: Container = f
    for _ in 0 ..< 28:
      cur = newPanel(cur, "", 0, 0, 100, 100)
    let leafTimer = newTimer(cur, 10)
    leafTimer.enabled = true
    f.show()
    f.freeWindow()
    check not f.hasWindow
    check not leafTimer.enabled

  test "Memo and CodeEdit pause blink and background timers when hidden":
    let f = newForm(nil, 400, 300)
    let mo = newMemo(f, "hello", 10, 10, 150, 80)
    let ce = newCodeEdit(f, "let x = 1\nlet y = 2", 10, 100, 180, 100)
    ce.language = "nim"
    f.show()
    f.settle()
    mo.setFocus()
    check mo.blink != nil and mo.blink.enabled
    f.hide()
    check not mo.blink.enabled
    f.show()
    check mo.blink.enabled
    ce.setFocus()
    check ce.blink != nil and ce.blink.enabled
    f.hide()
    check not ce.blink.enabled
    if ce.warmTimer != nil: check not ce.warmTimer.enabled
    f.show()
    check ce.blink.enabled
    f.freeWindow()

suite "timer events from the SDL timer thread":
  setup:
    Application.init()

  test "pushTimerEvent keeps its plain `proc(id: int)` signature":
    let legacy: proc(id: int) {.nimcall.} = pushTimerEvent
    legacy(424242)                      # an unknown timer id: dispatched and ignored
    var pe: PlatformEvent
    var got = false
    while pollPlatformEvent(pe):
      if pe.kind == ekTimer and pe.timerId == 424242: got = true
    check got

  test "tryPushTimerEvent reports whether the event was queued":
    check tryPushTimerEvent(424243)
    var pe: PlatformEvent
    while pollPlatformEvent(pe): discard

type RaisingDesigner = ref object of DesignHook
method designCancel(d: RaisingDesigner) = raise newException(ValueError, "cancel")

type Detacher = ref object of Control
  victim: Control
method releaseResources(c: Detacher) =
  if c.victim != nil: c.victim.parent = nil

suite "handlers that raise in the input path":
  setup:
    Application.init()
    let f = newForm(nil, 300, 200)
    f.show()

  teardown:
    f.freeWindow()

  test "a click whose handler raises ends the press":
    let a = newButton(f, "A", 10, 10, 80, 30)
    let b = newButton(f, "B", 100, 10, 80, 30)
    var clicks = 0
    a.onClick = proc(s: Control) = raise newException(ValueError, "boom")
    b.onClick = proc(s: Control) = inc clicks
    f.feed(ekMouseDown, 30, 20)
    expect ValueError: f.feed(ekMouseUp, 30, 20)
    check f.ui.captured == nil
    f.feed(ekMouseDown, 120, 20)
    f.feed(ekMouseUp, 120, 20)
    check clicks == 1

  test "hiding a control lets go of it whatever its handlers do":
    let b = newButton(f, "B", 10, 10, 80, 30)
    b.onMouseLeave = proc(s: Control) = raise newException(ValueError, "leave")
    b.onExit = proc(s: Control) = raise newException(IOError, "exit")
    f.feed(ekMouseMove, 30, 20)
    f.feed(ekMouseDown, 30, 20)
    check f.ui.captured == b and f.ui.focusedControl == b
    expect ValueError: b.visible = false          # the first of the two
    check f.ui.captured == nil and f.ui.focusedControl == nil
    check not f.ui.leftButtonDown

  test "hiding a sibling preserves a designer's mouse capture":
    let scope = newPanel(f, "", 0, 0, 100, 100)
    let sibling = newButton(f, "B", 120, 10, 80, 30)
    f.ui.addDesigner(DesignHook(scope: scope))
    f.feed(ekMouseDown, 30, 20)
    check f.ui.leftButtonDown
    sibling.visible = false
    check f.ui.leftButtonDown
    scope.visible = false
    check not f.ui.leftButtonDown

  test "cancelInteraction ends the press when a designer raises":
    f.ui.addDesigner(RaisingDesigner(scope: f))
    f.feed(ekMouseDown, 30, 20)
    check f.ui.leftButtonDown
    expect ValueError: f.ui.cancelInteraction()
    check not f.ui.leftButtonDown

  test "a mnemonic skips collapsed and blocked controls":
    let cp = newCollapsiblePanel(f, "Section", true, 0, 0, 200, 90)
    let hidden = newButton(cp, "&Help", 10, 40, 80, 30)
    let blocked = newButton(f, "&Hold", 10, 100, 80, 30)
    let good = newButton(f, "&Home", 100, 100, 80, 30)
    var log = ""
    hidden.onClick = proc(s: Control) = log.add "hidden "
    blocked.onClick = proc(s: Control) = log.add "blocked "
    good.onClick = proc(s: Control) = log.add "good "
    cp.expanded = false
    blocked.inputBlocked = true
    f.feed(ekKeyDown, shift = {ssAlt}, key = key('h'))
    check log == "good "
    check f.controlAtPoint(pointF(20, 110)) == nil
    check f.controlAtPoint(pointF(20, 110), includeDisabled = true) == blocked

  test "free copes with a control that removes a sibling":
    let p = newPanel(f)
    let d = Detacher()
    d.initControl()
    p.insertControl(d)
    d.victim = newButton(p, "x")
    discard newButton(p, "y")
    p.free()
    check p notin f.children

  test "a popup cannot extend the chain of another form":
    let g = newForm(nil, 200, 100)
    g.show()
    let one = newPanel(nil, "", 0, 0, 50, 50)
    let two = newPanel(nil, "", 0, 0, 50, 50)
    let p = showPopup(f, one, rectF(0, 0, 10, 10))
    expect ValueError: discard showPopup(g, two, rectF(0, 0, 10, 10), parent = p)
    closeAllPopups(nil)
    g.freeWindow()

  test "very long waits are cut to what SDL takes":
    let t = newTimer(f, high(int))
    t.enabled = true
    check t.enabled
    Application.queue(onUiNothing)                 # wakes the wait below
    Application.processMessages(high(int))

  test "an idle hook removed by an earlier one does not run":
    var ran = 0
    Application.addIdleHook("test-a", proc() = Application.removeIdleHook("test-b"))
    Application.addIdleHook("test-b", proc() = inc ran)
    Application.processMessages()
    Application.removeIdleHook("test-a")
    check ran == 0

  test "names of keys":
    check $keyApplication == "Application"

  test "a raising onMouseLeave or onClick leaves no old cursor or hover":
    let a = newButton(f, "a", 0, 0, 50, 50)
    let b = newButton(f, "b", 100, 0, 50, 50)
    a.cursor = crHand
    f.show()
    discard f.paintIfDirty()
    discard f.ui.handle(PlatformEvent(kind: ekMouseMove, x: 10, y: 10))
    check f.ui.hovered == a
    a.onMouseLeave = proc(s: Control) = raise newException(ValueError, "leave")
    expect ValueError: f.removeControl(a)
    check f.ui.hovered == nil
    b.onMouseUp = proc(s: Control, bt: MouseButton, sh: ShiftState, x, y: float32) =
      raise newException(ValueError, "up")
    discard f.ui.handle(PlatformEvent(kind: ekMouseDown, x: 110, y: 10, button: mbLeft, clicks: 1))
    expect ValueError:
      discard f.ui.handle(PlatformEvent(kind: ekMouseUp, x: 110, y: 10, button: mbLeft))
    discard f.paintIfDirty()
    check f.ui.hovered == b
