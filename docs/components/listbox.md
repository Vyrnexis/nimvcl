# ListBox

A scrolling list of one-line items (Delphi `TListBox`), with multi-select, owner
draw and a virtual mode for huge lists.

## Quick example

```nim
let list = newListBox(form, 16, 16, 200, 160)
list.items = ["Apples", "Pears", "Plums"]
list.add "Cherries"
list.itemIndex = 0
list.onChange = proc(sender: Control) =
  let lb = ListBox(sender)
  if lb.itemIndex >= 0: echo "selected: ", lb[lb.itemIndex]
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `items` | list | `add`, `insert(i, s)`, `delete(i)`, `clear`, `items[i]`, `len`, `indexOf(s)` |
| `itemValues` | `seq[string]` | A value behind each item, such as a database key. `itemValue(i)`, `setItemValue(i, v)`; `selectedValue` reads or selects by value |
| `itemIndex` | int | Focused row; -1 for none. In single mode this is the selection |
| `count` | int | Number of items; settable in virtual mode (also in the designer, where rows appear once the program assigns `onData`) |
| `multiSelect` | bool | Several rows selectable |
| `extendedSelect` | bool | With `multiSelect`: Ctrl and Shift click ranges (default true) |
| `sorted` | bool | Keep sorted (case-insensitive) |
| `itemHeight` | float32 | Row height |
| `horizontalExtent` | float32 | Content width for the horizontal scrollbar (`0` = none) |
| `style` | `ListBoxStyle` | `lbStandard` or `lbOwnerDraw` (with `onDrawItem`) |
| `topIndex` | int | First visible row |
| `dropTarget` | int | Row highlighted as the current drag-over target (`-1` for none) |
| `showFocusRect` | bool | Draw the accent focus ring while focused (default true) |
| `typeAheadTimeout` | int | Milliseconds before a typed prefix is forgotten (default 1000) |
| `showClippedHints` | bool | Expose clipped item text in a tooltip on hover and keyboard focus (default true; skipped for `lbOwnerDraw`) |
| `borderStyle` | `BorderStyle` | `bsSingle` (default) or `bsNone`: no border, no focus ring and square corners, so the control can sit flush in a panel |
| `color` | Color | Own background: the list background; hover rows are a shade of it, selection keeps the theme colors. Set it and `parentColor` turns off |
| `font.color` | Color | Text color (VCL `Font.Color`); alpha 0 (the default) uses the theme's text color. `fontColor` is a shortcut |

## Events

| Event | Description |
|---|---|
| `onChange` | Selection changed |
| `onSelect` | The **user** changed the selection (after `onChange`) |
| `onDblClick` | Row double-clicked |
| `onData(sender, index): string` | Virtual mode: supply item text |
| `onMeasureItem(sender, index, height: var float32)` | Variable row heights (cached once per row in a prefix sum; call `remeasureItems()` to ask again) |
| `onDrawItem` | Owner draw an item |

## Methods

| Method | Description |
|---|---|
| `selected(i)`, `selectedIndices()`, `selCount` | Read the selection |
| `setSelected(i, v)`, `selectAll()`, `clearSelection()` | Change it |
| `setSelection(indices, focus = -1)` | Replace the whole selection in one step: one `onChange`; `focus` (default: the first index) becomes the focused row and is scrolled into view; out-of-range indices are ignored |
| `makeVisible(i)` | Scroll a row into view |
| `remeasureItems()` | Discard cached `onMeasureItem` heights and measure all rows again |
| `itemHint(i)` | Complete item text when row `i` is clipped and eligible for a tooltip ("" otherwise) |
| `indexAt(point)`, `itemRect(i)` | Hit testing |

## Data of an item

```nim
type ItemTag = ref object of RootObj
  id: int

list.addItem("Ada Lovelace", value = "17")
list.addItem("Alan Turing", value = "42", data = ItemTag(id: 42))
list.selectedValue = "42"
echo list.selectedValue, " ", list.itemData(list.itemIndex) != nil
```

Values and objects stay with their item when the list is sorted or changed.
Assigning `items` drops them.

## Tips

* **Virtual mode**: set `onData` and `count = 1_000_000`. Nothing is stored, and
  only visible rows are asked. `add`, `insert` and `sorted` do nothing then.

  ```nim
  list.onData = proc(sender: Control, index: int): string = "Row " & $index
  list.count = 1_000_000
  ```
* Millions of rows are fine: the scroll position is float64, so a 5,000,000-row
  virtual list scrolls to the exact pixel (`topIndex`, `itemRect`, `indexAt` and
  PageDown agree at any offset).
* Deleting the focused row sets `itemIndex` to -1. Turning `multiSelect` off
  keeps only the focused row selected.
* In virtual mode `clear`, `delete` and `items` do nothing: change `count`.
* With `sorted`, `insert` ignores the index.
* **Keys** (shared by ListBox, ListView, TreeView and the grids): Up, Down, Home,
  End, PageUp and PageDown move the focus; PageDown goes to the last fully
  visible row and, when already there, by a page. **Type-ahead**: printable
  ASCII keys (letters, digits; with Shift only letters) jump to the next
  item starting with what you typed; further keys within `typeAheadTimeout` ms
  (default 1000) extend the prefix. A space only counts inside a prefix, and
  Ctrl or Alt combinations are never type-ahead.
* **Clipped text hints**: When `showClippedHints` (default `true`) and
  `Application.showHint` are enabled, clipped items show their complete text
  in a tooltip after hovering or after keyboard navigation (Escape
  dismisses it). Scrolling, resizing and item changes hide stale tooltips so
  recycled virtual rows always fetch fresh text. Owner-drawn lists
  (`lbOwnerDraw`) are skipped so custom-masked or hidden text is never exposed.
* ListBox scrolls on its own. Wheel and keyboard scrolling work out of the box.

[Back to the index](../README.md)
