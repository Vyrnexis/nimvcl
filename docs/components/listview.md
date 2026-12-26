# ListView

Items shown as a report with columns, as a list, or as icons
(Delphi `TListView`).

## Quick example

```nim
let lv = newListView(form, 16, 16, 420, 200)
lv.viewStyle = vsReport
lv.columns.add("Name", 180)
lv.columns.add("Size", 80)
lv.items.add("readme.md", "2 KB")            # caption, then sub-items
lv.items.add("main.nim", "14 KB")

lv.onSelectItem = proc(sender: Control, item: ListItem, selected: bool) =
  if selected: echo item.caption, " / ", item.subItems[0]
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `viewStyle` | `ListViewStyle` | `vsReport`, `vsList`, `vsSmallIcon`, `vsIcon` |
| `columns` | `ListColumns` | `add(caption, width)`, `[i]`, `delete`, `clear` |
| `items` | `ListItems` | `add(caption, sub...)`, `insert`, `delete`, `clear`, `[i]`, `count` |
| `itemIndex` | int | Focused item; -1 for none |
| `dropTarget` | int | Item highlighted as the current drag-over target (`-1` for none) |
| `ownerData`, `itemsCount` | bool, int | Virtual mode: supply rows on demand through `onData` |
| `dataSource`, `dataFields` | `DataSource`, `seq[string]` | Read-only binding to a [DataSource](datasource.md) (empty `dataFields` shows all fields) |
| `multiSelect`, `extendedSelect` | bool | Multi-select |
| `checkboxes` | bool | A check box per item |
| `showHeader`, `gridLines`, `rowSelect`, `hotTrack` | bool | Report look |
| `itemHeight`, `cellWidth` | float32 | Row height and icon/list cell width |
| `showClippedHints` | bool | Expose clipped captions and sub-items in a tooltip on hover and keyboard focus (default true; cells suppressed by custom draw are skipped) |
| `smallImages`, `largeImages` | `ImageList` | Icons; items use `imageIndex` |
| `sortColumn`, `sortOrder` | int, `SortOrder` | Arrow in the header (you do the sorting) |
| `allowColumnReorder` | bool | Drag report headers to reorder columns visually (display order; default false) |
| `readOnly` | bool | Disable in-place rename |
| `typeAheadTimeout` | int | Milliseconds before a typed prefix is forgotten (default 1000) |
| `borderStyle` | `BorderStyle` | `bsSingle` (default) or `bsNone`: no border, no focus ring and square corners, so the control can sit flush in a panel |
| `color` | Color | Own background: the items area; the header and hover are shades of it. Set it and `parentColor` turns off |
| `font.color` | Color | Text color (VCL `Font.Color`); alpha 0 (the default) uses the theme's text color. `fontColor` is a shortcut |

ListItem: `caption`, `subItems`, `imageIndex`, `checked`, `selected`, `data`, `tag`, `index`.

ListColumn: `caption`, `width`, `minWidth`, `maxWidth`, `alignment`, `resizable`, `stretch`, `tag`, `index`.

## Events

| Event | Description |
|---|---|
| `onSelectItem(sender, item, selected)` | One call per item whose selection changed |
| `onSelectionChanged(sender, added, removed)` | One call per selection change, with the sorted indices that became selected and the ones that no longer are |
| `onChange` | Focus or selection changed |
| `onItemDblClick(sender, index, column)` | Double click on an item (not the header or empty space); `column` is the report-view column under the pointer, -1 in other views |
| `onItemChecked(sender, item)` | A check box toggled |
| `onColumnClick(sender, column)` | Header clicked: sort here |
| `onColumnResize`, `onColumnMoved(sender, fromIndex, toIndex)`, `onEditing`, `onEdited` | Resize, reorder and rename |
| `onData(sender, item)` | Virtual mode: fill an item |
| `onCustomDrawItem`, `onCustomDrawSubItem` | Owner draw |

## Methods

| Method | Description |
|---|---|
| `sortByColumn(col, order)`, `sortItems(cmp)` | Sort the items |
| `selectedIndices()`, `selected(i)`, `selCount`, `setSelected(i, v)`, `selectAll()` | Read and change the selection |
| `setSelection(indices, focus = -1)` | Replace the whole selection in one step |
| `clearSelection()` | Select nothing |
| `autoFitColumn(index)` | Size column `index` to its header and cells (double-clicking its right border does the same) |
| `makeVisible(i)`, `itemAt(point)` | Scrolling and hit test |
| `cellHint(i, col = 0)` | Complete text for item `i` (and report column `col`) when clipped and eligible for a tooltip ("" otherwise) |
| `beginEdit(i)` / `endEdit(cancel)` | Rename |
| `refreshData()` | Virtual mode: data changed |

## Tips

* **Virtual mode** for huge data: set `ownerData = true`, `onData` and
  `itemsCount = n`. `onData` fills `item.caption` and `item.subItems` for painted
  rows only.

  ```nim
  lv.ownerData = true
  lv.onData = proc(sender: Control, item: ListItem) =
    item.caption = "Row " & $item.index
  lv.itemsCount = 1_000_000
  ```
* `itemIndex = i` selects exactly item `i`. To select many from code, call
  `lv.setSelection([2, 5, 9], focus = 5)`: it fires `onChange` once and
  `onSelectItem` only for items whose state changed, and it is fast even with
  100,000 selected rows in virtual mode. Plain Space toggles the focused item
  when `multiSelect` is on and `extendedSelect` is off.
* **Big selections**: `selectAll()`, `clearSelection()` or `setSelection` on
  100,000 rows call `onSelectItem` 100,000 times (in virtual mode each call can
  reach `onData`). When you only need to know *that* and *what* changed, use
  `onSelectionChanged`: it fires once per change (also when selected items are
  deleted or `itemsCount` shrinks) and leaves `onSelectItem` free to stay nil,
  in which case nothing per item is computed. With both set, the per-item calls
  come first, then `onSelectionChanged`, then `onChange`. When a virtual list
  shrinks, these handlers see the new count and selection. Removed items carry
  only their old index, so `onData` never needs to read a deleted row.

  ```nim
  lv.onSelectionChanged = proc(sender: Control, added, removed: openArray[int]) =
    echo added.len, " selected, ", removed.len, " deselected"
  ```
* Millions of rows scroll to the exact pixel (the scroll position is float64):
  a 5,000,000-row virtual list is fine; `itemRect(i)` and `itemAt(point)` agree
  with what is painted at every position.
* **Keys** (shared by ListBox, ListView, TreeView and the grids): Up, Down, Home,
  End, PageUp and PageDown move the focus; PageDown goes to the last fully
  visible row and, when already there, by a page. **Type-ahead**: printable
  ASCII keys (letters, digits; with Shift only letters) jump to the next
  item caption starting with what you typed; further keys within `typeAheadTimeout` ms
  (default 1000) extend the prefix. A space only counts inside a prefix, and
  Ctrl or Alt combinations are never type-ahead.
* **Clipped text hints**: When `showClippedHints` (default `true`) and
  `Application.showHint` are enabled, clipped captions and report sub-items
  show their complete text in a tooltip on hover (per cell, including when
  `rowSelect` is false) and after keyboard navigation (combining clipped
  columns in the focused row). Escape and inline editing dismiss it. Scrolling,
  column resizing and `refreshData()` hide stale tooltips so recycled virtual
  rows always fetch fresh text. Cells where `onCustomDrawItem` or
  `onCustomDrawSubItem` sets `defaultDraw = false` (or that have not yet
  painted through default draw) are skipped to protect hidden or masked text.
* Sorting is yours: handle `onColumnClick` and call `sortByColumn`.
* Sub-item `k` is column `k + 1`; the caption is column 0.
* Drag the right edge of a column header to resize it, or double-click it to
  auto-fit (`autoFitColumn(index)`). With `ownerData` or more than 500 rows,
  `autoFitColumn` measures only the visible rows and a bounded margin (50 rows)
  around them. Set `ListColumn.stretch = true` to share leftover width among
  columns (at least `minWidth`, updated on resize and when the vertical scroll
  bar appears). Set `allowColumnReorder = true` to drag report headers to
  reorder columns visually (uses a display order so `columns[i]`, `sortColumn`,
  and `subItems` keep their logical indices, including in `ownerData` mode;
  `onColumnMoved(sender, fromIndex, toIndex)` reports the display positions;
  Escape or lost capture cancels).
* **Rubber-band selection**: In `multiSelect` mode, pressing on empty space
  (or right of the caption when `rowSelect` is false) and dragging draws a
  translucent band and selects touched items. Ctrl toggles against the initial
  selection, Shift adds, dragging near edges scrolls, and Escape restores.
  Pressing on an item keeps row drag-select behavior.

## At design time

`columns` opens the collection editor (caption, width, alignment...). `items`
opens the items editor (`ItemsDlgForm` of `nimvcl/controls/propeditors`, like
Delphi's): the items with Add, Delete, Up and Down, and for the selected one its
caption, sub-items (one per line), image index (into `smallImages`) and check
state. In the form file the data is three string lists, applied in this order:

```
(items (list "a.txt\0910" "b.txt\0920"))
(itemImages (list "0"))
(checkedItems (list "1"))
```

`items` has the caption, then the sub-items, separated by tabs (`\09`). `itemImages`
is the `imageIndex` of each item (trailing "none" left out), and `checkedItems` the
indexes of the checked items.

In code: `itemLines`, `itemImages` and `checkedItems` (all `seq[string]`). The
inspector lists only `items`; `itemImages` and `checkedItems` are edited by its
dialog.

[Back to the index](../README.md)
