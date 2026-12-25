## Toolkit-neutral accessibility tree.
##
## `buildA11ySnapshot` walks a `Form` and its `Control` subtree and produces an
## `A11ySnapshot`: a flat list of `A11yNode`s (role, name, description, value,
## states, bounds, parent/child links, set position) that a platform bridge
## (`platform/atspi.nim` on Linux) publishes to assistive technologies. The
## snapshot is plain data: it never calls back into a platform API, and it is
## rebuilt (cheaply) whenever the UI changes.
##
## Identity
## --------
## Every node has a numeric `id`. Ids come from an `A11yBuilder`, which keeps
## them stable across snapshots for as long as a control stays in its form, so
## an assistive technology holding a reference to a node keeps reaching the
## same control. `A11yRootId` is always the application node; `A11yNoId` (0)
## means "none" (the parent of the root). Platform object paths are derived
## from these numbers only (`atspiObjectPath`), never from captions or names.
##
## Metadata without touching `Control`
## ------------------------------------
## Nothing here is stored on the controls. Per-control corrections go into the
## builder: `setA11yMeta(c, A11yOverride(...))` changes the role, name,
## description, value or states, hides a subtree, or supplies the items of a
## virtual collection (`A11yVirtualItem`, which carry `positionInSet` /
## `setSize`). `A11yProvider` callbacks let a custom control describe itself.
##
## This module imports the standard controls to infer roles, so it is not
## imported by `core` itself: an application opts in by importing it.

import std/[options, tables, unicode]
import ../graphics/geometry
import ./control, ./form, ./input
import ../controls/[common, button, checkbox, radiobutton, toggleswitch, label,
                    edit, memo, panel, listbox, listview, treeview, grids,
                    pagecontrol, combobox, trackbar, rangeslider, progressbar, menus, toolbar,
                    statusbar, scrollbar, imagectl, spinedit, segmentedcontrol, checklistbox,
                    calendar, collapsible, feedback, pathedit, searchedit, shortcutedit, shapes,
                    maskedit, linklabel, richview, codeedit, diffview, completion]

export options, tables

type
  A11yRole* = enum
    arUnknown, arApplication, arWindow, arPanel, arButton, arCheckBox,
    arRadioButton, arToggleSwitch, arLabel, arTextField, arTextArea, arList,
    arListItem, arTree, arTreeItem, arTable, arTabList, arTab, arComboBox,
    arSlider, arProgressBar, arMenuBar, arMenu, arMenuItem, arToolBar,
    arStatusBar, arScrollBar, arGroup, arImage, arCalendar, arChart, arNotification

  A11yState* = enum
    asVisible        ## the control and its ancestors are visible
    asShowing        ## ... and its window is shown
    asEnabled
    asSensitive      ## reacts to input (here: same as `asEnabled`)
    asFocusable
    asFocused
    asChecked
    asPressed        ## a toggle tool button held down
    asSelected
    asExpanded
    asReadOnly
    asModal
    asIndeterminate  ## a grayed (third state) check box
    asPassword       ## the text is masked
    asExpandable     ## can be opened (`asExpanded`) and closed
    asInvalid        ## has a validation error (`Control.errorText`)

  A11yNode* = object
    id*: uint64                ## stable internal id (see module doc)
    parentId*: uint64          ## `A11yNoId` for the root
    childIds*: seq[uint64]
    role*: A11yRole
    name*: string
    description*: string
    value*: string
    states*: set[A11yState]
    bounds*: RectF             ## screen coordinates (logical pixels)
    windowBounds*: RectF       ## relative to the form's client area
    positionInSet*: int        ## 1-based; 0 = unset
    setSize*: int              ## 0 = unset
    activatable*: bool         ## has a default action ("click")
    control*: Control          ## the control behind the node (nil for virtual items)
    action*: proc() {.closure.}
      ## The default action of a node without a control (menu and virtual
      ## items). Takes precedence over clicking `control`.

  A11ySnapshot* = object
    appName*: string
    rootId*: uint64
    nodes*: seq[A11yNode]
    index*: Table[uint64, int] ## node id -> position in `nodes`

  A11yVirtualItem* = object
    ## One item of a virtual collection (a list that draws its rows instead of
    ## having a control per row). Give only the items worth exposing (e.g. the
    ## visible window of a huge list) with their real position and the total.
    key*: int                  ## stable key within the owning control (keeps the id)
    keyName*: string           ## optional stable string key (overrides `key` when non-empty)
    role*: A11yRole            ## `arUnknown`: `arListItem`
    name*, description*, value*: string
    states*: set[A11yState]    ## `asVisible`/`asEnabled`/... are added when the owner has them
    bounds*: RectF             ## relative to the owning control's client area
    positionInSet*: int        ## 1-based; 0 = the item's index + 1
    setSize*: int              ## 0 = the number of items given
    action*: proc() {.closure.}

  A11yOverride* = object
    ## Corrections for one control (`setA11yMeta`). Unset options keep what was
    ## inferred.
    role*: Option[A11yRole]
    name*: Option[string]
    description*: Option[string]
    value*: Option[string]
    activatable*: Option[bool]
    addStates*, removeStates*: set[A11yState]
    hidden*: bool              ## leave the control and its subtree out
    positionInSet*, setSize*: int   ## 0 = keep
    virtualItems*: Option[seq[A11yVirtualItem]]
      ## Replaces the items inferred for lists (and adds items to any control).

  A11yProvider* = proc(c: Control, node: var A11yNode,
                       items: var seq[A11yVirtualItem]): bool
    ## Called for every control before the overrides are applied. Return true
    ## when it described `c` (fill `node`'s role/name/... and optionally
    ## `items`); the first provider that returns true wins.

  A11yBuilder* = ref object
    overrides*: Table[Control, A11yOverride]
    providers*: seq[A11yProvider]
    maxVirtualItems*: int      ## items inferred per list (default 500); setSize stays exact
    includeHidden*: bool       ## keep invisible controls (without `asVisible`)
    ids: Table[Control, uint64]
    itemIds: Table[(Control, int), uint64]
    itemNameIds: Table[(Control, string), uint64]
    menuIds: Table[MenuItem, uint64]
    nextId: uint64

const
  A11yNoId* = 0'u64
  A11yRootId* = 1'u64
  AtspiPathPrefix* = "/org/a11y/atspi/accessible"
  AtspiRootPath* = AtspiPathPrefix & "/root"
  AtspiNullPath* = "/org/a11y/atspi/null"

# ------------------------------------------------------------------ builder

proc newA11yBuilder*(): A11yBuilder =
  A11yBuilder(maxVirtualItems: 500, nextId: A11yRootId + 1)

var gDefaultBuilder: A11yBuilder
var gProviders: seq[A11yProvider]

proc registerA11yProvider*(p: A11yProvider) =
  ## Registers a toolkit-wide accessibility provider (for optional controls
  ## such as `ObjectInspector` that `core/accessibility` does not import).
  ## Per-builder `addProvider` callbacks run first and take precedence.
  if p != nil and p notin gProviders:
    gProviders.add p

proc unregisterA11yProvider*(p: A11yProvider) =
  ## Removes a provider previously registered with `registerA11yProvider`.
  let i = gProviders.find(p)
  if i >= 0:
    gProviders.delete(i)

proc defaultA11yBuilder*(): A11yBuilder =
  ## The builder used by `buildA11ySnapshot(form)` and `setA11yMeta(c, ...)`.
  if gDefaultBuilder == nil: gDefaultBuilder = newA11yBuilder()
  gDefaultBuilder

proc setA11yMeta*(b: A11yBuilder, c: Control, meta: A11yOverride) =
  ## Attaches accessibility corrections to `c` (replacing earlier ones). The
  ## builder keeps `c` alive until `clearA11yMeta`.
  if c != nil: b.overrides[c] = meta

proc clearA11yMeta*(b: A11yBuilder, c: Control) =
  b.overrides.del(c)

proc setA11yMeta*(c: Control, meta: A11yOverride) =
  defaultA11yBuilder().setA11yMeta(c, meta)

proc clearA11yMeta*(c: Control) =
  defaultA11yBuilder().clearA11yMeta(c)

proc addProvider*(b: A11yBuilder, p: A11yProvider) =
  if p != nil: b.providers.add p

proc allocId(b: A11yBuilder): uint64 =
  result = b.nextId
  inc b.nextId

proc idFor(b: A11yBuilder, c: Control): uint64 =
  result = b.ids.getOrDefault(c, A11yNoId)
  if result == A11yNoId:
    result = b.allocId()
    b.ids[c] = result

proc idFor(b: A11yBuilder, owner: Control, key: int): uint64 =
  result = b.itemIds.getOrDefault((owner, key), A11yNoId)
  if result == A11yNoId:
    result = b.allocId()
    b.itemIds[(owner, key)] = result

proc idFor(b: A11yBuilder, owner: Control, key: string): uint64 =
  result = b.itemNameIds.getOrDefault((owner, key), A11yNoId)
  if result == A11yNoId:
    result = b.allocId()
    b.itemNameIds[(owner, key)] = result

# ------------------------------------------------------------------ helpers

proc stripMnemonic*(s: string): string =
  ## "&File" -> "File", "Fish && Chips" -> "Fish & Chips".
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    if s[i] == '&':
      if i + 1 < s.len and s[i + 1] == '&':
        result.add '&'
        inc i
    else:
      result.add s[i]
    inc i

proc virtualItems*(names: openArray[string], selected = -1, first = 0,
                   total = 0, role = arListItem): seq[A11yVirtualItem] =
  ## Items of a (window of a) virtual list: `names[i]` is item `first + i` of
  ## `total` (0: `names.len`); `selected` is an absolute index.
  let size = if total > 0: total else: first + names.len
  for i, n in names:
    let at = first + i
    var it = A11yVirtualItem(key: at, role: role, name: n,
                             positionInSet: at + 1, setSize: size)
    if at == selected: it.states.incl asSelected
    result.add it

func screenOrigin(f: Form): PointF =
  # A form's left/top is its window position (see form.nim `applyPosition`).
  pointF(f.left, f.top)

func offset(r: RectF, p: PointF): RectF = rectF(r.x + p.x, r.y + p.y, r.w, r.h)

proc visibleInForm(c: Control, r: RectF): RectF =
  ## `r` (client coordinates of `c`) clipped through every ancestor, in form
  ## (root client) coordinates; empty when entirely clipped away.
  result = r
  var x = c
  while true:
    result = intersect(result, x.clientRect)
    if result.isEmpty: return
    let p = x.parent
    if p == nil: return
    result = x.clientToParent(result)
    if x.align == alNone:      # scrolling children are clipped to the viewport
      result = intersect(result, p.viewportRect())
      if result.isEmpty: return
    x = p

proc inTabOrder(c: Control): bool =
  ## `c` can be reached with Tab even while it is scrolled out of view, unlike
  ## the overflowed children of a tool bar.
  c.tabStop and (c.parent == nil or not c.parent.skipsTabOrder(c))

proc labelTargets(c: Control, into: var Table[Control, string]) =
  ## Labels with a `focusControl` name the control they point at.
  if c of Label:
    let l = Label(c)
    let t = l.focusControl
    if t != nil and not into.hasKey(t):
      let n = stripMnemonic(l.caption)
      if n.len > 0: into[t] = n
  if c of Container:
    for ch in Container(c).children: labelTargets(ch, into)

# ---------------------------------------------------------------- inference

proc inferRole(c: Control): A11yRole =
  if c of Form: arWindow
  elif c of Button: arButton
  elif c of CheckBox: arCheckBox
  elif c of RadioButton: arRadioButton
  elif c of ToggleSwitch: arToggleSwitch
  elif c of ToolButton: arButton
  elif c of ToolBar: arToolBar
  elif c of ClickableControl: arButton
  elif c of Label or c of LinkLabel: arLabel
  elif c of Edit: arTextField
  elif c of Memo or c of CodeEdit or c of TextView: arTextArea
  elif c of SpinEdit: arTextField
  elif c of ComboBox: arComboBox
  elif c of ListBox: arList
  elif c of ListView or c of CompletionList: arList
  elif c of TreeView: arTree
  elif c of DrawGrid: arTable
  elif c of TabSheet: arTab
  elif c of TabBase: arTabList
  elif c of SegmentedControl: arTabList
  elif c of TrackBar: arSlider
  elif c of RangeSlider: arSlider
  elif c of ProgressBar: arProgressBar
  elif c of ScrollBar: arScrollBar
  elif c of MainMenu: arMenuBar
  elif c of StatusBar: arStatusBar
  elif c of ImageControl or c of Shape: arImage
  elif c of FloatSpinEdit or c of DateEdit or c of TimeEdit or c of SearchEdit or
       c of ShortcutEdit or c of FileNameEdit or c of DirectoryEdit: arTextField
  elif c of CalendarView: arCalendar
  elif c of SimpleChart: arChart
  elif c of Toast: arNotification
  elif c of BusyIndicator: arLabel
  elif c of CollapsiblePanel: arGroup
  elif c of GroupBox: arGroup
  elif c of Container: arPanel
  else: arUnknown

proc inferValue(c: Control): string =
  if c of Edit:
    let e = Edit(c)
    if e.passwordChar != Rune(0): ""
    elif c of MaskEdit: MaskEdit(c).text       # not the blanks of the mask
    else: e.text
  elif c of SpinEdit: $SpinEdit(c).value
  elif c of FloatSpinEdit: FloatSpinEdit(c).edit.text
  elif c of DateEdit: DateEdit(c).dateIso
  elif c of TimeEdit: TimeEdit(c).timeIso
  elif c of SearchEdit: SearchEdit(c).text
  elif c of ShortcutEdit: ShortcutEdit(c).text
  elif c of FileNameEdit: FileNameEdit(c).fileName
  elif c of DirectoryEdit: DirectoryEdit(c).directory
  elif c of CalendarView: CalendarView(c).dateIso
  elif c of ComboBox: ComboBox(c).text
  elif c of TrackBar: $TrackBar(c).position
  elif c of RangeSlider: RangeSlider(c).valueText
  elif c of ProgressBar: $ProgressBar(c).position
  elif c of ScrollBar: $int(ScrollBar(c).position)
  elif c of StatusBar: StatusBar(c).simpleText
  elif c of SegmentedControl:
    let seg = SegmentedControl(c)
    let list = seg.items
    if seg.itemIndex in 0 ..< list.len: list[seg.itemIndex] else: ""
  else: ""
  # Memo text is left to a future Text interface (it can be huge).

proc segmentAction(seg: SegmentedControl, idx: int): proc() {.closure.} =
  # Give each closure its own `idx` rather than sharing the loop slot.
  result = proc() =
    if seg.isVisible and seg.isEnabled and idx < seg.items.len:
      seg.itemIndex = idx

proc toggleAction(list: CheckListBox, idx: int): proc() {.closure.} =
  result = proc() =
    if list.isVisible and list.isEnabled: list.toggle(idx)

proc inferItems(b: A11yBuilder, c: Control, focused: Control): seq[A11yVirtualItem] =
  let cap = max(b.maxVirtualItems, 0)
  if c of ListBox:
    let lb = ListBox(c)
    let n = lb.count
    for i in 0 ..< min(n, cap):
      var it = A11yVirtualItem(key: i, role: arListItem, name: lb[i],
                               positionInSet: i + 1, setSize: n)
      if lb.selected(i): it.states.incl asSelected     # real (multi-)selection
      if i == lb.itemIndex: it.states.incl asFocused   # the focus row
      if c of CheckListBox:
        it.role = arCheckBox
        if CheckListBox(c).isChecked(i): it.states.incl asChecked
        it.action = toggleAction(CheckListBox(c), i)
      result.add it
  elif c of ListView:
    let lv = ListView(c)
    let n = lv.count
    for i in 0 ..< min(n, cap):
      let li = lv.items[i]
      var it = A11yVirtualItem(key: i, role: arListItem, name: li.caption,
                               positionInSet: i + 1, setSize: n)
      if lv.selected(i): it.states.incl asSelected
      result.add it
  elif c of SegmentedControl:
    let seg = SegmentedControl(c)
    let list = seg.items
    let n = list.len
    let segFocused = focused != nil and (c == focused or c.focusTarget == focused)
    let segShown = not visibleInForm(seg, seg.clientRect).isEmpty
    let canFocusSeg = seg.isEnabled and (segShown or seg.inTabOrder)
    for i in 0 ..< min(n, cap):
      let label = if list[i].len > 0: list[i] else: "Item " & $(i + 1)
      var it = A11yVirtualItem(key: i, role: arTab, name: label,
                               bounds: seg.segmentRect(i),
                               positionInSet: i + 1, setSize: n)
      if canFocusSeg: it.states.incl asFocusable
      if i == seg.itemIndex:
        it.states.incl asSelected
        if segFocused: it.states.incl asFocused
      it.action = segmentAction(seg, i)
      result.add it

proc inferStates(c: Control, focused: Control): set[A11yState] =
  result = {}
  if c.isVisible: result.incl asVisible
  if c.isShowing: result.incl asShowing
  if c.isEnabled: result.incl {asEnabled, asSensitive}
  if c.canFocus: result.incl asFocusable
  if focused != nil and (c == focused or c.focusTarget == focused):
    result.incl asFocused
  if c of CheckBox:
    case CheckBox(c).state
    of cbChecked: result.incl asChecked
    of cbGrayed: result.incl asIndeterminate
    of cbUnchecked: discard
  elif c of RadioButton:
    if RadioButton(c).checked: result.incl asChecked
  elif c of ToggleSwitch:
    if ToggleSwitch(c).checked: result.incl asChecked
  elif c of ToolButton:
    if ToolButton(c).down: result.incl asPressed
  elif c of Edit:
    let e = Edit(c)
    if e.readOnly: result.incl asReadOnly
    if e.passwordChar != Rune(0): result.incl asPassword
  elif c of Memo:
    if Memo(c).readOnly: result.incl asReadOnly
  elif c of CodeEdit:
    if CodeEdit(c).readOnly: result.incl asReadOnly
  elif c of TextView: result.incl asReadOnly   # RichView, DiffView
  elif c of CollapsiblePanel:
    result.incl asExpandable
    if CollapsiblePanel(c).expanded: result.incl asExpanded
  elif c of Form:
    if Form(c).isModal: result.incl asModal
  if c.errorText.len > 0:
    result.incl asInvalid

# ------------------------------------------------------------------ walking

type Walk = object
  b: A11yBuilder
  snap: ptr A11ySnapshot
  focused: Control
  origin: PointF
  labels: Table[Control, string]
  seen: Table[Control, bool]
  menuIds: Table[MenuItem, uint64]

proc idFor(w: var Walk, m: MenuItem): uint64 =
  result = w.menuIds.getOrDefault(m, A11yNoId)
  if result == A11yNoId:
    result = w.b.menuIds.getOrDefault(m, A11yNoId)
    if result == A11yNoId: result = w.b.allocId()
    w.menuIds[m] = result

proc addNode(w: var Walk, n: sink A11yNode): int =
  result = w.snap.nodes.len
  w.snap.index[n.id] = result
  w.snap.nodes.add n

proc addChild(w: var Walk, parentIdx: int, n: sink A11yNode) =
  let id = n.id
  discard w.addNode(n)
  w.snap.nodes[parentIdx].childIds.add id

proc addItems(w: var Walk, parentIdx: int, owner: Control,
              items: seq[A11yVirtualItem]) =
  let p = w.snap.nodes[parentIdx]
  let inherited = p.states * {asVisible, asShowing, asEnabled, asSensitive}
  for i, it in items:
    let id =
      if it.keyName.len > 0: w.b.idFor(owner, it.keyName)
      else: w.b.idFor(owner, it.key)
    var states = it.states + inherited
    var winBounds = rectF(0, 0, 0, 0)
    var screenBounds = rectF(0, 0, 0, 0)
    if it.bounds.w > 0 and it.bounds.h > 0:
      let vis = visibleInForm(owner, it.bounds)
      if not vis.isEmpty:
        winBounds = vis
        screenBounds = vis.offset(w.origin)
      else:
        states.excl asShowing
    if asEnabled notin inherited:
      states.excl asFocusable
      states.excl asFocused
    if asShowing notin states:
      states.excl asFocused
    var n = A11yNode(id: id, parentId: p.id,
                     role: (if it.role == arUnknown: arListItem else: it.role),
                     name: it.name, description: it.description,
                     value: it.value, states: states,
                     bounds: screenBounds, windowBounds: winBounds,
                     positionInSet: (if it.positionInSet > 0: it.positionInSet else: i + 1),
                     setSize: (if it.setSize > 0: it.setSize else: items.len),
                     action: it.action, activatable: it.action != nil)
    w.addChild(parentIdx, n)

proc addMenu(w: var Walk, parentIdx: int, m: MenuItem) =
  var visible: seq[MenuItem]
  for i in 0 ..< m.count:
    let it = m[i]
    if it.visible and not it.isSeparator: visible.add it
  let parentStates = w.snap.nodes[parentIdx].states
  for i, it in visible:
    let sub = it.count > 0
    var n = A11yNode(id: w.idFor(it), parentId: w.snap.nodes[parentIdx].id,
                     role: (if sub: arMenu else: arMenuItem),
                     name: stripMnemonic(it.caption),
                     positionInSet: i + 1, setSize: visible.len,
                     activatable: not sub)
    n.states = parentStates * {asVisible, asShowing}
    if it.enabled and asEnabled in parentStates:
      n.states.incl {asEnabled, asSensitive}
    if it.checked: n.states.incl asChecked
    if not sub:
      let mi = it
      n.action = proc() = mi.click()
    let id = n.id
    let idx = w.addNode(n)
    w.snap.nodes[parentIdx].childIds.add id
    if sub: w.addMenu(idx, it)

proc walk(w: var Walk, c: Control, parentIdx: int) =
  let ov = w.b.overrides.getOrDefault(c)
  if ov.hidden: return
  if not w.b.includeHidden and not c.visible and not (c of Form): return
  w.seen[c] = true

  var n = A11yNode(id: w.b.idFor(c), control: c)
  n.parentId = if parentIdx >= 0: w.snap.nodes[parentIdx].id else: A11yNoId
  var items: seq[A11yVirtualItem]
  var described = false
  for p in w.b.providers:
    if p(c, n, items):
      described = true
      break
  if not described:
    for p in gProviders:
      if p(c, n, items):
        described = true
        break
  n.id = w.b.idFor(c)            # a provider must not change identity
  n.control = c
  if not described:
    n.role = inferRole(c)
    n.name = if c of Toast: Toast(c).message
             elif c of SimpleChart: SimpleChart(c).title
             elif c of LinkLabel: LinkLabel(c).displayText
             elif c of BusyIndicator or c of CollapsiblePanel: c.caption   # drawn as it is
             else: stripMnemonic(c.caption)
    if n.role in {arTextField, arTextArea, arComboBox, arSlider, arList,
                  arTree, arTable, arProgressBar, arScrollBar}:
      n.name = w.labels.getOrDefault(c, "")     # their caption is not a label
    if n.name.len == 0: n.name = w.labels.getOrDefault(c, "")
    if n.name.len == 0: n.name = c.hint
    if n.name.len == 0: n.name = c.name
    n.description = if c.errorText.len > 0: c.errorText
                    elif n.name != c.hint: c.hint
                    else: ""
    n.value = inferValue(c)
    n.activatable = c of ClickableControl
    if c of CollapsiblePanel:
      let panel = CollapsiblePanel(c)
      n.activatable = true
      n.action = proc() =
        if panel.isVisible and panel.isEnabled: panel.toggle()
    items = w.b.inferItems(c, w.focused)
  n.states = n.states + inferStates(c, w.focused)
  if c of Form:
    n.windowBounds = rectF(0, 0, c.width, c.height)
  else:
    let vis = visibleInForm(c, c.clientRect)
    if not vis.isEmpty:
      n.windowBounds = vis
    else:
      n.states.excl asShowing
      if not c.inTabOrder:
        n.states.excl asFocusable
        n.states.excl asFocused
  n.bounds =
    if n.windowBounds.isEmpty: rectF(0, 0, 0, 0)
    else: n.windowBounds.offset(w.origin)

  if ov.role.isSome: n.role = ov.role.get
  if ov.name.isSome: n.name = ov.name.get
  if ov.description.isSome: n.description = ov.description.get
  if ov.value.isSome: n.value = ov.value.get
  if ov.activatable.isSome: n.activatable = ov.activatable.get
  n.states = n.states + ov.addStates - ov.removeStates
  if ov.positionInSet > 0: n.positionInSet = ov.positionInSet
  if ov.setSize > 0: n.setSize = ov.setSize
  if ov.virtualItems.isSome: items = ov.virtualItems.get

  let idx = w.snap.nodes.len
  if parentIdx >= 0: w.addChild(parentIdx, n)
  else: discard w.addNode(n)
  if c of MainMenu:
    w.addMenu(idx, MainMenu(c).items)
  if items.len > 0:
    w.addItems(idx, c, items)
  if c of Container:
    for ch in Container(c).children:
      w.walk(ch, idx)

proc dropIds(b: A11yBuilder, gone: seq[Control]) =
  for c in gone: b.ids.del c
  var goneItems: seq[(Control, int)]
  for k in b.itemIds.keys:
    if not b.ids.hasKey(k[0]): goneItems.add k
  for k in goneItems: b.itemIds.del k
  var goneNameItems: seq[(Control, string)]
  for k in b.itemNameIds.keys:
    if not b.ids.hasKey(k[0]): goneNameItems.add k
  for k in goneNameItems: b.itemNameIds.del k

proc prune(b: A11yBuilder, built: openArray[Form], seen: Table[Control, bool]) =
  ## Forgets ids of controls that left the built forms or were freed (their
  ## root is no longer a form), and of their virtual items. A
  ## form that is neither built now nor open (closed) is forgotten entirely, so
  ## the tables never keep a closed form alive; open forms outside a partial
  ## snapshot keep their ids.
  let open = openForms()
  var gone: seq[Control]
  for c in b.ids.keys:
    if seen.hasKey(c): continue
    let r = c.root
    if not (r of Form) or Form(r) in built or Form(r) notin open: gone.add c
  b.dropIds(gone)

proc retireA11yForm*(b: A11yBuilder, form: Form) =
  ## Forgets every id (controls, items) the builder holds for `form`'s subtree.
  ## Call it when a form closes if you build snapshots of a subset of forms.
  if form == nil: return
  var gone: seq[Control]
  for c in b.ids.keys:
    if c == Control(form) or c.root == Control(form): gone.add c
  b.dropIds(gone)

proc retireA11yForm*(form: Form) =
  defaultA11yBuilder().retireA11yForm(form)

func idCount*(b: A11yBuilder): int =
  ## Number of controls the builder currently holds ids for.
  b.ids.len

proc buildA11ySnapshot*(b: A11yBuilder, forms: openArray[Form],
                        appName = "nimvcl"): A11ySnapshot =
  ## One application node (`A11yRootId`) with a window node per form.
  result.appName = appName
  result.rootId = A11yRootId
  var w = Walk(b: b, snap: addr result)
  discard w.addNode(A11yNode(id: A11yRootId, parentId: A11yNoId,
                             role: arApplication, name: appName,
                             states: {asVisible, asShowing, asEnabled, asSensitive}))
  for f in forms:
    if f == nil: continue
    w.focused = f.activeControl
    w.origin = f.screenOrigin
    w.labels.clear()
    labelTargets(f, w.labels)
    w.walk(f, 0)
  b.prune(forms, w.seen)
  b.menuIds = move(w.menuIds)  # Keep only menu items exposed in this snapshot.

proc buildA11ySnapshot*(b: A11yBuilder, form: Form,
                        appName = "nimvcl"): A11ySnapshot =
  b.buildA11ySnapshot([form], appName)

proc buildA11ySnapshot*(form: Form, appName = "nimvcl"): A11ySnapshot =
  ## Snapshot of `form` with the default builder (stable ids, `setA11yMeta`).
  defaultA11yBuilder().buildA11ySnapshot([form], appName)

# ------------------------------------------------------------------ queries

func findNode*(snap: A11ySnapshot, id: uint64): int =
  ## Index of node `id` in `snap.nodes`, or -1.
  snap.index.getOrDefault(id, -1)

func isActionable*(n: A11yNode): bool =
  n.activatable and asEnabled in n.states and asSensitive in n.states

proc acceptsInput*(snap: A11ySnapshot, id: uint64): bool =
  ## False when node `id` belongs to a form that currently takes no input (a
  ## modal form or a form-less modal state is active). Assistive technologies
  ## must not reach around that gate. Unknown nodes are refused; so is any node
  ## whose form cannot be determined while a modal state is active.
  var i = snap.findNode(id)
  if i < 0: return false
  while i >= 0 and snap.nodes[i].control == nil:     # menu and virtual items
    i = snap.findNode(snap.nodes[i].parentId)
  if i >= 0:
    let r = snap.nodes[i].control.root
    if r of Form: return Form(r).acceptsInput
  not modalActive()

proc activateNode*(snap: A11ySnapshot, id: uint64): bool =
  ## Runs the default action of node `id` ("click"). Refused (false) for an
  ## unknown, non-activatable, disabled or insensitive node, when the owning
  ## form is gated by a modal form, and when the control has since been
  ## disabled or hidden.
  let i = snap.findNode(id)
  if i < 0: return false
  let n = snap.nodes[i]
  if not n.isActionable or not snap.acceptsInput(id): return false
  if n.action != nil:
    n.action()
    return true
  let c = n.control
  if c == nil or not c.isEnabled or not c.isVisible: return false
  if c of ClickableControl: ClickableControl(c).activate()
  else: c.doClick()
  true

proc focusNode*(snap: A11ySnapshot, id: uint64): bool =
  ## Moves the keyboard focus to node `id`'s control when it can take it.
  let i = snap.findNode(id)
  if i < 0: return false
  let c = snap.nodes[i].control
  if c == nil or not snap.acceptsInput(id): return false
  let t = c.focusTarget
  if t == nil or t.host == nil or not canTakeFocus(t): return false
  setFocus(t)
  t.focused

proc indexInParent*(snap: A11ySnapshot, id: uint64): int =
  let i = snap.findNode(id)
  if i < 0: return -1
  let p = snap.findNode(snap.nodes[i].parentId)
  if p < 0: return -1
  snap.nodes[p].childIds.find(id)

proc nodeAtPoint*(snap: A11ySnapshot, parentId: uint64, x, y: float32,
                  screen = true): int =
  ## Topmost child of `parentId` (direct child) containing the point; -1.
  let p = snap.findNode(parentId)
  if p < 0: return -1
  result = -1
  for cid in snap.nodes[p].childIds:          # later children are on top
    let ci = snap.findNode(cid)
    if ci < 0: continue
    let r = if screen: snap.nodes[ci].bounds else: snap.nodes[ci].windowBounds
    if r.w > 0 and r.h > 0 and x >= r.x and y >= r.y and x < r.x + r.w and
       y < r.y + r.h:
      result = ci

# --------------------------------------------------------- platform mapping

func atspiObjectPath*(id: uint64): string =
  ## D-Bus object path of node `id`, built from the number only.
  if id == A11yRootId: AtspiRootPath
  elif id == A11yNoId: AtspiNullPath
  else: AtspiPathPrefix & "/" & $id

func parseAtspiObjectPath*(path: string, id: var uint64): bool =
  ## Inverse of `atspiObjectPath` (strict: decimal digits only, no overflow).
  if path == AtspiRootPath:
    id = A11yRootId
    return true
  const pre = AtspiPathPrefix & "/"
  if path.len <= pre.len or path.len > pre.len + 20 or
     path[0 ..< pre.len] != pre:
    return false
  var v = 0'u64
  for ch in path.toOpenArray(pre.len, path.high):
    if ch notin {'0'..'9'}: return false
    let d = uint64(ord(ch) - ord('0'))
    if v > (high(uint64) - d) div 10: return false
    v = v * 10 + d
  if v == A11yNoId or v == A11yRootId: return false   # root has its own name
  id = v
  true

func advertisedInterfaces*(node: A11yNode): seq[string] =
  ## The AT-SPI interfaces a node implements. Only what is really answered is
  ## advertised (no Text / EditableText / Value yet).
  result.add "org.a11y.atspi.Accessible"
  if node.role == arApplication: result.add "org.a11y.atspi.Application"
  if node.bounds.w > 0 and node.bounds.h > 0:
    result.add "org.a11y.atspi.Component"
  if node.activatable: result.add "org.a11y.atspi.Action"
