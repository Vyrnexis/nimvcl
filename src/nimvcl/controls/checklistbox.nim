## `CheckListBox`, `RadioGroup`, and `CheckGroup`: standard Delphi/Lazarus
## selection controls built on nimvcl's theme, focus, and layout primitives.

import std/math
import ./common, ./panel, ./checkbox, ./radiobutton, ./viewsupport

# --------------------------------------------------------------- CheckListBox

type
  CheckListBox* = ref object of Control
    fItems: seq[string]
    fChecked: seq[bool]
    fItemIndex: int
    fHotIndex: int
    fScrollY: float32
    fRowHeight: float32
    onChange*: NotifyEvent
    onCheckChange*: NotifyEvent

proc itemCount*(c: CheckListBox): int = c.fItems.len

func items*(c: CheckListBox): seq[string] = c.fItems

proc `items=`*(c: CheckListBox, v: seq[string]) =
  c.fItems = v
  c.fChecked.setLen(v.len)
  if c.fItemIndex >= v.len: c.fItemIndex = v.len - 1
  c.fScrollY = 0'f32
  c.invalidate()

proc add*(c: CheckListBox, text: string, checked = false) =
  c.fItems.add text
  c.fChecked.add checked
  c.invalidate()

proc clear*(c: CheckListBox) =
  c.fItems.setLen(0)
  c.fChecked.setLen(0)
  c.fItemIndex = -1
  c.fScrollY = 0'f32
  c.invalidate()

func itemIndex*(c: CheckListBox): int = c.fItemIndex

proc `itemIndex=`*(c: CheckListBox, idx: int) =
  let clamped = if c.fItems.len == 0: -1 else: clamp(idx, -1, c.fItems.len - 1)
  if clamped == c.fItemIndex: return
  c.fItemIndex = clamped
  c.invalidate()
  if c.onChange != nil: c.onChange(c)

func isChecked*(c: CheckListBox, idx: int): bool =
  idx >= 0 and idx < c.fChecked.len and c.fChecked[idx]

proc setChecked*(c: CheckListBox, idx: int, val: bool) =
  if idx < 0 or idx >= c.fChecked.len or c.fChecked[idx] == val: return
  c.fChecked[idx] = val
  c.invalidate()
  if c.onCheckChange != nil: c.onCheckChange(c)

proc toggle*(c: CheckListBox, idx: int) =
  if idx < 0 or idx >= c.fChecked.len: return
  c.setChecked(idx, not c.fChecked[idx])

proc checkAll*(c: CheckListBox, val = true) =
  var changed = false
  for i in 0 ..< c.fChecked.len:
    if c.fChecked[i] != val:
      c.fChecked[i] = val
      changed = true
  if changed:
    c.invalidate()
    if c.onCheckChange != nil: c.onCheckChange(c)

func checkedIndices*(c: CheckListBox): seq[int] =
  result = @[]
  for i, v in c.fChecked:
    if v: result.add i

func checkedItems*(c: CheckListBox): seq[string] =
  result = @[]
  for i, v in c.fChecked:
    if v and i < c.fItems.len: result.add c.fItems[i]

func checkedIndexLines*(c: CheckListBox): seq[string] =
  ## The indexes of the checked items as text (what a form file stores for
  ## `checkedIndexLines`).
  indexLines(c.checkedIndices)

proc `checkedIndexLines=`*(c: CheckListBox, v: seq[string]) =
  ## Checks exactly the items whose index is listed in `v`; set it after
  ## `items`. Invalid, duplicate, and out-of-range entries are ignored.
  let idx = parseIndexLines(v, c.fChecked.len)
  var changed = false
  for i in 0 ..< c.fChecked.len:
    let next = i in idx
    if c.fChecked[i] != next:
      c.fChecked[i] = next
      changed = true
  if changed:
    c.invalidate()
    if c.onCheckChange != nil: c.onCheckChange(c)

proc rowHeight(c: CheckListBox): float32 =
  if c.fRowHeight > 0'f32: c.fRowHeight else: 24'f32

proc maxScroll(c: CheckListBox): float32 =
  max(0'f32, float32(c.fItems.len) * c.rowHeight - max(0'f32, c.height - 4'f32))

method paint*(c: CheckListBox, canvas: Canvas) =
  let th = c.theme
  let r = c.clientRect
  canvas.fillRect(r, if c.ownColor: c.color else: th.surface)
  canvas.frameRect(r, if c.focused: th.focusRing else: th.border)
  let rh = c.rowHeight
  let inner = rectF(2, 2, max(0'f32, r.w - 4), max(0'f32, r.h - 4))
  canvas.pushClip(inner)
  defer: canvas.popClip()
  for i, label in c.fItems:
    let y = 2'f32 + float32(i) * rh - c.fScrollY
    if y + rh < 0'f32 or y > r.h: continue
    let rowRect = rectF(2, y, inner.w, rh)
    if i == c.fItemIndex:
      canvas.fillRect(rowRect, if c.focused: th.selection else: th.selectionInactive)
    elif i == c.fHotIndex:
      canvas.fillRect(rowRect, th.hover)
    let boxSize = 14'f32
    let bx = 8'f32
    let by = y + floor((rh - boxSize) / 2'f32)
    let boxRect = rectF(bx, by, boxSize, boxSize)
    let checked = c.isChecked(i)
    canvas.fillRoundRect(boxRect, 3'f32, if checked: th.accent else: th.surface)
    canvas.strokeRoundRect(boxRect, 3'f32, if checked: th.accent else: th.border)
    if checked:
      canvas.fillRect(rectF(bx + 3, by + 3, boxSize - 6, boxSize - 6), th.accentText)
    let tc = if not c.enabled: th.textDisabled
             elif i == c.fItemIndex and c.focused: th.selectionText
             else: th.text
    canvas.drawText(label, c.effectiveFont, bx + boxSize + 8'f32, y + 4'f32, tc)

method doMouseDown*(c: CheckListBox, b: MouseButton, sh: ShiftState, x, y: float32) =
  procCall doMouseDown(Control(c), b, sh, x, y)
  if b != mbLeft or not c.enabled: return
  c.setFocus()
  let idx = int(floor((y - 2'f32 + c.fScrollY) / c.rowHeight))
  if idx >= 0 and idx < c.fItems.len:
    c.itemIndex = idx
    c.toggle(idx)

method doMouseMove*(c: CheckListBox, sh: ShiftState, x, y: float32) =
  procCall doMouseMove(Control(c), sh, x, y)
  let idx = int(floor((y - 2'f32 + c.fScrollY) / c.rowHeight))
  let hot = if idx >= 0 and idx < c.fItems.len: idx else: -1
  if hot != c.fHotIndex:
    c.fHotIndex = hot
    c.invalidate()

method doMouseLeave*(c: CheckListBox) =
  procCall doMouseLeave(Control(c))
  if c.fHotIndex != -1:
    c.fHotIndex = -1
    c.invalidate()

method doMouseWheel*(c: CheckListBox, shift: ShiftState, dx, dy: float32,
                     handled: var bool) =
  procCall doMouseWheel(Control(c), shift, dx, dy, handled)
  if handled: return
  let next = clamp(c.fScrollY - dy * c.rowHeight * 2'f32, 0'f32, c.maxScroll)
  if next != c.fScrollY:
    c.fScrollY = next
    c.invalidate()
    handled = true

method doKeyDown*(c: CheckListBox, key: var Key, sh: ShiftState) =
  procCall doKeyDown(Control(c), key, sh)
  if key == Key(0) or c.fItems.len == 0: return
  case key
  of keyUp:
    c.itemIndex = if c.fItemIndex <= 0: 0 else: c.fItemIndex - 1
    key = Key(0)
  of keyDown:
    c.itemIndex = if c.fItemIndex < 0: 0 else: min(c.fItems.len - 1, c.fItemIndex + 1)
    key = Key(0)
  of keyHome:
    c.itemIndex = 0
    key = Key(0)
  of keyEnd:
    c.itemIndex = c.fItems.len - 1
    key = Key(0)
  of keySpace:
    if c.fItemIndex >= 0: c.toggle(c.fItemIndex)
    key = Key(0)
  else: discard

proc initCheckListBox*(c: CheckListBox, owner: Component = nil) =
  c.initControl(owner)
  c.fItemIndex = -1
  c.fHotIndex = -1
  c.tabStop = true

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
  rg.fItems = v
  if rg.fItemIndex >= v.len: rg.fItemIndex = v.len - 1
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
  if rg.onChange != nil: rg.onChange(rg)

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
  cg.fChecked.setLen(cg.fItems.len)
  for i, label in cg.fItems:
    let cb = newCheckBox(cg, label, checked = cg.fChecked[i])
    cg.bindCheckChange(cb, i)
    cg.fBoxes.add cb
  var ctrls: seq[Control] = @[]
  for b in cg.fBoxes: ctrls.add Control(b)
  layoutGroupGrid(cg, ctrls, cg.fColumns)

func items*(cg: CheckGroup): seq[string] = cg.fItems

proc `items=`*(cg: CheckGroup, v: seq[string]) =
  cg.fItems = v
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

func checkedIndices*(cg: CheckGroup): seq[int] =
  result = @[]
  for i, v in cg.fChecked:
    if v: result.add i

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
