## `DrawGrid` and `StringGrid` (VCL TDrawGrid / TStringGrid): a scrolling table
## of cells with frozen header rows/columns.
##
## DrawGrid
## --------
## `colCount`, `rowCount`, `fixedCols`, `fixedRows` (header cells, frozen: they
## never scroll), `defaultColWidth` (64), `defaultRowHeight` (24) and sparse
## per-slot overrides (`colWidths[c] = 90`, `rowHeights[r] = 40`). Sizes live
## in `AxisSizes` (gridmodel.nim): a uniform fast path plus prefix sums over
## the overrides, so offsets cost O(log k) and only visible cells are ever
## drawn: 1,000,000 rows x 50 columns scroll like 20. Pixel positions are
## float32 (beyond ~700,000 rows of 24 px the scroll position is quantised to
## 2 px, invisible in practice).
##
## Cells are drawn by `onDrawCell(sender, canvas, col, row, rect, state)` after
## the grid painted the cell background (header / selection / hover); `rect` is
## in the grid's client coordinates and excludes the 1 px grid line. A
## DrawGrid draws nothing else; `g.cellTextColor(state)`, `g.drawCellText` help.
##
## `options` (`GridOptions`):
##
## * `goRangeSelect` Shift+arrows / dragging select a rectangle
## * `goRowSelect`   selection is always whole rows
## * `goColSizing`, `goRowSizing` drag header borders (the cursor changes);
##   double click on a column border auto-fits it (`onMeasureColumn`, or the
##   StringGrid's text widths); widths never go below `minColWidth` (16) /
##   `minRowHeight` (8) while dragging
## * `goEditing`     in-place editor (see below)
## * `goTabs`        Tab / Shift+Tab move between cells, wrapping at row ends;
##                   at the very first/last cell Tab leaves the grid
## * `goThumbTracking` accepted for VCL compatibility; scrolling always
##                   follows the thumb
## * `goAlwaysShowEditor` the editor opens on every selected cell
##
## * `goColMoving`   drag a header cell (a cell of the fixed rows, over a
##                   scrolling column) sideways to reorder the columns: a bar
##                   shows where the column will land, the grid scrolls while
##                   the pointer is outside, and the column ends up at the
##                   column under the pointer on release. A press without
##                   movement is still a header click (`onFixedCellClick`,
##                   sorting), fired on release instead of on press. Fixed
##                   columns never move and nothing moves into them. The code
##                   form is `moveColumn(fromCol, toCol)`. The grid moves the
##                   width of the column and the current cell / selection (they
##                   follow the column); a StringGrid also moves the cells, the
##                   alignment and the sort indicator. A DrawGrid has no data
##                   of its own: it fires `onColumnMoved(sender, fromCol,
##                   toCol)` AFTER the move and the application remaps its own
##                   column data (what `cells`/`onDrawCell` read) the same way:
##                   the column that was `fromCol` is now `toCol`, the ones in
##                   between shifted by one.
##
## Selection: `col`, `row` (current cell, never a fixed one), `selection` (the
## rectangle, inclusive cell ranges), `onSelectCell(sender, col, row,
## canSelect: var bool)` may veto a move, `onSelectionChanged`. `topRow`,
## `leftCol` are the first (possibly partial) scrolling row/column. Scrolling
## and `scrollPos` come from ScrollingControl (pixels of the SCROLLING area;
## the content size includes the fixed cells).
##
## Keys: arrows, Home/End (row), Ctrl+Home/End (grid), PgUp/PgDn (like ListBox:
## to the last fully visible row, then by a page), Tab, Enter / F2 (edit),
## typing (edit with that text), Delete (clear selection), Ctrl+A, Ctrl+C
## (TSV to the clipboard), Ctrl+V (paste TSV from the current cell; one value
## fills a larger selection). The clipboard is `editClipboardGet/Set` of
## edit.nim. Mouse: click, drag (range / auto-scroll one slot per move beyond
## the edge), double click edits, wheel scrolls (Shift+wheel horizontally).
##
## Editing
## -------
## With `goEditing` an `Edit` child (`g.editor`) is placed over the current
## cell: Enter / F2 / double click start it with the cell text, a typed
## character with that character. Enter commits and moves down, Tab (goTabs)
## and Up/Down commit and move, Esc cancels, losing focus (clicking elsewhere)
## commits. A commit only happens when the text changed. Text comes from
## `onGetEditText(sender, col, row, value: var string)` and goes to
## `onSetEditText(sender, col, row, value)` (fired once per commit, after the
## value was stored); both are also used for copy / paste. Subclasses override
## the methods `canEditCell`, `cellText`, `setCellText`.
##
## StringGrid
## ----------
## Sparse text storage: `g.cells[col, row]` (read/write), `g.cols[c]`,
## `g.rows[r]` (seq[string] views, assignable), `colAlignments[c]`, default
## drawing (text with ellipsis; fixed cells are bold headers), `insertRow`,
## `deleteRow`, `clearCells`, `sortByColumn(col, ascending, cmp)` (stable,
## fixed rows stay; default compare is numeric when both cells are numbers).
## `sortOnHeaderClick` makes a click on a header cell sort by that column and
## toggle the direction, with an arrow indicator; `onHeaderClick(sender, col)`
## fires first.

when defined(nimPreviewSlimSystem):
  import std/formatfloat    # `$` of floats
import std/[algorithm, parseutils, strutils, math]
import ../graphics/context
import ../core/form
import ./common, ./scrolling, ./edit, ./gridmodel, ./rowview, ./hint,
       ./combobox, ./button, ./viewsupport, ./datasource
export scrolling, gridmodel.AxisSizes

type
  GridOption* = enum
    goRangeSelect, goRowSelect, goColSizing, goRowSizing, goEditing, goTabs,
    goThumbTracking, goAlwaysShowEditor, goColMoving
  GridOptions* = set[GridOption]

  GridEditorKind* = enum
    gekText, gekList, gekCombo, gekCheckBox, gekButton

  GridDrawState* = enum gdSelected, gdFocused, gdFixed, gdHot
  GridDrawStates* = set[GridDrawState]

  GridCoord* = tuple[col, row: int]
  GridRect* = tuple[left, top, right, bottom: int]   ## inclusive cell range

  SelectCellEvent* = proc(sender: Control, col, row: int, canSelect: var bool)
  DrawCellEvent* = proc(sender: Control, canvas: Canvas, col, row: int,
                        rect: RectF, state: GridDrawStates)
  GetEditTextEvent* = proc(sender: Control, col, row: int, value: var string)
  SetEditTextEvent* = proc(sender: Control, col, row: int, value: string)
  ValidateCellEvent* = proc(sender: Control, col, row: int, value: var string, accept: var bool)
  GetEditorKindEvent* = proc(sender: Control, col, row: int, kind: var GridEditorKind)
  GetPickListEvent* = proc(sender: Control, col, row: int, items: var seq[string])
  GridCellEvent* = proc(sender: Control, col, row: int)
  GridIndexEvent* = proc(sender: Control, index: int)
  MeasureColumnEvent* = proc(sender: Control, col: int): float32

  GridMoveEvent* = proc(sender: Control, fromIdx, toIdx: int)

  DragMode = enum dmNone, dmSelect, dmColSize, dmRowSize, dmColMove

  DrawGrid* = ref object of ScrollingControl
    fBorder: BorderStyle
    fCols, fRows: AxisSizes
    fFixedCols, fFixedRows: int        # effective (clamped to the counts)
    fReqFixedCols, fReqFixedRows: int  # as requested; survive count shrinking
    fSelQuiet: int                     # >0: selectionChanged only records
    fMoveQuiet: int                    # >0: a count change leaves the notices to its caller
    fOptions: GridOptions
    fCol, fRow, fAnchorCol, fAnchorRow: int
    fHLines, fVLines, fHotTrack, fShowClippedHints: bool
    fHotRow: int
    fMouse: PointF
    fDrag: DragMode
    fDragIdx: int
    fDragStart, fDragSize: float32
    fEd: InPlaceEditor
    fCombo: ComboBox
    fEditBtn: Button
    fEditKind: GridEditorKind
    fComboQuiet: int
    fPopupClosing: bool
    fInButtonClick: bool
    fValidating: bool                  # `validateCell` runs, maybe with a message box open
    fRefusedClick: bool                # the press that moved the focus here was refused
    fEditing: bool
    fEditCol, fEditRow: int
    fEditOrig: string
    fEditors: seq[GridEditorKind]
    fPickLists: seq[seq[string]]
    fDownOnBorder, fMoving: bool
    fMoveFrom, fMoveTo, fMoveRow: int  # goColMoving drag: column, target, header row
    fMoveStarted: bool
    minColWidth*, minRowHeight*: float32
    onSelectCell*: SelectCellEvent
    onDrawCell*: DrawCellEvent
    onGetEditText*: GetEditTextEvent
    onSetEditText*: SetEditTextEvent
    onValidateCell*: ValidateCellEvent
    onGetEditorKind*: GetEditorKindEvent
    onGetPickList*: GetPickListEvent
    onEditButtonClick*: GridCellEvent
    onSelectionChanged*: NotifyEvent
    onFixedCellClick*: GridCellEvent   ## click on a header cell
    onColWidthChanged*: GridIndexEvent
    onColumnMoved*: GridMoveEvent      ## a column was moved (after the move)
    onRowHeightChanged*: GridIndexEvent
    onMeasureColumn*: MeasureColumnEvent

  AxisProxy* = object
    ## `g.colWidths[c]` / `g.rowHeights[r]`.
    g: DrawGrid
    isCol: bool

  EditorProxy* = object
    ## `g.colEditors[c]`.
    g: DrawGrid

  PickListProxy* = object
    ## `g.colPickLists[c]`.
    g: DrawGrid

const CellPad = 6'f32
const BorderZone = 3'f32
const EditBtnW = 20'f32

func isCheckedText(s: string): bool =
  let lo = s.strip().toLowerAscii()
  lo == "true" or lo == "1" or lo == "yes"

proc checkBoxRect(rect: RectF): RectF =
  let s = min(CheckSize, max(min(rect.w, rect.h) - 4'f32, 8'f32))
  rectF(rect.x + floor((rect.w - s) / 2), rect.y + floor((rect.h - s) / 2), s, s)

proc drawCellCheck(g: DrawGrid, c: Canvas, rect: RectF, text: string,
                   state: GridDrawStates) =
  let box = checkBoxRect(rect)
  let t = g.theme
  let st = if isCheckedText(text): cbChecked else: cbUnchecked
  drawCheckGlyph(c, box, st, t, g.isEnabled)
  if gdSelected in state and st == cbChecked and g.isEnabled:
    c.strokeRoundRect(box, 3'f32, t.selectionText, 1)

# ---------------------------------------------------------------- hooks

method sizeChanged*(g: DrawGrid) {.base.} =
  ## colCount / rowCount changed (subclasses with storage trim it).
  if g.fEditors.len > g.fCols.count: g.fEditors.setLen(g.fCols.count)
  if g.fPickLists.len > g.fCols.count: g.fPickLists.setLen(g.fCols.count)

method canEditCell*(g: DrawGrid, col, row: int): bool {.base.} =
  goEditing in g.fOptions and col >= g.fFixedCols and row >= g.fFixedRows and
    col < g.fCols.count and row < g.fRows.count and g.isEnabled

method cellText*(g: DrawGrid, col, row: int): string {.base.} =
  ## Text of a cell for the editor and for copy: `onGetEditText` (a DrawGrid
  ## stores no text).
  result = ""
  let h = g.onGetEditText
  if h != nil: h(g, col, row, result)

method setCellText*(g: DrawGrid, col, row: int, text: string) {.base.} =
  ## An edit was committed or text was pasted.
  let h = g.onSetEditText
  if h != nil: h(g, col, row, text)

method validateCell*(g: DrawGrid, col, row: int, value: var string): bool {.base.} =
  ## Called before a changed value is stored (editor commit, check box toggle,
  ## paste, Delete). May adjust `value`. Returns false to refuse the change.
  result = true
  let h = g.onValidateCell
  if h != nil: h(g, col, row, value, result)

method getEditorKind*(g: DrawGrid, col, row: int): GridEditorKind {.base.} =
  ## Editor kind for cell `(col, row)`: defaults to `colEditors[col]`, then
  ## calls `onGetEditorKind`.
  result = if col >= 0 and col < g.fEditors.len: g.fEditors[col] else: gekText
  let h = g.onGetEditorKind
  if h != nil: h(g, col, row, result)

method getPickList*(g: DrawGrid, col, row: int): seq[string] {.base.} =
  ## Pick list items for cell `(col, row)`: defaults to `colPickLists[col]`,
  ## then calls `onGetPickList`.
  result = if col >= 0 and col < g.fPickLists.len: g.fPickLists[col] else: @[]
  let h = g.onGetPickList
  if h != nil: h(g, col, row, result)

method rowLeaving*(g: DrawGrid, newRow: int): bool {.base.} =
  ## The current cell is about to move to another row. False keeps it.
  true

method editEnded*(g: DrawGrid) {.base.} =
  ## The cell editor closed, stored or not. Base: nothing.
  discard

method editButtonClick*(g: DrawGrid, col, row: int) {.base.} =
  ## Called when the `"..."` button of a `gekButton` cell is clicked or
  ## Ctrl+Enter is pressed in its open editor.
  let h = g.onEditButtonClick
  if h != nil: h(g, col, row)

method measureColumn*(g: DrawGrid, col: int): float32 {.base.} =
  ## Width wanted by auto-fit.
  if g.onMeasureColumn != nil: g.onMeasureColumn(g, col)
  else: g.fCols.defaultSize

method drawCell*(g: DrawGrid, canvas: Canvas, col, row: int, rect: RectF,
                 state: GridDrawStates) {.base.} =
  let h = g.onDrawCell
  if h != nil:
    h(g, canvas, col, row, rect, state)
  elif gdFixed notin state and g.getEditorKind(col, row) == gekCheckBox:
    g.drawCellCheck(canvas, rect, g.cellText(col, row), state)

method columnMoved*(g: DrawGrid, fromCol, toCol: int) {.base.} =
  ## A column was moved (sizes and current cell are already updated).
  ## Subclasses with column data move it, then call `procCall`. Base: fires
  ## `onColumnMoved`.
  if g.onColumnMoved != nil: g.onColumnMoved(g, fromCol, toCol)

method fixedCellClicked*(g: DrawGrid, col, row: int) {.base.} =
  if g.onFixedCellClick != nil: g.onFixedCellClick(g, col, row)

method colWidthChanged*(g: DrawGrid, col: int) {.base.} =
  let h = g.onColWidthChanged
  if h != nil: h(g, col)

# ------------------------------------------------------------ properties

func colCount*(g: DrawGrid): int = g.fCols.count
func rowCount*(g: DrawGrid): int = g.fRows.count
func fixedCols*(g: DrawGrid): int = g.fFixedCols
func fixedRows*(g: DrawGrid): int = g.fFixedRows
func defaultColWidth*(g: DrawGrid): float32 = g.fCols.defaultSize
func defaultRowHeight*(g: DrawGrid): float32 = g.fRows.defaultSize
func options*(g: DrawGrid): GridOptions = g.fOptions
func horzLines*(g: DrawGrid): bool = g.fHLines
func vertLines*(g: DrawGrid): bool = g.fVLines
func hotTrack*(g: DrawGrid): bool = g.fHotTrack
func col*(g: DrawGrid): int = g.fCol
func row*(g: DrawGrid): int = g.fRow
func editing*(g: DrawGrid): bool = g.fEditing
func editor*(g: DrawGrid): Edit =
  if g.fEditing and g.fEditKind == gekCombo and g.fCombo != nil: g.fCombo.edit
  else: g.fEd.edit
func editKind*(g: DrawGrid): GridEditorKind = g.fEditKind
func editCombo*(g: DrawGrid): ComboBox = g.fCombo
func editButton*(g: DrawGrid): Button = g.fEditBtn
func isSizing*(g: DrawGrid): bool = g.fDrag in {dmColSize, dmRowSize}
  ## The user is dragging the border of a column or row.
func editCell*(g: DrawGrid): GridCoord = (g.fEditCol, g.fEditRow)

func colWidth*(g: DrawGrid, c: int): float32 = g.fCols.size(c)
func rowHeight*(g: DrawGrid, r: int): float32 = g.fRows.size(r)

proc refreshContent(g: DrawGrid) =
  g.setContentSize(g.fCols.total, g.fRows.total)
  g.invalidate()

method scrollLineSize*(g: DrawGrid): SizeF =
  sizeF(max(g.fCols.defaultSize / 2, 8), max(g.fRows.defaultSize, 8))

proc fixedW(g: DrawGrid): float64 = g.fCols.offset(g.fFixedCols)
proc fixedH(g: DrawGrid): float64 = g.fRows.offset(g.fFixedRows)

proc scrollArea*(g: DrawGrid): RectF =
  ## Client rect where the scrolling cells show (viewport minus fixed cells).
  let v = g.viewport
  let fw = float32(g.fixedW)
  let fh = float32(g.fixedH)
  rectF(v.x + fw, v.y + fh, max(v.w - fw, 0), max(v.h - fh, 0))

proc colX*(g: DrawGrid, c: int): float32 =
  ## Client x of the left edge of column `c` as currently scrolled.
  let v = g.viewport
  let o = g.fCols.offset(c)
  if c < g.fFixedCols: v.x + float32(o)
  else: v.x + float32(o - g.scrollPosX)

proc rowY*(g: DrawGrid, r: int): float32 =
  let v = g.viewport
  let o = g.fRows.offset(r)
  if r < g.fFixedRows: v.y + float32(o)
  else: v.y + float32(o - g.scrollPosY)

proc cellRect*(g: DrawGrid, c, r: int): RectF =
  ## The cell slot (grid line included) in client coordinates, as scrolled.
  rectF(g.colX(c), g.rowY(r), g.fCols.size(c), g.fRows.size(r))

proc visibleCols(g: DrawGrid): GridCoord =
  ## First and last (possibly partial) scrolling column; (1, 0) when none.
  let a = g.scrollArea
  if a.w <= 0 or g.fFixedCols >= g.fCols.count: return (1, 0)
  let start = g.scrollPosX + g.fixedW
  let first = g.fCols.indexAt(start)
  if first < 0: return (1, 0)
  var last = g.fCols.indexAt(start + float64(a.w) - 0.001)
  if last < 0: last = g.fCols.count - 1
  (max(first, g.fFixedCols), last)

proc visibleRows(g: DrawGrid): GridCoord =
  let a = g.scrollArea
  if a.h <= 0 or g.fFixedRows >= g.fRows.count: return (1, 0)
  let start = g.scrollPosY + g.fixedH
  let first = g.fRows.indexAt(start)
  if first < 0: return (1, 0)
  var last = g.fRows.indexAt(start + float64(a.h) - 0.001)
  if last < 0: last = g.fRows.count - 1
  (max(first, g.fFixedRows), last)

proc leftCol*(g: DrawGrid): int =
  ## First (possibly partial) scrolling column.
  let v = g.visibleCols
  if v.col > v.row: g.fFixedCols else: v.col
proc topRow*(g: DrawGrid): int =
  let v = g.visibleRows
  if v.col > v.row: g.fFixedRows else: v.col

proc `leftCol=`*(g: DrawGrid, c: int) =
  let k = min(max(c, g.fFixedCols), max(g.fCols.count - 1, 0))
  g.scrollTo(g.fCols.offset(k) - g.fixedW, g.scrollPosY)
proc `topRow=`*(g: DrawGrid, r: int) =
  let k = min(max(r, g.fFixedRows), max(g.fRows.count - 1, 0))
  g.scrollTo(g.scrollPosX, g.fRows.offset(k) - g.fixedH)

proc fullRows(g: DrawGrid): GridCoord =
  ## First and last completely visible scrolling row ((1, 0): none).
  let v = g.visibleRows
  if v.col > v.row: return (1, 0)
  let a = g.scrollArea
  var first = v.col
  var last = v.row
  let top = g.scrollPosY + g.fixedH
  if g.fRows.offset(first) < top - 0.01: inc first
  if g.fRows.offset(last + 1) > top + float64(a.h) + 0.01: dec last
  (first, last)

proc visibleRowCount*(g: DrawGrid): int =
  ## Completely visible scrolling rows (at least 1 for paging).
  let f = g.fullRows
  max(f.row - f.col + 1, 1)

proc makeVisible*(g: DrawGrid, col, row: int) =
  ## Scrolls the minimum distance that shows the (scrolling) cell completely.
  let a = g.scrollArea
  var nx = g.scrollPosX
  var ny = g.scrollPosY
  let aw = float64(a.w)
  let ah = float64(a.h)
  if col >= g.fFixedCols and col < g.fCols.count:
    let l = g.fCols.offset(col) - g.fixedW
    let r = g.fCols.offset(col + 1) - g.fixedW
    if r - l > aw or l < nx: nx = l
    elif r > nx + aw: nx = r - aw
  if row >= g.fFixedRows and row < g.fRows.count:
    let t = g.fRows.offset(row) - g.fixedH
    let b = g.fRows.offset(row + 1) - g.fixedH
    if b - t > ah or t < ny: ny = t
    elif b > ny + ah: ny = b - ah
  g.scrollTo(nx, ny)

# ------------------------------------------------------------- hit testing

proc colAtX(g: DrawGrid, x: float32): int =
  let v = g.viewport
  if x < v.x or x >= v.x + v.w: return -1
  let px = float64(x - v.x)
  let fw = g.fixedW
  if px < fw: g.fCols.indexAt(px)
  else: g.fCols.indexAt(px + g.scrollPosX)

proc rowAtY(g: DrawGrid, y: float32): int =
  let v = g.viewport
  if y < v.y or y >= v.y + v.h: return -1
  let py = float64(y - v.y)
  let fh = g.fixedH
  if py < fh: g.fRows.indexAt(py)
  else: g.fRows.indexAt(py + g.scrollPosY)

proc cellAt*(g: DrawGrid, p: PointF): GridCoord =
  ## The cell under `p` (client coordinates); (-1, -1) outside the cells.
  let c = g.colAtX(p.x)
  let r = g.rowAtY(p.y)
  if c < 0 or r < 0: (-1, -1) else: (c, r)

proc colBorderAt*(g: DrawGrid, p: PointF): int =
  ## The column whose right border is within 3 px of `p` inside the header
  ## rows; -1 when none. Only meaningful with fixed rows.
  let v = g.viewport
  if g.fFixedRows == 0 or p.y < v.y or p.y >= v.y + float32(g.fixedH): return -1
  let area = g.scrollArea
  let c = g.colAtX(p.x)
  if c < 0: return -1
  let x0 = g.colX(c)
  let x1 = x0 + g.fCols.size(c)
  if x1 - p.x <= BorderZone and (c < g.fFixedCols or x1 > area.x + 1 - 1e-3) and
     g.fCols.size(c) > 0 and x1 <= v.right + 0.01:
    return c
  if p.x - x0 <= BorderZone and c > 0 and
     (c - 1 < g.fFixedCols or x0 >= area.x) and g.fCols.size(c - 1) > 0:
    return c - 1
  -1

proc rowBorderAt*(g: DrawGrid, p: PointF): int =
  let v = g.viewport
  if g.fFixedCols == 0 or p.x < v.x or p.x >= v.x + float32(g.fixedW): return -1
  let area = g.scrollArea
  let r = g.rowAtY(p.y)
  if r < 0: return -1
  let y0 = g.rowY(r)
  let y1 = y0 + g.fRows.size(r)
  if y1 - p.y <= BorderZone and (r < g.fFixedRows or y1 > area.y + 1 - 1e-3) and
     g.fRows.size(r) > 0 and y1 <= v.bottom + 0.01:
    return r
  if p.y - y0 <= BorderZone and r > 0 and
     (r - 1 < g.fFixedRows or y0 >= area.y) and g.fRows.size(r - 1) > 0:
    return r - 1
  -1

# ------------------------------------------------------------- selection

proc selection*(g: DrawGrid): GridRect =
  ## The selected cells (inclusive). Empty (right < left) without scrolling cells.
  if g.fCols.count <= g.fFixedCols or g.fRows.count <= g.fFixedRows:
    return (1, 1, 0, 0)
  let rangeSel = goRangeSelect in g.fOptions
  let r0 = if rangeSel: min(g.fAnchorRow, g.fRow) else: g.fRow
  let r1 = if rangeSel: max(g.fAnchorRow, g.fRow) else: g.fRow
  if goRowSelect in g.fOptions:
    (g.fFixedCols, r0, g.fCols.count - 1, r1)
  else:
    let c0 = if rangeSel: min(g.fAnchorCol, g.fCol) else: g.fCol
    let c1 = if rangeSel: max(g.fAnchorCol, g.fCol) else: g.fCol
    (c0, r0, c1, r1)

proc isSelected*(g: DrawGrid, col, row: int): bool =
  let s = g.selection
  col >= s.left and col <= s.right and row >= s.top and row <= s.bottom

proc clampCurrent(g: DrawGrid) =
  g.fCol = min(max(g.fCol, g.fFixedCols), max(g.fCols.count - 1, g.fFixedCols))
  g.fRow = min(max(g.fRow, g.fFixedRows), max(g.fRows.count - 1, g.fFixedRows))
  g.fAnchorCol = min(max(g.fAnchorCol, g.fFixedCols), max(g.fCols.count - 1, g.fFixedCols))
  g.fAnchorRow = min(max(g.fAnchorRow, g.fFixedRows), max(g.fRows.count - 1, g.fFixedRows))

proc selectionChanged(g: DrawGrid) =
  g.invalidate()
  if g.fSelQuiet > 0: return
  if g.onSelectionChanged != nil: g.onSelectionChanged(g)

# ------------------------------------------------------------------ editing

proc positionEditor(g: DrawGrid) =
  if not g.fEditing: return
  let a = g.scrollArea
  let r = g.cellRect(g.fEditCol, g.fEditRow)
  let vis = r.intersect(a)
  case g.fEditKind
  of gekList, gekCombo:
    if g.fCombo == nil: return
    if vis.isEmpty:
      g.fCombo.setBounds(-100, -100, 1, 1)
    else:
      g.fCombo.setBounds(vis.x, vis.y, vis.w, vis.h)
  of gekButton:
    if g.fEd.edit == nil or g.fEditBtn == nil: return
    if vis.isEmpty:
      g.fEd.edit.setBounds(-100, -100, 1, 1)
      g.fEditBtn.setBounds(-100, -100, 1, 1)
    else:
      let bw = min(EditBtnW, vis.w)
      let ew = max(vis.w - bw, 0'f32)
      g.fEd.edit.setBounds(vis.x, vis.y, ew, vis.h)
      g.fEditBtn.setBounds(vis.x + ew, vis.y, bw, vis.h)
  of gekText:
    if g.fEd.edit == nil: return
    if vis.isEmpty:
      g.fEd.edit.setBounds(-100, -100, 1, 1)
    else:
      g.fEd.edit.setBounds(vis.x, vis.y, vis.w, vis.h)
  of gekCheckBox:
    discard

proc activeEditorText(g: DrawGrid): string =
  if g.fEditKind in {gekList, gekCombo} and g.fCombo != nil: g.fCombo.text
  else: g.fEd.text

proc hideActiveEditor(g: DrawGrid, refocus: bool) =
  case g.fEditKind
  of gekList, gekCombo:
    if g.fCombo != nil:
      g.fCombo.closeUp()
      let target = g.fCombo.focusTarget()
      let had = g.fCombo.focused or (target != nil and target.focused)
      g.fCombo.visible = false
      if refocus and had: g.setFocus()
  of gekButton:
    g.fEd.hide(g, refocus)
    if g.fEditBtn != nil:
      let had = g.fEditBtn.focused
      g.fEditBtn.visible = false
      if refocus and had: g.setFocus()
  of gekText:
    g.fEd.hide(g, refocus)
  of gekCheckBox:
    discard

proc focusActiveEditor(g: DrawGrid) =
  case g.fEditKind
  of gekText, gekButton:
    if g.fEd.edit != nil and not g.fEd.edit.focused: g.fEd.edit.setFocus()
  of gekList, gekCombo:
    if g.fCombo != nil:
      let target = g.fCombo.focusTarget()
      if target != nil and not target.focused: target.setFocus()
  of gekCheckBox:
    discard

proc selectActiveEditorAll(g: DrawGrid) =
  case g.fEditKind
  of gekText, gekButton:
    if g.fEd.edit != nil: g.fEd.edit.selectAll()
  of gekCombo:
    if g.fCombo != nil: g.fCombo.edit.selectAll()
  of gekList, gekCheckBox:
    discard

proc endEdit*(g: DrawGrid, commit: bool, refocus = true): bool {.discardable.} =
  ## Closes the editor, storing the text when `commit` and it changed. Returns
  ## whether the edit ended (false when `validateCell` refused the value and
  ## focus stays in the editor; when focus moved to another control the edit is
  ## cancelled instead so focus is never trapped).
  if not g.fEditing: return true
  if g.fValidating: return false       # the handler's message box took the focus
  g.fRefusedClick = false
  let txt = g.activeEditorText()
  let c = g.fEditCol
  let r = g.fEditRow
  let orig = g.fEditOrig
  var val = txt
  if commit and txt != orig:
    var ok = true
    g.fValidating = true
    try:
      ok = g.validateCell(c, r, val)
    except CatchableError:
      g.fEditing = false
      g.hideActiveEditor(refocus)
      g.invalidate()
      raise
    finally:
      g.fValidating = false
    if not g.fEditing: return true
    if not ok:
      if refocus:
        g.focusActiveEditor()
        g.selectActiveEditorAll()
        g.invalidate()
        return false
      # Focus went to another control: cancel so focus is never trapped.
      g.fEditing = false
      g.hideActiveEditor(false)
      g.invalidate()
      g.editEnded()
      return true
  g.fEditing = false
  try:
    if commit and val != orig: g.setCellText(c, r, val)
  finally:                  # the editor goes away even when onSetEditText raised
    g.hideActiveEditor(refocus)
    g.invalidate()
  g.editEnded()
  true

proc editorLeft(g: DrawGrid) =
  ## The focus left the editor: to the grid by a press on it, or elsewhere.
  if not g.endEdit(true, refocus = g.focused): g.fRefusedClick = true

proc triggerEditButton(g: DrawGrid) =
  if not g.fEditing or g.fEditKind != gekButton: return
  let c = g.fEditCol
  let r = g.fEditRow
  let before = g.cellText(c, r)
  g.fInButtonClick = true
  try:
    g.editButtonClick(c, r)
  finally:
    g.fInButtonClick = false
  if g.fEditing and g.fEditCol == c and g.fEditRow == r and g.fEditKind == gekButton:
    let after = g.cellText(c, r)
    if after != before:
      g.fEditOrig = after
      if g.fEd.edit != nil:
        g.fEd.edit.text = after
        g.fEd.edit.selectAll()
    if g.fEditBtn.focused: g.fEd.edit.setFocus()   # the keys go on there
    g.invalidate()

proc toggleCheckCell(g: DrawGrid, col, row: int) =
  if not g.canEditCell(col, row): return
  var nextVal = if isCheckedText(g.cellText(col, row)): "false" else: "true"
  if g.validateCell(col, row, nextVal):
    g.setCellText(col, row, nextVal)
  g.invalidate()

proc moveCurrent*(g: DrawGrid, col, row: int, extend = false): bool {.discardable.}

proc editorKey(g: DrawGrid, key: var Key, shift: ShiftState) =
  let r = g.fEditRow
  let c = g.fEditCol
  if key == keyEnter and shift == {ssCtrl} and g.fEditKind == gekButton:
    key = Key(0)
    g.triggerEditButton()
    return
  var dc, dr = 0
  if key == keyEnter: dr = 1
  elif key == keyDown and shift * {ssCtrl, ssAlt} == {}: dr = 1
  elif key == keyUp and shift * {ssCtrl, ssAlt} == {}: dr = -1
  elif key == keyEscape:
    key = Key(0)
    g.endEdit(false)
    return
  elif key == keyTab and goTabs in g.fOptions and shift * {ssCtrl, ssAlt} == {}:
    if ssShift in shift:
      dc = -1
    else:
      dc = 1
  else: return
  var nc = c + dc
  var nr = r + dr
  if dc != 0:
    if nc >= g.fCols.count: nc = g.fFixedCols; nr = r + 1
    elif nc < g.fFixedCols: nc = g.fCols.count - 1; nr = r - 1
    if nr >= g.fRows.count or nr < g.fFixedRows:
      # Tab at the very first / last cell (like moveTab): commit and leave the
      # grid; the key stays unhandled so focus moves on.
      if not g.endEdit(true): key = Key(0)
      return
  key = Key(0)
  if not g.endEdit(true): return
  g.moveCurrent(nc, nr)

proc ensureEditor(g: DrawGrid) =
  g.fEd.ensure(g, proc(cancel: bool) = g.endEdit(not cancel),
    keyHook = proc(k: var Key, sh: ShiftState) =
      if g.fEditing and g.fEditKind in {gekText, gekButton}: g.editorKey(k, sh),
    exitHook = proc() =
      if g.fEditing and g.fEditKind in {gekText, gekButton} and
         not g.fInButtonClick and
         (g.fEditBtn == nil or not g.fEditBtn.focused) and
         not g.fEd.edit.focused:
        g.editorLeft())

proc ensureEditBtn(g: DrawGrid) =
  if g.fEditBtn != nil: return
  let b = newButton(g, "...")
  b.visible = false
  b.tabStop = false
  b.onClick = proc(s: Control) =
    g.triggerEditButton()
  b.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
    if g.fEditing and key notin [keySpace, keyEnter]: g.editorKey(key, shift)
  b.onExit = proc(s: Control) =
    if g.fEditing and g.fEditKind == gekButton and not g.fInButtonClick and
       not g.fEd.edit.focused:
      g.editorLeft()
  g.fEditBtn = b

proc startEdit*(g: DrawGrid, initial = "", useInitial = false,
                openList = true): bool {.discardable.}

proc ensureCombo(g: DrawGrid) =
  if g.fCombo != nil: return
  let cb = newComboBox(g, csDropDown)
  cb.borderStyle = bsNone
  cb.visible = false
  cb.tabStop = false
  cb.autoComplete = false
  cb.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
    if g.fEditing and g.fEditKind in {gekList, gekCombo}:
      g.editorKey(key, shift)
  cb.onExit = proc(s: Control) =
    if g.fEditing and g.fEditKind in {gekList, gekCombo} and
       not cb.droppedDown and not cb.focused and
       (cb.style != csDropDown or not cb.edit.focused) and
       not g.fPopupClosing:
      g.editorLeft()
  cb.edit.onExit = proc(s: Control) =
    if g.fEditing and g.fEditKind == gekCombo and
       not cb.droppedDown and not cb.edit.focused and
       not g.fPopupClosing:
      g.editorLeft()
  cb.onSelect = proc(s: Control) =
    if g.fComboQuiet > 0 or not g.fEditing or g.fEditKind notin {gekList, gekCombo}:
      return
    if not cb.droppedDown:
      g.fPopupClosing = true
      try:
        g.endEdit(true)
      finally:
        g.fPopupClosing = false
      if goAlwaysShowEditor in g.fOptions: g.startEdit(openList = false)
  cb.onCloseUp = proc(s: Control) =
    if g.fComboQuiet > 0 or not g.fEditing or g.fEditKind notin {gekList, gekCombo}:
      return
    if g.fEditing:
      let target = cb.focusTarget()
      if target != nil and g.root of Form:
        let f = Form(g.root)
        if f.activeControl == nil or f.activeControl == g:
          target.setFocus()
  g.fCombo = cb

proc startEdit*(g: DrawGrid, initial = "", useInitial = false,
                openList = true): bool {.discardable.} =
  ## Opens the editor on the current cell (`initial` replaces the cell text
  ## when `useInitial`). False when the cell cannot be edited or is a check box.
  if g.fEditing: return true
  if not g.canEditCell(g.fCol, g.fRow): return false
  let kind = g.getEditorKind(g.fCol, g.fRow)
  if kind == gekCheckBox: return false
  g.dismissHint()
  g.makeVisible(g.fCol, g.fRow)
  g.fEditCol = g.fCol
  g.fEditRow = g.fRow
  g.fEditOrig = g.cellText(g.fCol, g.fRow)
  g.fEditKind = kind
  case kind
  of gekList, gekCombo:
    let items = g.getPickList(g.fCol, g.fRow)
    g.ensureCombo()
    let cb = g.fCombo
    inc g.fComboQuiet
    try:
      cb.style = if kind == gekList: csDropDownList else: csDropDown
      cb.items = items
      let txt = if useInitial and kind == gekCombo: initial else: g.fEditOrig
      cb.text = txt
      if kind == gekList:
        let idx = cb.items.indexOf(g.fEditOrig)
        cb.itemIndex = idx
    finally:
      dec g.fComboQuiet
    g.fEditing = true
    cb.visible = true
    g.positionEditor()
    let target = cb.focusTarget()
    target.setFocus()
    if not target.focused:
      g.fEditing = false
      cb.visible = false
      return false
    if kind == gekCombo:
      cb.edit.select(cb.edit.text.len, 0)
    if openList and not useInitial and cb.count > 0:
      cb.dropDown()
    g.invalidate()
    return true
  of gekButton:
    g.ensureEditor()
    g.ensureEditBtn()
    g.fEditing = true
    let e = g.fEd.edit
    e.text = if useInitial: initial else: g.fEditOrig
    e.visible = true
    g.fEditBtn.visible = true
    g.positionEditor()
    e.setFocus()
    if not e.focused:
      g.fEditing = false
      e.visible = false
      g.fEditBtn.visible = false
      return false
    e.select(e.text.len, 0)
    g.invalidate()
    return true
  of gekText:
    g.ensureEditor()
    g.fEditing = true
    let e = g.fEd.edit
    e.text = if useInitial: initial else: g.fEditOrig
    e.visible = true
    g.positionEditor()
    e.setFocus()
    if not e.focused:                     # cannot take focus (no window yet)
      g.fEditing = false
      e.visible = false
      return false
    e.select(e.text.len, 0)
    g.invalidate()
    return true
  of gekCheckBox:
    return false

proc cancelEdit*(g: DrawGrid) = g.endEdit(false)

# ------------------------------------------------------------ cell access

proc moveCurrent*(g: DrawGrid, col, row: int, extend = false): bool {.discardable.} =
  ## Moves the current cell (clamped to the scrolling cells), asking
  ## `onSelectCell`; `extend` grows the range selection (needs goRangeSelect).
  if g.fCols.count <= g.fFixedCols or g.fRows.count <= g.fFixedRows: return false
  let nc = min(max(col, g.fFixedCols), g.fCols.count - 1)
  let nr = min(max(row, g.fFixedRows), g.fRows.count - 1)
  let ext = extend and goRangeSelect in g.fOptions
  if nc == g.fCol and nr == g.fRow:
    if not ext and (g.fAnchorCol != nc or g.fAnchorRow != nr):
      g.fAnchorCol = nc
      g.fAnchorRow = nr
      g.selectionChanged()
    return true
  if g.fEditing:
    g.fMoving = true
    var ended = false
    try: ended = g.endEdit(true)
    finally: g.fMoving = false
    if not ended: return false
    # a handler may have made the grid smaller
    if nc >= g.fCols.count or nr >= g.fRows.count: return false
  var ok = true
  if g.onSelectCell != nil: g.onSelectCell(g, nc, nr, ok)
  if not ok: return false
  if nr != g.fRow:
    if not g.rowLeaving(nr): return false
    if nc >= g.fCols.count or nr >= g.fRows.count: return false
  g.fCol = nc
  g.fRow = nr
  if not ext:
    g.fAnchorCol = nc
    g.fAnchorRow = nr
  g.makeVisible(nc, nr)
  g.selectionChanged()
  if goAlwaysShowEditor in g.fOptions: g.startEdit(openList = false)
  true

proc selectCell*(g: DrawGrid, col, row: int): bool {.discardable.} =
  g.moveCurrent(col, row)

proc `col=`*(g: DrawGrid, c: int) = g.moveCurrent(c, g.fRow)
proc `row=`*(g: DrawGrid, r: int) = g.moveCurrent(g.fCol, r)

proc setSelection*(g: DrawGrid, left, top, right, bottom: int) =
  ## Programmatic range: the anchor is (left, top), the current cell (right,
  ## bottom). Without goRangeSelect only the current cell is selected.
  if g.fCols.count <= g.fFixedCols or g.fRows.count <= g.fFixedRows: return
  let (c0, r0, ac0, ar0) = (g.fCol, g.fRow, g.fAnchorCol, g.fAnchorRow)
  inc g.fSelQuiet                      # one notification for the whole change
  let ok = g.moveCurrent(right, bottom)
  dec g.fSelQuiet
  if not ok: return
  g.fAnchorCol = min(max(left, g.fFixedCols), g.fCols.count - 1)
  g.fAnchorRow = min(max(top, g.fFixedRows), g.fRows.count - 1)
  if (g.fCol, g.fRow, g.fAnchorCol, g.fAnchorRow) != (c0, r0, ac0, ar0):
    g.selectionChanged()

proc selectAll*(g: DrawGrid) =
  if goRangeSelect notin g.fOptions: return
  let spx = g.scrollPosX               # selecting everything does not scroll
  let spy = g.scrollPosY
  g.setSelection(g.fFixedCols, g.fFixedRows, g.fCols.count - 1, g.fRows.count - 1)
  g.scrollTo(spx, spy)

# --------------------------------------------------------- sizes and counts

type CurrentCells = tuple[col, row, anchorCol, anchorRow: int]

func currentCells(g: DrawGrid): CurrentCells = (g.fCol, g.fRow, g.fAnchorCol, g.fAnchorRow)

proc notifyMoved(g: DrawGrid, was: CurrentCells) =
  ## The current cell / selection changed on its own (the counts changed, rows
  ## were inserted or deleted): tell the application like a user move would
  ## (`onSelectCell` cannot veto it any more).
  if g.fMoveQuiet > 0 or g.currentCells == was: return
  if (g.fCol, g.fRow) != (was.col, was.row) and g.onSelectCell != nil:
    var ok = true
    g.onSelectCell(g, g.fCol, g.fRow, ok)
  g.selectionChanged()

proc `colCount=`*(g: DrawGrid, n: int) =
  g.dismissHint()
  if g.fEditing: g.endEdit(false)
  let was = g.currentCells
  g.fCols.setCount(n)
  g.fFixedCols = min(g.fReqFixedCols, g.fCols.count)
  g.clampCurrent()
  g.sizeChanged()
  g.refreshContent()
  g.notifyMoved(was)

proc `rowCount=`*(g: DrawGrid, n: int) =
  g.dismissHint()
  if g.fEditing: g.endEdit(false)
  let was = g.currentCells
  g.fRows.setCount(n)
  g.fFixedRows = min(g.fReqFixedRows, g.fRows.count)
  g.clampCurrent()
  g.sizeChanged()
  g.refreshContent()
  g.notifyMoved(was)

proc `fixedCols=`*(g: DrawGrid, n: int) =
  g.dismissHint()
  g.fReqFixedCols = max(n, 0)
  g.fFixedCols = min(g.fReqFixedCols, g.fCols.count)
  g.clampCurrent()
  g.sizeChanged()
  g.refreshContent()

proc `fixedRows=`*(g: DrawGrid, n: int) =
  g.dismissHint()
  g.fReqFixedRows = max(n, 0)
  g.fFixedRows = min(g.fReqFixedRows, g.fRows.count)
  g.clampCurrent()
  g.sizeChanged()
  g.refreshContent()

proc `defaultColWidth=`*(g: DrawGrid, w: float32) =
  if not isFiniteSize(w): return
  g.dismissHint()
  g.fCols.setDefaultSize(w)
  g.refreshContent()
proc `defaultRowHeight=`*(g: DrawGrid, h: float32) =
  if not isFiniteSize(h): return
  g.dismissHint()
  g.fRows.setDefaultSize(h)
  g.refreshContent()

proc setColWidth*(g: DrawGrid, c: int, w: float32) =
  if c < 0 or c >= g.fCols.count or not isFiniteSize(w) or
     g.fCols.size(c) == max(w, 0): return
  g.dismissHint()
  g.fCols.setSize(c, w)
  g.refreshContent()
  g.positionEditor()
  g.colWidthChanged(c)

proc setRowHeight*(g: DrawGrid, r: int, h: float32) =
  if r < 0 or r >= g.fRows.count or not isFiniteSize(h) or
     g.fRows.size(r) == max(h, 0): return
  g.dismissHint()
  g.fRows.setSize(r, h)
  g.refreshContent()
  g.positionEditor()
  if g.onRowHeightChanged != nil: g.onRowHeightChanged(g, r)

func remapColumn(c, fromCol, toCol: int): int =
  ## Where column `c` is after `fromCol` moved to `toCol`.
  if c == fromCol: toCol
  elif fromCol < toCol and c > fromCol and c <= toCol: c - 1
  elif fromCol > toCol and c >= toCol and c < fromCol: c + 1
  else: c

proc moveColumn*(g: DrawGrid, fromCol, toCol: int) =
  ## Moves a scrolling column so that it ends up at index `toCol` (the columns
  ## in between shift by one). Fixed columns cannot move or be moved into. The
  ## width, the current cell and the selection follow the column; see
  ## `goColMoving` and `onColumnMoved`.
  if fromCol < g.fFixedCols or toCol < g.fFixedCols or fromCol == toCol or
     fromCol >= g.fCols.count or toCol >= g.fCols.count: return
  g.dismissHint()
  if g.fEditing: g.endEdit(false)
  let lo = min(fromCol, toCol)
  let hi = max(fromCol, toCol)
  var sizes: seq[float32]
  for i in lo .. hi: sizes.add g.fCols.size(i)
  let moved = sizes[fromCol - lo]
  sizes.delete(fromCol - lo)
  sizes.insert(moved, toCol - lo)
  for i in lo .. hi: g.fCols.setSize(i, sizes[i - lo])
  if g.fEditors.len > 0:
    if g.fEditors.len <= hi: g.fEditors.setLen(hi + 1)
    let ek = g.fEditors[fromCol]
    g.fEditors.delete(fromCol)
    g.fEditors.insert(ek, toCol)
  if g.fPickLists.len > 0:
    if g.fPickLists.len <= hi: g.fPickLists.setLen(hi + 1)
    let pl = g.fPickLists[fromCol]
    g.fPickLists.delete(fromCol)
    g.fPickLists.insert(pl, toCol)
  g.fCol = remapColumn(g.fCol, fromCol, toCol)
  g.fAnchorCol = remapColumn(g.fAnchorCol, fromCol, toCol)
  g.refreshContent()
  g.positionEditor()
  g.columnMoved(fromCol, toCol)
  g.invalidate()

proc resetSizes*(g: DrawGrid) =
  ## Back to the default widths and heights.
  g.dismissHint()
  g.fCols.resetSizes()
  g.fRows.resetSizes()
  g.refreshContent()
  g.positionEditor()

func colWidths*(g: DrawGrid): AxisProxy = AxisProxy(g: g, isCol: true)
func rowHeights*(g: DrawGrid): AxisProxy = AxisProxy(g: g, isCol: false)
proc `[]`*(p: AxisProxy, i: int): float32 =
  if p.isCol: p.g.colWidth(i) else: p.g.rowHeight(i)
proc `[]=`*(p: AxisProxy, i: int, v: float32) =
  if p.isCol: p.g.setColWidth(i, v) else: p.g.setRowHeight(i, v)

func colEditors*(g: DrawGrid): EditorProxy = EditorProxy(g: g)
proc `[]`*(p: EditorProxy, c: int): GridEditorKind =
  if c >= 0 and c < p.g.fEditors.len: p.g.fEditors[c] else: gekText
proc `[]=`*(p: EditorProxy, c: int, k: GridEditorKind) =
  if c < 0 or c >= p.g.colCount: return
  if c >= p.g.fEditors.len: p.g.fEditors.setLen(c + 1)
  p.g.fEditors[c] = k
  p.g.invalidate()

func colPickLists*(g: DrawGrid): PickListProxy = PickListProxy(g: g)
proc `[]`*(p: PickListProxy, c: int): seq[string] =
  if c >= 0 and c < p.g.fPickLists.len: p.g.fPickLists[c] else: @[]
proc `[]=`*(p: PickListProxy, c: int, items: openArray[string]) =
  if c < 0 or c >= p.g.colCount: return
  if c >= p.g.fPickLists.len: p.g.fPickLists.setLen(c + 1)
  p.g.fPickLists[c] = @items

proc autoFitColumn*(g: DrawGrid, c: int) =
  ## Sets the width to `measureColumn(c)` (at least `minColWidth`).
  if c < 0 or c >= g.fCols.count: return
  g.setColWidth(c, max(g.measureColumn(c), g.minColWidth))

proc `options=`*(g: DrawGrid, v: GridOptions) =
  g.fOptions = v
  if goEditing notin v and g.fEditing: g.endEdit(false)
  if goRangeSelect notin v:
    g.fAnchorCol = g.fCol
    g.fAnchorRow = g.fRow
  g.invalidate()

proc `horzLines=`*(g: DrawGrid, v: bool) =
  g.fHLines = v
  g.invalidate()
proc `vertLines=`*(g: DrawGrid, v: bool) =
  g.fVLines = v
  g.invalidate()
proc `hotTrack=`*(g: DrawGrid, v: bool) =
  g.fHotTrack = v
  g.fHotRow = -1
  g.invalidate()

func showClippedHints*(g: DrawGrid): bool = g.fShowClippedHints
  ## Whether clipped cell texts are exposed in a tooltip on hover and keyboard focus.

proc `showClippedHints=`*(g: DrawGrid, v: bool) =
  g.fShowClippedHints = v
  if not v: g.dismissHint()

proc isCellTextClipped(g: DrawGrid, text: string, startX, availRight, minX: float32,
                       f: FontSpec): bool =
  if text.len == 0: return false
  if '\n' in text: return true
  if startX < minX: return true
  let availW = max(availRight - startX, 0'f32)
  if availW <= 0: return true
  if g.canMeasure:
    let ctx = g.renderCtx
    ctx.measureDevice(text, f).w > availW * ctx.scale + 0.5'f32
  else:
    g.textWidth(text, f) > availW

proc paneClipRect(g: DrawGrid, col, row: int): RectF =
  let vp = g.viewport
  let a = g.scrollArea
  let fw = min(float32(g.fixedW), vp.w)
  let fh = min(float32(g.fixedH), vp.h)
  if col < g.fFixedCols and row < g.fFixedRows: rectF(vp.x, vp.y, fw, fh)
  elif col < g.fFixedCols: rectF(vp.x, a.y, fw, a.h)
  elif row < g.fFixedRows: rectF(a.x, vp.y, a.w, fh)
  else: a

proc cellHint*(g: DrawGrid, col, row: int): string =
  ## Full text for cell `(col, row)` when clipped and eligible for a tooltip
  ## ("" otherwise). Owner-drawn cells (`onDrawCell != nil`) are skipped.
  result = ""
  if not g.fShowClippedHints or g.onDrawCell != nil: return
  if col < 0 or col >= g.colCount or row < 0 or row >= g.rowCount: return
  let text = g.cellText(col, row)
  if text.len == 0: return
  let cr = g.cellRect(col, row)
  if cr.w <= 0 or cr.h <= 0: return
  let isFixed = col < g.fFixedCols or row < g.fFixedRows
  let vp = g.viewport
  let minX = if col >= g.fFixedCols: g.scrollArea.x else: vp.x
  let rightBound = min(cr.right - CellPad, vp.right)
  let startX = cr.x + CellPad
  let f = if isFixed: g.font.bold else: g.font
  if g.isCellTextClipped(text, startX, rightBound, minX, f):
    result = text

method hasKeyboardHint*(g: DrawGrid): bool = g.fShowClippedHints

method clippedHint*(g: DrawGrid, local: PointF, keyboard: bool): tuple[text: string, anchor: RectF] =
  result = ("", rectF(0, 0, 0, 0))
  if not g.fShowClippedHints or g.fEditing or g.fDrag != dmNone: return
  let coord = if keyboard: (col: g.fCol, row: g.fRow) else: g.cellAt(local)
  if coord.col < 0 or coord.row < 0: return
  result.anchor = g.cellRect(coord.col, coord.row).intersect(g.paneClipRect(coord.col, coord.row))
  if not result.anchor.isEmpty:
    result.text = g.cellHint(coord.col, coord.row)

proc updateHot(g: DrawGrid) =
  var h = -1
  if g.fHotTrack and g.isEnabled:
    let cell = g.cellAt(g.fMouse)
    if cell.row >= g.fFixedRows: h = cell.row
  if h != g.fHotRow:
    g.fHotRow = h
    g.invalidate()

method contentScrolled*(g: DrawGrid) =
  g.dismissHint()
  procCall contentScrolled(ScrollingControl(g))
  g.positionEditor()
  g.updateHot()

method beforeLayout*(g: DrawGrid) =
  g.refreshContent()
  procCall beforeLayout(ScrollingControl(g))

method doResize*(g: DrawGrid) =
  g.dismissHint()
  procCall doResize(ScrollingControl(g))
  g.positionEditor()

# ------------------------------------------------------------- clipboard

proc copyText*(g: DrawGrid): string =
  ## The selection as TSV (tabs / line breaks inside cells become spaces).
  let s = g.selection
  for r in s.top .. s.bottom:
    for c in s.left .. s.right:
      var t = g.cellText(c, r)
      for ch in t.mitems:
        if ch in {'\t', '\r', '\n'}: ch = ' '
      result.add t
      if c < s.right: result.add '\t'
    if r < s.bottom: result.add '\n'

proc copySelection*(g: DrawGrid) =
  if g.selection.right < g.selection.left: return
  editClipboardSet(g.copyText())

func parseTsv*(s: string): seq[seq[string]] =
  var text = s.replace("\r\n", "\n").replace('\r', '\n')
  if text.endsWith("\n"): text.setLen(text.len - 1)
  if s.len == 0: return
  for line in text.split('\n'): result.add line.split('\t')

proc pasteText*(g: DrawGrid, text: string): bool {.discardable.} =
  ## Writes TSV `text` starting at the top-left of the selection (a single
  ## value fills the whole selection); only editable cells are written and
  ## nothing grows. The pasted block becomes the selection.
  let block0 = parseTsv(text)
  if block0.len == 0 or g.selection.right < g.selection.left: return false
  let s = g.selection
  var changed = false
  if block0.len == 1 and block0[0].len == 1 and
     (s.right > s.left or s.bottom > s.top):
    for r in s.top .. s.bottom:
      for c in s.left .. s.right:
        if g.canEditCell(c, r):
          var val = block0[0][0]
          if g.validateCell(c, r, val):
            g.setCellText(c, r, val)
            changed = true
  else:
    var maxC = s.left
    var maxR = s.top
    for dr, line in block0:
      for dc, v in line:
        let c = s.left + dc
        let r = s.top + dr
        if c < g.fCols.count and r < g.fRows.count and g.canEditCell(c, r):
          var val = v
          if g.validateCell(c, r, val):
            g.setCellText(c, r, val)
            changed = true
            maxC = max(maxC, c)
            maxR = max(maxR, r)
    if changed and goRangeSelect in g.fOptions and
       (maxC > s.left or maxR > s.top):
      g.setSelection(s.left, s.top, maxC, maxR)
  if changed: g.invalidate()
  changed

proc pasteFromClipboard*(g: DrawGrid) =
  discard g.pasteText(editClipboardGet())

method clearSelectedCells*(g: DrawGrid) {.base.} =
  let s = g.selection
  for r in s.top .. s.bottom:
    for c in s.left .. s.right:
      if g.canEditCell(c, r) and g.cellText(c, r).len > 0:
        var val = ""
        if g.validateCell(c, r, val): g.setCellText(c, r, val)
  g.invalidate()

# ---------------------------------------------------------------- user input

method canFocus*(g: DrawGrid): bool = g.isVisible and g.isEnabled
method wantsTextInput*(g: DrawGrid): bool = goEditing in g.fOptions
method textInputRect*(g: DrawGrid): RectF = g.cellRect(g.fCol, g.fRow)

method doEnter*(g: DrawGrid) =
  procCall doEnter(Control(g))
  g.invalidate()
  if goAlwaysShowEditor in g.fOptions and not g.fEditing and not g.fMoving and
     g.fDrag == dmNone:
    g.startEdit(openList = false)

method doExit*(g: DrawGrid) =
  g.fDrag = dmNone
  g.fMoveStarted = false
  g.dismissHint()
  g.invalidate()
  procCall doExit(Control(g))

method visibilityChanged*(g: DrawGrid) =
  procCall visibilityChanged(ScrollingControl(g))
  if not g.isShowing:
    if g.fCombo != nil: g.fCombo.closeUp()
    g.endEdit(true, refocus = false)       # what was typed is kept, as on leaving

method enabledChanged*(g: DrawGrid) =
  procCall enabledChanged(ScrollingControl(g))
  if not g.isEnabled:
    if g.fCombo != nil: g.fCombo.closeUp()
    g.endEdit(true, refocus = false)

method releaseResources*(g: DrawGrid) =
  g.dismissHint()
  g.fEditing = false
  if g.fCombo != nil: g.fCombo.closeUp()
  procCall releaseResources(ScrollingControl(g))

method captureLost*(g: DrawGrid) =
  if g.fDrag != dmNone or g.fMoveStarted:
    g.fDrag = dmNone
    g.fMoveStarted = false
    if g.cursor != crDefault: g.cursor = crDefault
    g.invalidate()
  procCall captureLost(ScrollingControl(g))

method doMouseLeave*(g: DrawGrid) =
  g.fMouse = pointF(-1, -1)
  if g.fDrag == dmNone and g.cursor != crDefault: g.cursor = crDefault
  g.updateHot()
  procCall doMouseLeave(Control(g))

proc updateCursor(g: DrawGrid, p: PointF) =
  let cur =
    if goColSizing in g.fOptions and g.colBorderAt(p) >= 0: crSizeWE
    elif goRowSizing in g.fOptions and g.rowBorderAt(p) >= 0: crSizeNS
    else: crDefault
  if g.cursor != cur: g.cursor = cur

method dragStartsAt*(g: DrawGrid, x, y: float32): bool =
  ## Only on data cells: the header sorts and moves columns, borders resize.
  let p = pointF(x, y)
  if goColSizing in g.fOptions and g.colBorderAt(p) >= 0 or
     goRowSizing in g.fOptions and g.rowBorderAt(p) >= 0: return false
  let cell = g.cellAt(p)
  cell.col >= g.fFixedCols and cell.row >= g.fFixedRows

method doMouseDown*(g: DrawGrid, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  g.fDownOnBorder = false
  if button == mbLeft:
    let p = pointF(x, y)
    g.fMouse = p
    let cb = if goColSizing in g.fOptions: g.colBorderAt(p) else: -1
    let rb = if cb < 0 and goRowSizing in g.fOptions: g.rowBorderAt(p) else: -1
    if cb >= 0:
      g.fDownOnBorder = true
      if ssDouble in shift: g.autoFitColumn(cb)
      else:
        g.fDrag = dmColSize
        g.fDragIdx = cb
        g.fDragStart = x
        g.fDragSize = g.fCols.size(cb)
    elif rb >= 0:
      g.fDownOnBorder = true
      if ssDouble in shift: g.setRowHeight(rb, g.fRows.defaultSize)
      else:
        g.fDrag = dmRowSize
        g.fDragIdx = rb
        g.fDragStart = y
        g.fDragSize = g.fRows.size(rb)
    else:
      let cell = g.cellAt(p)
      if cell.col >= 0:
        if cell.col < g.fFixedCols or cell.row < g.fFixedRows:
          # the second press of a double click does not click the header again
          if ssDouble in shift: discard
          elif goColMoving in g.fOptions and cell.row < g.fFixedRows and
               cell.col >= g.fFixedCols:
            # a header press may become a column drag: the click waits for the release
            g.fDrag = dmColMove
            g.fMoveFrom = cell.col
            g.fMoveTo = cell.col
            g.fMoveRow = cell.row
            g.fMoveStarted = false
            g.fDragStart = x
          else: g.fixedCellClicked(cell.col, cell.row)
        elif g.fRefusedClick:              # the editor stays on its cell
          g.fRefusedClick = false
        else:
          g.fDrag = dmSelect
          let moved = g.moveCurrent(cell.col, cell.row, extend = ssShift in shift)
          if moved and ssShift notin shift and
             g.canEditCell(cell.col, cell.row) and
             g.getEditorKind(cell.col, cell.row) == gekCheckBox:
            let box = checkBoxRect(g.cellRect(cell.col, cell.row))
            if box.contains(p):
              g.toggleCheckCell(cell.col, cell.row)
  procCall doMouseDown(Control(g), button, shift, x, y)

method doMouseMove*(g: DrawGrid, shift: ShiftState, x, y: float32) =
  let p = pointF(x, y)
  g.fMouse = p
  if g.fDrag != dmNone and ssLeft notin shift:
    g.fDrag = dmNone
    g.fMoveStarted = false
    g.invalidate()
  case g.fDrag
  of dmColSize:
    g.setColWidth(g.fDragIdx, max(g.fDragSize + x - g.fDragStart, g.minColWidth))
  of dmRowSize:
    g.setRowHeight(g.fDragIdx, max(g.fDragSize + y - g.fDragStart, g.minRowHeight))
  of dmSelect:
    let a = g.scrollArea
    let vc = g.visibleCols
    let vr = g.visibleRows
    var c = g.colAtX(x)
    var r = g.rowAtY(y)
    if x >= a.right: c = min(vc.row + 1, g.fCols.count - 1)
    elif x < a.x: c = max(vc.col - 1, g.fFixedCols)
    if y >= a.bottom: r = min(vr.row + 1, g.fRows.count - 1)
    elif y < a.y: r = max(vr.col - 1, g.fFixedRows)
    if c < 0: c = g.fCol
    if r < 0: r = g.fRow
    g.moveCurrent(c, r, extend = true)
  of dmColMove:
    if not g.fMoveStarted and abs(x - g.fDragStart) > 4: g.fMoveStarted = true
    if g.fMoveStarted:
      let a = g.scrollArea
      let vc = g.visibleCols
      var c = g.colAtX(x)
      if x >= a.right: c = min(vc.row + 1, g.fCols.count - 1)
      elif x < a.x: c = max(vc.col - 1, g.fFixedCols)
      if c < 0: c = g.fMoveTo
      c = max(c, g.fFixedCols)
      if c != g.fMoveTo or x < a.x or x >= a.right:
        g.makeVisible(c, -1)               # autoscroll toward the target
      g.fMoveTo = c
      g.invalidate()
  of dmNone:
    g.updateCursor(p)
    g.updateHot()
  procCall doMouseMove(Control(g), shift, x, y)

method doMouseUp*(g: DrawGrid, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft:
    let wasMove = g.fDrag == dmColMove
    let started = g.fMoveStarted
    g.fDrag = dmNone
    g.fMoveStarted = false
    if wasMove:
      g.invalidate()
      if started: g.moveColumn(g.fMoveFrom, g.fMoveTo)
      elif g.fMoveFrom < g.fCols.count and g.fMoveRow < g.fRows.count:
        let cell = g.cellAt(pointF(x, y))
        if cell.col == g.fMoveFrom and cell.row == g.fMoveRow:
          g.fixedCellClicked(g.fMoveFrom, g.fMoveRow)     # a plain header click
    g.updateCursor(pointF(x, y))
  procCall doMouseUp(Control(g), button, shift, x, y)

method doDblClick*(g: DrawGrid) =
  if not g.fDownOnBorder and goEditing in g.fOptions and not g.fEditing:
    let cell = g.cellAt(g.fMouse)
    if cell.col == g.fCol and cell.row == g.fRow: g.startEdit()
  procCall doDblClick(Control(g))

proc moveTab(g: DrawGrid, forward: bool): bool =
  var c = g.fCol
  var r = g.fRow
  if forward:
    inc c
    if c >= g.fCols.count:
      c = g.fFixedCols
      inc r
      if r >= g.fRows.count: return false
  else:
    dec c
    if c < g.fFixedCols:
      c = g.fCols.count - 1
      dec r
      if r < g.fFixedRows: return false
  g.moveCurrent(c, r)
  true

method doKeyDown*(g: DrawGrid, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(g), key, shift)
  if key == Key(0) or not g.isEnabled or g.fEditing: return
  if key == keyEscape and g.fDrag == dmColMove:
    g.fDrag = dmNone
    g.fMoveStarted = false
    g.invalidate()
    key = Key(0)
    return
  if shift * {ssAlt, ssSuper} != {}: return
  if g.fCols.count <= g.fFixedCols or g.fRows.count <= g.fFixedRows: return
  let ctrl = ssCtrl in shift
  let ext = ssShift in shift
  var handled = true
  if key == keyLeft: g.moveCurrent(g.fCol - 1, g.fRow, ext)
  elif key == keyRight: g.moveCurrent(g.fCol + 1, g.fRow, ext)
  elif key == keyUp: g.moveCurrent(g.fCol, g.fRow - 1, ext)
  elif key == keyDown: g.moveCurrent(g.fCol, g.fRow + 1, ext)
  elif key == keyHome:
    g.moveCurrent(g.fFixedCols, if ctrl: g.fFixedRows else: g.fRow, ext)
  elif key == keyEnd:
    g.moveCurrent(g.fCols.count - 1, if ctrl: g.fRows.count - 1 else: g.fRow, ext)
  elif key == keyPageDown or key == keyPageUp:
    let f = g.fullRows
    let span = max(f.row - f.col, 1)
    var target: int
    if key == keyPageDown:
      target = if g.fRow < f.row: f.row else: g.fRow + span
    else:
      target = if g.fRow > f.col: f.col else: g.fRow - span
    g.moveCurrent(g.fCol, target, ext)
  elif key == keyTab and goTabs in g.fOptions and shift * {ssCtrl} == {}:
    handled = g.moveTab(not ext)
  elif key == keyEnter or key == keyF2:
    handled = g.startEdit()
  elif key == keySpace and shift * {ssCtrl, ssAlt} == {} and
       g.canEditCell(g.fCol, g.fRow) and
       g.getEditorKind(g.fCol, g.fRow) == gekCheckBox:
    g.toggleCheckCell(g.fCol, g.fRow)
  elif key == keyDelete and goEditing in g.fOptions:
    g.clearSelectedCells()
  elif ctrl and key == 'a'.key: g.selectAll()
  elif ctrl and key == 'c'.key: g.copySelection()
  elif ctrl and key == 'v'.key and goEditing in g.fOptions: g.pasteFromClipboard()
  else: handled = false
  if handled: key = Key(0)

method doKeyPress*(g: DrawGrid, text: var string) =
  procCall doKeyPress(Control(g), text)
  if text.len > 0 and goEditing in g.fOptions and not g.fEditing and
     text[0] >= ' ' and text[0] != '\x7f' and g.canEditCell(g.fCol, g.fRow):
    let kind = g.getEditorKind(g.fCol, g.fRow)
    if kind in {gekText, gekCombo, gekButton}:
      if g.startEdit(text, true, openList = false): text = ""

# -------------------------------------------------------------------- paint

proc cellTextColor*(g: DrawGrid, state: GridDrawStates): Color =
  let t = g.theme
  if not g.isEnabled: t.textDisabled
  elif gdSelected in state and (g.focused or g.fEditing): t.selectionText
  else:
    let bg = g.fieldFill(t, true)
    g.ink(t, if gdFixed in state: g.headerFill(t, bg) else: bg)

proc drawCellText*(g: DrawGrid, c: Canvas, rect: RectF, text: string,
                   state: GridDrawStates, align = taLeft, bold = false) =
  ## Standard cell text: padded, vertically centred, ellipsis when too long.
  var r = rect
  r.x += CellPad
  r.w = max(r.w - 2 * CellPad, 0)
  c.textRect(text, if bold: g.font.bold else: g.font, r, g.cellTextColor(state),
             align, vaCenter)

proc paintPane(g: DrawGrid, c: Canvas, cols, rows: GridCoord, clip: RectF,
               fixedPane: bool, sel: GridRect, focused: bool) =
  if cols.col > cols.row or rows.col > rows.row or clip.isEmpty: return
  let t = g.theme
  c.pushClip(clip)
  let bg = g.fieldFill(t, true)
  c.fillRect(clip, if fixedPane: g.headerFill(t, bg) else: bg)
  let vl = g.fVLines
  let hl = g.fHLines
  let enabled = g.isEnabled
  for r in rows.col .. rows.row:
    let y = g.rowY(r)
    let h = g.fRows.size(r)
    if h <= 0: continue
    let rowFixed = r < g.fFixedRows
    for cc in cols.col .. cols.row:
      let w = g.fCols.size(cc)
      if w <= 0: continue
      let x = g.colX(cc)
      let isFixed = rowFixed or cc < g.fFixedCols
      var st: GridDrawStates
      if isFixed: st.incl gdFixed
      else:
        if cc >= sel.left and cc <= sel.right and r >= sel.top and r <= sel.bottom:
          st.incl gdSelected
        if g.fHotTrack and r == g.fHotRow: st.incl gdHot
        if focused and cc == g.fCol and r == g.fRow and goRowSelect notin g.fOptions:
          st.incl gdFocused
      let slot = rectF(x, y, w, h)
      if gdSelected in st:
        c.fillRect(slot, if focused and enabled: t.selection else: t.selectionInactive)
      elif gdHot in st:
        c.fillRect(slot, g.rowHover(t, bg))
      let rect = rectF(x, y, max(w - (if vl or isFixed: 1 else: 0), 0),
                       max(h - (if hl or isFixed: 1 else: 0), 0))
      g.drawCell(c, cc, r, rect, st)
      if gdFocused in st:
        c.frameRect(rect, t.focusRing, t.focusRingWidth)
  # grid lines
  let lineCol = if fixedPane: t.borderStrong else: t.border
  if vl or fixedPane:
    for cc in cols.col .. cols.row:
      let w = g.fCols.size(cc)
      if w <= 0: continue
      c.fillRect(rectF(g.colX(cc) + w - 1, clip.y, 1, clip.h),
                 if cc < g.fFixedCols: t.borderStrong else: lineCol)
  if hl or fixedPane:
    for r in rows.col .. rows.row:
      let h = g.fRows.size(r)
      if h <= 0: continue
      c.fillRect(rectF(clip.x, g.rowY(r) + h - 1, clip.w, 1),
                 if r < g.fFixedRows: t.borderStrong else: lineCol)
  c.popClip()

method paint*(g: DrawGrid, c: Canvas) =
  let t = g.theme
  let enabled = g.isEnabled
  let r = g.clientRect
  c.fillFrame(r, t, g.fBorder, g.fieldFill(t, enabled))
  let v = g.viewport
  let a = g.scrollArea
  let fw = float32(g.fixedW)
  let fh = float32(g.fixedH)
  let focused = g.focused or g.fEditing
  let sel = g.selection
  let vc = g.visibleCols
  let vr = g.visibleRows
  let fc = (0, g.fFixedCols - 1)
  let fr = (0, g.fFixedRows - 1)
  g.paintPane(c, vc, vr, a, false, sel, focused)
  g.paintPane(c, fc, vr, rectF(v.x, a.y, min(fw, v.w), a.h), true, sel, focused)
  g.paintPane(c, vc, fr, rectF(a.x, v.y, a.w, min(fh, v.h)), true, sel, focused)
  g.paintPane(c, fc, fr, rectF(v.x, v.y, min(fw, v.w), min(fh, v.h)), true, sel, focused)
  if g.fDrag == dmColMove and g.fMoveStarted and g.fMoveTo != g.fMoveFrom:
    # drop marker: the edge of the target column the moved one will sit beside
    let x = if g.fMoveTo > g.fMoveFrom: g.colX(g.fMoveTo) + g.fCols.size(g.fMoveTo)
            else: g.colX(g.fMoveTo)
    c.pushClip(v)
    c.fillRect(rectF(x - 1, v.y, 2, v.h), t.accent)
    c.popClip()
  c.strokeFrame(r, t, g.fBorder, if g.focused: t.focusRing else: t.borderStrong,
                    if g.focused: t.focusRingWidth else: t.borderWidth)
  procCall paint(Control(g), c)

# ------------------------------------------------------------ construction

func borderStyle*(x: DrawGrid): BorderStyle = x.fBorder
proc `borderStyle=`*(x: DrawGrid, v: BorderStyle) =
  ## `bsSingle` (default): the usual border and focus ring; `bsNone`: none,
  ## so the control can sit flush in a panel.
  if v == x.fBorder: return
  x.fBorder = v
  x.invalidate()

# --------------------------------------------------- design-time text forms

func parseSizeList(v: string): seq[float32] =
  result = @[]
  for part in v.split({',', ' ', ';'}):
    if part.len == 0: continue
    var size = -1'f32
    try: size = float32(parseFloat(part))
    except ValueError: discard
    result.add(if size < 1e6: size else: -1)       # also for "inf" and "nan"

func formatSize(f: float32): string =
  # the bound keeps `int(f)` in range for huge sizes
  if f < 1e9 and f == float32(int(f)): $int(f) else: $f

proc axisText(a: AxisSizes): string =
  if a.overrideCount == 0: return ""
  var parts: seq[string]
  for i in 0 ..< a.count: parts.add formatSize(a.size(i))
  parts.join(", ")

proc colWidthsText*(g: DrawGrid): string =
  ## The column widths as text, "64, 120, 64" (what a form file stores for
  ## `colWidths`); "" while every column has the default width.
  g.fCols.axisText

proc `colWidthsText=`*(g: DrawGrid, v: string) =
  ## Sets the width of every column from the list `v` (a missing or invalid
  ## entry means `defaultColWidth`); set it after `colCount`.
  let w = parseSizeList(v)
  for c in 0 ..< g.colCount:
    g.setColWidth(c, if c < w.len and w[c] >= 0: w[c] else: g.defaultColWidth)

proc rowHeightsText*(g: DrawGrid): string =
  ## Like `colWidthsText` for the row heights (`rowHeights` in a form file).
  g.fRows.axisText

proc `rowHeightsText=`*(g: DrawGrid, v: string) =
  let h = parseSizeList(v)
  for r in 0 ..< g.rowCount:
    g.setRowHeight(r, if r < h.len and h[r] >= 0: h[r] else: g.defaultRowHeight)

const EditorKindNames: array[GridEditorKind, string] = [
  "gekText", "gekList", "gekCombo", "gekCheckBox", "gekButton"
]

proc colEditorsText*(g: DrawGrid): string =
  ## The column editor kinds as text, "gekText, gekList" (what a form file
  ## stores for `colEditors`); columns after the last one named are `gekText`.
  var last = min(g.fEditors.len, g.colCount) - 1
  while last >= 0 and g.fEditors[last] == gekText: dec last
  result = ""
  for c in 0 .. last:
    if c > 0: result.add ", "
    result.add EditorKindNames[g.fEditors[c]]

proc `colEditorsText=`*(g: DrawGrid, v: string) =
  ## Sets the editor kind of every column from a comma-separated list; an empty
  ## or unknown entry means `gekText`. Set it after `colCount`.
  g.fEditors.setLen(0)
  var c = 0
  for part in v.split(','):
    let name = part.strip()
    for k in GridEditorKind:
      if cmpIgnoreCase(name, EditorKindNames[k]) == 0:
        g.colEditors[c] = k
    inc c
  g.invalidate()

proc colPickListsLines*(g: DrawGrid): seq[string] =
  ## The pick lists as lines of text: one entry per column, its items separated
  ## by tab characters (what a form file stores for `colPickLists`). Trailing
  ## empty lists are left out; a tab or line break inside an item is stored as
  ## a space.
  result = @[]
  for c in 0 ..< min(g.fPickLists.len, g.colCount):
    var items: seq[string] = @[]
    for it in g.fPickLists[c]:
      items.add it.multiReplace(("\t", " "), ("\n", " "), ("\r", " "))
    result.add items.join("\t")
  while result.len > 0 and result[^1].len == 0: result.setLen(result.len - 1)

proc `colPickListsLines=`*(g: DrawGrid, v: seq[string]) =
  ## Replaces all column pick lists from `v` (see `colPickListsLines`); entries
  ## past `colCount` are dropped, so set it after `colCount`.
  g.fPickLists.setLen(0)
  for c, line in v:
    if c >= g.colCount: break
    if line.len > 0:
      g.colPickLists[c] = line.split('\t')
  g.invalidate()

proc initDrawGrid*(g: DrawGrid, owner: Component = nil) =
  g.initScrollingControl(owner)
  g.fBorder = bsSingle
  g.fCols = initAxis(5, 64)
  g.fRows = initAxis(5, 24)
  g.fFixedCols = 1
  g.fFixedRows = 1
  g.fReqFixedCols = 1
  g.fReqFixedRows = 1
  g.fOptions = {goThumbTracking, goColSizing}
  g.fHLines = true
  g.fVLines = true
  g.fShowClippedHints = true
  g.fHotRow = -1
  g.minColWidth = 16
  g.minRowHeight = 8
  g.fCol = 1
  g.fRow = 1
  g.fAnchorCol = 1
  g.fAnchorRow = 1
  g.tabStop = true
  g.padding = spacing(1)
  g.setBounds(0, 0, 320, 160)
  g.refreshContent()

proc newDrawGrid*(parent: Container = nil, left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): DrawGrid {.discardable.} =
  new result
  result.initDrawGrid(parent)
  result.placeControl(parent, left, top, width, height)

# ================================================================ StringGrid

type
  StringGrid* = ref object of DrawGrid
    fData: seq[seq[string]]            # [row][col], sparse (short / empty rows)
    fAligns: seq[HAlign]
    fSortCol: int
    fSortAsc: bool
    fSortOnHeader: bool
    fClient: GridClient                # nil: not bound to a data source
    fDataFields: seq[string]
    fFieldIdx: seq[int]                # field of each scrolling column
    fBoundTo: DataRows                 # whose fields those are
    fDataSync: bool                     # the grid follows its source
    fFollows: bool                     # false: this class has rows of its own
    onHeaderClick*: GridIndexEvent

  GridClient = ref object of DataClient
    grid: StringGrid
    source: DataSource

  CellsProxy* = object
    g: StringGrid
  LinesProxy* = object
    g: StringGrid
    byCol: bool
  AlignProxy* = object
    g: StringGrid

func hasData(g: StringGrid): bool =
  g.fClient != nil and g.fClient.source != nil and g.fClient.source.isActive

func isDataCell(g: StringGrid, col, row: int): bool =
  g.hasData and row >= g.fFixedRows and col >= g.fFixedCols

proc cellOf(g: StringGrid, col, row: int): string =
  result = ""
  if g.isDataCell(col, row):
    # read when needed: the grid keeps no copy
    let i = col - g.fFixedCols
    let r = row - g.fFixedRows
    let data = g.fClient.source.data
    if i < g.fFieldIdx.len and r < data.rowCount():
      result = data.getField(r, g.fFieldIdx[i]).text
  else:
    if row >= 0 and row < g.fData.len and col >= 0 and col < g.fData[row].len:
      result = g.fData[row][col]
    if result.len == 0 and g.hasData and row == g.fFixedRows - 1 and
       col - g.fFixedCols in 0 ..< g.fFieldIdx.len:
      # the field's name above a column without a title
      let names = g.fClient.source.data.fieldNames()
      let f = g.fFieldIdx[col - g.fFixedCols]
      if f < names.len: result = names[f]

proc putCell(g: StringGrid, col, row: int, v: string) =
  if col < 0 or row < 0 or col >= g.colCount or row >= g.rowCount: return
  if g.isDataCell(col, row):
    var value = v
    var message = ""
    if col - g.fFixedCols < g.fFieldIdx.len:
      discard g.fClient.source.storeField(row - g.fFixedRows,
                                          g.fFieldIdx[col - g.fFixedCols], value, message)
    return
  if row >= g.fData.len:
    if v.len == 0: return
    g.fData.setLen(row + 1)
  if col >= g.fData[row].len:
    if v.len == 0: return
    g.fData[row].setLen(col + 1)
  g.fData[row][col] = v

proc bindSizes(g: StringGrid)

method sizeChanged*(g: StringGrid) =
  if g.fData.len > g.rowCount: g.fData.setLen(g.rowCount)
  for r in 0 ..< g.fData.len:
    if g.fData[r].len > g.colCount: g.fData[r].setLen(g.colCount)
  if g.fSortCol >= g.colCount: g.fSortCol = -1
  if g.fAligns.len > g.colCount: g.fAligns.setLen(g.colCount)
  procCall sizeChanged(DrawGrid(g))
  g.bindSizes()                         # a bound grid has the size of its data

func cells*(g: StringGrid): CellsProxy = CellsProxy(g: g)
proc `[]`*(p: CellsProxy, col, row: int): string = p.g.cellOf(col, row)
proc `[]=`*(p: CellsProxy, col, row: int, v: string) =
  if p.g.cellOf(col, row) == v: return
  p.g.dismissHint()
  p.g.putCell(col, row, v)
  let r = p.g.cellRect(col, row)
  if not r.isEmpty: p.g.invalidate(r)

func cols*(g: StringGrid): LinesProxy = LinesProxy(g: g, byCol: true)
func rows*(g: StringGrid): LinesProxy = LinesProxy(g: g, byCol: false)

proc `[]`*(p: LinesProxy, i: int): seq[string] =
  ## All cells of column / row `i` (a copy).
  if p.byCol:
    result = newSeq[string](p.g.rowCount)
    for r in 0 ..< result.len: result[r] = p.g.cellOf(i, r)
  else:
    result = newSeq[string](p.g.colCount)
    for c in 0 ..< result.len: result[c] = p.g.cellOf(c, i)

proc `[]=`*(p: LinesProxy, i: int, v: openArray[string]) =
  ## Assigns the first cells of column / row `i`; extra values are ignored,
  ## missing ones are left unchanged.
  p.g.dismissHint()
  if p.byCol:
    for r in 0 ..< min(v.len, p.g.rowCount): p.g.putCell(i, r, v[r])
  else:
    for c in 0 ..< min(v.len, p.g.colCount): p.g.putCell(c, i, v[c])
  p.g.invalidate()

func colAlignments*(g: StringGrid): AlignProxy = AlignProxy(g: g)
proc `[]`*(p: AlignProxy, c: int): HAlign =
  if c >= 0 and c < p.g.fAligns.len: p.g.fAligns[c] else: taLeft
proc `[]=`*(p: AlignProxy, c: int, a: HAlign) =
  if c < 0 or c >= p.g.colCount: return
  if c >= p.g.fAligns.len: p.g.fAligns.setLen(c + 1)
  p.g.fAligns[c] = a
  p.g.invalidate()

const AlignNames: array[HAlign, string] = ["taLeft", "taCenter", "taRight"]

proc colAlignmentsText*(g: StringGrid): string =
  ## The column alignments as text, "taLeft, taRight" (what a form file stores
  ## for `colAlignments`); columns after the last one named are left aligned,
  ## so "" means that all are.
  var last = min(g.fAligns.len, g.colCount) - 1
  while last >= 0 and g.fAligns[last] == taLeft: dec last
  result = ""
  for c in 0 .. last:
    if c > 0: result.add ", "
    result.add AlignNames[g.fAligns[c]]

proc `colAlignmentsText=`*(g: StringGrid, v: string) =
  ## Sets the alignment of every column from a comma-separated list; an empty
  ## or unknown entry means `taLeft`. Set it after `colCount`.
  g.fAligns.setLen(0)
  var c = 0
  for part in v.split(','):
    let name = part.strip()
    for a in HAlign:
      if cmpIgnoreCase(name, AlignNames[a]) == 0: g.colAlignments[c] = a
    inc c
  g.invalidate()

func sortColumn*(g: StringGrid): int = g.fSortCol
func sortAscending*(g: StringGrid): bool = g.fSortAsc
func sortOnHeaderClick*(g: StringGrid): bool = g.fSortOnHeader
proc `sortOnHeaderClick=`*(g: StringGrid, v: bool) = g.fSortOnHeader = v

proc clearCells*(g: StringGrid) =
  g.dismissHint()
  g.fData.setLen(0)
  g.invalidate()

proc insertRow*(g: StringGrid, at: int) =
  ## Inserts an empty row at `at` (clamped to the scrolling rows). With a
  ## `dataSource` insert it in the data instead.
  if g.hasData and not g.fDataSync: return
  let i = min(max(at, g.fixedRows), g.rowCount)
  g.dismissHint()
  g.endEdit(false)
  let was = g.currentCells
  inc g.fMoveQuiet
  let hadCurrent = g.rowCount > g.fFixedRows
  if i < g.fData.len: g.fData.insert(newSeq[string](), i)
  g.rowCount = g.rowCount + 1
  g.fRows.shiftSlots(i, 1)                # row heights follow their rows
  if hadCurrent:                          # the current cell / selection move down
    if g.fRow >= i: inc g.fRow
    if g.fAnchorRow >= i: inc g.fAnchorRow
    g.clampCurrent()
  g.fSortCol = -1                         # the new empty row breaks the order
  dec g.fMoveQuiet
  g.invalidate()
  g.notifyMoved(was)

proc deleteRow*(g: StringGrid, at: int) =
  if g.hasData and not g.fDataSync: return
  if at < g.fixedRows or at >= g.rowCount: return
  g.dismissHint()
  g.endEdit(false)
  let was = g.currentCells
  inc g.fMoveQuiet
  if at < g.fData.len: g.fData.delete(at)
  g.fRows.shiftSlots(at, -1)
  if g.fRow > at: dec g.fRow             # keep the same cell current
  if g.fAnchorRow > at: dec g.fAnchorRow
  g.rowCount = g.rowCount - 1             # (the sort order of the rest stays)
  dec g.fMoveQuiet
  g.invalidate()
  g.notifyMoved(was)

proc compareCells*(a, b: string): int =
  ## Default sort order: numbers before text, numbers by value, text without
  ## regard to case.
  var fa, fb: float
  func finite(x: float): bool = classify(x) notin {fcNan, fcInf, fcNegInf}
  let na = a.len > 0 and parseFloat(a, fa) == a.len and finite(fa)
  let nb = b.len > 0 and parseFloat(b, fb) == b.len and finite(fb)
  if na and nb: cmp(fa, fb)
  elif na: -1
  elif nb: 1
  else: cmpIgnoreCase(a, b)

type SortKey = object
  isNum: bool
  num: float
  text: string                 # lower-cased, for the default text order

proc sortKey(s: string): SortKey =
  ## What `compareCells` compares, computed once per row.
  var f: float
  if s.len > 0 and parseFloat(s, f) == s.len and
     classify(f) notin {fcNan, fcInf, fcNegInf}:
    SortKey(isNum: true, num: f)
  else:
    SortKey(text: toLowerAscii(s))

proc cmpKeys(a, b: SortKey): int =
  if a.isNum and b.isNum: cmp(a.num, b.num)
  elif a.isNum: -1
  elif b.isNum: 1
  else: cmp(a.text, b.text)

proc sortByColumn*(g: StringGrid, col: int, ascending = true,
                   cmpProc: proc(a, b: string): int = nil) =
  ## Stable sort of the scrolling rows by column `col` (the fixed rows stay;
  ## row heights follow their rows). The default order is `compareCells`,
  ## with each row's key computed once.
  if col < 0 or col >= g.colCount or g.hasData: return   # the data has its order
  g.dismissHint()
  g.endEdit(false)
  let first = g.fixedRows
  let n = g.rowCount - first
  if n > 1:
    if g.fData.len < g.rowCount: g.fData.setLen(g.rowCount)
    var order = newSeq[int](n)
    for i in 0 ..< n: order[i] = first + i
    template textAt(r: int): string =
      (if col < g.fData[r].len: g.fData[r][col] else: "")
    if cmpProc != nil:
      order.sort(proc(x, y: int): int =
        result = cmpProc(textAt(x), textAt(y))
        if not ascending: result = -result
        if result == 0: result = cmp(x, y))
    else:
      var keys = newSeq[SortKey](n)
      for i in 0 ..< n: keys[i] = sortKey(textAt(first + i))
      order.sort(proc(x, y: int): int =
        result = cmpKeys(keys[x - first], keys[y - first])
        if not ascending: result = -result
        if result == 0: result = cmp(x, y))
    g.fRows.permuteSlots(first, order)
    var sorted = newSeq[seq[string]](n)
    for i in 0 ..< n: sorted[i] = move g.fData[order[i]]
    for i in 0 ..< n: g.fData[first + i] = move sorted[i]
  g.fSortCol = col
  g.fSortAsc = ascending
  g.invalidate()

method cellText*(g: StringGrid, col, row: int): string =
  result = g.cellOf(col, row)
  if g.onGetEditText != nil: g.onGetEditText(g, col, row, result)

method setCellText*(g: StringGrid, col, row: int, text: string) =
  g.cells[col, row] = text
  procCall setCellText(DrawGrid(g), col, row, text)

method clearSelectedCells*(g: StringGrid) =
  ## Only stored cells are visited, so selecting a million rows stays cheap.
  if g.onGetEditText != nil or g.hasData:
    procCall clearSelectedCells(DrawGrid(g))
    return
  let s = g.selection
  for r in max(s.top, 0) .. min(s.bottom, g.fData.len - 1):
    for c in max(s.left, 0) .. min(s.right, g.fData[r].len - 1):
      if r < g.fData.len and c < g.fData[r].len and
         g.fData[r][c].len > 0 and g.canEditCell(c, r):
        var val = ""
        if g.validateCell(c, r, val): g.setCellText(c, r, val)
  g.invalidate()

method measureColumn*(g: StringGrid, col: int): float32 =
  ## Width of the widest text among the header rows and the (at most) 400 rows
  ## below the first visible one; longer content further down is not sampled
  ## (use `onMeasureColumn` for exact auto-fit of huge grids).
  if g.onMeasureColumn != nil: return g.onMeasureColumn(g, col)
  var w = 0'f32
  let top = g.topRow
  let last = min(g.rowCount - 1, top + 400)
  proc see(g: StringGrid, r: int, w: var float32) =
    let s = g.cellOf(col, r)
    if s.len > 0:
      let bold = r < g.fixedRows or col < g.fixedCols
      w = max(w, g.textWidth(s, if bold: g.font.bold else: g.font))
  for r in 0 ..< g.fixedRows: g.see(r, w)
  for r in top .. last: g.see(r, w)
  w + 2 * CellPad + 2 + (if g.fSortCol == col and g.fixedRows > 0: 14'f32 else: 0'f32)

method drawCell*(g: StringGrid, c: Canvas, col, row: int, rect: RectF,
                 state: GridDrawStates) =
  if g.onDrawCell != nil:
    g.onDrawCell(g, c, col, row, rect, state)
    return
  if gdFixed notin state and g.getEditorKind(col, row) == gekCheckBox:
    let txt = if g.onGetEditText != nil: g.cellText(col, row) else: g.cellOf(col, row)
    g.drawCellCheck(c, rect, txt, state)
    return
  var r = rect
  let isHeader = gdFixed in state
  let sorted = isHeader and col == g.fSortCol and row == g.fixedRows - 1 and
               col >= g.fixedCols
  if sorted:
    r.w = max(r.w - 14, 0)
    let t = g.theme
    c.drawArrow(pointF(rect.right - 10, rect.y + rect.h / 2), 4,
                if g.fSortAsc: adUp else: adDown, t.textMuted)
  g.drawCellText(c, r, g.cellOf(col, row), state, g.colAlignments[col], isHeader)

method columnMoved*(g: StringGrid, fromCol, toCol: int) =
  let hi = max(fromCol, toCol)
  if fromCol - g.fFixedCols in 0 ..< g.fFieldIdx.len and
     toCol - g.fFixedCols in 0 ..< g.fFieldIdx.len:
    let f = g.fFieldIdx[fromCol - g.fFixedCols]
    g.fFieldIdx.delete(fromCol - g.fFixedCols)
    g.fFieldIdx.insert(f, toCol - g.fFixedCols)
  for r in 0 ..< g.fData.len:
    if g.fData[r].len == 0: continue
    if g.fData[r].len <= hi: g.fData[r].setLen(hi + 1)
    let v = g.fData[r][fromCol]
    g.fData[r].delete(fromCol)
    g.fData[r].insert(v, toCol)
  if g.fAligns.len <= hi: g.fAligns.setLen(hi + 1)
  let a = g.fAligns[fromCol]
  g.fAligns.delete(fromCol)
  g.fAligns.insert(a, toCol)
  if g.fSortCol >= 0: g.fSortCol = remapColumn(g.fSortCol, fromCol, toCol)
  procCall columnMoved(DrawGrid(g), fromCol, toCol)

method fixedCellClicked*(g: StringGrid, col, row: int) =
  procCall fixedCellClicked(DrawGrid(g), col, row)
  if row == g.fixedRows - 1 and col >= g.fixedCols:
    if g.onHeaderClick != nil: g.onHeaderClick(g, col)
    if g.fSortOnHeader:
      g.sortByColumn(col, not (g.fSortCol == col and g.fSortAsc))

# --------------------------------------------------------------- data source

proc bindSizes(g: StringGrid) =
  if not g.hasData or g.fDataSync: return
  let cols = g.fFixedCols + g.fFieldIdx.len
  let rows = g.fFixedRows + g.fClient.source.count
  if g.colCount == cols and g.rowCount == rows: return
  g.fDataSync = true
  try:
    if g.fData.len > g.fFixedRows: g.fData.setLen(g.fFixedRows)
    g.colCount = cols
    g.rowCount = rows
  finally: g.fDataSync = false

proc followIndex(g: StringGrid) =
  let i = g.fClient.source.index
  if i < 0 or g.row == g.fFixedRows + i: return
  let was = g.fDataSync
  g.fDataSync = true
  try: g.row = g.fFixedRows + i
  finally: g.fDataSync = was

proc bindData(g: StringGrid) =
  ## Takes over the columns and rows of the source.
  if not g.hasData: return
  let s = g.fClient.source
  g.fBoundTo = s.data
  g.fFieldIdx.setLen(0)
  if g.fDataFields.len == 0:
    for i in 0 ..< s.data.fieldNames().len: g.fFieldIdx.add i
  else:
    for name in g.fDataFields:
      let f = s.fieldIndex(name)
      if f >= 0: g.fFieldIdx.add f
  g.endEdit(false)
  g.bindSizes()
  g.followIndex()
  g.invalidate()

proc dropData(g: StringGrid) =
  ## The rows that were shown are gone. A grid that showed none keeps its own,
  ## as in the designer.
  g.fFieldIdx.setLen(0)
  if g.fBoundTo == nil: return
  g.fBoundTo = nil
  g.endEdit(false)
  g.errorText = ""
  if g.rowCount > g.fFixedRows: g.rowCount = g.fFixedRows
  g.invalidate()

method dataChanged(c: GridClient, change: DataChange, row: int) =
  let g = c.grid
  if not g.hasData:                     # the source lost its data
    g.dropData()
    return
  case change
  of dcRow: g.invalidate()
  of dcReset:
    # another list has other fields; the same one keeps the order of the columns
    if g.fBoundTo != c.source.data: g.bindData()
    else:
      g.endEdit(false)
      g.bindSizes()
      g.followIndex()
      g.invalidate()
  of dcInserted, dcDeleted:
    let was = g.fDataSync
    g.fDataSync = true
    try:
      if change == dcInserted: g.insertRow(g.fFixedRows + row)
      else: g.deleteRow(g.fFixedRows + row)
    finally: g.fDataSync = was
    g.bindSizes()                       # when a handler changed more meanwhile
    g.followIndex()

method indexChanged(c: GridClient) =
  if c.grid.hasData and not c.grid.fDataSync: c.grid.followIndex()

method flush(c: GridClient): bool = c.grid.endEdit(true)

method sourceFreed(c: GridClient) =
  c.source = nil
  c.grid.fClient = nil
  c.grid.dropData()

method rowLeaving*(g: StringGrid, newRow: int): bool =
  result = procCall rowLeaving(DrawGrid(g), newRow)
  if not result or not g.hasData or g.fDataSync: return
  let s = g.fClient.source
  g.errorText = ""
  g.fDataSync = true
  try: result = s.moveTo(newRow - g.fFixedRows)
  finally: g.fDataSync = false
  if g.fClient == nil or g.fClient.source != s: return
  g.bindSizes()
  # a handler of the source went to yet another row
  if s.index != newRow - g.fFixedRows:
    g.followIndex()
    result = false

method validateCell*(g: StringGrid, col, row: int, value: var string): bool =
  result = procCall validateCell(DrawGrid(g), col, row, value)
  if not result or not g.isDataCell(col, row): return
  if col - g.fFixedCols >= g.fFieldIdx.len: return false
  # Stored here, where it can still be refused; `setCellText` then finds it done.
  var message = ""
  result = g.fClient.source.storeField(row - g.fFixedRows,
                                       g.fFieldIdx[col - g.fFixedCols], value, message)
  g.errorText = message

method editEnded*(g: StringGrid) =
  if g.hasData: g.errorText = ""
  procCall editEnded(DrawGrid(g))

method getEditorKind*(g: StringGrid, col, row: int): GridEditorKind =
  ## A `bool` field has check boxes unless `colEditors` or the event says other.
  result = procCall getEditorKind(DrawGrid(g), col, row)
  if result == gekText and g.onGetEditorKind == nil and g.isDataCell(col, row) and
     col - g.fFixedCols < g.fFieldIdx.len and
     g.fClient.source.data.fieldKind(g.fFieldIdx[col - g.fFixedCols]) == dkBool:
    result = gekCheckBox

func dataSource*(g: StringGrid): DataSource =
  if g.fClient == nil: nil else: g.fClient.source
proc `dataSource=`*(g: StringGrid, s: DataSource) =
  ## Shows the rows of `s`, read when they are painted. The current row and
  ## `s.index` follow each other, and edited cells are stored in the data.
  if s == g.dataSource or not g.fFollows: return
  g.endEdit(false)
  if g.fClient != nil: g.fClient.source.removeClient(g.fClient)
  g.fClient = nil
  if s != nil:
    g.fClient = GridClient(grid: g, source: s)
    s.addClient(g.fClient)
  if not g.hasData: g.dropData()
  g.bindData()

func dataFields*(g: StringGrid): seq[string] = g.fDataFields
proc `dataFields=`*(g: StringGrid, names: seq[string]) =
  ## The fields to show, one per scrolling column; empty (default): all.
  if names == g.fDataFields: return
  g.fDataFields = names
  g.bindData()

proc ownRows*(g: StringGrid) =
  ## For a descendant with rows of its own: `dataSource` does nothing.
  g.fFollows = false

method releaseResources*(g: StringGrid) =
  if g.fClient != nil:
    g.fClient.source.removeClient(g.fClient)
    g.fClient = nil
  procCall releaseResources(DrawGrid(g))

proc initStringGrid*(g: StringGrid, owner: Component = nil) =
  g.initDrawGrid(owner)
  g.fFollows = true
  g.fSortCol = -1
  g.fSortAsc = true
  g.fOptions = {goThumbTracking, goColSizing, goRangeSelect, goEditing, goTabs}

proc newStringGrid*(parent: Container = nil, left = 0'f32, top = 0'f32,
                    width = -1'f32, height = -1'f32): StringGrid {.discardable.} =
  new result
  result.initStringGrid(parent)
  result.placeControl(parent, left, top, width, height)

# --------------------------------------------------- design-time text form

proc cellLines*(g: StringGrid): seq[string] =
  ## The cell contents as rows of text: one entry per row, its cells separated
  ## by tab characters (what a form file stores for `cells`). Trailing empty
  ## cells and rows are left out; a tab or line break inside a cell is stored
  ## as a space.
  result = @[]
  for r in 0 ..< min(g.fData.len, g.rowCount):
    var cells: seq[string]
    for c in 0 ..< min(g.fData[r].len, g.colCount):
      cells.add g.fData[r][c].multiReplace(("\t", " "), ("\n", " "), ("\r", " "))
    while cells.len > 0 and cells[^1].len == 0: cells.setLen(cells.len - 1)
    result.add cells.join("\t")
  while result.len > 0 and result[^1].len == 0: result.setLen(result.len - 1)

proc `cellLines=`*(g: StringGrid, v: seq[string]) =
  ## Replaces all cells by the rows of `v` (see `cellLines`); text outside the
  ## grid is dropped, so set it after `colCount` and `rowCount`.
  g.dismissHint()
  g.endEdit(false)
  g.fData.setLen(0)
  for r, line in v:
    if r >= g.rowCount: break
    let cellTexts = line.split('\t')
    for c, text in cellTexts: g.putCell(c, r, text)
  g.invalidate()
