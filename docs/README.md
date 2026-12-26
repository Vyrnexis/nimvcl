# nimvcl documentation

nimvcl is a Delphi VCL-style UI library for Nim 2.4, drawn with SDL3. If you
know `TForm`, `TButton`, `Align`, `Anchors` and `OnClick`, you already know most
of it. These pages are for Nim programmers who are new to the library. The visual
form designer built on it is [NimRAD](https://github.com/Vyrnexis/NimRAD). Browse
the online **[Component Reference](https://vyrnexis.github.io/nimvcl/)** (with
light and dark previews, properties, events, and examples), see the
[changelog](../CHANGELOG.md) for release history, or view the source at
<https://github.com/Vyrnexis/nimvcl>.

**Try it first.** [Build a window and filter a list](getting-started.md), or
[browse the showcase gallery](showcase.md) to find a control by appearance.
For changes from 0.10.x, see the [0.11.0 breaking changes](../CHANGELOG.md#breaking-changes).

**Conventions.** Examples assume `import nimvcl` and a form named `form`:

```nim
import nimvcl
let form = newForm(nil, 480, 320)   # owner, width, height
```

Most visual controls take a parent first. For example, `newButton(form, "Save")`
attaches a button to the form at its default size. In a `form` declaration the
nesting supplies the parent. Set properties in the declaration and use an
`init:` block for calls such as populating a tree. See [Forms and frames](forms.md)
for the differences between the two styles.

## Guide

| Page | What it covers |
|---|---|
| [Getting started](getting-started.md) | Install, a first window, building and running tests |
| [Showcase gallery](showcase.md) | Screenshots, source and controls for all 12 pages |
| [Application and forms](guide/application-and-forms.md) | `Application.run`, forms, modal forms, host mode |
| [Imports and the prelude](guide/imports.md) | `import nimvcl` vs single modules, what `nimvcl/prelude` holds, its cost |
| [Forms and frames](forms.md) | The `form` and `frame` macros (a typed `.dfm`) |
| [Form files](guide/form-files.md) | NIF (`.nif`) text forms, `loadForm`, `loadNfm`, inheritance, the property registry and the property order |
| [Layout](guide/layout.md) | `align`, `anchors`, margins, padding, constraints, autoSize |
| [Events and input](guide/events-and-input.md) | Event types, keyboard, focus, disabled controls, mnemonics, shortcuts |
| [Drag and drop](guide/drag-and-drop.md) | Dragging items between controls and forms |
| [Docking](guide/docking.md) | Dock panels, floating windows, saving the layout |
| [Design mode](guide/designer.md) | `FormDesigner`: select, move, resize, create and undo on a form |
| [Actions](guide/actions.md) | One command shared by menus, toolbars, buttons and keys; releasing clients |
| [Threads and timers](guide/threads-and-timers.md) | `Timer`, `runOnUi`, `Application.queue`, idle work |
| [Painting and custom controls](guide/painting.md) | `Canvas`, `PaintBox`, `RasterSurface`, subclassing `Control`, fonts and font families |
| [Theming](guide/theming.md) | Light and dark themes, tokens, HiDPI |
| [Accessibility](guide/accessibility.md) | `A11ySnapshot`, overrides, and the opt-in Linux AT-SPI bridge for screen readers |
| [Virtual scrolling](guide/virtualization.md) | `VirtualExtentIndex`, `planVirtualRange` and scroll anchors for very long lists |

## Components

Use the guide for explanations and the class links for previews, defaults,
event signatures and examples in both Nim styles.

### Forms, commands and base classes

| Guide | What it covers | Component reference |
|---|---|---|
| [Application and forms](guide/application-and-forms.md) | Windows and non-visual modules | [Form](https://vyrnexis.github.io/nimvcl/components/Form.html) · [DataModule](https://vyrnexis.github.io/nimvcl/components/DataModule.html) |
| [Actions](guide/actions.md) | Commands shared by controls and menus | [ActionList](https://vyrnexis.github.io/nimvcl/components/ActionList.html) · [Action](https://vyrnexis.github.io/nimvcl/components/Action.html) |
| [Custom controls](guide/painting.md#custom-controls) | Common properties and inherited events | [Component](https://vyrnexis.github.io/nimvcl/components/Component.html) · [Control](https://vyrnexis.github.io/nimvcl/components/Control.html) · [Container](https://vyrnexis.github.io/nimvcl/components/Container.html) · [ScrollingControl](https://vyrnexis.github.io/nimvcl/components/ScrollingControl.html) |
| [Tabs](components/pagecontrol.md), [text views](components/richview.md) and [file dialogs](components/dialogs.md) | Shared base classes | [TabBase](https://vyrnexis.github.io/nimvcl/components/TabBase.html) · [TextView](https://vyrnexis.github.io/nimvcl/components/TextView.html) · [FileDialogBase](https://vyrnexis.github.io/nimvcl/components/FileDialogBase.html) |

### Text and buttons

| Guide | What it covers | Component reference |
|---|---|---|
| [Label](components/label.md) | Static text with mnemonics | [Label](https://vyrnexis.github.io/nimvcl/components/Label.html) |
| [LinkLabel](components/linklabel.md) | Text with clickable inline links | [LinkLabel](https://vyrnexis.github.io/nimvcl/components/LinkLabel.html) |
| [Button](components/button.md) | Push button, default and cancel roles, icon | [Button](https://vyrnexis.github.io/nimvcl/components/Button.html) |
| [CheckBox](components/checkbox.md) | Two or three state check box | [CheckBox](https://vyrnexis.github.io/nimvcl/components/CheckBox.html) |
| [RadioButton](components/radiobutton.md) | One choice from a group | [RadioButton](https://vyrnexis.github.io/nimvcl/components/RadioButton.html) |
| [CheckListBox, RadioGroup and CheckGroup](components/selection-controls.md) | Checkable list box and grouped radio/check choices | [CheckListBox](https://vyrnexis.github.io/nimvcl/components/CheckListBox.html) · [RadioGroup](https://vyrnexis.github.io/nimvcl/components/RadioGroup.html) · [CheckGroup](https://vyrnexis.github.io/nimvcl/components/CheckGroup.html) |
| [ToggleSwitch](components/toggleswitch.md) | Pill-shaped on/off switch with optional caption | [ToggleSwitch](https://vyrnexis.github.io/nimvcl/components/ToggleSwitch.html) |
| [SegmentedControl](components/segmentedcontrol.md) | Horizontal mutually-exclusive segmented selector | [SegmentedControl](https://vyrnexis.github.io/nimvcl/components/SegmentedControl.html) |

### Input

| Guide | What it covers | Component reference |
|---|---|---|
| [Edit](components/edit.md) | Single-line text box, password mask, suggestions | [Edit](https://vyrnexis.github.io/nimvcl/components/Edit.html) |
| [SearchEdit](components/searchedit.md) | Search box with icon, clear button and debounce | [SearchEdit](https://vyrnexis.github.io/nimvcl/components/SearchEdit.html) |
| [ShortcutEdit](components/shortcutedit.md) | Keyboard shortcut recorder | [ShortcutEdit](https://vyrnexis.github.io/nimvcl/components/ShortcutEdit.html) |
| [MaskEdit](components/maskedit.md) | Masked single-line text input | [MaskEdit](https://vyrnexis.github.io/nimvcl/components/MaskEdit.html) |
| [Memo](components/memo.md) | Multi-line text editor | [Memo](https://vyrnexis.github.io/nimvcl/components/Memo.html) |
| [CodeEdit](components/codeedit.md) | Source editor with completion, highlighting, folding, minimap, search and file encodings | [CodeEdit](https://vyrnexis.github.io/nimvcl/components/CodeEdit.html) · [FindBar](https://vyrnexis.github.io/nimvcl/components/FindBar.html) |
| [SpinEdit](components/spinedit.md) | Integer edit with up and down buttons | [SpinEdit](https://vyrnexis.github.io/nimvcl/components/SpinEdit.html) |
| [FileNameEdit, DirectoryEdit and FloatSpinEdit](components/path-and-float-edits.md) | File/folder browse edits and floating-point spin edit | [FileNameEdit](https://vyrnexis.github.io/nimvcl/components/FileNameEdit.html) · [DirectoryEdit](https://vyrnexis.github.io/nimvcl/components/DirectoryEdit.html) · [FloatSpinEdit](https://vyrnexis.github.io/nimvcl/components/FloatSpinEdit.html) |
| [CalendarView, DateEdit and TimeEdit](components/calendar.md) | Month-grid calendar, date input and time input | [CalendarView](https://vyrnexis.github.io/nimvcl/components/CalendarView.html) · [DateEdit](https://vyrnexis.github.io/nimvcl/components/DateEdit.html) · [TimeEdit](https://vyrnexis.github.io/nimvcl/components/TimeEdit.html) |
| [ComboBox](components/combobox.md) | Edit or list with a drop-down, owner-drawn rows | [ComboBox](https://vyrnexis.github.io/nimvcl/components/ComboBox.html) |
| [TrackBar](components/trackbar.md) | Slider | [TrackBar](https://vyrnexis.github.io/nimvcl/components/TrackBar.html) |
| [RangeSlider](components/rangeslider.md) | Two-thumb range slider | [RangeSlider](https://vyrnexis.github.io/nimvcl/components/RangeSlider.html) |
| [ScrollBar](components/scrollbar.md) | Standalone scrollbar | [ScrollBar](https://vyrnexis.github.io/nimvcl/components/ScrollBar.html) |

### Containers and layout

| Guide | What it covers | Component reference |
|---|---|---|
| [Panel and GroupBox](components/panel.md) | Grouping containers | [Panel](https://vyrnexis.github.io/nimvcl/components/Panel.html) · [GroupBox](https://vyrnexis.github.io/nimvcl/components/GroupBox.html) |
| [CollapsiblePanel and Accordion](components/collapsible.md) | Expandable disclosure panels and accordion stacks | [CollapsiblePanel](https://vyrnexis.github.io/nimvcl/components/CollapsiblePanel.html) · [Accordion](https://vyrnexis.github.io/nimvcl/components/Accordion.html) |
| [FlowPanel](components/flowpanel.md) | Wrapping row or column layout | [FlowPanel](https://vyrnexis.github.io/nimvcl/components/FlowPanel.html) |
| [GridPanel](components/gridpanel.md) | Rows and columns with track sizes | [GridPanel](https://vyrnexis.github.io/nimvcl/components/GridPanel.html) |
| [ScrollBox](components/scrollbox.md) | Scrolling container | [ScrollBox](https://vyrnexis.github.io/nimvcl/components/ScrollBox.html) |
| [Splitter](components/splitter.md) | Resizable divider | [Splitter](https://vyrnexis.github.io/nimvcl/components/Splitter.html) |
| [PageControl and TabControl](components/pagecontrol.md) | Tabs and pages | [PageControl](https://vyrnexis.github.io/nimvcl/components/PageControl.html) · [TabControl](https://vyrnexis.github.io/nimvcl/components/TabControl.html) · [TabSheet](https://vyrnexis.github.io/nimvcl/components/TabSheet.html) |
| [DockSite and DockPanel](components/docksite.md) | Dock panels, tab groups, floating windows | [DockSite](https://vyrnexis.github.io/nimvcl/components/DockSite.html) · [DockPanel](https://vyrnexis.github.io/nimvcl/components/DockPanel.html) |
| [Frame](components/frame.md) | Reusable composite control | [Frame](https://vyrnexis.github.io/nimvcl/components/Frame.html) |
| [Bevel](components/bevel.md) | Separator lines and frames | [Bevel](https://vyrnexis.github.io/nimvcl/components/Bevel.html) |

### Display and drawing

| Guide | What it covers | Component reference |
|---|---|---|
| [PaintBox](components/paintbox.md) | Draw with `onPaint` | [PaintBox](https://vyrnexis.github.io/nimvcl/components/PaintBox.html) |
| [Image](components/image.md) | `ImageControl` and the `Image` type | [ImageControl](https://vyrnexis.github.io/nimvcl/components/ImageControl.html) |
| [ImageList](components/imagelist.md) | Numbered icons shared by controls, `ImageListRef` | [ImageList](https://vyrnexis.github.io/nimvcl/components/ImageList.html) |
| [ProgressBar](components/progressbar.md) | Progress and busy indicator | [ProgressBar](https://vyrnexis.github.io/nimvcl/components/ProgressBar.html) |
| [BusyIndicator and Toast](components/feedback.md) | Animated activity spinner and timed or dismissible status banner | [BusyIndicator](https://vyrnexis.github.io/nimvcl/components/BusyIndicator.html) · [Toast](https://vyrnexis.github.io/nimvcl/components/Toast.html) |
| [Shape and SimpleChart](components/shapes.md) | Geometric primitives and bar/line charts | [Shape](https://vyrnexis.github.io/nimvcl/components/Shape.html) · [SimpleChart](https://vyrnexis.github.io/nimvcl/components/SimpleChart.html) |
| [StatusBar](components/statusbar.md) | Panels with images, click events and automatic hints | [StatusBar](https://vyrnexis.github.io/nimvcl/components/StatusBar.html) · [StatusPanel](https://vyrnexis.github.io/nimvcl/components/StatusPanel.html) |
| [Hint](components/hint.md) | Tooltips and hover text | [Control](https://vyrnexis.github.io/nimvcl/components/Control.html) |
| [RichView](components/richview.md) | Read-only rich document viewer (headings, lists, code blocks, links) | [RichView](https://vyrnexis.github.io/nimvcl/components/RichView.html) |
| [DiffView](components/diffview.md) | Side-by-side text comparison with change navigation; the pure `lineDiff` API | [DiffView](https://vyrnexis.github.io/nimvcl/components/DiffView.html) |
| [ObjectInspector](components/inspector.md) | Property grid for any registered object, editor dialogs, context menu and override hooks | [ObjectInspector](https://vyrnexis.github.io/nimvcl/components/ObjectInspector.html) |

### Lists, trees and tables

| Guide | What it covers | Component reference |
|---|---|---|
| [ListBox](components/listbox.md) | One-line items, type-ahead, virtual mode | [ListBox](https://vyrnexis.github.io/nimvcl/components/ListBox.html) |
| [ListView](components/listview.md) | Report, list and icon views, item images and checks, Items Editor | [ListView](https://vyrnexis.github.io/nimvcl/components/ListView.html) · [ListColumn](https://vyrnexis.github.io/nimvcl/components/ListColumn.html) |
| [TreeView](components/treeview.md) | Trees with lazy children, columns, item images and checks, Items Editor | [TreeView](https://vyrnexis.github.io/nimvcl/components/TreeView.html) · [TreeColumn](https://vyrnexis.github.io/nimvcl/components/TreeColumn.html) |
| [ShellTreeView and ShellListView](components/shellviews.md) | The folders of the computer and the files in them | [ShellTreeView](https://vyrnexis.github.io/nimvcl/components/ShellTreeView.html) · [ShellListView](https://vyrnexis.github.io/nimvcl/components/ShellListView.html) |
| [DrawGrid and StringGrid](components/grids.md) | Cell tables, `cells`, `colWidths`, `rowHeights` | [DrawGrid](https://vyrnexis.github.io/nimvcl/components/DrawGrid.html) · [StringGrid](https://vyrnexis.github.io/nimvcl/components/StringGrid.html) |
| [ValueListEditor](components/valuelisteditor.md) | Two-column key/value editor with per-key editors and pick lists | [ValueListEditor](https://vyrnexis.github.io/nimvcl/components/ValueListEditor.html) |

### Menus, dialogs and non-visual

| Guide | What it covers | Component reference |
|---|---|---|
| [Menus](components/menus.md) | `MainMenu`, `PopupMenu`, `MenuItem` | [MainMenu](https://vyrnexis.github.io/nimvcl/components/MainMenu.html) · [PopupMenu](https://vyrnexis.github.io/nimvcl/components/PopupMenu.html) · [MenuItem](https://vyrnexis.github.io/nimvcl/components/MenuItem.html) |
| [ToolBar](components/toolbar.md) | `ToolBar` and `ToolButton` | [ToolBar](https://vyrnexis.github.io/nimvcl/components/ToolBar.html) · [ToolButton](https://vyrnexis.github.io/nimvcl/components/ToolButton.html) |
| [Dialogs](components/dialogs.md) | Message boxes, input prompt, colour and font pickers, file dialogs | [ColorPicker](https://vyrnexis.github.io/nimvcl/components/ColorPicker.html) · [ColorSwatchGrid](https://vyrnexis.github.io/nimvcl/components/ColorSwatchGrid.html) · [ColorDialog](https://vyrnexis.github.io/nimvcl/components/ColorDialog.html) · [FontDialog](https://vyrnexis.github.io/nimvcl/components/FontDialog.html) · [OpenDialog](https://vyrnexis.github.io/nimvcl/components/OpenDialog.html) · [SaveDialog](https://vyrnexis.github.io/nimvcl/components/SaveDialog.html) · [SelectFolderDialog](https://vyrnexis.github.io/nimvcl/components/SelectFolderDialog.html) |
| [TaskDialog](components/taskdialog.md) | Rich modal dialog with custom buttons, details toggle and verification checkbox | [TaskDialog](https://vyrnexis.github.io/nimvcl/components/TaskDialog.html) |
| [Printer and PrintDialog](components/printing.md) | Pages drawn with a `Canvas`, printed or saved as PDF | [PrintDialog](https://vyrnexis.github.io/nimvcl/components/PrintDialog.html) |
| [FormStorage](components/formstorage.md) | Saves and restores form bounds, splitters and custom values | [FormStorage](https://vyrnexis.github.io/nimvcl/components/FormStorage.html) |
| [Timer](components/timer.md) | Periodic `onTimer`, tick coalescing | [Timer](https://vyrnexis.github.io/nimvcl/components/Timer.html) |
| [DataSource and DataList](components/datasource.md) | Controls bound to a list of objects | [DataSource](https://vyrnexis.github.io/nimvcl/components/DataSource.html) |
| [Validator](components/validator.md) | Non-visual control validator | [Validator](https://vyrnexis.github.io/nimvcl/components/Validator.html) |
| [TrayIcon](components/trayicon.md) | System tray icon and menu (Linux SNI/dbusmenu + SDL3 fallback) | [TrayIcon](https://vyrnexis.github.io/nimvcl/components/TrayIcon.html) |
| [Notifier](components/notifier.md) | Desktop notifications on Linux, Windows and (plain ones) macOS | [Notifier](https://vyrnexis.github.io/nimvcl/components/Notifier.html) |

## Reference

| Page | What it covers |
|---|---|
| [Popups, menus and hints](popups-menus.md) | Popup windows, key-handler chain, modal details |
| [Form macro syntax](forms.md) | Every statement the `form` / `frame` macros accept |
| [Changelog](../CHANGELOG.md) | What each release added |
| `src/nimvcl/**/*.nim` | The module comments are the most detailed reference |

The online Component Reference is generated from the property registry. Build it
with `nimble gendocs` (into `build/docs_site`). Every registered class needs a
description, a category, a module, an example in both styles and, if it is
visual, a preview: `tools/gendocs.nim` fails without them.
`bash scripts/check_doc_examples.sh` also compiles and starts every example and
checks the relative links of these pages.

## Delphi to nimvcl cheat sheet

| Delphi | nimvcl |
|---|---|
| `Application.Run` | `Application.run(form)` |
| `Align := alClient` | `c.align = alClient` |
| `Anchors := [akLeft, akRight]` | `c.anchors = {akLeft, akRight}` |
| `Button.Default := True` | `button.isDefault = true` |
| `ShowMessage('x')` | `showMessage("x")` |
| `Form.ShowModal` | `form.showModal()` |
| `TTimer.Interval` | `newTimer(owner, interval)` |
| `Items.Add('x')` | `list.items.add "x"` (or `list.add "x"`) |
| `Sender as TButton` | `Button(sender)` |
| `Parent := Panel1` | pass the parent to the constructor, or `c.parent = panel` |
