## `CheckListBox`, `RadioGroup`, and `CheckGroup`: standard Delphi/Lazarus
## selection controls built on nimvcl's theme, focus, and layout primitives.

import std/[math, strutils, tables]
import ./common, ./panel, ./checkbox, ./radiobutton, ./listbox, ./indexset, ./viewsupport

# --------------------------------------------------------------- CheckListBox

type
  CheckListBox* = ref object of ListBox
    ## A `ListBox` with a check box per row. The checks stay with their items
    ## through `insert`, `delete` and `sorted`.
    onCheckChange*: NotifyEvent

const CheckLeft = 8'f32            # row edge to check box; box to text

func itemCount*(c: CheckListBox): int = c.count

func isChecked*(c: CheckListBox, idx: int): bool = idx in c.checks

proc checksChanged(c: CheckListBox) =
  c.invalidate()
  if c.onCheckChange != nil: c.onCheckChange(c)

proc setChecked*(c: CheckListBox, idx: int, val: bool) =
  if idx < 0 or idx >= c.count or c.isChecked(idx) == val: return
  c.checks.toggle(idx)
  c.checksChanged()

proc toggle*(c: CheckListBox, idx: int) = c.setChecked(idx, not c.isChecked(idx))

proc setChecks(c: CheckListBox, s: IndexSet) =
  if s == c.checks: return
  c.checks = s
  c.checksChanged()

proc checkAll*(c: CheckListBox, val = true) =
  var s = initIndexSet()
  if val and c.count > 0: s.inclRange(0, c.count - 1)
  c.setChecks(s)

func checkedIndices*(c: CheckListBox): seq[int] =
  result = @[]
  for i in c.checks: result.add i

proc carriedChecks(old: openArray[string], checked: IndexSet,
                   now: openArray[string]): IndexSet =
  ## The checks of `old` moved to the same texts in `now`; of equal texts, the
  ## first stays the first.
  result = initIndexSet()
  if checked.isEmpty: return
  var flags = initTable[string, seq[bool]]()
  for i, s in old: flags.mgetOrPut(s, @[]).add i in checked
  var used = initCountTable[string]()
  for i, s in now:
    let k = used.getOrDefault(s)
    used.inc s
    flags.withValue(s, f):
      if k < f[].len and f[][k]: result.incl i

proc items*(c: CheckListBox): seq[string] =
  result = newSeqOfCap[string](c.count)
  for s in ListBox(c).items: result.add s

proc `items=`*(c: CheckListBox, v: seq[string]) =
  ## Replaces the items. An item that was there before keeps its check; the
  ## selected row number stays (clamped).
  if c.isVirtual: return
  let checks = carriedChecks(c.items, c.checks, v)
  let idx = c.itemIndex
  let handler = c.onChange
  c.onChange = nil                      # the row number does not change
  try:
    ListBox(c).items = v
    if idx >= 0: ListBox(c).itemIndex = min(idx, c.count - 1)
  finally:
    c.onChange = handler
  c.checks = checks

proc add*(c: CheckListBox, text: string, checked = false) =
  if c.isVirtual: return
  if not checked:
    ListBox(c).add text
    return
  # a sorted list puts the row behind the last one that is not greater
  if c.sorted:
    var i = c.count
    while i > 0 and cmpIgnoreCase(c[i - 1], text) > 0: dec i
    ListBox(c).add text
    c.checks.incl i
  else:
    ListBox(c).add text
    c.checks.incl c.count - 1

proc `itemIndex=`*(c: CheckListBox, idx: int) =
  ## The selected row; a number past the end selects the last one.
  ListBox(c).itemIndex = min(idx, c.count - 1)

proc checkedItems*(c: CheckListBox): seq[string] =
  result = @[]
  for i in c.checks: result.add c[i]

func checkedIndexLines*(c: CheckListBox): seq[string] =
  ## The indexes of the checked items as text (what a form file stores for
  ## `checkedIndexLines`).
  indexLines(c.checkedIndices)

proc `checkedIndexLines=`*(c: CheckListBox, v: seq[string]) =
  ## Checks exactly the items whose index is listed in `v`; set it after
  ## `items`. Invalid, duplicate, and out-of-range entries are ignored.
  var s = initIndexSet()
  for i in parseIndexLines(v, c.count): s.incl i
  c.setChecks(s)

proc checkRect*(c: CheckListBox, idx: int): RectF =
  ## The check box of row `idx` in client coordinates, as currently scrolled.
  let row = c.itemRect(idx)
  rectF(row.x + CheckLeft, row.y + floor((row.h - CheckSize) / 2), CheckSize, CheckSize)

method textInset*(c: CheckListBox): float32 = CheckLeft + CheckSize + CheckLeft

method paintItem*(c: CheckListBox, canvas: Canvas, i: int, row: RectF, state: ItemStates) =
  canvas.drawCheckGlyph(c.checkRect(i), if c.isChecked(i): cbChecked else: cbUnchecked,
                        c.theme, isDisabled notin state)
  procCall paintItem(ListBox(c), canvas, i, row, state)

method doMouseDown*(c: CheckListBox, b: MouseButton, sh: ShiftState, x, y: float32) =
  let i = c.indexAt(pointF(x, y))       # the click may scroll the row
  # Ctrl and Shift+click on a text only extend a multiple selection
  let toggles = b == mbLeft and i >= 0 and c.isEnabled and
                (not c.multiSelect or sh * {ssCtrl, ssShift} == {} or
                 c.checkRect(i).contains(pointF(x, y)))
  if not toggles:
    procCall doMouseDown(ListBox(c), b, sh, x, y)
    return
  let text = c.itemText(i)
  let n = c.count
  var twin = false
  for k in 0 ..< n:
    if k != i and c.itemText(k) == text:
      twin = true
      break
  procCall doMouseDown(ListBox(c), b, sh, x, y)
  if not c.isEnabled: return
  if twin and c.count < n: return      # the one left may not be the one clicked
  # a handler may have moved the item (the focus moves along), deleted or renamed it
  let at = if i < c.count and c.itemText(i) == text: i else: c.itemIndex
  if at >= 0 and (c.itemText(at) == text or (at == i and c.count == n)): c.toggle(at)

method doKeyDown*(c: CheckListBox, key: var Key, sh: ShiftState) =
  if key == keySpace and sh * {ssCtrl, ssAlt} == {}:
    procCall doKeyDown(Control(c), key, sh)
    if key == Key(0) or not c.isEnabled: return
    key = Key(0)
    c.toggle(c.itemIndex)
  else:
    procCall doKeyDown(ListBox(c), key, sh)

proc initCheckListBox*(c: CheckListBox, owner: Component = nil) =
  c.initListBox(owner)

proc newCheckListBox*(parent: Container = nil, left = 0'f32, top = 0'f32,
                      width = 180'f32, height = 140'f32): CheckListBox {.discardable.} =
  new result
  result.initCheckListBox(parent)
  result.placeControl(parent, left, top, width, height)

# ---------------------------------------------------------------- RadioGroup

type
  RadioGroup* = ref object of GroupBox
    fItems: seq[string]
    fItemIndex: int
    fColumns: int
    fButtons: seq[RadioButton]
    fSyncing: bool
    onChange*: NotifyEvent

proc layoutGroupGrid(g: GroupBox, items: seq[Control], cols: int) =
  if items.len == 0: return
  let c = max(1, cols)
  let rows = (items.len + c - 1) div c
  let topOff = 22'f32
  let pad = 8'f32
  let availW = max(20'f32, g.width - pad * 2'f32)
  let availH = max(20'f32, g.height - topOff - pad)
  let colW = availW / float32(c)
  let rowH = max(22'f32, min(28'f32, availH / float32(max(1, rows))))
  for i, ctrl in items:
    let col = i mod c
    let row = i div c
    ctrl.setBounds(pad + float32(col) * colW, topOff + float32(row) * rowH,
                   max(16'f32, colW - 6'f32), rowH - 2'f32)

proc bindRadioChange(rg: RadioGroup, rb: RadioButton, idx: int) =
  rb.onChange = proc(s: Control) =
    if rg.fSyncing: return
    if RadioButton(s).checked and rg.fItemIndex != idx:
      rg.fItemIndex = idx
      rg.notifyValue()
      if rg.onChange != nil: rg.onChange(rg)

proc rebuildRadioButtons(rg: RadioGroup) =
  for b in rg.fButtons: b.free()
  rg.fButtons.setLen(0)
  for i, label in rg.fItems:
    let rb = newRadioButton(rg, label, checked = (i == rg.fItemIndex))
    rg.bindRadioChange(rb, i)
    rg.fButtons.add rb
  var ctrls: seq[Control] = @[]
  for b in rg.fButtons: ctrls.add Control(b)
  layoutGroupGrid(rg, ctrls, rg.fColumns)

func items*(rg: RadioGroup): seq[string] = rg.fItems

proc `items=`*(rg: RadioGroup, v: seq[string]) =
  ## Replaces the items. The row number of the choice stays; without such a row
  ## nothing is chosen, as in a `ComboBox`. No `onChange`.
  rg.fItems = v
  if rg.fItemIndex >= v.len: rg.fItemIndex = -1
  rg.rebuildRadioButtons()

func itemIndex*(rg: RadioGroup): int = rg.fItemIndex

proc `itemIndex=`*(rg: RadioGroup, idx: int) =
  let clamped = if rg.fItems.len == 0: -1 else: clamp(idx, -1, rg.fItems.len - 1)
  if clamped == rg.fItemIndex: return
  rg.fItemIndex = clamped
  rg.fSyncing = true
  for i, b in rg.fButtons:
    b.checked = (i == clamped)
  rg.fSyncing = false
  rg.notifyValue()
  if rg.onChange != nil: rg.onChange(rg)

method hasValue*(rg: RadioGroup): bool = true
method valueText*(rg: RadioGroup): string =
  if rg.fItemIndex in 0 ..< rg.fItems.len: rg.fItems[rg.fItemIndex] else: ""
method setValueText*(rg: RadioGroup, s: string): bool =
  let i = rg.fItems.find(s)
  result = i >= 0 or s.len == 0
  if result: rg.itemIndex = i

func columns*(rg: RadioGroup): int = rg.fColumns

proc `columns=`*(rg: RadioGroup, v: int) =
  let next = max(1, v)
  if next == rg.fColumns: return
  rg.fColumns = next
  var ctrls: seq[Control] = @[]
  for b in rg.fButtons: ctrls.add Control(b)
  layoutGroupGrid(rg, ctrls, rg.fColumns)

method arrangeChildren*(rg: RadioGroup, r: RectF): bool =
  var ctrls: seq[Control] = @[]
  for b in rg.fButtons: ctrls.add Control(b)
  layoutGroupGrid(rg, ctrls, rg.fColumns)
  true

proc initRadioGroup*(rg: RadioGroup, owner: Component = nil) =
  rg.initGroupBox(owner)
  rg.fItemIndex = -1
  rg.fColumns = 1

proc newRadioGroup*(parent: Container = nil, caption = "", left = 0'f32, top = 0'f32,
                    width = 180'f32, height = 120'f32): RadioGroup {.discardable.} =
  new result
  result.initRadioGroup(parent)
  result.caption = caption
  result.placeControl(parent, left, top, width, height)

# ---------------------------------------------------------------- CheckGroup

type
  CheckGroup* = ref object of GroupBox
    fItems: seq[string]
    fChecked: seq[bool]
    fColumns: int
    fBoxes: seq[CheckBox]
    fSyncing: bool
    onChange*: NotifyEvent

proc bindCheckChange(cg: CheckGroup, cb: CheckBox, idx: int) =
  cb.onChange = proc(s: Control) =
    if cg.fSyncing: return
    let v = CheckBox(s).checked
    if idx < cg.fChecked.len and cg.fChecked[idx] != v:
      cg.fChecked[idx] = v
      if cg.onChange != nil: cg.onChange(cg)

proc rebuildCheckBoxes(cg: CheckGroup) =
  for b in cg.fBoxes: b.free()
  cg.fBoxes.setLen(0)
  for i, label in cg.fItems:
    let cb = newCheckBox(cg, label, checked = cg.fChecked[i])
    cg.bindCheckChange(cb, i)
    cg.fBoxes.add cb
  var ctrls: seq[Control] = @[]
  for b in cg.fBoxes: ctrls.add Control(b)
  layoutGroupGrid(cg, ctrls, cg.fColumns)

func checkedIndices*(cg: CheckGroup): seq[int] =
  result = @[]
  for i, v in cg.fChecked:
    if v: result.add i

func items*(cg: CheckGroup): seq[string] = cg.fItems

proc `items=`*(cg: CheckGroup, v: seq[string]) =
  ## Replaces the items. An item that was there before keeps its check.
  var checks = initIndexSet()
  for i in cg.checkedIndices: checks.incl i
  checks = carriedChecks(cg.fItems, checks, v)
  cg.fItems = v
  cg.fChecked = newSeq[bool](v.len)
  for i in checks: cg.fChecked[i] = true
  cg.rebuildCheckBoxes()

func isChecked*(cg: CheckGroup, idx: int): bool =
  idx >= 0 and idx < cg.fChecked.len and cg.fChecked[idx]

proc setChecked*(cg: CheckGroup, idx: int, val: bool) =
  if idx < 0 or idx >= cg.fChecked.len or cg.fChecked[idx] == val: return
  cg.fChecked[idx] = val
  cg.fSyncing = true
  if idx < cg.fBoxes.len: cg.fBoxes[idx].checked = val
  cg.fSyncing = false
  if cg.onChange != nil: cg.onChange(cg)

func checkedIndexLines*(cg: CheckGroup): seq[string] =
  ## The indexes of the checked items as text (what a form file stores for
  ## `checkedIndexLines`).
  indexLines(cg.checkedIndices)

proc `checkedIndexLines=`*(cg: CheckGroup, v: seq[string]) =
  ## Checks exactly the items whose index is listed in `v`; set it after
  ## `items`. Invalid, duplicate, and out-of-range entries are ignored.
  let idx = parseIndexLines(v, cg.fChecked.len)
  var changed = false
  cg.fSyncing = true
  for i in 0 ..< cg.fChecked.len:
    let next = i in idx
    if cg.fChecked[i] != next:
      cg.fChecked[i] = next
      if i < cg.fBoxes.len: cg.fBoxes[i].checked = next
      changed = true
  cg.fSyncing = false
  if changed and cg.onChange != nil: cg.onChange(cg)

func columns*(cg: CheckGroup): int = cg.fColumns

proc `columns=`*(cg: CheckGroup, v: int) =
  let next = max(1, v)
  if next == cg.fColumns: return
  cg.fColumns = next
  var ctrls: seq[Control] = @[]
  for b in cg.fBoxes: ctrls.add Control(b)
  layoutGroupGrid(cg, ctrls, cg.fColumns)

method arrangeChildren*(cg: CheckGroup, r: RectF): bool =
  var ctrls: seq[Control] = @[]
  for b in cg.fBoxes: ctrls.add Control(b)
  layoutGroupGrid(cg, ctrls, cg.fColumns)
  true

proc initCheckGroup*(cg: CheckGroup, owner: Component = nil) =
  cg.initGroupBox(owner)
  cg.fColumns = 1

proc newCheckGroup*(parent: Container = nil, caption = "", left = 0'f32, top = 0'f32,
                    width = 180'f32, height = 120'f32): CheckGroup {.discardable.} =
  new result
  result.initCheckGroup(parent)
  result.caption = caption
  result.placeControl(parent, left, top, width, height)
