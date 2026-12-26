# DrawGrid and StringGrid

Scrolling tables with frozen header rows and columns (Delphi `TDrawGrid` and
`TStringGrid`). `StringGrid` stores text per cell. `DrawGrid` stores nothing: you
paint each cell yourself, so it suits big or computed data.

## Quick example

```nim
let grid = newStringGrid(form, 16, 16, 420, 200)
grid.colCount = 3
grid.rowCount = 4
grid.fixedRows = 1                              # header row
grid.cells[0, 0] = "Item"
grid.cells[1, 0] = "Qty"
grid.cells[2, 0] = "Price"
grid.cells[0, 1] = "Pen"
grid.cells[1, 1] = "12"
grid.options = {goColSizing, goEditing, goTabs} # resize columns, edit in place
grid.colWidths[0] = 160
grid.onSelectionChanged = proc(sender: Control) =
  echo "cell ", grid.col, ",", grid.row, " = ", grid.cells[grid.col, grid.row]
```

A `DrawGrid`:

```nim
let big = newDrawGrid(form, 16, 230, 420, 120)
big.colCount = 50
big.rowCount = 1_000_000
big.fixedRows = 1
big.onDrawCell = proc(sender: Control, c: Canvas, col, row: int,
                      rect: RectF, state: GridDrawStates) =
  big.drawCellText(c, rect, $col & "," & $row, state)
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `colCount`, `rowCount` | int | Size, including fixed cells |
| `fixedCols`, `fixedRows` | int | Frozen header cells |
| `defaultColWidth`, `defaultRowHeight` | float32 | Defaults (64 and 24) |
| `minColWidth`, `minRowHeight` | float32 | Minimum sizes while dragging or auto-fitting (defaults 16 and 8) |
| `colWidths[c]`, `rowHeights[r]` | float32 | Per-slot overrides. In a form file `colWidths = '64, 120, 64'` / `rowHeights = '24, 40'` (every slot, comma-separated; not written while all are the default) |
| `options` | `GridOptions` | `goRangeSelect`, `goRowSelect`, `goColSizing`, `goRowSizing`, `goColMoving`, `goEditing`, `goTabs`, `goAlwaysShowEditor`, and `goThumbTracking` (accepted for VCL code; scrolling always follows the thumb) |
| `col`, `row` | int | Current cell (never a fixed one) |
| `selection` | `GridRect` | Selected range (inclusive) |
| `horzLines`, `vertLines`, `hotTrack` | bool | Look |
| `showClippedHints` | bool | Expose clipped cell text in a tooltip on hover and keyboard focus (default true; skipped when `onDrawCell` is set) |
| `borderStyle` | `BorderStyle` | `bsSingle` (default) or `bsNone`: no border, no focus ring and square corners, so the control can sit flush in a panel |
| `StringGrid.cells[c, r]` | string | Cell text. Also `rows[r]`, `cols[c]` as `seq[string]` |
| `StringGrid.cellLines` | `seq[string]` | The cells as text, one row per entry, cells separated by tabs (the `cells` property of a form file). Set it after `colCount` / `rowCount` |
| `StringGrid.colAlignments[c]` | `HAlign` | Column text alignment. In a form file and the Object Inspector `colAlignments = 'taLeft, taRight'`; in code the same text is `colAlignmentsText` |
| `colEditors[c]` | `GridEditorKind` | Editor kind per column: `gekText` (default), `gekList` (pick list only), `gekCombo` (pick or type), `gekCheckBox` (`"true"`/`"1"`/`"yes"` checked), `gekButton` (text with a `"..."` button). Form file: `colEditors = 'gekText, gekList'` (`colEditorsText` in code) |
| `colPickLists[c]` | `seq[string]` | Drop-down items for `gekList` / `gekCombo`. Form file: `colPickLists` string list, one tab-separated line per column (`colPickListsLines` in code) |
| `StringGrid.sortOnHeaderClick` | bool | Click a header to sort |
| `StringGrid.dataSource`, `dataFields` | `DataSource`, `seq[string]` | Bind rows to a [DataSource](datasource.md) (empty `dataFields` shows all fields) |
| `color` | Color | Own background: the cell area; fixed (header) cells are a shade of it. Set it and `parentColor` turns off |
| `font.color` | Color | Text color (VCL `Font.Color`); alpha 0 (the default) uses the theme's text color. `fontColor` is a shortcut |

## Events

| Event | Description |
|---|---|
| `onSelectCell(sender, col, row, canSelect: var bool)` | Veto a move |
| `onSelectionChanged` | The selection moved |
| `onDrawCell(sender, canvas, col, row, rect, state)` | DrawGrid: paint a cell |
| `onGetEditText`, `onSetEditText` | Editing hooks for a DrawGrid |
| `onValidateCell(sender, col, row, value: var string, accept: var bool)` | Validate or adjust a changed value before storing it; refusing keeps the editor open (cancels on focus loss to another control) |
| `onGetEditorKind(sender, col, row, kind: var GridEditorKind)` | Override the editor kind per cell (defaults to `colEditors[col]`) |
| `onGetPickList(sender, col, row, items: var seq[string])` | Override the pick list per cell (defaults to `colPickLists[col]`) |
| `onEditButtonClick(sender, col, row)` | The `"..."` button of a `gekButton` cell was clicked or Ctrl+Enter was pressed |
| `onFixedCellClick(sender, col, row)` | A header cell was clicked |
| `StringGrid.onHeaderClick(sender, col)` | The bottom header row of column `col` was clicked (runs before `sortOnHeaderClick`) |
| `onMeasureColumn(sender, col)` | The width a double click on a column border gives (DrawGrid) |
| `onColWidthChanged`, `onRowHeightChanged` | After a resize |
| `onColumnMoved(sender, fromCol, toCol)` | After a column was moved (`goColMoving` or `moveColumn`) |

## Methods

| Method | Description |
|---|---|
| `cellRect(c, r)`, `cellAt(point)`, `makeVisible(col, row)` | Geometry and scrolling |
| `cellHint(col, row)` | Complete text for cell `(col, row)` when clipped and eligible for a tooltip (`""` otherwise) |
| `setSelection(l, t, r, b)`, `selectCell(c, r)`, `selectAll()` | Selection |
| `startEdit()`, `endEdit(commit): bool`, `cancelEdit()` | In-place editor (`endEdit` returns whether the edit ended) |
| `autoFitColumn(c)`, `setColWidth`, `setRowHeight`, `resetSizes()` | Sizes |
| `moveColumn(fromCol, toCol)` | Reorder a scrolling column (what dragging a header does) |
| `copySelection()`, `pasteFromClipboard()`, `clearSelectedCells()` | Clipboard (tab separated) |
| StringGrid: `insertRow`, `deleteRow`, `clearCells`, `sortByColumn(col, ascending)` | Data |

## Tips

* Navigation shares its row logic with ListBox: Home and End go to the first and
  last column of the row (Ctrl: of the grid), PageUp and PageDown to the last
  fully visible row, then by a page. Typing does not search: it starts the
  editor with that text (when `goEditing` is set).
* Only visible cells are drawn, so a million rows scroll fine.
* Fixed cells never become the current cell.
* In a DrawGrid, `rect` excludes the 1 px grid line. Use `cellTextColor(state)` and
  `drawCellText` for theme-correct text.
* Without `goEditing`, cells are read-only. Enter or F2 starts editing.
* `autoFitColumn` measures the header rows and at most 400 rows below the first
  visible one; for exact auto-fit of huge grids handle `onMeasureColumn`.
* **Column dragging**: add `goColMoving` to `options`, then drag a header cell
  (a cell of the fixed rows) sideways. A bar shows where the column lands, the
  grid scrolls at the edges, and the column ends up where you let go. A click
  without movement is still a header click, but it fires on release (so a
  sorting header and a draggable header can be the same cell). Fixed columns
  never move and nothing moves into them.

  A StringGrid moves the cells, widths, alignments and the sort arrow by
  itself. A DrawGrid owns no data, so you remap yours in `onColumnMoved`; the
  column that was `fromCol` is now `toCol` and those in between shifted by one:

  ```nim
  var order = @[0, 1, 2, 3, 4]            # which data column each grid column shows
  grid.options = grid.options + {goColMoving}
  grid.onColumnMoved = proc(sender: Control, fromCol, toCol: int) =
    let v = order[fromCol]
    order.delete(fromCol)
    order.insert(v, toCol)
  grid.onDrawCell = proc(sender: Control, c: Canvas, col, row: int,
                         rect: RectF, state: GridDrawStates) =
    grid.drawCellText(c, rect, $order[col] & "," & $row, state)
  ```

  The current cell and the selection follow the moved column.
* Scrolling is exact for millions of rows: positions are float64 inside
  (`scrollPosY`, `contentH`), `cellRect` / `cellAt` / `topRow` agree at any
  offset.

## At design time

`fixedCols`, `fixedRows`, `colCount`, `rowCount`, `defaultColWidth`,
`defaultRowHeight`, `colWidths` and `rowHeights` are ordinary properties. A
StringGrid's `cells` opens a dialog (`StringGridDlgForm` of
`nimvcl/controls/propeditors`): an editable grid (type, Tab and arrows move,
Ctrl+V pastes a block) with Add / Delete row and column; OK applies `colCount`,
`rowCount`, `colWidths` and the cells. Deleting a column shifts the following
widths with their cells. Size setters ignore NaN and infinite values.
In the form file `cells` is a string list, one entry
per row with its cells separated by a tab (`\09`); trailing empty cells and rows
are left out, and a tab or line break inside a cell is saved as a space:

```
(cells (list "Item\09Qty\09Price" "Pen\0912"))
```

`cells`, `colWidths` and `rowHeights` are applied after `colCount` and
`rowCount`. In code the text forms are `cellLines`, `colWidthsText` and
`rowHeightsText`.

[Back to the index](../README.md)
