# ObjectInspector

A property grid for one or several objects: Delphi's Object Inspector. It reads
and writes properties through the [property registry](../guide/form-files.md), so
it works for every registered control and component (`Button`, `Edit`,
`MenuItem`, `Timer`, ...), and for your own classes once they are registered with
`registerClass`.

It is not part of the `import nimvcl` umbrella (the registry adds to compile
time): `import nimvcl/controls/inspector`.

## Quick example

```nim
import nimvcl
import nimvcl/controls/inspector

let form = newForm(nil, 700, 500)
let ok = newButton(form, "OK", 20, 20)
ok.name = "okButton"

let ins = newObjectInspector(form)
ins.align = alRight
ins.width = 320
ins.inspect(ok)                                   # show its properties

ins.onPropertyChanged = proc(sender: Control, target: Obj, prop: string) =
  echo objectName(target), ".", prop, " changed"
ins.onCreateHandler = proc(sender: Control, target: Obj, event: string): string =
  result = objectName(target) & event[2 .. ^1]    # e.g. okButtonClick
```

`examples/inspector_demo.nim` is a complete program: a form on the left, the
inspector on the right bound to the control you click, "Save .nif" and "Reload
from .nif".

## What it shows

* A title line (`okButton: Button`, or `3 objects selected`).
* The tabs **Properties** and **Events**, and a button that switches between
  rows grouped by category (collapsible) and one flat alphabetical list. When
  the inspector is narrow or uses a larger scaled font, the sort button moves
  onto the title row so tabs and the toggle never overlap (and switches to
  `"Grp"` when very tight).
* One row per property: `name | value`. A value that differs from the default of
  a fresh object of the same class is drawn **bold**. Composite properties and
  sets have a chevron: `font` expands into `family`, `size`, `style`, `color`; `margins`,
  `padding` and `constraints` into their four parts; `anchors` into one check box
  per element. The `font.family` value is an editable drop-down grouped as Bundled,
  Project (`onGetFontFamilies`, by default the registered families) and System
  (marked as possibly missing on other machines); a free name can be typed.
* The divider between the columns can be dragged. A double click on it makes the
  name column fit the longest name shown (`fitNameColumn` in code).

## Editing

Click a value (or select the row and press Enter):

| Property | Editor |
|---|---|
| string, int, float | an `Edit`; Enter applies, Esc cancels. A number that does not parse is rejected: the row stays in edit mode and `lastError` explains (`` `abc` is not a whole number ``) |
| enum, bool | a drop-down `ComboBox`; a double click cycles to the next value |
| colour | an editable combo: type `#rrggbb` or a palette name, or pick from the palette list; plus a "..." button and `Ctrl+Enter` to open `ColorDialog` (also on `font.color`) |
| font | expandable into `family`, `size`, `style`, and `color`; plus a "..." button and `Ctrl+Enter` to open `FontDialog` |
| reference to another object (`Label.focusControl`, `images`, `target`) | a combo of compatible named objects on the same form (excluding invalid self-references and non-focusable controls for `focusControl`) |
| `imageIndex` (when an `images` `ImageList` is linked) | a drop-down with thumbnail previews of the linked list's entries (`-1` for none) |
| string list (`items`, `lines`, `tabs`), image (`picture`), image list (`ImageList.images`), collection (`columns`, `panels`, `pages`, `buttons`, menu `items`) | a "..." button that calls `onEditExtra`; `attachEditors` (below) opens ready-made dialogs. Delete on an image row clears it |
| set element (`anchors.akLeft`) | a check box; one click toggles it |
| event | an editable combo of handler names; a double click on an empty row asks `onCreateHandler` for a new name |

Edits go through the registry (`setProp`), so a bad value raises nothing in the
inspector: it is reported in `lastError` (and drawn in a line at the bottom of the
inspector) and the old value stays. Before an edit is applied
`onPropertyChanging` can refuse it (see below). Every applied
change calls `onPropertyChanged(sender, target, propName)`; a sub-property is
reported by its dotted name (`font.size`, `anchors.akRight`). The inspector does
not repaint the target for you: the property setters already do.

With several targets (`inspect([a, b])`) the rows are the properties all of them
have, with the same type; a value shows when they agree and the cell is blank when
they do not. An edit applies to every target.

Keyboard: Up, Down, PageUp, PageDown, Home, End move the selection; Enter edits;
Esc cancels; Tab applies and edits the next row (Shift+Tab: the previous one,
entering the header toggle, Events, and Properties from the top of the grid;
Left/Right move between header controls, Enter/Space activate, Down/Esc return
to the rows); Left and Right collapse and expand; Space toggles a check box;
`Ctrl+Enter` opens the "..." picker dialog on colour, font, list, image, and
collection rows (including while an inline colour editor is open).

## Property editor dialogs

`import nimvcl/controls/propeditors` has the dialogs behind the "..." button:

```nim
import std/os
import nimvcl/controls/propeditors

let projectDir = "."
let host = newPropEditorHost(baseDir = projectDir, imagesDir = projectDir / "images")
host.onChanged = proc(target: Obj, prop: string) = echo "modified ", prop
host.onItemAdded = proc(parent, item: Obj) =       # a new collection item
  if item of Component and Component(item).name.len == 0:
    Component(item).name = "item"
attachEditors(ins, host)          # sets ins.onEditExtra
```

| Property kind | Dialog | What it does |
|---|---|---|
| `Color` (`color`, `font.color`) | `ColorDialogForm` (`newColorDlg`) | Live preview with alpha checkerboard, validated hex input, RGBA channels, and preset swatches; OK commits once via `setValue` |
| `FontSpec` (`font`) | `FontDialogForm` (`newFontDlg`) | Grouped family list (reusing `onGetFontFamilies`), filter, size spin/presets, style check boxes, and live preview; OK commits once via `setValue` |
| `seq[string]` | `StringListDlgForm` (`editStringList`) | A memo, one entry per line |
| `Image` | `PictureDlgForm` | Preview, Load... (a file dialog for PNG/JPG/BMP), Clear, OK, Cancel |
| `ImageList.images` | `ImageListDlgForm` | Thumbnails; Add... (several files), Delete, Up, Down |
| `StringGrid.cells` | `StringGridDlgForm` | An editable grid with Add / Delete row and column; OK also sets `colCount` / `rowCount` |
| `ListView.items`, `TreeView.items` | `ItemsDlgForm` | The Items Editor: Add, Add child / Indent / Outdent (tree), Delete, Up, Down, and per item the caption, sub-items (list), image index, selected image index (tree) and check state; OK sets `items`, `itemImages`, `itemSelectedImages` and `checkedItems` |
| collection (`pkCollection`) | `CollectionDlgForm` | The items with Add, Delete, Up, Down, and an inspector for the selected item (which offers these editors again, so menu items nest) |

A picked picture goes through `host.importFile`: a file inside `host.baseDir`
is stored relative to it, any other file is copied into `host.imagesDir`
(default `baseDir/images`; a number is appended when another file has the name)
and its relative path is stored. `loadPicture(host, path)` does the same without
a dialog.

The dialogs are plain forms (`newPictureDlg(host, image)`, `newImageListDlg`,
`newStringListDlg`, `newCollectionDlg`, `newStringGridDlg`, `newItemsDlg`) whose procs (`loadFile`, `clearPicture`,
`addFiles`, `moveSelected`, `addItem`, `deleteItem`, `moveItem`, ...) tests call
directly; `host.runModal` (default `showModal`) is what `attachEditors` uses to
run them, so a test replaces it to drive a dialog without showing anything.
Collections are registered with `addCollection(classInfo, name, childClass,
CollectionOps(...))` (`props_std` does it for `ListView.columns`,
`TreeView.columns`, `StatusBar.panels`, `PageControl.pages`, `ToolBar.buttons`,
`ActionList.actions`, and `items` of `MainMenu`, `PopupMenu` and `MenuItem`); the property is never stored, the items
are the object's child nodes in the form file.

## Properties

| Name | Type | Description |
|---|---|---|
| `tab` | `InspectorTab` | `itProperties` (default) or `itEvents` |
| `sortedFlat` | bool | `true`: one alphabetical list; `false`: grouped by category |
| `knownHandlers` | `seq[string]` | Handler names offered by the event editors |
| `splitX` | float32 | Width of the name column |
| `showClippedHints` | bool | Expose clipped titles, names and values in a tooltip on hover and keyboard focus (default true; never reveals hidden or password `Edit` text) |
| `target` | `Component` | Single inspected component (setting it calls `inspect`; nil when none or multiple) |
| `targets` | `seq[Obj]` | What is inspected (read-only) |
| `designer` | `FormDesigner` | When set, edits go through `designer.setProps`: each edit (all targets together) is one undo step of the designer. Default nil: properties are set directly |
| `lastError` | string | Why the last edit was rejected ("" when fine); shown at the bottom of the inspector until the next edit, `inspect` or Esc |

## Events

| Event | Description |
|---|---|
| `onPropertyChanging(sender, target: Obj, prop: string, newValue: PropValue, accept: var bool, message: var string)` | Before a value is applied, for each target. Set `accept = false` to refuse: nothing changes (with several targets one refusal stops the whole edit), `message` (or a default text) becomes `lastError` and shows in the error line, and a typed edit stays open. Also asked before a handler name is created by double click. `prop` is the dotted name (`font.size`) |
| `onPropertyChanged(sender, target: Obj, prop: string)` | A value was changed by the user (after it was applied) |
| `onPropertyChangedEx(sender, target: Obj, prop: string, oldValue, newValue: PropValue)` | Like `onPropertyChanged`, with the value before the edit and the one the property holds now (called first) |
| `onCreateHandler(sender, target: Obj, event: string): string` | Double click on an event row without a handler: return the name of a new handler (the application writes the stub), or "" to do nothing. When nil, `<Name><Event>` is used |
| `onEditExtra(sender, target: Obj, prop: string)` | The "..." button (or `Ctrl+Enter`) of a string list, image, image list, collection, colour, or font row was triggered. `attachEditors` handles all of them through `PropEditorHost`; when neither `onEditColor`/`onEditFont` nor `onEditExtra` is set, colour and font rows open the built-in `pickColor` / `pickFont` dialogs |
| `onEditColor(sender, target: Obj, prop: string, color: var Color): bool` | Optional override for colour rows (`color`, `font.color`); takes precedence over `onEditExtra`. Return `true` to apply `color` through `setValue` (validation, undo, multi-selection) or `false` on cancel |
| `onEditFont(sender, target: Obj, prop: string, spec: var FontSpec): bool` | Optional override for font rows (`font`); takes precedence over `onEditExtra`. Return `true` to apply `spec` through `setValue` or `false` on cancel |
| `onGetChoices(sender, target: Obj, prop: string): seq[Obj]` | The objects an object-reference property offers (filtered by the property's class). When nil, the named objects of the target's form are found by walking up from the target; set it when the target lives inside a design surface |
| `onGetHandlers(sender, target: Obj, event: string): seq[string]` | More handler names for the event editor, besides `knownHandlers` |
| `onSelectionChanged` | The selected row changed |
| `onContextMenu(sender, prop: string, p: PointF)` | A right click was released over the inspector. The row under the cursor was already selected by the press; `prop` is its dotted property name ("" over a category, empty space or the header) and `p` the point in the inspector's client coordinates (`clientToForm(p)` for a popup). It runs before the control's own `popupMenu` is served, so the host can enable or hide that menu's items for the row |
| `isOverridden(sender, prop: string): bool` | Host predicate for inherited forms: does the value of `prop` (dotted) differ from the ancestor's? Such rows draw their **name** in bold (the bold *value* still means "differs from a fresh object"). The answer is cached per row until `refresh` or the next `inspect`; `ins.overridden(prop)` reads it |

## Methods

| Method | Description |
|---|---|
| `inspect(obj)`, `inspect(objs)`, `inspect(newSeq[Obj]())` | Choose the target(s); the selected property is kept when the new target has it |
| `refresh()` | Re-read the values after the target changed behind the inspector's back |
| `fitNameColumn()` | Resize `splitX` to fit the longest visible property name (same as double-clicking the column divider) |
| `selectProp(name)`, `selectedProp()` | Select a row by property name (expands its parents) |
| `setExpanded(name, on)` | Expand or collapse a composite property or a category (`"cat:Layout"`) |
| `beginEdit(name, openList = true)`, `openExtra(name)`, `commitEdit()`, `cancelEdit()` | Drive the inline editor or "..." picker dialog from code |
| `setValue(name, value)` | Set a property of all targets as if edited (also a hidden one, or one on another tab) |
| `valueTextOf(name)`, `isBold(name)`, `overridden(name)`, `rowCount`, `rowName(i)`, `indexOfProp(name)` | Inspect the grid (tests, accessibility) |
| `rowHint(i, valueSide = false)`, `titleHint()` | Complete text for a clipped category/property name (full dotted name when nested), value, or header title ("" otherwise; skips hidden properties and password `Edit.text`) |
| `rowRect(i)`, `nameRect(i)`, `valueRect(i)`, `extraButtonRect(i)` | Geometry of a row and its "..." button in client coordinates |

## Tips

* A designer (see `FormDesigner`) shows its selection with
  `ins.inspect(selected)` and saves with `formToNfm`.
* `knownHandlers` can be filled by scanning the form's `.nim` file for procs
  with the right signature; `onCreateHandler` is where an IDE adds the stub.
* **Clipped text hints**: When `showClippedHints` (default `true`) and
  `Application.showHint` are enabled, clipped header titles, category labels,
  property names (showing the full dotted path for nested sub-properties), and
  values appear in a tooltip after hovering or after keyboard navigation
  (Escape dismisses it). Scrolling, resizing, splitting, inline editing and
  `rebuild()` dismiss stale tooltips. Hidden properties and `text` on password
  `Edit` targets (including multi-selections containing one) are never exposed.
* Dark and light themes work; the grid uses the theme's surface, selection and
  border colours.

[Back to the index](../README.md)
