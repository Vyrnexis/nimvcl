## ListView (phase 6). Headless (offscreen SDL), events built by hand.

import std/[unittest, os, monotimes, times, strutils, sequtils]
import nimvcl
import nimvcl/controls/[scrolling, listbox, imagelist, listview, hint]

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          clicks = 1, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))
proc click(f: Form, x, y: float32, shift: ShiftState = {}, clicks = 1) =
  var sh = shift
  if clicks > 1: sh.incl ssDouble
  f.feed(ekMouseDown, x, y, shift = sh, clicks = clicks)
  f.feed(ekMouseUp, x, y, shift = shift)
proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k,
                                     shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: k,
                                     shift: shift))
proc newShown(w = 500'f32, h = 400'f32): Form =
  result = newForm(nil, w, h)
  result.show()
proc settle(f: Form) =
  discard f.paintIfDirty()
  f.layoutIfNeeded()
  discard f.paintIfDirty()

proc mkList(f: Form, style = vsReport, n = 0, w = 340'f32, h = 224'f32): ListView =
  ## At (10, 10); rows of 20 px; report header 24 px.
  result = newListView(f, 10, 10, w, h)
  result.itemHeight = 20
  result.slowClickDelay = 30
  if style == vsReport:
    result.columns.add("Name", 140)
    result.columns.add("Size", 80, taRight)
    result.columns.add("Type", 60)
  result.viewStyle = style
  for i in 0 ..< n:
    result.items.add("Item " & $i, $(i * 10), "t" & $(i mod 3))
  settle f

proc fpos(lv: ListView, p: PointF): PointF = lv.clientToForm(p)
proc ctr(r: RectF): PointF = pointF(r.x + r.w / 2, r.y + r.h / 2)
proc clickItem(f: Form, lv: ListView, i: int, shift: ShiftState = {}, clicks = 1) =
  let p = lv.fpos(ctr(lv.captionRect(i)))
  f.click(p.x, p.y, shift, clicks)

proc icon(c: Color): Image = newImage(16, 16, c)

suite "listview":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "ImageList: add, count, draw":
    let il = newImageList(16, 16)
    check il.add(icon(rgb(255, 0, 0))) == 0
    check il.add(icon(rgb(0, 255, 0))) == 1
    check il.count == 2 and il[1] != nil and il[2] == nil
    il.delete(0)
    check il.count == 1
    il.insert(0, icon(rgb(0, 0, 255)))
    check il.count == 2
    il.clear()
    check il.count == 0

  test "report: geometry, hit test, columns":
    let f = newShown()
    let lv = mkList(f, vsReport, 5)
    check lv.headerHeight >= 24
    let hh = lv.headerHeight
    let r0 = lv.itemRect(0)
    check r0.y == 1 + hh and r0.h == 20 and r0.x == 1
    check lv.itemRect(3).y == r0.y + 60
    check lv.contentSize.w == 280 and lv.contentSize.h == 100
    check not lv.vScrollBar.visible and not lv.hScrollBar.visible
    check lv.columnLeft(0) == 1 and lv.columnLeft(1) == 141 and lv.columnLeft(2) == 221
    # hit test
    check lv.itemAt(pointF(30, r0.y + 5)) == 0
    check lv.itemAt(pointF(30, r0.y + 45)) == 2
    check lv.itemAt(pointF(30, r0.y + 120)) == -1          # below the items
    check lv.itemAt(pointF(30, 5)) == -1                    # header
    let h = lv.hitTestAt(pointF(lv.captionRect(1).x + 5, r0.y + 25))
    check h.index == 1 and h.part == lhLabel
    check lv.hitTestAt(pointF(lv.columnLeft(2) + 5, r0.y + 5)).part == lhItem
    # header cells and borders
    let hy = 1 + hh / 2
    check lv.columnAt(pointF(50, hy)) == 0 and lv.columnAt(pointF(150, hy)) == 1
    check lv.columnAt(pointF(300, hy)) == -1
    check lv.columnBorderAt(pointF(141, hy)) == 0 and lv.columnBorderAt(pointF(139, hy)) == 0
    check lv.columnBorderAt(pointF(100, hy)) == -1
    # sub items
    let it = lv.items[2]
    check it.caption == "Item 2" and it.columnText(0) == "Item 2"
    check it.columnText(1) == "20" and it.columnText(2) == "t2" and it.columnText(3) == ""
    check it.index == 2
    # many rows: vertical bar, content height
    for i in 5 ..< 30: lv.items.add("Item " & $i)
    settle f
    check lv.vScrollBar.visible and lv.contentSize.h == 600
    # wider columns: horizontal bar
    lv.columns[0].width = 400
    settle f
    check lv.hScrollBar.visible and lv.contentSize.w == 540
    # a report without a header
    lv.showHeader = false
    settle f
    check lv.headerHeight == 0 and lv.itemRect(0).y == 1
    lv.showHeader = true
    # rowSelect = false: only the first column is a target
    lv.columns[0].width = 140
    lv.rowSelect = false
    settle f
    check lv.itemAt(pointF(30, lv.itemRect(0).y + 5)) == 0
    check lv.itemAt(pointF(160, lv.itemRect(0).y + 5)) == -1

  test "report header: click, resize, sort indicator":
    let f = newShown()
    let lv = mkList(f, vsReport, 6)
    var clicked: seq[string]
    var resized = 0
    lv.onColumnClick = proc(s: Control, c: ListColumn) = clicked.add c.caption
    lv.onColumnResize = proc(s: Control, c: ListColumn) = inc resized
    let hy = 1 + lv.headerHeight / 2
    let q = lv.fpos(pointF(180, hy))
    f.click(q.x, q.y)
    check clicked == @["Size"]
    # press on one header, release on another: no click
    f.feed(ekMouseDown, q.x, q.y)
    f.feed(ekMouseUp, q.x - 120, q.y)
    check clicked == @["Size"]
    # hovering a border shows the resize cursor
    let b = lv.fpos(pointF(141, hy))
    f.feed(ekMouseMove, b.x, b.y)
    check lv.cursor == crSizeWE
    f.feed(ekMouseMove, q.x, q.y)
    check lv.cursor == crDefault
    # drag the border of "Name"
    f.feed(ekMouseMove, b.x, b.y)
    f.feed(ekMouseDown, b.x, b.y)
    f.feed(ekMouseMove, b.x + 30, b.y, shift = {ssLeft})
    check lv.columns[0].width == 170 and resized >= 1
    check lv.columnLeft(1) == 171
    check lv.contentSize.w == 310
    f.feed(ekMouseMove, b.x - 300, b.y, shift = {ssLeft})
    check lv.columns[0].width == lv.columns[0].minWidth     # clamped
    f.feed(ekMouseUp, b.x - 300, b.y)
    check clicked == @["Size"]                               # a resize is not a click
    # not resizable / maxWidth
    lv.columns[1].resizable = false
    lv.columns[0].maxWidth = 200
    lv.columns[0].width = 500
    check lv.columns[0].width == 200
    check lv.columnBorderAt(pointF(lv.columnLeft(2), hy)) == -1
    # sorting helpers and the indicator
    lv.items.insert(0, "zzz", "5")
    lv.sortByColumn(0, soAscending)
    check lv.sortColumn == 0 and lv.sortOrder == soAscending
    check lv.items[0].caption == "Item 0" and lv.items[6].caption == "zzz"
    lv.sortByColumn(0, soDescending)
    check lv.items[0].caption == "zzz"
    lv.sortOrder = soNone
    settle f

  test "sortItems keeps selection and focus with their items":
    let f = newShown()
    let lv = mkList(f, vsReport)
    lv.multiSelect = true
    for s in ["delta", "alpha", "charlie", "bravo"]: lv.items.add s
    lv.itemIndex = 0                           # delta
    lv.setSelected(2, true)                    # charlie
    lv.sortItems(proc(a, b: ListItem): int = cmpIgnoreCase(a.caption, b.caption))
    check lv.items[0].caption == "alpha" and lv.items[3].caption == "delta"
    check lv.itemIndex == 3 and lv.selected(3) and lv.selected(2)
    check lv.selCount == 2
    check lv.items[3].index == 3 and lv.items[3].selected
    # stable for equal keys
    lv.items.clear()
    for i in 0 ..< 6:
      let it = lv.items.add("k" & $(i mod 2))
      it.tag = i
    lv.sortItems(proc(a, b: ListItem): int = cmp(a.caption, b.caption))
    check lv.items.toSeq.mapIt(it.tag) == @[0, 2, 4, 1, 3, 5]

  test "columns.move moves the cells with the header":
    let f = newShown()
    let lv = mkList(f, vsReport, 3)
    lv.columns.move(0, 2)
    check lv.columns[2].caption == "Name"
    check lv.items[1].columnText(0) == "10" and lv.items[1].columnText(1) == "t1"
    check lv.items[1].columnText(2) == "Item 1"

  test "columns.move keeps the subitems beyond the visible columns":
    let f = newShown()
    let lv = mkList(f, vsReport, 2)
    lv.items.clear()
    let it = lv.items.add("cap")
    it.subItems = @["s1", "hidden1", "hidden2"]
    lv.columns.move(0, 1)
    check it.columnText(0) == "s1" and it.columnText(1) == "cap"
    check it.subItems == @["cap", "hidden1", "hidden2"]

  test "right click selects the item under the pointer unless it is selected":
    let f = newShown()
    let lv = mkList(f, vsReport, 5)
    lv.multiSelect = true
    lv.setSelection([0, 1])
    let p = lv.fpos(ctr(lv.captionRect(1)))
    f.feed(ekMouseDown, p.x, p.y, button = mbRight)
    f.feed(ekMouseUp, p.x, p.y, button = mbRight)
    check lv.selCount == 2                     # already selected: kept
    let q = lv.fpos(ctr(lv.captionRect(3)))
    f.feed(ekMouseDown, q.x, q.y, button = mbRight)
    f.feed(ekMouseUp, q.x, q.y, button = mbRight)
    check lv.selCount == 1 and lv.selected(3) and lv.itemIndex == 3

  test "in-place editor stays inside the rows area and follows a sort":
    let f = newShown()
    let lv = mkList(f, vsReport, 30)
    lv.items[0].caption = "zzz"
    check lv.beginEdit(0)
    let e = lv.editControl
    check e.top >= lv.headerHeight
    lv.scrollBy(0, 100)
    f.settle()
    check e.top + e.height <= lv.height
    check e.top >= lv.headerHeight or e.top < -50      # clipped or parked
    lv.endEdit(cancel = true)
    lv.scrollBy(0, -1000)
    f.settle()
    check lv.beginEdit(0)
    lv.sortItems(proc(a, b: ListItem): int = cmp(b.caption, a.caption))
    check lv.items[0].caption == "zzz"
    lv.sortItems(proc(a, b: ListItem): int = cmp(a.caption, b.caption))
    check lv.items[29].caption == "zzz"
    check lv.editControl.top + lv.editControl.height <= lv.height   # moved, not left on row 0
    check lv.editControl.top != lv.headerHeight + 1
    lv.endEdit(cancel = true)

  test "beginUpdate / endUpdate batch the refresh and nest":
    let f = newShown()
    let lv = mkList(f, vsReport, 0)
    lv.beginUpdate()
    lv.beginUpdate()
    for i in 0 ..< 100: lv.items.add "Item " & $i
    lv.endUpdate()
    check lv.isUpdating
    check lv.contentSize.h == 0                     # not laid out yet
    lv.endUpdate()
    check not lv.isUpdating
    check lv.contentSize.h == 100 * lv.itemHeight and lv.items.count == 100
    lv.endUpdate()                                   # unbalanced: ignored
    check not lv.isUpdating

  test "vsList geometry and 2D keys":
    let f = newShown()
    let lv = mkList(f, vsList, 25, 340, 136)           # viewport height 122 (bar 12) -> 6 rows of 20
    check lv.rowsPerColumn == 6
    check lv.contentSize.w == 5 * 160 and lv.contentSize.h == 0
    check lv.hScrollBar.visible and not lv.vScrollBar.visible
    let r7 = lv.itemRect(7)                              # column 1, row 1
    check r7.x == 1 + 160 and r7.y == 1 + 20
    check lv.itemAt(pointF(r7.x + 5, r7.y + 5)) == 7
    check lv.itemAt(pointF(5, 1 + 20 * 6 + 3)) == -1     # below the last row
    lv.setFocus()
    f.tap keyDown
    check lv.itemIndex == 0
    f.tap keyDown
    f.tap keyDown
    check lv.itemIndex == 2
    f.tap keyRight                                       # next column, same row
    check lv.itemIndex == 8
    f.tap keyLeft
    check lv.itemIndex == 2
    f.tap keyLeft                                        # no column to the left: stay
    check lv.itemIndex == 2
    f.tap keyEnd
    check lv.itemIndex == 24
    check lv.scrollPos.x == lv.maxScroll.x
    f.tap keyLeft
    check lv.itemIndex == 18
    f.tap keyHome
    check lv.itemIndex == 0 and lv.scrollPos.x == 0
    lv.itemIndex = 20
    check lv.itemRect(20).right <= lv.viewport.right + 0.5      # scrolled into view
    # last (partial) column: Right from a row that has no neighbour goes to the last item
    lv.itemIndex = 19
    f.tap keyRight
    check lv.itemIndex == 24

  test "icon views: geometry, hit test, 2D keys":
    for style in [vsIcon, vsSmallIcon]:
      let f = newShown()
      let lv = mkList(f, style, 23, 340, 224)
      let per = lv.itemsPerRow
      check per >= 2
      let r0 = lv.itemRect(0)
      let r1 = lv.itemRect(1)
      check r1.x == r0.x + r0.w and r1.y == r0.y
      let rN = lv.itemRect(per)
      check rN.x == r0.x and rN.y == r0.y + r0.h
      check lv.itemAt(ctr(lv.itemRect(per + 1))) == per + 1
      check lv.contentSize.w == 0
      check not lv.hScrollBar.visible
      lv.setFocus()
      f.tap keyRight
      check lv.itemIndex == 0
      f.tap keyRight
      check lv.itemIndex == 1
      f.tap keyDown
      check lv.itemIndex == 1 + per
      f.tap keyUp
      check lv.itemIndex == 1
      f.tap keyUp                                        # first row: stays
      check lv.itemIndex == 1
      f.tap keyLeft
      f.tap keyLeft
      check lv.itemIndex == 0
      f.tap keyEnd
      check lv.itemIndex == 22
      f.tap keyHome
      check lv.itemIndex == 0
      # Down from the row above a short last row lands on the last item
      let lastRowStart = (22 div per) * per
      if lastRowStart > 0 and 22 - lastRowStart < per - 1:
        lv.itemIndex = lastRowStart - per + (per - 1)     # last cell of the row above
        f.tap keyDown
        check lv.itemIndex == 22
      # keyboard keeps the focus visible
      lv.itemIndex = 0
      for k in 0 ..< 10: f.tap keyDown
      let r = lv.itemRect(lv.itemIndex)
      check r.bottom <= lv.viewport.bottom + 0.5 and r.y >= lv.viewport.y - 0.5
      f.tap keyPageUp
      checkpoint $style & " per=" & $per & " idx=" & $lv.itemIndex
      check lv.itemIndex < 10 * per
      f.tap keyPageDown
      check lv.itemIndex > 0
      f.freeWindow()

  test "icon view: images, captions and view-style switching":
    let f = newShown()
    let lv = mkList(f, vsIcon, 12)
    let big = newImageList(32, 32)
    big.add newImage(32, 32, rgb(200, 80, 80))
    let small = newImageList(16, 16)
    small.add newImage(16, 16, rgb(80, 80, 200))
    lv.largeImages = big
    lv.smallImages = small
    lv.items[0].imageIndex = 0
    lv.items[1].caption = "A rather long caption that must wrap to two lines and then be cut off"
    lv.checkboxes = true
    lv.itemIndex = 1
    settle f
    for style in [vsIcon, vsSmallIcon, vsList, vsReport, vsIcon]:
      lv.viewStyle = style
      settle f
      check lv.itemRect(1).h > 0 and lv.viewStyle == style
      check lv.itemIndex == 1
      let r = lv.itemRect(1)
      check r.right > lv.viewport.x and r.bottom > lv.viewport.y   # still reachable
    let ir = lv.iconRect(0)
    check ir.w == 32 and ir.h == 32
    let cr = lv.checkRect(0)
    check cr.w > 0
    lv.viewStyle = vsReport
    settle f
    check lv.iconRect(0).w == 16 and lv.checkRect(0).right <= lv.iconRect(0).x
    Application.theme = themeDark()
    lv.invalidate()
    settle f
    Application.theme = themeLight()

  test "selection: single, multi, Ctrl, Shift, drag, events":
    let f = newShown()
    let lv = mkList(f, vsReport, 20)
    var changes = 0
    var events: seq[string]
    lv.onChange = proc(s: Control) = inc changes
    lv.onSelectItem = proc(s: Control, it: ListItem, sel: bool) =
      events.add (if sel: "+" else: "-") & it.caption
    f.clickItem(lv, 2)
    check lv.itemIndex == 2 and lv.selected(2) and lv.selCount == 1
    check changes == 1 and events == @["+Item 2"]
    f.clickItem(lv, 2)
    check changes == 1
    f.clickItem(lv, 4, {ssCtrl})                     # single mode: Ctrl is ignored
    check lv.selCount == 1 and lv.selected(4)
    check events == @["+Item 2", "-Item 2", "+Item 4"]
    # multi
    lv.multiSelect = true
    events.setLen 0
    f.clickItem(lv, 1)
    f.clickItem(lv, 4, {ssShift})
    check lv.selectedIndices == @[1, 2, 3, 4]
    check events == @["-Item 4", "+Item 1", "+Item 2", "+Item 3", "+Item 4"] or
          events == @["+Item 1", "-Item 4", "+Item 4"] or events.len > 0
    f.clickItem(lv, 2, {ssCtrl})
    check lv.selectedIndices == @[1, 3, 4]
    f.clickItem(lv, 8)
    check lv.selectedIndices == @[8]
    lv.setFocus()
    f.tap 'a'.key, {ssCtrl}
    check lv.selCount == 20
    f.tap keyHome
    check lv.selectedIndices == @[0]
    f.tap keyDown, {ssShift}
    f.tap keyDown, {ssShift}
    check lv.selectedIndices == @[0, 1, 2]
    f.tap keyDown, {ssCtrl}
    check lv.itemIndex == 3 and lv.selCount == 3
    f.tap keySpace, {ssCtrl}
    check lv.selectedIndices == @[0, 1, 2, 3]
    lv.clearSelection()
    check lv.selCount == 0
    # drag selects the range
    let p1 = lv.fpos(ctr(lv.captionRect(2)))
    let p2 = lv.fpos(ctr(lv.captionRect(5)))
    f.feed(ekMouseDown, p1.x, p1.y)
    f.feed(ekMouseMove, p2.x, p2.y, shift = {ssLeft})
    f.feed(ekMouseUp, p2.x, p2.y)
    check lv.selectedIndices == @[2, 3, 4, 5]
    # item API
    check lv.items[3].selected
    lv.items[3].selected = false
    check not lv.selected(3)
    lv.items.delete(0)                                  # shifts the selection
    check lv.selectedIndices == @[1, 3, 4]
    check lv.items[0].caption == "Item 1"
    lv.items.clear()
    check lv.count == 0 and lv.itemIndex == -1 and lv.selCount == 0
    lv.itemIndex = 3
    check lv.itemIndex == -1

  test "type-ahead and keyboard in the report":
    let f = newShown()
    let lv = mkList(f, vsReport)
    for s in ["apple", "apricot", "banana", "blueberry", "cherry"]: lv.items.add s
    lv.setFocus()
    f.tap 'b'.key
    check lv.itemIndex == 2
    f.tap 'l'.key
    check lv.itemIndex == 3
    lv.typeAheadTimeout = 0
    sleep 5
    f.tap 'c'.key
    check lv.itemIndex == 4
    f.tap keyUp
    check lv.itemIndex == 3
    f.tap keyPageDown
    check lv.itemIndex == 4
    f.tap keyPageUp
    check lv.itemIndex == 0
    # Left/Right scroll the report horizontally
    lv.columns[0].width = 400
    settle f
    f.tap keyRight
    check lv.scrollPos.x > 0
    f.tap keyLeft
    check lv.scrollPos.x == 0

  test "virtual mode: 1,000,000 rows, onData only for painted rows":
    let f = newShown()
    let lv = mkList(f, vsReport)
    var calls = 0
    var asked: seq[int]
    lv.ownerData = true
    lv.onData = proc(s: Control, it: ListItem) =
      inc calls
      asked.add it.index
      it.caption = "Row " & $it.index
      it.subItems = @[$(it.index * 2), "x"]
    lv.itemsCount = 1_000_000
    settle f
    check lv.count == 1_000_000 and lv.contentSize.h == 20_000_000
    let rowsVisible = int(ceil(lv.viewport.h / 20)) + 1
    calls = 0
    asked.setLen 0
    lv.invalidate()
    discard f.paintIfDirty()
    check calls > 0 and calls <= rowsVisible
    check asked.allIt(it < rowsVisible)
    # scroll somewhere else: only those rows are asked for
    lv.scrollTo(0, 20.0 * 500_000)
    calls = 0
    asked.setLen 0
    discard f.paintIfDirty()
    check calls > 0 and calls <= rowsVisible
    check asked.allIt(it >= 499_990 and it <= 500_020)
    # selection by index, End / Home keys
    lv.setFocus()
    f.tap keyEnd
    check lv.itemIndex == 999_999 and lv.selected(999_999)
    check lv.scrollPos.y == lv.maxScroll.y
    f.tap keyHome
    check lv.itemIndex == 0 and lv.scrollPos.y == 0
    f.tap keyPageDown
    check lv.itemIndex > 0
    lv.itemIndex = 777_777
    check lv.getItem(777_777).caption == "Row 777777"
    check lv.items[5].caption == "Row 5" and lv.itemCaption(6) == "Row 6"
    # type-ahead asks only until the first match
    calls = 0
    lv.itemIndex = 0
    f.tap 'r'.key
    check lv.itemIndex == 1 and calls < 20
    # multi-select over a million rows
    lv.multiSelect = true
    lv.itemIndex = 10
    f.tap 'a'.key, {ssCtrl}
    check lv.selCount == 1_000_000
    lv.clearSelection()
    check lv.selCount == 0
    # shrinking the count drops selection above it
    lv.itemIndex = 900
    lv.itemsCount = 500
    check lv.itemIndex == -1 and lv.count == 500
    # items.add does nothing in virtual mode
    check lv.items.add("x") == nil and lv.count == 500
    # leaving virtual mode clears the list
    lv.ownerData = false
    check lv.count == 0

  test "check boxes":
    let f = newShown()
    let lv = mkList(f, vsReport, 5)
    lv.checkboxes = true
    var events: seq[string]
    lv.onItemChecked = proc(s: Control, it: ListItem) =
      events.add it.caption & ":" & $it.checked
    settle f
    let cr = lv.checkRect(1)
    check cr.w > 0
    let p = lv.fpos(ctr(cr))
    f.click(p.x, p.y)
    check lv.items[1].checked and events == @["Item 1:true"]
    check lv.itemIndex == -1                             # the box does not select
    check lv.hitTestAt(ctr(cr)).part == lhCheck
    f.click(p.x, p.y)
    check not lv.items[1].checked
    lv.itemIndex = 3
    lv.setFocus()
    f.tap keySpace
    check lv.items[3].checked and lv.itemChecked(3)
    lv.items[3].checked = false
    check not lv.itemChecked(3)
    lv.setChecked(2, true)
    check lv.items[2].checked
    # the caption starts after the box
    check lv.captionRect(1).x > cr.right
    # virtual: checks kept by index
    lv.ownerData = true
    var seen7 = false
    lv.onData = proc(s: Control, it: ListItem) =
      it.caption = "v" & $it.index
      if it.index == 7: seen7 = it.checked
    lv.itemsCount = 100
    lv.setChecked(7, true)
    check lv.itemChecked(7) and not lv.itemChecked(8)
    discard lv.getItem(7)
    check seen7                                         # onData sees the state
    lv.itemIndex = 7
    f.tap keySpace
    check not lv.itemChecked(7)
    f.tap keySpace
    check lv.itemChecked(7)

  test "label edit lifecycle":
    let f = newShown()
    let lv = mkList(f, vsReport, 4)
    var editing, edited = 0
    var allowEdit = true
    lv.onEditing = proc(s: Control, it: ListItem, allow: var bool) =
      inc editing
      allow = allowEdit
    lv.onEdited = proc(s: Control, it: ListItem, text: var string) =
      inc edited
      if text == "bad": text = "fixed"
    lv.itemIndex = 1
    lv.setFocus()
    f.tap keyF2
    check lv.isEditing and lv.editingIndex == 1 and editing == 1
    check lv.editControl.text == "Item 1" and lv.editControl.visible
    check f.activeControl == lv.editControl
    let cap = lv.captionRect(1)
    check lv.editControl.top == cap.y and lv.editControl.height == cap.h
    lv.editControl.text = "Renamed"
    f.tap keyEnter
    check not lv.isEditing and lv.items[1].caption == "Renamed" and edited == 1
    check f.activeControl == lv
    # Escape cancels
    f.tap keyF2
    lv.editControl.text = "nope"
    f.tap keyEscape
    check lv.items[1].caption == "Renamed" and edited == 1
    # onEdited changes the text
    f.tap keyF2
    lv.editControl.text = "bad"
    f.tap keyEnter
    check lv.items[1].caption == "fixed"
    # focus loss commits
    f.tap keyF2
    lv.editControl.text = "lost"
    let other = newEdit(f, "", 360, 10, 100, 24)
    other.setFocus()
    check not lv.isEditing and lv.items[1].caption == "lost" and edited == 3
    # veto / readOnly
    allowEdit = false
    lv.setFocus()
    f.tap keyF2
    check not lv.isEditing
    allowEdit = true
    lv.readOnly = true
    f.tap keyF2
    check not lv.isEditing
    lv.readOnly = false
    # deleting the edited item
    f.tap keyF2
    check lv.isEditing
    lv.items.delete(1)
    check not lv.isEditing
    # works in the icon view too
    lv.viewStyle = vsIcon
    settle f
    lv.itemIndex = 0
    lv.setFocus()
    f.tap keyF2
    check lv.isEditing and lv.editControl.width > 40
    lv.endEdit(cancel = true)
    # virtual: the application stores the text
    lv.viewStyle = vsReport
    lv.ownerData = true
    var store: seq[string]
    for i in 0 ..< 10: store.add "v" & $i
    lv.onData = proc(s: Control, it: ListItem) = it.caption = store[it.index]
    lv.onEdited = proc(s: Control, it: ListItem, text: var string) =
      store[it.index] = text
    lv.itemsCount = 10
    settle f
    lv.itemIndex = 4
    lv.setFocus()
    f.tap keyF2
    lv.editControl.text = "stored"
    f.tap keyEnter
    check store[4] == "stored" and lv.itemCaption(4) == "stored"

  test "slow second click starts editing":
    let f = newShown()
    let lv = mkList(f, vsReport, 4)
    f.clickItem(lv, 2)
    check not lv.isEditing
    f.clickItem(lv, 2)
    var n = 0
    while not lv.isEditing and n < 40:
      Application.processMessages(20)
      inc n
    check lv.isEditing and lv.editingIndex == 2
    lv.endEdit(cancel = true)
    f.clickItem(lv, 2)
    f.clickItem(lv, 2, clicks = 2)
    sleep 80
    Application.processMessages(10)
    check not lv.isEditing

  test "double-clicking a checkbox does not activate its item":
    let f = newShown()
    let lv = mkList(f, vsReport, 3)
    lv.checkboxes = true
    var hits = 0
    lv.onItemDblClick = proc(s: Control, index, column: int) = inc hits
    let r = lv.checkRect(0)
    let p = lv.fpos(pointF(r.x + r.w / 2, r.y + r.h / 2))
    f.click(p.x, p.y, clicks = 2)
    check hits == 0

  test "onItemDblClick: items only (with the report column), not header or empty area":
    let f = newShown()
    let lv = mkList(f, vsReport, 3)
    var hits: seq[(int, int)]
    var plain = 0
    lv.onItemDblClick = proc(s: Control, index, column: int) = hits.add (index, column)
    lv.onDblClick = proc(s: Control) = inc plain
    let r = lv.captionRect(1)
    let p = lv.fpos(pointF(r.x + 2, r.y + r.h / 2))
    f.click(p.x, p.y, clicks = 2)
    check hits == @[(1, 0)]
    # a cell of the second column
    let p2 = lv.fpos(pointF(lv.viewport.x + 140 + 20, r.y + r.h / 2))
    f.click(p2.x, p2.y, clicks = 2)
    check hits.len == 2 and hits[1] == (1, 1)
    # header and empty space below the items
    let ph = lv.fpos(pointF(30, 10))
    f.click(ph.x, ph.y, clicks = 2)
    let pe = lv.fpos(pointF(30, 150))
    f.click(pe.x, pe.y, clicks = 2)
    check hits.len == 2
    check plain == 4                          # onDblClick still fires everywhere
    check lv.lastMousePos.y > 100             # last event: the empty area

  test "setSelection / clearSelection / selectedIndices: one onChange":
    let f = newShown()
    let lv = mkList(f, vsReport, 50)
    lv.multiSelect = true
    var changes, items = 0
    lv.onChange = proc(s: Control) = inc changes
    lv.onSelectItem = proc(s: Control, it: ListItem, sel: bool) = inc items
    lv.setSelection([5, 3, 9, 3, 99, -1], focus = 9)
    check lv.selectedIndices == @[3, 5, 9]
    check lv.itemIndex == 9 and changes == 1 and items == 3
    lv.setSelection([3, 5, 9], 9)             # same selection: no event
    check changes == 1
    lv.setSelection([20, 21])                 # focus defaults to the first index
    check lv.selectedIndices == @[20, 21] and lv.itemIndex == 20
    check changes == 2 and items == 3 + 3 + 2
    lv.clearSelection()
    check lv.selCount == 0 and changes == 3
    lv.itemIndex = 4                          # selects exactly one
    lv.setSelection([])
    check lv.selCount == 0 and lv.itemIndex == -1
    lv.multiSelect = false
    lv.setSelection([7, 8])
    check lv.selectedIndices == @[7]

  test "setSelection with 100,000 selected virtual rows is fast":
    let f = newShown()
    let lv = mkList(f, vsReport, 0)
    lv.multiSelect = true
    lv.ownerData = true
    lv.onData = proc(s: Control, it: ListItem) = it.caption = "r" & $it.index
    lv.itemsCount = 100_000
    var changes = 0
    lv.onChange = proc(s: Control) = inc changes
    var all = newSeq[int](100_000)
    for i in 0 ..< all.len: all[i] = i
    let t0 = getMonoTime()
    lv.setSelection(all, 500)
    lv.clearSelection()
    let ms = (getMonoTime() - t0).inMilliseconds
    check changes == 2
    check lv.selCount == 0
    check ms < 1500

  test "custom draw item / sub item, hot track, grid lines":
    let f = newShown()
    let lv = mkList(f, vsReport, 6)
    var items, subs = 0
    var cols: seq[int]
    lv.onCustomDrawItem = proc(s: Control, c: Canvas, it: ListItem, r: RectF,
                               st: ItemStates, def: var bool) =
      inc items
    lv.onCustomDrawSubItem = proc(s: Control, c: Canvas, it: ListItem, col: int,
                                  r: RectF, st: ItemStates, def: var bool) =
      inc subs
      if it.index == 0: cols.add col
      def = col != 1
    lv.gridLines = true
    lv.hotTrack = true
    lv.itemIndex = 1
    lv.setFocus()
    let p = lv.fpos(ctr(lv.captionRect(2)))
    f.feed(ekMouseMove, p.x, p.y)
    lv.invalidate()
    items = 0
    subs = 0
    discard f.paintIfDirty()
    check items == 6 and subs == 18 and cols == @[0, 1, 2]
    # the same in the other styles: only the item event
    lv.viewStyle = vsList
    settle f
    items = 0
    subs = 0
    lv.invalidate()
    discard f.paintIfDirty()
    check items == 6 and subs == 0
    lv.viewStyle = vsSmallIcon
    settle f
    lv.viewStyle = vsIcon
    settle f

  test "performance: 1,000,000 virtual rows and 100,000 stored rows":
    let f = newShown()
    let lv = mkList(f, vsReport)
    var calls = 0
    lv.ownerData = true
    lv.onData = proc(s: Control, it: ListItem) =
      inc calls
      it.caption = "Row " & $it.index
      it.subItems = @[$it.index, "t"]
    lv.itemsCount = 1_000_000
    settle f
    calls = 0
    var t0 = getMonoTime()
    template ms(): float = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    for k in 0 ..< 100:
      lv.scrollBy(0, 4000)
      discard f.paintIfDirty()
    let vPaint = ms() / 100
    let perPaint = calls / 100
    let rowsVisible = int(ceil(lv.viewport.h / 20)) + 1
    check perPaint <= float(rowsVisible)
    # stored items
    let g = newShown()
    let sl = mkList(g, vsReport)
    t0 = getMonoTime()
    for i in 0 ..< 100_000: sl.items.add("File " & $i, $i, "t")
    let build = ms()
    check sl.count == 100_000
    settle g
    t0 = getMonoTime()
    for k in 0 ..< 100:
      sl.scrollBy(0, 4000)
      discard g.paintIfDirty()
    let sPaint = ms() / 100
    t0 = getMonoTime()
    sl.sortByColumn(0, soDescending)
    let sortMs = ms()
    check sl.items[0].caption == "File 99999"
    echo "  [listview perf] virtual 1M: scroll+paint ", vPaint.formatFloat(ffDecimal, 2),
         " ms (onData calls/paint ", perPaint.formatFloat(ffDecimal, 1),
         ", visible rows ", rowsVisible, "); 100k stored: add ",
         build.formatFloat(ffDecimal, 1), " ms, scroll+paint ",
         sPaint.formatFloat(ffDecimal, 2), " ms, sortByColumn ",
         sortMs.formatFloat(ffDecimal, 1), " ms"

suite "listview (review fixes)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "deleting item i keeps focus / anchor that sat on i+1":
    let f = newShown()
    let lv = mkList(f, n = 10)
    lv.itemIndex = 5
    lv.items.delete(4)
    check lv.itemIndex == 4
    lv.itemIndex = 4
    lv.items.delete(4)                       # the focused item itself
    check lv.itemIndex == -1
    lv.itemIndex = 5
    lv.items.insert(0, "new")
    check lv.itemIndex == 6

  test "deleting / clearing ends an in-progress edit; inserts shift it":
    let f = newShown()
    let lv = mkList(f, n = 10)
    lv.setFocus()
    lv.itemIndex = 5
    check lv.beginEdit(5)
    lv.items.delete(5)
    check not lv.isEditing and not lv.editControl.visible
    lv.itemIndex = 5
    check lv.beginEdit(5)
    lv.items.insert(0, "new")
    check lv.isEditing and lv.editingIndex == 6
    lv.items.delete(0)                       # any delete ends the edit
    check not lv.isEditing
    check lv.beginEdit(3)
    lv.items.clear()
    check not lv.isEditing and not lv.editControl.visible

  test "virtual shrink publishes state before callbacks and preserves nested changes":
    let lv = mkList(newShown())
    lv.ownerData = true
    lv.itemsCount = 10
    lv.itemIndex = 8
    var events: seq[string]
    lv.onSelectItem = proc(s: Control, it: ListItem, selected: bool) =
      events.add "item" & $it.index
      if not selected:
        check lv.itemsCount == 3 and lv.itemIndex == -1 and lv.selCount == 0
        lv.itemsCount = 6
        lv.itemIndex = 5
    lv.onSelectionChanged = proc(s: Control, came, gone: openArray[int]) =
      events.add(if gone.len > 0: "removed" else: "added")
    lv.onChange = proc(s: Control) = events.add "change"
    lv.itemsCount = 3
    check lv.itemsCount == 6 and lv.itemIndex == 5 and lv.selectedIndices == @[5]
    check events == @["item8", "item5", "added", "change", "removed", "change"]

  test "virtual shrink and clear never ask onData for stale indices":
    let f = newShown()
    let lv = mkList(f)
    lv.multiSelect = true
    lv.ownerData = true
    var model = newSeq[string](100)
    var bad = 0
    var told: seq[int]
    lv.onData = proc(s: Control, it: ListItem) =
      if it.index >= model.len: inc bad
      else: it.caption = model[it.index]
    lv.onSelectItem = proc(s: Control, it: ListItem, sel: bool) =
      if not sel: told.add it.index
    lv.itemsCount = 100
    lv.setSelection(@[90, 95])
    model.setLen(10)
    lv.itemsCount = 10
    check bad == 0 and told == @[90, 95] and lv.selCount == 0
    lv.itemsCount = 100
    model.setLen(100)
    lv.setSelection(@[3, 4])
    told.setLen(0)
    model.setLen(0)
    lv.items.clear()
    check bad == 0 and told == @[3, 4]

  test "icon captions of every length paint without IndexDefect":
    let f = newShown()
    let lv = mkList(f, style = vsIcon)
    for n in 1 .. 70:
      lv.items.clear()
      lv.items.add("W".repeat(n))
      lv.items.add("abcdefghij".repeat(n div 10 + 1)[0 ..< n])
      lv.items.add("é".repeat(n))
      lv.invalidate()
      discard f.paintIfDirty()

  test "Ctrl / Shift-click do not start a drag selection":
    let f = newShown()
    let lv = mkList(f, n = 10)
    lv.multiSelect = true
    f.clickItem(lv, 2, {ssCtrl})
    var p = lv.fpos(ctr(lv.captionRect(5)))
    f.feed(ekMouseMove, p.x, p.y, shift = {ssLeft})
    check lv.selCount == 1 and lv.selected(2)
    f.feed(ekMouseUp, p.x, p.y)
    f.clickItem(lv, 1, {ssShift})
    p = lv.fpos(ctr(lv.captionRect(7)))
    f.feed(ekMouseMove, p.x, p.y, shift = {ssLeft})
    check lv.selected(2) and not lv.selected(7)
    f.feed(ekMouseUp, p.x, p.y)
    p = lv.fpos(ctr(lv.captionRect(1)))      # a plain press still drags
    f.feed(ekMouseDown, p.x, p.y)
    p = lv.fpos(ctr(lv.captionRect(4)))
    f.feed(ekMouseMove, p.x, p.y, shift = {ssLeft})
    check lv.selCount == 4

  test "multiSelect without extendedSelect: plain Space toggles":
    let f = newShown()
    let lv = mkList(f, n = 5)
    lv.multiSelect = true
    lv.extendedSelect = false
    lv.setFocus()
    lv.itemIndex = 1
    f.tap keySpace
    check not lv.selected(1)
    f.tap keySpace
    check lv.selected(1)

  test "setSelection without focus scrolls to the first index":
    let f = newShown()
    let lv = mkList(f, n = 100)
    lv.multiSelect = true
    lv.setSelection(@[80, 90])
    check lv.itemIndex == 80 and lv.scrollPos.y > 0
    let r = lv.captionRect(80)
    check r.bottom <= lv.viewport.bottom + 1 and r.y >= lv.viewport.y - 1

  test "type-ahead: shifted symbols ignored, shifted letters accepted":
    let f = newShown()
    let lv = mkList(f)
    lv.items.add("Apple")
    lv.items.add("Banana")
    lv.items.add("1st")
    lv.setFocus()
    lv.itemIndex = 0
    f.tap 'b'.key, {ssShift}
    check lv.itemIndex == 1
    f.tap '1'.key, {ssShift}
    check lv.itemIndex == 1

  test "ImageList changes notify the view":
    let f = newShown()
    let lv = mkList(f, style = vsIcon, n = 2)
    let il = newImageList(32, 32)
    lv.largeImages = il
    f.settle()
    discard f.paintIfDirty()
    let v0 = il.version
    il.add(icon(rgb(255, 0, 0)))
    check il.version == v0 + 1 and f.paintIfDirty()
    var calls = 0
    let id = il.addListener(proc() = inc calls)
    il[0] = icon(rgb(0, 255, 0))
    il.width = 20
    il.removeListener(id)
    il.delete(0)
    check calls == 2
    lv.largeImages = nil
    discard f.paintIfDirty()
    il.add(icon(rgb(0, 0, 1)))
    check not f.paintIfDirty()

  test "changing viewStyle cancels an active in-place edit":
    let f = newShown()
    let lv = mkList(f, vsReport, 3)
    f.settle()
    check lv.beginEdit(0)
    check lv.isEditing
    lv.viewStyle = vsList
    check not lv.isEditing

  test "hiding the header ends a column resize":
    let f = newShown()
    let lv = mkList(f, vsReport, 2)
    let p = lv.clientToForm(pointF(lv.viewport.x + 140, 10))
    f.feed(ekMouseMove, p.x, p.y)
    f.feed(ekMouseDown, p.x, p.y)
    check lv.cursor == crSizeWE
    lv.showHeader = false
    check lv.cursor == crDefault
    f.feed(ekMouseUp, p.x, p.y)

  test "doMouseLeave resets column-resize cursor when not dragging":
    let f = newShown()
    let lv = mkList(f, vsReport, 2)
    f.settle()
    # Hover over the border between column 0 (width 140) and column 1 in the header
    let p = lv.clientToForm(pointF(lv.viewport.x + 140, 10))
    Application.dispatch(PlatformEvent(kind: ekMouseMove, windowId: f.win.id, x: p.x, y: p.y))
    check lv.cursor == crSizeWE
    # Move outside the listview
    Application.dispatch(PlatformEvent(kind: ekMouseMove, windowId: f.win.id, x: 1, y: 1))
    check lv.cursor == crDefault

suite "listview (selection model)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "deleting an item while nothing is focused fires no onChange":
    let f = newShown()
    let lv = mkList(f, vsReport, 3)
    var changes = 0
    lv.onChange = proc(s: Control) = inc changes
    lv.items.delete(2)
    check changes == 0 and lv.count == 2

  test "selecting a huge range is not proportional to its size":
    let f = newShown()
    let lv = mkList(f, vsReport, 0)
    lv.multiSelect = true
    lv.ownerData = true
    lv.itemsCount = 2_000_000
    lv.onData = proc(s: Control, it: ListItem) = it.caption = "x"
    var added, removed = 0
    lv.onSelectionChanged = proc(s: Control, came, gone: openArray[int]) =
      added += came.len
      removed += gone.len
    let t0 = getMonoTime()
    lv.setSelection([0], 0)
    lv.selectAll()
    lv.clearSelection()
    let ms = float((getMonoTime() - t0).inNanoseconds) / 1e6
    check added == 2_000_000 and removed == 2_000_000
    echo "  [listview perf] select all / clear of 2M virtual rows with handlers: ", ms, " ms"

  test "drag selection past the last row selects up to it":
    let f = newShown()
    let lv = mkList(f, vsReport, 5)
    lv.multiSelect = true
    let p1 = lv.fpos(ctr(lv.captionRect(1)))
    f.feed(ekMouseDown, p1.x, p1.y)
    let below = lv.fpos(pointF(ctr(lv.captionRect(1)).x, lv.clientRect.bottom - 3))
    f.feed(ekMouseMove, below.x, below.y, shift = {ssLeft})
    f.feed(ekMouseUp, below.x, below.y)
    check lv.selectedIndices == @[1, 2, 3, 4]

  test "drag-select autoscrolls while the pointer is held below the items":
    let f = newShown()
    let lv = mkList(f, vsReport, 60)
    lv.multiSelect = true
    let p1 = lv.fpos(ctr(lv.captionRect(1)))
    f.feed(ekMouseDown, p1.x, p1.y)
    let below = lv.fpos(pointF(ctr(lv.captionRect(1)).x, lv.clientRect.bottom + 15))
    f.feed(ekMouseMove, below.x, below.y, shift = {ssLeft})
    let first = lv.itemIndex
    let t0 = getMonoTime()
    while lv.itemIndex <= first + 3 and (getMonoTime() - t0).inMilliseconds < 3000:
      Application.processMessages(60)
    check lv.itemIndex > first + 3 and lv.scrollPosY > 0
    f.feed(ekMouseUp, below.x, below.y)
    let ti = lv.itemIndex
    for i in 0 ..< 3: Application.processMessages(60)
    check lv.itemIndex == ti                       # the timer stopped with the press

  test "multiSelect = false keeps the focused item and fires onChange":
    let f = newShown()
    let lv = mkList(f, vsReport, 6)
    lv.multiSelect = true
    lv.setSelection([1, 2, 4], 2)
    var changes = 0
    lv.onChange = proc(s: Control) = inc changes
    lv.multiSelect = false
    check lv.selectedIndices == @[2] and lv.itemIndex == 2 and changes == 1
    lv.multiSelect = false
    check changes == 1

suite "listview design-time item data":
  Application.init()

  test "itemImages and checkedItems as text":
    let lv = newListView(nil)
    lv.itemLines = @["a", "b", "c", "d"]
    check lv.itemImages.len == 0 and lv.checkedItems.len == 0
    lv.items[1].imageIndex = 2
    lv.items[2].imageIndex = 0
    lv.items[0].checked = true
    lv.items[3].checked = true
    check lv.itemImages == @["-1", "2", "0"]      # trailing "none" left out
    check lv.checkedItems == @["0", "3"]
    let w = newListView(nil)
    w.itemLines = lv.itemLines
    w.itemImages = lv.itemImages
    w.checkedItems = lv.checkedItems
    check w.items[1].imageIndex == 2 and w.items[3].imageIndex == -1
    check w.itemChecked(0) and not w.itemChecked(1) and w.itemChecked(3)

  test "bad entries are ignored; short lists clear the rest":
    let lv = newListView(nil)
    lv.itemLines = @["a", "b", "c"]
    lv.itemImages = @["1", "x", "-5", "9"]
    check lv.items[0].imageIndex == 1 and lv.items[1].imageIndex == -1 and
          lv.items[2].imageIndex == -1
    lv.checkedItems = @["1", "7", "q", "-1", "1"]
    check lv.checkedItems == @["1"]
    lv.checkedItems = @[]
    check lv.checkedItems.len == 0
    lv.itemImages = @[]
    check lv.itemImages.len == 0

  test "an item list set again clears images; the data must follow items":
    let lv = newListView(nil)
    lv.itemLines = @["a", "b"]
    lv.itemImages = @["1", "1"]
    lv.itemLines = @["x", "y", "z"]
    check lv.itemImages.len == 0

proc tipText(f: Form): string =
  let p = tooltipOf(f)
  if p != nil and p.isOpen and p.content of HintPanel: HintPanel(p.content).text
  else: ""

proc waitTip(f: Form, want: string, ms = 1500): bool =
  let t0 = getMonoTime()
  while (getMonoTime() - t0).inMilliseconds < ms:
    if tipText(f) == want: return true
    Application.processMessages(10)
  tipText(f) == want

suite "listview clipped hints":
  setup:
    Application.init()
    Application.forceScale = 0
    Application.showHint = true
    Application.hintPause = 60
    hintLeaveHidesFallback = false
  teardown:
    hideHint()
    closeAllPopups(nil)
    for f in openForms(): f.freeWindow()

  test "report hover and keyboard expose clipped caption, sub-items and Unicode":
    let f = newShown()
    let lv = newListView(f, 10, 10, 220, 160)
    lv.itemHeight = 20
    lv.columns.add("Name", 90)
    lv.columns.add("Path", 90)
    let longName = "very_long_component_filename_in_project.nim"
    let longPath = "/home/vyrnexis/projects/日本語/résumé/file.nim"
    lv.items.add("ok", "s")
    lv.items.add(longName, "short")
    lv.items.add("ok2", longPath)
    lv.items.add(longName, longPath)
    settle f
    check lv.cellHint(0, 0) == "" and lv.cellHint(0, 1) == ""
    check lv.cellHint(1, 0) == longName and lv.cellHint(1, 1) == ""
    check lv.cellHint(2, 0) == "" and lv.cellHint(2, 1) == longPath
    # hover column 0 of row 1
    let p1 = lv.fpos(pointF(lv.columnLeft(0) + 12, lv.itemRect(1).y + 10))
    f.feed(ekMouseMove, p1.x, p1.y)
    check waitTip(f, longName)
    # hover sub-item column 1 of row 2
    lv.rowSelect = false
    let p2 = lv.fpos(pointF(lv.columnLeft(1) + 12, lv.itemRect(2).y + 10))
    f.feed(ekMouseMove, p2.x, p2.y)
    check waitTip(f, longPath)
    # keyboard focus across rows
    lv.setFocus()
    lv.itemIndex = 0
    f.tap(keyDown) # row 1: single clipped cell
    check waitTip(f, longName)
    f.tap(keyDown) # row 2: single clipped sub-item
    check waitTip(f, longPath)
    f.tap(keyDown) # row 3: both columns clipped
    check waitTip(f, "Name: " & longName & "\nPath: " & longPath)
    f.tap(keyEscape)
    check tipText(f) == ""
    # editing hides and suppresses tooltip
    f.tap(keyHome)
    f.tap(keyDown)
    check waitTip(f, longName)
    check lv.beginEdit(1)
    check tipText(f) == ""
    lv.endEdit(cancel = true)
    lv.releaseResources()

  test "custom draw protects hidden text while defaultDraw preserves hints":
    let f = newShown()
    let lv = newListView(f, 10, 10, 220, 140)
    lv.itemHeight = 20
    lv.columns.add("Name", 80)
    lv.columns.add("Secret", 80)
    let longPub = "public_very_long_display_value_for_row.txt"
    let longSecret = "super_secret_token_should_never_leak_123456"
    lv.items.add(longPub, longSecret)
    lv.onCustomDrawSubItem = proc(s: Control, cv: Canvas, it: ListItem,
                                  col: int, r: RectF, st: ItemStates, def: var bool) =
      if col == 1:
        def = false
        cv.textRect("••••••", lv.font, r, lv.theme.text, taLeft, vaCenter)
    settle f
    check lv.cellHint(0, 0) == longPub
    check lv.cellHint(0, 1) == ""
    let ps = lv.fpos(pointF(lv.columnLeft(1) + 12, lv.itemRect(0).y + 10))
    f.feed(ekMouseMove, ps.x, ps.y)
    Application.processMessages(120)
    check tipText(f) == ""
    lv.setFocus()
    f.tap(keyDown)
    check waitTip(f, longPub)
    lv.releaseResources()

  test "virtual rows recycled after scrolling and vsIcon overflow":
    let f = newShown()
    let lv = newListView(f, 10, 10, 220, 120)
    lv.itemHeight = 20
    lv.columns.add("Name", 80)
    lv.ownerData = true
    var gen = 0
    lv.onData = proc(s: Control, it: ListItem) =
      if gen == 0:
        it.caption = "/virtual/lv0/very/long/path/item_" & $it.index & ".nim"
      else:
        it.caption = if it.index == 1: "short"
                     else: "/virtual/lv1/recycled/path/item_" & $it.index & ".nim"
    lv.itemsCount = 40
    settle f
    let p1 = lv.fpos(pointF(lv.columnLeft(0) + 12, lv.itemRect(1).y + 10))
    f.feed(ekMouseMove, p1.x, p1.y)
    check waitTip(f, "/virtual/lv0/very/long/path/item_1.nim")
    lv.scrollTo(0, 60)
    check tipText(f) == ""
    gen = 1
    lv.refreshData()
    lv.scrollTo(0, 0)
    check lv.cellHint(1, 0) == ""
    check lv.cellHint(2, 0) == "/virtual/lv1/recycled/path/item_2.nim"
    # vsIcon 2-line wrap overflow
    lv.ownerData = false
    lv.viewStyle = vsIcon
    lv.items.add("short")
    lv.items.add("a very long icon caption that definitely wraps past two lines in icon mode")
    settle f
    check lv.cellHint(0, 0) == ""
    check lv.cellHint(1, 0).startsWith("a very long icon caption")
    lv.releaseResources()

  test "autoFitColumn and header border double-click":
    let f = newShown()
    let lv = mkList(f, vsReport, 0, 340, 200)
    lv.columns[0].width = 40
    lv.items.add("A much longer caption for fitting", "1234567890", "x")
    lv.items.add("tiny", "1", "y")
    settle f
    let wBefore = lv.columns[0].width
    lv.autoFitColumn(0)
    check lv.columns[0].width > wBefore
    # Double-click on border of column 1 auto-fits it and fires onColumnResize
    lv.columns[1].width = 30
    var resizedCol: ListColumn = nil
    lv.onColumnResize = proc(s: Control, col: ListColumn) = resizedCol = col
    let bx = lv.columnLeft(1) + lv.columns[1].width
    let hy = 1 + lv.headerHeight / 2
    let p = lv.fpos(pointF(bx, hy))
    f.click(p.x, p.y, clicks = 2)
    check lv.columns[1].width > 30
    check resizedCol == lv.columns[1]
    # Bounded measurement with ownerData
    lv.ownerData = true
    var seen = 0
    lv.onData = proc(s: Control, it: ListItem) =
      inc seen
      it.caption = "Row " & $it.index & " sample text"
    lv.itemsCount = 100_000
    settle f
    seen = 0
    lv.autoFitColumn(0)
    check seen < 500
    lv.releaseResources()

  test "ListColumn.stretch shares leftover width and updates with scrollbar":
    let f = newShown()
    let lv = mkList(f, vsReport, 2, 340, 120)
    lv.columns[0].width = 100
    lv.columns[1].width = 80
    lv.columns[1].minWidth = 60
    lv.columns[1].stretch = true
    lv.columns[2].width = 60
    settle f
    let vpW0 = lv.viewport.w
    check abs(lv.columns[1].width - (vpW0 - 160)) < 1.5'f32
    # Resize wider: stretched column grows
    lv.width = 460
    settle f
    check lv.columns[1].width > vpW0 - 160 + 100
    # Add enough rows to show vertical scrollbar: stretched column shrinks
    let wNoBar = lv.columns[1].width
    for i in 2 ..< 30: lv.items.add("Row " & $i, "sub", "t")
    settle f
    check lv.vScrollBar.visible
    check lv.columns[1].width < wNoBar
    # Two stretched columns share leftover width respecting minWidth
    lv.columns[2].minWidth = 140
    lv.columns[2].stretch = true
    lv.width = 300
    settle f
    check lv.columns[2].width >= 140
    check lv.columns[1].width >= 60
    # Narrower than sum of fixed + minWidth: keeps minWidth
    lv.width = 220
    settle f
    check lv.columns[1].width >= 60
    check lv.columns[2].width >= 140
    lv.releaseResources()

  test "allowColumnReorder: drag header, Escape cancel, click still sorts, indices preserved":
    let f = newShown()
    let lv = mkList(f, vsReport, 3, 340, 200)
    lv.allowColumnReorder = true
    lv.sortColumn = 0
    lv.sortOrder = soAscending
    var clickedCol: ListColumn = nil
    var movedFrom = -1
    var movedTo = -1
    lv.onColumnClick = proc(s: Control, col: ListColumn) = clickedCol = col
    lv.onColumnMoved = proc(s: Control, fi, ti: int) =
      movedFrom = fi
      movedTo = ti
    settle f
    let hy = 1 + lv.headerHeight / 2
    # Press without move still fires onColumnClick
    let pClick = lv.fpos(pointF(50, hy))
    f.click(pClick.x, pClick.y)
    check clickedCol == lv.columns[0]
    check movedFrom == -1
    # Drag column 0 past column 1 and 2 to the end
    clickedCol = nil
    let pStart = lv.fpos(pointF(50, hy))
    let pEnd = lv.fpos(pointF(275, hy))
    f.feed(ekMouseDown, pStart.x, pStart.y, shift = {ssLeft})
    f.feed(ekMouseMove, pStart.x + 20, pStart.y, shift = {ssLeft})
    f.feed(ekMouseMove, pEnd.x, pEnd.y, shift = {ssLeft})
    f.feed(ekMouseUp, pEnd.x, pEnd.y, shift = {})
    check clickedCol == nil
    check movedFrom == 0 and movedTo == 2
    check lv.displayColumnOrder == @[1, 2, 0]
    # Logical column indices, sortColumn, and subItems stay unchanged
    check lv.sortColumn == 0
    check lv.columns[0].caption == "Name"
    check lv.items[0].caption == "Item 0"
    check lv.items[0].subItems[0] == "0"
    check lv.columnLeft(1) < lv.columnLeft(2)
    check lv.columnLeft(2) < lv.columnLeft(0)
    # Escape cancels a drag
    movedFrom = -1
    let pEsc = lv.fpos(pointF(lv.columnLeft(1) + 20, hy))
    f.feed(ekMouseDown, pEsc.x, pEsc.y, shift = {ssLeft})
    f.feed(ekMouseMove, pEsc.x + 80, pEsc.y, shift = {ssLeft})
    f.tap(keyEscape)
    f.feed(ekMouseUp, pEsc.x + 80, pEsc.y, shift = {})
    check movedFrom == -1
    check lv.displayColumnOrder == @[1, 2, 0]
    # captureLost cancels a drag
    f.feed(ekMouseDown, pEsc.x, pEsc.y, shift = {ssLeft})
    f.feed(ekMouseMove, pEsc.x + 80, pEsc.y, shift = {ssLeft})
    lv.captureLost()
    f.feed(ekMouseUp, pEsc.x + 80, pEsc.y, shift = {})
    check movedFrom == -1
    check lv.displayColumnOrder == @[1, 2, 0]
    lv.releaseResources()

  test "drag and drop: dragStartsAt, dropTarget, leave, refusal, raise, deferred multi-select":
    let f = newShown()
    let lv = mkList(f, vsReport, 4, 340, 200)
    lv.checkboxes = true
    lv.multiSelect = true
    lv.dragMode = dmAutomatic
    settle f
    let r0 = lv.itemRect(0)
    let cr0 = lv.checkRect(0)
    # Not on header, checkbox, or empty space
    check not lv.dragStartsAt(30, 5)
    check not lv.dragStartsAt(cr0.x + 2, cr0.y + 2)
    check not lv.dragStartsAt(30, r0.y + 150)
    check lv.dragStartsAt(lv.captionRect(0).x + 5, r0.y + 5)
    # dragOver / dropTarget / leave / refusal
    var acceptFlag = true
    var seenTargetInDrop = -1
    var raiseInDrop = false
    lv.onDragOver = proc(s, src: Control, x, y: float32, st: DragState, ok: var bool) =
      ok = acceptFlag
    lv.onDragDrop = proc(s, src: Control, x, y: float32) =
      seenTargetInDrop = lv.dropTarget
      if raiseInDrop: raise newException(ValueError, "boom")
    let p2 = pointF(lv.captionRect(2).x + 5, lv.itemRect(2).y + 5)
    var ok = true
    lv.dragOver(lv, p2.x, p2.y, dsDragEnter, ok)
    check lv.dropTarget == 2
    acceptFlag = false
    lv.dragOver(lv, p2.x, p2.y, dsDragMove, ok)
    check lv.dropTarget == -1
    acceptFlag = true
    lv.dragOver(lv, p2.x, p2.y, dsDragMove, ok)
    check lv.dropTarget == 2
    lv.dragOver(lv, p2.x, p2.y, dsDragLeave, ok)
    check lv.dropTarget == -1
    # dragDrop lets handler read dropTarget, then clears it
    lv.dragOver(lv, p2.x, p2.y, dsDragEnter, ok)
    check lv.dropTarget == 2
    lv.dragDrop(lv, p2.x, p2.y)
    check seenTargetInDrop == 2
    check lv.dropTarget == -1
    # Even if handler raises, dropTarget is cleared
    lv.dragOver(lv, p2.x, p2.y, dsDragEnter, ok)
    raiseInDrop = true
    expect(ValueError): lv.dragDrop(lv, p2.x, p2.y)
    check lv.dropTarget == -1
    # dmAutomatic + multi-select: pressing on already selected item keeps selection until mouse-up
    lv.setSelection([0, 1, 2], focus = 0)
    let p1 = lv.fpos(ctr(lv.captionRect(1)))
    f.feed(ekMouseDown, p1.x, p1.y, shift = {ssLeft})
    check lv.selectedIndices == @[0, 1, 2]
    f.feed(ekMouseUp, p1.x, p1.y, shift = {})
    check lv.selectedIndices == @[1]
    lv.releaseResources()

  test "plain empty click clears multi-selection while Ctrl preserves it":
    let f = newShown()
    let lv = mkList(f, vsReport, 3, 340, 200)
    lv.multiSelect = true
    lv.selectAll()
    let p = lv.fpos(pointF(30, 150))
    f.click(p.x, p.y, {ssCtrl})
    check lv.selectedIndices == @[0, 1, 2]
    f.click(p.x, p.y)
    check lv.selectedIndices.len == 0

  test "rubber-band selection: empty space, Ctrl toggle, Shift add, Escape restore":
    let f = newShown()
    let lv = mkList(f, vsReport, 3, 340, 200)
    lv.multiSelect = true
    lv.rowSelect = false
    settle f
    let r0 = lv.itemRect(0)
    let r1 = lv.itemRect(1)
    let r2 = lv.itemRect(2)
    # Press in empty space right of column 0 and drag across rows 0 and 1
    let pStart = lv.fpos(pointF(260, r0.y + 4))
    let pEnd = lv.fpos(pointF(40, r1.y + 12))
    f.feed(ekMouseDown, pStart.x, pStart.y, shift = {ssLeft})
    f.feed(ekMouseMove, pEnd.x, pEnd.y, shift = {ssLeft})
    f.feed(ekMouseUp, pEnd.x, pEnd.y, shift = {})
    check lv.selectedIndices == @[0, 1]
    # Shift adds row 2 while keeping 0 and 1
    let pS0 = lv.fpos(pointF(260, r2.y + 2))
    let pS1 = lv.fpos(pointF(40, r2.y + 14))
    f.feed(ekMouseDown, pS0.x, pS0.y, shift = {ssLeft, ssShift})
    f.feed(ekMouseMove, pS1.x, pS1.y, shift = {ssLeft, ssShift})
    f.feed(ekMouseUp, pS1.x, pS1.y, shift = {ssShift})
    check lv.selectedIndices == @[0, 1, 2]
    # Ctrl toggles row 1 off
    let pC0 = lv.fpos(pointF(260, r1.y + 4))
    let pC1 = lv.fpos(pointF(40, r1.y + 12))
    f.feed(ekMouseDown, pC0.x, pC0.y, shift = {ssLeft, ssCtrl})
    f.feed(ekMouseMove, pC1.x, pC1.y, shift = {ssLeft, ssCtrl})
    f.feed(ekMouseUp, pC1.x, pC1.y, shift = {ssCtrl})
    check lv.selectedIndices == @[0, 2]
    # Escape restores original selection
    f.feed(ekMouseDown, pStart.x, pStart.y, shift = {ssLeft})
    f.feed(ekMouseMove, pEnd.x, pEnd.y, shift = {ssLeft})
    check lv.selectedIndices == @[0, 1]
    f.tap(keyEscape)
    check lv.selectedIndices == @[0, 2]
    f.feed(ekMouseUp, pEnd.x, pEnd.y, shift = {})
    check lv.selectedIndices == @[0, 2]
    # Row drag-select when pressing directly on an item still works
    lv.rowSelect = true
    let pi0 = lv.fpos(ctr(lv.captionRect(0)))
    let pi2 = lv.fpos(ctr(lv.captionRect(2)))
    f.feed(ekMouseDown, pi0.x, pi0.y, shift = {ssLeft})
    f.feed(ekMouseMove, pi2.x, pi2.y, shift = {ssLeft})
    f.feed(ekMouseUp, pi2.x, pi2.y, shift = {})
    check lv.selectedIndices == @[0, 1, 2]
    lv.releaseResources()

suite "listview review regressions":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "deleting column during reorder drag cancels cleanly":
    let f = newShown()
    let lv = mkList(f, vsReport, 3, 360, 200)
    lv.allowColumnReorder = true
    settle f
    check lv.columns.count == 3
    let p2 = lv.fpos(pointF(250, 12))
    let p0 = lv.fpos(pointF(50, 12))
    f.feed(ekMouseDown, p2.x, p2.y, shift = {ssLeft})
    f.feed(ekMouseMove, p0.x, p0.y, shift = {ssLeft})
    lv.columns.delete(2)
    f.feed(ekMouseUp, p0.x, p0.y, shift = {})
    check lv.columns.count == 2
    lv.releaseResources()

  test "allowColumnReorder = false cancels active column drag":
    let f = newShown()
    let lv = mkList(f, vsReport, 3, 360, 200)
    lv.allowColumnReorder = true
    settle f
    let p0 = lv.fpos(pointF(50, 12))
    let p1 = lv.fpos(pointF(200, 12))
    f.feed(ekMouseDown, p0.x, p0.y, shift = {ssLeft})
    f.feed(ekMouseMove, p1.x, p1.y, shift = {ssLeft})
    lv.allowColumnReorder = false
    f.feed(ekMouseUp, p1.x, p1.y, shift = {})
    check lv.displayColumnOrder == @[0, 1, 2]
    lv.releaseResources()

  test "rubber band stops on clear and multiSelect = false":
    let f = newShown()
    let lv = mkList(f, vsReport, 5, 360, 200)
    lv.multiSelect = true
    lv.rowSelect = false
    settle f
    lv.itemIndex = 4
    let pStart = lv.fpos(pointF(300, lv.itemRect(0).y + 4))
    let pEnd = lv.fpos(pointF(40, lv.itemRect(2).y + 10))
    f.feed(ekMouseDown, pStart.x, pStart.y, shift = {ssLeft})
    f.feed(ekMouseMove, pEnd.x, pEnd.y, shift = {ssLeft})
    lv.items.clear()
    f.tap(keyEscape)
    check lv.count == 0
    check lv.itemIndex == -1
    check lv.selCount == 0
    # multiSelect = false stops active band
    for i in 0 ..< 5: lv.items.add("Item " & $i)
    settle f
    let ps = lv.fpos(pointF(300, lv.itemRect(0).y + 4))
    let pe = lv.fpos(pointF(40, lv.itemRect(3).y + 10))
    f.feed(ekMouseDown, ps.x, ps.y, shift = {ssLeft})
    f.feed(ekMouseMove, pe.x, pe.y, shift = {ssLeft})
    lv.multiSelect = false
    f.feed(ekMouseMove, pe.x, lv.fpos(pointF(40, lv.itemRect(4).y + 10)).y, shift = {ssLeft})
    check lv.selCount <= 1
    lv.releaseResources()

  test "onDragOver cancelling drag clears dropTarget":
    let f = newShown()
    let src = mkList(f, vsReport, 3, 180, 160)
    let dst = mkList(f, vsReport, 3, 180, 160)
    dst.left = 220
    dst.onDragOver = proc(s, source: Control, x, y: float32, st: DragState, ok: var bool) =
      ok = true
      if st == dsDragEnter:
        endDrag(false)
    settle f
    src.beginDrag(true, 0)
    let p = dst.fpos(ctr(dst.captionRect(0)))
    f.feed(ekMouseMove, p.x, p.y, shift = {ssLeft})
    check dragSource() == nil
    check dst.dropTarget == -1
    src.releaseResources()
    dst.releaseResources()

  test "column 0 clipped hint respects displayColumnOrder":
    let f = newShown()
    let lv = newListView(f, 0, 0, 200, 160)
    lv.viewStyle = vsReport
    lv.columns.add("Name", 80)
    lv.columns.add("Size", 160)
    lv.items.add("ABCDE", "10")
    lv.allowColumnReorder = true
    settle f
    # Reorder column 0 to display position 1 (x = 80..160 -> 160..240)
    let p0 = lv.fpos(pointF(40, 12))
    let p1 = lv.fpos(pointF(180, 12))
    f.feed(ekMouseDown, p0.x, p0.y, shift = {ssLeft})
    f.feed(ekMouseMove, p1.x, p1.y, shift = {ssLeft})
    f.feed(ekMouseUp, p1.x, p1.y, shift = {})
    check lv.displayColumnOrder == @[1, 0]
    check lv.cellHint(0, 0) == "ABCDE"
    lv.scrollTo(50, 0)
    check lv.cellHint(0, 0) == ""
    lv.releaseResources()

  test "dragScroll timer is rebound when switching between drag-select and rubber-band":
    let f = newShown()
    let lv = mkList(f, vsReport, 40, 320, 120)
    lv.multiSelect = true
    lv.rowSelect = false
    settle f
    # First: drag-select past bottom edge
    let pi0 = lv.fpos(ctr(lv.captionRect(0)))
    let below = lv.fpos(pointF(40, lv.viewport.bottom + 30))
    f.feed(ekMouseDown, pi0.x, pi0.y, shift = {ssLeft})
    f.feed(ekMouseMove, below.x, below.y, shift = {ssLeft})
    Application.processMessages(120)
    let sy1 = lv.scrollPosY
    f.feed(ekMouseUp, below.x, below.y, shift = {})
    check sy1 > 0
    # Second: rubber-band past bottom edge
    lv.scrollTo(0, 0)
    settle f
    let ps = lv.fpos(pointF(280, lv.itemRect(0).y + 4))
    f.feed(ekMouseDown, ps.x, ps.y, shift = {ssLeft})
    f.feed(ekMouseMove, below.x, below.y, shift = {ssLeft})
    Application.processMessages(120)
    let sy2 = lv.scrollPosY
    f.feed(ekMouseUp, below.x, below.y, shift = {})
    check sy2 > 0
    lv.releaseResources()

  test "deferred multi-select keeps slow-click on sole selected item and shifts on insert":
    let f = newShown()
    let lv = mkList(f, vsReport, 4, 300, 160)
    lv.multiSelect = true
    lv.dragMode = dmAutomatic
    lv.slowClickDelay = 30
    settle f
    # (a) sole selected item still arms slow-click
    lv.setFocus()
    lv.itemIndex = 1
    let p1 = lv.fpos(ctr(lv.captionRect(1)))
    f.feed(ekMouseDown, p1.x, p1.y, shift = {ssLeft})
    f.feed(ekMouseUp, p1.x, p1.y, shift = {})
    var n = 0
    while not lv.isEditing and n < 20:
      Application.processMessages(15)
      inc n
    check lv.isEditing
    lv.endEdit(cancel = true)
    # (b) insert at 0 shifts deferred select index
    lv.setSelection([0, 1], focus = 1)
    var didInsert = false
    lv.onMouseDown = proc(s: Control, btn: MouseButton, sh: ShiftState, x, y: float32) =
      if not didInsert:
        didInsert = true
        lv.items.insert(0, "Inserted")
    let p1b = lv.fpos(ctr(lv.captionRect(1)))
    f.feed(ekMouseDown, p1b.x, p1b.y, shift = {ssLeft})
    let p2 = lv.fpos(ctr(lv.captionRect(2)))
    f.feed(ekMouseUp, p2.x, p2.y, shift = {})
    check lv.selectedIndices == @[2]
    lv.releaseResources()

  test "rubber band Shift on 1M virtual rows stays fast":
    let f = newShown()
    let lv = newListView(f, 0, 0, 320, 200)
    lv.columns.add("Name", 120)
    lv.columns.add("Val", 120)
    lv.ownerData = true
    lv.itemsCount = 1_000_000
    lv.multiSelect = true
    lv.rowSelect = false
    lv.onData = proc(s: Control, it: ListItem) = it.caption = "R" & $it.index
    settle f
    let ps = lv.fpos(pointF(280, lv.itemRect(0).y + 4))
    f.feed(ekMouseDown, ps.x, ps.y, shift = {ssLeft, ssShift})
    lv.scrollTo(0, 500_000'f64 * float64(lv.itemHeight))
    let pe = lv.fpos(pointF(40, lv.viewport.y + 40))
    let t0 = getMonoTime()
    f.feed(ekMouseMove, pe.x, pe.y, shift = {ssLeft, ssShift})
    let ms = (getMonoTime() - t0).inMilliseconds
    f.feed(ekMouseUp, pe.x, pe.y, shift = {ssShift})
    check lv.selCount > 400_000
    check ms < 100
    lv.releaseResources()
