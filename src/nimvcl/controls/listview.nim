## `ListView` (VCL TListView): items shown as a report (columns), a list, or
## icons.
##
## `viewStyle`
## -----------
## * `vsReport`: columns with a header (`columns.add("Name", 200)`); the
##   caption is column 0, `item.subItems[k]` is column k + 1. Header: click
##   fires `onColumnClick(sender, column)` (sorting is the application's job;
##   `sortItems(cmp)` / `sortByColumn` help, `sortColumn` / `sortOrder` only
##   control the arrow drawn in the header); dragging the border at the right
##   of a column resizes it (`onColumnResize`; `column.minWidth`, `maxWidth`,
##   `resizable`). `showHeader`, `gridLines`, `rowSelect` (default true: the
##   whole row is highlighted; false: only the caption cell, and clicks right
##   of it hit nothing).
## * `vsList`: small icon + caption, flowing down and then to the next column;
##   scrolls horizontally.
## * `vsSmallIcon`: the same in a grid that wraps at the width of the control.
## * `vsIcon`: large icon with the caption below, wrapped to two lines.
## `smallImages` / `largeImages` are `ImageList`s (`imageIndex` of an item).
## `cellWidth` (0 = automatic) sets the width of a cell / list column.
##
## Items
## -----
## `lv.items.add("caption", "sub 1", "sub 2")` returns the `ListItem`; also
## `insert`, `delete`, `clear`, `[]`, `count`. A `ListItem` has `caption`,
## `subItems`, `imageIndex`, `checked`, `selected`, `data` (RootRef), `tag` and
## `index`.
##
## Virtual mode: `ownerData = true`, `onData(sender, item)` and
## `itemsCount = N`. Items are never stored; `onData` fills `item.caption`,
## `item.subItems` (and `imageIndex`) of a scratch item whose `index` is the
## row, only for the rows that are painted (once per row and paint), hit-tested
## or searched by type-ahead. `items.add/insert/delete` and `sortItems` do
## nothing then; tell the view when the data changed with `refreshData()` (or
## `itemsCount =`). Selection and check state are kept by index in sets.
## Pixel positions are float32 (row positions are exact up to ~700,000 rows;
## beyond that scrolling is quantised, which is invisible for navigation).
##
## Selection (as ListBox)
## ----------------------
## `itemIndex` is the focused item (-1 none). Single mode: it is the
## selection. `multiSelect`: click selects one, Ctrl+click toggles, Shift+click /
## Shift+arrows select the range of indices from the anchor, Ctrl+arrows move
## the focus only, Ctrl+Space toggles (plain Space too without
## `extendedSelect`), Ctrl+A selects all, dragging on items selects rows,
## and dragging from empty space (or right of the caption when `rowSelect` is
## false) draws a translucent rubber band (Ctrl toggles, Shift adds, Escape
## restores, scrolls at the edges). `selected(i)`, `setSelected`,
## `selCount`, `selectedIndices`, `selectAll`, `clearSelection`.
## `onSelectItem(sender, item, selected)` fires per item whose selection
## changed (only when assigned), `onChange` once per change of the focus /
## selection, `onClick`, `onDblClick` are the usual mouse events.
## `onSelectionChanged(sender, added, removed)` is the batched form: it fires
## ONCE per selection change with the sorted indices that became selected and
## the ones that no longer are (also when selected items are removed from the
## list). Prefer it for big selections: Ctrl+A / `selectAll` / `clearSelection`
## / `setSelection` on 100,000 rows calls `onSelectItem` 100,000 times (each
## call may hit `onData` in virtual mode) but `onSelectionChanged` once. When
## both are assigned, the per-item calls come first, then
## `onSelectionChanged`, then `onChange`. Leave `onSelectItem` nil when you do
## not need it: nothing per item is computed or called then.
## `onItemDblClick(sender, index, column)` fires on a double click that hits an
## item (not the header, not empty space); `column` is the report-view column
## under the pointer (-1 in other views). `onDblClick` is unchanged. In any
## mouse handler `lastMousePos` is the client position of the last mouse
## event and `hitTestAt(lastMousePos)` tells the item and part under it.
##
## Setting the selection from code: `itemIndex = i` selects EXACTLY item `i`
## (clearing any other selection, moving focus and anchor, scrolling it into
## view); `setSelection(indices, focus)` replaces the whole selection in one
## step (multi-select; single mode keeps the first index) and `clearSelection()`
## empties it. Both are O(n) in the indices given, fire `onChange` ONCE, and
## call `onSelectItem` only for items whose state changed (only when assigned).
## Both are safe with 100,000 selected rows in virtual (`onData`) mode.
##
## Check boxes: `checkboxes = true`; click on the box or Space toggles
## (`onItemChecked`); `item.checked`, `itemChecked(i)`, `setChecked(i, v)`.
##
## Keys: arrows (2D in icon views: Left/Right = +-1, Up/Down = +-cells per
## row; in `vsList` Left/Right = +-a column; in the report Left/Right scroll
## horizontally), Home/End/PgUp/PgDn, Ctrl+A, Space, F2 (edit the caption),
## type-ahead on captions.
##
## Label editing: F2 or a second click on the caption of the selected item
## (after `slowClickDelay` ms) starts `beginEdit`; `readOnly` disables it;
## `onEditing(sender, item, allow)`, `onEdited(sender, item, text)` (may change
## the text; in virtual mode store it yourself), Enter / focus loss commit,
## Escape cancels.
##
## Drawing: `onCustomDrawItem(sender, canvas, item, rect, state, defaultDraw)`
## per painted item (`rect`: the row / cell in client coordinates), and in the
## report `onCustomDrawSubItem(sender, canvas, item, column, rect, state,
## defaultDraw)` per visible cell (column 0 = caption). Both run after the
## selection / hover background; set `defaultDraw = false` to replace the
## default content. `hotTrack` underlines the caption under the mouse.

import std/[sets, strutils]
from std/algorithm import sort, sorted
import ../core/dragdrop
import ../graphics/context
import ./common, ./scrolling, ./edit, ./imagelist, ./viewsupport, ./indexset,
       ./rowview, ./hint, ./datasource
export scrolling, imagelist, viewsupport.CheckBoxState, viewsupport.ItemState,
       viewsupport.ItemStates, viewsupport.SortOrder

type
  ListViewStyle* = enum vsIcon, vsSmallIcon, vsList, vsReport
  ListHit* = enum lhNone, lhItem, lhCheck, lhIcon, lhLabel

  ListColumn* = ref object of RootObj
    fView: ListView
    fCaption: string
    fWidth: float32
    minWidth*, maxWidth*: float32   ## maxWidth 0 = unlimited
    alignment*: HAlign
    resizable*: bool
    fStretch: bool
    tag*: int

  ListItem* = ref object
    fView: ListView
    fIndex: int
    fCaption: string
    fChecked: bool
    fScratch: bool                  ## virtual-mode item handed to `onData`
    subItems*: seq[string]
    imageIndex*: int
    data*: RootRef
    tag*: int

  ListItemEvent* = proc(sender: Control, item: ListItem)
  ListSelectEvent* = proc(sender: Control, item: ListItem, selected: bool)
  ListSelectionEvent* = proc(sender: Control, added, removed: openArray[int])
  ListColumnEvent* = proc(sender: Control, column: ListColumn)
  ListColumnMovedEvent* = proc(sender: Control, fromIndex, toIndex: int)
  ListItemDblClickEvent* = proc(sender: Control, index, column: int)
  ListAllowEvent* = proc(sender: Control, item: ListItem, allow: var bool)
  ListEditedEvent* = proc(sender: Control, item: ListItem, text: var string)
  ListDrawItemEvent* = proc(sender: Control, canvas: Canvas, item: ListItem,
                            rect: RectF, state: ItemStates, defaultDraw: var bool)
  ListDrawSubItemEvent* = proc(sender: Control, canvas: Canvas, item: ListItem,
                               column: int, rect: RectF, state: ItemStates,
                               defaultDraw: var bool)

  ListView* = ref object of ScrollingControl
    fBorder: BorderStyle
    fItems: seq[ListItem]
    fColumns: seq[ListColumn]
    fCount: int                      ## virtual item count
    fOwnerData: bool
    fSel: IndexSet
    fChecks: HashSet[int]
    fToldIndex: int                   ## `fIndex` when the events were last fired
    fIndex, fAnchor, fHot, fEditIdx, fSlowIdx, fDownIdx, fDropTarget, fDeferSelectIdx: int
    fVer: int
    fUpdating: int                   ## beginUpdate nesting
    fUpdDirty: bool                  ## a refresh was skipped while updating
    fLineKey: FontSpec               ## what the cached line height belongs to
    fLineScale, fLineH: float32
    fLineValid: bool
    fStyle: ListViewStyle
    fMulti, fExtended, fShowHeader, fGridLines, fRowSelect, fHotTrack: bool
    fCheckboxes, fReadOnly, fDragging, fMouseIn: bool
    fItemHeight, fLastIh, fCellW, fMouseX, fMouseY: float32
    fPer, fRpc: int                  ## icon views: cells per row; list: rows per column
    fSmall, fLarge: ImageListRef
    fSortCol: int
    fSortOrder: SortOrder
    fHdrHot, fHdrDown, fResizeCol: int
    fResizeX0, fResizeW0: float32
    fHdrDownX: float32
    fAllowColReorder, fColDragging: bool
    fColDragIdx, fColDropDisp: int
    fColOrder: seq[int]              ## display position -> logical column index (empty = identity)
    fBandPending, fBandActive: bool
    fBandStart, fBandCur: PointF     ## rubber-band corners in content coordinates
    fBandShift: ShiftState
    fBandOrigSel: IndexSet
    fBandOrigIndex, fBandOrigAnchor: int
    fEditor: InPlaceEditor
    fSlow: SlowClick
    fDragScroll: DragScroll
    fType: TypeAhead
    fShowClippedHints: bool
    fCustomDefaultRows: HashSet[int]
    fCustomDefaultCells: HashSet[(int, int)]
    fClient: ListClient              ## nil: not bound to a data source
    fDataFields: seq[string]
    fFieldIdx: seq[int]              ## field of each column
    fShowsData: bool                 ## the items are rows of the source
    fDataSync: bool                   ## the list follows its source
    slowClickDelay*: int
    onChange*: NotifyEvent
    onSelectItem*: ListSelectEvent
    onSelectionChanged*: ListSelectionEvent
    onItemChecked*: ListItemEvent
    onItemDblClick*: ListItemDblClickEvent
    onColumnClick*: ListColumnEvent
    onColumnResize*: ListColumnEvent
    onColumnMoved*: ListColumnMovedEvent
    onData*: ListItemEvent
    onEditing*: ListAllowEvent
    onEdited*: ListEditedEvent
    onCustomDrawItem*: ListDrawItemEvent
    onCustomDrawSubItem*: ListDrawSubItemEvent

  ListClient = ref object of DataClient
    view: ListView
    source: DataSource

  ListItems* = object
    lv: ListView
  ListColumns* = object
    lv: ListView

const
  PadX = 6'f32
  DragScrollMs = 45
  DefaultColumnWidth = 100'f32
  MaxAutoFitRows = 500     ## beyond this, autoFitColumn samples around the viewport
  AutoFitMargin = 50       ## extra rows measured above/below the viewport

# ----------------------------------------------------------------- basics

func count*(lv: ListView): int =
  if lv.fOwnerData: lv.fCount else: lv.fItems.len
func itemsCount*(lv: ListView): int = lv.count
func ownerData*(lv: ListView): bool = lv.fOwnerData
func itemIndex*(lv: ListView): int = lv.fIndex
func viewStyle*(lv: ListView): ListViewStyle = lv.fStyle
func multiSelect*(lv: ListView): bool = lv.fMulti
func extendedSelect*(lv: ListView): bool = lv.fExtended
func showHeader*(lv: ListView): bool = lv.fShowHeader
func gridLines*(lv: ListView): bool = lv.fGridLines
func rowSelect*(lv: ListView): bool = lv.fRowSelect
func showClippedHints*(lv: ListView): bool = lv.fShowClippedHints
  ## Whether clipped captions/sub-items are exposed in a tooltip on hover and keyboard focus.
func hotTrack*(lv: ListView): bool = lv.fHotTrack
func checkboxes*(lv: ListView): bool = lv.fCheckboxes
func readOnly*(lv: ListView): bool = lv.fReadOnly
func smallImages*(lv: ListView): ImageList = lv.fSmall.list
func largeImages*(lv: ListView): ImageList = lv.fLarge.list
func cellWidth*(lv: ListView): float32 = lv.fCellW
func sortColumn*(lv: ListView): int = lv.fSortCol
func sortOrder*(lv: ListView): SortOrder = lv.fSortOrder
func allowColumnReorder*(lv: ListView): bool = lv.fAllowColReorder
  ## Whether dragging a report header reorders columns visually (display order).
  ## Logical column indices, `sortColumn`, and `subItems` keep their meaning.
proc cancelColDrag(lv: ListView)
proc stopBand(lv: ListView, restore = false)
proc cancelGestures(lv: ListView)

proc `allowColumnReorder=`*(lv: ListView, v: bool) =
  lv.fAllowColReorder = v
  if not v: lv.cancelColDrag()
func displayColumnOrder*(lv: ListView): seq[int] =
  ## Logical column index at each visual display position.
  let n = lv.fColumns.len
  if lv.fColOrder.len == n: lv.fColOrder
  else:
    var s = newSeq[int](n)
    for i in 0 ..< n: s[i] = i
    s
func displayCol(lv: ListView, disp: int): int =
  if lv.fColOrder.len == lv.fColumns.len: lv.fColOrder[disp] else: disp
func colDisplayPos(lv: ListView, col: int): int =
  if col notin 0 ..< lv.fColumns.len: return -1
  if lv.fColOrder.len == lv.fColumns.len: lv.fColOrder.find(col) else: col
proc ensureColOrder(lv: ListView) =
  let n = lv.fColumns.len
  if lv.fColOrder.len != n:
    lv.fColOrder = newSeq[int](n)
    for i in 0 ..< n: lv.fColOrder[i] = i
func typeAheadTimeout*(lv: ListView): int = lv.fType.timeout
proc `typeAheadTimeout=`*(lv: ListView, ms: int) = lv.fType.timeout = ms
func isEditing*(lv: ListView): bool = lv.fEditIdx >= 0
func editingIndex*(lv: ListView): int = lv.fEditIdx
func dropTarget*(lv: ListView): int = lv.fDropTarget
  ## Item under the mouse while a drag is accepted (-1 when none).
func editControl*(lv: ListView): Edit = lv.fEditor.edit
func itemsPerRow*(lv: ListView): int = lv.fPer
  ## Icon views: cells per row (valid after layout).
func rowsPerColumn*(lv: ListView): int = lv.fRpc
  ## `vsList`: rows per column (valid after layout).

func caption*(c: ListColumn): string = c.fCaption
func width*(c: ListColumn): float32 = c.fWidth
func stretch*(c: ListColumn): bool = c.fStretch
  ## When true, this column shares the leftover report-view width (at least
  ## `minWidth`, capped at `maxWidth` when set).
func index*(c: ListColumn): int =
  if c.fView == nil: -1 else: c.fView.fColumns.find(c)
func index*(it: ListItem): int = it.fIndex

proc invalidateView(lv: ListView) = (if lv != nil: lv.invalidate())

proc refresh(lv: ListView)

proc `showClippedHints=`*(lv: ListView, v: bool) =
  lv.fShowClippedHints = v
  if not v: lv.dismissHint()

proc clearCustomDrawCache(lv: ListView) =
  if lv.fCustomDefaultRows.len > 0: lv.fCustomDefaultRows.clear()
  if lv.fCustomDefaultCells.len > 0: lv.fCustomDefaultCells.clear()

proc `caption=`*(c: ListColumn, v: string) =
  c.fCaption = v
  if c.fView != nil: c.fView.dismissHint()
  c.fView.invalidateView()
proc `width=`*(c: ListColumn, v: float32) =
  var w = max(v, max(c.minWidth, 8))
  if c.maxWidth > 0: w = min(w, c.maxWidth)
  if w == c.fWidth: return
  c.fWidth = w
  if c.fView != nil:
    c.fView.dismissHint()
    c.fView.refresh()

proc `stretch=`*(c: ListColumn, v: bool) =
  if v == c.fStretch: return
  c.fStretch = v
  if c.fView != nil:
    c.fView.dismissHint()
    c.fView.refresh()

func itemsView(it: ListItem): ListView = it.fView

proc itemChecked*(lv: ListView, i: int): bool =
  if lv.fOwnerData: i in lv.fChecks
  elif i in 0 ..< lv.fItems.len: lv.fItems[i].fChecked
  else: false

proc caption*(it: ListItem): string = it.fCaption
proc `caption=`*(it: ListItem, v: string) =
  it.fCaption = v
  if not it.fScratch and it.fView != nil:
    it.fView.dismissHint()
    it.fView.invalidateView()

proc checked*(it: ListItem): bool =
  if it.fView == nil: it.fChecked
  elif it.fScratch: it.fIndex in it.fView.fChecks
  else: it.fChecked
proc selected*(it: ListItem): bool =
  it.fView != nil and it.fIndex in it.fView.fSel

proc update*(it: ListItem) =
  ## Repaints after `subItems` were changed directly.
  if not it.fScratch and it.fView != nil:
    it.fView.dismissHint()
    it.fView.invalidateView()

# -------------------------------------------------------------- metrics

proc lineH(lv: ListView): float32 =
  ## Text line height; looked up once per font / render scale (it was asked
  ## for several times per row and paint).
  if not lv.canMeasure: return 18
  let ctx = lv.renderCtx
  if not lv.fLineValid or lv.fLineScale != ctx.scale or lv.fLineKey != lv.font:
    lv.fLineKey = lv.font
    lv.fLineScale = ctx.scale
    lv.fLineH = ceil(ctx.fontMetrics(lv.font).lineHeight)
    lv.fLineValid = true
  lv.fLineH

proc itemHeight*(lv: ListView): float32 =
  ## Row height in report / list / small icon views (automatic when not set).
  if lv.fItemHeight > 0: return lv.fItemHeight
  let icon = if lv.fSmall.list != nil: lv.fSmall.list.height + 4 else: 0'f32
  max(max(lv.lineH + 6, 20), icon)

proc headerHeight*(lv: ListView): float32 =
  ## Height of the column header (0 when not shown).
  if lv.fStyle == vsReport and lv.fShowHeader: max(lv.itemHeight + 2, 24) else: 0

func largeIconSize(lv: ListView): SizeF =
  if lv.fLarge.list != nil: sizeF(lv.fLarge.list.width, lv.fLarge.list.height) else: sizeF(32, 32)

proc cellW(lv: ListView): float32 =
  if lv.fCellW > 0 and lv.fStyle != vsReport: return lv.fCellW
  case lv.fStyle
  of vsIcon: max(84, lv.largeIconSize.w + 36)
  of vsSmallIcon: 150
  of vsList: 160
  of vsReport: 0

proc cellH(lv: ListView): float32 =
  if lv.fStyle == vsIcon: lv.largeIconSize.h + 2 * lv.lineH + 18
  else: lv.itemHeight

proc totalColumnWidth(lv: ListView): float32 =
  for c in lv.fColumns: result += c.fWidth

method scrollLineSize*(lv: ListView): SizeF =
  case lv.fStyle
  of vsReport: sizeF(24, lv.itemHeight)
  of vsIcon, vsSmallIcon: sizeF(20, lv.cellH)
  of vsList: sizeF(lv.cellW, 20)

# ------------------------------------------------------------ item access

func hasData(lv: ListView): bool =
  lv.fClient != nil and lv.fClient.source != nil and lv.fClient.source.isActive

method fillItem*(lv: ListView, item: ListItem) {.base.} =
  ## Virtual mode: the texts and the image of row `item.index` are needed. Base:
  ## fires `onData`.
  if lv.onData != nil: lv.onData(lv, item)

method doColumnClick*(lv: ListView, column: ListColumn) {.base.} =
  ## The header of `column` was clicked. Base: fires `onColumnClick`.
  if lv.onColumnClick != nil: lv.onColumnClick(lv, column)

proc getItem*(lv: ListView, i: int): ListItem =
  ## Item `i` (nil when out of range). Virtual mode: a scratch item filled by
  ## `onData` (one call per `getItem`).
  if i < 0 or i >= lv.count: return nil
  if lv.fOwnerData:
    result = ListItem(fView: lv, fIndex: i, imageIndex: -1, fScratch: true)
    if lv.hasData and i < lv.fClient.source.count:
      for k, f in lv.fFieldIdx:
        let text = lv.fClient.source.data.getField(i, f).text
        if k == 0: result.fCaption = text else: result.subItems.add text
    lv.fillItem(result)
  else:
    result = lv.fItems[i]

proc bareItem(lv: ListView, i: int): ListItem =
  ## For deselect notifications: the stored item, or (virtual mode) a scratch
  ## item with only its index set; `onData` is never asked, because the index
  ## may no longer exist in the application's data.
  if lv.fOwnerData:
    ListItem(fView: lv, fIndex: i, imageIndex: -1, fScratch: true)
  elif i in 0 ..< lv.fItems.len: lv.fItems[i]
  else: ListItem(fView: lv, fIndex: i, imageIndex: -1, fScratch: true)

proc itemCaption*(lv: ListView, i: int): string =
  if lv.fOwnerData:
    if i < 0 or i >= lv.fCount: "" else: lv.getItem(i).fCaption
  elif i in 0 ..< lv.fItems.len: lv.fItems[i].fCaption
  else: ""

# ---------------------------------------------------------------- geometry

proc computeLayoutCounts(lv: ListView) =
  let vp = lv.viewport
  case lv.fStyle
  of vsIcon, vsSmallIcon:
    lv.fPer = max(int(floor(vp.w / lv.cellW)), 1)
  of vsList:
    lv.fRpc = max(int(floor(vp.h / lv.cellH)), 1)
  of vsReport: discard

proc cellRect(lv: ListView, i: int): RectF =
  ## Item `i` in CONTENT coordinates.
  case lv.fStyle
  of vsReport:
    rectF(0, float32(float64(i) * float64(lv.itemHeight)),
          max(lv.totalColumnWidth, lv.viewport.w), lv.itemHeight)
  of vsIcon, vsSmallIcon:
    let per = max(lv.fPer, 1)
    rectF(float32(i mod per) * lv.cellW,
          float32(float64(i div per) * float64(lv.cellH)), lv.cellW, lv.cellH)
  of vsList:
    let rpc = max(lv.fRpc, 1)
    rectF(float32(i div rpc) * lv.cellW, float32(i mod rpc) * lv.cellH,
          lv.cellW, lv.cellH)

proc cellOrigin(lv: ListView, i: int): (float64, float64) =
  ## Top-left of item `i` in CONTENT coordinates, float64 (exact for millions
  ## of rows; `cellRect` rounds to float32).
  case lv.fStyle
  of vsReport: (0.0, float64(i) * float64(lv.itemHeight))
  of vsIcon, vsSmallIcon:
    let per = max(lv.fPer, 1)
    (float64(i mod per) * float64(lv.cellW),
     float64(i div per) * float64(lv.cellH))
  of vsList:
    let rpc = max(lv.fRpc, 1)
    (float64(i div rpc) * float64(lv.cellW), float64(i mod rpc) * float64(lv.cellH))

proc itemRect*(lv: ListView, i: int): RectF =
  ## Item `i` (a row / cell) in client coordinates, as currently scrolled.
  ## The subtraction of the scroll position is done in float64, so the result
  ## is exact however many rows there are.
  let vp = lv.viewport
  let c = lv.cellRect(i)
  let o = lv.cellOrigin(i)
  rectF(vp.x + float32(o[0] - lv.scrollPosX), vp.y + float32(o[1] - lv.scrollPosY),
        c.w, c.h)

proc columnLeft*(lv: ListView, col: int): float32 =
  ## Left edge of logical column `col` in client coordinates (as scrolled and
  ## ordered by display position).
  result = lv.viewport.x - lv.scrollPos.x
  let n = lv.fColumns.len
  if col < 0 or col >= n:
    for d in 0 ..< n: result += lv.fColumns[lv.displayCol(d)].fWidth
    return
  for d in 0 ..< n:
    let k = lv.displayCol(d)
    if k == col: break
    result += lv.fColumns[k].fWidth

proc captionRectIn(lv: ListView, i: int, cell: RectF): RectF =
  ## Caption area inside the item rect `cell`.
  case lv.fStyle
  of vsReport:
    var x = cell.x + PadX
    if lv.fCheckboxes: x += CheckSize + 4
    if lv.fSmall.list != nil: x += lv.fSmall.list.width + 4
    let w0 = if lv.fColumns.len > 0: lv.fColumns[0].fWidth else: cell.w
    rectF(x, cell.y, max(cell.x + w0 - PadX - x, 0), cell.h)
  of vsSmallIcon, vsList:
    var x = cell.x + 4
    if lv.fCheckboxes: x += CheckSize + 4
    if lv.fSmall.list != nil: x += lv.fSmall.list.width + 4
    rectF(x, cell.y, max(cell.right - 4 - x, 0), cell.h)
  of vsIcon:
    let top = cell.y + 6 + lv.largeIconSize.h + 4
    rectF(cell.x + 3, top, cell.w - 6, 2 * lv.lineH + 2)

proc captionRect*(lv: ListView, i: int): RectF =
  ## The caption area of item `i` in client coordinates.
  var cell = lv.itemRect(i)
  if lv.fStyle == vsReport and lv.fColumns.len > 0:
    cell.x = lv.columnLeft(0)
    cell.w = lv.fColumns[0].fWidth
  lv.captionRectIn(i, cell)

proc iconRect*(lv: ListView, i: int): RectF =
  ## Where the icon of item `i` is drawn (empty when there is no image list).
  let cell = lv.itemRect(i)
  case lv.fStyle
  of vsIcon:
    if lv.fLarge.list == nil and lv.fSmall.list == nil: return rectF(0, 0, 0, 0)
    let s = lv.largeIconSize
    rectF(cell.x + floor((cell.w - s.w) / 2), cell.y + 6, s.w, s.h)
  else:
    if lv.fSmall.list == nil: return rectF(0, 0, 0, 0)
    let baseX = if lv.fStyle == vsReport and lv.fColumns.len > 0: lv.columnLeft(0) else: cell.x
    var x = baseX + (if lv.fStyle == vsReport: PadX else: 4)
    if lv.fCheckboxes: x += CheckSize + 4
    rectF(x, cell.y + floor((cell.h - lv.fSmall.list.height) / 2),
          lv.fSmall.list.width, lv.fSmall.list.height)

proc checkRect*(lv: ListView, i: int): RectF =
  ## The check box of item `i` in client coordinates (empty when none).
  if not lv.fCheckboxes: return rectF(0, 0, 0, 0)
  let cell = lv.itemRect(i)
  if lv.fStyle == vsIcon:
    rectF(cell.x + 4, cell.y + 4, CheckSize, CheckSize)
  else:
    let baseX = if lv.fStyle == vsReport and lv.fColumns.len > 0: lv.columnLeft(0) else: cell.x
    rectF(baseX + (if lv.fStyle == vsReport: PadX else: 4),
          cell.y + floor((cell.h - CheckSize) / 2), CheckSize, CheckSize)

proc rowRange(lv: ListView): (int, int) =
  ## Items [a, b) that intersect the viewport.
  let vp = lv.viewport
  let n = lv.count
  case lv.fStyle
  of vsReport:
    let ih = float64(lv.itemHeight)
    (max(int(floor(lv.scrollPosY / ih)), 0),
     min(int(ceil((lv.scrollPosY + float64(vp.h)) / ih)), n))
  of vsIcon, vsSmallIcon:
    let ch = float64(lv.cellH)
    let per = max(lv.fPer, 1)
    (max(int(floor(lv.scrollPosY / ch)), 0) * per,
     min(int(ceil((lv.scrollPosY + float64(vp.h)) / ch)) * per, n))
  of vsList:
    let cw = lv.cellW
    let rpc = max(lv.fRpc, 1)
    (max(int(floor(lv.scrollPosX / float64(cw))), 0) * rpc,
     min(int(ceil((lv.scrollPosX + float64(vp.w)) / float64(cw))) * rpc, n))

proc reportColumnAtX(lv: ListView, px: float32): int

proc itemAt*(lv: ListView, p: PointF): int =
  ## Item under `p` (client coordinates); -1 where there is none.
  let vp = lv.viewport
  if not vp.contains(p): return -1
  let cx = float64(p.x - vp.x) + lv.scrollPosX
  let cy = float64(p.y - vp.y) + lv.scrollPosY
  var i = -1
  case lv.fStyle
  of vsReport:
    i = int(floor(cy / float64(lv.itemHeight)))
    if not lv.fRowSelect and lv.fColumns.len > 0:
      if lv.reportColumnAtX(p.x) != 0: return -1
  of vsIcon, vsSmallIcon:
    let col = int(floor(cx / float64(lv.cellW)))
    let per = max(lv.fPer, 1)
    if col >= per: return -1
    i = int(floor(cy / float64(lv.cellH))) * per + col
  of vsList:
    let rpc = max(lv.fRpc, 1)
    let row = int(floor(cy / float64(lv.cellH)))
    if row >= rpc: return -1
    i = int(floor(cx / float64(lv.cellW))) * rpc + row
  if i < 0 or i >= lv.count: -1 else: i

proc dragTarget(lv: ListView, p: PointF): int =
  ## The item a drag selection extends to: the one under `p`, else the first /
  ## last item when the pointer is before / past the items.
  let vp = lv.viewport
  let q = pointF(min(max(p.x, vp.x), vp.right - 1), min(max(p.y, vp.y), vp.bottom - 1))
  result = lv.itemAt(q)
  if result >= 0 or lv.count == 0: return
  let last = lv.itemRect(lv.count - 1)
  let first = lv.itemRect(0)
  if q.y >= last.bottom or (lv.fStyle == vsList and q.x >= last.right):
    result = lv.count - 1
  elif q.y < first.y or (lv.fStyle == vsList and q.x < first.x):
    result = 0

proc lastMousePos*(lv: ListView): PointF =
  ## Client position of the last mouse move / press (for `onDblClick` etc.).
  pointF(lv.fMouseX, lv.fMouseY)

proc hitTestAt*(lv: ListView, p: PointF): tuple[index: int, part: ListHit] =
  ## The item and the part of it under `p` (client coordinates).
  let i = lv.itemAt(p)
  if i < 0: return (-1, lhNone)
  result.index = i
  let cr = lv.checkRect(i)
  let ir = lv.iconRect(i)
  if cr.w > 0 and cr.inflate(2).contains(p): result.part = lhCheck
  elif ir.w > 0 and ir.contains(p): result.part = lhIcon
  else:
    let cap = lv.captionRect(i)
    if cap.contains(p): result.part = lhLabel
    else: result.part = lhItem

proc headerRect(lv: ListView): RectF =
  let hh = lv.headerHeight
  rectF(1, 1, max(lv.width - 2, 0), hh)

proc columnAt*(lv: ListView, p: PointF): int =
  ## Logical header column under `p` (client coordinates); -1 when not on a column.
  let hh = lv.headerHeight
  if hh <= 0 or not lv.headerRect.contains(p): return -1
  if p.x < lv.viewport.x or p.x >= lv.viewport.right: return -1
  var x = lv.viewport.x - lv.scrollPos.x
  for d in 0 ..< lv.fColumns.len:
    let k = lv.displayCol(d)
    let w = lv.fColumns[k].fWidth
    if p.x >= x and p.x < x + w: return k
    x += w
  -1

proc columnBorderAt*(lv: ListView, p: PointF): int =
  ## The logical column whose right border is under `p` in the header; -1 for none.
  let hh = lv.headerHeight
  if hh <= 0 or not lv.headerRect.contains(p): return -1
  var x = lv.viewport.x - lv.scrollPos.x
  for d in 0 ..< lv.fColumns.len:
    let k = lv.displayCol(d)
    let c = lv.fColumns[k]
    x += c.fWidth
    if abs(p.x - x) <= BorderGrab and p.x >= lv.viewport.x and
       p.x <= lv.viewport.right and c.resizable: return k
  -1

proc colDropSlotAt(lv: ListView, px: float32): int =
  var x = lv.viewport.x - lv.scrollPos.x
  let n = lv.fColumns.len
  for d in 0 ..< n:
    let w = lv.fColumns[lv.displayCol(d)].fWidth
    if px < x + w * 0.5'f32: return d
    x += w
  n

# ---------------------------------------------------------------- refresh

proc applyStretchColumns(lv: ListView) =
  if lv.fStyle != vsReport or lv.fColumns.len == 0: return
  let vpW = lv.viewport.w
  if vpW <= 0: return
  var fixedW = 0'f32
  var stretched: seq[int] = @[]
  for k, col in lv.fColumns:
    if col.fStretch: stretched.add k
    else: fixedW += col.fWidth
  if stretched.len == 0: return
  var remaining = max(vpW - fixedW, 0'f32)
  var active = stretched
  while active.len > 0:
    let share = remaining / float32(active.len)
    var clamped = false
    var nextActive: seq[int] = @[]
    for idx in active:
      let col = lv.fColumns[idx]
      let lo = max(col.minWidth, 8'f32)
      let hi = col.maxWidth
      if share < lo:
        col.fWidth = lo
        remaining -= lo
        clamped = true
      elif hi > 0 and share > hi:
        col.fWidth = hi
        remaining -= hi
        clamped = true
      else:
        nextActive.add idx
    active = nextActive
    if not clamped:
      let finalShare = max(remaining / float32(active.len), 0'f32)
      var used = 0'f32
      for n, idx in active:
        let col = lv.fColumns[idx]
        let lo = max(col.minWidth, 8'f32)
        var w = if n == active.len - 1: max(remaining - used, lo)
                else: max(floor(finalShare), lo)
        if col.maxWidth > 0: w = min(w, col.maxWidth)
        col.fWidth = w
        used += w
      break

proc refresh(lv: ListView) =
  if lv.fUpdating > 0:                   # one refresh at endUpdate
    lv.fUpdDirty = true
    return
  let hh = lv.headerHeight
  let pad = spacing(1, 1 + hh, 1, 1)
  if lv.padding != pad: lv.padding = pad
  let ih = lv.itemHeight
  let n = lv.count
  var csW, csH = 0.0
  var oldPer = -1
  var oldRpc = -1
  var oldVpW = -1'f32
  let oldIh = lv.fLastIh
  for iter in 0 .. 2:
    lv.computeLayoutCounts()
    case lv.fStyle
    of vsReport:
      lv.applyStretchColumns()
      csW = float64(lv.totalColumnWidth)
      csH = float64(n) * float64(ih)
    of vsIcon, vsSmallIcon:
      csW = 0
      csH = float64((n + lv.fPer - 1) div lv.fPer) * float64(lv.cellH)
    of vsList:
      csW = float64((n + lv.fRpc - 1) div lv.fRpc) * float64(lv.cellW)
      csH = 0
    if lv.fStyle == vsReport and oldIh > 0 and ih != oldIh and iter == 0:
      let y = lv.scrollPosY / float64(oldIh) * float64(ih)
      lv.fLastIh = ih
      if ih < oldIh: lv.scrollTo(lv.scrollPosX, y)
      lv.setContentSize(csW, csH)
      if ih >= oldIh: lv.scrollTo(lv.scrollPosX, y)
    else:
      lv.setContentSize(csW, csH)
    let curVpW = lv.viewport.w
    if lv.fPer == oldPer and lv.fRpc == oldRpc and
       (lv.fStyle != vsReport or curVpW == oldVpW): break
    oldPer = lv.fPer
    oldRpc = lv.fRpc
    oldVpW = curVpW
  lv.fLastIh = ih
  lv.invalidate()

method beforeLayout*(lv: ListView) =
  lv.refresh()
  procCall beforeLayout(ScrollingControl(lv))

method doResize*(lv: ListView) =
  lv.dismissHint()
  procCall doResize(ScrollingControl(lv))

proc beginUpdate*(lv: ListView) =
  ## Defers the relayout and repaint of item changes until the matching
  ## `endUpdate` (nestable): adding many items stays linear.
  inc lv.fUpdating

proc endUpdate*(lv: ListView) =
  ## Ends a `beginUpdate`; the outermost call refreshes once.
  if lv.fUpdating == 0: return
  dec lv.fUpdating
  if lv.fUpdating == 0 and lv.fUpdDirty:
    lv.fUpdDirty = false
    lv.refresh()
    lv.scrollBy(0, 0)

func isUpdating*(lv: ListView): bool = lv.fUpdating > 0

proc columnText*(it: ListItem, col: int): string

proc isLineClipped(lv: ListView, text: string, startX, availRight: float32): bool =
  if text.len == 0: return false
  if '\n' in text: return true
  let vp = lv.viewport
  if startX < vp.x: return true
  let availW = max(availRight - startX, 0'f32)
  if availW <= 0: return true
  if lv.canMeasure:
    let ctx = lv.renderCtx
    ctx.measureDevice(text, lv.font).w > availW * ctx.scale + 0.5'f32
  else:
    lv.textWidth(text, lv.font) > availW

proc isCellAllowed(lv: ListView, i, col: int): bool =
  if lv.onCustomDrawItem != nil and i notin lv.fCustomDefaultRows: return false
  if lv.onCustomDrawSubItem != nil and lv.fStyle == vsReport and lv.fColumns.len > 0 and
     (i, col) notin lv.fCustomDefaultCells:
    return false
  true

proc cellTextRect(lv: ListView, i, col: int, cell: RectF): RectF =
  if lv.fStyle == vsReport and lv.fColumns.len > 0:
    if col > 0:
      let x = lv.columnLeft(col)
      let w = lv.fColumns[col].fWidth
      rectF(x + PadX, cell.y, max(w - 2 * PadX, 0), cell.h)
    else:
      var c0 = cell
      c0.x = lv.columnLeft(0)
      c0.w = lv.fColumns[0].fWidth
      lv.captionRectIn(i, c0)
  else:
    lv.captionRectIn(i, cell)

proc isCellClipped(lv: ListView, i, col: int, item: ListItem, cell: RectF): bool =
  let text = if lv.fStyle == vsReport and col > 0: item.columnText(col) else: item.fCaption
  if text.len == 0: return false
  let tr = lv.cellTextRect(i, col, cell)
  if lv.fStyle == vsIcon:
    if tr.w <= 0: return true
    if lv.canMeasure:
      return lv.measure(text, lv.font, max(tr.w, 1'f32)).h > 2 * lv.lineH + 1
    return false
  let vp = lv.viewport
  lv.isLineClipped(text, tr.x, min(tr.right, vp.right))

proc cellHint*(lv: ListView, i: int, col = 0): string =
  ## Full text for item `i` (and report column `col`) when clipped and eligible
  ## for a tooltip ("" otherwise). Cells suppressed by custom draw are skipped.
  result = ""
  if not lv.fShowClippedHints or i < 0 or i >= lv.count: return
  let c = if lv.fStyle == vsReport and lv.fColumns.len > 0: col else: 0
  if lv.fStyle == vsReport and lv.fColumns.len > 0 and c notin 0 ..< lv.fColumns.len:
    return
  if not lv.isCellAllowed(i, c): return
  let item = lv.getItem(i)
  if item == nil: return
  let cell = lv.itemRect(i)
  if lv.isCellClipped(i, c, item, cell):
    result = if lv.fStyle == vsReport and c > 0: item.columnText(c) else: item.fCaption

proc rowHintText(lv: ListView, i: int): string =
  result = ""
  if not lv.fShowClippedHints or i < 0 or i >= lv.count: return
  if lv.fStyle != vsReport or lv.fColumns.len == 0:
    return lv.cellHint(i, 0)
  let item = lv.getItem(i)
  if item == nil: return
  let cell = lv.itemRect(i)
  var parts: seq[tuple[hdr, txt: string]] = @[]
  for k in 0 ..< lv.fColumns.len:
    if lv.isCellAllowed(i, k) and lv.isCellClipped(i, k, item, cell):
      let txt = if k == 0: item.fCaption else: item.columnText(k)
      parts.add (lv.fColumns[k].fCaption, txt)
  if parts.len == 1:
    result = parts[0].txt
  elif parts.len > 1:
    var lines: seq[string] = @[]
    for p in parts:
      if p.hdr.len > 0: lines.add p.hdr & ": " & p.txt
      else: lines.add p.txt
    result = lines.join("\n")

proc tipTargetAt(lv: ListView, p: PointF): tuple[row, col: int] =
  let vp = lv.viewport
  if not vp.contains(p): return (-1, -1)
  if lv.fStyle == vsReport and lv.fColumns.len > 0:
    let row = int(floor((float64(p.y - vp.y) + lv.scrollPosY) / float64(lv.itemHeight)))
    if row < 0 or row >= lv.count: return (-1, -1)
    let col = lv.reportColumnAtX(p.x)
    if col < 0: return (-1, -1)
    return (row, col)
  let row = lv.itemAt(p)
  if row < 0: (-1, -1) else: (row, 0)

method hasKeyboardHint*(lv: ListView): bool = lv.fShowClippedHints

method clippedHint*(lv: ListView, local: PointF, keyboard: bool): tuple[text: string, anchor: RectF] =
  if not lv.fShowClippedHints or lv.isEditing or lv.fDragging or lv.fResizeCol >= 0: return
  if keyboard:
    if lv.fIndex notin 0 ..< lv.count: return
    result.anchor = lv.itemRect(lv.fIndex).intersect(lv.viewport)
    if not result.anchor.isEmpty: result.text = lv.rowHintText(lv.fIndex)
  else:
    let (row, col) = lv.tipTargetAt(local)
    if row >= 0: result.text = lv.cellHint(row, col)

proc refreshData*(lv: ListView) =
  ## Virtual mode: the application's data changed (repaint, re-clamp).
  lv.dismissHint()
  lv.clearCustomDrawCache()
  lv.refresh()
  lv.scrollBy(0, 0)

proc touch(lv: ListView) = inc lv.fVer

type SelSnap = object
  active: bool
  old: IndexSet

proc snap(lv: ListView): SelSnap =
  if lv.onSelectItem != nil or lv.onSelectionChanged != nil:
    SelSnap(active: true, old: lv.fSel)
  else: SelSnap()

proc `itemIndex=`*(lv: ListView, i: int)

proc selectSilently(lv: ListView, i: int)

proc moveSource(lv: ListView): bool =
  ## The user went to another row: so does the data source, or both stay. True
  ## when they stayed.
  result = false
  if not lv.hasData or lv.fDataSync or lv.fIndex < 0: return
  let s = lv.fClient.source
  let before = s.index
  lv.fDataSync = true
  try:
    s.moveTo(lv.fIndex)
    if lv.hasData and s.index != lv.fIndex:
      lv.selectSilently(s.index)
      result = s.index == before and lv.fIndex == lv.fToldIndex
  finally: lv.fDataSync = false

proc notify(lv: ListView, ver: int, sn: SelSnap) =
  ## Fires the selection events once when the state changed since `ver`.
  if lv.fVer == ver: return
  let stayed = lv.moveSource()
  lv.fToldIndex = lv.fIndex
  lv.invalidate()
  var gone, came: seq[int] = @[]
  if sn.active and (lv.onSelectItem != nil or lv.onSelectionChanged != nil):
    for i in sn.old.minus(lv.fSel): gone.add i
    for i in lv.fSel.minus(sn.old): came.add i
    if lv.onSelectItem != nil:
      for i in gone:
        if lv.onSelectItem == nil: break
        let it = if lv.fOwnerData and i >= lv.count: lv.bareItem(i) else: lv.getItem(i)
        if it != nil: lv.onSelectItem(lv, it, false)
      for i in came:
        let it = lv.getItem(i)
        if it != nil: lv.onSelectItem(lv, it, true)
    if lv.onSelectionChanged != nil and (gone.len > 0 or came.len > 0):
      lv.onSelectionChanged(lv, came, gone)
  if stayed and gone.len == 0 and came.len == 0 and (sn.active or not lv.fMulti): return
  if lv.onChange != nil: lv.onChange(lv)

proc selectOnly(lv: ListView, i: int) =
  if lv.fSel.selectOnly(i): lv.touch()

proc selectRange(lv: ListView, a, b: int) =
  if lv.fSel.selectRange(a, b): lv.touch()

proc setFocusRow(lv: ListView, i: int) =
  if i != lv.fIndex:
    lv.fIndex = i
    lv.touch()

proc makeVisible*(lv: ListView, i: int) =
  ## Scrolls the minimum distance that shows item `i`.
  if i < 0 or i >= lv.count: return
  let r = lv.cellRect(i)
  let o = lv.cellOrigin(i)
  case lv.fStyle
  of vsReport, vsIcon, vsSmallIcon:
    lv.scrollIntoView(lv.scrollPosX, o[1], 1, float64(r.h))
  of vsList:
    lv.scrollIntoView(o[0], lv.scrollPosY, float64(r.w), 1)

proc layoutEdit(lv: ListView)

proc hotUpdate(lv: ListView) =
  var h = -1
  if lv.fMouseIn and lv.isEnabled and lv.fResizeCol < 0:
    h = lv.itemAt(pointF(lv.fMouseX, lv.fMouseY))
  if h != lv.fHot:
    lv.fHot = h
    lv.invalidate()

method contentScrolled*(lv: ListView) =
  lv.dismissHint()
  procCall contentScrolled(ScrollingControl(lv))
  lv.fSlowIdx = -1
  lv.hotUpdate()
  lv.layoutEdit()

# --------------------------------------------------------------- selection

func selected*(lv: ListView, i: int): bool = i in lv.fSel
func selCount*(lv: ListView): int = lv.fSel.len

proc selectedIndices*(lv: ListView): seq[int] =
  result = @[]
  for i in lv.fSel: result.add i

proc selectSilently(lv: ListView, i: int) =
  let n = if i < 0 or i >= lv.count: -1 else: i
  lv.selectOnly(n)
  lv.setFocusRow(n)
  lv.fAnchor = n
  lv.makeVisible(n)

proc `itemIndex=`*(lv: ListView, i: int) =
  ## Selects exactly item `i` (-1: nothing) and scrolls it into view.
  let v = lv.fVer
  let sn = lv.snap()
  lv.selectSilently(i)
  lv.notify(v, sn)

proc setSelection*(lv: ListView, indices: openArray[int], focus = -1) =
  ## Replaces the selection with `indices` (out-of-range entries are ignored)
  ## in one step: one `onChange`, `onSelectItem` only for items that changed.
  ## `focus` becomes the focused item and anchor (-1: the first index given, or
  ## none); it is scrolled into view when it is valid. Single mode keeps only
  ## the first index. An empty list clears the selection.
  let v = lv.fVer
  let sn = lv.snap()
  var s = initIndexSet()
  var first = -1
  for i in indices:
    if i >= 0 and i < lv.count:
      if first < 0: first = i
      if not lv.fMulti and s.len == 1: break
      s.incl i
  if s != lv.fSel:
    lv.fSel = s
    lv.touch()
  var f = focus
  if f < 0 or f >= lv.count: f = first
  lv.setFocusRow(f)
  lv.fAnchor = f
  if f >= 0: lv.makeVisible(f)
  lv.notify(v, sn)

proc setSelected*(lv: ListView, i: int, v: bool) =
  ## Single mode: selecting moves `itemIndex`; clearing clears it.
  if i < 0 or i >= lv.count: return
  if not lv.fMulti:
    if v: lv.itemIndex = i
    elif i == lv.fIndex: lv.itemIndex = -1
    return
  if v == (i in lv.fSel): return
  let ver = lv.fVer
  let sn = lv.snap()
  if v: lv.fSel.incl i else: lv.fSel.excl i
  lv.touch()
  lv.notify(ver, sn)

proc `selected=`*(it: ListItem, v: bool) =
  if it.fView != nil: it.fView.setSelected(it.fIndex, v)

proc clearSelection*(lv: ListView) =
  if lv.fSel.len == 0: return
  let v = lv.fVer
  let sn = lv.snap()
  lv.fSel.clear()
  lv.touch()
  lv.notify(v, sn)

proc selectAll*(lv: ListView) =
  ## Multi-select only.
  if not lv.fMulti or lv.count == 0: return
  let v = lv.fVer
  let sn = lv.snap()
  lv.selectRange(0, lv.count - 1)
  lv.notify(v, sn)

proc `multiSelect=`*(lv: ListView, v: bool) =
  if v == lv.fMulti: return
  let ver = lv.fVer
  let sn = lv.snap()
  if not v: lv.stopBand(restore = false)
  lv.fMulti = v
  if not v:
    # single mode: the focused item is the selection (else the first selected)
    if lv.fIndex < 0 and lv.fSel.len > 0:
      lv.setFocusRow(lv.fSel.first)
      lv.fAnchor = lv.fIndex
    lv.selectOnly(lv.fIndex)
  lv.invalidate()
  lv.notify(ver, sn)

proc `extendedSelect=`*(lv: ListView, v: bool) = lv.fExtended = v

# ------------------------------------------------------------------ checks

proc setChecked*(lv: ListView, i: int, v: bool) =
  ## Sets the check state of item `i` from code (no event).
  if i < 0 or i >= lv.count: return
  if lv.fOwnerData:
    if v: lv.fChecks.incl i else: lv.fChecks.excl i
  else:
    lv.fItems[i].fChecked = v
  lv.invalidate()

proc `checked=`*(it: ListItem, v: bool) =
  if it.fView == nil: it.fChecked = v
  elif it.fScratch: it.fView.setChecked(it.fIndex, v)
  else:
    it.fChecked = v
    it.fView.invalidate()

proc toggleCheck*(lv: ListView, i: int) =
  ## The user toggles the check box of item `i` (fires `onItemChecked`).
  if i < 0 or i >= lv.count: return
  lv.setChecked(i, not lv.itemChecked(i))
  if lv.onItemChecked != nil: lv.onItemChecked(lv, lv.getItem(i))

# ------------------------------------------------------------------- items

proc endEdit*(lv: ListView, cancel = false)

proc renumber(lv: ListView, from0 = 0) =
  for i in from0 ..< lv.fItems.len: lv.fItems[i].fIndex = i

proc shiftIndices(lv: ListView, at, delta: int) =
  ## Indices >= `at` move by `delta` (selection, focus, anchor).
  lv.fSel.shift(at, delta)
  if lv.fIndex >= at: lv.fIndex += delta
  if lv.fAnchor >= at: lv.fAnchor += delta
  if lv.fEditIdx >= at: lv.fEditIdx += delta
  if lv.fDownIdx >= at: lv.fDownIdx += delta
  if lv.fSlowIdx >= at: lv.fSlowIdx += delta
  if lv.fDeferSelectIdx >= at: lv.fDeferSelectIdx += delta
  lv.fDropTarget = -1
  lv.fHot = -1

proc insertItem(lv: ListView, index: int, caption: string,
                sub: openArray[string]): ListItem =
  if lv.fOwnerData: return nil
  lv.dismissHint()
  lv.clearCustomDrawCache()
  let i = min(max(index, 0), lv.fItems.len)
  result = ListItem(fView: lv, fIndex: i, fCaption: caption, imageIndex: -1,
                    subItems: @sub)
  lv.shiftIndices(i, 1)
  lv.fItems.insert(result, i)
  lv.renumber(i + 1)
  lv.refresh()
  lv.layoutEdit()                        # the edited item may have moved
  lv.hotUpdate()

proc deleteItem(lv: ListView, i: int) =
  if lv.fOwnerData or i < 0 or i >= lv.fItems.len: return
  lv.dismissHint()
  lv.clearCustomDrawCache()
  lv.stopBand(restore = false)
  if lv.fEditIdx >= 0: lv.endEdit(cancel = true)   # no edit on a vanishing item
  let v = lv.fVer
  let wasSel = i in lv.fSel
  # decide about item i BEFORE the later indices shift down onto it
  let wasFocus = lv.fIndex == i
  let wasAnchor = lv.fAnchor == i
  if lv.fDownIdx == i: lv.fDownIdx = -1
  if lv.fSlowIdx == i: lv.fSlowIdx = -1
  if lv.fDeferSelectIdx == i: lv.fDeferSelectIdx = -1
  let removed = lv.fItems[i]
  lv.fSel.excl i
  lv.shiftIndices(i + 1, -1)
  if wasFocus: lv.fIndex = -1
  if wasAnchor: lv.fAnchor = -1
  removed.fView = nil
  lv.fItems.delete(i)
  lv.renumber(i)
  if wasSel or wasFocus: lv.touch()
  lv.refresh()
  lv.scrollBy(0, 0)
  lv.hotUpdate()
  if wasSel and lv.onSelectItem != nil: lv.onSelectItem(lv, removed, false)
  if wasSel and lv.onSelectionChanged != nil:
    lv.onSelectionChanged(lv, [], [i])   # later indices shift down: not reported
  lv.notify(v, SelSnap())

proc clearItems(lv: ListView) =
  lv.dismissHint()
  lv.clearCustomDrawCache()
  lv.cancelGestures()
  if lv.fEditIdx >= 0: lv.endEdit(cancel = true)
  let v = lv.fVer
  let had = lv.fSel.len > 0 or lv.fIndex >= 0
  var removedIdx: seq[int]
  var removedItems: seq[ListItem]
  if lv.fSel.len > 0 and (lv.onSelectItem != nil or lv.onSelectionChanged != nil):
    removedIdx = lv.selectedIndices
    if lv.onSelectItem != nil:
      for i in removedIdx: removedItems.add lv.bareItem(i)
  for it in lv.fItems: it.fView = nil
  lv.fItems.setLen(0)
  lv.fCount = 0
  lv.fSel.clear()
  lv.fChecks.clear()
  lv.fIndex = -1
  lv.fAnchor = -1
  lv.fHot = -1
  lv.fEditIdx = -1
  lv.fDownIdx = -1
  lv.fSlowIdx = -1
  lv.fDropTarget = -1
  if had: lv.touch()
  lv.refresh()
  lv.scrollTo(0, 0)
  if removedItems.len > 0 and lv.onSelectItem != nil:
    for it in removedItems: lv.onSelectItem(lv, it, false)
  if removedIdx.len > 0 and lv.onSelectionChanged != nil:
    lv.onSelectionChanged(lv, [], removedIdx)
  lv.notify(v, SelSnap())

func items*(lv: ListView): ListItems = ListItems(lv: lv)
proc count*(l: ListItems): int = l.lv.count
proc len*(l: ListItems): int = l.lv.count
proc add*(l: ListItems, caption: string, sub: varargs[string]): ListItem {.discardable.} =
  l.lv.insertItem(l.lv.fItems.len, caption, sub)
proc insert*(l: ListItems, index: int, caption: string,
             sub: varargs[string]): ListItem {.discardable.} =
  l.lv.insertItem(index, caption, sub)
proc delete*(l: ListItems, i: int) = l.lv.deleteItem i
proc clear*(l: ListItems) = l.lv.clearItems()
proc `[]`*(l: ListItems, i: int): ListItem = l.lv.getItem(i)
proc indexOf*(l: ListItems, caption: string): int =
  for i in 0 ..< l.lv.count:
    if l.lv.itemCaption(i) == caption: return i
  -1
iterator items*(l: ListItems): ListItem =
  for i in 0 ..< l.lv.count: yield l.lv.getItem(i)

proc delete*(it: ListItem) =
  ## Removes a (non-virtual) item from its view.
  if it.fView != nil and not it.fScratch: it.fView.deleteItem(it.fIndex)

proc `ownerData=`*(lv: ListView, v: bool) =
  if v == lv.fOwnerData: return
  lv.dismissHint()
  lv.clearCustomDrawCache()
  lv.clearItems()
  lv.fOwnerData = v
  lv.refresh()

proc `itemsCount=`*(lv: ListView, n: int) =
  ## Virtual mode: the number of items. Deselection handlers see the new
  ## count and selection. Removed items carry only their former index.
  lv.dismissHint()
  lv.clearCustomDrawCache()
  let newCount = max(n, 0)
  if not lv.fOwnerData:
    lv.fCount = newCount
  else:
    lv.stopBand(restore = false)
    if lv.fEditIdx >= newCount: lv.endEdit(cancel = true)
    if lv.fDeferSelectIdx >= newCount: lv.fDeferSelectIdx = -1
    let v = lv.fVer
    let sn = lv.snap()
    let oldLen = lv.fSel.len
    lv.fSel.truncate(newCount)
    var changed = oldLen != lv.fSel.len
    lv.fCount = newCount
    var drop: seq[int]
    for j in lv.fChecks:
      if j >= lv.fCount: drop.add j
    for j in drop: lv.fChecks.excl j
    if lv.fIndex >= lv.fCount:
      lv.fIndex = -1
      changed = true
    if lv.fAnchor >= lv.fCount: lv.fAnchor = -1
    if changed: lv.touch()
    lv.refresh()
    lv.scrollBy(0, 0)
    lv.notify(v, sn)

proc sortItems*(lv: ListView, cmp: proc(a, b: ListItem): int) =
  ## Stable sort of the (non-virtual) items; selection, focus and anchor stay
  ## attached to their items. Virtual mode: sort your data and call
  ## `refreshData`.
  if lv.fOwnerData or lv.fItems.len < 2: return
  lv.dismissHint()
  lv.clearCustomDrawCache()
  lv.stopBand(restore = false)
  let old = lv.fItems
  var order = newSeq[int](old.len)
  for i in 0 ..< order.len: order[i] = i
  order.sort(proc(a, b: int): int =
    result = cmp(old[a], old[b])
    if result == 0: result = system.cmp(a, b))
  var pos = newSeq[int](order.len)            # old index -> new index
  for n, o in order:
    pos[o] = n
    lv.fItems[n] = old[o]
  lv.renumber()
  lv.fSel = lv.fSel.remapped(pos)
  if lv.fIndex >= 0: lv.fIndex = pos[lv.fIndex]
  if lv.fAnchor >= 0: lv.fAnchor = pos[lv.fAnchor]
  if lv.fEditIdx >= 0: lv.fEditIdx = pos[lv.fEditIdx]
  if lv.fDownIdx >= 0: lv.fDownIdx = pos[lv.fDownIdx]
  if lv.fSlowIdx >= 0: lv.fSlowIdx = pos[lv.fSlowIdx]
  if lv.fDeferSelectIdx >= 0: lv.fDeferSelectIdx = pos[lv.fDeferSelectIdx]
  lv.fHot = -1
  lv.invalidate()
  if lv.fIndex >= 0: lv.makeVisible(lv.fIndex)
  lv.layoutEdit()                        # the edited item moved with the sort

proc `sortColumn=`*(lv: ListView, v: int) =
  lv.fSortCol = v
  lv.invalidate()
proc `sortOrder=`*(lv: ListView, v: SortOrder) =
  lv.fSortOrder = v
  lv.invalidate()

proc columnText*(it: ListItem, col: int): string =
  ## Column 0 = caption, k = `subItems[k - 1]`.
  if col <= 0: it.fCaption
  elif col - 1 < it.subItems.len: it.subItems[col - 1]
  else: ""

proc sortByColumn*(lv: ListView, col: int, order = soAscending) =
  ## Sorts the items by the text of a column (case-insensitive) and shows the
  ## sort arrow on it. A convenience for `onColumnClick`.
  lv.fSortCol = col
  lv.fSortOrder = order
  lv.sortItems(proc(a, b: ListItem): int =
    result = cmpIgnoreCase(a.columnText(col), b.columnText(col))
    if order == soDescending: result = -result)

# ----------------------------------------------------------------- columns

func columns*(lv: ListView): ListColumns = ListColumns(lv: lv)
proc count*(l: ListColumns): int = l.lv.fColumns.len
proc len*(l: ListColumns): int = l.lv.fColumns.len
proc `[]`*(l: ListColumns, i: int): ListColumn =
  if i in 0 ..< l.lv.fColumns.len: l.lv.fColumns[i] else: nil
proc add*(l: ListColumns, caption = "", width = DefaultColumnWidth,
          alignment = taLeft): ListColumn {.discardable.} =
  result = ListColumn(fView: l.lv, fCaption: caption, minWidth: 20,
                      alignment: alignment, resizable: true)
  result.fWidth = max(width, 20)
  l.lv.dismissHint()
  l.lv.clearCustomDrawCache()
  l.lv.fColumns.add result
  if l.lv.fColOrder.len > 0: l.lv.fColOrder.add l.lv.fColumns.len - 1
  l.lv.refresh()
proc delete*(l: ListColumns, i: int) =
  if i in 0 ..< l.lv.fColumns.len:
    l.lv.dismissHint()
    l.lv.clearCustomDrawCache()
    l.lv.cancelColDrag()
    l.lv.fResizeCol = -1
    l.lv.fHdrHot = -1
    l.lv.fColumns[i].fView = nil
    l.lv.fColumns.delete(i)
    if l.lv.fColOrder.len > 0:
      var next: seq[int] = @[]
      for k in l.lv.fColOrder:
        if k == i: continue
        next.add(if k > i: k - 1 else: k)
      l.lv.fColOrder = next
    if l.lv.fSortCol == i: l.lv.fSortCol = -1
    elif l.lv.fSortCol > i: dec l.lv.fSortCol
    l.lv.refresh()
proc move*(l: ListColumns, from0, to0: int) =
  ## Moves column `from0` to index `to0` (the sort column follows). The
  ## cells of the stored items move with it (caption = column 0, `subItems[k]`
  ## = column k + 1), so the text stays under its header. In virtual mode
  ## (`ownerData`) `onData` fills the cells: it must follow the new order.
  let n = l.lv.fColumns.len
  if from0 notin 0 ..< n or to0 notin 0 ..< n or from0 == to0: return
  l.lv.dismissHint()
  l.lv.clearCustomDrawCache()
  l.lv.cancelColDrag()
  l.lv.fResizeCol = -1
  l.lv.fHdrHot = -1
  if not l.lv.fOwnerData:
    for it in l.lv.fItems:
      var cells = newSeq[string](n)
      for k in 0 ..< n: cells[k] = it.columnText(k)
      let c = cells[from0]
      cells.delete(from0)
      cells.insert(c, to0)
      it.fCaption = cells[0]
      let tail = if it.subItems.len > n - 1: it.subItems[n - 1 .. ^1] else: @[]
      it.subItems = cells[1 .. ^1] & tail      # cells beyond the columns stay put
  let sc = if l.lv.fSortCol >= 0 and l.lv.fSortCol < n: l.lv.fColumns[l.lv.fSortCol] else: nil
  let c = l.lv.fColumns[from0]
  l.lv.fColumns.delete(from0)
  l.lv.fColumns.insert(c, to0)
  if sc != nil: l.lv.fSortCol = l.lv.fColumns.find(sc)
  l.lv.fColOrder.setLen(0)
  l.lv.refresh()
proc autoFitColumn*(lv: ListView, index: int) =
  ## Sizes column `index` to fit its header caption and cell texts, clamped to
  ## `minWidth` (at least 20) and `maxWidth` (when > 0). Disables `stretch` on
  ## that column so the fitted width is kept.
  ##
  ## With `ownerData` or more than 500 rows, only the visible rows plus a
  ## bounded margin of 50 rows on each side are measured to keep it fast.
  if index < 0 or index >= lv.fColumns.len: return
  let col = lv.fColumns[index]
  let sortExtra = if index == lv.fSortCol and lv.fSortOrder != soNone: 14'f32 else: 0'f32
  var w = ceil(lv.textWidth(col.fCaption, lv.font.bold)) + 2 * PadX + sortExtra
  let n = lv.count
  if n > 0:
    var lo = 0
    var hi = n
    if lv.fOwnerData or n > MaxAutoFitRows:
      let (first, last) = lv.rowRange
      if last > first:
        lo = max(first - AutoFitMargin, 0)
        hi = min(last + AutoFitMargin, n)
      else:
        lo = 0
        hi = min(n, AutoFitMargin * 2)
    var extra = 2 * PadX
    if index == 0:
      if lv.fCheckboxes: extra += CheckSize + 4
      if lv.fSmall.list != nil: extra += lv.fSmall.list.width + 4
    for i in lo ..< hi:
      let item = lv.getItem(i)
      if item == nil: continue
      let text = if index == 0: item.fCaption else: item.columnText(index)
      if text.len > 0:
        w = max(w, ceil(lv.textWidth(text, lv.font)) + extra)
  col.fStretch = false
  let minW = max(col.minWidth, 20'f32)
  w = max(w, minW)
  if col.maxWidth > 0: w = min(w, col.maxWidth)
  col.width = w

proc clear*(l: ListColumns) =
  l.lv.dismissHint()
  l.lv.clearCustomDrawCache()
  l.lv.cancelColDrag()
  l.lv.fResizeCol = -1
  l.lv.fHdrHot = -1
  for c in l.lv.fColumns: c.fView = nil
  l.lv.fColumns.setLen(0)
  l.lv.fColOrder.setLen(0)
  l.lv.fSortCol = -1
  l.lv.refresh()
iterator items*(l: ListColumns): ListColumn =
  for c in l.lv.fColumns: yield c

# ---------------------------------------------------------- property setters

proc `viewStyle=`*(lv: ListView, v: ListViewStyle) =
  lv.dismissHint()
  lv.clearCustomDrawCache()
  lv.cancelGestures()
  if lv.fEditIdx >= 0: lv.endEdit(cancel = true)
  lv.fStyle = v
  case v
  of vsReport:
    lv.hScrollMode = sbmAuto
    lv.vScrollMode = sbmAuto
  of vsIcon, vsSmallIcon:
    lv.hScrollMode = sbmNever
    lv.vScrollMode = sbmAuto
  of vsList:
    lv.hScrollMode = sbmAuto
    lv.vScrollMode = sbmNever
  lv.scrollTo(0, 0)
  lv.refresh()
  if lv.fIndex >= 0: lv.makeVisible(lv.fIndex)

proc `smallImages=`*(lv: ListView, v: ImageList) =
  lv.fSmall.attach(v, proc() =
    lv.refresh()
    lv.invalidate())
  lv.refresh()
proc `largeImages=`*(lv: ListView, v: ImageList) =
  lv.fLarge.attach(v, proc() =
    lv.refresh()
    lv.invalidate())
  lv.refresh()
method releaseResources*(lv: ListView) =
  lv.dismissHint()
  if lv.fClient != nil:
    lv.fClient.source.removeClient(lv.fClient)
    lv.fClient = nil
  lv.fSlow.free()
  lv.fDragScroll.free()
  lv.smallImages = nil
  lv.largeImages = nil
  procCall releaseResources(ScrollingControl(lv))
proc `itemHeight=`*(lv: ListView, v: float32) =
  lv.dismissHint()
  lv.fItemHeight = max(v, 0)
  lv.refresh()
proc `cellWidth=`*(lv: ListView, v: float32) =
  lv.dismissHint()
  lv.fCellW = max(v, 0)
  lv.refresh()
proc `showHeader=`*(lv: ListView, v: bool) =
  if v == lv.fShowHeader: return
  lv.fShowHeader = v
  if not v:
    lv.cancelColDrag()
    lv.fHdrHot = -1
    lv.fResizeCol = -1
    if lv.cursor == crSizeWE: lv.cursor = crDefault
  lv.refresh()
proc `gridLines=`*(lv: ListView, v: bool) = lv.fGridLines = v; lv.invalidate()
proc `rowSelect=`*(lv: ListView, v: bool) = lv.fRowSelect = v; lv.invalidate()
proc `hotTrack=`*(lv: ListView, v: bool) = lv.fHotTrack = v; lv.invalidate()
proc `checkboxes=`*(lv: ListView, v: bool) = lv.fCheckboxes = v; lv.invalidate()

# ----------------------------------------------------------------- editing

proc layoutEdit(lv: ListView) =
  if lv.fEditIdx < 0 or lv.fEditor.edit == nil: return
  let r = lv.captionRect(lv.fEditIdx)
  let ih = lv.itemHeight
  let vp = lv.viewport
  var x = r.x - 3
  var w = max(r.w + 6, 80)
  var y = r.y
  var h = ih
  case lv.fStyle
  of vsIcon:
    x = r.x - 2
    w = r.w + 4
  of vsReport:
    y = r.y
    h = r.h
    w = max(w, 80)
    # keep inside the first column when it is wide enough
    if lv.fColumns.len > 0:
      let right = lv.columnLeft(0) + lv.fColumns[0].fWidth
      w = max(min(w, right - x), 40)
  else:
    y = r.y + (r.h - ih) / 2
  w = min(w, max(vp.right - x, 40))
  # clipped to the viewport (below the header, inside the bars); a fully
  # hidden editor waits off screen, like the grid's
  let vis = rectF(x, y, w, h).intersect(vp)
  if vis.isEmpty: lv.fEditor.edit.setBounds(-100, -100, 1, 1)
  else: lv.fEditor.edit.setBounds(vis.x, vis.y, vis.w, vis.h)

proc endEdit*(lv: ListView, cancel = false) =
  ## Ends the in-place edit: commits (`onEdited`) unless `cancel`.
  if lv.fEditIdx < 0: return
  let i = lv.fEditIdx
  lv.fEditIdx = -1
  var txt = lv.fEditor.text
  lv.fEditor.hide(lv)
  if not cancel and i < lv.count:
    let item = lv.getItem(i)
    if lv.onEdited != nil: lv.onEdited(lv, item, txt)
    if not lv.fOwnerData: item.fCaption = txt
  lv.invalidate()

proc beginEdit*(lv: ListView, i: int): bool {.discardable.} =
  ## Starts editing the caption of item `i` (F2). False when read-only,
  ## vetoed by `onEditing` or out of range.
  if lv.fReadOnly or i < 0 or i >= lv.count or not lv.isEnabled: return false
  if lv.fEditIdx >= 0: lv.endEdit()
  let item = lv.getItem(i)
  var allow = true
  if lv.onEditing != nil: lv.onEditing(lv, item, allow)
  if not allow: return false
  lv.dismissHint()
  lv.makeVisible(i)
  lv.fEditor.ensure(lv, proc(cancel: bool) = lv.endEdit(cancel))
  lv.fEditIdx = i
  lv.layoutEdit()
  lv.fEditor.show(item.fCaption)
  lv.invalidate()
  true

proc `readOnly=`*(lv: ListView, v: bool) =
  lv.fReadOnly = v
  if v: lv.endEdit(cancel = true)

# ---------------------------------------------------------------- user input

proc cancelSlow(lv: ListView) =
  lv.fSlowIdx = -1
  lv.fSlow.cancel()

proc armSlow(lv: ListView, i: int) =
  lv.fSlowIdx = i
  lv.fSlow.arm(lv.slowClickDelay, proc() =
    let j = lv.fSlowIdx
    lv.fSlowIdx = -1
    if j >= 0 and j == lv.fIndex and lv.focused: lv.beginEdit(j))

method canFocus*(lv: ListView): bool = lv.isVisible and lv.isEnabled

method doMouseEnter*(lv: ListView) =
  lv.fMouseIn = true
  procCall doMouseEnter(Control(lv))

method doMouseLeave*(lv: ListView) =
  lv.fMouseIn = false
  lv.fHdrHot = -1
  if lv.fResizeCol < 0 and lv.cursor != crDefault: lv.cursor = crDefault
  lv.hotUpdate()
  lv.invalidate()
  procCall doMouseLeave(Control(lv))

proc setDropTarget(lv: ListView, idx: int) =
  if idx != lv.fDropTarget:
    lv.fDropTarget = idx
    lv.invalidate()

method dragStartsAt*(lv: ListView, x, y: float32): bool =
  let p = pointF(x, y)
  if lv.headerHeight > 0 and lv.headerRect.contains(p): return false
  let (i, part) = lv.hitTestAt(p)
  i >= 0 and part != lhCheck

method dragOver*(lv: ListView, source: Control, x, y: float32, state: DragState,
                 accept: var bool) =
  let wasDragging = dragSource() == source
  procCall dragOver(Control(lv), source, x, y, state, accept)
  if state == dsDragLeave or not accept or not lv.isVisible or
     (wasDragging and dragSource() != source):
    lv.setDropTarget(-1)
  else:
    lv.setDropTarget(lv.itemAt(pointF(x, y)))

method dragDrop*(lv: ListView, source: Control, x, y: float32) =
  try:
    procCall dragDrop(Control(lv), source, x, y)
  finally:
    lv.setDropTarget(-1)

proc stopBand(lv: ListView, restore = false) =
  if not lv.fBandPending and not lv.fBandActive: return
  let wasActive = lv.fBandActive
  lv.fBandPending = false
  lv.fBandActive = false
  lv.fDragScroll.stop()
  if restore and wasActive:
    let v = lv.fVer
    let sn = lv.snap()
    if lv.fSel != lv.fBandOrigSel:
      lv.fSel = lv.fBandOrigSel
      lv.touch()
    lv.setFocusRow(lv.fBandOrigIndex)
    lv.fAnchor = lv.fBandOrigAnchor
    lv.notify(v, sn)
  if wasActive: lv.invalidate()

proc bandRectContent(lv: ListView): RectF =
  let x0 = min(lv.fBandStart.x, lv.fBandCur.x)
  let y0 = min(lv.fBandStart.y, lv.fBandCur.y)
  let x1 = max(lv.fBandStart.x, lv.fBandCur.x)
  let y1 = max(lv.fBandStart.y, lv.fBandCur.y)
  rectF(x0, y0, x1 - x0, y1 - y0)

proc updateBandSelection(lv: ListView) =
  let n = lv.count
  let b = lv.bandRectContent()
  var touched = initIndexSet()
  if n > 0:
    case lv.fStyle
    of vsReport:
      let ih = float64(lv.itemHeight)
      let rowA = max(int(floor(float64(b.y) / ih)), 0)
      let rowB = min(int(ceil(float64(b.bottom) / ih)) - 1, n - 1)
      var hOverlap = true
      if not lv.fRowSelect and lv.fColumns.len > 0:
        var col0Left = 0'f32
        for d in 0 ..< lv.fColumns.len:
          let k = lv.displayCol(d)
          if k == 0: break
          col0Left += lv.fColumns[k].fWidth
        let col0Right = col0Left + lv.fColumns[0].fWidth
        hOverlap = b.right >= col0Left and b.x <= col0Right
      if hOverlap and rowA <= rowB:
        touched.inclRange(rowA, rowB)
    of vsIcon, vsSmallIcon:
      let cw = float64(lv.cellW)
      let ch = float64(lv.cellH)
      let per = max(lv.fPer, 1)
      let rows = (n + per - 1) div per
      let r0 = max(int(floor(float64(b.y) / ch)), 0)
      let r1 = min(int(ceil(float64(b.bottom) / ch)), rows)
      let c0 = max(int(floor(float64(b.x) / cw)), 0)
      let c1 = min(int(ceil(float64(b.right) / cw)), per)
      if c0 == 0 and c1 == per and r0 < r1:
        let hi = min(r1 * per - 1, n - 1)
        if r0 * per <= hi: touched.inclRange(r0 * per, hi)
      else:
        for rr in r0 ..< r1:
          let lo = rr * per + c0
          let hi = min(rr * per + c1 - 1, n - 1)
          if lo <= hi: touched.inclRange(lo, hi)
    of vsList:
      let cw = float64(lv.cellW)
      let ch = float64(lv.cellH)
      let rpc = max(lv.fRpc, 1)
      let cols = (n + rpc - 1) div rpc
      let c0 = max(int(floor(float64(b.x) / cw)), 0)
      let c1 = min(int(ceil(float64(b.right) / cw)), cols)
      let r0 = max(int(floor(float64(b.y) / ch)), 0)
      let r1 = min(int(ceil(float64(b.bottom) / ch)), rpc)
      if r0 == 0 and r1 == rpc and c0 < c1:
        let hi = min(c1 * rpc - 1, n - 1)
        if c0 * rpc <= hi: touched.inclRange(c0 * rpc, hi)
      else:
        for cc in c0 ..< c1:
          let lo = cc * rpc + r0
          let hi = min(cc * rpc + r1 - 1, n - 1)
          if lo <= hi: touched.inclRange(lo, hi)
  var nextSel: IndexSet
  if ssCtrl in lv.fBandShift:
    nextSel = lv.fBandOrigSel.symDiff(touched)
  elif ssShift in lv.fBandShift:
    nextSel = lv.fBandOrigSel.union(touched)
  else:
    nextSel = touched
  let v = lv.fVer
  let sn = lv.snap()
  if nextSel != lv.fSel:
    lv.fSel = nextSel
    lv.touch()
  lv.notify(v, sn)

proc applyClick(lv: ListView, i: int, shift: ShiftState) =
  if lv.fSel.clickSelect(lv.fAnchor, i, lv.fMulti, lv.fExtended, shift):
    lv.touch()
  lv.setFocusRow(i)

method doMouseDown*(lv: ListView, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  lv.cancelSlow()
  lv.dismissHint()
  lv.fDownIdx = -1
  lv.fDeferSelectIdx = -1
  lv.fMouseX = x
  lv.fMouseY = y
  if button == mbRight:
    # the item under the pointer becomes the selection unless it is selected
    let (i, part) = lv.hitTestAt(pointF(x, y))
    if i >= 0 and part != lhCheck and not lv.selected(i):
      let v = lv.fVer
      let sn = lv.snap()
      lv.applyClick(i, {})
      lv.makeVisible(i)
      lv.notify(v, sn)
  if button == mbLeft:
    let p = pointF(x, y)
    let hb = lv.columnBorderAt(p)
    if hb >= 0:
      if ssDouble in shift:
        let before = lv.fColumns[hb].fWidth
        lv.autoFitColumn(hb)
        if lv.fColumns[hb].fWidth != before and lv.onColumnResize != nil:
          lv.onColumnResize(lv, lv.fColumns[hb])
      else:
        lv.fResizeCol = hb
        lv.fResizeX0 = x
        lv.fResizeW0 = lv.fColumns[hb].fWidth
    elif lv.headerHeight > 0 and lv.headerRect.contains(p):
      lv.fHdrDown = lv.columnAt(p)
      lv.fHdrDownX = x
      lv.invalidate()
    else:
      let (i, part) = lv.hitTestAt(p)
      if i >= 0:
        lv.fDownIdx = i
        if part == lhCheck:
          lv.toggleCheck(i)
        elif lv.dragMode == dmAutomatic and lv.fMulti and lv.selected(i) and
             (not lv.fExtended or lv.fSel.len > 1) and
             shift * {ssShift, ssCtrl, ssDouble} == {}:
          # Keep multi-selection until mouse-up without a drag (Windows convention).
          lv.fDeferSelectIdx = i
          lv.fDragging = false
        else:
          let v = lv.fVer
          let sn = lv.snap()
          let wasOnly = i == lv.fIndex and lv.fSel.len == 1 and part == lhLabel and
                        shift * {ssShift, ssCtrl, ssDouble} == {}
          lv.applyClick(i, shift)
          # drag-select only after a plain click (Ctrl / Shift-click do not)
          lv.fDragging = lv.fMulti and lv.fExtended and
                         shift * {ssShift, ssCtrl} == {}
          lv.makeVisible(i)
          lv.notify(v, sn)
          if wasOnly and not lv.fReadOnly: lv.armSlow(i)
      elif lv.fMulti and lv.viewport.contains(p):
        let cp = pointF(float32(float64(x - lv.viewport.x) + lv.scrollPosX),
                        float32(float64(y - lv.viewport.y) + lv.scrollPosY))
        lv.fBandPending = true
        lv.fBandActive = false
        lv.fBandStart = cp
        lv.fBandCur = cp
        lv.fBandShift = shift
        lv.fBandOrigSel = lv.fSel
        lv.fBandOrigIndex = lv.fIndex
        lv.fBandOrigAnchor = lv.fAnchor
  procCall doMouseDown(Control(lv), button, shift, x, y)

proc stopDrag(lv: ListView) =
  lv.fDragging = false
  lv.fDragScroll.stop()

proc cancelColDrag(lv: ListView) =
  if lv.fColDragging or lv.fHdrDown >= 0:
    lv.fColDragging = false
    lv.fColDragIdx = -1
    lv.fColDropDisp = -1
    lv.fHdrDown = -1
    lv.fDragScroll.stop()
    lv.invalidate()

proc cancelGestures(lv: ListView) =
  lv.fDeferSelectIdx = -1
  lv.stopDrag()
  lv.stopBand(restore = false)
  lv.cancelColDrag()
  if lv.fResizeCol >= 0:
    lv.fResizeCol = -1
    lv.cursor = crDefault
    lv.invalidate()
  lv.cancelSlow()

proc dragExtend(lv: ListView) =
  ## Extends the drag selection to the item under (or nearest to) the pointer.
  let i = lv.dragTarget(pointF(lv.fMouseX, lv.fMouseY))
  if i >= 0 and i != lv.fIndex:
    let v = lv.fVer
    let sn = lv.snap()
    lv.selectRange(max(lv.fAnchor, 0), i)
    lv.setFocusRow(i)
    lv.makeVisible(i)
    lv.notify(v, sn)

proc dragScrollStep(lv: ListView) =
  ## One auto-scroll step toward the pointer that is held outside the items.
  let vp = lv.viewport
  if lv.fStyle == vsList:
    if lv.fMouseX < vp.x: lv.scrollBy(-lv.cellW, 0)
    elif lv.fMouseX >= vp.right: lv.scrollBy(lv.cellW, 0)
  else:
    let step = if lv.fStyle == vsReport: lv.itemHeight else: lv.cellH
    if lv.fMouseY < vp.y: lv.scrollBy(0, -step)
    elif lv.fMouseY >= vp.bottom: lv.scrollBy(0, step)

method doMouseMove*(lv: ListView, shift: ShiftState, x, y: float32) =
  lv.fMouseIn = true
  lv.fMouseX = x
  lv.fMouseY = y
  let p = pointF(x, y)
  if lv.fResizeCol >= lv.fColumns.len: lv.fResizeCol = -1   # a handler removed it
  if lv.fResizeCol >= 0:
    if ssLeft in shift:
      let c = lv.fColumns[lv.fResizeCol]
      let before = c.fWidth
      let nextW = lv.fResizeW0 + (x - lv.fResizeX0)
      if nextW != before: c.fStretch = false
      c.width = nextW
      if c.fWidth != before and lv.onColumnResize != nil: lv.onColumnResize(lv, c)
    else:
      lv.fResizeCol = -1
  elif lv.fHdrDown >= 0 and lv.fAllowColReorder and lv.fColumns.len > 1 and
       lv.headerHeight > 0:
    if ssLeft notin shift:
      lv.cancelColDrag()
    elif not lv.fColDragging:
      if abs(x - lv.fHdrDownX) >= 5'f32:
        lv.fColDragging = true
        lv.fColDragIdx = lv.fHdrDown
        lv.fColDropDisp = lv.colDropSlotAt(x)
        lv.invalidate()
    else:
      let vp = lv.viewport
      let slot = lv.colDropSlotAt(x)
      if slot != lv.fColDropDisp:
        lv.fColDropDisp = slot
        lv.invalidate()
      if x < vp.x + 16 or x > vp.right - 16:
        lv.fDragScroll.start(DragScrollMs, proc(): bool =
          if not lv.fColDragging: return false
          let vp = lv.viewport
          if lv.fMouseX < vp.x + 16: lv.scrollBy(-18, 0)
          elif lv.fMouseX > vp.right - 16: lv.scrollBy(18, 0)
          let ns = lv.colDropSlotAt(lv.fMouseX)
          if ns != lv.fColDropDisp:
            lv.fColDropDisp = ns
            lv.invalidate()
          true)
      else:
        lv.fDragScroll.stop()
  elif lv.fDragging and ssLeft in shift and lv.count > 0:
    lv.dragExtend()
    let vp = lv.viewport
    if x < vp.x or x >= vp.right or y < vp.y or y >= vp.bottom:
      lv.fDragScroll.start(DragScrollMs, proc(): bool =
        if not lv.fDragging: return false
        lv.dragScrollStep()
        lv.dragExtend()
        true)
    else:
      lv.fDragScroll.stop()
  elif lv.fDragging and ssLeft notin shift:
    lv.stopDrag()
  elif (lv.fBandPending or lv.fBandActive) and ssLeft in shift:
    let vp = lv.viewport
    let cp = pointF(float32(float64(x - vp.x) + lv.scrollPosX),
                    float32(float64(y - vp.y) + lv.scrollPosY))
    if lv.fBandPending and max(abs(cp.x - lv.fBandStart.x), abs(cp.y - lv.fBandStart.y)) >= 4'f32:
      lv.fBandPending = false
      lv.fBandActive = true
    if lv.fBandActive:
      lv.fBandCur = cp
      lv.updateBandSelection()
      if lv.fBandActive and (x < vp.x or x >= vp.right or y < vp.y or y >= vp.bottom):
        lv.fDragScroll.start(DragScrollMs, proc(): bool =
          if not lv.fBandActive: return false
          let vp = lv.viewport
          let stepY = if lv.fStyle == vsReport: lv.itemHeight else: lv.cellH
          var dx = 0'f32
          var dy = 0'f32
          if lv.fMouseX < vp.x: dx = -24
          elif lv.fMouseX >= vp.right: dx = 24
          if lv.fMouseY < vp.y: dy = -stepY
          elif lv.fMouseY >= vp.bottom: dy = stepY
          if dx != 0 or dy != 0: lv.scrollBy(dx, dy)
          lv.fBandCur = pointF(float32(float64(lv.fMouseX - vp.x) + lv.scrollPosX),
                               float32(float64(lv.fMouseY - vp.y) + lv.scrollPosY))
          lv.updateBandSelection()
          lv.invalidate()
          true)
      else:
        lv.fDragScroll.stop()
      lv.invalidate()
  elif lv.fBandPending or lv.fBandActive:
    lv.stopBand(restore = false)
  # header hover / cursor
  if lv.headerHeight > 0:
    let hot = if lv.fResizeCol >= 0 or lv.fColDragging: -1 else: lv.columnAt(p)
    if hot != lv.fHdrHot:
      lv.fHdrHot = hot
      lv.invalidate()
    let onBorder = lv.fResizeCol >= 0 or (not lv.fColDragging and lv.columnBorderAt(p) >= 0)
    let want = if onBorder: crSizeWE else: crDefault
    if lv.cursor != want: lv.cursor = want
  lv.hotUpdate()
  procCall doMouseMove(Control(lv), shift, x, y)

method doMouseUp*(lv: ListView, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft:
    let clickedEmpty = lv.fBandPending and not lv.fBandActive and
                       lv.fBandShift * {ssShift, ssCtrl} == {}
    let wasResizing = lv.fResizeCol >= 0
    lv.stopDrag()
    lv.stopBand(restore = false)
    lv.fResizeCol = -1
    if wasResizing:
      let onBorder = lv.headerHeight > 0 and lv.columnBorderAt(pointF(x, y)) >= 0
      let want = if onBorder: crSizeWE else: crDefault
      if lv.cursor != want: lv.cursor = want
    if clickedEmpty and lv.fSel.len > 0:
      lv.clearSelection()
    if lv.fDeferSelectIdx >= 0:
      let di = lv.fDeferSelectIdx
      lv.fDeferSelectIdx = -1
      if lv.itemAt(pointF(x, y)) == di:
        let v = lv.fVer
        let sn = lv.snap()
        lv.applyClick(di, {})
        lv.makeVisible(di)
        lv.notify(v, sn)
    if lv.fColDragging:
      let n = lv.fColumns.len
      let fromDisp = lv.colDisplayPos(lv.fColDragIdx)
      var toDisp = lv.fColDropDisp
      if toDisp > fromDisp: dec toDisp
      toDisp = min(max(toDisp, 0), max(n - 1, 0))
      lv.fColDragging = false
      lv.fColDragIdx = -1
      lv.fColDropDisp = -1
      lv.fHdrDown = -1
      if fromDisp >= 0 and toDisp != fromDisp and n > 1:
        lv.ensureColOrder()
        let moved = lv.fColOrder[fromDisp]
        lv.fColOrder.delete(fromDisp)
        lv.fColOrder.insert(moved, toDisp)
        lv.dismissHint()
        lv.clearCustomDrawCache()
        lv.invalidate()
        if lv.onColumnMoved != nil: lv.onColumnMoved(lv, fromDisp, toDisp)
      else:
        lv.invalidate()
    elif lv.fHdrDown >= 0:
      let down = lv.fHdrDown
      lv.fHdrDown = -1
      lv.invalidate()
      if lv.columnAt(pointF(x, y)) == down and down < lv.fColumns.len:
        lv.doColumnClick(lv.fColumns[down])
  procCall doMouseUp(Control(lv), button, shift, x, y)

method captureLost*(lv: ListView) =
  lv.cancelGestures()
  procCall captureLost(ScrollingControl(lv))

proc reportColumnAtX(lv: ListView, px: float32): int =
  if lv.fStyle != vsReport: return -1
  var x = lv.viewport.x - lv.scrollPos.x
  for d in 0 ..< lv.fColumns.len:
    let k = lv.displayCol(d)
    let w = lv.fColumns[k].fWidth
    if px >= x and px < x + w: return k
    x += w
  -1

method doDblClick*(lv: ListView) =
  lv.cancelSlow()
  procCall doDblClick(Control(lv))
  if lv.onItemDblClick != nil:
    let p = lv.lastMousePos
    if not (lv.headerHeight > 0 and lv.headerRect.contains(p)):
      let (i, part) = lv.hitTestAt(p)
      if i >= 0 and part != lhCheck: lv.onItemDblClick(lv, i, lv.reportColumnAtX(p.x))

proc moveFocus(lv: ListView, target: int, shift: ShiftState) =
  ## Keyboard navigation to item `target` (already clamped).
  let v = lv.fVer
  let sn = lv.snap()
  if lv.fSel.keySelect(lv.fAnchor, lv.fIndex, target, lv.fMulti, lv.fExtended,
                       shift):
    lv.touch()
  lv.setFocusRow(target)
  lv.makeVisible(target)
  lv.notify(v, sn)

proc typeAhead(lv: ListView, ch: char) =
  let i = lv.fType.search(ch, lv.fIndex, lv.count,
                          proc(i: int): string = lv.itemCaption(i))
  if i < 0: return
  let v = lv.fVer
  let sn = lv.snap()
  if lv.fMulti and not lv.fExtended: lv.setFocusRow(i)
  else:
    lv.selectOnly(i)
    lv.fAnchor = i
    lv.setFocusRow(i)
  lv.makeVisible(i)
  lv.notify(v, sn)

proc firstFullRow(lv: ListView): int =
  firstFullRowAt(lv.scrollPosY, lv.itemHeight)
proc lastFullRow(lv: ListView): int =
  lastFullRowAt(lv.scrollPosY, lv.viewport.h, lv.itemHeight, lv.count)

proc navTarget(lv: ListView, key: Key, cur: int): int =
  ## Target index of a navigation key; `NotNav` when `key` is not one.
  let n = lv.count
  result = NotNav
  if key == keyHome: return 0
  if key == keyEnd: return n - 1
  case lv.fStyle
  of vsReport:
    result = rowNavTarget(key, cur, n, lv.firstFullRow, lv.lastFullRow)
  of vsIcon, vsSmallIcon:
    let per = max(lv.fPer, 1)
    let rowsVisible = max(int(floor(lv.viewport.h / lv.cellH)), 1)
    if key == keyLeft: result = if cur < 0: 0 else: cur - 1
    elif key == keyRight: result = cur + 1
    elif key == keyUp:
      result = if cur < 0: 0 elif cur - per < 0: cur else: cur - per
    elif key == keyDown:
      if cur < 0: result = 0
      elif cur + per < n: result = cur + per
      elif cur div per < (n - 1) div per: result = n - 1     # partial last row
      else: result = cur
    elif key == keyPageDown: result = if cur < 0: 0 else: cur + per * rowsVisible
    elif key == keyPageUp: result = if cur < 0: 0 else: cur - per * rowsVisible
  of vsList:
    let rpc = max(lv.fRpc, 1)
    let colsVisible = max(int(floor(lv.viewport.w / lv.cellW)), 1)
    if key == keyUp: result = if cur < 0: 0 else: cur - 1
    elif key == keyDown: result = cur + 1
    elif key == keyLeft: result = if cur < 0: 0 elif cur - rpc < 0: cur else: cur - rpc
    elif key == keyRight:
      if cur < 0: result = 0
      elif cur + rpc < n: result = cur + rpc
      elif cur div rpc < (n - 1) div rpc: result = n - 1
      else: result = cur
    elif key == keyPageDown: result = if cur < 0: 0 else: cur + rpc * colsVisible
    elif key == keyPageUp: result = if cur < 0: 0 else: cur - rpc * colsVisible

method doKeyDown*(lv: ListView, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(lv), key, shift)
  if key == Key(0) or not lv.isEnabled or lv.fEditIdx >= 0: return
  if key == keyEscape and lv.fColDragging:
    key = Key(0)
    lv.cancelColDrag()
    return
  if key == keyEscape and lv.fBandActive:
    key = Key(0)
    lv.stopBand(restore = true)
    return
  lv.cancelSlow()
  if shift * {ssAlt} != {}: return
  let n = lv.count
  let target = lv.navTarget(key, lv.fIndex)
  if target != NotNav:
    key = Key(0)
    if n > 0: lv.moveFocus(min(max(target, 0), n - 1), shift)
    return
  if lv.fStyle == vsReport and (key == keyLeft or key == keyRight):
    lv.scrollBy(if key == keyLeft: -24 else: 24, 0)
    key = Key(0)
    return
  if key == keyF2 and lv.fIndex >= 0 and not lv.fReadOnly:
    key = Key(0)
    lv.beginEdit(lv.fIndex)
  elif key == keySpace and lv.fIndex >= 0 and (lv.fCheckboxes or
       (lv.fMulti and (ssCtrl in shift or not lv.fExtended))):
    key = Key(0)
    if lv.fMulti and (ssCtrl in shift or not lv.fCheckboxes):
      let v = lv.fVer
      let sn = lv.snap()
      lv.applyClick(lv.fIndex, {ssCtrl})
      lv.notify(v, sn)
    else:
      lv.toggleCheck(lv.fIndex)
  elif lv.fMulti and lv.fExtended and ssCtrl in shift and key == 'a'.key:
    key = Key(0)
    lv.selectAll()
  else:
    let ch = lv.fType.keyChar(key, shift)
    if ch != '\0':
      key = Key(0)
      lv.typeAhead(ch)

method doExit*(lv: ListView) =
  lv.cancelGestures()
  lv.dismissHint()
  lv.invalidate()
  procCall doExit(Control(lv))

# -------------------------------------------------------------------- paint

proc fitLines(c: Canvas, text: string, f: FontSpec, w, lineH: float32,
              maxLines: int): string =
  ## `text` cut with an ellipsis so that it wraps to at most `maxLines` lines.
  if text.len == 0: return text
  if c.measureText(text, f, w).h <= lineH * float32(maxLines) + 1: return text
  var lo = 0
  var hi = text.len
  while lo < hi:
    let mid = (lo + hi + 1) div 2
    var cut = mid
    while cut > 0 and cut < text.len and (uint8(text[cut]) and 0xC0) == 0x80: dec cut
    if c.measureText(text[0 ..< cut].strip(leading = false) & "…", f, w).h <=
       lineH * float32(maxLines) + 1: lo = mid
    else: hi = mid - 1
  var cut = lo
  while cut > 0 and cut < text.len and (uint8(text[cut]) and 0xC0) == 0x80: dec cut
  text[0 ..< cut].strip(leading = false) & "…"

proc stateOf(lv: ListView, i: int, focused, enabled: bool): ItemStates =
  if i in lv.fSel: result.incl isSelected
  if focused and i == lv.fIndex: result.incl isFocused
  if i == lv.fHot: result.incl isHot
  if not enabled: result.incl isDisabled

proc textColorOf(lv: ListView, st: ItemStates, focused: bool): Color =
  let t = lv.theme
  if isDisabled in st: t.textDisabled
  elif isSelected in st and focused: t.selectionText
  elif isSelected in st and not lv.ownColor: lv.ink(t, t.selectionInactive)
  else: lv.ink(t, lv.fieldFill(t, true))

proc subTextColor(lv: ListView, bg: Color): Color =
  ## Text of the other columns: softer than the item text.
  if lv.hasFontColor: mix(lv.font.color, bg, 0.25'f32)
  else: legible(lv.theme.textMuted, bg)

proc paintHeader(lv: ListView, c: Canvas) =
  let t = lv.theme
  let hr = lv.headerRect
  let vp = lv.viewport
  c.pushClip(hr)
  let bg = lv.fieldFill(t, true)
  let hbg = lv.headerFill(t, bg)
  c.fillRect(hr, hbg)
  var x = vp.x - lv.scrollPos.x
  var dropX = -1'f32
  for d in 0 ..< lv.fColumns.len:
    if lv.fColDragging and d == lv.fColDropDisp: dropX = x
    let k = lv.displayCol(d)
    let col = lv.fColumns[k]
    let cell = rectF(x, hr.y, col.fWidth, hr.h)
    x += col.fWidth
    if cell.right < vp.x or cell.x > vp.right: continue
    c.pushClip(rectF(vp.x, cell.y, vp.w, cell.h))
    let down = if lv.fColDragging: lv.fColDragIdx == k
               else: lv.fHdrDown == k and lv.columnAt(pointF(lv.fMouseX, lv.fMouseY)) == k
    c.drawHeaderCell(lv, cell, col.fCaption, col.alignment, hbg,
                     if down: hcPressed
                     elif lv.fHdrHot == k and lv.fHdrDown < 0: hcHot
                     else: hcNormal,
                     if k == lv.fSortCol: lv.fSortOrder else: soNone)
    c.popClip()
  if lv.fColDragging and lv.fColDropDisp == lv.fColumns.len: dropX = x
  if lv.fColDragging and dropX >= vp.x - 1 and dropX <= vp.right + 1:
    c.fillRect(rectF(dropX - 1, hr.y + 2, 2, max(hr.h - 4, 0)), t.accent)
  c.popClip()
  c.fillRect(rectF(hr.x, hr.bottom - 1, hr.w, 1), t.border)

proc drawCaptionAndIcon(lv: ListView, c: Canvas, item: ListItem, i: int,
                        cell: RectF, st: ItemStates, focused: bool,
                        rowTextColor: Color, align: HAlign) =
  ## Check box, icon and caption of an item (all view styles).
  let t = lv.theme
  let enabled = isDisabled notin st
  let cr = lv.checkRect(i)
  if cr.w > 0:
    drawCheckGlyph(c, cr, (if lv.itemChecked(i): cbChecked else: cbUnchecked), t, enabled)
  let ir = lv.iconRect(i)
  if ir.w > 0:
    let il = if lv.fStyle == vsIcon and lv.fLarge.list != nil: lv.fLarge.list else: lv.fSmall.list
    if il != nil: il.draw(c, item.imageIndex, ir.x, ir.y, enabled)
  let cap = lv.captionRectIn(i, cell)
  var f = lv.font
  if lv.fHotTrack and isHot in st: f = f.withStyle(f.style + {fsUnderline})
  if lv.fStyle == vsIcon:
    let txt = fitLines(c, item.fCaption, f, cap.w, lv.lineH, 2)
    c.textRect(txt, f, cap, rowTextColor, taCenter, vaTop, wrap = true)
  else:
    c.textRect(item.fCaption, f, cap, rowTextColor, align, vaCenter)

method paint*(lv: ListView, c: Canvas) =
  let t = lv.theme
  let enabled = lv.isEnabled
  let r = lv.clientRect
  let bg = lv.fieldFill(t, enabled)
  c.fillFrame(r, t, lv.fBorder, bg)
  let vp = lv.viewport
  let focused = lv.focused
  let rad = max(t.radius - 1, 2)
  let (first, last) = lv.rowRange
  let trackCustomItem = lv.onCustomDrawItem != nil
  let trackCustomSub = lv.onCustomDrawSubItem != nil
  if trackCustomItem: lv.fCustomDefaultRows.clear()
  if trackCustomSub: lv.fCustomDefaultCells.clear()
  c.pushClip(vp)
  var gridRows: seq[float32]
  for i in first ..< last:
    let item = lv.getItem(i)
    let st = lv.stateOf(i, focused, enabled)
    let cell = lv.itemRect(i)
    var box = rectF(cell.x + 2, cell.y + 1, cell.w - 4, cell.h - 2)
    if lv.fStyle == vsReport:
      if lv.fColumns.len > 0 and not lv.fRowSelect:
        box.x = lv.columnLeft(0) + 2
        box.w = lv.fColumns[0].fWidth - 4
    elif lv.fStyle == vsIcon:
      box = rectF(cell.x + 3, cell.y + 2, cell.w - 6, cell.h - 4)
    else:
      box = rectF(cell.x + 1, cell.y + 1, cell.w - 2, cell.h - 2)
    if isSelected in st:
      c.fillRoundRect(box, rad, if focused and enabled: t.selection
                                else: t.selectionInactive)
    elif isHot in st:
      c.fillRoundRect(box, rad, lv.rowHover(t, bg))
    if i == lv.fDropTarget:
      if isSelected notin st:
        c.fillRoundRect(box, rad, t.accent.withAlpha(32))
      c.strokeRoundRect(box, rad, t.accent, 2)
    elif isFocused in st and lv.fMulti:
      c.strokeRoundRect(box, rad, t.focusRing, 1)
    var def = true
    if lv.onCustomDrawItem != nil: lv.onCustomDrawItem(lv, c, item, cell, st, def)
    if lv.fStyle == vsReport and lv.fGridLines: gridRows.add cell.bottom - 1
    if not def: continue
    if trackCustomItem: lv.fCustomDefaultRows.incl i
    let col = lv.textColorOf(st, focused)
    if lv.fStyle != vsReport:
      lv.drawCaptionAndIcon(c, item, i, cell, st, focused, col, taLeft)
      continue
    # report: one cell per visible column
    if lv.fColumns.len == 0:
      lv.drawCaptionAndIcon(c, item, i, cell, st, focused, col, taLeft)
      continue
    var x = cell.x
    for d in 0 ..< lv.fColumns.len:
      let k = lv.displayCol(d)
      let column = lv.fColumns[k]
      let cr = rectF(x, cell.y, column.fWidth, cell.h)
      x += column.fWidth
      if cr.right < vp.x: continue
      if cr.x > vp.right: break
      var defCell = true
      if lv.onCustomDrawSubItem != nil:
        lv.onCustomDrawSubItem(lv, c, item, k, cr, st, defCell)
      if not defCell: continue
      if trackCustomSub: lv.fCustomDefaultCells.incl (i, k)
      if k == 0:
        let shiftCell = rectF(cr.x, cell.y, cr.w, cell.h)
        lv.drawCaptionAndIcon(c, item, i, shiftCell, st, focused, col, column.alignment)
      else:
        let tr = rectF(cr.x + PadX, cr.y, max(cr.w - 2 * PadX, 0), cr.h)
        let sc = if isDisabled in st: t.textDisabled
                 elif isSelected in st and focused: t.selectionText
                 else: lv.subTextColor(bg)
        c.textRect(item.columnText(k), lv.font, tr, sc, column.alignment, vaCenter)
  if lv.fStyle == vsReport and lv.fGridLines:
    let gc = t.border.withAlpha(150)
    for y in gridRows: c.fillRect(rectF(vp.x, y, vp.w, 1), gc)
    var x = vp.x - lv.scrollPos.x
    for d in 0 ..< lv.fColumns.len:
      x += lv.fColumns[lv.displayCol(d)].fWidth
      if x >= vp.x and x <= vp.right: c.fillRect(rectF(x - 1, vp.y, 1, vp.h), gc)
  if lv.fBandActive:
    let b = lv.bandRectContent()
    let bx = vp.x + float32(float64(b.x) - lv.scrollPosX)
    let by = vp.y + float32(float64(b.y) - lv.scrollPosY)
    let br = rectF(bx, by, b.w, b.h)
    c.fillRect(br, t.accent.withAlpha(45))
    c.frameRect(br, t.accent.withAlpha(200), 1)
  c.popClip()
  if lv.fStyle == vsReport and lv.headerHeight > 0: lv.paintHeader(c)
  let ring = focused
  c.strokeFrame(r, t, lv.fBorder, if ring: t.focusRing else: t.borderStrong,
                    if ring: t.focusRingWidth else: t.borderWidth)
  procCall paint(Control(lv), c)

# -------------------------------------------------------------------- init

func borderStyle*(x: ListView): BorderStyle = x.fBorder
proc `borderStyle=`*(x: ListView, v: BorderStyle) =
  ## `bsSingle` (default): the usual border and focus ring; `bsNone`: none,
  ## so the control can sit flush in a panel.
  if v == x.fBorder: return
  x.fBorder = v
  x.invalidate()

# --------------------------------------------------------------- data source

proc followIndex(lv: ListView) =
  if lv.fDataSync or lv.fIndex == lv.fClient.source.index: return
  lv.fDataSync = true
  try: lv.itemIndex = lv.fClient.source.index
  finally: lv.fDataSync = false

proc bindData(lv: ListView) =
  if not lv.hasData: return
  let s = lv.fClient.source
  let names = s.data.fieldNames()
  lv.fShowsData = true
  lv.fFieldIdx.setLen(0)
  if lv.fDataFields.len == 0:
    for i in 0 ..< names.len: lv.fFieldIdx.add i
  else:
    for name in lv.fDataFields:
      let f = s.fieldIndex(name)
      if f >= 0: lv.fFieldIdx.add f
  if lv.fColumns.len == 0:
    for f in lv.fFieldIdx: lv.columns.add names[f]
  lv.ownerData = true
  let was = lv.fDataSync
  lv.fDataSync = true
  try: lv.itemsCount = s.count
  finally: lv.fDataSync = was
  lv.refreshData()
  lv.followIndex()

proc dropData(lv: ListView) =
  ## The rows that were shown are gone.
  lv.fFieldIdx.setLen(0)
  if not lv.fShowsData: return
  lv.fShowsData = false
  lv.itemsCount = 0

proc shiftRows(lv: ListView, row: int, inserted: bool) =
  ## The other rows of a multiple selection, and the checks, stay with their data.
  ## A selected row that is gone is told first, as in `itemsCount=`.
  let first = if inserted: row else: row + 1
  let delta = if inserted: 1 else: -1
  if not inserted:
    if row in lv.fSel:
      if lv.onSelectItem != nil: lv.onSelectItem(lv, lv.bareItem(row), false)
      lv.fSel.excl row
      lv.touch()
      if lv.onSelectionChanged != nil: lv.onSelectionChanged(lv, [], [row])
    lv.fChecks.excl row
    if lv.fIndex == row: lv.fIndex = -1            # `followIndex` sets it again
    if lv.fAnchor == row: lv.fAnchor = -1
    if lv.fEditIdx == row: lv.endEdit(cancel = true)
  lv.shiftIndices(first, delta)
  var checks = initHashSet[int]()
  for i in lv.fChecks: checks.incl(if i >= first: i + delta else: i)
  lv.fChecks = checks

method dataChanged(c: ListClient, change: DataChange, row: int) =
  let lv = c.view
  if not lv.hasData: lv.dropData()
  elif change == dcRow: lv.refreshData()
  else:
    var ver = lv.fVer
    var lost = false
    if change in {dcInserted, dcDeleted}:
      lv.shiftRows(row, change == dcInserted)
      if not lv.hasData: return                    # a handler took the source away
      lost = lv.fVer != ver
      # the other selected rows stay selected when the focused one is gone
      if lv.fMulti and lv.fIndex < 0 and lv.fSel.len > 0: lv.fIndex = lv.fClient.source.index
      lv.fToldIndex = lv.fIndex
      ver = lv.fVer
    lv.bindData()
    if lv.fEditIdx >= 0: lv.layoutEdit()
    if lost and lv.fVer == ver:                    # nobody has told yet
      lv.invalidate()
      if lv.onChange != nil: lv.onChange(lv)

method indexChanged(c: ListClient) =
  if c.view.hasData: c.view.followIndex()

method sourceFreed(c: ListClient) =
  c.view.fClient = nil
  c.source = nil
  c.view.dropData()

func dataSource*(lv: ListView): DataSource =
  if lv.fClient == nil: nil else: lv.fClient.source
proc `dataSource=`*(lv: ListView, s: DataSource) =
  ## Shows the rows of `s` without changing them. The focused row and `s.index`
  ## follow each other. `onData` still runs, for example for an image.
  if s == lv.dataSource: return
  if lv.fClient != nil: lv.fClient.source.removeClient(lv.fClient)
  lv.fClient = nil
  if s != nil:
    lv.fClient = ListClient(view: lv, source: s)
    s.addClient(lv.fClient)
  if not lv.hasData: lv.dropData()
  lv.bindData()

func dataFields*(lv: ListView): seq[string] = lv.fDataFields
proc `dataFields=`*(lv: ListView, names: seq[string]) =
  ## The field of each column; empty (default): all fields. A list without
  ## columns gets one per field.
  if names == lv.fDataFields: return
  lv.fDataFields = names
  lv.bindData()

proc initListView*(lv: ListView, owner: Component = nil) =
  lv.initScrollingControl(owner)
  lv.fBorder = bsSingle
  lv.setBounds(0, 0, 360, 220)
  lv.tabStop = true
  lv.fIndex = -1
  lv.fAnchor = -1
  lv.fHot = -1
  lv.fEditIdx = -1
  lv.fSlowIdx = -1
  lv.fDownIdx = -1
  lv.fDropTarget = -1
  lv.fDeferSelectIdx = -1
  lv.fHdrHot = -1
  lv.fHdrDown = -1
  lv.fResizeCol = -1
  lv.fColDragIdx = -1
  lv.fColDropDisp = -1
  lv.fSortCol = -1
  lv.fExtended = true
  lv.fShowHeader = true
  lv.fRowSelect = true
  lv.fStyle = vsIcon
  lv.fPer = 1
  lv.fRpc = 1
  lv.slowClickDelay = 600
  lv.fType = initTypeAhead()
  lv.fSel = initIndexSet()
  lv.fChecks = initHashSet[int]()
  lv.fCustomDefaultRows = initHashSet[int]()
  lv.fCustomDefaultCells = initHashSet[(int, int)]()
  lv.fShowClippedHints = true
  lv.padding = spacing(1)
  lv.viewStyle = vsReport

proc newListView*(parent: Container = nil, left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): ListView {.discardable.} =
  new result
  result.initListView(parent)
  result.placeControl(parent, left, top, width, height)

# --------------------------------------------------- design-time text form

proc itemLines*(lv: ListView): seq[string] =
  ## The items as text, one line per item: the caption, then the sub-items,
  ## separated by tab characters (what a form file stores for `items`). Empty
  ## in owner-data mode.
  result = @[]
  if lv.fOwnerData: return
  for i in 0 ..< lv.count:
    let it = lv.getItem(i)
    var line = it.caption
    for s in it.subItems: line.add '\t' & s
    result.add line

proc `itemLines=`*(lv: ListView, v: seq[string]) =
  ## Replaces all items by the lines of `v` (see `itemLines`).
  if lv.fOwnerData: return
  lv.items.clear()
  for l in v:
    let p = l.split('\t')
    lv.items.add(p[0], p[1 .. ^1])

proc itemImages*(lv: ListView): seq[string] =
  ## The `imageIndex` of each item as text (what a form file stores for
  ## `itemImages`); trailing "no image" entries are left out.
  if lv.fOwnerData: return
  var v: seq[int]
  for i in 0 ..< lv.count: v.add lv.getItem(i).imageIndex
  imageIndexLines(v)

proc `itemImages=`*(lv: ListView, v: seq[string]) =
  ## Sets the image index of every item from `v` (see `itemImages`); set it
  ## after the items.
  if lv.fOwnerData: return
  let idx = parseImageIndexLines(v, lv.count)
  for i in 0 ..< lv.count: lv.getItem(i).imageIndex = idx[i]
  lv.invalidate()

proc checkedItems*(lv: ListView): seq[string] =
  ## The indexes of the checked items as text (what a form file stores for
  ## `checkedItems`).
  if lv.fOwnerData: return
  var v: seq[int]
  for i in 0 ..< lv.count:
    if lv.itemChecked(i): v.add i
  indexLines(v)

proc `checkedItems=`*(lv: ListView, v: seq[string]) =
  ## Checks exactly the items whose index is listed in `v`; set it after the
  ## items.
  if lv.fOwnerData: return
  let idx = parseIndexLines(v, lv.count)
  for i in 0 ..< lv.count: lv.setChecked(i, i in idx)

# `loadForm` (dsl/formload) builds objects that are not `newT(parent: Container)`
# controls with `nfmMake(T, parent)`, found in the scope of the calling module.

proc nfmMake*(T: typedesc[ListColumn], parent: ListView): ListColumn =
  parent.columns.add()
