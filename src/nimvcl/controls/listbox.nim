## `ListBox` (VCL TListBox): a scrolling list of one-line items.
##
## Items
## -----
## `items` is a view onto the list: `lb.items.add "x"`, `insert`, `delete`,
## `clear`, `lb.items[i]`, `lb.items.len`, `for s in lb.items`, `lb.items = @[...]`;
## `lb.add`, `lb.insert`, `lb.delete`, `lb.clear`, `lb[i]`, `lb.count` are
## shortcuts. `sorted` keeps the list ordered (case-insensitive; `add` and
## `insert` then place the item by value, `insert`'s index is ignored).
##
## Virtual mode: assign `onData(sender, index): string` and set `count`. Items
## are then never stored; the text of an item is fetched only when it is painted
## or searched, so only the visible rows are touched (1,000,000 rows are fine).
## `add`/`insert`/`delete`/`clear`/`items` and `sorted` do nothing in virtual mode
## (`count` may be set before or after `onData`);
## selection works as usual (selected rows are kept as runs, so selecting a huge range is cheap).
## Pixel positions are float32: beyond ~700,000 rows the scroll position is
## quantised to 2 px, which is invisible for row navigation.
##
## Selection
## ---------
## `itemIndex` is the focused row (-1 = none). Single mode (default): the focused
## row is the selection. `multiSelect`: with `extendedSelect` (default) a click
## selects one row, Ctrl+click toggles, Shift+click (and Shift+Up/Down/PgUp/
## PgDn/Home/End) selects the range from the anchor, Ctrl+arrows move the focus
## only, Space toggles the focused row, Ctrl+A selects all; without
## `extendedSelect` a click or Space toggles and arrows only move the focus.
## `selected(i)`, `setSelected`, `selCount`, `selectedIndices`, `selectAll`,
## `clearSelection`. Dragging with the left button selects like arrows do.
## Assigning `itemIndex` selects exactly that row (dropping any other
## selection) and scrolls it into view. `setSelection(indices, focus = -1)`
## replaces the whole selection in one step with one `onChange`.
## Deleting the focused row sets `itemIndex` to -1. Turning `multiSelect` off
## keeps only the focused row selected (the first selected one if none is focused).
## `onChange` fires when `itemIndex` or the selection changes (user or code);
## `onSelect` only when the USER changed it (click, drag, keys, type-ahead),
## after `onChange`. `items=` keeps the scroll position (clamped).
## `onClick`, `onDblClick` are the usual mouse events.
##
## Data
## ----
## An item can carry a value (`addItem("Ada", value = "17")`, `itemValues`,
## `selectedValue`), such as a database key, and an object (`itemData`,
## `setItemData`). Both move with their item; `items=` drops them. The items
## of a virtual list have none.
##
## Display
## -------
## `itemHeight` 0 = automatic (font line height + 8). Variable row heights are
## supported via `onMeasureItem(sender, index, height: var float32)`; heights
## are asked once per row and cached in a prefix sum (`remeasureItems()` asks
## again). Without `onMeasureItem` all rows share one height with zero overhead.
## Scrolling is smooth (pixels); `topIndex` is the first (possibly partial) row. The vertical
## bar is automatic; `horizontalExtent` (pixels, 0 = none) is the content width
## for a horizontal bar. `style = lbOwnerDraw` calls
## `onDrawItem(sender, canvas, index, rect, state)` per visible row after the
## row background (selection / hover) is drawn; `rect` is in the list's client
## coordinates; `lb.itemTextColor(state)` and `lb.drawItemText` help with
## text. Selection uses `selection` when focused and `selectionInactive`
## otherwise; the hovered row is highlighted; disabled lists use disabled text.
##
## Keys: Up/Down/Home/End/PgUp/PgDn (PgDn moves to the last fully visible row,
## and when already there by a page minus one row), type-ahead (typed letters
## jump to the next item starting with the typed prefix, reset after
## `typeAheadTimeout` ms, 1000 by default).

import std/[algorithm, strutils]
import ../core/dragdrop
import ../graphics/context
import ./common, ./scrolling, ./indexset, ./rowview, ./hint, ./itemdata
export scrolling, rowview.nowMs, rowview.prefixIC, rowview.typeAheadChar

type
  ListBoxStyle* = enum lbStandard, lbOwnerDraw

  ItemState* = enum isSelected, isFocused, isHot, isDisabled
  ItemStates* = set[ItemState]

  DrawItemEvent* = proc(sender: Control, canvas: Canvas, index: int,
                        rect: RectF, state: ItemStates)
  MeasureItemEvent* = proc(sender: Control, index: int, height: var float32)
  DataEvent* = proc(sender: Control, index: int): string

  ListBox* = ref object of ScrollingControl
    fBorder: BorderStyle
    fItems: seq[string]
    fData: ItemDataList
    fCount: int                  # virtual item count
    fSel: IndexSet
    checks*: IndexSet            ## for `CheckListBox`: the ticked rows; they stay with their items
    fIndex, fAnchor, fHot, fDropTarget, fDeferSelectIdx: int
    fVer: int                    # bumped on every selection/focus change
    fMulti, fExtended, fSorted, fDragging, fMouseIn, fShowFocusRect: bool
    fStyle: ListBoxStyle
    fItemHeight, fExtent, fLastIh: float32
    fUpdating: int                   ## beginUpdate nesting
    fUpdDirty: bool
    fMouseY: float32
    fShowClippedHints: bool
    fType: TypeAhead
    fDragScroll: DragScroll
    onChange*: NotifyEvent
    onSelect*: NotifyEvent         ## the user changed the selection (after onChange)
    fOnData: DataEvent
    fOnMeasureItem: MeasureItemEvent
    fHeights: seq[float32]         ## cached row heights (-1 = unmeasured)
    fOffsets: seq[float64]         ## prefix sums (len = count + 1)
    fDirtyFrom: int                ## smallest dirty height/offset index (high(int) = clean)
    fMeasuring: bool
    fMeasureVer: int
    fLastScale: float32
    fLastFont: FontSpec
    fLastCanMeasure: bool
    onDrawItem*: DrawItemEvent

  ItemList* = object
    ## `lb.items`: add/insert/delete/clear/[]/len on a ListBox's strings.
    lb: ListBox

const
  ItemPadding = 8'f32
  DragScrollMs = 45

# ----------------------------------------------------------------- basics

func onData*(lb: ListBox): DataEvent = lb.fOnData
func isVirtual*(lb: ListBox): bool = lb.fOnData != nil
func onMeasureItem*(lb: ListBox): MeasureItemEvent = lb.fOnMeasureItem
func hasVarHeights(lb: ListBox): bool = lb.fOnMeasureItem != nil

func count*(lb: ListBox): int =
  if lb.fOnData != nil: lb.fCount else: lb.fItems.len

func itemIndex*(lb: ListBox): int = lb.fIndex
func multiSelect*(lb: ListBox): bool = lb.fMulti
func extendedSelect*(lb: ListBox): bool = lb.fExtended
func sorted*(lb: ListBox): bool = lb.fSorted
func style*(lb: ListBox): ListBoxStyle = lb.fStyle
func horizontalExtent*(lb: ListBox): float32 = lb.fExtent
func dropTarget*(lb: ListBox): int = lb.fDropTarget
  ## Row under the mouse while a drag is accepted (-1 when none).
func showClippedHints*(lb: ListBox): bool = lb.fShowClippedHints
  ## Whether clipped item text is exposed in a tooltip on hover and keyboard focus.
func showFocusRect*(lb: ListBox): bool = lb.fShowFocusRect
  ## Whether a focused list draws the accent focus ring (default true). Lists
  ## embedded in other controls (a combo's drop-down) turn it off.
proc `showFocusRect=`*(lb: ListBox, v: bool) =
  if v != lb.fShowFocusRect:
    lb.fShowFocusRect = v
    lb.invalidate()

proc itemText*(lb: ListBox, i: int): string =
  ## Text of item `i` ("" when out of range).
  if i < 0 or i >= lb.count: return ""
  if lb.fOnData != nil: lb.fOnData(lb, i) else: lb.fItems[i]

method textInset*(lb: ListBox): float32 {.base.} = ItemPadding
  ## Distance from the left edge of a row to its text.

proc itemHeight*(lb: ListBox): float32 =
  ## Row height in logical pixels (the automatic one when not set).
  if lb.fItemHeight > 0: return lb.fItemHeight
  if lb.canMeasure:
    max(ceil(lb.renderCtx.fontMetrics(lb.font).lineHeight) + 8, 16)
  else: 22

method scrollLineSize*(lb: ListBox): SizeF = sizeF(24, lb.itemHeight)

proc markDirty(lb: ListBox, i: int) =
  if i < lb.fDirtyFrom: lb.fDirtyFrom = max(i, 0)

proc cancelGestures(lb: ListBox)

proc ensureHeights(lb: ListBox) =
  if lb.fOnMeasureItem == nil or lb.fMeasuring: return
  let n = lb.count
  if lb.fHeights.len != n:
    let oldLen = lb.fHeights.len
    lb.fHeights.setLen(n)
    for i in oldLen ..< n: lb.fHeights[i] = -1'f32
    lb.markDirty(min(oldLen, n))
  if lb.fDirtyFrom >= n and lb.fOffsets.len == n + 1: return
  let start = min(max(lb.fDirtyFrom, 0), n)
  let defH = lb.itemHeight
  lb.fOffsets.setLen(n + 1)
  if start == 0: lb.fOffsets[0] = 0.0
  lb.fMeasuring = true
  let ver = lb.fMeasureVer
  var mutated = false
  try:
    for i in start ..< n:
      if lb.fHeights[i] < 0'f32:
        var h = defH
        lb.fOnMeasureItem(lb, i, h)
        if lb.fMeasureVer != ver or lb.fOnMeasureItem == nil or
           lb.count != n or i >= lb.fHeights.len:
          mutated = true
          break
        lb.fHeights[i] = max(h, 1'f32)
      lb.fOffsets[i + 1] = lb.fOffsets[i] + float64(lb.fHeights[i])
  finally:
    lb.fMeasuring = false
  if mutated:
    # List changed inside onMeasureItem: mark stale so the next refresh remeasures.
    lb.markDirty(0)
  else:
    lb.fDirtyFrom = high(int)

proc rowAtY(lb: ListBox, y: float64): int =
  ## Largest row index in 0 ..< count whose top offset is <= y (O(log n)).
  let n = lb.count
  if n == 0 or lb.fOffsets.len != n + 1: return -1
  if y < 0.0: return 0
  if y >= lb.fOffsets[n]: return n
  var lo = 0
  var hi = n - 1
  while lo < hi:
    let mid = (lo + hi + 1) div 2
    if lb.fOffsets[mid] <= y: lo = mid
    else: hi = mid - 1
  lo

proc invalidateAllHeights(lb: ListBox) =
  let n = lb.count
  lb.fHeights.setLen(n)
  for i in 0 ..< n: lb.fHeights[i] = -1'f32
  lb.fDirtyFrom = 0
  inc lb.fMeasureVer

proc refresh(lb: ListBox) =
  if lb.fMeasuring: return
  if lb.fUpdating > 0:                   # one refresh at endUpdate
    lb.fUpdDirty = true
    return
  let ih = lb.itemHeight
  let cm = lb.canMeasure
  let sc = if cm: lb.renderCtx.scale else: 0'f32
  let fnt = lb.font
  let csW = float64(lb.fExtent)
  if lb.hasVarHeights:
    if lb.fLastIh > 0 and (ih != lb.fLastIh or cm != lb.fLastCanMeasure or
                           sc != lb.fLastScale or fnt != lb.fLastFont):
      lb.invalidateAllHeights()
    lb.fLastIh = ih
    lb.fLastCanMeasure = cm
    lb.fLastScale = sc
    lb.fLastFont = fnt
    lb.ensureHeights()
    let csH = if lb.fOffsets.len == lb.count + 1: lb.fOffsets[lb.count] else: 0.0
    lb.setContentSize(csW, csH)
    lb.invalidate()
    return
  let csH = float64(lb.count) * float64(ih)   # float64: exact for millions of rows
  lb.fLastCanMeasure = cm
  lb.fLastScale = sc
  lb.fLastFont = fnt
  if lb.fLastIh > 0 and ih != lb.fLastIh:
    # row height changed (font, first measurement): keep the same rows in view
    let old = lb.fLastIh
    let y = lb.scrollPosY / float64(old) * float64(ih)
    lb.fLastIh = ih
    if ih < old: lb.scrollTo(lb.scrollPosX, y)
    lb.setContentSize(csW, csH)
    if ih >= old: lb.scrollTo(lb.scrollPosX, y)
  else:
    lb.fLastIh = ih
    lb.setContentSize(csW, csH)
  lb.invalidate()

proc remeasureItems*(lb: ListBox) =
  ## Discards cached row heights and asks `onMeasureItem` again for every row.
  lb.dismissHint()
  if lb.fOnMeasureItem == nil: return
  lb.invalidateAllHeights()
  lb.refresh()
  lb.scrollBy(0, 0)

proc `onMeasureItem=`*(lb: ListBox, v: MeasureItemEvent) =
  lb.fOnMeasureItem = v
  inc lb.fMeasureVer
  lb.dismissHint()
  if v == nil:
    lb.fHeights.setLen(0)
    lb.fOffsets.setLen(0)
    lb.fDirtyFrom = high(int)
    lb.refresh()
    lb.scrollBy(0, 0)
  else:
    lb.remeasureItems()

proc beginUpdate*(lb: ListBox) =
  ## Defers the relayout and repaint of item changes until the matching
  ## `endUpdate` (nestable).
  inc lb.fUpdating

proc endUpdate*(lb: ListBox) =
  ## Ends a `beginUpdate`; the outermost call refreshes once.
  if lb.fUpdating == 0: return
  dec lb.fUpdating
  if lb.fUpdating == 0 and lb.fUpdDirty:
    lb.fUpdDirty = false
    lb.refresh()
    lb.scrollBy(0, 0)

method beforeLayout*(lb: ListBox) =
  lb.refresh()
  procCall beforeLayout(ScrollingControl(lb))

proc itemRect*(lb: ListBox, i: int): RectF
proc indexAt*(lb: ListBox, p: PointF): int

proc `showClippedHints=`*(lb: ListBox, v: bool) =
  lb.fShowClippedHints = v
  if not v: lb.dismissHint()

proc isTextClipped(lb: ListBox, text: string, startX, availRight: float32): bool =
  if text.len == 0: return false
  if '\n' in text: return true
  let vp = lb.viewport
  if startX < vp.x: return true
  let availW = max(availRight - startX, 0'f32)
  if availW <= 0: return true
  if lb.canMeasure:
    let ctx = lb.renderCtx
    ctx.measureDevice(text, lb.font).w > availW * ctx.scale + 0.5'f32
  else:
    lb.textWidth(text, lb.font) > availW

proc itemHint*(lb: ListBox, i: int): string =
  ## Full text for item `i` when clipped and eligible for a tooltip ("" otherwise).
  ## Owner-drawn lists are skipped so custom-masked text is never exposed.
  result = ""
  if not lb.fShowClippedHints or i < 0 or i >= lb.count: return
  if lb.fStyle == lbOwnerDraw and lb.onDrawItem != nil: return
  let text = lb.itemText(i)
  if text.len == 0: return
  let vp = lb.viewport
  let row = lb.itemRect(i)
  let startX = row.x + lb.textInset
  let availRight = min(row.right - ItemPadding, vp.right)
  if lb.isTextClipped(text, startX, availRight):
    result = text

method hasKeyboardHint*(lb: ListBox): bool = lb.fShowClippedHints

method clippedHint*(lb: ListBox, local: PointF, keyboard: bool): tuple[text: string, anchor: RectF] =
  if not lb.fShowClippedHints or lb.fDragging: return
  let row = if keyboard: lb.fIndex else: lb.indexAt(local)
  if row notin 0 ..< lb.count: return
  result.anchor = lb.itemRect(row).intersect(lb.viewport)
  if not result.anchor.isEmpty: result.text = lb.itemHint(row)

proc `itemHeight=`*(lb: ListBox, v: float32) =
  lb.dismissHint()
  lb.fItemHeight = max(v, 0)
  lb.refresh()

proc `horizontalExtent=`*(lb: ListBox, v: float32) =
  lb.dismissHint()
  lb.fExtent = max(v, 0)
  lb.refresh()

proc notify(lb: ListBox, ver: int) =
  ## Fires `onChange` once when the selection state changed since `ver`.
  if lb.fVer != ver:
    lb.invalidate()
    lb.notifyValue()
    if lb.onChange != nil: lb.onChange(lb)

proc touch(lb: ListBox) = inc lb.fVer

proc notifyUser(lb: ListBox, ver: int) =
  ## `notify` for a change made by the user: `onSelect` follows `onChange`.
  let changed = lb.fVer != ver
  lb.notify(ver)
  if changed and lb.onSelect != nil: lb.onSelect(lb)

proc selectOnly(lb: ListBox, i: int) =
  if lb.fSel.selectOnly(i): lb.touch()

proc selectRange(lb: ListBox, a, b: int) =
  if lb.fSel.selectRange(a, b): lb.touch()

proc setFocusRow(lb: ListBox, i: int) =
  if i != lb.fIndex:
    lb.fIndex = i
    lb.touch()

# ------------------------------------------------------------------ geometry

func rowTop(lb: ListBox, i: int, ih: float32): float32 =
  ## Client y of row `i`.
  lb.viewport.y + float32(float64(i) * float64(ih) - lb.scrollPosY)

proc itemRect*(lb: ListBox, i: int): RectF =
  ## Row `i` in client coordinates, as currently scrolled.
  let vp = lb.viewport
  if lb.hasVarHeights:
    lb.ensureHeights()
    if i < 0 or i >= lb.count or lb.fOffsets.len != lb.count + 1 or i >= lb.fHeights.len:
      return rectF(vp.x - lb.scrollPos.x, vp.y, max(vp.w, lb.contentSize.w), 0)
    let y = vp.y + float32(lb.fOffsets[i] - lb.scrollPosY)
    return rectF(vp.x - lb.scrollPos.x, y, max(vp.w, lb.contentSize.w), lb.fHeights[i])
  let ih = lb.itemHeight
  rectF(vp.x - lb.scrollPos.x, lb.rowTop(i, ih), max(vp.w, lb.contentSize.w), ih)

proc indexAt*(lb: ListBox, p: PointF): int =
  ## Row under `p` (client coordinates); -1 outside the rows.
  let vp = lb.viewport
  if not vp.contains(p): return -1
  if lb.hasVarHeights:
    lb.ensureHeights()
    let i = lb.rowAtY(float64(p.y - vp.y) + lb.scrollPosY)
    return if i < 0 or i >= lb.count: -1 else: i
  let ih = float64(lb.itemHeight)
  let i = int(floor((float64(p.y - vp.y) + lb.scrollPosY) / ih))
  if i < 0 or i >= lb.count: -1 else: i

proc topIndex*(lb: ListBox): int =
  ## First (possibly partially) visible row.
  if lb.hasVarHeights:
    lb.ensureHeights()
    let n = lb.count
    if n == 0 or lb.fOffsets.len != n + 1: return 0
    return min(max(lb.rowAtY(lb.scrollPosY), 0), n - 1)
  int(floor(lb.scrollPosY / float64(lb.itemHeight)))
proc `topIndex=`*(lb: ListBox, v: int) =
  if lb.hasVarHeights:
    lb.ensureHeights()
    let n = lb.count
    if n == 0 or lb.fOffsets.len != n + 1: lb.scrollTo(lb.scrollPosX, 0)
    else: lb.scrollTo(lb.scrollPosX, lb.fOffsets[min(max(v, 0), n - 1)])
    return
  lb.scrollTo(lb.scrollPosX, float64(max(v, 0)) * float64(lb.itemHeight))

proc firstFullRow(lb: ListBox): int =
  if lb.hasVarHeights:
    lb.ensureHeights()
    let n = lb.count
    if n == 0 or lb.fOffsets.len != n + 1: return 0
    let top = min(max(lb.rowAtY(lb.scrollPosY), 0), n - 1)
    if lb.fOffsets[top] < lb.scrollPosY - 0.5 and top + 1 < n: return top + 1
    return top
  firstFullRowAt(lb.scrollPosY, lb.itemHeight)
proc lastFullRow(lb: ListBox): int =
  if lb.hasVarHeights:
    lb.ensureHeights()
    let n = lb.count
    if n == 0 or lb.fOffsets.len != n + 1: return -1
    let first = lb.firstFullRow
    let botY = lb.scrollPosY + float64(lb.viewport.h)
    var last = lb.rowAtY(max(botY - 0.5, 0.0))
    if last >= n: last = n - 1
    if last >= 0 and lb.fOffsets[last + 1] > botY + 0.5 and last > first: dec last
    return max(last, first)
  lastFullRowAt(lb.scrollPosY, lb.viewport.h, lb.itemHeight, lb.count)

proc makeVisible*(lb: ListBox, i: int) =
  ## Scrolls vertically the minimum distance that shows row `i` completely.
  if i < 0 or i >= lb.count: return
  if lb.hasVarHeights:
    lb.ensureHeights()
    if lb.fOffsets.len != lb.count + 1 or i >= lb.fHeights.len: return
    lb.scrollIntoView(lb.scrollPosX, lb.fOffsets[i], 1, float64(lb.fHeights[i]))
    return
  let ih = lb.itemHeight
  lb.scrollIntoView(lb.scrollPosX, float64(i) * float64(ih), 1, float64(ih))

proc updateHot(lb: ListBox) =
  let h = if lb.fMouseIn and lb.isEnabled:
            lb.indexAt(pointF(lb.viewport.x + 1, lb.fMouseY))
          else: -1
  if h != lb.fHot:
    lb.fHot = h
    lb.invalidate()

method contentScrolled*(lb: ListBox) =
  lb.dismissHint()
  procCall contentScrolled(ScrollingControl(lb))
  lb.updateHot()

method doResize*(lb: ListBox) =
  lb.dismissHint()
  procCall doResize(ScrollingControl(lb))

# --------------------------------------------------------------- selection

func selected*(lb: ListBox, i: int): bool = i in lb.fSel
func selCount*(lb: ListBox): int = lb.fSel.len

proc selectedIndices*(lb: ListBox): seq[int] =
  result = @[]
  for i in lb.fSel: result.add i

proc `itemIndex=`*(lb: ListBox, i: int) =
  let v = lb.fVer
  let n = if i < 0 or i >= lb.count: -1 else: i
  lb.selectOnly(n)
  lb.setFocusRow(n)
  lb.fAnchor = n
  lb.makeVisible(n)
  lb.notify(v)

proc setSelection*(lb: ListBox, indices: openArray[int], focus = -1) =
  ## Replaces the selection with `indices` (out-of-range entries are ignored)
  ## in one step and one `onChange`. `focus` becomes the focused item and
  ## anchor (-1: the first index given, or none); it is scrolled into view when
  ## given. Single mode keeps only the first index.
  let v = lb.fVer
  var s = initIndexSet()
  var first = -1
  for i in indices:
    if i >= 0 and i < lb.count:
      if first < 0: first = i
      if not lb.fMulti and s.len == 1: break
      s.incl i
  if s != lb.fSel:
    lb.fSel = s
    lb.touch()
  var f = focus
  if f < 0 or f >= lb.count: f = first
  lb.setFocusRow(f)
  lb.fAnchor = f
  if f >= 0 and focus >= 0: lb.makeVisible(f)
  lb.notify(v)

proc setSelected*(lb: ListBox, i: int, v: bool) =
  ## Single mode: selecting moves `itemIndex`; clearing clears it.
  if i < 0 or i >= lb.count: return
  let ver = lb.fVer
  if not lb.fMulti:
    if v: lb.itemIndex = i
    elif i == lb.fIndex: lb.itemIndex = -1
    return
  if v == (i in lb.fSel): return
  if v: lb.fSel.incl i else: lb.fSel.excl i
  lb.touch()
  lb.notify(ver)

proc clearSelection*(lb: ListBox) =
  if lb.fSel.len == 0: return
  let v = lb.fVer
  lb.fSel.clear()
  lb.touch()
  lb.notify(v)

proc selectAll*(lb: ListBox) =
  ## Multi-select only.
  if not lb.fMulti or lb.count == 0: return
  let v = lb.fVer
  lb.selectRange(0, lb.count - 1)
  lb.notify(v)

proc `multiSelect=`*(lb: ListBox, v: bool) =
  if v == lb.fMulti: return
  let ver = lb.fVer
  lb.fMulti = v
  if not v:
    # single mode: the focused row is the selection (else the first selected)
    if lb.fIndex < 0 and lb.fSel.len > 0:
      lb.setFocusRow(lb.selectedIndices[0])
      lb.fAnchor = lb.fIndex
    if lb.fIndex >= 0: lb.selectOnly(lb.fIndex) else: lb.selectOnly(-1)
  lb.invalidate()
  lb.notify(ver)

proc `extendedSelect=`*(lb: ListBox, v: bool) = lb.fExtended = v

proc `style=`*(lb: ListBox, v: ListBoxStyle) =
  lb.dismissHint()
  lb.fStyle = v
  lb.invalidate()

# ------------------------------------------------------------------- items

proc shiftIndices(lb: ListBox, at, delta: int) =
  ## Indices >= `at` move by `delta` (selection, focus, anchor).
  lb.fSel.shift(at, delta)
  lb.checks.shift(at, delta)
  if lb.fIndex >= at: lb.fIndex += delta
  if lb.fAnchor >= at: lb.fAnchor += delta
  if lb.fDeferSelectIdx >= at: lb.fDeferSelectIdx += delta
  if lb.fHot >= at: lb.fHot = -1
  lb.fDropTarget = -1

proc upperBound(lb: ListBox, s: string): int =
  var lo = 0
  var hi = lb.fItems.len
  while lo < hi:
    let mid = (lo + hi) div 2
    if cmpIgnoreCase(lb.fItems[mid], s) <= 0: lo = mid + 1 else: hi = mid
  lo

proc insert*(lb: ListBox, index: int, s: string) =
  ## Inserts at `index` (clamped); on a `sorted` list the index is ignored.
  if lb.isVirtual: return
  lb.dismissHint()
  let i = if lb.fSorted: lb.upperBound(s)
          else: min(max(index, 0), lb.fItems.len)
  lb.shiftIndices(i, 1)
  lb.fItems.insert(s, i)
  lb.fData.insert(i)
  inc lb.fMeasureVer
  if lb.hasVarHeights:
    if lb.fHeights.len == lb.fItems.len - 1: lb.fHeights.insert(-1'f32, i)
    lb.markDirty(i)
  lb.refresh()
  lb.updateHot()                         # the row under a still pointer changed

proc add*(lb: ListBox, s: string) =
  if lb.isVirtual: return
  if lb.fSorted: lb.insert(0, s)
  else:
    lb.fItems.add s
    inc lb.fMeasureVer
    if lb.hasVarHeights:
      let n = lb.fItems.len
      if lb.fHeights.len == n - 1: lb.fHeights.add -1'f32
      lb.markDirty(n - 1)
    lb.refresh()

proc delete*(lb: ListBox, i: int) =
  if lb.isVirtual or i < 0 or i >= lb.fItems.len: return
  lb.dismissHint()
  let v = lb.fVer
  let wasSel = i in lb.fSel
  let wasFocus = lb.fIndex == i
  lb.fSel.excl i
  lb.checks.excl i
  if wasFocus: lb.fIndex = -1
  if lb.fAnchor == i: lb.fAnchor = -1
  if lb.fDeferSelectIdx == i: lb.fDeferSelectIdx = -1
  lb.shiftIndices(i + 1, -1)
  lb.fItems.delete(i)
  lb.fData.delete(i)
  inc lb.fMeasureVer
  if lb.hasVarHeights:
    if i < lb.fHeights.len: lb.fHeights.delete(i)
    lb.markDirty(i)
  if wasSel or wasFocus: lb.touch()
  lb.refresh()
  lb.scrollBy(0, 0)         # re-clamp
  lb.updateHot()
  lb.notify(v)

proc clear*(lb: ListBox) =
  ## Removes all items. Does nothing in virtual mode (the count belongs to
  ## the data source: set `count`).
  if lb.isVirtual: return
  lb.dismissHint()
  lb.cancelGestures()
  let v = lb.fVer
  let had = lb.fSel.len > 0 or lb.fIndex >= 0
  lb.fItems.setLen(0)
  lb.fData.clear()
  lb.fHeights.setLen(0)
  lb.fOffsets.setLen(0)
  lb.fDirtyFrom = 0
  inc lb.fMeasureVer
  lb.fSel.clear()
  lb.checks.clear()
  lb.fIndex = -1
  lb.fAnchor = -1
  lb.fHot = -1
  lb.fDropTarget = -1
  if had: lb.touch()
  lb.refresh()
  lb.scrollTo(0, 0)
  lb.notify(v)

proc clampToCount(lb: ListBox) =
  ## Drops selection / focus / anchor beyond the item count.
  lb.dismissHint()
  let v = lb.fVer
  var changed = false
  if lb.fSel.truncate(lb.count): changed = true
  lb.checks.truncate(lb.count)
  if lb.fIndex >= lb.count:
    lb.fIndex = -1
    changed = true
  if lb.fAnchor >= lb.count: lb.fAnchor = -1
  if lb.fDeferSelectIdx >= lb.count: lb.fDeferSelectIdx = -1
  if lb.fHot >= lb.count: lb.fHot = -1
  if changed: lb.touch()
  lb.refresh()
  lb.scrollBy(0, 0)
  lb.notify(v)

proc `count=`*(lb: ListBox, n: int) =
  ## Virtual mode: the number of items. May be set before or after `onData`.
  lb.fCount = max(n, 0)
  inc lb.fMeasureVer
  if lb.fOnData != nil: lb.clampToCount()

func virtualCount*(lb: ListBox): int = lb.fCount
  ## The `count` set for virtual mode, also while `onData` is not assigned yet
  ## (what a form file stores and the inspector shows).

proc `onData=`*(lb: ListBox, v: DataEvent) =
  ## Switches to virtual mode (non-nil; `count` is the item count) or back to
  ## the stored items (nil).
  lb.fOnData = v
  inc lb.fMeasureVer
  if lb.hasVarHeights: lb.invalidateAllHeights()
  lb.clampToCount()

proc resort(lb: ListBox) =
  ## Stable sort, keeping selection / focus / anchor attached to their items.
  lb.dismissHint()
  var order = newSeq[int](lb.fItems.len)
  for i in 0 ..< order.len: order[i] = i
  let items = lb.fItems
  order.sort(proc(a, b: int): int =
    result = cmpIgnoreCase(items[a], items[b])
    if result == 0: result = cmp(a, b))
  var pos = newSeq[int](order.len)            # old index -> new index
  let oldHeights = lb.fHeights
  for n, o in order:
    pos[o] = n
    lb.fItems[n] = items[o]
  lb.fData.reorder(order)
  inc lb.fMeasureVer
  if lb.hasVarHeights and oldHeights.len == order.len:
    for n, o in order: lb.fHeights[n] = oldHeights[o]
    lb.fDirtyFrom = 0
    lb.refresh()
  lb.fSel = lb.fSel.remapped(pos)
  lb.checks = lb.checks.remapped(pos)
  if lb.fIndex >= 0: lb.fIndex = pos[lb.fIndex]
  if lb.fAnchor >= 0: lb.fAnchor = pos[lb.fAnchor]
  if lb.fDeferSelectIdx >= 0: lb.fDeferSelectIdx = pos[lb.fDeferSelectIdx]
  lb.invalidate()

proc `sorted=`*(lb: ListBox, v: bool) =
  if v == lb.fSorted: return
  lb.fSorted = v
  if v and not lb.isVirtual and lb.fItems.len > 0: lb.resort()

func items*(lb: ListBox): ItemList = ItemList(lb: lb)
proc len*(l: ItemList): int = l.lb.count
proc count*(l: ItemList): int = l.lb.count
proc add*(l: ItemList, s: string) = l.lb.add s
proc insert*(l: ItemList, i: int, s: string) = l.lb.insert(i, s)
proc delete*(l: ItemList, i: int) = l.lb.delete i
proc clear*(l: ItemList) = l.lb.clear()
proc `[]`*(l: ItemList, i: int): string = l.lb.itemText(i)
proc `[]=`*(l: ItemList, i: int, s: string) =
  ## Replaces item `i` (a sorted list re-sorts).
  if l.lb.isVirtual or i < 0 or i >= l.lb.fItems.len: return
  l.lb.dismissHint()
  l.lb.fItems[i] = s
  if l.lb.hasVarHeights and i < l.lb.fHeights.len:
    l.lb.fHeights[i] = -1'f32
    l.lb.markDirty(i)
    inc l.lb.fMeasureVer
    l.lb.refresh()
  else:
    l.lb.invalidate()
  if l.lb.fSorted: l.lb.resort()
proc indexOf*(l: ItemList, s: string): int =
  for i in 0 ..< l.lb.count:
    if l.lb.itemText(i) == s: return i
  -1
iterator items*(l: ItemList): string =
  for i in 0 ..< l.lb.count: yield l.lb.itemText(i)

proc `items=`*(lb: ListBox, v: openArray[string]) =
  ## Replaces all items (does nothing in virtual mode).
  if lb.isVirtual: return
  let (sx, sy) = (lb.scrollPosX, lb.scrollPosY)
  lb.clear()
  if lb.fSorted:
    for s in v: lb.add s
  else:
    for s in v: lb.fItems.add s
    inc lb.fMeasureVer
    if lb.hasVarHeights: lb.fDirtyFrom = 0
    lb.refresh()
  lb.scrollTo(sx, sy)                    # clamped to the new content

proc `[]`*(lb: ListBox, i: int): string = lb.itemText(i)
# ---- data of an item

func itemValue*(lb: ListBox, i: int): string = lb.fData.value(i)
  ## The value kept with item `i`, such as the key of a database row; "" for none.
proc setItemValue*(lb: ListBox, i: int, value: string) =
  if i in 0 ..< lb.fItems.len: lb.fData.setValue(i, value)
func itemData*(lb: ListBox, i: int): RootRef = lb.fData.obj(i)
  ## The object kept with item `i` (the VCL's `Items.Objects`); nil for none.
proc setItemData*(lb: ListBox, i: int, data: RootRef) =
  if i in 0 ..< lb.fItems.len: lb.fData.setObj(i, data)

func itemValues*(lb: ListBox): seq[string] = lb.fData.values(lb.fItems.len)
  ## The values of all items, in their order; empty when no item has one.
proc `itemValues=`*(lb: ListBox, v: seq[string]) = lb.fData.setValues(v, lb.fItems.len)
  ## Set it after `items`. Values without an item are ignored.

proc addItem*(lb: ListBox, s: string, value = "", data: RootRef = nil): int {.discardable.} =
  ## Adds an item with its data and returns its index.
  if lb.isVirtual: return -1
  result = if lb.fSorted: lb.upperBound(s) else: lb.fItems.len
  lb.add s
  lb.fData.setValue(result, value)
  lb.fData.setObj(result, data)

func selectedValue*(lb: ListBox): string = lb.fData.value(lb.fIndex)
  ## The value of the selected item; "" when there is none.
proc `selectedValue=`*(lb: ListBox, v: string) =
  ## Selects the first item with this value; without one nothing is selected.
  lb.itemIndex = if v.len == 0: -1 else: lb.fData.find(v)

method hasValue*(lb: ListBox): bool = true
method valueText*(lb: ListBox): string =
  ## The value of the selected item, or its text when the items have no values.
  if lb.fIndex notin 0 ..< lb.count: ""
  elif not lb.isVirtual and lb.fData.hasValues: lb.selectedValue
  else: lb[lb.fIndex]
method setValueText*(lb: ListBox, s: string): bool =
  ## Selects the row with the value or text `s`; a virtual list is not searched.
  if lb.isVirtual: return false
  let i = if s.len == 0: -1
          elif lb.fData.hasValues: lb.fData.find(s)
          else: lb.items.indexOf(s)
  result = i >= 0 or s.len == 0
  if result: lb.itemIndex = i

proc `[]=`*(lb: ListBox, i: int, s: string) = lb.items[i] = s

# ---------------------------------------------------------------- user input

proc setDropTarget(lb: ListBox, idx: int) =
  if idx != lb.fDropTarget:
    lb.fDropTarget = idx
    lb.invalidate()

method dragStartsAt*(lb: ListBox, x, y: float32): bool =
  lb.indexAt(pointF(x, y)) >= 0

method dragOver*(lb: ListBox, source: Control, x, y: float32, state: DragState,
                 accept: var bool) =
  let wasDragging = dragSource() == source
  procCall dragOver(Control(lb), source, x, y, state, accept)
  if state == dsDragLeave or not accept or not lb.isVisible or
     (wasDragging and dragSource() != source):
    lb.setDropTarget(-1)
  else:
    lb.setDropTarget(lb.indexAt(pointF(x, y)))

method dragDrop*(lb: ListBox, source: Control, x, y: float32) =
  try:
    procCall dragDrop(Control(lb), source, x, y)
  finally:
    lb.setDropTarget(-1)

proc applyClick(lb: ListBox, i: int, shift: ShiftState) =
  if lb.fSel.clickSelect(lb.fAnchor, i, lb.fMulti, lb.fExtended, shift):
    lb.touch()
  lb.setFocusRow(i)

method canFocus*(lb: ListBox): bool = lb.isVisible and lb.isEnabled

method doMouseEnter*(lb: ListBox) =
  lb.fMouseIn = true
  procCall doMouseEnter(Control(lb))

method doMouseLeave*(lb: ListBox) =
  lb.fMouseIn = false
  lb.updateHot()
  procCall doMouseLeave(Control(lb))

method doMouseDown*(lb: ListBox, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  lb.dismissHint()
  lb.fDeferSelectIdx = -1
  if button == mbRight:
    let i = lb.indexAt(pointF(x, y))
    if i >= 0 and not lb.selected(i):
      let v = lb.fVer
      lb.applyClick(i, {})
      lb.makeVisible(i)
      lb.notifyUser(v)
  elif button == mbLeft:
    let i = lb.indexAt(pointF(x, y))
    if i >= 0:
      if lb.dragMode == dmAutomatic and lb.fMulti and lb.selected(i) and
         (not lb.fExtended or lb.fSel.len > 1) and
         shift * {ssShift, ssCtrl, ssDouble} == {}:
        lb.fDeferSelectIdx = i
        lb.fDragging = false
      else:
        let v = lb.fVer
        lb.applyClick(i, shift)
        lb.fDragging = (not lb.fMulti or lb.fExtended) and ssCtrl notin shift
        lb.makeVisible(i)
        lb.notifyUser(v)
  procCall doMouseDown(Control(lb), button, shift, x, y)

proc dragSelect(lb: ListBox) =
  ## Extends the drag selection to the row under (or nearest to) the pointer.
  if lb.count == 0: return
  let vp = lb.viewport
  let cy = min(max(lb.fMouseY, vp.y), vp.bottom - 1)
  var i = 0
  if lb.hasVarHeights:
    lb.ensureHeights()
    i = lb.rowAtY(float64(cy - vp.y) + lb.scrollPosY)
  else:
    i = int(floor((float64(cy - vp.y) + lb.scrollPosY) /
                  float64(lb.itemHeight)))
  i = min(max(i, 0), lb.count - 1)
  if i != lb.fIndex:
    let v = lb.fVer
    if lb.fMulti: lb.selectRange(max(lb.fAnchor, 0), i)
    else: lb.selectOnly(i)
    lb.setFocusRow(i)
    lb.makeVisible(i)
    lb.notifyUser(v)

proc stopDrag(lb: ListBox) =
  lb.fDragging = false
  lb.fDragScroll.stop()

proc cancelGestures(lb: ListBox) =
  lb.fDeferSelectIdx = -1
  lb.stopDrag()

method doMouseMove*(lb: ListBox, shift: ShiftState, x, y: float32) =
  lb.fMouseIn = true
  lb.fMouseY = y
  if lb.fDragging and ssLeft in shift and lb.count > 0:
    let vp = lb.viewport
    lb.dragSelect()
    if y < vp.y or y >= vp.bottom:
      lb.fDragScroll.start(DragScrollMs, proc(): bool =
        if not lb.fDragging: return false
        let vp = lb.viewport
        if lb.fMouseY < vp.y: lb.scrollBy(0, -lb.itemHeight)
        elif lb.fMouseY >= vp.bottom: lb.scrollBy(0, lb.itemHeight)
        lb.dragSelect()
        true)
    else:
      lb.fDragScroll.stop()
  elif lb.fDragging and ssLeft notin shift:
    lb.stopDrag()
  lb.updateHot()
  procCall doMouseMove(Control(lb), shift, x, y)

method doMouseUp*(lb: ListBox, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft:
    lb.stopDrag()
    if lb.fDeferSelectIdx >= 0:
      let di = lb.fDeferSelectIdx
      lb.fDeferSelectIdx = -1
      if lb.indexAt(pointF(x, y)) == di:
        let v = lb.fVer
        lb.applyClick(di, {})
        lb.makeVisible(di)
        lb.notifyUser(v)
  procCall doMouseUp(Control(lb), button, shift, x, y)

method captureLost*(lb: ListBox) =
  lb.cancelGestures()
  procCall captureLost(ScrollingControl(lb))

proc moveFocus(lb: ListBox, target: int, shift: ShiftState) =
  ## Keyboard navigation to row `target` (already clamped).
  let v = lb.fVer
  if lb.fSel.keySelect(lb.fAnchor, lb.fIndex, target, lb.fMulti, lb.fExtended,
                       shift):
    lb.touch()
  lb.setFocusRow(target)
  lb.makeVisible(target)
  lb.notifyUser(v)

proc typeAheadTimeout*(lb: ListBox): int = lb.fType.timeout
proc `typeAheadTimeout=`*(lb: ListBox, ms: int) = lb.fType.timeout = ms

proc typeAhead(lb: ListBox, ch: char) =
  let i = lb.fType.search(ch, lb.fIndex, lb.count,
                          proc(i: int): string = lb.itemText(i))
  if i < 0: return
  let v = lb.fVer
  if lb.fMulti and not lb.fExtended: lb.setFocusRow(i)
  else:
    lb.selectOnly(i)
    lb.fAnchor = i
    lb.setFocusRow(i)
  lb.makeVisible(i)
  lb.notifyUser(v)

method doKeyDown*(lb: ListBox, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(lb), key, shift)
  if key == Key(0) or not lb.isEnabled: return
  let n = lb.count
  if shift * {ssAlt} != {}: return
  var target = NotNav
  if lb.hasVarHeights and n > 0 and lb.fOffsets.len == n + 1 and
     (key == keyPageDown or key == keyPageUp):
    lb.ensureHeights()
    let cur = lb.fIndex
    let vpH = float64(lb.viewport.h)
    if key == keyPageDown:
      let lastFull = lb.lastFullRow
      if cur < 0: target = 0
      elif cur < lastFull: target = lastFull
      else:
        target = max(lb.rowAtY(lb.fOffsets[cur] + vpH), cur + 1)
    else:
      let firstFull = lb.firstFullRow
      if cur < 0: target = 0
      elif cur > firstFull: target = firstFull
      else:
        target = min(lb.rowAtY(max(lb.fOffsets[cur] - vpH, 0.0)), cur - 1)
  else:
    target = rowNavTarget(key, lb.fIndex, n, lb.firstFullRow, lb.lastFullRow)
  if target != NotNav:
    key = Key(0)
    if n > 0: lb.moveFocus(clampRow(target, n), shift)
    return
  if lb.fMulti and key == keySpace:
    key = Key(0)
    if lb.fIndex >= 0:
      let v = lb.fVer
      lb.applyClick(lb.fIndex, if lb.fExtended: {ssCtrl} else: {})
      lb.notifyUser(v)
  elif lb.fMulti and lb.fExtended and ssCtrl in shift and key == 'a'.key:
    key = Key(0)
    if lb.count > 0:
      let v = lb.fVer
      lb.selectRange(0, lb.count - 1)
      lb.notifyUser(v)
  else:
    let ch = lb.fType.keyChar(key, shift)
    if ch != '\0':
      key = Key(0)
      lb.typeAhead(ch)

method doExit*(lb: ListBox) =
  lb.cancelGestures()
  lb.dismissHint()
  lb.invalidate()
  procCall doExit(Control(lb))

method releaseResources*(lb: ListBox) =
  lb.dismissHint()
  lb.fDragScroll.free()
  procCall releaseResources(ScrollingControl(lb))

# -------------------------------------------------------------------- paint

proc itemTextColor*(lb: ListBox, state: ItemStates): Color =
  let t = lb.theme
  if isDisabled in state: t.textDisabled
  elif isSelected in state and lb.focused: t.selectionText
  elif isSelected in state and not lb.ownColor: lb.ink(t, t.selectionInactive)
  else: lb.ink(t, lb.fieldFill(t, true))

proc drawItemText*(lb: ListBox, c: Canvas, rect: RectF, text: string,
                   state: ItemStates) =
  ## Standard item text inside `rect` (left padded, vertically centred).
  let inset = lb.textInset
  var r = rect
  r.x += inset
  r.w = max(r.w - inset - ItemPadding, 0)
  c.textRect(text, lb.font, r, lb.itemTextColor(state), taLeft, vaCenter)

method paintItem*(lb: ListBox, c: Canvas, i: int, row: RectF, state: ItemStates) {.base.} =
  ## Draws the content of row `i` over its background (not called for
  ## owner-drawn rows).
  lb.drawItemText(c, row, lb.itemText(i), state)

method paint*(lb: ListBox, c: Canvas) =
  let t = lb.theme
  let enabled = lb.isEnabled
  let r = lb.clientRect
  let bg = lb.fieldFill(t, enabled)
  c.fillFrame(r, t, lb.fBorder, bg)
  let vp = lb.viewport
  let ih = lb.itemHeight
  let n = lb.count
  let focused = lb.focused
  c.pushClip(vp)
  var first = 0
  var last = 0
  if lb.hasVarHeights:
    lb.ensureHeights()
    if n > 0 and lb.fOffsets.len == n + 1:
      first = min(max(lb.rowAtY(lb.scrollPosY), 0), n - 1)
      last = min(lb.rowAtY(lb.scrollPosY + float64(vp.h)) + 1, n)
  else:
    first = max(int(floor(lb.scrollPosY / float64(ih))), 0)
    last = min(int(ceil((lb.scrollPosY + float64(vp.h)) / float64(ih))), n)
  let rad = max(t.radius - 1, 2)
  let ownerDraw = lb.fStyle == lbOwnerDraw and lb.onDrawItem != nil
  for i in first ..< last:
    var st: ItemStates
    if i in lb.fSel: st.incl isSelected
    if focused and i == lb.fIndex: st.incl isFocused
    if i == lb.fHot: st.incl isHot
    if not enabled: st.incl isDisabled
    let row = lb.itemRect(i)
    let box = rectF(row.x + 2, row.y + 1, row.w - 4, row.h - 2)
    if isSelected in st:
      c.fillRoundRect(box, rad,
                      if focused and enabled: t.selection else: t.selectionInactive)
    elif isHot in st:
      c.fillRoundRect(box, rad, lb.rowHover(t, bg))
    if i == lb.fDropTarget:
      if isSelected notin st:
        c.fillRoundRect(box, rad, t.accent.withAlpha(32))
      c.strokeRoundRect(box, rad, t.accent, 2)
    elif isFocused in st and lb.fMulti:
      c.strokeRoundRect(box, rad, t.focusRing, 1)
    if ownerDraw:
      lb.onDrawItem(lb, c, i, row, st)
    else:
      lb.paintItem(c, i, row, st)
  c.popClip()
  let ring = focused and lb.fShowFocusRect
  c.strokeFrame(r, t, lb.fBorder, if ring: t.focusRing else: t.borderStrong,
                    if ring: t.focusRingWidth else: t.borderWidth)
  procCall paint(Control(lb), c)

func borderStyle*(x: ListBox): BorderStyle = x.fBorder
proc `borderStyle=`*(x: ListBox, v: BorderStyle) =
  ## `bsSingle` (default): the usual border and focus ring; `bsNone`: none,
  ## so the control can sit flush in a panel.
  if v == x.fBorder: return
  x.fBorder = v
  x.invalidate()

proc initListBox*(lb: ListBox, owner: Component = nil) =
  lb.initScrollingControl(owner)
  lb.fBorder = bsSingle
  lb.setBounds(0, 0, 160, 140)
  lb.tabStop = true
  lb.fIndex = -1
  lb.fAnchor = -1
  lb.fHot = -1
  lb.fDropTarget = -1
  lb.fDeferSelectIdx = -1
  lb.fExtended = true
  lb.fType = initTypeAhead()
  lb.fSel = initIndexSet()
  lb.fShowFocusRect = true
  lb.fShowClippedHints = true
  lb.fDirtyFrom = high(int)
  lb.padding = spacing(1)

proc newListBox*(parent: Container = nil, left = 0'f32, top = 0'f32,
                 width = -1'f32, height = -1'f32): ListBox =
  new result
  result.initListBox(parent)
  result.placeControl(parent, left, top, width, height)
