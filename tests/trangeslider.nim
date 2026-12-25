import std/unittest
import nimvcl
import nimvcl/dsl/[props_std, nfm, propdeps]

suite "RangeSlider":
  test "bounds, gap, minimal movement and setRange":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 200, 32)
    var events = 0
    rs.onChange = proc(s: Control) = inc events

    rs.min = 0
    rs.max = 100
    rs.setRange(20, 80)
    check rs.lowValue == 20 and rs.highValue == 80
    events = 0

    # setRange fires once when both values change
    rs.setRange(30, 70)
    check rs.lowValue == 30 and rs.highValue == 70
    check events == 1

    # minGap pushes the other bound as little as possible
    rs.minGap = 50
    check rs.highValue - rs.lowValue >= 50
    events = 0
    rs.lowValue = 60
    check rs.lowValue == 50 and rs.highValue == 100
    check events == 1

    events = 0
    rs.highValue = 40
    check rs.lowValue == 0 and rs.highValue == 50
    check events == 1

    # gap larger than range keeps the full available span
    rs.minGap = 200
    check rs.lowValue == 0 and rs.highValue == 100

    # min > max moves the other bound
    rs.min = 120
    check rs.min == 120 and rs.max == 120 and rs.lowValue == 120 and rs.highValue == 120

  test "valueText and ValueLink":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 200, 32)
    check rs.hasValue
    rs.setRange(15, 65)
    check rs.valueText == "15..65"
    check rs.setValueText("25..75")
    check rs.lowValue == 25 and rs.highValue == 75
    check not rs.setValueText("bad")
    check not rs.setValueText("10..")
    check not rs.setValueText("..20")
    check not rs.setValueText("10..20x")
    check rs.lowValue == 25 and rs.highValue == 75

  test "keyboard navigation, Space toggle, Ctrl+Tab ignored":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 200, 32)
    rs.min = 0
    rs.max = 100
    rs.lineSize = 2
    rs.pageSize = 10
    rs.setRange(20, 80)
    f.show()
    rs.setFocus()

    var k = keyRight
    rs.doKeyDown(k, {})
    check rs.lowValue == 22 and k == Key(0)

    k = keyPageDown
    rs.doKeyDown(k, {})
    check rs.lowValue == 32 and k == Key(0)

    k = keySpace
    rs.doKeyDown(k, {})
    check rs.activeThumb == atHigh and k == Key(0)

    k = keyLeft
    rs.doKeyDown(k, {})
    check rs.highValue == 78 and k == Key(0)

    k = keyEnd
    rs.doKeyDown(k, {})
    check rs.highValue == 100 and k == Key(0)

    k = keyHome
    rs.doKeyDown(k, {})
    check rs.highValue == 32 and rs.lowValue == 32 and k == Key(0)

    k = keyTab
    rs.doKeyDown(k, {ssCtrl})
    check k == keyTab

  test "mouse drag thumb, filled range drag, track click, overlap decide":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 216, 32) # travel = 200px
    rs.min = 0
    rs.max = 100
    rs.pageSize = 10
    rs.setRange(20, 60)
    f.show()

    # Click track left of low thumb -> moves low by -pageSize
    let cy = rs.lowThumbRect.y + rs.lowThumbRect.h / 2
    rs.doMouseDown(mbLeft, {}, rs.posToAxis(0), cy)
    rs.doMouseUp(mbLeft, {}, rs.posToAxis(0), cy)
    check rs.lowValue == 10 and rs.highValue == 60 and rs.activeThumb == atLow

    # Click track right of high thumb -> moves high by +pageSize
    rs.doMouseDown(mbLeft, {}, rs.posToAxis(100), cy)
    rs.doMouseUp(mbLeft, {}, rs.posToAxis(100), cy)
    check rs.lowValue == 10 and rs.highValue == 70 and rs.activeThumb == atHigh

    # Drag filled range keeping span (60)
    let midX = rs.posToAxis(40)
    rs.doMouseDown(mbLeft, {}, midX, cy)
    check rs.isDragging
    rs.doMouseMove({ssLeft}, midX + 20, cy)
    check rs.highValue - rs.lowValue == 60
    check rs.lowValue == 20 and rs.highValue == 80
    rs.captureLost()
    check not rs.isDragging

    # Both thumbs at the same place: drag direction decides
    rs.setRange(50, 50)
    let sameX = rs.posToAxis(50)
    rs.doMouseDown(mbLeft, {}, sameX, cy)
    rs.doMouseMove({ssLeft}, sameX - 20, cy)
    check rs.activeThumb == atLow and rs.lowValue == 40 and rs.highValue == 50
    rs.doMouseUp(mbLeft, {}, sameX - 20, cy)

    rs.setRange(50, 50)
    rs.doMouseDown(mbLeft, {}, sameX, cy)
    rs.doMouseMove({ssLeft}, sameX + 20, cy)
    check rs.activeThumb == atHigh and rs.lowValue == 50 and rs.highValue == 60
    rs.doMouseUp(mbLeft, {}, sameX + 20, cy)

  test "disabled, hidden, focus loss, handler clears itself":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 216, 32)
    rs.setRange(20, 60)
    f.show()
    rs.onChange = proc(s: Control) =
      RangeSlider(s).onChange = nil
      RangeSlider(s).enabled = false
    let cy = rs.lowThumbRect.y + rs.lowThumbRect.h / 2
    rs.doMouseDown(mbLeft, {}, rs.posToAxis(20), cy)
    rs.doMouseMove({ssLeft}, rs.posToAxis(30), cy)
    check not rs.enabled
    check not rs.isDragging
    check rs.onChange == nil

    # Disabled ignores mouse input
    let before = rs.lowValue
    rs.doMouseDown(mbLeft, {}, rs.posToAxis(0), cy)
    check rs.lowValue == before

  test "large range low(int)..high(int) does not overflow":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 216, 32)
    rs.min = low(int)
    rs.max = high(int)
    rs.frequency = 1
    rs.setRange(low(int) div 2, high(int) div 2)
    check rs.posToAxis(low(int)) >= 0
    check rs.posToAxis(high(int)) >= rs.posToAxis(low(int))
    check rs.valueText == $(low(int) div 2) & ".." & $(high(int) div 2)
    # Paint in light and dark themes
    f.show()
    for th in [themeLight(), themeDark()]:
      f.theme = th
      rs.invalidate()
      discard f.paintIfDirty()

  test "accessibility, propdeps and roundtrip":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 200, 32)
    rs.name = "price"
    rs.min = -50
    rs.max = 50
    rs.minGap = 10
    rs.setRange(-20, 30)
    let snap = buildA11ySnapshot(f)
    var found = false
    for n in snap.nodes:
      if n.control == rs:
        found = true
        check n.role == arSlider
        check n.value == "-20..30"
    check found
    check "min" in depsOf("lowValue") and "minGap" in depsOf("highValue")
    let g = loadNfm(formToNfm(f))
    let grs = RangeSlider(g.findComponent("price"))
    check grs != nil and grs.min == -50 and grs.max == 50 and grs.minGap == 10
    check grs.lowValue == -20 and grs.highValue == 30

  test "one wheel event is one change":
    let f = newForm(nil, 400, 200)
    let rs = newRangeSlider(f, 10, 10, 200, 32)
    rs.setRange(20, 80)
    f.show()
    f.activeControl = rs
    var changes = 0
    rs.onChange = proc(s: Control) = inc changes
    var handled = false
    rs.doMouseWheel({}, 0, 5, handled)
    check handled and changes == 1 and rs.lowValue == 25
    rs.lineSize = high(int)
    handled = false
    rs.doMouseWheel({}, 0, 5, handled)
    check rs.lowValue == 80
    f.freeWindow()
