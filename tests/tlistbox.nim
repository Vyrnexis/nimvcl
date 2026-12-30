## ListBox (phase 5). Headless (offscreen SDL), events built by hand.

import std/[unittest, os, monotimes, times, random, sets]
import nimvcl
import nimvcl/controls/[scrollbar, scrolling, scrollbox, listbox, indexset, hint]

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          clicks = 1, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))
proc moveTo(f: Form, x, y: float32) = f.feed(ekMouseMove, x, y)
proc click(f: Form, x, y: float32, shift: ShiftState = {}, clicks = 1) =
  f.feed(ekMouseDown, x, y, shift = shift, clicks = clicks)
  f.feed(ekMouseUp, x, y, shift = shift)
proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k,
                                     shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: k,
                                     shift: shift))
proc newShown(w = 400'f32, h = 300'f32): Form =
  result = newForm(nil, w, h)
  result.show()

proc settle(f: Form) =
  discard f.paintIfDirty()
  f.layoutIfNeeded()

const LB = (x: 10'f32, y: 10'f32)    # list position inside the form

proc rowY(i: int): float32 = LB.y + 1 + float32(i) * 20 + 10   # centre of row i
const rowX = LB.x + 30'f32

proc mkList(f: Form, n: int, h = 202'f32): ListBox =
  ## 150 wide, `h` high (viewport = h - 2), rows of 20 px.
  result = newListBox(f, LB.x, LB.y, 150, h)
  result.itemHeight = 20
  for i in 0 ..< n: result.add "Item " & $i
  settle f

suite "listbox":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "right-click keeps selected rows or selects the context target":
    let f = newShown()
    let lb = mkList(f, 5)
    lb.multiSelect = true
    lb.setSelection([1, 2])
    for i in [2, 3]:
      f.feed(ekMouseDown, rowX, rowY(i), button = mbRight)
      f.feed(ekMouseUp, rowX, rowY(i), button = mbRight)
      check lb.selectedIndices == (if i == 2: @[1, 2] else: @[3])

  test "setSelection: one onChange, focus, single mode":
    let f = newShown()
    let lb = mkList(f, 30)
    lb.multiSelect = true
    var changes = 0
    lb.onChange = proc(s: Control) = inc changes
    lb.setSelection([4, 2, 2, 50, -3], focus = 4)
    check lb.selectedIndices == @[2, 4] and lb.itemIndex == 4 and changes == 1
    lb.setSelection([2, 4], 4)
    check changes == 1
    lb.setSelection([10, 11])
    check lb.itemIndex == 10 and lb.selCount == 2 and changes == 2
    lb.setSelection([])
    check lb.selCount == 0 and lb.itemIndex == -1 and changes == 3
    lb.multiSelect = false
    lb.setSelection([6, 7])
    check lb.selectedIndices == @[6]

  test "onSelect fires for the user only; items= keeps the scroll position":
    let f = newShown()
    let lb = mkList(f, 30)
    var sel, chg = 0
    lb.onSelect = proc(s: Control) = inc sel
    lb.onChange = proc(s: Control) = inc chg
    lb.itemIndex = 2
    check chg == 1 and sel == 0
    f.click(rowX, rowY(4))
    check chg == 2 and sel == 1 and lb.itemIndex == 4
    f.tap(keyDown)
    check sel == 2 and lb.itemIndex == 5
    lb.scrollTo(0, 100)
    var v: seq[string]
    for i in 0 ..< 40: v.add "n" & $i
    lb.items = v
    check lb.scrollPosY == 100
    lb.items = @["a", "b"]
    check lb.scrollPosY == 0

  test "beginUpdate / endUpdate batch the refresh":
    let f = newShown()
    let lb = mkList(f, 0)
    lb.beginUpdate()
    for i in 0 ..< 50: lb.add "x" & $i
    check lb.contentSize.h == 0
    lb.endUpdate()
    check lb.contentSize.h == 50 * lb.itemHeight and lb.count == 50

  test "items API and index bookkeeping":
    let f = newForm(nil, 400, 300)
    f.show()
    let lb = newListBox(f)
    lb.items.add "b"
    lb.add "c"
    lb.items.insert(0, "a")
    check lb.count == 3 and lb.items.len == 3
    check lb[0] == "a" and lb.items[2] == "c"
    lb.itemIndex = 1
    lb.items.insert(0, "z")               # shifts the focused row
    check lb.itemIndex == 2 and lb[2] == "b"
    lb.delete(0)
    check lb.itemIndex == 1
    lb.delete(1)                          # the focused row
    check lb.itemIndex == -1 and lb.selCount == 0
    lb.items = @["x", "y"]
    check lb.count == 2
    lb.clear()
    check lb.count == 0
    lb.itemIndex = 5                      # out of range
    check lb.itemIndex == -1

  test "single selection by mouse, onChange, onClick":
    let f = newShown()
    let lb = mkList(f, 20)
    var changes, clicks = 0
    lb.onChange = proc(s: Control) = inc changes
    lb.onClick = proc(s: Control) = inc clicks
    f.click(rowX, rowY(2))
    check lb.itemIndex == 2 and lb.selected(2) and lb.selCount == 1
    check changes == 1 and clicks == 1
    f.click(rowX, rowY(2))                # same row: no change event
    check changes == 1
    f.click(rowX, rowY(5), shift = {ssShift})   # single mode ignores modifiers
    check lb.itemIndex == 5 and lb.selCount == 1 and not lb.selected(2)
    check changes == 2
    check lb.focused

  test "multi + extended: ctrl toggles, shift ranges":
    let f = newShown()
    let lb = mkList(f, 20)
    lb.multiSelect = true
    f.click(rowX, rowY(1))
    f.click(rowX, rowY(3), shift = {ssCtrl})
    check lb.selectedIndices == @[1, 3]
    f.click(rowX, rowY(6), shift = {ssShift})       # anchor 3 -> 6
    check lb.selectedIndices == @[3, 4, 5, 6]
    f.click(rowX, rowY(4), shift = {ssCtrl})
    check lb.selectedIndices == @[3, 5, 6]
    f.click(rowX, rowY(0))
    check lb.selectedIndices == @[0]
    # keyboard: Shift+Down extends from the anchor, Ctrl+Down only moves focus
    f.tap(keyDown, {ssShift}); f.tap(keyDown, {ssShift})
    check lb.selectedIndices == @[0, 1, 2] and lb.itemIndex == 2
    f.tap(keyUp, {ssShift})
    check lb.selectedIndices == @[0, 1]
    f.tap(keyDown, {ssCtrl})
    check lb.selectedIndices == @[0, 1] and lb.itemIndex == 2
    f.tap(keySpace, {ssCtrl})
    check lb.selectedIndices == @[0, 1, 2]
    f.tap(keyDown)                                  # plain arrow: single again
    check lb.selectedIndices == @[3]
    f.tap('a'.key, {ssCtrl})
    check lb.selCount == 20
    lb.clearSelection()
    check lb.selCount == 0

  test "multi without extended: click toggles":
    let f = newShown()
    let lb = mkList(f, 20)
    lb.multiSelect = true
    lb.extendedSelect = false
    f.click(rowX, rowY(1))
    f.click(rowX, rowY(2))
    check lb.selectedIndices == @[1, 2]
    f.click(rowX, rowY(1))
    check lb.selectedIndices == @[2]
    f.tap(keyDown); f.tap(keyDown)                  # focus only (1 -> 3)
    check lb.itemIndex == 3 and lb.selectedIndices == @[2]
    f.tap(keySpace)
    check lb.selectedIndices == @[2, 3]

  test "the hover row follows the pointer after an insert or delete":
    let f = newShown()
    let lb = mkList(f, 10)
    var hot = -1
    lb.style = lbOwnerDraw
    lb.onDrawItem = proc(s: Control, c: Canvas, i: int, r: RectF, st: ItemStates) =
      if isHot in st: hot = i
    f.moveTo(rowX, rowY(3))
    discard f.paintIfDirty()
    check hot == 3
    lb.insert(0, "new")
    hot = -1
    discard f.paintIfDirty()
    check hot == 3                       # the pointer did not move: row 3 is still under it
    lb.delete(0)
    hot = -1
    discard f.paintIfDirty()
    check hot == 3

  test "drag selects":
    let f = newShown()
    let lb = mkList(f, 20)
    f.feed(ekMouseDown, rowX, rowY(1))
    f.moveTo(rowX, rowY(4))
    check lb.itemIndex == 4
    f.feed(ekMouseUp, rowX, rowY(4))
    check lb.selectedIndices == @[4]

  test "keyboard navigation, partial pages":
    let f = newShown()
    let lb = mkList(f, 100, h = 192)       # viewport 190 = 9.5 rows
    check lb.viewport.h == 190
    lb.setFocus()
    f.tap(keyDown)
    check lb.itemIndex == 0                # from "none" the first key goes to row 0
    f.tap(keyDown); f.tap(keyDown)
    check lb.itemIndex == 2
    f.tap(keyUp)
    check lb.itemIndex == 1
    f.tap(keyHome)
    check lb.itemIndex == 0 and lb.scrollPos.y == 0
    f.tap(keyPageDown)                     # to the last FULLY visible row
    check lb.itemIndex == 8 and lb.scrollPos.y == 0
    f.tap(keyPageDown)                     # a page minus one row, row 16 at the bottom
    check lb.itemIndex == 16 and lb.scrollPos.y == float32(17 * 20 - 190)
    f.tap(keyPageDown)
    check lb.itemIndex == 24
    f.tap(keyPageUp)                       # to the first fully visible row
    check lb.itemIndex == 16
    f.tap(keyPageUp)
    check lb.itemIndex == 8
    check lb.scrollPos.y == 160         # row 8 is at the top
    f.tap(keyEnd)
    check lb.itemIndex == 99
    check lb.scrollPos.y == lb.maxScroll.y and lb.maxScroll.y == 1810
    f.tap(keyDown)
    check lb.itemIndex == 99               # clamped
    f.tap(keyHome)
    check lb.itemIndex == 0 and lb.scrollPos.y == 0

  test "scroll keeps itemIndex visible":
    let f = newShown()
    let lb = mkList(f, 100)
    lb.itemIndex = 50
    let r = lb.itemRect(50)
    check r.y >= lb.viewport.y and r.bottom <= lb.viewport.bottom
    lb.itemIndex = 0
    check lb.scrollPos.y == 0
    lb.setFocus()
    for i in 0 ..< 30: f.tap(keyDown)
    let r2 = lb.itemRect(lb.itemIndex)
    check lb.itemIndex == 30
    check r2.y >= lb.viewport.y and r2.bottom <= lb.viewport.bottom
    check lb.topIndex > 0

  test "wheel scrolls three rows":
    let f = newShown()
    let lb = mkList(f, 100)
    Application.dispatch(PlatformEvent(kind: ekMouseWheel, windowId: f.win.id,
                                       x: rowX, y: rowY(2), dy: -1))
    check lb.scrollPos.y == 60 and lb.topIndex == 3
    check lb.vScrollBar.visible
    check lb.vScrollBar.position == 60

  test "type-ahead":
    let f = newShown()
    let lb = newListBox(f, 10, 10, 150, 202)
    lb.items = @["apple", "Banana", "blueberry", "cherry", "Cranberry", "date"]
    settle f
    lb.typeAheadTimeout = 80
    lb.setFocus()
    f.tap('b'.key)
    check lb.itemIndex == 1
    f.tap('b'.key)                         # "bb": no match, selection stays
    check lb.itemIndex == 1
    sleep 120
    f.tap('b'.key)                         # a fresh "b": next item starting with b
    check lb.itemIndex == 2
    f.tap('l'.key)                         # "bl" within the timeout
    check lb.itemIndex == 2
    sleep 120
    f.tap('c'.key)
    check lb.itemIndex == 3
    sleep 120
    f.tap('c'.key)
    check lb.itemIndex == 4                # next "c" item, case-insensitive
    sleep 120
    f.tap('c'.key); f.tap('r'.key)
    check lb.itemIndex == 4
    sleep 120
    f.tap('z'.key)
    check lb.itemIndex == 4

  test "sorted list":
    let f = newShown()
    let lb = newListBox(f, 10, 10, 150, 202)
    lb.items = @["pear", "apple", "Cherry"]
    lb.itemIndex = 2                       # Cherry
    lb.sorted = true
    check lb.items.len == 3
    check lb[0] == "apple" and lb[1] == "Cherry" and lb[2] == "pear"
    check lb.itemIndex == 1 and lb.selected(1)       # selection follows the item
    lb.add "banana"
    lb.add "Zebra"
    lb.insert(0, "date")                   # index ignored
    check @[lb[0], lb[1], lb[2], lb[3], lb[4], lb[5]] ==
      @["apple", "banana", "Cherry", "date", "pear", "Zebra"]
    check lb.itemIndex == 2

  test "virtual mode: 1,000,000 items, paint touches only visible rows":
    let f = newShown()
    let lb = newListBox(f, 10, 10, 150, 202)
    lb.itemHeight = 20
    var calls = 0
    lb.onData = proc(s: Control, i: int): string =
      inc calls
      "Row " & $i
    lb.count = 1_000_000
    check lb.count == 1_000_000
    calls = 0
    settle f
    lb.invalidate()
    calls = 0
    check f.paintIfDirty()
    check calls > 0 and calls <= 12                  # 10 rows + partial
    check lb.contentSize.h == 20_000_000'f32
    lb.itemIndex = 999_999
    calls = 0
    lb.invalidate()
    check f.paintIfDirty()
    check calls <= 12
    check lb.topIndex >= 999_989
    check lb.itemText(999_999) == "Row 999999"
    # navigation and selection never enumerate
    lb.setFocus()
    calls = 0
    f.tap(keyHome)
    check lb.itemIndex == 0 and lb.scrollPos.y == 0
    f.tap(keyEnd)
    check lb.itemIndex == 999_999
    f.tap(keyPageUp)
    check lb.itemIndex < 999_999 - 5
    check calls == 0
    lb.itemIndex = 500_000
    lb.invalidate()
    calls = 0
    check f.paintIfDirty()
    check calls <= 12
    # type-ahead searches by onData
    lb.itemIndex = 0
    lb.typeAheadTimeout = 80
    f.tap('r'.key)                       # "r" matches the next row
    check lb.itemIndex == 1
    # shrinking the count drops the selection
    lb.count = 1
    check lb.itemIndex == -1

  test "owner draw: callback rects and states":
    let f = newShown()
    let lb = mkList(f, 20)
    lb.style = lbOwnerDraw
    var rects: seq[(int, RectF, ItemStates)]
    lb.onDrawItem = proc(s: Control, c: Canvas, i: int, r: RectF, st: ItemStates) =
      rects.add (i, r, st)
    lb.itemIndex = 1
    lb.invalidate()
    rects.setLen 0
    check f.paintIfDirty()
    check rects.len == 10                   # viewport 200 = exactly 10 rows
    check rects[0][0] == 0 and rects[9][0] == 9
    check rects[0][1] == rectF(1, 1, 136, 20)       # client coords, bar excluded
    check rects[3][1] == rectF(1, 61, 136, 20)
    check isSelected in rects[1][2] and isSelected notin rects[0][2]
    check isFocused notin rects[1][2]               # the list is not focused
    lb.setFocus()
    rects.setLen 0
    check f.paintIfDirty()
    check isFocused in rects[1][2] and isSelected in rects[1][2]
    # scrolled by half a row: partial rows at both ends are painted
    lb.scrollTo(0, 10)
    rects.setLen 0
    check f.paintIfDirty()
    check rects.len == 11
    check rects[0][0] == 0 and rects[0][1].y == -9  # row 0 starts above the viewport
    check rects[^1][0] == 10

  test "delete before the focused row keeps the focus (review 1)":
    let f = newShown()
    let lb = mkList(f, 5)
    lb.multiSelect = true
    lb.itemIndex = 2
    var changes = 0
    lb.onChange = proc(s: Control) = inc changes
    lb.delete(1)                      # row before the focus
    check lb.itemIndex == 1 and lb.itemText(1) == "Item 2"
    check lb.selectedIndices == @[1] and changes == 0
    lb.delete(0)
    check lb.itemIndex == 0 and lb.selectedIndices == @[0] and changes == 0
    lb.delete(2)                      # row after the focus
    check lb.itemIndex == 0 and changes == 0
    lb.delete(0)                      # the focused row itself
    check lb.itemIndex == -1 and lb.selCount == 0 and changes == 1
    lb.delete(0)                      # nothing focused or selected
    check changes == 1

  test "itemIndex = -1 with nothing selected does not fire":
    let f = newShown()
    let lb = mkList(f, 3)
    var changes = 0
    lb.onChange = proc(s: Control) = inc changes
    lb.itemIndex = -1
    check changes == 0
    lb.itemIndex = 1
    lb.itemIndex = -1
    check changes == 2 and lb.selCount == 0

  test "multiSelect = false collapses to the focused row and notifies":
    let f = newShown()
    let lb = mkList(f, 5)
    lb.multiSelect = true
    lb.setSelection([1, 3], focus = 3)
    var changes = 0
    lb.onChange = proc(s: Control) = inc changes
    lb.multiSelect = false
    check lb.selectedIndices == @[3] and lb.itemIndex == 3 and changes == 1
    # no focus: the (first) selected item
    lb.multiSelect = true
    lb.setSelected(0, true)
    lb.setSelected(2, true)
    lb.itemIndex = -1
    lb.multiSelect = true
    lb.setSelected(4, true)
    lb.setSelected(2, true)
    changes = 0
    lb.multiSelect = false
    check lb.selectedIndices == @[2] and lb.itemIndex == 2 and changes == 1
    # focus without selection (Ctrl+arrow in extended mode): focus becomes the selection
    lb.multiSelect = true
    lb.clearSelection()
    lb.multiSelect = false
    check lb.itemIndex == 2 and lb.selectedIndices == @[2]

  test "extended: plain Space toggles the focused row, Ctrl+Space too":
    let f = newShown()
    let lb = mkList(f, 5)
    lb.multiSelect = true
    lb.setFocus()
    lb.itemIndex = 1
    var changes = 0
    lb.onChange = proc(s: Control) = inc changes
    f.tap(keySpace)
    check lb.selCount == 0 and changes == 1
    f.tap(keySpace)
    check lb.selectedIndices == @[1] and changes == 2
    f.tap(keySpace, {ssCtrl})
    check lb.selCount == 0 and changes == 3
    check lb.itemIndex == 1

  test "Ctrl+click then drag does not discard Ctrl-selected rows":
    let f = newShown()
    let lb = mkList(f, 10)
    lb.multiSelect = true
    f.click(rowX, rowY(1))
    f.click(rowX, rowY(3), {ssCtrl})
    f.feed(ekMouseDown, rowX, rowY(5), shift = {ssCtrl})
    f.feed(ekMouseMove, rowX, rowY(7), shift = {ssCtrl, ssLeft})
    f.feed(ekMouseUp, rowX, rowY(7), shift = {ssCtrl})
    check lb.selectedIndices == @[1, 3, 5]

  test "drag-select autoscrolls while the pointer is above/below the list":
    let f = newShown()
    let lb = mkList(f, 100, 102)       # 5 rows visible
    lb.multiSelect = true
    f.feed(ekMouseDown, rowX, rowY(2))
    f.feed(ekMouseMove, rowX, 150, shift = {ssLeft})      # below the list
    let first = lb.itemIndex
    let t0 = getMonoTime()      # timer ticks come later on slow runners: wait for the effect
    while lb.itemIndex <= first + 2 and (getMonoTime() - t0).inMilliseconds < 3000:
      Application.processMessages(60)
    check lb.itemIndex > first + 2
    check lb.topIndex > 0
    # pointer above: scrolls back up
    f.feed(ekMouseMove, rowX, 2, shift = {ssLeft})
    for i in 0 ..< 20: Application.processMessages(60)
    check lb.topIndex == 0 and lb.itemIndex == 0
    f.feed(ekMouseUp, rowX, 2)
    let ti = lb.itemIndex
    for i in 0 ..< 3: Application.processMessages(60)
    check lb.itemIndex == ti

  test "virtual: onData setter refreshes, count before onData, clear keeps count":
    let f = newShown()
    let lb = mkList(f, 0)
    lb.count = 1000
    lb.onData = proc(s: Control, i: int): string = "V" & $i
    check lb.count == 1000 and lb.contentSize.h == 1000 * 20
    lb.clear()
    check lb.count == 1000 and lb.itemText(5) == "V5"
    lb.items = @["a"]
    check lb.count == 1000
    lb.itemIndex = 900
    lb.count = 10
    check lb.itemIndex == -1 and lb.contentSize.h == 200
    lb.onData = nil
    check lb.count == 0

  test "Ctrl+A in multi-select fires both onChange and onSelect":
    let f = newShown()
    let lb = mkList(f, 5)
    lb.multiSelect = true
    lb.setFocus()
    var changes, selects = 0
    lb.onChange = proc(s: Control) = inc changes
    lb.onSelect = proc(s: Control) = inc selects
    f.tap(key('a'), {ssCtrl})
    check lb.selCount == 5
    check changes == 1 and selects == 1
    # programmatic selectAll still fires onChange only
    lb.clearSelection()
    changes = 0; selects = 0
    lb.selectAll()
    check lb.selCount == 5
    check changes == 1 and selects == 0

suite "indexset":
  test "runs merge, split and shift":
    var s = initIndexSet()
    s.inclRange(10, 20)
    s.incl 22
    s.incl 21
    check s.runCount == 1 and s.len == 13 and 15 in s and 9 notin s
    s.excl 15
    check s.runCount == 2 and 15 notin s and 14 in s and 16 in s
    s.shift(12, 3)                       # an insert at 12: later rows move down
    check 10 in s and 11 in s and 12 notin s and 15 in s and 17 in s and
          18 notin s and 19 in s and 25 in s and 26 notin s
    s.excl 17
    s.shift(18, -1)                      # row 17 was deleted
    check 16 in s and 17 notin s and 18 in s and 24 in s and 25 notin s
    var t = initIndexSet()
    t.inclRange(0, 100)
    check t.minus(s).len == 101 - s.len
    check s.minus(t).len == 0
    t.truncate(50)
    check t.len == 50
    var big = initIndexSet()
    big.inclRange(0, 5_000_000)
    check big.len == 5_000_001 and big.runCount == 1
    var r = initIndexSet()
    r.incl 0
    r.incl 1
    check r.remapped(@[2, 1, 0]).len == 2 and 2 in r.remapped(@[2, 1, 0])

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

suite "listbox clipped hints":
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

  test "hover and keyboard show clipped long path, Unicode and multiline":
    let f = newShown()
    let lb = newListBox(f, LB.x, LB.y, 120, 120)
    lb.itemHeight = 20
    let longPath = "/home/vyrnexis/projects/deep/nested/folder/with/a/very/long/filename.nim"
    let uni = "日本語ファイル名_résumé_naïve_📁_非常に長いテキスト"
    let multi = "first\nsecond"
    lb.items = @["ok", longPath, uni, multi]
    settle f
    check lb.itemHint(0) == ""
    check lb.itemHint(1) == longPath
    check lb.itemHint(2) == uni
    check lb.itemHint(3) == multi
    # hover short row: no tooltip
    f.moveTo(rowX, rowY(0))
    Application.processMessages(120)
    check tipText(f) == ""
    # hover clipped long path
    f.moveTo(rowX, rowY(1))
    check waitTip(f, longPath)
    # hover clipped Unicode row
    f.moveTo(rowX, rowY(2))
    check waitTip(f, uni)
    # hover back to short row hides tooltip
    f.moveTo(rowX, rowY(0))
    check tipText(f) == ""
    # keyboard focus shows tooltip on focused clipped row
    lb.setFocus()
    lb.itemIndex = 1
    f.tap(keyDown) # moves to Unicode row 2 and marks keyboard focus
    check lb.itemIndex == 2
    check waitTip(f, uni)
    f.tap(keyDown) # multiline row 3
    check waitTip(f, multi)
    f.tap(keyEscape)
    check tipText(f) == ""
    f.tap(keyUp) # back to row 2
    check waitTip(f, uni)
    f.tap(keyHome) # short row 0 hides it
    check tipText(f) == ""
    lb.releaseResources()

  test "horizontal scroll marks left-clipped row; owner-draw and toggles suppress":
    let f = newShown()
    let lb = newListBox(f, LB.x, LB.y, 120, 100)
    lb.itemHeight = 20
    lb.items = @["short", "/very/long/secret/path/that/overflows/horizontally.txt"]
    lb.horizontalExtent = 300
    settle f
    check lb.itemHint(0) == ""
    lb.scrollTo(40, 0)
    check lb.itemHint(0) == "short"
    lb.scrollTo(0, 0)
    # owner-draw may mask sensitive text -> never expose raw itemText
    lb.style = lbOwnerDraw
    lb.onDrawItem = proc(s: Control, cv: Canvas, i: int, r: RectF, st: ItemStates) =
      lb.drawItemText(cv, r, "••••••", st)
    check lb.itemHint(1) == ""
    lb.setFocus()
    f.tap(keyDown)
    f.tap(keyDown)
    check tipText(f) == ""
    lb.style = lbStandard
    lb.onDrawItem = nil
    check lb.itemHint(1).len > 0
    lb.showClippedHints = false
    check lb.itemHint(1) == ""
    lb.showClippedHints = true
    f.moveTo(rowX, rowY(1))
    Application.showHint = false
    Application.processMessages(120)
    check tipText(f) == ""
    Application.showHint = true
    lb.releaseResources()

  test "virtual rows recycled after scrolling never show stale tooltips":
    let f = newShown()
    let lb = newListBox(f, LB.x, LB.y, 120, 82)
    lb.itemHeight = 20
    var gen = 0
    lb.onData = proc(s: Control, i: int): string =
      if gen == 0:
        "/virtual/gen0/very/long/path/row_" & $i & "/document.nim"
      else:
        if i == 1: "tiny"
        else: "/virtual/gen1/recycled/very/long/path/row_" & $i & "/other.nim"
    lb.count = 40
    settle f
    f.moveTo(rowX, rowY(1))
    check waitTip(f, "/virtual/gen0/very/long/path/row_1/document.nim")
    # scrolling hides the stale tooltip immediately
    lb.scrollTo(0, 60)
    check tipText(f) == ""
    # recycle backing data at same index
    gen = 1
    lb.scrollTo(0, 0)
    check lb.itemHint(1) == ""
    check lb.itemHint(2) == "/virtual/gen1/recycled/very/long/path/row_2/other.nim"
    f.moveTo(rowX, rowY(1))
    Application.processMessages(120)
    check tipText(f) == ""
    f.moveTo(rowX, rowY(2))
    check waitTip(f, "/virtual/gen1/recycled/very/long/path/row_2/other.nim")
    lb.releaseResources()

suite "listbox variable row heights":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "onMeasureItem caches heights, remeasureItems asks again":
    let f = newShown()
    let lb = newListBox(f, LB.x, LB.y, 160, 82)
    lb.items = @["a", "b", "c", "d", "e"]
    var calls = 0
    var mult = 1'f32
    lb.onMeasureItem = proc(s: Control, i: int, h: var float32) =
      inc calls
      h = (if i mod 2 == 0: 20'f32 else: 40'f32) * mult
    settle f
    check calls == 5
    check lb.contentSize.h == 140'f32
    check lb.itemRect(0).h == 20
    check lb.itemRect(1).h == 40
    check lb.itemRect(1).y == lb.viewport.y + 20
    # Hit testing matches variable heights
    check lb.indexAt(pointF(10, lb.viewport.y + 10)) == 0
    check lb.indexAt(pointF(10, lb.viewport.y + 25)) == 1
    check lb.indexAt(pointF(10, lb.viewport.y + 55)) == 1
    check lb.indexAt(pointF(10, lb.viewport.y + 65)) == 2
    # Repainting does not re-ask onMeasureItem
    lb.invalidate()
    settle f
    check calls == 5
    # topIndex and makeVisible
    lb.topIndex = 2
    check lb.topIndex == 2
    lb.makeVisible(4)
    check lb.itemRect(4).bottom <= lb.viewport.bottom + 0.5'f32
    # remeasureItems asks again with new multiplier
    calls = 0
    mult = 2'f32
    lb.remeasureItems()
    settle f
    check calls == 5
    check lb.contentSize.h == 280'f32
    lb.releaseResources()

  test "variable heights with 100,000 virtual rows":
    let f = newShown()
    let lb = newListBox(f, LB.x, LB.y, 180, 202)
    lb.onData = proc(s: Control, i: int): string = "Row " & $i
    lb.onMeasureItem = proc(s: Control, i: int, h: var float32) =
      h = 18'f32 + float32((i mod 4) * 10)
    lb.count = 100_000
    settle f
    let t0 = getMonoTime()
    lb.topIndex = 50_000
    check lb.topIndex == 50_000
    let r = lb.itemRect(50_000)
    check lb.indexAt(pointF(10, r.y + 2)) == 50_000
    lb.itemIndex = 50_000
    lb.setFocus()
    f.tap(keyPageDown)
    check lb.itemIndex > 50_000
    f.tap(keyPageUp)
    check lb.itemIndex <= 50_000
    settle f
    let elapsed = (getMonoTime() - t0).inMilliseconds
    check elapsed < 200
    lb.releaseResources()

suite "listbox drag and drop":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "dragStartsAt, dropTarget, leave, refusal, raise, deferred multi-select":
    let f = newShown()
    let lb = mkList(f, 4, 160)
    lb.multiSelect = true
    lb.dragMode = dmAutomatic
    settle f
    check lb.dragStartsAt(10, lb.viewport.y + 10)
    check not lb.dragStartsAt(10, lb.viewport.y + 120)
    var acceptFlag = true
    var seenTarget = -1
    var shouldRaise = false
    lb.onDragOver = proc(s, src: Control, x, y: float32, st: DragState, ok: var bool) =
      ok = acceptFlag
    lb.onDragDrop = proc(s, src: Control, x, y: float32) =
      seenTarget = lb.dropTarget
      if shouldRaise: raise newException(ValueError, "boom")
    let py = lb.viewport.y + 2 * 20 + 5
    var ok = true
    lb.dragOver(lb, 10, py, dsDragEnter, ok)
    check lb.dropTarget == 2
    acceptFlag = false
    lb.dragOver(lb, 10, py, dsDragMove, ok)
    check lb.dropTarget == -1
    acceptFlag = true
    lb.dragOver(lb, 10, py, dsDragMove, ok)
    check lb.dropTarget == 2
    lb.dragOver(lb, 10, py, dsDragLeave, ok)
    check lb.dropTarget == -1
    lb.dragOver(lb, 10, py, dsDragEnter, ok)
    lb.dragDrop(lb, 10, py)
    check seenTarget == 2
    check lb.dropTarget == -1
    lb.dragOver(lb, 10, py, dsDragEnter, ok)
    shouldRaise = true
    expect(ValueError): lb.dragDrop(lb, 10, py)
    check lb.dropTarget == -1
    # dmAutomatic + multi-select deferred deselection
    lb.setSelection([0, 1, 2], focus = 0)
    f.feed(ekMouseDown, rowX, rowY(1), shift = {ssLeft})
    check lb.selectedIndices == @[0, 1, 2]
    f.feed(ekMouseUp, rowX, rowY(1), shift = {})
    check lb.selectedIndices == @[1]
    lb.releaseResources()

  test "onDragOver cancelling drag clears dropTarget":
    let f = newShown()
    let src = mkList(f, 3, 120)
    let dst = mkList(f, 3, 120)
    dst.left = 200
    dst.onDragOver = proc(s, source: Control, x, y: float32, st: DragState, ok: var bool) =
      ok = true
      if st == dsDragEnter:
        endDrag(false)
    settle f
    src.beginDrag(true, 0)
    let px = dst.left + 10
    let py = dst.top + dst.viewport.y + 10
    f.feed(ekMouseMove, px, py, shift = {ssLeft})
    check dragSource() == nil
    check dst.dropTarget == -1
    src.releaseResources()
    dst.releaseResources()

suite "listbox review regressions":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "indexset union and symDiff match naive set on random data":
    var rng = initRand(42)
    for trial in 0 ..< 100:
      var a = initIndexSet()
      var b = initIndexSet()
      var na = initHashSet[int]()
      var nb = initHashSet[int]()
      for k in 0 ..< rng.rand(1 .. 15):
        let lo = rng.rand(0 .. 80)
        let hi = lo + rng.rand(0 .. 12)
        a.inclRange(lo, hi)
        for x in lo .. hi: na.incl x
      for k in 0 ..< rng.rand(1 .. 15):
        let lo = rng.rand(0 .. 80)
        let hi = lo + rng.rand(0 .. 12)
        b.inclRange(lo, hi)
        for x in lo .. hi: nb.incl x
      let u = a.union(b)
      let x = a.symDiff(b)
      let nu = na + nb
      let nx = (na - nb) + (nb - na)
      check u.len == nu.len
      check x.len == nx.len
      for i in 0 .. 100:
        check (i in u) == (i in nu)
        check (i in x) == (i in nx)

  test "onMeasureItem mutating or clearing list does not crash":
    let f = newShown()
    let lb = newListBox(f, 0, 0, 160, 120)
    lb.items = @["a", "b", "c"]
    var calls = 0
    lb.onMeasureItem = proc(s: Control, idx: int, h: var float32) =
      inc calls
      if idx == 0 and calls == 1:
        ListBox(s).clear()
      h = 30
    settle f
    check lb.count == 0
    # Re-populate and verify measurement recovers cleanly without recursion
    lb.add "x"
    lb.add "y"
    settle f
    check lb.count == 2
    check lb.itemRect(0).h == 30'f32
    lb.releaseResources()

  test "variable row heights invalidate on onData=, itemHeight=, items[i]=":
    let f = newShown()
    let lb = newListBox(f, 0, 0, 160, 120)
    lb.items = @["short", "default", "c"]
    var targetH = 50'f32
    var useDefaultFor1 = false
    var byLen = false
    lb.onMeasureItem = proc(s: Control, idx: int, h: var float32) =
      if byLen:
        h = 20'f32 + float32(ListBox(s)[idx].len)
      elif useDefaultFor1 and idx == 1:
        discard
      else:
        h = targetH
    settle f
    check lb.itemRect(0).h == 50'f32
    # (a) switch to virtual mode
    targetH = 30'f32
    lb.count = 3
    lb.onData = proc(s: Control, idx: int): string = "v" & $idx
    settle f
    check lb.itemRect(0).h == 30'f32
    # (b) itemHeight change invalidates rows using default height
    lb.onData = nil
    useDefaultFor1 = true
    lb.remeasureItems()
    lb.itemHeight = 36
    settle f
    check lb.itemRect(1).h == 36'f32
    # (c) items[i]= invalidates row i
    useDefaultFor1 = false
    byLen = true
    lb.remeasureItems()
    let h0Before = lb.itemRect(0).h
    lb.items[0] = "a much longer string than before"
    settle f
    check lb.itemRect(0).h > h0Before
    lb.releaseResources()

  test "deferred multi-select index shifts on insert":
    let f = newShown()
    let lb = mkList(f, 4, 160)
    lb.multiSelect = true
    lb.dragMode = dmAutomatic
    lb.setSelection([0, 1], focus = 1)
    var didInsert = false
    lb.onMouseDown = proc(s: Control, btn: MouseButton, sh: ShiftState, x, y: float32) =
      if not didInsert:
        didInsert = true
        lb.insert(0, "Inserted")
    settle f
    f.feed(ekMouseDown, rowX, rowY(1), shift = {ssLeft})
    check lb.selectedIndices == @[1, 2]
    f.feed(ekMouseUp, rowX, rowY(2), shift = {})
    check lb.selectedIndices == @[2]
    lb.releaseResources()

  test "a replaced item of a sorted list goes to its place with its data":
    let f = newShown()
    let lb = newListBox(f)
    lb.sorted = true
    lb.items = @["alpha", "beta", "gamma"]
    lb.setItemValue(0, "1")
    lb.itemIndex = 0
    lb.items[0] = "zebra"
    lb.add "delta"
    var got: seq[string]
    for s in lb.items: got.add s
    check got == @["beta", "delta", "gamma", "zebra"]
    check lb.itemIndex == 3 and lb.itemValue(3) == "1"
