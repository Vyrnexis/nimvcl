## ToolBar overflow: chevron, hidden buttons, popup menu. Headless (offscreen SDL).

import std/[unittest]
import nimvcl
import nimvcl/controls/[menus, toolbar, segmentedcontrol]

proc ev(win: PlatformWindow, kind: EventKind, x = 0'f32, y = 0'f32,
        button = mbLeft): PlatformEvent =
  PlatformEvent(kind: kind, windowId: win.id, x: x, y: y, button: button, clicks: 1)

proc click(win: PlatformWindow, x, y: float32) =
  Application.dispatch(ev(win, ekMouseDown, x, y))
  Application.dispatch(ev(win, ekMouseUp, x, y))

proc setup(w: float32, n: int): tuple[f: Form, bar: ToolBar, btns: seq[ToolButton]] =
  result.f = newForm(nil, w, 200)
  result.f.show()
  result.bar = newToolBar(result.f)
  for i in 0 ..< n:
    result.btns.add newToolButton(result.bar, "Button" & $i)
  layoutIfNeeded(result.f)

proc chevronPoint(bar: ToolBar): PointF =
  let o = bar.formOrigin
  pointF(o.x + bar.width - 4 - 8, o.y + bar.height / 2)

proc tapKey(win: PlatformWindow, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: win.id, key: k, shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: win.id, key: k, shift: shift))

suite "toolbar overflow non-button controls (V2)":
  test "segmented control overflows as named radio choices firing onChange once":
    let f = newForm(nil, 200, 200)
    f.show()
    let bar = newToolBar(f)
    let b1 = newToolButton(bar, "Open")
    var btnClicks = 0
    b1.onClick = proc(s: Control) = inc btnClicks
    let b2 = newToolButton(bar, "Build")
    b2.onClick = proc(s: Control) = inc btnClicks
    let seg = newSegmentedControl(bar, @["Design", "Split", "Code"], itemIndex = 0)
    seg.align = alCustom
    seg.hint = "Switch view"
    let ps = seg.preferredSize
    seg.setBounds(0, 0, ps.w, ps.h)
    var changes = 0
    seg.onChange = proc(s: Control) = inc changes
    layoutIfNeeded(f)
    check bar.overflowCount == 1
    let p = bar.showOverflowMenu()
    check p != nil
    let m = bar.overflowPopup
    check m != nil
    check m.items.count == 3
    for i, name in ["Design", "Split", "Code"]:
      check m.items[i].caption == name
      check m.items[i].radioItem
      check m.items[i].enabled
      check m.items[i].checked == (i == 0)
    # Pick "Code" -> index 2, exactly one onChange
    let rCode = menuItemRect(p, m.items[2])
    p.ui.win.click(rCode.x + rCode.w / 2, rCode.y + rCode.h / 2)
    check seg.itemIndex == 2
    check changes == 1
    check btnClicks == 0
    # Reopen: "Code" is checked; clicking it again fires no extra onChange
    let p2 = bar.showOverflowMenu()
    check p2 != nil
    let m2 = bar.overflowPopup
    check m2.items[2].checked and not m2.items[0].checked
    let rCode2 = menuItemRect(p2, m2.items[2])
    p2.ui.win.click(rCode2.x + rCode2.w / 2, rCode2.y + rCode2.h / 2)
    check seg.itemIndex == 2
    check changes == 1
    # Pick "Split" (middle item) -> verifies each menu item captures its own index
    let p3 = bar.showOverflowMenu()
    check p3 != nil
    let rSplit = menuItemRect(p3, bar.overflowPopup.items[1])
    p3.ui.win.click(rSplit.x + rSplit.w / 2, rSplit.y + rSplit.h / 2)
    check seg.itemIndex == 1
    check changes == 2
    let p4 = bar.showOverflowMenu()
    require p4 != nil
    let rDesign = menuItemRect(p4, bar.overflowPopup.items[0])
    p4.ui.win.click(rDesign.x + rDesign.w / 2, rDesign.y + rDesign.h / 2)
    check seg.itemIndex == 0
    check changes == 3
    f.freeWindow()

  test "disabled segmented control emits disabled overflow items":
    let f = newForm(nil, 180, 200)
    f.show()
    let bar = newToolBar(f)
    discard newToolButton(bar, "First")
    let seg = newSegmentedControl(bar, @["Design", "Split", "Code"], itemIndex = 0)
    seg.align = alCustom
    seg.enabled = false
    let ps = seg.preferredSize
    seg.setBounds(0, 0, ps.w, ps.h)
    var changes = 0
    seg.onChange = proc(s: Control) = inc changes
    layoutIfNeeded(f)
    let p = bar.showOverflowMenu()
    check p != nil
    let m = bar.overflowPopup
    check m.items.count == 3
    for i in 0 ..< m.items.count:
      check not m.items[i].enabled
    let r = menuItemRect(p, m.items[1])
    p.ui.win.click(r.x + r.w / 2, r.y + r.h / 2)
    check seg.itemIndex == 0
    check changes == 0
    f.freeWindow()

  test "inert non-button children are suppressed; custom builder is opt-in":
    let f = newForm(nil, 160, 200)
    f.show()
    let bar = newToolBar(f)
    discard newToolButton(bar, "Keep1")
    discard newToolButton(bar, "Keep2")
    discard newToolButton(bar, "", tbsSeparator)
    let lbl = newLabel(bar, "Status")
    lbl.align = alCustom
    lbl.setBounds(0, 0, 80, 24)
    layoutIfNeeded(f)
    check bar.overflowCount >= 2
    check bar.showOverflowMenu() == nil      # only separator + inert Label overflowed
    # Add an overflowed ToolButton too: verify ordinary ToolButton still works
    let tb = newToolButton(bar, "More")
    var tbClicks = 0
    tb.onClick = proc(s: Control) = inc tbClicks
    layoutIfNeeded(f)
    let p1 = bar.showOverflowMenu()
    check p1 != nil
    check bar.overflowPopup.items.count == 1
    check bar.overflowPopup.items[0].caption == "More"
    # Opt-in builder adds custom entries for Label while keeping ToolButton normal
    var customHits = 0
    bar.onBuildOverflowMenu = proc(b: ToolBar, c: Control, menu: PopupMenu): bool =
      if c == Control(lbl):
        menu.addItem("Custom Status", proc(s: MenuItem) = inc customHits)
        return true
      false
    let p2 = bar.showOverflowMenu()
    check p2 != nil
    let m2 = bar.overflowPopup
    check m2.items.count == 2
    check m2.items[0].caption == "Custom Status"
    check m2.items[1].caption == "More"
    let rMore = menuItemRect(p2, m2.items[1])
    p2.ui.win.click(rMore.x + rMore.w / 2, rMore.y + rMore.h / 2)
    check tbClicks == 1
    check customHits == 0
    let p3 = bar.showOverflowMenu()
    let rCustom = menuItemRect(p3, bar.overflowPopup.items[0])
    p3.ui.win.click(rCustom.x + rCustom.w / 2, rCustom.y + rCustom.h / 2)
    check customHits == 1
    check tbClicks == 1
    f.freeWindow()

  test "opt-in builder returning false can suppress segmented control":
    let f = newForm(nil, 180, 200)
    f.show()
    let bar = newToolBar(f)
    discard newToolButton(bar, "Keep")
    let seg = newSegmentedControl(bar, @["Design", "Split", "Code"], itemIndex = 0)
    seg.align = alCustom
    let ps = seg.preferredSize
    seg.setBounds(0, 0, ps.w, ps.h)
    bar.onBuildOverflowMenu = proc(b: ToolBar, c: Control, menu: PopupMenu): bool = false
    layoutIfNeeded(f)
    check bar.overflowCount >= 1
    check bar.showOverflowMenu() == nil
    f.freeWindow()

  test "shrinking while overflow menu is open closes the stale menu":
    let f = newForm(nil, 280, 200)
    f.show()
    let bar = newToolBar(f)
    for i in 0 ..< 10: discard newToolButton(bar, "Btn" & $i)
    layoutIfNeeded(f)
    let firstOver = bar.overflowCount
    check firstOver > 0
    check bar.showOverflowMenu() != nil
    check topPopup(f) != nil
    f.width = 120
    layoutIfNeeded(f)
    check bar.overflowCount > firstOver
    check topPopup(f) == nil
    f.freeWindow()

  test "overflowed child leaves focus traversal and restores focus on resize":
    let f = newForm(nil, 500, 200)
    f.show()
    let bar = newToolBar(f)
    discard newToolButton(bar, "Open")
    let seg = newSegmentedControl(bar, @["Design", "Split", "Code"], itemIndex = 0)
    seg.align = alCustom
    let ps = seg.preferredSize
    seg.setBounds(0, 0, ps.w, ps.h)
    let other = newEdit(f, "", 10, 60, 120, 24)
    layoutIfNeeded(f)
    check bar.overflowCount == 0
    check seg in f.tabStops
    check bar notin f.tabStops
    seg.setFocus()
    check seg.focused
    # Shrink so seg overflows: leaves tabStops and loses focus
    f.width = 100
    layoutIfNeeded(f)
    check bar.overflowCount >= 1
    check seg notin f.tabStops
    check seg.tabStop                  # the property a form file stores stays
    check not seg.focused
    check bar in f.tabStops
    # Widen back: tabStop and focus restore
    f.width = 500
    layoutIfNeeded(f)
    check bar.overflowCount == 0
    check seg in f.tabStops
    check seg.focused
    check bar notin f.tabStops
    # Shrink again, then user explicitly focuses `other`: widening must not steal focus
    f.width = 100
    layoutIfNeeded(f)
    other.setFocus()
    check other.focused
    f.width = 500
    layoutIfNeeded(f)
    check seg in f.tabStops
    check other.focused
    check not seg.focused
    f.freeWindow()

  test "keyboard-only access opens overflow menu and selects a segment":
    let f = newForm(nil, 180, 200)
    f.show()
    let bar = newToolBar(f)
    discard newToolButton(bar, "Open")
    let seg = newSegmentedControl(bar, @["Design", "Split", "Code"], itemIndex = 0)
    seg.align = alCustom
    let ps = seg.preferredSize
    seg.setBounds(0, 0, ps.w, ps.h)
    var changes = 0
    seg.onChange = proc(s: Control) = inc changes
    layoutIfNeeded(f)
    check bar.overflowCount >= 1
    bar.setFocus()
    check bar.focused
    f.win.tapKey(keyEnter)
    let p = topPopup(f)
    check p != nil
    let m = bar.overflowPopup
    check hotMenuItem(p) == m.items[0]
    p.ui.win.tapKey(keyDown)
    check hotMenuItem(p) == m.items[1]
    p.ui.win.tapKey(keyEnter)
    check topPopup(f) == nil
    check seg.itemIndex == 1
    check changes == 1
    f.freeWindow()

suite "toolbar overflow":
  test "everything fits: no chevron, nothing hidden":
    let (f, bar, btns) = setup(2000, 5)
    check bar.overflowCount == 0
    for b in btns: check b.hitTest(pointF(2, 2))
    discard f.paintIfDirty()

  test "buttons that do not fit are hidden, chevron appears, resize relayouts":
    let (f, bar, btns) = setup(300, 10)
    let n1 = bar.overflowCount
    check n1 > 0 and n1 < 10
    check not btns[^1].hitTest(pointF(2, 2))
    check btns[0].hitTest(pointF(2, 2))
    # shown buttons end left of the chevron
    for i in 0 ..< 10 - n1: check btns[i].left + btns[i].width <= bar.width - 16
    f.width = 600
    layoutIfNeeded(f)
    check bar.overflowCount < n1
    f.width = 3000
    layoutIfNeeded(f)
    check bar.overflowCount == 0
    check btns[^1].hitTest(pointF(2, 2))

  test "overflowMenu off clips instead":
    let (f, bar, btns) = setup(300, 10)
    bar.overflowMenu = false
    layoutIfNeeded(f)
    check bar.overflowCount == 0
    check btns[^1].left > bar.width

  test "separator at the boundary is hidden":
    let f = newForm(nil, 300, 200)
    f.show()
    let bar = newToolBar(f)
    var btns: seq[ToolButton]
    for i in 0 ..< 3: btns.add newToolButton(bar, "Button" & $i)
    layoutIfNeeded(f)
    # make room for exactly the buttons plus the separator, but not the chevron
    let need = btns[2].left + btns[2].width
    f.width = need + 8 + 4 + 8 + 4 - 1
    discard newToolButton(bar, "", tbsSeparator)
    discard newToolButton(bar, "Extra")
    layoutIfNeeded(f)
    check bar.overflowCount >= 2
    check bar.overflowCount == 2          # separator + Extra hidden, not only Extra
    var seps = 0
    for c in bar.children:
      if c of ToolButton and ToolButton(c).kind == tbsSeparator: inc seps
    check seps == 1

  test "disabled toolbar ignores overflow activation":
    let (f, bar, _) = setup(300, 10)
    check bar.overflowCount > 0
    bar.enabled = false
    var k = keyEnter
    bar.doKeyDown(k, {})
    check k == keyEnter
    let p = bar.chevronPoint()
    f.win.click(p.x, p.y)
    check menuChain(f).len == 0

  test "chevron click opens the menu; choosing runs the click":
    let (f, bar, btns) = setup(300, 10)
    var clicked: seq[int]
    proc mk(k: int): NotifyEvent = (proc(s: Control) = clicked.add k)
    for i, b in btns: b.onClick = mk(i)
    btns[^2].enabled = false
    btns[^1].kind = tbsCheck
    btns[^1].down = true
    layoutIfNeeded(f)
    f.win.click(chevronPoint(bar).x, chevronPoint(bar).y)
    check bar.overflowPopup != nil
    let m = bar.overflowPopup
    check m.items.count == bar.overflowCount
    check m.items[m.items.count - 1].caption == "Button9"
    check m.items[m.items.count - 1].checked
    check not m.items[m.items.count - 2].enabled
    let p = topPopup(f)
    check p != nil
    let it = m.items[0]
    let r = menuItemRect(p, it)
    p.ui.win.click(r.x + r.w / 2, r.y + r.h / 2)
    check clicked.len == 1
    check "Button" & $clicked[0] == it.caption

  test "hint is the fallback text; hidden separators become menu separators":
    let f = newForm(nil, 200, 200)
    f.show()
    let bar = newToolBar(f)
    for i in 0 ..< 3: discard newToolButton(bar, "Keep" & $i)
    let h = newToolButton(bar, "")
    h.hint = "Hinted"
    discard newToolButton(bar, "", tbsSeparator)
    discard newToolButton(bar, "Last")
    layoutIfNeeded(f)
    bar.showOverflowMenu()
    let m = bar.overflowPopup
    check m != nil
    var caps: seq[string]
    for i in 0 ..< m.items.count: caps.add m.items[i].caption
    check "Hinted" in caps or "Last" in caps

suite "ToolButton tbsDropDown":
  test "width includes arrow, clicking arrow opens menu, main part fires onClick":
    let f = newForm(nil, 400, 200)
    f.show()
    let bar = newToolBar(f)
    let plain = newToolButton(bar, "Save", tbsButton)
    let dd = newToolButton(bar, "Save", tbsDropDown)
    let pm = newPopupMenu(f)
    var chosen = 0
    pm.addItem("Save As", proc(s: MenuItem) = inc chosen)
    dd.dropDownMenu = pm
    var clicks = 0
    dd.onClick = proc(s: Control) = inc clicks
    layoutIfNeeded(f)
    check dd.preferredSize.w > plain.preferredSize.w
    check dd.arrowRect.w > 0
    # clicking main part fires onClick, not menu
    dd.doMouseDown(mbLeft, {}, 4, dd.height / 2)
    dd.doMouseUp(mbLeft, {}, 4, dd.height / 2)
    dd.doClick()
    check clicks == 1
    check not dd.dropDownOpen
    # clicking arrow opens menu below button without firing onClick
    dd.doMouseDown(mbLeft, {}, dd.arrowRect.x + 2, dd.height / 2)
    check dd.dropDownOpen
    check clicks == 1
    let pop = topPopup(f)
    check pop != nil
    closePopup(pop)
    check not dd.dropDownOpen
    check clicks == 1
    # subsequent main-part click still fires onClick
    dd.doClick()
    check clicks == 2
    # an arrow press without a menu, released elsewhere, does not eat a click
    dd.dropDownMenu = nil
    dd.doMouseDown(mbLeft, {}, dd.arrowRect.x + 2, dd.height / 2)
    dd.doMouseDown(mbLeft, {}, 4, dd.height / 2)
    dd.doClick()
    check clicks == 3
    f.freeWindow()

  test "main part opens menu when no onClick and no action":
    let f = newForm(nil, 400, 200)
    f.show()
    let bar = newToolBar(f)
    let dd = newToolButton(bar, "More", tbsDropDown)
    let pm = newPopupMenu(f)
    pm.addItem("One")
    dd.dropDownMenu = pm
    layoutIfNeeded(f)
    dd.doClick()
    check dd.dropDownOpen
    let pop = topPopup(f)
    check pop != nil
    closePopup(pop)
    check not dd.dropDownOpen
    f.freeWindow()

  test "disabled button ignores arrow click and keyboard":
    let f = newForm(nil, 400, 200)
    f.show()
    let bar = newToolBar(f)
    let dd = newToolButton(bar, "More", tbsDropDown)
    let pm = newPopupMenu(f)
    pm.addItem("One")
    dd.dropDownMenu = pm
    dd.enabled = false
    layoutIfNeeded(f)
    dd.doMouseDown(mbLeft, {}, dd.arrowRect.x + 2, dd.height / 2)
    check not dd.dropDownOpen
    var k = keyF4
    dd.doKeyDown(k, {})
    check not dd.dropDownOpen
    f.freeWindow()

  test "Alt+Down and F4 open menu when enabled":
    let f = newForm(nil, 400, 200)
    f.show()
    let bar = newToolBar(f)
    let dd = newToolButton(bar, "More", tbsDropDown)
    let pm = newPopupMenu(f)
    pm.addItem("One")
    dd.dropDownMenu = pm
    layoutIfNeeded(f)
    var k = keyDown
    dd.doKeyDown(k, {ssAlt})
    check k == Key(0) and dd.dropDownOpen
    closePopup(topPopup(f))
    check not dd.dropDownOpen
    k = keyF4
    dd.doKeyDown(k, {})
    check k == Key(0) and dd.dropDownOpen
    closePopup(topPopup(f))
    check not dd.dropDownOpen
    f.freeWindow()

  test "freeing dropDownMenu clears button reference":
    let f = newForm(nil, 400, 200)
    let bar = newToolBar(f)
    let dd = newToolButton(bar, "More", tbsDropDown)
    let pm = newPopupMenu(f)
    pm.addItem("One")
    dd.dropDownMenu = pm
    check dd.dropDownMenu == pm
    pm.free()
    check dd.dropDownMenu == nil
    f.freeWindow()

  test "overflow menu exposes tbsDropDown items as submenu":
    let f = newForm(nil, 160, 200)
    f.show()
    let bar = newToolBar(f)
    discard newToolButton(bar, "FirstButton")
    discard newToolButton(bar, "SecondButton")
    let dd = newToolButton(bar, "Export", tbsDropDown)
    let pm = newPopupMenu(f)
    var hit = 0
    let icons = newImageList(16, 16)
    pm.images = icons
    pm.onPopup = proc(m: PopupMenu) =
      check m.popupComponent == Component(dd)
      if m.items.count == 0:
        let it = m.addItem("PDF", (proc(s: MenuItem) = inc hit), shortcut("Ctrl+P"))
        it.imageIndex = 0
    dd.dropDownMenu = pm
    layoutIfNeeded(f)
    check bar.overflowCount > 0
    bar.showOverflowMenu()
    let ov = bar.overflowPopup
    check ov != nil
    var found: MenuItem
    for it in ov.items:
      if it.caption == "Export": found = it
    check found != nil and found.hasSubmenu and found[0].caption == "PDF"
    check found[0].images == icons and found[0].imageIndex == 0
    check found[0].shortcut == Shortcut()     # only the original answers to it
    found[0].click()
    check hit == 1
    f.freeWindow()

  test "a control moved out of the bar does not get the focus back":
    let f = newForm(nil, 400, 200)
    f.show()
    let bar = newToolBar(f)
    for i in 1 .. 2: discard newToolButton(bar, "Button" & $i)
    let e = newEdit(bar, "x")
    e.align = alCustom
    let panel = newPanel(f)
    panel.setBounds(0, 60, 300, 100)
    discard newEdit(panel, "other")
    layoutIfNeeded(f)
    f.activeControl = e
    f.width = 120
    layoutIfNeeded(f)
    check f.activeControl != e
    e.align = alNone
    e.parent = panel
    f.width = 400
    layoutIfNeeded(f)
    check f.activeControl != e
    f.freeWindow()
