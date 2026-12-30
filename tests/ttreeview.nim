## TreeView (phase 6). Headless (offscreen SDL), events built by hand.

import std/[unittest, os, monotimes, times, strutils]
import nimvcl
import nimvcl/controls/[scrolling, listbox, imagelist, treeview, hint]
import nimvcl/dsl/nfm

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
proc newShown(w = 400'f32, h = 300'f32): Form =
  result = newForm(nil, w, h)
  result.show()
proc settle(f: Form) =
  discard f.paintIfDirty()
  f.layoutIfNeeded()

proc mkTree(f: Form, h = 222'f32): TreeView =
  ## 220 wide, rows of 20 px (viewport = h - 2).
  result = newTreeView(f, 10, 10, 220, h)
  result.itemHeight = 20
  result.slowClickDelay = 30
  settle f

proc at(tv: TreeView, r: RectF): PointF =
  tv.clientToForm(pointF(r.x + r.w / 2, r.y + r.h / 2))
proc clickLabel(f: Form, tv: TreeView, n: TreeNode, shift: ShiftState = {},
                clicks = 1) =
  let p = tv.at(tv.labelRect(n))
  f.click(p.x, p.y, shift, clicks)
proc clickButton(f: Form, tv: TreeView, n: TreeNode) =
  let p = tv.at(tv.expanderRect(n))
  f.click(p.x, p.y)

proc sample(tv: TreeView): tuple[alpha, a1, a2, x, y, z, a3, beta, b1, gamma: TreeNode] =
  let it = tv.items
  result.alpha = it.addChild(nil, "Alpha")
  result.a1 = result.alpha.addChild("a1")
  result.a2 = result.alpha.addChild("a2")
  result.x = result.a2.addChild("x")
  result.y = result.a2.addChild("y")
  result.z = result.a2.addChild("z")
  result.a3 = result.alpha.addChild("a3")
  result.beta = it.addChild(nil, "Beta")
  result.b1 = result.beta.addChild("b1")
  discard result.beta.addChild("b2")
  result.gamma = it.addChild(nil, "Gamma")

proc rowTexts(tv: TreeView): string =
  for i in 0 ..< tv.rowCount:
    if i > 0: result.add ","
    result.add tv.nodeAtRow(i).text

type
  PayloadObj = object of RootObj
    gone: ptr int
  Payload = ref PayloadObj
proc `=destroy`(p: PayloadObj) =
  if p.gone != nil: inc p.gone[]

suite "treeview":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "node API: levels, indexes, parents, insert, delete":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    check tv.nodeCount == 11
    check s.alpha.level == 0 and s.a1.level == 1 and s.x.level == 2
    check s.a1.parent == s.alpha and s.alpha.parent == nil
    check s.a3.index == 2 and s.beta.index == 1 and s.gamma.index == 2
    check s.alpha.childCount == 3 and s.alpha.child(1) == s.a2
    check s.alpha.hasChildren and not s.gamma.hasChildren
    check tv.items.topCount == 3 and tv.items.find("y") == s.y
    # items.add: after sibling; items.insert: before
    let d = tv.items.add(s.alpha, "Delta")
    check d.index == 1 and tv.items.top(1) == d
    let c0 = tv.items.insert(s.alpha, "Zero")
    check c0.index == 0 and s.alpha.index == 1
    let mid = s.alpha.insert(1, "mid")
    check mid.index == 1 and s.a2.index == 2 and s.a3.index == 3
    mid.delete()
    check s.a2.index == 1 and s.alpha.childCount == 3 and mid.isDetached
    check tv.nodeCount == 13
    s.a2.delete()                        # subtree of 4 nodes
    check tv.nodeCount == 9 and s.x.isDetached
    s.alpha.clear()
    check s.alpha.childCount == 0 and not s.alpha.hasChildren
    tv.items.clear()
    check tv.nodeCount == 0 and tv.rowCount == 0
    s.alpha.text = "ignored on a detached node"
    check s.alpha.addChild("n") == nil

  test "visible rows after expand, collapse, insert and delete":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    check tv.rowTexts == "Alpha,Beta,Gamma"
    s.alpha.expanded = true
    check tv.rowTexts == "Alpha,a1,a2,a3,Beta,Gamma"
    s.a2.expand()
    check tv.rowTexts == "Alpha,a1,a2,x,y,z,a3,Beta,Gamma"
    check s.z.rowIndex == 5 and s.beta.rowIndex == 7
    # collapsing the parent hides a2's expanded subtree, expanding restores it
    s.alpha.collapse()
    check tv.rowTexts == "Alpha,Beta,Gamma" and s.x.rowIndex == -1
    check s.a2.expanded and not s.a2.isVisible
    s.alpha.expand()
    check tv.rowTexts == "Alpha,a1,a2,x,y,z,a3,Beta,Gamma"
    # insert into the middle of a visible subtree, at the front and the end
    s.a2.insert(1, "xy")
    check tv.rowTexts == "Alpha,a1,a2,x,xy,y,z,a3,Beta,Gamma"
    s.alpha.insert(0, "first")
    check tv.rowTexts == "Alpha,first,a1,a2,x,xy,y,z,a3,Beta,Gamma"
    s.alpha.addChild("last")
    check tv.rowTexts == "Alpha,first,a1,a2,x,xy,y,z,a3,last,Beta,Gamma"
    # a hidden parent: no rows until it is expanded
    s.beta.addChild("b3")
    check tv.rowCount == 12
    s.beta.expand()
    check tv.rowTexts.endsWith("Beta,b1,b2,b3,Gamma")
    # delete a visible subtree / a leaf / a hidden node
    s.a2.delete()
    check tv.rowTexts == "Alpha,first,a1,a3,last,Beta,b1,b2,b3,Gamma"
    s.b1.delete()
    check tv.rowTexts == "Alpha,first,a1,a3,last,Beta,b2,b3,Gamma"
    for i in 0 ..< tv.rowCount: check tv.nodeAtRow(i).rowIndex == i
    # a node that loses its last child stops being expanded
    s.beta.clear()
    check not s.beta.expanded and tv.rowTexts == "Alpha,first,a1,a3,last,Beta,Gamma"
    # beginUpdate defers, endUpdate rebuilds once
    tv.beginUpdate()
    s.gamma.addChild("g1")
    s.gamma.expanded = true
    s.alpha.collapse()
    tv.endUpdate()
    check tv.rowTexts == "Alpha,Beta,Gamma,g1"

  test "lazy children through onExpanding":
    let f = newShown()
    let tv = mkTree(f)
    let root = tv.items.addChild(nil, "root")
    root.hasChildren = true
    var calls = 0
    var allowIt = true
    var expanded, collapsed = 0
    tv.onExpanding = proc(s: Control, n: TreeNode, allow: var bool) =
      inc calls
      allow = allowIt
      if allowIt and n == root and n.childCount == 0:
        for i in 0 ..< 3:
          let c = n.addChild("child " & $i)
          if i == 1: c.hasChildren = true
    tv.onExpanded = proc(s: Control, n: TreeNode) = inc expanded
    tv.onCollapsed = proc(s: Control, n: TreeNode) = inc collapsed
    check tv.rowCount == 1
    check tv.expanderRect(root).w > 0            # the expander shows before children exist
    allowIt = false
    f.clickButton(tv, root)                       # vetoed
    check calls == 1 and tv.rowCount == 1 and not root.expanded and expanded == 0
    allowIt = true
    f.clickButton(tv, root)
    check calls == 2 and root.expanded and tv.rowCount == 4 and expanded == 1
    f.clickButton(tv, root)                       # collapse
    check tv.rowCount == 1 and collapsed == 1
    f.clickButton(tv, root)                       # expand again: fires, no new children
    check calls == 3 and tv.rowCount == 4 and root.childCount == 3
    # a lazy node that ends up without children is a leaf
    let empty = tv.items.addChild(nil, "empty")
    empty.hasChildren = true
    f.clickButton(tv, empty)
    check not empty.expanded and not empty.hasChildren
    check tv.expanderRect(empty).w == 0

  test "keyboard: Left, Right, *, +, -, Home, End":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    tv.selected = s.alpha
    tv.setFocus()
    f.tap keyRight                                  # expand
    check s.alpha.expanded and tv.selected == s.alpha
    f.tap keyRight                                  # first child
    check tv.selected == s.a1
    f.tap keyLeft                                   # to the parent
    check tv.selected == s.alpha and s.alpha.expanded
    f.tap keyLeft                                   # collapse
    check not s.alpha.expanded and tv.selected == s.alpha
    f.tap keyLeft                                   # top level: nothing
    check tv.selected == s.alpha
    f.tap '*'.key                                   # expand everything below
    check s.alpha.expanded and s.a2.expanded and not s.beta.expanded
    check tv.rowTexts == "Alpha,a1,a2,x,y,z,a3,Beta,Gamma"
    f.tap '-'.key
    check not s.alpha.expanded
    f.tap '+'.key
    check s.alpha.expanded
    f.tap keyDown
    f.tap keyDown
    check tv.selected == s.a2
    f.tap keyRight
    check s.a2.expanded
    f.tap keyEnd
    check tv.selected == s.gamma
    f.tap keyHome
    check tv.selected == s.alpha
    f.tap keyUp                                     # stays on the first row
    check tv.selected == s.alpha
    # leaf: Right does nothing
    tv.selected = s.a1
    f.tap keyRight
    check tv.selected == s.a1
    # '*' also arrives as text input
    s.alpha.collapse(recursive = true)
    tv.selected = s.alpha
    Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id,
                                       text: "*"))
    check s.alpha.expanded and s.a2.expanded

  test "type-ahead jumps between visible rows":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    s.alpha.expand()
    tv.setFocus()
    f.tap 'b'.key
    check tv.selected == s.beta
    f.tap 'e'.key                                    # "be": still Beta
    check tv.selected == s.beta
    tv.typeAheadTimeout = 0                          # every key starts anew
    sleep 5
    f.tap 'g'.key
    check tv.selected == s.gamma
    sleep 5
    f.tap 'a'.key                                    # next 'a...' after Gamma wraps
    check tv.selected == s.alpha
    sleep 5
    f.tap 'a'.key
    check tv.selected == s.a1

  test "selection: click, Ctrl, Shift, collapse, onChanging, onChange":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    s.alpha.expand()
    var changes = 0
    var last: TreeNode
    tv.onChange = proc(sn: Control, n: TreeNode) =
      inc changes
      last = n
    f.clickLabel(tv, s.a2)
    check tv.selected == s.a2 and tv.isSelected(s.a2) and tv.selCount == 1
    check changes == 1 and last == s.a2
    f.clickLabel(tv, s.a2)                          # same node: no event
    check changes == 1
    # veto
    tv.onChanging = proc(sn: Control, n: TreeNode, allow: var bool) =
      allow = n != s.a3
    f.clickLabel(tv, s.a3)
    check tv.selected == s.a2 and changes == 1
    tv.onChanging = nil
    # single mode ignores Ctrl / Shift
    f.clickLabel(tv, s.a3, {ssCtrl})
    check tv.selCount == 1 and tv.selected == s.a3
    # multi
    tv.multiSelect = true
    f.clickLabel(tv, s.a1)
    f.clickLabel(tv, s.a3, {ssShift})
    check tv.selCount == 3                            # a1, a2, a3
    f.clickLabel(tv, s.a2, {ssCtrl})
    check tv.selCount == 2 and not tv.isSelected(s.a2)
    check tv.selectedNodes == @[s.a1, s.a3]
    f.clickLabel(tv, s.beta, {ssCtrl})
    check tv.selectedNodes == @[s.a1, s.a3, s.beta]
    tv.clearSelection()
    check tv.selCount == 0
    f.tap 'a'.key, {ssCtrl}
    check tv.selCount == tv.rowCount
    # Shift+arrow extends from the anchor, Ctrl+arrow only moves the focus
    f.clickLabel(tv, s.alpha)
    f.tap keyDown, {ssShift}
    f.tap keyDown, {ssShift}
    check tv.selCount == 3 and tv.selected == s.a2
    f.tap keyDown, {ssCtrl}
    check tv.selCount == 3 and tv.selected == s.a3
    f.tap keySpace, {ssCtrl}
    check tv.selCount == 4
    tv.extendedSelect = false
    f.tap keySpace
    check not tv.isSelected(s.a3)
    f.tap keySpace
    check tv.isSelected(s.a3)
    tv.extendedSelect = true
    # collapsing deselects hidden descendants and moves the focus to the node
    s.alpha.collapse()
    check tv.selected == s.alpha and tv.isSelected(s.alpha)
    check not tv.isSelected(s.a1) and tv.selCount == 1
    # selecting a hidden node expands its ancestors
    tv.selected = s.x
    check s.alpha.expanded and s.a2.expanded and s.x.rowIndex >= 0
    tv.selected = nil
    check tv.selected == nil and tv.selCount == 0

  test "deleting the focused node moves the selection to a neighbour":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    s.alpha.expand()
    var changes = 0
    tv.selected = s.a2
    tv.onChange = proc(sn: Control, n: TreeNode) = inc changes
    s.a2.delete()
    check tv.selected == s.a3 and tv.isSelected(s.a3) and changes == 1
    s.a3.delete()
    check tv.selected == s.a1
    s.a1.delete()
    check tv.selected == s.alpha
    tv.items.clear()
    check tv.selected == nil

  test "double-clicking outside the label respects rowSelect":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    tv.rowSelect = false
    let r = tv.nodeRect(s.beta)
    let p = tv.clientToForm(pointF(r.right - 20, r.y + r.h / 2))
    f.click(p.x, p.y, clicks = 2)
    check not s.beta.expanded
    tv.rowSelect = true
    f.click(p.x, p.y, clicks = 2)
    check s.beta.expanded

  test "mouse: expander, double click, onClick":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    var dbl, clicks = 0
    tv.onDblClick = proc(sn: Control) = inc dbl
    tv.onClick = proc(sn: Control) = inc clicks
    f.clickButton(tv, s.alpha)
    check s.alpha.expanded and tv.selected == nil     # the expander does not select
    f.clickLabel(tv, s.beta, clicks = 2)
    check s.beta.expanded and dbl == 1                 # double click toggles
    f.clickLabel(tv, s.beta, clicks = 2)
    check not s.beta.expanded and dbl == 2
    # blank space right of the label selects nothing unless rowSelect
    tv.selected = nil
    let r = tv.nodeRect(s.gamma)
    let p = tv.clientToForm(pointF(r.right - 20, r.y + r.h / 2))
    f.click(p.x, p.y)
    check tv.selected == nil
    tv.rowSelect = true
    f.click(p.x, p.y)
    check tv.selected == s.gamma
    # showRoot = false: the top level has no expander column
    tv.showRoot = false
    check tv.expanderRect(s.alpha).w == 0 and tv.expanderRect(s.a2).w > 0

  test "label edit lifecycle":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    var editing, edited = 0
    var allowEdit = true
    tv.onEditing = proc(sn: Control, n: TreeNode, allow: var bool) =
      inc editing
      allow = allowEdit
    tv.onEdited = proc(sn: Control, n: TreeNode, text: var string) =
      inc edited
      if text == "bad": text = "fixed"
    tv.selected = s.beta
    tv.setFocus()
    f.tap keyF2
    check tv.isEditing and tv.editingNode == s.beta and editing == 1
    check tv.editControl.text == "Beta" and tv.editControl.visible
    check f.activeControl == tv.editControl
    # the editor sits on the label row
    let row = tv.nodeRect(s.beta)
    check tv.editControl.top == row.y and tv.editControl.height == row.h
    tv.editControl.text = "Beta2"
    f.tap keyEnter
    check not tv.isEditing and s.beta.text == "Beta2" and edited == 1
    check f.activeControl == tv
    check not tv.editControl.visible
    # Escape cancels
    f.tap keyF2
    tv.editControl.text = "nope"
    f.tap keyEscape
    check not tv.isEditing and s.beta.text == "Beta2" and edited == 1
    # onEdited may change the text
    f.tap keyF2
    tv.editControl.text = "bad"
    f.tap keyEnter
    check s.beta.text == "fixed"
    # focus loss commits
    f.tap keyF2
    tv.editControl.text = "lost"
    let other = newEdit(f, "", 250, 10, 100, 24)
    other.setFocus()
    check not tv.isEditing and s.beta.text == "lost" and edited == 3
    # veto and readOnly
    allowEdit = false
    tv.selected = s.alpha
    tv.setFocus()
    f.tap keyF2
    check not tv.isEditing and editing == 5
    allowEdit = true
    tv.readOnly = true
    f.tap keyF2
    check not tv.isEditing
    tv.readOnly = false
    # deleting the node being edited ends the edit
    f.tap keyF2
    check tv.isEditing
    s.alpha.delete()
    check not tv.isEditing
    # code API
    check tv.beginEdit(s.gamma)
    tv.endEdit(cancel = true)
    check not tv.isEditing and s.gamma.text == "Gamma"

  test "slow second click starts editing":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    f.clickLabel(tv, s.beta)                          # select
    check not tv.isEditing
    f.clickLabel(tv, s.beta)                          # second click: slow
    check not tv.isEditing
    var n = 0
    while not tv.isEditing and n < 40:
      Application.processMessages(20)
      inc n
    check tv.isEditing and tv.editingNode == s.beta
    tv.endEdit(cancel = true)
    # another click in between cancels it
    f.clickLabel(tv, s.beta)
    f.clickLabel(tv, s.beta, clicks = 2)              # a double click is not a slow click
    sleep 80
    Application.processMessages(10)
    check not tv.isEditing

  test "check boxes, tri-state propagation":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    s.alpha.expand()
    s.a2.expand()
    tv.checkboxes = true
    var events: seq[string]
    tv.onChecked = proc(sn: Control, n: TreeNode) = events.add n.text
    let cr = tv.checkRect(s.a1)
    check cr.w > 0
    let p = tv.at(cr)
    f.click(p.x, p.y)
    check s.a1.checked == cbChecked and events == @["a1"]
    check tv.selected == nil                            # the box does not select
    f.click(p.x, p.y)
    check s.a1.checked == cbUnchecked
    events.setLen 0
    tv.selected = s.a3
    tv.setFocus()
    f.tap keySpace
    check s.a3.checked == cbChecked and events == @["a3"]
    # propagation
    tv.propagateChecks = true
    tv.toggleCheck(s.a2)
    check s.x.checked == cbChecked and s.z.checked == cbChecked
    check s.a2.checked == cbChecked
    check s.alpha.checked == cbGrayed                    # a1 unchecked, a2/a3 checked
    tv.toggleCheck(s.a1)
    check s.alpha.checked == cbChecked
    tv.toggleCheck(s.y)                                  # uncheck one grandchild
    check s.a2.checked == cbGrayed and s.alpha.checked == cbGrayed
    tv.toggleCheck(s.a2)                                 # grayed -> checked
    check s.a2.checked == cbChecked and s.y.checked == cbChecked
    s.a2.checked = false
    check s.x.checked == cbUnchecked

  test "scroll keeps the selection visible":
    let f = newShown()
    let tv = mkTree(f, 102)                               # 5 rows
    for i in 0 ..< 40: tv.items.addChild(nil, "Item " & $i)
    settle f
    check tv.vScrollBar.visible
    tv.selected = tv.items.top(30)
    check tv.scrollPos.y > 0
    let r = tv.nodeRect(tv.items.top(30))
    check r.y >= tv.viewport.y and r.bottom <= tv.viewport.bottom + 0.5
    tv.setFocus()
    f.tap keyHome
    check tv.scrollPos.y == 0 and tv.selected == tv.items.top(0)
    for i in 0 ..< 8: f.tap keyDown
    check tv.selected == tv.items.top(8)
    let r2 = tv.nodeRect(tv.selected)
    check r2.bottom <= tv.viewport.bottom + 0.5 and r2.y >= tv.viewport.y
    f.tap keyPageDown
    check tv.selected.rowIndex > 8
    f.tap keyEnd
    check tv.selected == tv.items.top(39)
    check tv.scrollPos.y == tv.maxScroll.y
    # a deep hidden node: selecting expands and scrolls
    let deep = tv.items.top(2).addChild("deep").addChild("deeper")
    tv.selected = deep
    check deep.rowIndex >= 0
    let r3 = tv.nodeRect(deep)
    check r3.y >= tv.viewport.y and r3.bottom <= tv.viewport.bottom + 0.5

  test "custom draw, images, hide selection":
    let f = newShown()
    let tv = mkTree(f)
    let s = sample(tv)
    let il = newImageList(16, 16)
    il.add newImage(16, 16, rgb(200, 60, 60))
    il.add newImage(16, 16, rgb(60, 60, 200))
    check il.count == 2 and il.image(5) == nil
    tv.images = il
    s.alpha.imageIndex = 0
    s.alpha.selectedIndex = 1
    s.alpha.expand()
    tv.selected = s.alpha
    var seen: seq[string]
    var firstState: ItemStates
    tv.onCustomDrawItem = proc(sn: Control, c: Canvas, n: TreeNode, r: RectF,
                               st: ItemStates, def: var bool) =
      seen.add n.text
      if n == s.alpha: firstState = st
      def = n.text != "a1"
    tv.invalidate()
    discard f.paintIfDirty()
    check seen.len == tv.rowCount and seen[0] == "Alpha"
    check isSelected in firstState
    tv.hideSelection = true
    seen.setLen 0
    tv.invalidate()
    discard f.paintIfDirty()
    check isSelected notin firstState                     # no focus: hidden
    tv.setFocus()
    tv.invalidate()
    discard f.paintIfDirty()
    check isSelected in firstState and isFocused in firstState
    check tv.itemHeight >= 20

  test "100,000 nodes: only visible rows are touched":
    let f = newShown(400, 300)
    let tv = mkTree(f, 262)
    var painted = 0
    tv.onCustomDrawItem = proc(sn: Control, c: Canvas, n: TreeNode, r: RectF,
                               st: ItemStates, def: var bool) = inc painted
    var t0 = getMonoTime()
    template ms(): float = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    tv.beginUpdate()
    for i in 0 ..< 1000:
      let p = tv.items.addChild(nil, "Folder " & $i)
      for j in 0 ..< 100: p.addChild("Item " & $i & "." & $j)
    tv.endUpdate()
    let build = ms()
    check tv.nodeCount == 101_000 and tv.rowCount == 1000
    # expand 100 folders one by one (incremental splices)
    t0 = getMonoTime()
    for i in 0 ..< 100: tv.items.top(i * 10).expanded = true
    let expand100 = ms()
    check tv.rowCount == 1000 + 100 * 100
    # a single expand / collapse near the top of the 11,000 row list
    t0 = getMonoTime()
    for k in 0 ..< 20:
      tv.items.top(1).expand()
      tv.items.top(1).collapse()
    let toggle = ms() / 40
    check tv.rowCount == 11_000
    # append / insert into an expanded folder with many children, no beginUpdate
    let big = tv.items.top(0)
    t0 = getMonoTime()
    for k in 0 ..< 3_000: big.addChild("more " & $k)
    let append = ms()
    check tv.rowCount == 14_000
    t0 = getMonoTime()
    for k in 0 ..< 20: big.insert(0, "front " & $k)
    let insertFront = ms() / 20
    check tv.rowCount == 14_020
    for i in 0 ..< tv.rowCount:
      if i mod 997 == 0: check tv.nodeAtRow(i).rowIndex == i
    # painting touches only the visible rows
    settle f
    painted = 0
    tv.invalidate()
    t0 = getMonoTime()
    discard f.paintIfDirty()
    let paint1 = ms()
    let rowsVisible = int(ceil(tv.viewport.h / tv.itemHeight)) + 1
    check painted > 0 and painted <= rowsVisible
    # scroll to the middle and the end
    tv.scrollTo(0, tv.maxScroll.y / 2)
    painted = 0
    tv.invalidate()
    t0 = getMonoTime()
    for k in 0 ..< 50:
      tv.scrollBy(0, 20)
      discard f.paintIfDirty()
    let scrollPaint = ms() / 50
    check painted <= 50 * rowsVisible
    # selection of a deep node scrolls to it
    let last = tv.items.top(999)
    tv.selected = last
    check tv.nodeRect(last).bottom <= tv.viewport.bottom + 0.5
    # expand everything: all 101,000 rows
    t0 = getMonoTime()
    tv.expandAll()
    let expandAllMs = ms()
    check tv.rowCount == 101_000 + 3_020
    t0 = getMonoTime()
    tv.collapseAll()
    let collapseAllMs = ms()
    check tv.rowCount == 1000
    # delete a big subtree
    tv.items.top(0).expanded = true
    t0 = getMonoTime()
    tv.items.top(0).delete()
    let delMs = ms()
    check tv.rowCount == 999
    echo "  [treeview perf] build 101k nodes ", build.formatFloat(ffDecimal, 1),
         " ms, expand 100 folders ", expand100.formatFloat(ffDecimal, 2),
         " ms, toggle ", toggle.formatFloat(ffDecimal, 3),
         " ms, append 3k (11k rows after) ", append.formatFloat(ffDecimal, 1),
         " ms, insert at front (14k rows) ", insertFront.formatFloat(ffDecimal, 3),
         " ms, paint ", paint1.formatFloat(ffDecimal, 2), " ms (", rowsVisible,
         " rows max), scroll+paint ", scrollPaint.formatFloat(ffDecimal, 2),
         " ms, expandAll(", 104_020, ") ", expandAllMs.formatFloat(ffDecimal, 1),
         " ms, collapseAll ", collapseAllMs.formatFloat(ffDecimal, 1),
         " ms, delete subtree ", delMs.formatFloat(ffDecimal, 2), " ms"
    check toggle < 50 and insertFront < 100

suite "treeview (review fixes)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "a raising onExpanding leaves no batch update open":
    let f = newShown()
    let tv = mkTree(f)
    let a = tv.items.addChild(nil, "a")
    a.hasChildren = true
    let b = tv.items.addChild(nil, "b")
    b.hasChildren = true
    tv.onExpanding = proc(s: Control, n: TreeNode, allow: var bool) =
      raise newException(ValueError, "lazy boom")
    expect ValueError: tv.expandAll()
    check not tv.isUpdating
    expect ValueError: a.expand(recursive = true)
    check not tv.isUpdating
    tv.onExpanding = nil
    tv.collapseAll()
    check not tv.isUpdating

  test "collapse(recursive) rebuilds the rows once (fast)":
    let f = newShown()
    let tv = mkTree(f)
    tv.beginUpdate()
    let root = tv.items.addChild(nil, "root")
    for i in 0 ..< 3000:
      let d = root.addChild("d" & $i)
      for j in 0 ..< 10: d.addChild("x")
    tv.endUpdate()
    root.expand(recursive = true)
    check tv.rowCount == 1 + 3000 + 30000
    let t0 = getMonoTime()
    root.collapse(recursive = true)
    let ms = float((getMonoTime() - t0).inNanoseconds) / 1e6
    echo "  [treeview perf] collapse(recursive) 33k rows: ", ms, " ms"
    check tv.rowCount == 1 and not root.expanded
    check ms < (when defined(release): 500.0 else: 3000.0)

  test "clear drops focus once and fires onChange once":
    let f = newShown()
    let tv = mkTree(f)
    for i in 0 ..< 1000: tv.items.addChild(nil, "n" & $i)
    var cnt = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc cnt
    tv.selected = tv.items.top(999)
    cnt = 0
    tv.items.clear()
    check cnt == 1 and tv.selected == nil and tv.selCount == 0
    cnt = 0
    tv.items.clear()                                # nothing left: silent
    check cnt == 0
    # node.clear with the focus inside: one change, focus on the node
    let a = tv.items.addChild(nil, "A")
    for i in 0 ..< 50: a.addChild("k" & $i)
    a.expand()
    tv.selected = a.child(30)
    cnt = 0
    a.clear()
    check cnt == 1 and tv.selected == a and tv.isSelected(a) and a.childCount == 0

  test "collapse moves a hidden focus to the owner without onChanging, keeps others":
    let f = newShown()
    let tv = mkTree(f)
    tv.multiSelect = true
    let a = tv.items.addChild(nil, "A")
    let b = tv.items.addChild(nil, "B")
    let b1 = b.addChild("b1")
    b.expand()
    tv.selected = b1
    tv.setSelected(a, true)
    var changing = 0
    tv.onChanging = proc(s: Control, n: TreeNode, allow: var bool) =
      inc changing
      allow = false
    b.collapse()
    check changing == 0
    check tv.selected == b and a.selected and b.selected and not b1.selected
    check tv.selCount == 2

  test "selected = nil with nothing selected fires nothing":
    let f = newShown()
    let tv = mkTree(f)
    var cnt = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc cnt
    tv.selected = nil
    check cnt == 0
    let n = tv.items.addChild(nil, "n")
    tv.selected = n
    cnt = 0
    tv.selected = nil
    check cnt == 1

  test "the horizontal extent shrinks after the wide node goes":
    let f = newShown()
    let tv = mkTree(f)
    tv.items.addChild(nil, "short")
    let wide = tv.items.addChild(nil, "W".repeat(120))
    f.settle()
    discard f.paintIfDirty()
    let w0 = tv.contentSize.w
    check w0 > tv.viewport.w
    wide.delete()
    discard f.paintIfDirty()
    check tv.contentSize.w < w0 and tv.contentSize.w <= tv.viewport.w + 1
    # collapse of a wide subtree shrinks it too
    let p = tv.items.addChild(nil, "P")
    p.addChild("V".repeat(120))
    p.expand()
    discard f.paintIfDirty()
    let w1 = tv.contentSize.w
    check w1 > tv.viewport.w
    p.collapse()
    discard f.paintIfDirty()
    check tv.contentSize.w < w1

  test "collapse during beginUpdate prunes hidden selection at endUpdate":
    let f = newShown()
    let tv = mkTree(f)
    tv.multiSelect = true
    let s = sample(tv)
    s.alpha.expand()
    tv.selected = s.a1
    tv.setSelected(s.a3, true)
    tv.setSelected(s.gamma, true)
    var cnt = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc cnt
    tv.beginUpdate()
    s.alpha.collapse()
    check cnt == 0
    tv.endUpdate()
    check not s.a1.selected and not s.a3.selected and s.gamma.selected
    check tv.selected == s.alpha and s.alpha.selected
    check cnt == 1
    check tv.rowTexts == "Alpha,Beta,Gamma"

  test "keypad + - * handled on key down are not repeated by the text event":
    let f = newShown()
    let tv = mkTree(f)
    let n = tv.items.addChild(nil, "lazy")
    n.hasChildren = true
    var asked = 0
    tv.onExpanding = proc(s: Control, x: TreeNode, allow: var bool) =
      inc asked
      allow = false
    tv.selected = n
    tv.setFocus()
    f.tap Key(0x40000057)                           # keypad +
    Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id,
                                       text: "+"))
    check asked == 1
    f.tap Key(0x40000055)                           # keypad *
    Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id,
                                       text: "*"))
    check asked == 2
    # text alone still works
    Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id,
                                       text: "+"))
    check asked == 3

  test "type-ahead ignores shifted symbols but accepts shifted letters":
    let f = newShown()
    let tv = mkTree(f)
    let a = tv.items.addChild(nil, "Apple")
    let b = tv.items.addChild(nil, "Banana")
    let c = tv.items.addChild(nil, "1st")
    tv.selected = a
    tv.setFocus()
    f.tap 'b'.key, {ssShift}
    check tv.selected == b
    f.tap '1'.key, {ssShift}
    check tv.selected == b

  test "ImageList changes repaint / re-measure the view":
    let f = newShown()
    let tv = mkTree(f)
    let il = newImageList(16, 16)
    tv.images = il
    tv.itemHeight = 0
    tv.items.addChild(nil, "x")
    f.settle()
    discard f.paintIfDirty()
    let h0 = tv.contentSize.h
    il.height = 40
    check f.paintIfDirty()
    f.settle()
    check tv.contentSize.h > h0
    let v0 = il.version
    il.add(newImage(16, 16, rgb(1, 2, 3)))
    check il.version == v0 + 1
    tv.images = nil
    discard f.paintIfDirty()
    il.add(newImage(16, 16, rgb(1, 2, 3)))          # no longer listened to
    check not f.paintIfDirty()

suite "treeview (selection and extent)":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "the horizontal extent covers a wide node that was never painted":
    let f = newShown()
    let tv = mkTree(f)
    for i in 0 ..< 200: tv.items.addChild(nil, "n" & $i)
    tv.items.addChild(nil, "W".repeat(150))          # row 200, far below the view
    f.settle()
    check tv.contentSize.w > tv.viewport.w
    let vh = tv.viewport.h
    discard f.paintIfDirty()
    check tv.viewport.h == vh                        # painting changes no layout
    # a text change reaches the extent as well
    let n = tv.items.top(0)
    n.text = "V".repeat(300)
    check tv.contentSize.w > 1200.0

  test "selected = a node behind a vetoing onExpanding changes nothing":
    let f = newShown()
    let tv = mkTree(f)
    let a = tv.items.addChild(nil, "A")
    let deep = a.addChild("b").addChild("deep")
    tv.items.addChild(nil, "other")
    tv.onExpanding = proc(s: Control, n: TreeNode, allow: var bool) = allow = false
    var cnt = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc cnt
    tv.selected = deep
    check tv.selected == nil and cnt == 0 and deep.rowIndex < 0

  test "deleting a selected, unfocused node fires onChange":
    let f = newShown()
    let tv = mkTree(f)
    tv.multiSelect = true
    let a = tv.items.addChild(nil, "a")
    let b = tv.items.addChild(nil, "b")
    let c = tv.items.addChild(nil, "c")
    tv.selected = a
    b.selected = true
    c.selected = true
    tv.selected = a
    b.selected = true
    var cnt = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc cnt
    b.delete()
    check cnt == 1 and tv.selCount == 1

  test "endUpdate reports one change for one logical change":
    let f = newShown()
    let tv = mkTree(f)
    let p = tv.items.addChild(nil, "p")
    let x = p.addChild("x")
    p.expand()
    var cnt = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc cnt
    tv.beginUpdate()
    tv.selected = x
    p.collapse()
    tv.endUpdate()
    check cnt == 1 and tv.selected == p

  test "collapsing under beginUpdate repairs anchor and cancels a hidden edit":
    let f = newShown()
    let tv = mkTree(f)
    let p = tv.items.addChild(nil, "p")
    let x = p.addChild("x")
    p.expand()
    tv.beginEdit(x)
    check tv.isEditing
    tv.beginUpdate()
    p.collapse()
    tv.endUpdate()
    check not tv.isEditing

  test "Shift+arrow range selection extends and shrinks incrementally":
    let f = newShown()
    let tv = mkTree(f, 400)
    tv.multiSelect = true
    for i in 0 ..< 10: tv.items.addChild(nil, "n" & $i)
    tv.selected = tv.items.top(2)
    f.activeControl = tv
    f.tap(keyDown, {ssShift})
    f.tap(keyDown, {ssShift})
    check tv.selCount == 3
    f.tap(keyUp, {ssShift})
    check tv.selCount == 2 and tv.items.top(3).selected and
          not tv.items.top(4).selected
    f.tap(keyUp, {ssShift}); f.tap(keyUp, {ssShift})
    check tv.selCount == 2 and tv.items.top(1).selected and tv.items.top(2).selected

  test "Ctrl+minus does not collapse the node":
    let f = newShown()
    let tv = mkTree(f)
    let p = tv.items.addChild(nil, "p")
    p.addChild("x")
    p.expand()
    tv.selected = p
    f.activeControl = tv
    f.tap('-'.key, {ssCtrl})
    check p.expanded

  test "multiSelect = false collapses selection to focus and fires onChange":
    let f = newShown()
    let tv = mkTree(f)
    tv.multiSelect = true
    let a = tv.items.addChild(nil, "a")
    let b = tv.items.addChild(nil, "b")
    let c = tv.items.addChild(nil, "c")
    tv.selected = a
    b.selected = true
    c.selected = true
    var changes = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc changes
    tv.multiSelect = false
    check tv.selCount == 1 and tv.selected == a and a.selected
    check changes == 1
    # Ctrl+Down leaves focus on b while only a is selected; turning multiSelect off aligns them
    tv.multiSelect = true
    tv.setFocus()
    f.tap(keyDown, {ssCtrl})
    check tv.selected == b and a.selected and not b.selected
    changes = 0
    tv.multiSelect = false
    check tv.selCount == 1 and tv.selected == b and b.selected and not a.selected
    check changes == 1

  test "active in-place edit follows its node when rows above expand or collapse":
    let f = newShown()
    let tv = mkTree(f)
    let a = tv.items.addChild(nil, "A")
    discard a.addChild("a1")
    discard a.addChild("a2")
    let b = tv.items.addChild(nil, "B")
    f.settle()
    tv.beginEdit(b)
    check tv.isEditing
    let y0 = tv.labelRect(b).y
    a.expand()
    let y1 = tv.labelRect(b).y
    check y1 > y0
    # editor control moved with row B
    var ed: Edit
    for ch in tv.children:
      if ch of Edit and ch.visible: ed = Edit(ch)
    check ed != nil and abs(ed.top - y1) < 1'f32
    a.collapse()
    check abs(ed.top - y0) < 1'f32

suite "treeview design-time node data":
  Application.init()

  test "itemImages, itemSelectedImages and checkedItems in outline order":
    let tv = newTreeView(nil)
    tv.checkboxes = true
    tv.nodeLines = @["R", "  A", "    A1", "  B", "S"]
    check tv.itemImages.len == 0 and tv.checkedItems.len == 0
    tv.items[0].children[0].imageIndex = 3
    tv.items[0].children[0].children[0].imageIndex = 1
    tv.items[1].selectedIndex = 2
    tv.items[0].children[1].checked = true
    check tv.itemImages == @["-1", "3", "1"]
    check tv.itemSelectedImages == @["-1", "-1", "-1", "-1", "2"]
    check tv.checkedItems == @["3"]
    let w = newTreeView(nil)
    w.checkboxes = true
    w.nodeLines = tv.nodeLines
    w.itemImages = tv.itemImages
    w.itemSelectedImages = tv.itemSelectedImages
    w.checkedItems = tv.checkedItems
    check w.items[0].children[0].imageIndex == 3
    check w.items[0].children[0].children[0].imageIndex == 1
    check w.items[1].selectedIndex == 2
    check w.items[0].children[1].checked == cbChecked
    check w.items[0].children[0].checked == cbUnchecked

  test "with propagateChecks a checked parent checks its children, a grayed one is derived":
    let tv = newTreeView(nil)
    tv.checkboxes = true
    tv.propagateChecks = true
    tv.nodeLines = @["R", "  A", "  B", "S"]
    tv.checkedItems = @["1"]                     # A only
    check tv.items[0].checked == cbGrayed
    check tv.checkedItems == @["1"]              # R is not listed
    tv.checkedItems = @["0", "1", "2"]
    check tv.items[0].checked == cbChecked and tv.items[0].children[1].checked == cbChecked
    check tv.checkedItems == @["0", "1", "2"]
    tv.checkedItems = @[]
    check tv.items[0].checked == cbUnchecked and tv.items[0].children[0].checked == cbUnchecked

suite "treeview moveTo, sorting and drag-and-drop":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "moveTo covers all attach modes and preserves state":
    let f = newShown()
    let tv = mkTree(f)
    let a = tv.items.addChild(nil, "A")
    let a1 = a.addChild("A1")
    a.expanded = true
    let marker = new Button
    a.data = marker
    let b = tv.items.addChild(nil, "B")
    let c = tv.items.addChild(nil, "C")
    tv.selected = a
    a.moveTo(c, naAdd)
    check tv.items.top(0) == b and tv.items.top(1) == c and tv.items.top(2) == a
    check a.data == marker and a.expanded and a.child(0) == a1 and tv.selected == a
    a.moveTo(b, naAddFirst)
    check tv.items.top(0) == a
    a.moveTo(c, naInsert)
    check tv.items.top(0) == b and tv.items.top(1) == a and tv.items.top(2) == c
    a.moveTo(b, naAddChild)
    check b.child(0) == a and a.level == 1 and a1.level == 2
    let d = b.addChild("D")
    a.moveTo(b, naAddChildFirst)
    check b.child(0) == a and b.child(1) == d
    a.moveTo(nil, naAdd)
    check tv.items.top(tv.items.topCount - 1) == a and a.level == 0 and a1.level == 1
    expect ValueError:
      a.moveTo(a, naAddChild)
    expect ValueError:
      a.moveTo(a1, naAddChild)
    check a.level == 0 and a1.parent == a

  test "alphaSort and customSort are stable, preserve selection and do not expand lazy nodes":
    let f = newShown()
    let tv = mkTree(f)
    let c = tv.items.addChild(nil, "c")
    let a1 = tv.items.addChild(nil, "a")
    let a2 = tv.items.addChild(nil, "A")
    let b = tv.items.addChild(nil, "b")
    let lazy = tv.items.addChild(nil, "lazy")
    lazy.hasChildren = true
    var expandedCalls = 0
    tv.onExpanding = proc(s: Control, n: TreeNode, allow: var bool) = inc expandedCalls
    tv.selected = b
    tv.alphaSort()
    check tv.items.top(0) == a1 and tv.items.top(1) == a2
    check tv.items.top(2) == b and tv.items.top(3) == c
    check tv.selected == b and expandedCalls == 0
    c.addChild("z")
    c.addChild("m")
    c.alphaSort(recurse = false)
    check c.child(0).text == "m" and c.child(1).text == "z"
    tv.customSort(proc(x, y: TreeNode): int = cmp(y.text, x.text))
    check tv.items.top(0).text == "lazy"

  test "dragStartsAt, dropTarget, dragOver and dragDrop":
    let f = newShown()
    let tv = mkTree(f)
    let a = tv.items.addChild(nil, "Alpha")
    let a1 = a.addChild("sub")
    let b = tv.items.addChild(nil, "Beta")
    tv.checkboxes = true
    f.settle()
    let lr = tv.labelRect(a)
    let er = tv.expanderRect(a)
    let cr = tv.checkRect(a)
    check tv.dragStartsAt(lr.x + 2, lr.y + lr.h / 2)
    check not tv.dragStartsAt(er.x + 2, er.y + er.h / 2)
    check not tv.dragStartsAt(cr.x + 2, cr.y + cr.h / 2)
    check not tv.dragStartsAt(tv.viewport.right - 2, tv.viewport.bottom - 2)
    tv.onDragOver = proc(s, src: Control, x, y: float32, st: DragState, accept: var bool) =
      accept = true
    var accept = true
    let bRect = tv.labelRect(b)
    tv.dragOver(tv, bRect.x + 2, bRect.y + 2, dsDragMove, accept)
    check tv.dropTarget == b
    accept = false
    tv.dragOver(tv, bRect.x + 2, bRect.y + 2, dsDragLeave, accept)
    check tv.dropTarget == nil
    accept = true
    tv.dragOver(tv, bRect.x + 2, bRect.y + 2, dsDragMove, accept)
    check tv.dropTarget == b
    var sawTarget: TreeNode = nil
    tv.onDragDrop = proc(s, src: Control, x, y: float32) =
      sawTarget = tv.dropTarget
      raise newException(ValueError, "boom")
    expect ValueError:
      tv.dragDrop(tv, bRect.x + 2, bRect.y + 2)
    check sawTarget == b and tv.dropTarget == nil
    check a1.parent == a

  test "dmAutomatic multi-select defers deselect until mouse up without drag":
    let f = newShown()
    let tv = mkTree(f)
    tv.multiSelect = true
    tv.dragMode = dmAutomatic
    let a = tv.items.addChild(nil, "Alpha")
    let b = tv.items.addChild(nil, "Beta")
    tv.selected = a
    b.selected = true
    check tv.selCount == 2
    f.settle()
    let ar = tv.labelRect(a)
    let p = tv.clientToForm(pointF(ar.x + 4, ar.y + ar.h / 2))
    f.feed(ekMouseDown, p.x, p.y)
    check tv.selCount == 2
    f.feed(ekMouseUp, p.x, p.y)
    check tv.selCount == 1 and tv.selected == a

  test "bold and textColor update label metrics, editor font and repaint":
    let f = newShown()
    let tv = mkTree(f)
    let n = tv.items.addChild(nil, "Important node")
    f.settle()
    discard f.paintIfDirty()
    let w0 = tv.labelRect(n).w
    n.bold = true
    check n.bold and f.paintIfDirty()
    let w1 = tv.labelRect(n).w
    check w1 >= w0
    n.textColor = rgb(200, 40, 40)
    check n.textColor == rgb(200, 40, 40) and f.paintIfDirty()
    n.textColor = rgb(200, 40, 40)
    check not f.paintIfDirty()
    check tv.beginEdit(n)
    check fsBold in tv.editControl.font.style
    tv.endEdit(cancel = true)
    n.bold = false
    check not n.bold and f.paintIfDirty()
    check tv.labelRect(n).w == w0

  test "showClippedHints and clippedHint return full text when clipped":
    let f = newShown()
    let tv = mkTree(f)
    check tv.showClippedHints
    check tv.hasKeyboardHint
    let short = tv.items.addChild(nil, "Hi")
    let longText = "A very long tree node label that definitely overflows the right edge"
    let longNode = tv.items.addChild(nil, longText)
    f.settle()
    discard f.paintIfDirty()
    let lp = tv.labelRect(longNode)
    let sp = tv.labelRect(short)
    check tv.clippedHint(pointF(sp.x + 2, sp.y + 2), false).text == ""
    check tv.clippedHint(pointF(lp.x + 2, lp.y + 2), false).text == longText
    tv.selected = longNode
    check tv.clippedHint(pointF(0, 0), true).text == longText
    tv.showClippedHints = false
    check not tv.hasKeyboardHint
    check tv.clippedHint(pointF(lp.x + 2, lp.y + 2), false).text == ""

  test "moveTo into collapsed parent prunes selection, focus, editor and checks":
    let f = newShown()
    let tv = mkTree(f)
    tv.checkboxes = true
    tv.propagateChecks = true
    let pOld = tv.items.addChild(nil, "Old")
    let nMove = pOld.addChild("Move")
    discard pOld.addChild("Stay")
    pOld.expand()
    nMove.checked = cbChecked
    check pOld.checked == cbGrayed
    let pCollapsed = tv.items.addChild(nil, "Collapsed")
    discard pCollapsed.addChild("Existing")
    check pCollapsed.checked == cbUnchecked
    tv.selected = nMove
    check tv.beginEdit(nMove)
    check tv.isEditing
    nMove.moveTo(pCollapsed, naAddChild)
    check not nMove.isVisible
    check not tv.isSelected(nMove)
    check tv.selected != nMove
    check not tv.isEditing
    check pOld.checked == cbUnchecked
    check pCollapsed.checked == cbGrayed

  test "dragOver clears dropTarget when onDragOver cancels the drag":
    let f = newShown()
    let src = newTreeView(f, 0, 0, 100, 100)
    let a = src.items.addChild(nil, "Src")
    let tv = newTreeView(f, 120, 0, 150, 100)
    let target = tv.items.addChild(nil, "Dst")
    f.settle()
    src.beginDrag(immediate = true)
    let tr = tv.labelRect(target)
    let p = tv.clientToForm(pointF(tr.x + 2, tr.y + 2))
    tv.onDragOver = proc(s, source: Control, x, y: float32, st: DragState,
                         accept: var bool) =
      if st != dsDragLeave:
        accept = true
        endDrag(false)
    f.feed(ekMouseMove, p.x, p.y, shift = {ssLeft})
    check dragSource() == nil
    check tv.dropTarget == nil
    check a.text == "Src"

  test "rowSelect allows dragStartsAt on thRow; deferred deselect requires same node":
    let f = newShown()
    let tv = mkTree(f)
    tv.rowSelect = true
    tv.multiSelect = true
    tv.dragMode = dmAutomatic
    let a = tv.items.addChild(nil, "A")
    let b = tv.items.addChild(nil, "B")
    f.settle()
    let rr = tv.nodeRect(a)
    check tv.dragStartsAt(rr.right - 10, rr.y + rr.h / 2)
    # Without starting a drag (turn off dragStart via rowSelect=false after press?
    # Better: press on row with rowSelect=true, then release far below on empty area)
    tv.selected = a
    b.selected = true
    check tv.selCount == 2
    tv.rowSelect = false
    let lr = tv.labelRect(a)
    let downPt = tv.clientToForm(pointF(lr.x + 2, lr.y + lr.h / 2))
    f.feed(ekMouseDown, downPt.x, downPt.y)
    let offPt = tv.clientToForm(pointF(tv.viewport.right - 5, tv.viewport.bottom - 5))
    f.feed(ekMouseUp, offPt.x, offPt.y)
    check tv.selCount == 2

  test "showClippedHints dismisses hint on scroll, resize, focus loss and mutation":
    let f = newShown()
    let tv = mkTree(f, 82)
    let longText = "A very long tree node label that definitely overflows the right edge"
    let n0 = tv.items.addChild(nil, longText)
    for i in 1 .. 10: tv.items.addChild(nil, "Item " & $i)
    f.settle()
    Application.showHint = true
    Application.hintPause = 20
    tv.selected = n0
    tv.setFocus()
    proc showHint() =
      let lp = tv.labelRect(n0)
      let p = tv.clientToForm(pointF(lp.x + 2, lp.y + lp.h / 2))
      f.feed(ekMouseMove, p.x, p.y)
      let t0 = getMonoTime()
      while not hintVisible() and (getMonoTime() - t0).inMilliseconds < 500:
        Application.processMessages(10)
      check hintVisible()
    showHint()
    tv.scrollBy(0, 20)
    check not hintVisible()
    tv.scrollTo(0, 0)
    showHint()
    tv.width = 260
    f.settle()
    check not hintVisible()
    showHint()
    n0.text = longText & "!"
    check not hintVisible()
    showHint()
    tv.doExit()
    check not hintVisible()

suite "treeview columns":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  proc filled(f: Form): TreeView =
    result = mkTree(f)
    result.columns.add("Name", 120)
    let size = result.columns.add("Size", 60, taRight)
    size.maxWidth = 90
    result.columns.add("Kind", 100)
    result.nodeLines = @["src\t\tFolder", "  main.nim\t14 KB\tNim", "  a.nim\t2 KB\tNim",
                         "docs\t\tFolder"]
    f.settle()

  test "texts of the columns":
    let f = newShown()
    let tv = filled(f)
    let src = tv.items.top(0)
    check src.text == "src" and src.subItems == @["", "Folder"]
    check src.child(0).columnText(0) == "main.nim" and src.child(0).columnText(1) == "14 KB"
    check src.child(0).columnText(7) == ""
    src.child(1).setColumnText(4, "x")
    check src.child(1).subItems == @["2 KB", "Nim", "", "x"]
    src.child(1).setColumnText(0, "b.nim")
    check tv.nodeLines[2] == "  b.nim\t2 KB\tNim\t\tx"

  test "the header moves the rows down and the tree stays in its column":
    let f = newShown()
    let tv = filled(f)
    let (src, docs) = (tv.items.top(0), tv.items.top(1))
    check tv.headerHeight == 24
    check tv.nodeRect(src).y == 25
    check tv.contentSize.w == 280
    docs.text = "a label that is far too long for its column"
    f.settle()
    check tv.contentSize.w == 280
    check tv.labelRect(docs).right <= 121.5'f32
    check tv.hitTestAt(pointF(130, tv.nodeRect(docs).y + 5)) == (docs, thRow)
    check tv.nodeHint(docs) == docs.text
    check tv.clippedHint(pointF(130, tv.nodeRect(src).y + 5), false).text == ""
    src.setColumnText(1, "a size nobody can read")
    check tv.clippedHint(pointF(130, tv.nodeRect(src).y + 5), false).text == src.columnText(1)
    # deeper than the column is wide: nothing to hit, nothing drawn outside
    var n = docs
    for i in 1 .. 12: n = n.addChild("deep")
    n.makeVisible()
    f.settle()
    check tv.labelRect(n).w == 0
    tv.showHeader = false
    check tv.headerHeight == 0 and tv.nodeRect(tv.nodeAtRow(0)).y <= 1
    while tv.columns.len > 0: tv.columns.delete(0)
    f.settle()
    check tv.contentSize.w > 280

  test "header: click, resize, fit":
    let f = newShown()
    let tv = filled(f)
    var log: seq[string]
    tv.onColumnClick = proc(s: Control, c: TreeColumn) =
      log.add c.caption
      tv.sortByColumn(c.index, if tv.sortOrder == soAscending: soDescending else: soAscending)
    tv.onColumnResize = proc(s: Control, c: TreeColumn) = log.add c.caption & " " & $c.width
    let o = tv.clientToForm(pointF(0, 0))
    tv.items.top(0).expand()
    f.click(o.x + 150, o.y + 10)                    # Size
    check log == @["Size"] and tv.sortColumn == 1
    check tv.rowTexts == "docs,src,main.nim,a.nim" or tv.rowTexts == "src,main.nim,a.nim,docs"
    check tv.selected == nil                        # the header selects nothing
    f.click(o.x + 50, o.y + 10)
    f.click(o.x + 50, o.y + 10)
    check tv.sortOrder == soAscending or tv.sortOrder == soDescending
    log.setLen(0)
    # pressed on one column, released on another: no click
    f.feed(ekMouseDown, o.x + 50, o.y + 10)
    f.feed(ekMouseMove, o.x + 150, o.y + 10, shift = {ssLeft})
    f.feed(ekMouseUp, o.x + 150, o.y + 10)
    check log.len == 0
    f.feed(ekMouseMove, o.x + 121, o.y + 10)
    check tv.cursor == crSizeWE and tv.columnBorderAt(pointF(121, 10)) == 0
    f.feed(ekMouseDown, o.x + 121, o.y + 10)
    f.feed(ekMouseMove, o.x + 141, o.y + 10, shift = {ssLeft})
    f.feed(ekMouseMove, o.x - 400, o.y + 10, shift = {ssLeft})
    f.feed(ekMouseUp, o.x - 400, o.y + 10)
    check log == @["Name 140.0", "Name 20.0"]
    check tv.cursor == crDefault                     # let go outside the header
    f.feed(ekMouseMove, o.x + 60, o.y + 60)
    check tv.cursor == crDefault
    f.click(o.x + 21, o.y + 10, clicks = 2)          # fits
    check tv.columns[0].width > 60
    tv.columns[1].width = 500
    check tv.columns[1].width == 90
    f.feed(ekMouseMove, o.x + 1 + tv.columns[0].width, o.y + 10)
    check tv.cursor == crSizeWE
    tv.columns.move(1, 2)                            # the border went away
    check tv.cursor == crDefault
    tv.columns.move(2, 1)
    tv.columns[1].resizable = false
    check tv.columnBorderAt(pointF(1 + tv.columns[0].width + 90, 10)) == -1

  test "sorting and moving columns":
    let f = newShown()
    let tv = filled(f)
    tv.expandAll()
    tv.sortByColumn(1)
    check tv.rowTexts == "src,main.nim,a.nim,docs"   # "14 KB" before "2 KB"
    tv.sortByColumn(0, soDescending)
    check tv.rowTexts == "src,main.nim,a.nim,docs"
    tv.sortByColumn(0)
    check tv.rowTexts == "docs,src,a.nim,main.nim"
    tv.columns.move(0, 2)
    check tv.sortColumn == 2 and tv.columns[2].caption == "Name"
    check tv.nodeLines == @["\tFolder\tdocs", "\tFolder\tsrc", "  2 KB\tNim\ta.nim",
                            "  14 KB\tNim\tmain.nim"]
    tv.columns.move(2, 0)
    check tv.rowTexts == "docs,src,a.nim,main.nim"
    tv.columns.delete(1)
    check tv.columns.len == 2 and tv.sortColumn == 0
    tv.columns.delete(0)
    check tv.sortColumn == -1

  test "painting, own cells, and other parts of the tree":
    let f = newShown()
    let tv = filled(f)
    tv.expandAll()
    var cells: seq[string]
    tv.onCustomDrawSubItem = proc(s: Control, c: Canvas, n: TreeNode, column: int, r: RectF,
                                  st: ItemStates, def: var bool) =
      if n.level == 0: cells.add n.text & $column
    tv.gridLines = true
    tv.rowSelect = true
    tv.sortColumn = 0
    tv.sortOrder = soDescending
    tv.selected = tv.items.top(1)
    f.settle()
    check cells == @["src1", "src2", "docs1", "docs2"]
    check tv.beginEdit(tv.items.top(1))
    check tv.editControl.left + tv.editControl.width <= 121
    tv.endEdit(cancel = true)
    tv.scrollTo(60, 0)
    f.settle()
    let o = tv.clientToForm(pointF(0, 0))
    check tv.columnAt(pointF(70, 10)) == 1           # scrolls with the rows
    f.click(o.x + 180, o.y + 24 + 30)                # rowSelect: any cell
    check tv.selected.text == "main.nim"

  test "form files":
    let f = newShown()
    f.name = "F"
    let tv = filled(f)
    tv.name = "tv"
    tv.gridLines = true
    let g = loadNfm(formToNfm(f))
    let back = TreeView(g.findComponent("tv"))
    check back.columns.len == 3 and back.gridLines
    check back.columns[1].alignment == taRight and back.columns[1].maxWidth == 90
    check back.nodeLines == tv.nodeLines
    tv.columns[0].minWidth = 10
    tv.columns[0].width = 12
    check TreeView(loadNfm(formToNfm(f)).findComponent("tv")).columns[0].width == 12

  test "no tooltip for text that custom drawing replaced":
    let f = newShown()
    let tv = newTreeView(f, 0, 0, 90, 100)
    discard tv.columns.add("Name", 50)
    discard tv.columns.add("Secret", 40)
    let n = tv.items.addChild(nil, "a very long node label")
    n.subItems = @["a very long column text"]
    var (rows, cells) = (false, false)
    tv.onCustomDrawItem = proc(s: Control, c: Canvas, n: TreeNode, r: RectF,
                               st: ItemStates, def: var bool) = def = rows
    tv.onCustomDrawSubItem = proc(s: Control, c: Canvas, n: TreeNode, col: int, r: RectF,
                                  st: ItemStates, def: var bool) = def = cells
    proc cell(): string =
      let r = tv.nodeRect(n)
      tv.clippedHint(pointF(60, r.y + r.h / 2), false).text
    settle f
    check tv.nodeHint(n) == "" and cell() == ""
    rows = true
    tv.invalidate()
    settle f
    check tv.nodeHint(n) == n.text and cell() == ""
    cells = true
    tv.invalidate()
    settle f
    check cell() == n.columnText(1)

  test "custom drawing: hints before the first paint, removed nodes are let go":
    let f = newShown()
    let tv = newTreeView(f, 0, 0, 120, 80)
    tv.onCustomDrawItem = proc(s: Control, c: Canvas, n: TreeNode, r: RectF,
                               st: ItemStates, def: var bool) = def = n.text[0] == 'l'
    let n = tv.items.addChild(nil, "long enough to be clipped in this tree")
    check tv.nodeHint(n) == n.text
    var gone = 0
    block:
      let own = tv.items.addChild(nil, "own drawing")
      own.data = Payload(gone: addr gone)
    settle f
    tv.visible = false
    tv.items.clear()
    GC_fullCollect()
    check gone == 1

  test "F2 is free when the tree is read-only":
    let f = newShown()
    let tv = newTreeView(f)
    tv.readOnly = true
    tv.selected = tv.items.addChild(nil, "a")
    var k = keyF2
    tv.doKeyDown(k, {})
    check k == keyF2
