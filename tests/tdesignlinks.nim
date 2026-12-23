## Designer traversal, structural parent/child links, docking orphan guards,
## layout-managed Flow/Grid drag and Splitter feedback.

import std/[unittest, os]
import nimvcl
import nimvcl/dsl/props_std
export props_std

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32,
          button = mbLeft, clicks = 1, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))

proc moveTo(f: Form, x, y: float32, shift: ShiftState = {}) =
  f.feed(ekMouseMove, x, y, shift = shift)

proc down(f: Form, x, y: float32, shift: ShiftState = {}, clicks = 1,
          button = mbLeft) =
  f.feed(ekMouseDown, x, y, button, clicks, shift)

proc up(f: Form, x, y: float32, shift: ShiftState = {}, button = mbLeft) =
  f.feed(ekMouseUp, x, y, button, 1, shift)

proc click(f: Form, x, y: float32, shift: ShiftState = {}) =
  f.down(x, y, shift)
  f.up(x, y, shift)

proc drag(f: Form, x0, y0, x1, y1: float32, shift: ShiftState = {}) =
  f.down(x0, y0, shift)
  f.moveTo(x0 + (x1 - x0) / 3, y0 + (y1 - y0) / 3, shift + {ssLeft})
  f.moveTo(x1, y1, shift + {ssLeft})
  f.up(x1, y1, shift)

proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k,
                                     shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: k,
                                     shift: shift))

proc tap(f: Form, c: char, shift: ShiftState = {}) = f.tap(key(c), shift)

proc fcx(c: Control): float32 = c.formOrigin.x + c.width / 2
proc fcy(c: Control): float32 = c.formOrigin.y + c.height / 2

proc bytesOf(f: Form, full: bool): string =
  let path = getTempDir() / "nimvcl_designlinks.bmp"
  doAssert f.screenshot(path, full)
  result = readFile(path)
  removeFile path

proc checkSame(f: Form, what: string) =
  discard f.paintIfDirty()
  discard f.paintIfDirty()
  let partial = bytesOf(f, full = false)
  let fresh = bytesOf(f, full = true)
  checkpoint what
  check partial.len == fresh.len
  check partial == fresh

proc newHost(w = 600'f32, h = 440'f32): (Form, FormDesigner) =
  Application.init()
  let f = newForm(nil, w, h)
  f.show()
  discard f.paintIfDirty()
  let d = newFormDesigner(f)
  d.snapLines = false
  d.snapToGrid = false
  (f, d)

suite "designer: PageControl traversal and tab switching":
  test "hits active TabSheet and its children, switches tabs on click, selects PageControl on blank strip":
    let (f, d) = newHost()
    let pc = newPageControl(f, 20, 20, 320, 220)
    let s1 = newTabSheet(pc, "First")
    let s2 = newTabSheet(pc, "Second")
    let b1 = newButton(s1, "OnFirst", 20, 20, 80, 24)
    let b2 = newButton(s2, "OnSecond", 30, 30, 80, 24)
    let hidOnS2 = newButton(s2, "Hidden2", 140, 30, 80, 24)
    hidOnS2.visible = false
    f.relayoutAll()
    discard f.paintIfDirty()

    # Active page (s1) child and body are reachable
    f.click(b1.fcx, b1.fcy)
    check d.primary == Control(b1)
    f.click(s1.formOrigin.x + s1.width - 20, s1.formOrigin.y + s1.height - 20)
    check d.primary == Control(s1)

    # Clicking tab 2 switches activePage and selects s2
    let t2 = pc.tabRect(1)
    let t2x = pc.formOrigin.x + t2.x + t2.w / 2
    let t2y = pc.formOrigin.y + t2.y + t2.h / 2
    f.click(t2x, t2y)
    check pc.activePage == s2
    check d.primary == Control(s2)
    check s2.visible and not s1.visible
    f.checkSame "after switching PageControl tab"

    # Now b2 is selectable; b1 on inactive s1 is NOT hit even with showHidden
    f.click(b2.fcx, b2.fcy)
    check d.primary == Control(b2)
    d.showHidden = true
    f.click(hidOnS2.fcx, hidOnS2.fcy)
    check d.primary == Control(hidOnS2)
    # Clicking where b1 sits on inactive s1 hits s2 (not b1 or s1)
    f.click(s2.formOrigin.x + 25, s2.formOrigin.y + 25)
    check d.primary == Control(s2)
    # Ctrl+A on s2 never selects inactive TabSheet s1
    d.select(s2)
    f.tap('a', {ssCtrl})
    check Control(s1) notin d.selection

    # Clicking empty strip area right of tabs selects PageControl itself
    let blankX = pc.formOrigin.x + pc.width - 15
    let blankY = pc.formOrigin.y + pc.stripHeight / 2
    f.click(blankX, blankY)
    check d.primary == Control(pc)
    f.freeWindow()

  test "PageControl drops and insertNew route controls to active TabSheet, only TabSheet to PageControl":
    let (f, d) = newHost()
    let pc = newPageControl(f, 20, 20, 300, 200)
    let s1 = newTabSheet(pc, "One")
    let s2 = newTabSheet(pc, "Two")
    let outside = newButton(f, "Out", 360, 40, 80, 24)
    f.relayoutAll()
    discard f.paintIfDirty()

    # Dragging outside button onto PageControl body drops into active TabSheet (s1)
    f.drag(outside.fcx, outside.fcy, s1.fcx, s1.fcy)
    check outside.parent == Container(s1)

    # Switching to s2 and creating a button via beginCreate places it in s2
    pc.activePage = s2
    pc.relayout()
    d.createControl = proc(cls: string): Control =
      if cls == "Button": newButton(nil, "New")
      elif cls == "TabSheet": newTabSheet(Container(nil), "Three")
      else: nil
    d.beginCreate("Button")
    f.click(s2.fcx, s2.fcy)
    check d.primary != nil and d.primary.parent == Container(s2)

    # Direct insertNew(pc, Button) is rejected; insertNew(pc, TabSheet) succeeds
    let bad = newButton(nil, "Bad")
    check not d.insertNew(pc, bad, "Button")
    check bad.parent == nil
    bad.free()

    let s3 = newTabSheet(Container(nil), "Three")
    check d.insertNew(pc, s3, "TabSheet")
    check s3.parent == Container(pc)

    # targetContainer resolves PageControl -> activePage for Button, PageControl for TabSheet
    d.select(pc)
    let probeBtn = newButton(nil, "P")
    let probeTab = newTabSheet(Container(nil), "T")
    check d.targetContainer(probeBtn) == Container(pc.activePage)
    check d.targetContainer(probeTab) == Container(pc)
    check d.targetContainerFor("Button") == Container(pc.activePage)
    check d.targetContainerFor("TabSheet") == Container(pc)
    probeBtn.free()
    probeTab.free()

    # Bottom tab strip also switches tabs
    pc.tabPosition = tpBottom
    layoutIfNeeded(pc)
    let t0 = pc.tabRect(0)
    f.click(pc.formOrigin.x + t0.x + t0.w / 2, pc.formOrigin.y + t0.y + t0.h / 2)
    check pc.activePage == s1
    check d.primary == Control(s1)
    f.freeWindow()

suite "designer: ToolBar child traversal and drops":
  test "selects ToolButtons, creates and drops children into ToolBar":
    let (f, d) = newHost()
    let bar = newToolBar(f)
    let tb1 = newToolButton(bar, "Open")
    let sep = newToolButton(bar, "", tbsDivider)
    let tb2 = newToolButton(bar, "Save")
    let btn = newButton(f, "Free", 40, 120, 70, 24)
    f.relayoutAll()
    discard f.paintIfDirty()

    f.click(tb1.fcx, tb1.fcy)
    check d.primary == Control(tb1)
    f.click(sep.fcx, sep.fcy)
    check d.primary == Control(sep)
    f.click(tb2.fcx, tb2.fcy)
    check d.primary == Control(tb2)

    # Blank area of ToolBar selects ToolBar
    f.click(bar.formOrigin.x + bar.width - 20, bar.fcy)
    check d.primary == Control(bar)
    check d.targetContainerFor("ToolButton") == Container(bar)

    # beginCreate on ToolBar inserts into ToolBar
    d.createControl = proc(cls: string): Control =
      if cls == "ToolButton": newToolButton(nil, "Run") else: nil
    d.beginCreate("ToolButton")
    f.click(bar.formOrigin.x + bar.width - 30, bar.fcy)
    check d.primary of ToolButton
    check d.primary.parent == Container(bar)

    # Reparenting onto ToolBar works
    f.drag(btn.fcx, btn.fcy, bar.formOrigin.x + bar.width - 20, bar.fcy)
    check btn.parent == Container(bar)
    f.freeWindow()

suite "designer: DockSite, DockPanel, orphan rejection and overlay exclusion":
  test "DockOverlay is excluded from hit testing, rubber band, Ctrl+A and showHidden":
    let (f, d) = newHost()
    let site = newDockSite(f, 20, 20, 320, 240)
    let dp = newDockPanel(site)
    dp.name = "DockPanel1"
    dp.setBounds(10, 10, 140, 100)
    f.relayoutAll()
    discard f.paintIfDirty()

    var foundOverlay = false
    for ch in site.children:
      if ch.isDockOverlay: foundOverlay = true
    check foundOverlay

    d.showHidden = true
    # Clicking empty area of DockSite hits DockSite, never DockOverlay
    f.click(site.formOrigin.x + 250, site.formOrigin.y + 180)
    check d.primary == Control(site)
    check not d.primary.isDockOverlay

    # Ctrl+drag rubber band inside DockSite selects DockPanel only
    f.drag(site.formOrigin.x + 2, site.formOrigin.y + 2,
           site.formOrigin.x + 300, site.formOrigin.y + 220, {ssCtrl})
    check d.selection == @[Control(dp)]

    # Ctrl+A with DockPanel selected never includes DockOverlay
    d.select(dp)
    f.tap('a', {ssCtrl})
    check d.selection == @[Control(dp)]
    f.checkSame "DockSite with showHidden skips DockOverlay"
    f.freeWindow()

  test "DockSite accepts only DockPanel and rejects orphan DockPanel drops/reparenting both ways":
    let (f, d) = newHost(640, 460)
    # Match NimRAD's custom acceptsChildren callback to verify rules still hold
    d.acceptsChildren = proc(c: Container): bool =
      defaultAccepts(c) or c of DockSite or c of DockPanel

    let panel = newPanel(f, "", 20, 20, 240, 220)
    let site1 = newDockSite(panel, 10, 10, 220, 200)
    let dp1 = newDockPanel(site1)
    dp1.name = "DP1"
    dp1.setBounds(8, 8, 100, 90)
    let innerBtn = newButton(dp1, "In", 10, 10, 60, 24)

    let site2 = newDockSite(f, 300, 20, 220, 200)
    let freePanel = newPanel(f, "", 20, 270, 200, 130)
    let freeBtn = newButton(f, "Free", 300, 280, 80, 24)
    f.relayoutAll()
    discard f.paintIfDirty()

    # Predicate checks
    check d.canAccept(site1, dp1)
    check not d.canAccept(site1, freeBtn)
    check not d.canAccept(f, dp1)
    check not d.canAccept(freePanel, dp1)
    check not d.canAccept(dp1, newDockPanel(nil))
    check d.canAccept(dp1, freeBtn)
    check d.canAcceptClass(site1, "DockPanel")
    check not d.canAcceptClass(site1, "Button")
    check not d.canAcceptClass(f, "DockPanel")
    check not d.canAcceptClass(freePanel, "DockPanel")

    # Direction 1a: dragging freeBtn onto empty area of nested site1 is rejected
    let origFreeX = freeBtn.left
    let origFreeY = freeBtn.top
    f.down(freeBtn.fcx, freeBtn.fcy)
    f.moveTo(site1.formOrigin.x + 170, site1.formOrigin.y + 150, {ssLeft})
    check d.cursor == crNo
    f.up(site1.formOrigin.x + 170, site1.formOrigin.y + 150)
    check freeBtn.parent == Container(f)
    check freeBtn.left == origFreeX and freeBtn.top == origFreeY
    check not d.canUndo

    # Direction 1b: dragging innerBtn from dp1 onto empty area of site1 is rejected
    let origInX = innerBtn.left
    let origInY = innerBtn.top
    f.drag(innerBtn.fcx, innerBtn.fcy, site1.formOrigin.x + 170, site1.formOrigin.y + 150)
    check innerBtn.parent == Container(dp1)
    check innerBtn.left == origInX and innerBtn.top == origInY

    # Valid drop: dragging freeBtn onto dp1 inside site1 succeeds
    f.drag(freeBtn.fcx, freeBtn.fcy, dp1.formOrigin.x + 80, dp1.formOrigin.y + 70)
    check freeBtn.parent == Container(dp1)
    # And back out onto Form succeeds
    f.drag(freeBtn.fcx, freeBtn.fcy, 460, 340)
    check freeBtn.parent == Container(f)

    # Direction 2a: dragging dp1 out of site1 onto Form is rejected
    let origDpX = dp1.left
    let origDpY = dp1.top
    f.down(dp1.formOrigin.x + 80, dp1.formOrigin.y + 70)
    f.moveTo(460, 380, {ssLeft})
    check d.cursor == crNo
    f.up(460, 380)
    check dp1.parent == Container(site1)
    check dp1.left == origDpX and dp1.top == origDpY

    # Direction 2b: dragging dp1 out of site1 onto freePanel is rejected
    f.drag(dp1.formOrigin.x + 80, dp1.formOrigin.y + 70, freePanel.fcx, freePanel.fcy)
    check dp1.parent == Container(site1)

    # Valid DockPanel move within same DockSite
    f.drag(dp1.formOrigin.x + 80, dp1.formOrigin.y + 70,
           site1.formOrigin.x + 140, site1.formOrigin.y + 110)
    check dp1.parent == Container(site1)
    check dp1.left != origDpX or dp1.top != origDpY

    # Valid DockPanel reparent from site1 to site2
    f.drag(dp1.formOrigin.x + 80, dp1.formOrigin.y + 70, site2.fcx, site2.fcy)
    check dp1.parent == Container(site2)

    # beginCreate: DockPanel rejected on Form/Panel, accepted on DockSite; Button rejected on DockSite
    var created: seq[Control]
    d.createControl = proc(cls: string): Control =
      if cls == "DockPanel": newDockPanel(nil)
      elif cls == "Button": newButton(nil, "B")
      else: nil
    d.onCreated = proc(s: FormDesigner, c: Control) = created.add c

    d.beginCreate("DockPanel")
    f.moveTo(460, 380)
    check d.cursor == crNo
    f.click(460, 380)
    check created.len == 0

    d.beginCreate("DockPanel")
    f.click(freePanel.fcx, freePanel.fcy)
    check created.len == 0

    d.beginCreate("Button")
    f.moveTo(site1.fcx, site1.fcy)
    check d.cursor == crNo
    f.click(site1.fcx, site1.fcy)
    check created.len == 0

    d.beginCreate("DockPanel")
    f.moveTo(site1.fcx, site1.fcy)
    check d.cursor == crCross
    f.click(site1.fcx, site1.fcy)
    check created.len == 1
    check created[0] of DockPanel and created[0].parent == Container(site1)
    f.freeWindow()

  test "insertNew and paste/targetContainer reject orphan DockPanel and non-DockPanel in DockSite":
    let (f, d) = newHost()
    let site = newDockSite(f, 20, 20, 260, 200)
    let dp1 = newDockPanel(site)
    dp1.name = "DP1"
    dp1.setBounds(10, 10, 120, 100)
    let panel = newPanel(f, "", 320, 20, 200, 180)
    f.relayoutAll()

    var createdCount = 0
    d.onCreated = proc(s: FormDesigner, c: Control) = inc createdCount

    let orphan = newDockPanel(nil)
    check not d.insertNew(f, orphan, "DockPanel")
    check not d.insertNew(panel, orphan, "DockPanel")
    check not d.insertNew(dp1, orphan, "DockPanel")
    check orphan.parent == nil
    check createdCount == 0

    let strayBtn = newButton(nil, "Stray")
    check not d.insertNew(site, strayBtn, "Button")
    check strayBtn.parent == nil
    check createdCount == 0

    check d.insertNew(site, orphan, "DockPanel")
    check orphan.parent == Container(site)
    check createdCount == 1

    check d.insertNew(dp1, strayBtn, "Button")
    check strayBtn.parent == Container(dp1)
    check createdCount == 2

    # Simulated Ctrl+V paste flow through onPaste + targetContainer + insertNew
    var pasteTargets: seq[Container]
    var pasteOk: seq[bool]
    var clipKind = "DockPanel"
    d.onPaste = proc(s: FormDesigner, target: Container) =
      pasteTargets.add target
      let c = if clipKind == "DockPanel": Control(newDockPanel(nil))
              else: Control(newButton(nil, "Pasted"))
      let resolved = s.targetContainer(c)
      let ok = resolved != nil and s.insertNew(resolved, c, clipKind)
      if not ok: c.free()
      pasteOk.add ok

    # Form selected + paste DockPanel -> rejected
    d.select(f)
    clipKind = "DockPanel"
    f.tap('v', {ssCtrl})
    check pasteTargets[^1] == Container(f)
    check not pasteOk[^1]

    # DockSite selected + paste Button -> rejected
    d.select(site)
    clipKind = "Button"
    f.tap('v', {ssCtrl})
    check pasteTargets[^1] == Container(site)
    check not pasteOk[^1]

    # DockSite selected + paste DockPanel -> accepted into site
    d.select(site)
    clipKind = "DockPanel"
    f.tap('v', {ssCtrl})
    check pasteOk[^1]
    check d.primary of DockPanel and d.primary.parent == Container(site)

    # DockPanel selected + paste DockPanel -> rejected
    d.select(dp1)
    clipKind = "DockPanel"
    f.tap('v', {ssCtrl})
    check not pasteOk[^1]

    # DockPanel selected + paste Button -> accepted into dp1
    d.select(dp1)
    clipKind = "Button"
    f.tap('v', {ssCtrl})
    check pasteOk[^1]
    check d.primary of Button and d.primary.parent == Container(dp1)
    f.freeWindow()

suite "runtime: dockFormPanel and orphan DockPanel guards":
  test "orphan DockPanel operations and dockFormPanel never crash":
    Application.init()
    let f = newForm(nil, 500, 360)
    let site = newDockSite(f, 10, 10, 220, 200)
    let panel = newPanel(f, "", 250, 10, 220, 200)
    let orphanOnForm = newDockPanel(f)
    orphanOnForm.name = "OrphanForm"
    let orphanOnPanel = newDockPanel(panel)
    orphanOnPanel.name = "OrphanPanel"
    let orphanBtn = newButton(orphanOnPanel, "ClickMe", 10, 10, 80, 24)
    let detached = newDockPanel(nil)
    detached.name = "Detached"

    f.show()
    discard f.paintIfDirty()

    # dockFormPanel safely refuses nil and orphans
    check not dockFormPanel(nil)
    check not dockFormPanel(orphanOnForm)
    check not dockFormPanel(orphanOnPanel)
    check not dockFormPanel(detached)
    check orphanOnForm.dockSite == nil
    check orphanOnPanel.state == dpHidden

    # Runtime operations on orphan DockPanels safely no-op instead of crashing
    for p in [orphanOnForm, orphanOnPanel, detached]:
      p.show()
      p.hide()
      p.makeFloating()
      p.dockBack()
      p.activate(focus = true)
      p.setSize(120)
      check not p.close()
      check p.group == nil
      check p.site == nil
      check p.floatForm == nil
      expect ValueError: site.dock(p)
      expect ValueError: site.removePanel(p)

    # Clicking a child inside an orphan DockPanel runs observeEvent safely
    f.click(orphanBtn.fcx, orphanBtn.fcy)

    # Valid direct child of DockSite docks cleanly via dockFormPanel
    let valid = newDockPanel(site)
    valid.name = "ValidPane"
    valid.caption = "Valid"
    check dockFormPanel(valid)
    check valid.dockSite == site
    check valid.state == dpDocked
    check not dockFormPanel(valid)    # idempotent on already-docked panel

    detached.free()
    f.freeWindow()

suite "designer: FlowPanel / GridPanel drag and Splitter feedback":
  test "FlowPanel child drag reorders children with undo/redo and handles":
    let (f, d) = newHost()
    let fp = newFlowPanel(f, 20, 20, 320, 120)
    fp.hGap = 8
    let b1 = newButton(fp, "One", 0, 0, 70, 28)
    let b2 = newButton(fp, "Two", 0, 0, 70, 28)
    let b3 = newButton(fp, "Three", 0, 0, 70, 28)
    f.relayoutAll()
    discard f.paintIfDirty()

    check d.handleMask(b1) == {dhE, dhS, dhSE}
    check fp.children == @[Control(b1), Control(b2), Control(b3)]

    # Drag b1 past the right half of b3 -> reorders to [b2, b3, b1]
    f.down(b1.fcx, b1.fcy)
    f.moveTo(b3.formOrigin.x + b3.width - 4, b3.fcy, {ssLeft})
    f.checkSame "FlowPanel reorder cue"
    f.up(b3.formOrigin.x + b3.width - 4, b3.fcy)
    check fp.children == @[Control(b2), Control(b3), Control(b1)]
    check b2.left < b3.left and b3.left < b1.left

    check d.undo()
    check fp.children == @[Control(b1), Control(b2), Control(b3)]
    check d.redo()
    check fp.children == @[Control(b2), Control(b3), Control(b1)]

    # Drag b1 out of FlowPanel onto Form
    f.drag(b1.fcx, b1.fcy, 400, 260)
    check b1.parent == Container(f)
    check fp.children == @[Control(b2), Control(b3)]
    f.freeWindow()

  test "GridPanel child drag highlights cell, reorders with undo/redo, and hides resize handles":
    let (f, d) = newHost()
    let gp = newGridPanel(f, 20, 20, 240, 160)
    gp.columns = @[gsPercent(50), gsPercent(50)]
    gp.rows = @[gsPercent(50), gsPercent(50)]
    let c0 = newButton(gp, "C0")
    let c1 = newButton(gp, "C1")
    let c2 = newButton(gp, "C2")
    f.relayoutAll()
    discard f.paintIfDirty()

    check d.handleMask(c0) == {}
    check gp.children == @[Control(c0), Control(c1), Control(c2)]

    # Drag c0 to cell (1, 0) (where c2 sits)
    let cell10 = gp.cellRect(1, 0)
    let tx = gp.formOrigin.x + cell10.x + cell10.w / 2
    let ty = gp.formOrigin.y + cell10.y + cell10.h / 2
    f.down(c0.fcx, c0.fcy)
    f.moveTo(tx, ty, {ssLeft})
    f.checkSame "GridPanel target cell highlight"
    f.up(tx, ty)
    check gp.children == @[Control(c1), Control(c2), Control(c0)]
    check c0.top >= cell10.y - 1

    check d.undo()
    check gp.children == @[Control(c0), Control(c1), Control(c2)]
    check d.redo()
    check gp.children == @[Control(c1), Control(c2), Control(c0)]
    f.freeWindow()

  test "Splitter feedback highlights linked neighbour and drags to resize it with undo":
    let (f, d) = newHost()
    let host = newPanel(f, "", 20, 20, 420, 220)
    let leftPane = newPanel(host, "", 0, 0, 140, 220)
    leftPane.align = alLeft
    let sp = newSplitter(host, alLeft)
    let clientPane = newPanel(host, "")
    clientPane.align = alClient
    # Unlinked splitter on the form (no preceding alTop sibling)
    let orphanSp = newSplitter(f, alTop)
    f.relayoutAll()
    discard f.paintIfDirty()

    check sp.neighbour == Control(leftPane)
    check orphanSp.neighbour == nil

    # Select linked splitter: shows neighbour highlight and WE resize cursor
    f.click(sp.fcx, sp.fcy)
    check d.primary == Control(sp)
    f.moveTo(sp.fcx, sp.fcy)
    check d.cursor == crSizeWE
    f.checkSame "linked Splitter feedback"

    # Dragging linked splitter right by 40px resizes leftPane live and records one undo step
    let w0 = leftPane.width
    f.drag(sp.fcx, sp.fcy, sp.fcx + 40, sp.fcy)
    check leftPane.width == w0 + 40
    check d.undo()
    check leftPane.width == w0
    check d.redo()
    check leftPane.width == w0 + 40

    # Selecting unlinked splitter paints warning feedback cleanly
    f.click(orphanSp.fcx, orphanSp.fcy)
    check d.primary == Control(orphanSp)
    f.checkSame "unlinked Splitter warning feedback"
    f.freeWindow()

suite "designer: inherited linked-frame move and anchor undo":
  test "nested linked controls remain selectable but reject changes the host cannot save":
    let (f, d) = newHost(600, 440)
    defer: f.freeWindow()
    let outer = newFrame(f, 10, 10, 400, 300)
    outer.sourceNif = "outer.nif"
    let inner = newFrame(outer, 10, 10, 260, 180)
    inner.sourceNif = "inner.nif"
    let child = newButton(inner, "Fixed", 20, 20, 90, 28)
    d.select(child)
    check d.primary == child
    check d.handleMask(child) == {}
    d.nudge(5, 6)
    d.sizeSelection(200, 80)
    check child.left == 20 and child.top == 20
    check child.width == 90 and child.height == 28
    check not d.undo()

  test "V24: dragging an inherited child inside its linked parent commits position-only move":
    let (f, d) = newHost(600, 440)
    let fr = newFrame(f, 20, 20, 300, 220)
    fr.sourceNif = "card.nif"
    let child = newButton(fr, "Title", 30, 30, 90, 28)
    child.inherited = true
    let outside = newPanel(f, "", 360, 20, 180, 220)
    f.relayoutAll()
    discard f.paintIfDirty()

    let origX = child.left
    let origY = child.top
    # Drag within the linked parent: preview succeeds and commit updates position
    f.drag(child.fcx, child.fcy, child.fcx + 40, child.fcy + 20)
    check child.parent == Container(fr)
    check child.left == origX + 40
    check child.top == origY + 20

    # Undo/redo restores position-only move
    check d.undo()
    check child.left == origX
    check child.top == origY
    check d.redo()
    check child.left == origX + 40
    check child.top == origY + 20

    # Dragging toward an outside container still keeps child inside linked parent
    f.drag(child.fcx, child.fcy, outside.fcx, outside.fcy)
    check child.parent == Container(fr)
    f.freeWindow()

  test "V7: reparent and delete clear anchor refs and undo/redo restores them":
    let (f, d) = newHost(640, 460)
    let p1 = newPanel(f, "", 20, 20, 260, 240)
    let p2 = newPanel(f, "", 320, 20, 260, 240)
    let a = newButton(p1, "A", 20, 30, 70, 28)
    let b = newButton(p1, "B", 120, 30, 70, 28)
    check a.setAnchorSide(akLeft, b, asrBottom, 8)
    check b.setAnchorSide(akTop, p1, asrTop, 30)
    f.relayoutAll()
    discard f.paintIfDirty()

    # Reparent target B into p2 -> clears both incoming (A->B) and outgoing (B->p1)
    f.drag(b.fcx, b.fcy, p2.fcx, p2.fcy)
    check b.parent == Container(p2)
    check a.anchorLeftControl == nil
    check b.anchorTopControl == nil

    # Undo returns B to p1 and restores both anchor links
    check d.undo()
    check b.parent == Container(p1)
    check a.anchorLeftControl == b
    check b.anchorTopControl == Control(p1)

    # Redo reparents B again and clears both links
    check d.redo()
    check b.parent == Container(p2)
    check a.anchorLeftControl == nil
    check b.anchorTopControl == nil

    # Undo back to p1, then delete B and undo delete
    check d.undo()
    check a.anchorLeftControl == b
    d.select(b)
    check d.deleteSelection()
    check a.anchorLeftControl == nil
    check b.anchorTopControl == nil
    check d.undo()
    check b.parent == Container(p1)
    check a.anchorLeftControl == b
    check b.anchorTopControl == Control(p1)
    f.freeWindow()

  test "V7: snapshot/restore delete restores incoming and outgoing anchors":
    let (f, d) = newHost(640, 460)
    let p1 = newPanel(f, "", 20, 20, 260, 240)
    let a = newButton(p1, "A", 20, 30, 70, 28)
    let b = newButton(p1, "B", 120, 30, 70, 28)
    check a.setAnchorSide(akLeft, b, asrBottom, 8)
    check b.setAnchorSide(akTop, p1, asrTop, 30)
    var savedCaption = ""
    d.snapshot = proc(c: Control): string =
      savedCaption = c.caption
      c.caption
    d.restore = proc(snap: string, parent: Container, index: int): Control =
      let nb = newButton(nil, snap, 120, 30, 70, 28)
      parent.insertControl(nb, index)
      nb
    f.relayoutAll()
    discard f.paintIfDirty()

    d.select(b)
    check d.deleteSelection()
    check a.anchorLeftControl == nil
    check d.undo()
    check savedCaption == "B"
    check a.anchorLeftControl != nil
    check a.anchorLeftControl != b
    check a.anchorLeftControl.caption == "B"
    check a.anchorLeftControl.anchorTopControl == Control(p1)
    f.freeWindow()
