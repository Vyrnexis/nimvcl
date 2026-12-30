# Form files, the property registry and `loadForm`

A form can be described in a text file, a Delphi `.dfm` for nimvcl. Form files
are written in [NIF](https://github.com/nim-lang/nifspec/blob/master/doc/nif-spec.md),
the s-expression format of the Nimony compiler, and have the extension `.nif`.
The file is the designer's source of truth. At compile time `loadForm` turns it
into a typed form, just like the `form` macro (see [Forms and frames](../forms.md));
at run time `loadNfm` builds the same tree from the file's text. Both are built
on the **property registry**, nimvcl's answer to Delphi's RTTI.

(The older `.nfm` text format is no longer read or written; see "Converting old
`.nfm` files" at the end.)

```nim
import nimvcl                    # or only the modules the form uses, see below
import nimvcl/dsl/formload       # `loadForm`; light (no registry)

loadForm LoginForm, "LoginForm.nif"          # path relative to this module

proc okClick(self: LoginForm, sender: Control) =
  echo self.user.text

Application.run(newLoginForm())
```

`LoginForm.nif`:

```
(.nif27)
(form :LoginForm Form
  (width 400)
  (height 200)
  (caption "Sign in")
  (object :user Edit
    (left 16)
    (top 20)
    (width 360)
    (anchors (set akLeft akTop akRight)))
  (object :ok Button
    (left 16)
    (top 70)
    (caption "OK")
    (onClick okClick)))
```

## The NIF format

A file is one `(form ...)`. Objects nest; each has properties, then child
objects:

```
(form :name Class
  (property value)
  (object :child Class
    ...))
```

* A node is `(tag ...)`. After the tag of an object come `:name` (or `.` for an
  unnamed object), the class name, the properties, then the child objects. The
  reader also accepts child objects between properties.
* `:name` is the object's `name` (and, with `loadForm`, the field of the typed
  form). An object without a name is written `(object . Class ...)`; use that
  for things that do not need a field (menu items, columns, panels).
* `Class` is a class registered with the registry: `Form`, `Button`, `Edit`,
  `MenuItem`, `ListColumn`, ... With `loadForm` it is also the Nim type name, so
  it must be a type with a constructor (`newButton`) in scope. The image control
  is `ImageControl` (the runtime loader also accepts `Image`).
* The root is `(form :name Class ...)`, an inherited form has an `(ancestor
  "file.nif")` property (see "Form inheritance"): one string, given once; a
  group or a second `ancestor` is an error.
* The layout is free: only the order of tokens matters, not the indentation or
  line breaks. `formToNfm` and `writeNifForm` write the canonical layout: one
  object or property per line, two spaces per level, properties before child
  objects, closing parentheses at the end of the last line, no comments.

### Values

| Kind | Written as | Examples |
|---|---|---|
| bool | `(true)` / `(false)` | `(visible (false))` |
| int, float | NIF number | `(width 120)`, `(left -4)`, `(top 0.5)`, `(x (float "1e-3"))` |
| string | double quotes | `(caption "OK")` |
| enum | the value name | `(align alClient)`, `(modalResult mrOk)` |
| set | `(set ...)` | `(anchors (set akLeft akTop))`, `(anchors (set))` |
| colour | `(rgb 0xRRGGBB)`, `(rgba 0xRRGGBBAA)` | `(color (rgb 0x336699))` |
| string list | `(list ...)`, one string per entry | `(items (list "Viewer" "Editor"))`, empty: `(list)` |
| object reference | the other object's name, or `nil` | `(focusControl user)`, `(images icons)`, `(popupMenu menu1)`, `(action saveAct)` |
| image | the file path as a string, relative to the form file | `(picture "images/logo.png")` |
| image list | `(list ...)`, one path per entry | `(images (list "a.png" "b.png"))` |
| event | the handler's name | `(onClick okClick)` |

* The content of a property is a *value* when it is one atom (number, string,
  identifier) or one compound whose tag is `set`, `list`, `rgb`, `rgba`, `true`,
  `false` or `float` and whose content has that shape. Any other content is a
  group of sub-properties (see below).
* **Numbers** are NIF numbers and keep their text (`007`, `-0.25`, `1E5`).
  A single underscore may separate adjacent digits, as in `1_000.2_5`.
  NIF only knows an upper-case `E` as exponent mark; a float whose text has a
  lower-case `e` (such as `1.5e-05`, which is how Nim prints small floats) is
  written `(float "1.5e-05")` so that the text stays exactly the same, and so is
  a float with neither a `.` nor an `E` (`(float "1")`: a bare `1` is an integer). Integers
  are not limited to 64 bits (the text is kept).
* **Colours** are hex literals; `rgb` has six digits, `rgba` eight.
* **Strings** are NIF string literals. The writer escapes only what a string
  needs, as `\xx` (upper-case hex): `"` and `\` (`\22`, `\5C`), control bytes
  below 0x20 (a line break is `\0A`) and 0x7F. Parentheses, `'`, `#`, `:`, `@`
  and UTF-8 stay as they are (`"Don't (beta)"`), and the reader accepts them
  raw too. A string may contain a literal line break, and escapes also work
  with the shortcuts `\n \t \r \| \^`. The hex digits of an escape must be
  upper case (`\2E`, not `\2e`; the reader reports `\2e` as a bad escape), and
  so must the ones in identifiers and tag names. A name that ends in a `.`
  (`foo.`) is an error too.
* **Identifiers** (handler names, enum values, references to other objects) are
  NIF identifiers. Characters that NIF does not allow in one, such as a `.`
  (which would make a *symbol*), are written as `\xx` and read back; an
  unescaped dotted word like `x.y` is an error.
* **Header:** the writer starts the file with `(.nif27)`, the NIF version
  directive (the spec calls it the "magic cookie" and says it should start the
  file, with nothing before it). The reader does not need it: a file with or
  without `(.nif27)` is read the same, so hand-written files can leave it out.
  Other directives (`(.vendor ...)`) before the form are skipped.
* **Comments:** the NIF comment suffix `#...#` (directly after a tag name or an
  atom, no space) is ignored by the reader and never written:
  `(caption#the title# "Sign in")`. A comment on its own (on a line by itself,
  or before `(form`) is an error. There is no `//` comment.
* A UTF-8 byte order mark is skipped, CRLF line ends are fine.

### Pictures

`ImageControl.picture`, `ToolButton.image`, `Form.icon` and `ImageList.images` are written
as paths relative to the folder of the form file (forward slashes). `loadNfm` reads
them from disk (relative to the form file, or to `NfmOptions.baseDir`); `loadForm`
embeds the file bytes in the program (`staticRead`) so a shipped binary needs no
image files, and fails to compile when a file is missing. A file that is missing
at run time gives a warning in `NfmOptions.warnings` and a blank image that keeps
the path. A single picture made in code with an empty `img.source` is omitted.
For an `ImageList`, saving raises `PropError` if any entry lacks a path. This keeps
the indices used by buttons and menus stable. Give each entry a file path before
saving. `loadImage(path)` records its path.

### Item data

`ListView.items` is one string per row, the cells separated by a tab
character (`\09`); `TreeView.items` is an outline, one node per entry, indented by two
spaces per level, with a tab before each sub-item; `StringGrid.cells` is one string per row, the cells separated
by tabs. Per-item data are parallel string lists, written after `items`:

| Property | Class | Content |
|---|---|---|
| `itemImages` | `ListView`, `TreeView` | the `imageIndex` of each item (in order); trailing "none" (-1) entries are left out |
| `itemSelectedImages` | `TreeView` | the `selectedIndex` of each node |
| `checkedItems` | `ListView`, `TreeView` | the indexes of the checked items (a grayed tree node is derived from its children) |

```
(items (list "Root" "  Child"))
(itemImages (list "0" "1"))
(checkedItems (list "1"))
```

The string lists of `ComboBox.items`, `ListBox.items`, `Memo.lines` and
`TabControl.tabs` are written the same way.

`DrawGrid.colWidths` / `rowHeights` are one string, "64, 120, 64", listing every
column or row (not written while all have the default size). Expansion of tree
nodes is not stored.

`Form.menu` (a `MainMenu`), `Button.images` (an `ImageList`) are object
references by name, `Button.imageIndex` / `imageAlignment` plain values and
`Edit.passwordChar` a one-character string (`(password (true))` stands for the
default bullet).

### Sub-properties

`font`, `margins`, `padding` and `constraints` are written one part at a time,
and only the parts that differ from the default. The parts are nested in a group
named after the property:

```
(font (size 18) (style (set fsBold)) (color (rgb 0xdc2626)))
(margins (left 8))
(constraints (minWidth 100))
```

The parts: `font.family`, `font.size`, `font.style`, `font.color` (written only
when set; an old `textColor` of a label or panel still loads as `font.color`); `margins.left|top|right|bottom`
(also `padding`); `constraints.minWidth|minHeight|maxWidth|maxHeight`. Giving a
`font` part makes the control use its own font (`parentFont` is cleared, as in
Delphi); the same goes for `color`.

In the object tree a property keeps a dotted name (`font.size`, `a.b.c`): the
reader flattens a group back to the dotted names in file order, and the writer
nests a dotted name by its prefix (`a.b.c` is `(a (b (c 1)))`).
The reader and writer allow 256 nested tags including the form. The writer
uses flat names for longer paths and for root properties such as `ancestor.x`.
It raises `NfmError` if the objects and values alone exceed the limit.
Neighbouring properties with the same prefix share one group, others get their
own (`font.size`, `width`, `font.style` stays in that order). The writer never
produces anything ambiguous: where a sub-property would read back as a value (for
example `a.list`, which would be `(a (list "x"))`), it writes the property flat
with the dot escaped, `(a\2Elist "x")`; the reader decodes that to `a.list`.

### Collections

Things a control owns are nested objects: the items of a `MainMenu`, a
`PopupMenu` or a `MenuItem`; the columns of a `ListView`; the panels of a
`StatusBar`; the actions of an `ActionList`; the buttons of a `ToolBar`; the
sheets of a `PageControl`.

```
(object :mainMenu MainMenu
  (object :fileMenu MenuItem
    (caption "&File")
    (object . MenuItem
      (caption "E&xit")
      (shortcut "Ctrl+Q")
      (onClick exitClick))))
```

A `shortcut` is written as the string `shortcut("...")` takes. The grid sizes of a
`GridPanel` (`columns`, `rows`) are strings such as `"100, 50%, auto"`.

### Non-visual components

Component ownership forms a tree. `insertComponent` raises `ValueError` if
the proposed owner is the component itself or one of its descendants.
The existing owner stays unchanged.

Components that are not controls (`Timer`, `ImageList`, `PopupMenu`,
`ActionList`) are written as objects of the component that owns them, as Delphi
writes them inside the form, after the owner's controls:

```
(form :Form1 Form
  (object :box Panel
    (object :tick Timer
      (designLeft 12)
      (designTop 4)
      (interval 250)))
  (object :pop PopupMenu
    (images imgs)
    (object :cut MenuItem
      (caption "Cut")))
  (object :imgs ImageList))
```

`loadNfm` and `loadForm` create them with the enclosing object as owner, and
`formToNfm` writes every non-visual component owned by the form (or by a
container in it), but each only once: menu items and actions are written inside
their menu or list even when the form owns them, and the helper timers a
control creates for itself are not owned by it and never appear.

`designLeft` and `designTop` (fields of `Component`, like Delphi's `DesignInfo`)
are the position of the component's tile in the form designer. They are ignored
at run time and written only when they are not both 0. A designer reads them
when it shows the tile and keeps them current while the tile is dragged.

### Property order

Some setters only accept a value that other properties make valid: `tabIndex`
needs the `tabs`, `itemIndex` the `items`, `value` the `minValue` / `maxValue`,
`cells` the `colCount` / `rowCount`, `itemImages` and `checkedItems` the
`items`, `imageIndex` the `images`. One table, `nimvcl/dsl/propdeps`
(`propDeps`, `applyOrder`), says which property follows which; `action` comes before
all others, so a caption or hint in the file wins over the one of the action. The writer
(`propsOf` lists the properties in that order), `loadNfm` and the compile-time
`loadForm` all use it, so a file loads the same whatever order its properties
are written in, and a hand-written file need not know the rules. A dependency
on a property the class does not have is ignored. The table imports only
`std/strutils`, so `loadForm` still does not pull in the registry.

A `CodeEdit` applies `autoHighlighter` before `fileName`, then uses an explicit
`language` if present. It applies `encoding` and `lineEnding` after `text` so
that loading the document keeps its saved format.

For a `ValueListEditor`, set `stretchValue` to false to retain a fixed width
for the value column. Both loaders apply it before `colWidths`.

### What is stored

The writer emits only properties that differ from a fresh instance of the same
class, in registry order: ancestors' properties first (`left`, `top`, `width`,
`height`, `align`, ...), then the class's own, and events last. `name` is not a
property (it is in the `(object :name ...` node). Properties that are implied by
others (`parentFont`, `parentColor`, `CheckBox.checked`) are not written, and a
`ComboBox.text` is left out while an item is selected. The cells of a grid have
text form in the `cells` list (see "Item data"); `DockSite` layouts are saved with `saveLayout` instead. A
`popupMenu` is an ordinary object reference (`(popupMenu menu1)`); context menus
are served by the library's own event path, so the control's event fields stay free.

### Reading and writing the tree

`parseNifForm(text, fileName)` and `writeNifForm(root)` (module
`nimvcl/dsl/nifform`, which `nimvcl/dsl/nfm` exports; `formload` does not)
read and write the syntax tree (`NfmNode`: `name`, `className`, `props`,
`children`, positions). `parseFormText(text, fileName)` and `parseFormFile(path)`
read NIF; the file name only names the text in error messages, and text with no
file name is NIF too. A `.nfm` file name is refused (see the end of this guide).
`writeNifForm(parseNifForm(x))` is `x` for a file already in canonical form (and
with the header). A tree has no NIF form when its root has a property called
`ancestor` (NIF uses that property to name the ancestor of an inherited root; an
inherited root's ancestor is `NfmNode.ancestor`), or an `ancestor` but is not
`inherited`; `writeNifForm` raises `NfmError` for those.

The reader is Nimony's `nifreader` (vendored in `src/nimvcl/private/nif`, see its
README) and runs in the compiler's VM, so `loadForm` reads form files at
compile time.

## `loadForm` (compile time)

```nim
import nimvcl/dsl/formload
loadForm MainForm, "MainForm.nif"
```

reads the file with the compiler (so the file is a build dependency) and
declares, exported:

```nim
type MainForm* = ref object of Form          # of the root's class; a field per named object
proc initMainForm*(self: MainForm, owner: Component = nil)
proc newMainForm*(owner: Component = nil): MainForm
```

The construction code is the one the `form` macro writes: first every object is
created top-down (`newButton(parent)`; `newMenuItem` and the other non-control
items through `nfmMake`), then the properties of each object are assigned in
file order (except for the dependencies in "Property order" above), so a
property may refer to any named object, also one further down. A root of class
`Frame` produces a `Frame` subtype with the usual `newX(parent, left, top, width,
height)`. A root of another class uses `initThatClass(self, owner)` as the `form`
macro does for `form Name of Base`.

### Per-instance fields

Add a `var` section to `loadForm` to keep state on each form. For example,
if `unit1.nif` binds a button's `onClick` to `addClick`, the handler can record
the selected customer's name on that instance.

```nim
import nimvcl
import nimvcl/dsl/formload

type Customer* = object
  name*: string

loadForm Form1, "unit1.nif":
  var
    counter: int
    customer*: Customer
    items: seq[string]

proc addClick(self: Form1, sender: Control) =
  inc self.counter
  self.items.add self.customer.name
```

Each `newForm1()` starts with Nim's default values, including a zero counter
and an empty sequence. Fields are private to this module unless marked with
`*`, so another module can set `customer`. A descendant form inherits these
fields and can declare more in its own `loadForm` body. The fields live only
in Nim. The NIF file and the constructor signature stay the same.

Use only `var` declarations with explicit types in the body. Choose names
distinct from the controls and other fields, including inherited ones.
For a non-default starting value, assign it in an `onCreate` handler or after
construction. The compiler reports field errors at their declarations.

### What `loadForm` imports

`loadForm` lives in `nimvcl/dsl/formload`, which needs only the form syntax
(`nimvcl/dsl/nfmsyntax` and `nimvcl/dsl/nifform`, plain `std` and the vendored
NIF reader), the property order table (`nimvcl/dsl/propdeps`), the macro helpers
(`nimvcl/dsl/formmacro`, which imports `core/component`, `core/control`,
`core/form` and `controls/common`) and the small `graphics/color`,
`graphics/font` and `graphics/image` modules. It does **not**
import the property registry (`props`, `props_std`), the object inspector and
its editors, or the run-time loader: the macro reads the class names and
values from the file and emits plain assignments, and the compiler resolves
them. An application that uses `loadForm` therefore compiles quickly: a small form
(label, edit, button, image list) builds in under 2 s warm instead of about 5 s
with `import nimvcl` plus `dsl/nfm`.

The calling module imports what the generated code uses:

* `nimvcl/core/[control, form]` (the base classes; `core/application` to run it);
* the module of every class the file names, e.g. `nimvcl/controls/button` for a
  `Button`, `nimvcl/controls/menus` for `MainMenu` / `MenuItem` (a missing one
  is reported as `unknown class` at the `loadForm` line);
* `nimvcl/controls/common` when a property uses one of the shared value types
  (`Orientation`, `HAlign`, ...): it re-exports the geometry, colour, canvas and
  theme modules.

`formload` itself re-exports `graphics/color` (colour literals) and
`graphics/font` (`font.size = 12`). `GridPanel.columns` needs
`controls/flowpanel` (the class's module) and `(shortcut "...")` needs
`controls/menus` (`MenuItem` and `Action` modules bring it in).
Objects that are not `newT(parent: Container)` controls (menu items, list
columns, status panels, actions) are created by an `nfmMake(T, parent)` that
their own module defines, so importing the class's module is enough.

`import nimvcl` plus `import nimvcl/dsl/formload` also works, with the
compile-time cost of the umbrella module. `import nimvcl/dsl/nfm` is the full
module for tools and run-time loading (`loadNfm`, `formToNfm`,
`nfmToFormMacro`); it re-exports `formload` and `nifform`. `formload` alone no
longer exports `nifform`: code that calls `parseNifForm` and friends imports
`nimvcl/dsl/nifform` (or `nimvcl/dsl/nfm`).

The IDE generates form units that import exactly the control modules of the
classes on the form (see the IDE's user guide).

### Handlers

Every `(onXxx name)` needs a proc `name`, defined **after** the `loadForm` line
in the same module, with the form as its first parameter and the event's own
parameters after it:

| Event type | Handler |
|---|---|
| `NotifyEvent` (`onClick`, `onChange`, ...) | `proc name(self: MainForm, sender: Control)` |
| `MenuItemEvent` (`MenuItem.onClick`) | `proc name(self: MainForm, sender: MenuItem)` |
| `FormCloseEvent` (`Form.onClose`) | `proc name(self: MainForm, sender: Form, action: var CloseAction)` |
| `KeyEvent` | `proc name(self: MainForm, sender: Control, key: var Key, shift: ShiftState)` |

The macro forward-declares each handler, so a missing one is the compile
error `implementation of 'proc name(...)' expected`, and a wrong signature is a
type error. The handler name is also recorded on the object, so
`formToNfm(form)` writes `(onClick okClick)` again.

### Errors

The compiler reports NIF errors at the `loadForm` line and includes the file
position in the message.

* `MainForm.nif:4:5: `Button` has no property `captoin``;
* `MainForm.nif:4:5: the value of `width` does not fit its type in `Button``;
* `MainForm.nif:4:5: `Button` has no event `onTap``;
* `MainForm.nif:2:3: unknown class `Buttn` ...`;
* `MainForm.nif:4:3: duplicate object name `ok``;
* an object named like a field of `Form` (`caption`, `width`, ...) is refused, as
  in the `form` macro;
* a `.nfm` file (or a `.nfm` ancestor): `MainForm.nfm: .nfm form files are no
  longer supported; convert it to NIF with tools/nfm2nif.nim from the nimvcl
  repository (or NimRAD's Project > Convert Forms to NIF...)`.

Positions are 1-based line and column (columns count bytes); the position of a
property or object is the `(` of its node. The syntax errors name what was
expected: ``the property `width` has no value``, ``missing `)` for the `(object`
opened here``, ``bad colour `0x12`: expected `(rgb 0xRRGGBB)` ``, ``unexpected `)` ``,
``a form file starts with `(form :Name Class` ...``.

## Loading at run time

```nim
import std/tables
import nimvcl
import nimvcl/dsl/nfm

var handlers: Table[string, NotifyEvent]
handlers["okClick"] = proc(s: Control) = echo "ok"
let form = loadNfm(readFile("LoginForm.nif"), handlers)     # or loadNfmFile(path)
Application.run(form)
```

`loadNfm(text, owner = nil, options = nil, fileName = "")` returns a `Form`
(`fileName` names the text in errors and gives the folder of images and
ancestors; a `.nfm` name raises `NfmError`). For other root types, use:

* `loadDataModule(text, owner = nil, options = nil, fileName = ""): DataModule`
  for a non-visual `DataModule` root (raises `NfmError` if the root is not a
  `DataModule` or contains visual `Control` children).
* `loadNfmDesignRoot(text, owner = nil, options = nil, fileName = ""): Component`
  for a `Form`, `Frame`, or `DataModule` root (used by designers and tools).
* `loadNfmRoot(text, owner = nil, options = nil, fileName = ""): Container`
  for a `Form` or `Frame` root.
* `buildNfm(root: NfmNode, ...)` to build any registered root (such as a `Panel`
  or `Frame`) from an already-parsed syntax tree.

The tree is created through the registry, so no code is needed for the
classes, and the result is the same tree `loadForm` builds.

### DataModules

A `DataModule` (`nimvcl/core/datamodule`) is a non-visual container for shared
`ActionList`, `ImageList`, `Timer`, dialogs, and menus. It has no window and
cannot hold visual controls (`Control` subclasses). Its `width` and `height`
store only its designer surface size.

At compile time, `loadForm` generates a typed `DataModule` subclass with
`init<Name>` and `new<Name>(owner: Component = nil)`:

```nim
import nimvcl
import nimvcl/dsl/formload

# appdata.nif starts with:
#   (.nif27)
#   (form :AppData DataModule
#     (object :SharedActions ActionList
#       (object :ActSave Action
#         (caption "Save")
#         (onExecute saveExecute))))
loadForm AppData, "appdata.nif"

proc saveExecute(self: AppData, sender: Action) =
  echo "saving shared document"

let dm = newAppData()        # pass a Form owner to tie its lifetime to that form
let form = newForm()
let btn = newButton(form, "")
btn.action = dm.ActSave      # caption and click dispatch come from the DataModule
btn.click()

form.free()
dm.free()                    # fires onDestroy once, releases owned components
```

At run time, load a `.nif` `DataModule` with `loadDataModule`:

```nim
import nimvcl
import nimvcl/dsl/nfm

let dm = loadDataModule(readFile("appdata.nif"), owner = form,
                        fileName = "appdata.nif")
# Or accept Form, Frame, or DataModule roots:
let root = loadNfmDesignRoot(readFile("appdata.nif"), owner = form,
                             fileName = "appdata.nif")
```

Passing an owning `Form` ties the module's lifetime and idle `ActionList`
updates to that form. A standalone `DataModule` (`owner = nil`) has no owning
form. Its `ActionList` still updates by itself while one of its actions is linked to
a control or form-owned menu on an open form; otherwise call `list.update()`. Call
`dm.free()` when done.

`NfmOptions` (`newNfmOptions(strict = true, handlers = nil)`):

| Field | Meaning |
|---|---|
| `strict` | `true` (default): an unknown class, property or handler raises `NfmError` with `file:line:col`. `false`: the item is skipped and a line is added to `warnings` |
| `handlers` | A `HandlerResolver` that binds `onXxx = name`. `nil`: names are only recorded (a designer's view of the form). With a resolver an unknown name is a problem |
| `baseDir` | The folder image paths are relative to (default: the folder of the form file given to `loadNfm`, else the current folder) |
| `overrideHandlers` | A second resolver for the handlers of an inherited form, see [Form inheritance](#form-inheritance) |
| `designMode` | For designers: dock panels stay editable and timers do not run |
| `referenceObjects` | For designers: existing objects, by name, that a pasted fragment may refer to |
| `warnings` | Collected problems when not strict; also pictures that could not be loaded (those never raise) |

`notifyHandlers(table)` is a resolver for `NotifyEvent`s. A resolver for other
event types receives the event's type name and returns a `HandlerBox[T]`:

```nim
let resolver: HandlerResolver = proc(name, eventType: string): RootRef =
  if name == "closing" and eventType == "FormCloseEvent":
    HandlerBox[FormCloseEvent](fn: proc(f: Form, a: var CloseAction) = a = caHide)
  else: nil
```

## Saving

```nim
writeFile("LoginForm.nif", formToNfm(form))
```

`formToNfm(form, rootName = "")` (and `objectToNfm(obj)`) serialise a live form
through the registry, as NIF text. For a file in canonical form,
`formToNfm(loadNfm(text)) == text`. `parseNifForm(text)` gives the syntax tree
(`NfmNode`) and `writeNifForm(node)` writes it back.

## Form inheritance

A form can inherit from another one, as in Delphi: the descendant has everything
the ancestor has, can change properties of the inherited objects and can add
objects of its own. Changing the ancestor changes every descendant the next time
it is built; there are no copies.

```
(form :Form2 Form2
  (ancestor "unit1.nif")
  (caption "Details")
  (inherited :okButton Button
    (caption "Save")
    (onClick okClick))
  (object :cancelButton Button
    (caption "Cancel")
    (onClick cancelClick)))
```

* The root is `(form :Name Name`, with the form's own name as its class, like
  `TForm2` in Delphi, and an `(ancestor "...")` property: the ancestor's `.nif`,
  relative to this file. The property makes the root inherited; write it first.
  The file is the single place that names the ancestor, so `loadForm`,
  `loadNfm`, the IDE and `formToNfm` all find it the same way (Delphi reads it
  from the Pascal class declaration; here the form file is the declaration).
  `loadForm Form2, "unit2.nif"` needs no extra argument. An ancestor that is a
  `.nfm` file is an error: convert it first.
* `(inherited :Button1 Button` selects an object of the ancestor (found by name,
  at any depth; nest the blocks the way the ancestor does). It lists only the
  properties that differ from the ancestor. `(object` blocks are new objects
  (inside an inherited block they are children of that inherited object).
  Objects nothing changed in are not written. `(inherited` is only allowed in a
  file that has an `(ancestor ...)`.

**`loadForm`.** `Form2` becomes `ref object of Form1`, where `Form1` is the root
name of the ancestor file; the unit declaring it must be imported. The
ancestor's fields and handlers are inherited, so `self.okButton` works in
`Form2` handlers. `initForm2` calls `initForm1`, then applies the differences
and creates the new objects, so the ancestor's file is applied first. Handlers
are looked up like in any form, as `proc name(self: Form2, ...)`. A handler the
ancestor chain binds (`(onClick okClick)` in `Form1`) is overridden by writing a
`proc okClick(self: Form2, ...)` in the descendant's module: `initForm2` runs
`initForm1` and then re-binds every such event to the descendant's proc (the
overload with the more specific `self` wins), like a Delphi override. The
descendant's file need not mention the event; naming it (`(onClick okClick)` in
an `inherited` block) works too and also binds a handler of another name. Call
the ancestor's version with `okClick(Form1(self), sender)`; export it with
`proc okClick*(self: Form1, ...)` so another module sees it. The calling
module's source is scanned for the `proc name(self: Form2` lines, so write the
overrides out in that file (an `include`d or macro-generated one is not seen).
(The ancestor's own code keeps calling the ancestor's proc, as it is bound at
compile time.) Like all `loadForm` output, none of this
uses the registry.

**`loadNfm`.** The ancestor file is resolved relative to the descendant's file
(`loadNfmFile`, or the `fileName` argument of `loadNfm`) and built first; the
returned form has the descendant's name. Components that come from an ancestor
have `inherited = true` (`Component.inherited`), and the root has `ancestorFile`
and `ancestorPath`. A missing or looping ancestor chain is an `NfmError`. Handlers are found by
name only, so the same name in both forms is one handler; to give the
descendant its own, set `NfmOptions.overrideHandlers`, a second resolver that is
asked after the ancestor is built for every handler name the ancestor bound and
whose answer replaces that binding.

**`formToNfm`** writes a descendant as the difference to a freshly built
ancestor, so a file in this form loads and saves back byte for byte. A property
set back to the ancestor's value disappears from the file; one the ancestor sets
and the descendant clears is written with the default value. A handler the
descendant binds again is kept (`Component.handlerOverrides`) even when the name
equals the ancestor's (an override that exists only as a proc in the module is
not in the form file at all).

**Designer.** `FormDesigner` and `ObjectInspector` treat inherited components
as Delphi does: they carry a small flag, the inspector title says `(inherited)`,
they can be moved, resized and edited but not deleted (`deleteSelection` refuses)
or renamed. New components can be added anywhere.

## Linked frames

A `Frame` object can take its content from another form file, so that several forms
share it and follow its changes. Only the differences are in the host:

```
(object :billing Frame (frameSource "address.nif")
  (left 12)
  (override :title Label (caption "Billing")))
```

`loadForm`, `loadNfm` and `formToNfm` all understand it. See
[Frame](../components/frame.md#live-linked-frames-framesource-and-override) for a
complete example and the rules.

## Converting to the `form` macro

`nfmToFormMacro(text)` returns the `form` macro source for a file:

```nim
echo nfmToFormMacro("(form :Login Form\n  (caption \"Hi\")\n  (object :ok Button\n    (onClick okClick)))")
```

```nim
form Login:
  name = "Login"
  caption = "Hi"
  Button ok:
    onClick: okClick(self, sender)
  proc okClick(self: Login, sender: Control) = discard
```

Sub-properties become `font.size = 12` (the `form` macro accepts that for `font`,
`margins`, `padding` and `constraints`). Events other than `NotifyEvent` are
written as comments, since the `form` shorthand only exists for `NotifyEvent`.
Menu items, columns and panels need `loadForm` or `loadNfm`: the `form` macro
builds children with `newT(parent: Container)` only.

## The property registry

The registry (`nimvcl/dsl/props`) knows each registered class with its parent,
factory and **published properties**: name, kind, category, getter, setter. It is
what `loadNfm`, `formToNfm`, the [object inspector](../components/inspector.md)
and a designer use. `nimvcl/dsl/props_std` registers every stock control
(`import nimvcl/dsl/nfm` imports it for you; `loadForm` does not need it).

| Kind (`PropKind`) | Nim types | `PropValue` field |
|---|---|---|
| `pkBool` | `bool` | `b` |
| `pkInt` | integers | `i` |
| `pkFloat` | `float32`, `float` | `f` |
| `pkString` | `string` | `s` |
| `pkEnum` | any enum | `i` (the ordinal; names in `PropInfo.enumNames`) |
| `pkSet` | `set[SomeEnum]` | `bits` (bit `ord(e)`) |
| `pkColor` | `Color` | `color` |
| `pkFont`, `pkSpacing`, `pkConstraints` | `FontSpec`, `Spacing`, `SizeConstraints` | `font`, `spacing`, `cons` (parts are sub-properties) |
| `pkObject` | any `ref` to a registered object | `obj`, `objName` |
| `pkImage` | `Image` | `image` |
| `pkStrings` | `seq[string]` | `strs` |
| `pkImages` | `seq[Image]` | `imgs` |
| `pkCollection` | columns, panels, menu items | `i` (how many; the items are child objects) |
| `pkEvent` | proc types (`NotifyEvent`, ...) | `handler` (the handler's name) |

Categories (`PropCategory`): `pcLayout`, `pcAppearance`, `pcBehaviour`,
`pcData`, `pcEvents`.

```nim
import nimvcl
import nimvcl/dsl/props_std

let ci = classByName("Button")                     # nil when unknown
for p in ci.propsOf: echo p.name, " ", p.kind, " ", p.category   # inherited ones included
let b = newButton(nil, "OK")
setProp(b, "caption", pvString("Go"))
setProp(b, "font.size", pvFloat(18))               # sub-properties by dotted name
echo getProp(b, "caption").s                       # Go
echo isDefault(b, "caption")                       # false: differs from a fresh Button
echo classOf(b).name                               # Button: the most derived registered class
let a = ci.findProp("align")
echo a.enumNames                                   # @["alNone", "alTop", ...]
echo a.enumValue("alClient"), " ", a.enumName(5)   # 5 alClient
let btn2 = ci.createObject(nil, nil)               # a new instance through the registered factory
for p in classByName("Form").findProp("onClose").params:
  echo p.name, ": ", p.typeName                    # sender: Form / action: var CloseAction
```

Event types such as `NotifyEvent`, `FormCloseEvent` and `PopupEvent` are public,
so an IDE can build a handler stub from `params` without its own table. Every
`Component` also has an identity `hash`, so `Table[Control, X]` and
`HashSet[Component]` work without a local `hash` proc.

| Call | Result |
|---|---|
| `classByName(name)`, `allClasses()`, `classOf(obj)` | lookup; `classOf` answers the nearest registered class of a user subclass |
| `propsOf(ci)`, `findProp(ci, name)` | the properties (inherited first); `findProp` accepts `font.size`, `anchors.akLeft` |
| `ci.defaultEvent`, `defaultEventOf(obj)` | the event a double click on the object in a designer creates a handler for (`onClick` for controls, `onChange` for Edit and most controls with a value, `onTimer` for Timer, `onCreate` for Form); a class that sets none inherits its parent's |
| `getProp(obj, name)`, `setProp(obj, name, value)` | `PropValue` access; `PropError` for an unknown name or a value of the wrong kind |
| `isDefault(obj, name)`, `defaultOf(ci, prop)` | defaults are measured on a fresh instance of the object's class and refreshed after property registration |
| `kidsOf(obj)`, `createObject(ci, owner, parent)` | the owned children (controls, menu items, columns, panels) and creation |
| `handlerNameOf(obj, "onClick")`, `setHandlerName` | the handler names recorded for events |
| `PropInfo.params`, `PropInfo.returnType` | of an event: the handler's parameters (`name`, `typeName` as written, e.g. `var CloseAction`) and result type, from the event's proc type |
| `subProps(prop)` | the virtual sub-properties of a composite or a set |

### Stand-in classes

A designer that does not contain the program's own classes registers a stand-in
for each, giving its nearest registered base:

```nim
let badge = registerStandIn("Badge", classByName("Panel"))
```

Objects of it are built and behave like a `Panel`, `classOf` answers `badge`,
and saving loses nothing:

* what the file says is written again, also a value equal to the base class's
  default, and so is a property changed back to that default later
  (`forgetStored(obj, name)` drops it again, for a "revert to default");
* properties and events the base lacks, and values it cannot take, are kept as
  written, also with `strict = true`; `unknownProps(obj)` lists them.

`removeStandIns()` forgets the classes; objects already built keep theirs.
`isStandIn(ci)` tells them apart. `registerStandIn` raises `PropError` for the
name of a registered class and for a base that is not a `Component`.

### Registering your own classes

`registerClass` registers a class without touching its module. The default
factory is `newT(parent: Container)` for a `Control` and `newT(owner)` for any
other component.

```nim
import nimvcl
import nimvcl/dsl/props

type Badge = ref object of Panel
  fLevel: int
proc level*(b: Badge): int = b.fLevel
proc `level=`*(b: Badge, v: int) = b.fLevel = v
proc newBadge*(parent: Container = nil): Badge =
  new result
  result.initPanel(parent)
  if parent != nil: parent.insertControl result

registerClass(Badge, parent = Panel):
  category Data:
    level: int
```

After that `(object :b Badge)` works in form files (with `loadForm` the type and
constructor just have to be in scope). The statements:

| Statement | Meaning |
|---|---|
| `name: Type` | a property, read and written as `self.name` |
| `prop name, Type, getter, setter` | a property with accessor procs `proc(self: T): Type` / `proc(self: T, v: Type)` |
| `category Layout\|Appearance\|Behaviour\|Data\|Events:` + block | category of the properties inside (default `Behaviour`; a proc-typed property is an event) |
| `nostore a, b` | never written to a form file (implied by another property) |
| `hide a, b` | written to form files but not listed by the object inspector (edited together with another property by its dialog) |
| `keepWhen p, (cond)` | written while `cond` (over `self`) holds, also with the default value |
| `skipWhen p, (cond)` | not written while `cond` (over `self`) holds |
| `defaultWhen p, flag` | counts as default while the bool property `flag` is true |

Properties of your own classes are applied in the order you register them;
the dependencies of "Property order" are keyed by property name, so a property
that has one of those names (`items`, `itemIndex`, ...) is ordered too, and
there is no per-class way to declare a dependency.

Options: `parent = Base`, `abstract = true` (cannot be created), `name = "..."`,
`create = <expr>` (names `owner: Component`, `parent: RootRef`), `attach = <expr>`
(`parent`, `child`; for items not added by their constructor), `kids = <expr>`
(`self`; the owned children a class shows), `protoParent = <expr>` (a parent for the
instance that measures defaults).

## Limitations

* The registry covers the stock controls (including `DockSite` and `DockPanel`,
  whose named panels become runtime tabs; dynamic docking layout changes are
  saved with `saveLayout`). The items of `TreeView`, `ListView` and
  `StringGrid` are text lists (see "Item data").
* `GridPanel` child positions (`gridColumn`, `gridRow`, `gridColumnSpan`,
  `gridRowSpan`) are stored on each child control.
* A handler named in a file is bound at run time only for event types whose
  resolver you provide (`NotifyEvent` through a table).
* `loadForm` does not use the registry (see "What `loadForm` imports"), so it relies on
  the compiler to resolve classes, properties and enum names; a property of a
  custom class needs a plain Nim setter, or one of the special cases of the
  macro (`shortcut`, `GridPanel.columns`/`rows`, `Memo.lines`,
  `ListView.items`/`TreeView.items`, `StringGrid.cells`,
  `DrawGrid.colWidths`/`rowHeights`, and string values for `Image` /
  `seq[Image]` properties, which are embedded).

## Converting old `.nfm` files

Earlier versions of nimvcl wrote form files as `.nfm` text. That format is no
longer read or written: `loadForm`, `loadNfm` / `loadNfmFile`, `parseFormText` /
`parseFormFile` and the ancestors of inherited forms accept NIF only, and a
`.nfm` file or ancestor is an error that says so:

```
LoginForm.nfm: .nfm form files are no longer supported; convert it to NIF with tools/nfm2nif.nim from the nimvcl repository (or NimRAD's Project > Convert Forms to NIF...)
```

(For `loadForm` it is a compile error at the `loadForm` line.) The tool is in the
nimvcl repository (`tools/`); the nimble package does not install it. Convert old files
once, with the command line tool:

```
nim c -r tools/nfm2nif.nim path/to/Form1.nfm path/to/forms/ [--force] [--delete]
```

It writes `Form1.nif` next to each `.nfm` (directories are searched recursively)
and turns `ancestor = 'x.nfm'` into `(ancestor "x.nif")` when `x.nfm` is
converted in the same run (otherwise the ancestor stays as it is, a note says so,
and it is refused when loaded; a form whose ancestor in the run fails to convert
fails too). It checks that each result reads back to the same tree and exits
non-zero when a file fails to convert. An existing `.nif` is never overwritten
unless `--force` is given. The tool rejects symbolic link destinations and
conflicting outputs such as `a.nfm` and `a.NFM` even with `--force`. It checks
each write before replacing the destination. The destination directory must be
writable for the temporary file. The `.nfm` files are kept and
`--delete` removes them, but only when the run had no error at all, otherwise
nothing is deleted. NimRAD does the same with Project > Convert Forms
to NIF.... Then change the file names in the `loadForm` and `loadNfmFile` calls
to `.nif`. Comments (`//`) of the `.nfm` are not kept, as the tree has none.

A tool that wants the same conversion for a set of files calls
`convertNfmFiles(paths)` (module `nimvcl/dsl/nifform`). It returns one
`NfmConversion` per path (`path`, `outPath`, `nif`, `error`, `note`) and writes
nothing: an inherited form's `.nfm` ancestor becomes `.nif` when the ancestor is
in the set, and a form whose ancestor in the set fails to convert fails as well
(`error` is "its ancestor x.nfm did not convert"), so the caller can write
everything or nothing. For a single text there is `nfmToNif(text, fileName,
rewriteAncestor)`, or `parseNfm(text, fileName)` followed by `writeNifForm`.
`parseNfm` (module `nimvcl/dsl/nfmsyntax`) is the importer for legacy `.nfm`
files. It accepts up to 256 nested object levels including the root. Use it
only for conversion. Before, in `.nfm`:

```
object LoginForm: Form
  caption = 'Sign in'
  width = 400
  font.size = 22
  font.style = [fsBold]
  color = #336699
  items = ('one' 'two')
  object okButton: Button
    anchors = [akRight, akBottom]
    isDefault = true
    onClick = okClick
  end
  object: MenuItem
    caption = '-'
  end
end
```

After, in NIF:

```
(.nif27)
(form :LoginForm Form
  (caption "Sign in")
  (width 400)
  (font (size 22) (style (set fsBold)))
  (color (rgb 0x336699))
  (items (list "one" "two"))
  (object :okButton Button
    (anchors (set akRight akBottom))
    (isDefault (true))
    (onClick okClick))
  (object . MenuItem
    (caption "-")))
```

| `.nfm` | NIF |
| --- | --- |
| `object name: Class ... end` (root) | `(form :name Class ...)` |
| `object name: Class ... end` | `(object :name Class ...)` |
| `object: Class` (no name) | `(object . Class ...)` |
| `inherited name: Class` | `(inherited :name Class ...)` |
| `ancestor = 'unit1.nfm'` (root of an inherited form) | `(ancestor "unit1.nif")` |
| `caption = 'text'`, `width = 400`, `visible = true` | `(caption "text")`, `(width 400)`, `(visible (true))` |
| `color = #336699`, `#3369` | `(color (rgb 0x336699))`, `(color (rgba 0x33336699))` |
| `anchors = [akLeft, akTop]` | `(anchors (set akLeft akTop))` |
| `items = ('a' 'b')` | `(items (list "a" "b"))` |
| `font.size = 22`, `font.style = [fsBold]` | `(font (size 22) (style (set fsBold)))` |
