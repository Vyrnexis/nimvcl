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
