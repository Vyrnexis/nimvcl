# TreeView

A scrolling tree of nodes (Delphi `TTreeView`), fast with 100,000 nodes, with
optional columns.

## Quick example

```nim
let tree = newTreeView(form, 16, 16, 240, 220)
let root = tree.items.addChild(nil, "Projects")      # nil parent = top level
let app = root.addChild("app")
app.addChild("main.nim")
app.addChild("util.nim")
root.addChild("docs")
root.expand()

tree.onChange = proc(sender: Control, node: TreeNode) =
  echo "selected ", node.text
```

## Common properties

TreeView:

| Name | Type | Description |
|---|---|---|
| `items` | `TreeItems` | `addChild(parent, text)`, `add(sibling, text)`, `insert(sibling, text)`, `delete(node)`, `clear`, `find(text)`, `count`, `top(i)` |
| `selected` | `TreeNode` | Focused node (nil = none). Settable |
| `dropTarget` | `TreeNode` | Node highlighted as the current drag-over target (nil = none) |
| `images` | `ImageList` | Icons for `imageIndex` |
| `multiSelect`, `extendedSelect` | bool | Multiple selection |
| `checkboxes`, `propagateChecks` | bool | Check boxes on nodes |
| `showLines`, `showButtons`, `showRoot`, `rowSelect`, `hideSelection` | bool | Look (`hideSelection` hides the selection tint while unfocused) |
| `columns` | `TreeColumns` | Empty for a plain tree, see [Columns](#columns) |
| `showHeader`, `gridLines` | bool | The header (default true) and lines of a tree with columns |
| `sortColumn`, `sortOrder` | int, `SortOrder` | Where the header shows an arrow (-1: nowhere) |
| `showClippedHints` | bool | Show the full text of a clipped label as a hint (default true) |
| `indent`, `itemHeight` | float32 | Metrics (`itemHeight` 0 = automatic) |
| `readOnly` | bool | Disable in-place rename |
| `slowClickDelay` | int | Milliseconds before a second click on the selected node starts in-place rename |
| `typeAheadTimeout` | int | Milliseconds before a typed prefix is forgotten (default 1000) |
| `borderStyle` | `BorderStyle` | `bsSingle` (default) or `bsNone`: no border, no focus ring and square corners, so the control can sit flush in a panel |
| `color` | Color | Own background: the tree background; hover rows are a shade of it. Set it and `parentColor` turns off |
| `font.color` | Color | Text color (VCL `Font.Color`); alpha 0 (the default) uses the theme's text color. `fontColor` is a shortcut |

TreeNode: `text`, `bold`, `textColor` (alpha 0 = theme colour), `data` (`RootRef`),
`tag`, `subItems`, `imageIndex`, `selectedIndex`, `expanded`, `hasChildren`, `checked`,
`parent`, `level`, `index`, `children`, `childCount`.

## Events

| Event | Description |
|---|---|
| `onChange(sender, node)` | Selection moved |
| `onChanging(sender, node, allow: var bool)` | Veto a selection change |
| `onExpanding`, `onCollapsing` (`allow`), `onExpanded`, `onCollapsed` | Expand and collapse |
| `onEditing`, `onEdited(sender, node, text: var string)` | In-place rename |
| `onChecked(sender, node)` | A check box toggled |
| `onColumnClick`, `onColumnResize(sender, column)` | The header was clicked, or a border dragged |
| `onCustomDrawItem` | Owner draw |
| `onCustomDrawSubItem` | Owner draw of one cell after the first column |

## Methods

| Method | Description |
|---|---|
| `node.addChild(text)`, `node.insert(index, text)`, `node.delete()`, `node.clear()` | Edit the tree |
| `node.moveTo(dest, mode)` | Move a node (and its subtree) relative to `dest` (`naAdd`, `naAddFirst`, `naAddChild`, `naAddChildFirst`, `naInsert`) |
| `customSort(cmp, recurse)`, `alphaSort(recurse)` | Sort the tree or a node's children stably without expanding lazy nodes |
| `node.expand(recursive)`, `collapse`, `expandAll()`, `collapseAll()` | Open and close |
| `node.makeVisible()`, `tree.ensureVisible(node)` | Scroll into view |
| `beginUpdate()` / `endUpdate()` | Batch many changes |
| `beginEdit(node)` / `endEdit(cancel)` | Rename |
| `selectedNodes()`, `isSelected(node)` | Multi-select |
| `nodeHint(node)` | Complete text when `node` is clipped and eligible for a tooltip (`""` otherwise) |
| `nodeAt(point)` | Hit test |

## Columns

```nim
tree.columns.add("Name", 180)
tree.columns.add("Size", 80, taRight)
tree.rowSelect = true
let src = tree.items.addChild(nil, "src")
src.addChild("main.nim").subItems = @["14 KB"]

tree.onColumnClick = proc(sender: Control, column: TreeColumn) =
  tree.sortByColumn(column.index,
    if tree.sortColumn == column.index and tree.sortOrder == soAscending: soDescending
    else: soAscending)
```

Column 0 holds the tree, `node.subItems[k]` is the text of column k + 1, as in a
[ListView](listview.md). `node.columnText(col)` reads and
`node.setColumnText(col, text)` changes one cell. Drag a border in the header to
resize a column, or double click it to fit the column to its content
(`tree.autoFitColumn(index)`). The header scrolls sideways with the rows.

TreeColumn: `caption`, `width`, `minWidth` (20), `maxWidth` (0 = no limit),
`alignment`, `resizable`, `tag`, `index`. `tree.columns` has `add`, `delete(index)`,
`move(from, to)` (the texts move too), `len` and `[]`.

`sortByColumn` compares texts, so "14 KB" comes before "2 KB"; use
`customSort` for numbers.

## Tips

* **Lazy children**: set `node.hasChildren = true` to show an expander, then add
  the real children in `onExpanding`. It fires on every expand, so check
  `node.childCount == 0`.
* Wrap bulk inserts in `beginUpdate` / `endUpdate`.
* Keep your own object in `node.data` (derive from `RootObj`) or an int in `tag`.
* Keys: arrows, Left/Right to collapse and expand (Left on a collapsed node goes
  to its parent), `*` (expand everything below), `+` / `-`, Space, F2 to rename. Home, End, PageUp, PageDown and
  type-ahead (on the visible nodes' text; `typeAheadTimeout`, 1000 ms) work as
  in ListBox.

## At design time

`items` opens the items editor (`ItemsDlgForm` of `nimvcl/controls/propeditors`,
like Delphi's): the nodes with Add (a sibling), Add child, Delete (with the
sub-tree), Up, Down (past a sibling with its sub-tree), Indent and Outdent, and
for the selected node its text, sub-items, image index, selected image index and check
state. In the form file the data is four string lists, applied in this order
(expansion is not stored):

```
(items (list "Root" "  Child" "Second"))
(itemImages (list "0" "1"))
(itemSelectedImages (list "-1" "2"))
(checkedItems (list "1"))
```

`items` has two spaces per level and a tab (`\09`) before each sub-item. The
images are one index per node in outline order, and `checkedItems` the outline
indexes of the checked nodes.

`columns` opens the collection editor. In code: `nodeLines`, `itemImages`, `itemSelectedImages` and `checkedItems`. With
`propagateChecks`, a grayed parent is derived from its children and not listed.
The inspector lists only `items`; the other lists are edited by its dialog.

[Back to the index](../README.md)
