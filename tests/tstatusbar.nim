## StatusBar.panelAt: hit-testing against the same layout `paint` and
## `panelRect` use (fixed widths, last panel stretches, size grip).

import std/unittest
import nimvcl

proc mkBar(w = 400'f32): StatusBar =
  result = newStatusBar(nil)
  result.setBounds(0, 0, w, 24)

suite "statusbar panelAt":
  test "no panels: always -1":
    let sb = mkBar()
    check sb.panelAt(0) == -1
    check sb.panelAt(100) == -1
    check sb.panelAt(400) == -1

  test "fixed panels and the stretching last panel":
    let sb = mkBar(400)
    sb.addPanel("one", 100)
    sb.addPanel("two", 80, taCenter)
    sb.addPanel("three", 5, taRight)          # width ignored: fills the rest
    check sb.panelAt(0) == 0
    check sb.panelAt(99.5) == 0
    check sb.panelAt(100) == 1
    check sb.panelAt(179.5) == 1
    check sb.panelAt(180) == 2
    check sb.panelAt(399) == 2
    check sb.panelAt(400) == 2                # the right edge belongs to the last
    # consistent with panelRect
    for i in 0 .. 2:
      let r = sb.panelRect(i)
      check sb.panelAt(r.x + 1) == i
      check sb.panelAt(r.right - 1) == i

  test "outside the bar is -1":
    let sb = mkBar(400)
    sb.addPanel("a", 100)
    sb.addPanel("b", 100)
    check sb.panelAt(-0.5) == -1
    check sb.panelAt(-100) == -1
    check sb.panelAt(400.5) == -1
    check sb.panelAt(1000) == -1

  test "a single panel covers the whole bar":
    let sb = mkBar(250)
    sb.addPanel("only", 40)
    check sb.panelAt(0) == 0
    check sb.panelAt(125) == 0
    check sb.panelAt(250) == 0
    check sb.panelAt(251) == -1

  test "size grip stays part of the last panel":
    let sb = mkBar(400)
    sb.addPanel("a", 100)
    sb.addPanel("b", 100)
    sb.sizeGrip = true
    check sb.panelAt(399) == 1                # inside the grip area
    check sb.panelAt(200) == 1
    check sb.panelAt(99) == 0

  test "changes follow the layout: width, move, delete":
    let sb = mkBar(300)
    sb.addPanel("a", 100)
    sb.addPanel("b", 50)
    sb.addPanel("c", 10)
    check sb.panelAt(120) == 1
    sb.panels[0].width = 200
    check sb.panelAt(120) == 0
    check sb.panelAt(220) == 1
    sb.movePanel(2, 0)                        # c, a, b
    check sb.panelAt(5) == 0                  # c is 10 wide
    check sb.panelAt(15) == 1
    sb.deletePanel(0)
    sb.deletePanel(0)
    check sb.panelAt(299) == 0                # one panel is left: it stretches
    sb.clearPanels()
    check sb.panelAt(10) == -1

  test "narrow bar with overflowing panels":
    let sb = mkBar(150)
    sb.addPanel("a", 100)
    sb.addPanel("b", 100)
    sb.addPanel("c", 100)
    check sb.panelAt(50) == 0
    check sb.panelAt(120) == 1
    check sb.panelAt(150) == 1                # panel c starts past the bar edge

suite "statusbar events and images":
  test "onPanelClick and onPanelDblClick report the panel and skip simplePanel":
    let f = newForm(nil, 400, 100)
    let sb = newStatusBar(f)
    let p0 = sb.addPanel("One", 100)
    let p1 = sb.addPanel("Two", 100)
    var clicks: seq[StatusPanel]
    var dbls: seq[StatusPanel]
    sb.onPanelClick = proc(sender: StatusBar, panel: StatusPanel) =
      check sender == sb
      clicks.add panel
    sb.onPanelDblClick = proc(sender: StatusBar, panel: StatusPanel) =
      check sender == sb
      dbls.add panel
    f.show()
    layoutIfNeeded(f)
    sb.doMouseDown(mbLeft, {}, 20, 10)
    sb.doMouseUp(mbLeft, {}, 20, 10)
    check clicks == @[p0]
    sb.doMouseDown(mbLeft, {}, 150, 10)
    sb.doMouseUp(mbLeft, {}, 150, 10)
    sb.doDblClick()
    check clicks == @[p0, p1]
    check dbls == @[p1]
    # drag from panel 0 to panel 1: no click
    sb.doMouseDown(mbLeft, {}, 20, 10)
    sb.doMouseUp(mbLeft, {}, 150, 10)
    check clicks.len == 2
    # released below the bar: no click
    sb.doMouseDown(mbLeft, {}, 20, 10)
    sb.doMouseUp(mbLeft, {}, 20, sb.height + 30)
    check clicks.len == 2
    # simplePanel suppresses panel events
    sb.simplePanel = true
    sb.doMouseDown(mbLeft, {}, 20, 10)
    sb.doMouseUp(mbLeft, {}, 20, 10)
    sb.doDblClick()
    check clicks.len == 2 and dbls.len == 1
    f.freeWindow()

  test "images and imageIndex render safely and handle reassignment":
    let f = newForm(nil, 400, 100)
    let sb = newStatusBar(f)
    let p0 = sb.addPanel("Ready", 120)
    let p1 = sb.addPanel("Center", 120, taCenter)
    let p2 = sb.addPanel("Right", 120, taRight)
    check p0.imageIndex == -1
    let il1 = newImageList(16, 16)
    let img = newImage(16, 16)
    discard il1.add(img)
    let il2 = newImageList(16, 16)
    discard il2.add(img)
    sb.images = il1
    p0.imageIndex = 0
    p1.imageIndex = 0
    p2.imageIndex = 0
    f.show()
    Application.processMessages()
    sb.images = il2
    Application.processMessages()
    sb.images = nil
    Application.processMessages()
    # freed image list must not crash
    sb.images = il1
    il1.clear()
    Application.processMessages()
    f.freeWindow()
