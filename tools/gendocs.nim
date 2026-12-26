## gendocs: generates the static, Delphi-style component reference of nimvcl.
##
## Headless (run it with `SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=software`,
## `nimble gendocs` does). It reads the property registry (`dsl/props` and
## `dsl/props_std`: the same data the object inspector and the form loader work
## from), renders every visual control in the light and the dark theme, and
## writes plain HTML, CSS and JS that work from GitHub Pages and from `file://`:
##
## ```
## <out>/index.html
## <out>/style.css, <out>/site.js
## <out>/components/<Class>.html
## <out>/img/<Class>-light.png, <out>/img/<Class>-dark.png
## ```
##
## Usage: `gendocs [--out:<dir>] [--examples:<dir>]`
##
## It fails when a registered class lacks a description, a category, a module,
## either example or (if it is visual) a preview, and on broken page links.
##
## * `--out:<dir>`       output directory (default `build/docs_site`): a new or
##                       empty one, or one an earlier run made
## * `--examples:<dir>`  also write every code example, as `<Class>_dsl.nim`
##                       (the declarative `form` DSL) and `<Class>_imp.nim` (the
##                       imperative version), and `<Class>_mod.nim` (the module
##                       named on the page), so a script can check them

import std/[os, strutils, algorithm, tables, parseopt]
import nimvcl
import nimvcl/dsl/props_std
import nimvcl/controls/inspector

const
  NimbleText = staticRead("../nimvcl.nimble")
  RepoUrl = "https://github.com/Vyrnexis/nimvcl"
  SiteUrl = "https://vyrnexis.github.io/nimvcl/"
  ShotScale = 2'f32           ## screenshots are rendered at this display scale

# ---------------------------------------------------------------- helpers

proc escHtml(s: string): string =
  for ch in s:
    case ch
    of '<': result.add "&lt;"
    of '>': result.add "&gt;"
    of '&': result.add "&amp;"
    of '"': result.add "&quot;"
    else: result.add ch

proc readVersion(): string =
  for line in NimbleText.splitLines:
    let l = line.strip
    if l.startsWith("version"):
      let a = l.find('"')
      let b = l.rfind('"')
      if a >= 0 and b > a: return l[a + 1 ..< b]
  "0.0.0"

proc ciLess(a, b: string): int = cmp(a.toLowerAscii, b.toLowerAscii)

# ------------------------------------------------------------- categories

type
  CatDef = tuple[id, title, blurb: string]

const Cats: array[6, CatDef] = [
  ("standard", "Standard",
   "Buttons, text, input and simple containers: the everyday controls."),
  ("data", "Lists, Trees & Data",
   "Controls that show many items: lists, trees, grids, documents and code."),
  ("layout", "Layout & Containers",
   "Forms, pages, splitters, panels and other controls that arrange or decorate."),
  ("menus", "Menus & Bars",
   "Menus, tool bars, status bars and actions."),
  ("nonvisual", "Non-Visual & Dialogs",
   "Components without a visible surface of their own."),
  ("base", "Base & Abstract",
   "Abstract base classes: they cannot be created, they carry what their descendants share.")]

proc catIndex(id: string): int =
  for i, c in Cats:
    if c.id == id: return i
  0

proc categoryOf(ci: ClassInfo): string =
  ## "" for a concrete class nobody has placed yet: `classProblems` reports it.
  case ci.name
  of "Label", "LinkLabel", "Button", "CheckBox", "RadioButton", "RadioGroup", "CheckGroup",
     "ToggleSwitch", "SegmentedControl", "Edit", "SearchEdit", "ShortcutEdit", "MaskEdit", "Memo",
     "SpinEdit", "FloatSpinEdit", "FileNameEdit", "DirectoryEdit", "CalendarView", "DateEdit",
     "TimeEdit", "ComboBox", "ListBox", "GroupBox", "Panel", "ScrollBox", "TrackBar", "RangeSlider",
     "ProgressBar", "BusyIndicator", "Toast", "ScrollBar", "ColorPicker", "ColorSwatchGrid":
    "standard"
  of "CheckListBox", "ListView", "ListColumn", "TreeView", "TreeColumn", "ShellTreeView",
     "ShellListView", "DrawGrid", "StringGrid", "ValueListEditor", "SimpleChart", "RichView",
     "CodeEdit", "DiffView", "FindBar", "ObjectInspector":
    "data"
  of "Form", "PageControl", "TabControl", "TabSheet", "Splitter", "Bevel", "Shape",
     "Frame", "FlowPanel", "GridPanel", "CollapsiblePanel", "Accordion", "PaintBox",
     "ImageControl", "DockSite", "DockPanel":
    "layout"
  of "MainMenu", "PopupMenu", "MenuItem", "ToolBar", "ToolButton", "StatusBar",
     "StatusPanel", "ActionList", "Action":
    "menus"
  of "Component", "DataModule", "Timer", "Validator", "DataSource", "ImageList", "ColorDialog",
     "FontDialog", "OpenDialog", "SaveDialog", "SelectFolderDialog", "TaskDialog", "PrintDialog",
     "FormStorage", "TrayIcon", "Notifier":
    "nonvisual"
  else:
    if ci.abstract: "base" else: ""

# ------------------------------------------------------------ class facts

const Descriptions = {
  "Accordion": "A stack of CollapsiblePanel sections that, by default, keeps only one of them open.",
  "BusyIndicator": "A spinning ring with an optional caption for work of unknown length.",
  "CalendarView": "A month grid to pick a date with the mouse or the keyboard, with optional limits.",
  "CheckGroup": "A captioned group of check boxes built from a list of strings, in one or more columns.",
  "CheckListBox": "A list box with a check box on every item.",
  "CollapsiblePanel": "A container with a header that folds its content away and opens it again.",
  "DataModule": "A non-visual owner for components that forms share, such as timers, image lists and dialogs.",
  "DateEdit": "A date field that drops down a calendar, with a display format and optional limits.",
  "DirectoryEdit": "A folder path field with a button that opens the folder dialog.",
  "FileNameEdit": "A file path field with a button that opens the open or save dialog.",
  "FloatSpinEdit": "A decimal number field with step buttons, a value range and a fixed number of decimals.",
  "LinkLabel": "Static text with clickable inline links that are reported to `onLinkClick`.",
  "RadioGroup": "A captioned group of radio buttons built from a list of strings, one of which is selected.",
  "Shape": "A rectangle, rounded rectangle, ellipse or circle with a fill and a border.",
  "SimpleChart": "A small bar, line or pie chart of labelled values.",
  "TextView": "Abstract base of RichView and DiffView: selecting and copying text.",
  "Toast": "A status banner inside a form that can be dismissed or disappears by itself.",
  "Component": "Base of everything that can be owned: it has a name and an owner, and frees what it owns.",
  "Control": "Abstract base of every visual control: position, size, alignment, colours, font, focus and the mouse and keyboard events.",
  "Container": "Abstract base of controls that hold other controls and lay them out by alignment and anchors.",
  "ScrollingControl": "Abstract base of containers with scroll bars: lists, trees, grids, memos and editors.",
  "TabBase": "Abstract base of PageControl and TabControl: the tab strip, its position and the tab events.",
  "Form": "A top-level window. Owns its controls, handles the event loop, focus, menus and modal dialogs.",
  "Label": "Static text, optionally wrapped, muted or bound to a control through a mnemonic.",
  "Button": "A push button with a caption, an optional icon, and a default or cancel role in a form.",
  "CheckBox": "A box with a caption that is checked, unchecked, or optionally grayed.",
  "RadioButton": "A round choice of a group: checking one unchecks the others in the same parent.",
  "ToggleSwitch": "An on/off switch with a sliding knob and an optional caption.",
  "SegmentedControl": "A row of mutually exclusive segments, like a compact radio group or a tab bar.",
  "Panel": "A container with an optional caption and border; the general purpose grouping control.",
  "GroupBox": "A framed container with a caption, used to group related controls.",
  "Frame": "A reusable panel: declare its controls once with the `frame` macro and drop it into any form.",
  "Bevel": "A decorative line, box or frame: separators and outlines.",
  "PaintBox": "An empty surface you draw on yourself in its `onPaint` event.",
  "ImageControl": "Shows an image, optionally stretched, centred or scaled proportionally (also registered as `Image`).",
  "ScrollBox": "A scrolling container whose scroll bars follow the size of its content.",
  "Splitter": "A bar between two controls that the user drags to resize the one it is aligned against.",
  "FlowPanel": "A panel that flows its children left to right (or top to bottom) and wraps them at its edge.",
  "GridPanel": "A panel that places its children in the cells of a grid of absolute, percent and auto rows and columns.",
  "StatusBar": "A bar of text panels along the bottom of a window, optionally with a size grip.",
  "StatusPanel": "One text panel of a StatusBar: its text, width and alignment.",
  "ToolBar": "A row of tool buttons that sizes its own height, with an optional overflow menu.",
  "ToolButton": "A button, check button, separator or divider on a ToolBar.",
  "TabControl": "A bare tab strip: it draws the tabs, you fill the area below yourself.",
  "PageControl": "A tabbed container with one TabSheet per page.",
  "TabSheet": "One page of a PageControl: a container with a caption shown on its tab.",
  "Edit": "A single-line text field with placeholder, password mode, length limit and case conversion.",
  "SearchEdit": "A search field with magnifier icon, clear button and debounced onSearch event.",
  "ShortcutEdit": "Records a keyboard shortcut before menu shortcuts, actions or mnemonics run.",
  "MaskEdit": "A single-line text field constrained by a VCL input mask.",
  "Memo": "A multi-line text editor with undo, word wrap and scroll bars.",
  "SpinEdit": "A number field with up and down buttons and a value range.",
  "ComboBox": "A drop-down list, optionally with an editable text field and auto-completion.",
  "ListBox": "A scrolling list of text items with single, multiple or extended selection.",
  "TrackBar": "A slider that picks an integer within a range, with optional tick marks.",
  "RangeSlider": "A slider with two thumbs that picks an integer range.",
  "ProgressBar": "Shows the progress of a task as a filled bar, or an indeterminate marquee.",
  "ScrollBar": "A stand-alone horizontal or vertical scroll bar with a range, a page size and a position.",
  "TreeView": "A scrolling tree of nodes with check boxes, icons, in-place rename and fast handling of 100,000 nodes.",
  "ListView": "Items shown as a report with columns, as a list or as icons, with check boxes and sorting arrows.",
  "ListColumn": "One column of a ListView report: caption, width, limits and alignment.",
  "ShellTreeView": "The folders of the computer as a tree, read as they are opened.",
  "ShellListView": "The files of a folder with size, type and date, sorted by a click on the header.",
  "TreeColumn": "One column of a TreeView: caption, width, limits and alignment.",
  "DrawGrid": "A scrolling grid with frozen header cells that you paint yourself: suits big or computed data.",
  "StringGrid": "A DrawGrid that stores text per cell, with in-place editing and sortable columns.",
  "CodeEdit": "A source code editor: syntax highlighting, line numbers, folding, bracket matching, find and replace.",
  "RichView": "A read-only rich document viewer: headings, paragraphs, lists, code blocks, bold, italic and links.",
  "Timer": "Fires `onTimer` at an interval on the UI thread.",
  "ValueListEditor": "A two-column table of names and values, with an editor kind and pick list per name.",
  "TimeEdit": "A time field with buttons that step the part at the caret, in 12 or 24 hours.",
  "DataSource": "Connects controls to rows of data and holds the current row.",
  "Validator": "Checks one control's value and shows any error at the control.",
  "TaskDialog": "A rich modal dialog with a main instruction, custom buttons, expandable details and a verification checkbox.",
  "PrintDialog": "Asks for the printer, paper, copies and pages before a Printer draws them, or for a PDF file.",
  "FormStorage": "Saves and restores a form's bounds, maximized state, splitters and custom values in an INI file.",
  "ImageList": "A list of equally sized images that other controls refer to by index.",
  "MainMenu": "The menu bar of a form, with drop-down menus, shortcuts and check or radio items.",
  "PopupMenu": "A context menu, attached to a control with `attachPopupMenu`.",
  "MenuItem": "One item of a MainMenu or PopupMenu: a command, a check or radio item, a separator or a sub-menu.",
  "ActionList": "A collection of Actions that menus, tool buttons and buttons share.",
  "Action": "A command with a caption, hint, shortcut and enabled state, shared by every control linked to it.",
  "ColorPicker": "An embeddable colour picker with live preview, validated hex input, RGBA channels and preset swatches.",
  "ColorSwatchGrid": "A keyboard-accessible grid of selectable colour swatches.",
  "DiffView": "A side-by-side text comparison viewer with syntax colours, line numbers and word-level change highlights.",
  "FindBar": "A compact search-and-replace bar that can drive a linked CodeEdit or report through callbacks.",
  "DockSite": "A docking container that arranges DockPanels into splits, tab groups and floating windows.",
  "DockPanel": "A named dockable panel placed inside a DockSite.",
  "ObjectInspector": "A Delphi-style property and event grid for any registered object (imported from `nimvcl/controls/inspector`).",
  "ColorDialog": "A reusable modal colour picker dialog component.",
  "FontDialog": "A reusable modal font family, size and style picker dialog component.",
  "FileDialogBase": "Abstract base of OpenDialog, SaveDialog and SelectFolderDialog: title, initial folder and execution state.",
  "OpenDialog": "A native modal file-open dialog with filter lists and optional multi-selection.",
  "SaveDialog": "A native modal file-save dialog with filter lists.",
  "SelectFolderDialog": "A native modal folder-selection dialog.",
  "TrayIcon": "A system tray icon with shared ImageList/picture icons and a native menu (Linux StatusNotifierItem + SDL3 fallback).",
  "Notifier": "A non-visual desktop notification component: D-Bus on Linux, toasts on Windows, plain banners on macOS."
}.toTable

proc moduleOf(name: string): string =
  case name
  of "Component": "nimvcl/core/component"
  of "DataModule": "nimvcl/core/datamodule"
  of "LinkLabel": "nimvcl/controls/linklabel"
  of "CheckListBox", "RadioGroup", "CheckGroup": "nimvcl/controls/checklistbox"
  of "FileNameEdit", "DirectoryEdit", "FloatSpinEdit": "nimvcl/controls/pathedit"
  of "CalendarView", "DateEdit", "TimeEdit": "nimvcl/controls/calendar"
  of "CollapsiblePanel", "Accordion": "nimvcl/controls/collapsible"
  of "BusyIndicator", "Toast": "nimvcl/controls/feedback"
  of "Shape", "SimpleChart": "nimvcl/controls/shapes"
  of "TextView": "nimvcl/controls/textview"
  of "Control", "Container": "nimvcl/core/control"
  of "Form": "nimvcl/core/form"
  of "Timer": "nimvcl/core/timer"
  of "Validator": "nimvcl/controls/validator"
  of "DataSource": "nimvcl/controls/datasource"
  of "ValueListEditor": "nimvcl/controls/valuelist"
  of "ScrollingControl": "nimvcl/controls/scrolling"
  of "Label": "nimvcl/controls/label"
  of "Button": "nimvcl/controls/button"
  of "CheckBox": "nimvcl/controls/checkbox"
  of "RadioButton": "nimvcl/controls/radiobutton"
  of "ToggleSwitch": "nimvcl/controls/toggleswitch"
  of "SegmentedControl": "nimvcl/controls/segmentedcontrol"
  of "Panel", "GroupBox": "nimvcl/controls/panel"
  of "Frame": "nimvcl/controls/frame"
  of "Bevel": "nimvcl/controls/bevel"
  of "PaintBox": "nimvcl/controls/paintbox"
  of "ImageControl": "nimvcl/controls/imagectl"
  of "ScrollBox": "nimvcl/controls/scrollbox"
  of "Splitter": "nimvcl/controls/splitter"
  of "FlowPanel", "GridPanel": "nimvcl/controls/flowpanel"
  of "StatusBar", "StatusPanel": "nimvcl/controls/statusbar"
  of "ToolBar", "ToolButton": "nimvcl/controls/toolbar"
  of "TabBase", "TabControl", "PageControl", "TabSheet": "nimvcl/controls/pagecontrol"
  of "Edit": "nimvcl/controls/edit"
  of "SearchEdit": "nimvcl/controls/searchedit"
  of "ShortcutEdit": "nimvcl/controls/shortcutedit"
  of "MaskEdit": "nimvcl/controls/maskedit"
  of "Memo": "nimvcl/controls/memo"
  of "SpinEdit": "nimvcl/controls/spinedit"
  of "ComboBox": "nimvcl/controls/combobox"
  of "ListBox": "nimvcl/controls/listbox"
  of "TrackBar": "nimvcl/controls/trackbar"
  of "RangeSlider": "nimvcl/controls/rangeslider"
  of "ProgressBar": "nimvcl/controls/progressbar"
  of "ScrollBar": "nimvcl/controls/scrollbar"
  of "TreeView", "TreeColumn": "nimvcl/controls/treeview"
  of "ShellTreeView", "ShellListView": "nimvcl/controls/shellviews"
  of "ListView", "ListColumn": "nimvcl/controls/listview"
  of "DrawGrid", "StringGrid": "nimvcl/controls/grids"
  of "CodeEdit": "nimvcl/controls/codeedit"
  of "RichView": "nimvcl/controls/richview"
  of "ImageList": "nimvcl/controls/imagelist"
  of "MainMenu", "PopupMenu", "MenuItem": "nimvcl/controls/menus"
  of "ActionList", "Action": "nimvcl/controls/actions"
  of "ColorPicker", "ColorSwatchGrid", "ColorDialog": "nimvcl/controls/colordialog"
  of "FontDialog": "nimvcl/controls/fontdialog"
  of "FileDialogBase", "OpenDialog", "SaveDialog", "SelectFolderDialog": "nimvcl/controls/dialogs"
  of "TaskDialog": "nimvcl/controls/taskdialog"
  of "PrintDialog": "nimvcl/controls/printer"
  of "FormStorage": "nimvcl/controls/formstorage"
  of "DiffView": "nimvcl/controls/diffview"
  of "FindBar": "nimvcl/controls/findbar"
  of "DockSite", "DockPanel": "nimvcl/controls/docking"
  of "ObjectInspector": "nimvcl/controls/inspector"
  of "TrayIcon": "nimvcl/controls/trayicon"
  of "Notifier": "nimvcl/controls/notifier"
  else: ""

const OutsideUmbrella = ["ObjectInspector"]   ## `import nimvcl` does not export these

proc hostOf(name: string): string =
  ## The class whose screenshot shows `name`, for classes that only exist
  ## inside another control.
  case name
  of "TabSheet": "PageControl"
  of "ToolButton": "ToolBar"
  of "StatusPanel": "StatusBar"
  of "ListColumn": "ListView"
  of "TreeColumn": "TreeView"
  of "MenuItem": "MainMenu"
  of "DockPanel": "DockSite"
  else: ""

proc isLarge(name: string): bool =
  name in ["Form", "Accordion", "CalendarView", "CheckListBox", "CollapsiblePanel",
           "SimpleChart", "ValueListEditor", "Memo", "ListBox", "TreeView", "ListView", "ShellTreeView", "ShellListView", "DrawGrid",
           "StringGrid", "CodeEdit", "RichView", "PageControl", "TabControl",
           "ScrollBox", "FlowPanel", "GridPanel", "GroupBox", "Panel", "Frame",
           "ColorPicker", "DiffView", "DockSite", "ObjectInspector"]

# -------------------------------------------------------------- previews

proc sampleImage(): Image =
  ## A small gradient with a diagonal.
  result = newImage(64, 64)
  for y in 0 ..< 64:
    for x in 0 ..< 64:
      var c = rgb(40 + x * 3, 110 + y * 2, 230 - x * 2)
      if abs(x - y) < 3: c = rgb(255, 255, 255)
      result.setPixel(x, y, c)

const SampleCode = """
import std/strutils

type Point = object
  x, y: int

proc dist(a, b: Point): float =
  # Euclidean distance
  let dx = float(a.x - b.x)
  let dy = float(a.y - b.y)
  result = sqrt(dx * dx + dy * dy)

for i in 1 .. 3:
  echo "point ", i, ": ", dist(Point(x: 0, y: 0), Point(x: i, y: 4))
"""

proc buildPreview(name: string, f: Form): bool =
  ## Fills the preview form `f` with sample content for class `name`; false
  ## when the class has no preview of its own.
  result = true
  case name
  of "Form":
    f.caption = "Sample form"
    newLabel(f, "User name:", 16, 20)
    let user = newEdit(f, "", 100, 16, 280)
    user.placeholder = "Your name"
    newCheckBox(f, "Remember me", checked = true, left = 100, top = 56)
    let ok = newButton(f, "OK", 220, 170, 80, 30)
    ok.isDefault = true
    newButton(f, "Cancel", 310, 170, 80, 30)
  of "Label":
    newLabel(f, "A standard label", 16, 14)
    let m = newLabel(f, "A muted label", 16, 42)
    m.muted = true
    let b = newLabel(f, "Bold and larger", 16, 70)
    b.font = font(size = 18, style = {fsBold})
  of "Button":
    newButton(f, "Button", 16, 16, 100, 32)
    let d = newButton(f, "Default", 126, 16, 100, 32)
    d.isDefault = true
    let x = newButton(f, "Disabled", 236, 16, 100, 32)
    x.enabled = false
    let fl = newButton(f, "Flat", 16, 66, 100, 32)
    fl.flat = true
  of "CheckBox":
    newCheckBox(f, "Unchecked", left = 16, top = 14)
    newCheckBox(f, "Checked", checked = true, left = 16, top = 42)
    let g = newCheckBox(f, "Grayed", left = 180, top = 14)
    g.allowGrayed = true
    g.state = cbGrayed
    let d = newCheckBox(f, "Disabled", checked = true, left = 180, top = 42)
    d.enabled = false
  of "RadioButton":
    newRadioButton(f, "Small", checked = true, left = 16, top = 14)
    newRadioButton(f, "Medium", left = 16, top = 42)
    newRadioButton(f, "Large", left = 16, top = 70)
    let d = newRadioButton(f, "Disabled", left = 180, top = 14)
    d.enabled = false
  of "ToggleSwitch":
    newToggleSwitch(f, "Dark mode", checked = true, left = 16, top = 16)
    newToggleSwitch(f, "Notifications", checked = false, left = 16, top = 52)
    let d = newToggleSwitch(f, "Disabled", checked = true, left = 190, top = 16)
    d.enabled = false
  of "SegmentedControl":
    newSegmentedControl(f, @["Day", "Week", "Month"], 1, 16, 16, 240)
    newSegmentedControl(f, @["List", "Grid"], 0, 16, 64, 160)
  of "Panel":
    let a = newPanel(f, "No border", 16, 16, 120, 70)
    a.borderStyle = pbNone
    let b = newPanel(f, "Single", 150, 16, 120, 70)
    b.borderStyle = pbSingle
    let c = newPanel(f, "Raised", 284, 16, 120, 70)
    c.borderStyle = pbRaised
  of "GroupBox":
    let g = newGroupBox(f, "Options", 16, 16, 180, 130)
    newCheckBox(g, "Enabled", checked = true, left = 12, top = 28)
    newCheckBox(g, "Visible", left = 12, top = 56)
    newCheckBox(g, "Sorted", left = 12, top = 84)
    let h = newGroupBox(f, "Size", 216, 16, 180, 130)
    newRadioButton(h, "Small", left = 12, top = 28)
    newRadioButton(h, "Large", checked = true, left = 12, top = 56)
  of "Frame":
    let fr = newFrame(f, 16, 16, 260, 150)
    newLabel(fr, "Address", 12, 10)
    let street = newEdit(fr, "", 12, 36, 230)
    street.placeholder = "Street"
    let city = newEdit(fr, "", 12, 72, 230)
    city.placeholder = "City"
    newButton(fr, "Apply", 12, 108, 90, 28)
  of "Bevel":
    newLabel(f, "Settings", 16, 12)
    newBevel(f, bsTopLine, 16, 40, 320, 1)
    newBevel(f, bsBox, 16, 56, 150, 48)
    newBevel(f, bsFrame, 186, 56, 150, 48)
  of "PaintBox":
    let pb = newPaintBox(f, 16, 16, 320, 80)
    pb.onPaint = proc(sender: Control, c: Canvas) =
      let r = sender.clientRect
      c.fillRoundRect(r, 8, rgb(30, 41, 59))
      c.fillRoundRect(rectF(0, 0, r.w * 0.65, r.h), 8, rgb(34, 197, 94))
      c.textRect("Custom drawing: 65%", font(size = 16), r, clWhite,
                 taCenter, vaCenter)
  of "ImageControl":
    let img = newImageControl(f, sampleImage(), 16, 14, 92, 92)
    img.stretch = true
    let p = newImageControl(f, sampleImage(), 130, 14, 200, 92)
    p.proportional = true
    p.center = true
  of "ScrollBox":
    let sb = newScrollBox(f, 16, 16, 300, 150)
    for i in 0 ..< 12:
      newCheckBox(sb, "Option " & $(i + 1), checked = i mod 3 == 0,
                  left = 8, top = float32(8 + i * 28))
  of "Splitter":
    let l = newPanel(f, "Left", 0, 0, 120, 100)
    l.align = alLeft
    let s = newSplitter(f, alLeft)
    s.minSize = 60
    let r = newPanel(f, "Right", 0, 0, 100, 100)
    r.align = alClient
  of "FlowPanel":
    let fp = newFlowPanel(f, 16, 16, 300, 150)
    fp.hGap = 8
    fp.vGap = 8
    fp.padding = spacing(8)
    for i in 1 .. 8:
      newButton(fp, "Item " & $i, 0, 0, 80, 28)
  of "GridPanel":
    let gp = newGridPanel(f, 16, 16, 360, 110)
    gp.columns = @[gsAbsolute(90), gsPercent(100)]
    gp.rows = @[gsAuto(), gsAuto(), gsAuto()]
    gp.padding = spacing(8)
    newLabel(gp, "Name:")
    newEdit(gp, "Ada Lovelace")
    newLabel(gp, "City:")
    newEdit(gp, "London")
    newLabel(gp, "Country:")
    newEdit(gp, "United Kingdom")
  of "StatusBar":
    newLabel(f, "Main window area", 16, 16)
    let sb = newStatusBar(f)
    sb.addPanel("Ready", 140)
    sb.addPanel("Ln 12, Col 4", 100, taRight)
    sb.addPanel("UTF-8", 100)
  of "ToolBar":
    let tb = newToolBar(f)
    newToolButton(tb, "New")
    newToolButton(tb, "Open")
    newToolButton(tb, "Save")
    newToolButton(tb, kind = tbsSeparator)
    let bold = newToolButton(tb, "Bold", tbsCheck)
    bold.down = true
    newToolButton(tb, "Italic", tbsCheck)
    newLabel(f, "Client area", 16, 60)
  of "MainMenu":
    let menu = newMainMenu(f)
    let file = menu.addItem("&File")
    file.addItem("&New", nil, shortcut("Ctrl+N"))
    file.addItem("&Open...", nil, shortcut("Ctrl+O"))
    file.addSeparator()
    file.addItem("E&xit")
    let edit = menu.addItem("&Edit")
    edit.addItem("Copy", nil, shortcut("Ctrl+C"))
    menu.addItem("&View")
    menu.addItem("&Help")
    newLabel(f, "Client area", 16, 50)
  of "TabControl":
    let tc = newTabControl(f, @["General", "Network", "Advanced"], 16, 16, 380, 150)
    tc.tabIndex = 1
  of "PageControl":
    let pc = newPageControl(f, 16, 16, 380, 170)
    let g = newTabSheet(pc, "&General")
    newCheckBox(g, "Start with the system", checked = true, left = 12, top = 12)
    newCheckBox(g, "Check for updates", left = 12, top = 40)
    let n = newTabSheet(pc, "&Network")
    newLabel(n, "Proxy:", 12, 14)
    newEdit(n, "localhost:8080", 70, 10, 200)
    newTabSheet(pc, "&Advanced")
    pc.activePage = g
  of "Edit":
    newEdit(f, "Plain text", 16, 16, 300)
    let p = newEdit(f, "", 16, 52, 300)
    p.placeholder = "Placeholder text"
    let pw = newEdit(f, "secret", 16, 88, 300)
    pw.password = true
  of "Memo":
    let m = newMemo(f, "", 16, 16, 380, 180)
    m.wordWrap = true
    m.text = "nimvcl is a Delphi VCL-style UI library for Nim.\n\n" &
             "A Memo edits several lines of text with undo, word wrap and " &
             "scroll bars.\nPress Enter for a new line."
  of "SpinEdit":
    let s = newSpinEdit(f, 42, 16, 16, 140)
    s.minValue = 0
    s.maxValue = 100
    let d = newSpinEdit(f, 7, 16, 60, 140)
    d.enabled = false
  of "ComboBox":
    let a = newComboBox(f, csDropDown, 16, 16, 220)
    a.items = ["Red", "Green", "Blue", "Yellow"]
    a.text = "Green"
    let b = newComboBox(f, csDropDownList, 16, 60, 220)
    b.items = ["Small", "Medium", "Large"]
    b.itemIndex = 1
  of "ListBox":
    let lb = newListBox(f, 16, 16, 200, 180)
    lb.items = ["Apples", "Apricots", "Bananas", "Cherries", "Grapes", "Lemons",
                "Oranges", "Pears", "Plums"]
    lb.itemIndex = 2
  of "TrackBar":
    let a = newTrackBar(f, 16, 16, 320, 32)
    a.max = 100
    a.frequency = 10
    a.position = 40
    let b = newTrackBar(f, 16, 64, 320, 32)
    b.max = 100
    b.position = 75
  of "RangeSlider":
    let a = newRangeSlider(f, 16, 16, 320, 32)
    a.min = 0
    a.max = 100
    a.setRange(20, 75)
  of "ProgressBar":
    let a = newProgressBar(f, 16, 24, 320, 18)
    a.max = 100
    a.position = 65
    let b = newProgressBar(f, 16, 64, 320, 18)
    b.max = 100
    b.position = 25
  of "ScrollBar":
    let h = newScrollBar(f, sbHorizontal, 16, 24, 300, 14)
    h.setRange(0, 1000, 200)
    h.position = 250
    let v = newScrollBar(f, sbVertical, 330, 8, 14, 100)
    v.setRange(0, 100, 30)
    v.position = 20
  of "TreeView":
    let tree = newTreeView(f, 16, 16, 260, 190)
    let root = tree.items.addChild(nil, "Project")
    let src = root.addChild("src")
    src.addChild("main.nim")
    src.addChild("util.nim")
    let docs = root.addChild("docs")
    docs.addChild("readme.md")
    root.addChild("nimvcl.nimble")
    root.expand()
    src.expand()
  of "ShellTreeView":
    let folders = newShellTreeView(f, "src", 16, 16, 260, 190)
    folders.path = "src/nimvcl/core"
  of "ShellListView":
    newShellListView(f, "src/nimvcl", 16, 16, 390, 190)
  of "ListView":
    let lv = newListView(f, 16, 16, 390, 190)
    lv.viewStyle = vsReport
    lv.columns.add("Name", 170)
    lv.columns.add("Size", 90)
    lv.columns.add("Type", 100)
    lv.items.add("readme.md", "2 KB", "Markdown")
    lv.items.add("main.nim", "14 KB", "Nim source")
    lv.items.add("nimvcl.nimble", "1 KB", "Package")
    lv.items.add("logo.png", "38 KB", "Image")
    lv.items.add("build.sh", "1 KB", "Script")
    lv.itemIndex = 1
  of "DrawGrid":
    let g = newDrawGrid(f, 16, 16, 390, 190)
    g.colCount = 5
    g.rowCount = 9
    g.fixedCols = 1
    g.fixedRows = 1
    g.onDrawCell = proc(sender: Control, c: Canvas, col, row: int,
                        rect: RectF, state: GridDrawStates) =
      let text =
        if row == 0 and col > 0: "Col " & $col
        elif col == 0 and row > 0: $row
        elif col > 0 and row > 0: $(col * row)
        else: ""
      g.drawCellText(c, rect, text, state)
  of "StringGrid":
    let g = newStringGrid(f, 16, 16, 390, 190)
    g.colCount = 3
    g.rowCount = 6
    g.fixedRows = 1
    g.colWidths[0] = 160
    let head = ["Item", "Qty", "Price"]
    let rows = [["Pen", "12", "1.20"], ["Notebook", "4", "3.50"],
                ["Stapler", "1", "8.90"], ["Paper (500)", "2", "4.75"],
                ["Marker", "6", "2.10"]]
    for c in 0 .. 2: g.cells[c, 0] = head[c]
    for r in 0 .. 4:
      for c in 0 .. 2: g.cells[c, r + 1] = rows[r][c]
  of "CodeEdit":
    let ed = newCodeEdit(f, "", 16, 16, 390, 190)
    ed.language = "nim"
    ed.text = SampleCode
  of "RichView":
    let v = newRichView(f, 16, 16, 390, 190)
    v.document = RichDocument(blocks: @[
      RichBlock(kind: rbHeading, level: 1, runs: @[RichRun(text: "Release notes")]),
      RichBlock(kind: rbParagraph, runs: @[
        RichRun(text: "Use "),
        RichRun(text: "nimvcl", styles: {rsCode}),
        RichRun(text: " with "),
        RichRun(text: "bold", styles: {rsBold}),
        RichRun(text: ", "),
        RichRun(text: "italic", styles: {rsItalic}),
        RichRun(text: " and "),
        RichRun(text: "links", styles: {rsLink}, href: "https://github.com/Vyrnexis/nimvcl"),
        RichRun(text: ".")]),
      RichBlock(kind: rbListItem, runs: @[RichRun(text: "Word-wrapped layout")]),
      RichBlock(kind: rbListItem, runs: @[RichRun(text: "Automatic scroll bar")]),
      RichBlock(kind: rbCodeBlock, code: "import nimvcl\nApplication.run(newForm())")])
  of "ColorPicker":
    let p = newColorPicker(f, hex"#3b82f6", 10, 8, 400, 204)
    p.showAlpha = true
    p.showComparison = true
  of "ColorSwatchGrid":
    let g = newColorSwatchGrid(f, 16, 16, 388, 88)
    g.columns = 8
  of "DiffView":
    let d = newDiffView(f, 12, 12, 396, 196)
    d.setTexts(
      "let port = 8080\nlet host = \"localhost\"\necho host, \":\", port\n",
      "let port = 9090\nlet host = \"127.0.0.1\"\nlet tls = true\necho host, \":\", port\n",
      leftCaption = "Before", rightCaption = "After")
  of "FindBar":
    let b = newFindBar(f, 16, 16)
    b.setFindText("Button")
    b.replaceMode = true
    b.setStatus("2 of 5")
  of "DockSite":
    let site = newDockSite(f, 12, 12, 396, 196)
    let p1 = newDockPanel(site, "explorer", "Explorer")
    newLabel(p1, "Project files", 12, 12)
    let p2 = newDockPanel(site, "output", "Output")
    newLabel(p2, "Build succeeded.", 12, 12)
    site.dock(p1)
    site.dock(p2, p1, dsCenter)
  of "LinkLabel":
    newLabel(f, "Inline links:", 16, 14)
    newLinkLabel(f, "Read the <a href=\"docs\">documentation</a> or the " &
                    "<a href=\"log\">changelog</a>.", 16, 42)
    let w = newLinkLabel(f, "A longer text wraps inside the label, and its <a>links</a> " &
                            "stay clickable.", 16, 70, 300, 44)
    w.wordWrap = true
  of "CheckListBox":
    let c = newCheckListBox(f, 16, 16, 220, 188)
    c.items = @["Documentation", "Examples", "Tests", "Benchmarks", "Translations"]
    c.setChecked(0, true)
    c.setChecked(2, true)
    c.itemIndex = 1
  of "RadioGroup":
    let a = newRadioGroup(f, "Priority", 16, 10, 180, 100)
    a.items = @["Low", "Normal", "High"]
    a.itemIndex = 1
    let b = newRadioGroup(f, "Columns: 2", 212, 10, 192, 100)
    b.columns = 2
    b.items = @["North", "East", "South", "West"]
    b.itemIndex = 0
  of "CheckGroup":
    let a = newCheckGroup(f, "Export", 16, 10, 180, 100)
    a.items = @["Headers", "Comments", "History"]
    a.setChecked(0, true)
    let b = newCheckGroup(f, "Columns: 2", 212, 10, 192, 100)
    b.columns = 2
    b.items = @["Mon", "Tue", "Wed", "Thu"]
    b.setChecked(1, true)
    b.setChecked(3, true)
  of "FileNameEdit":
    newFileNameEdit(f, "reports/summary.pdf", 16, 16, 340)
    let e = newFileNameEdit(f, "", 16, 56, 340)
    e.placeholder = "Choose a file"
  of "DirectoryEdit":
    newDirectoryEdit(f, "projects/nimvcl", 16, 16, 340)
    let e = newDirectoryEdit(f, "", 16, 56, 340)
    e.placeholder = "Choose an output folder"
  of "FloatSpinEdit":
    newLabel(f, "Scale:", 16, 20)
    let a = newFloatSpinEdit(f, 1.25, 100, 16, 140)
    a.increment = 0.25
    newLabel(f, "Opacity:", 16, 60)
    let b = newFloatSpinEdit(f, 0.8, 100, 56, 140)
    b.decimals = 1
    b.enabled = false
  of "CalendarView":
    newCalendarView(f, 2026, 5, 14, 16, 5, 240, 210)
  of "DateEdit":
    newLabel(f, "Start:", 16, 20)
    newDateEdit(f, "2026-05-14", 80, 16, 170)
    newLabel(f, "End:", 16, 60)
    let e = newDateEdit(f, "2026-05-28", 80, 56, 170)
    e.dateFormat = "dd/MM/yyyy"
  of "TimeEdit":
    newLabel(f, "Opens:", 16, 20)
    newTimeEdit(f, "09:30", 80, 16, 130)
    newLabel(f, "Closes:", 16, 60)
    let e = newTimeEdit(f, "17:45:30", 80, 56, 130)
    e.showSeconds = true
  of "SearchEdit":
    let a = newSearchEdit(f, "Search", 16, 16, 280)
    a.text = "calendar"
    newSearchEdit(f, "Search components", 16, 56, 280)
  of "ShortcutEdit":
    newLabel(f, "Save:", 16, 20)
    newShortcutEdit(f, shortcut("Ctrl+S"), 80, 16, 200)
    newLabel(f, "Search:", 16, 60)
    let e = newShortcutEdit(f, noShortcut, 80, 56, 200)
    e.placeholder = "Press a shortcut"
  of "MaskEdit":
    newLabel(f, "Phone:", 16, 20)
    let a = newMaskEdit(f, "(000) 000-0000;1;_", 80, 16, 180)
    a.text = "(555) 010-4477"
    newLabel(f, "Date:", 16, 60)
    newMaskEdit(f, "0000-00-00;1;_", 80, 56, 180)
  of "ValueListEditor":
    let v = newValueListEditor(f, 16, 16, 330, 188)
    v.strings = @["Host=localhost", "Port=8080", "TLS=true", "Mode=fast", "Timeout=30"]
    v.itemEditors["TLS"] = gekCheckBox
    v.itemEditors["Mode"] = gekList
    v.itemPickLists["Mode"] = @["fast", "safe", "debug"]
  of "CollapsiblePanel":
    let a = newCollapsiblePanel(f, "Connection", true, 16, 12, 320, 140)
    newLabel(a, "Host:", 12, 44)
    newEdit(a, "localhost", 80, 40, 220)
    newCheckBox(a, "Use TLS", checked = true, left = 80, top = 80)
    newCollapsiblePanel(f, "Advanced (closed)", false, 16, 164, 320, 140)
  of "Accordion":
    let a = newAccordion(f, 16, 12, 320, 196)
    let general = a.addSection("General", expanded = true)
    newCheckBox(general, "Start with the system", checked = true, left = 12, top = 40)
    newCheckBox(general, "Check for updates", left = 12, top = 68)
    a.addSection("Network")
    a.addSection("Appearance")
  of "BusyIndicator":
    newBusyIndicator(f, "Loading...", true, 16, 16, 180, 32)
    newBusyIndicator(f, "Idle", false, 16, 64, 180, 32)
    newBusyIndicator(f, "", true, 220, 16, 32, 32)
  of "Toast":
    newToast(f, "Sync started", tkInfo, 16, 4, 320, 34)
    newToast(f, "Project saved", tkSuccess, 16, 43, 320, 34)
    newToast(f, "Could not connect", tkError, 16, 82, 320, 34)
  of "Shape":
    var x = 16'f32
    for kind in ShapeKind:
      let sh = newShape(f, kind, x, 24, (if kind == skCircle: 72 else: 92), 72)
      sh.fillColor = rgb(59, 130, 246)
      sh.strokeColor = rgb(29, 78, 216)
      sh.strokeWidth = 2
      sh.cornerRadius = 14
      x += 104
  of "SimpleChart":
    let c = newSimpleChart(f, "Builds per day", ckBar, 16, 12, 388, 196)
    for (day, n) in {"Mon": 12, "Tue": 18, "Wed": 9, "Thu": 22, "Fri": 15}:
      c.addPoint(day, float32(n))
  of "ObjectInspector":
    let sample = newButton(f, "Save", -200, -200, 90, 30)
    sample.name = "SaveButton"
    let ins = newObjectInspector(f, 12, 12, 396, 196)
    ins.inspect(sample)
  else:
    result = false

proc takeShots(outDir: string, classes: seq[ClassInfo],
               problems: var seq[string]): seq[string] =
  ## Renders the light and dark screenshot of every class that has a preview;
  ## returns the names that got one.
  createDir(outDir / "img")
  for ci in classes:
    if ci.abstract: continue
    let large = isLarge(ci.name)
    let f = newForm(nil, 420, if large: 220 else: 120)
    f.caption = ci.name
    var ok = false
    try: ok = buildPreview(ci.name, f)
    except CatchableError as e:
      problems.add "preview of " & ci.name & " failed: " & e.msg
    if not ok:
      f.close()
      continue
    var both = true
    for (suffix, theme) in [("light", themeLight()), ("dark", themeDark())]:
      Application.theme = theme
      f.show()
      f.syncMetrics()
      discard f.paintIfDirty()
      if not f.screenshot(outDir / "img" / (ci.name & "-" & suffix & ".png")):
        problems.add "screenshot of " & ci.name & " failed: " & sdlError()
        both = false
    if both: result.add ci.name
    f.close()
  Application.theme = themeLight()

# -------------------------------------------------------------- examples

type Example = tuple[w, h: int, body: string]

proc extraImport(name: string): string =
  if name in OutsideUmbrella: "import " & moduleOf(name) & "\n" else: ""

proc programOf(name: string, ex: Example): string =
  "import nimvcl\n" & extraImport(name) & "\n" &
  "let form = newForm(nil, " & $ex.w & ", " & $ex.h & ")\n" &
  "form.caption = \"" & name & "\"\n\n" &
  ex.body.strip(leading = false, trailing = true).strip(chars = {'\n'}) & "\n\n" &
  "Application.run(form)\n"

proc exampleTable(): Table[string, Example] =
  result = initTable[string, Example]()
  result["Form"] = (420, 220, """
form.position = poScreenCenter
form.onCloseQuery = proc(sender: Form, canClose: var bool) =
  echo "closing?"
  canClose = true
form.onClose = proc(sender: Form, action: var CloseAction) =
  echo "closed"

let bye = newButton(form, "Close", 16, 16, 90, 30)
bye.onClick = proc(sender: Control) = form.close()""")
  result["Label"] = (360, 140, """
let nameLbl = newLabel(form, "&Name:", 16, 20)
let nameEdit = newEdit(form, "", 80, 16, 200)
nameLbl.focusControl = nameEdit          # Alt+N focuses the edit

let note = newLabel(form, "Long text that wraps inside the label.", 16, 60, 200, 60)
note.wordWrap = true
note.muted = true                        # follows theme switches""")
  result["Button"] = (360, 120, """
let ok = newButton(form, "&OK", 16, 16, 90, 30)
ok.isDefault = true                      # Enter anywhere clicks it
ok.onClick = proc(sender: Control) =
  showMessage("Saved")

let closeBtn = newButton(form, "Close", 116, 16, 90, 30)
closeBtn.modalResult = mrCancel          # closes a modal form
closeBtn.isCancel = true                 # Esc clicks it""")
  result["CheckBox"] = (360, 120, """
let wrap = newCheckBox(form, "&Word wrap", checked = true, left = 16, top = 16)
wrap.onChange = proc(sender: Control) =
  echo "wrap is ", CheckBox(sender).checked

let tri = newCheckBox(form, "Three states", left = 16, top = 48)
tri.allowGrayed = true
tri.state = cbGrayed""")
  result["RadioButton"] = (360, 160, """
let box = newGroupBox(form, "Size", 16, 16, 180, 110)
let small = newRadioButton(box, "Small", checked = true, left = 12, top = 28)
let medium = newRadioButton(box, "Medium", left = 12, top = 54)
let large = newRadioButton(box, "Large", left = 12, top = 80)

proc picked(sender: Control) =
  if RadioButton(sender).checked: echo RadioButton(sender).caption
for r in [small, medium, large]:
  r.onChange = picked""")
  result["ToggleSwitch"] = (360, 120, """
let dark = newToggleSwitch(form, "&Dark mode", checked = false, left = 16, top = 16)
dark.onChange = proc(sender: Control) =
  echo "dark mode: ", ToggleSwitch(sender).checked

let compact = newToggleSwitch(form, checked = true, left = 16, top = 52)""")
  result["SegmentedControl"] = (360, 100, """
let view = newSegmentedControl(form, @["Day", "Week", "Month"], itemIndex = 1,
                               left = 16, top = 16, width = 240)
view.onChange = proc(sender: Control) =
  let s = SegmentedControl(sender)
  echo "selected: ", s.items[s.itemIndex]""")
  result["Panel"] = (420, 200, """
let card = newPanel(form, "", 16, 16, 260, 140)
card.borderStyle = pbSingle              # rounded card
card.padding = spacing(8)

let title = newLabel(card, "Account")
title.align = alTop
let user = newEdit(card)
user.align = alTop""")
  result["GroupBox"] = (420, 200, """
let group = newGroupBox(form, "Options", 16, 16, 200, 130)
newCheckBox(group, "Enabled", checked = true, left = 12, top = 28)
newCheckBox(group, "Visible", left = 12, top = 56)
newCheckBox(group, "Sorted", left = 12, top = 84)""")
  result["Frame"] = (360, 180, """
# A Frame is a Panel; here it is created in code. Use the `frame` macro to
# declare a reusable one with typed fields.
let address = newFrame(form, 16, 16, 260, 140)
let street = newEdit(address, "", 12, 12, 230)
street.placeholder = "Street"
let city = newEdit(address, "", 12, 48, 230)
city.placeholder = "City"
newButton(address, "Apply", 12, 90, 90, 28)""")
  result["Bevel"] = (360, 150, """
newLabel(form, "Settings", 16, 12)

let line = newBevel(form, bsTopLine, 16, 40, 300, 1)   # horizontal rule
line.anchors = {akLeft, akTop, akRight}

newBevel(form, bsFrame, 16, 56, 300, 60)               # outline only""")
  result["PaintBox"] = (360, 160, """
let box = newPaintBox(form, 16, 16, 240, 120)
var level = 0.6'f32

box.onPaint = proc(sender: Control, c: Canvas) =
  let r = sender.clientRect
  c.fillRoundRect(r, 6, rgb(30, 41, 59))
  c.fillRoundRect(rectF(0, 0, r.w * level, r.h), 6, rgb(34, 197, 94))
  c.textRect($int(level * 100) & "%", font(size = 16), r, clWhite,
             taCenter, vaCenter)

box.onClick = proc(sender: Control) =
  level = if level > 0.9: 0.1 else: level + 0.1
  sender.invalidate()                    # ask for a repaint""")
  result["ImageControl"] = (360, 180, """
# draw your own pixels, or use loadImage("logo.png")
let gradient = newImage(64, 64)
for y in 0 ..< 64:
  for x in 0 ..< 64:
    gradient.setPixel(x, y, rgb(x * 4, y * 4, 128))

let pic = newImageControl(form, gradient, 16, 16, 160, 120)
pic.proportional = true                  # keep the aspect ratio
pic.center = true""")
  result["ScrollBox"] = (360, 240, """
let box = newScrollBox(form, 16, 16, 300, 200)
for i in 0 ..< 20:
  newCheckBox(box, "Option " & $i, left = 8, top = float32(8 + i * 28))
box.vScrollMode = sbmAuto                # bars only when needed""")
  result["Splitter"] = (420, 200, """
let left = newPanel(form, "Left")
left.align = alLeft
left.width = 180

let split = newSplitter(form, alLeft)    # right after the control it resizes
split.minSize = 80

let right = newPanel(form, "Right")
right.align = alClient""")
  result["FlowPanel"] = (360, 220, """
let flow = newFlowPanel(form, 16, 16, 320, 160)
flow.hGap = 8
flow.vGap = 8
flow.padding = spacing(8)
for i in 1 .. 10:
  newButton(flow, "Item " & $i, 0, 0, 80, 28)     # wraps at the panel width""")
  result["GridPanel"] = (420, 180, """
let grid = newGridPanel(form, 16, 16, 360, 100)
grid.columns = @[gsAbsolute(90), gsPercent(100)]   # fixed, then the rest
grid.rows = @[gsAuto(), gsAuto()]                  # as tall as the content
grid.padding = spacing(8)

newLabel(grid, "Name:")                  # cell 0,0
newEdit(grid)                            # cell 0,1
newLabel(grid, "City:")                  # cell 1,0
newEdit(grid)                            # cell 1,1""")
  result["StatusBar"] = (420, 160, """
let status = newStatusBar(form)          # alBottom by default
let msg = status.addPanel("Ready", 220)
let pos = status.addPanel("Ln 1, Col 1", 120, taRight)
status.sizeGrip = true

msg.text = "Saved"                       # panels repaint themselves
pos.text = "Ln 4, Col 12"
""")
  result["StatusPanel"] = (420, 160, """
let status = newStatusBar(form)
let msg = status.addPanel("Ready", 220)  # addPanel returns the StatusPanel
let pos = status.addPanel("Ln 1, Col 1", 120, taRight)

msg.text = "Saved"
pos.text = "Ln 4, Col 12"
pos.alignment = taCenter""")
  result["ToolBar"] = (420, 160, """
let bar = newToolBar(form)

let open = newToolButton(bar, "Open")
open.hint = "Open a file"
open.onClick = proc(sender: Control) = echo "open"

newToolButton(bar, kind = tbsSeparator)          # a gap
let bold = newToolButton(bar, "Bold", tbsCheck)  # toggles `down`
bold.onClick = proc(sender: Control) =
  echo "bold is ", ToolButton(sender).down""")
  result["ToolButton"] = (420, 160, """
let bar = newToolBar(form)

let save = newToolButton(bar, "Save")
save.hint = "Save the document"
save.onClick = proc(sender: Control) = echo "saved"

let bold = newToolButton(bar, "Bold", tbsCheck)  # a check button
bold.down = true
bold.onClick = proc(sender: Control) =
  echo "bold is ", ToolButton(sender).down""")
  result["TabControl"] = (420, 220, """
let tabs = newTabControl(form, @["One", "Two", "Three"], 16, 16, 380, 150)
tabs.onChange = proc(sender: Control) =
  echo "tab ", TabControl(sender).tabIndex
tabs.tabIndex = 1""")
  result["PageControl"] = (420, 240, """
let pages = newPageControl(form, 16, 16, 380, 180)
let general = newTabSheet(pages, "&General")
let advanced = newTabSheet(pages, "&Advanced")

newCheckBox(general, "Start with the system", left = 12, top = 12)
newCheckBox(advanced, "Verbose logging", left = 12, top = 12)

pages.onChange = proc(sender: Control) =
  echo "page ", PageControl(sender).activePageIndex
pages.activePage = advanced""")
  result["TabSheet"] = (420, 240, """
let pages = newPageControl(form, 16, 16, 380, 180)
let sheet = newTabSheet(pages, "&Settings")       # the page and its tab
sheet.tabVisible = true

newLabel(sheet, "Anything a container can hold:", 12, 12)
newButton(sheet, "Apply", 12, 40, 90, 28)""")
  result["Edit"] = (360, 130, """
let name = newEdit(form, "", 16, 16, 240)
name.placeholder = "Your name"
name.maxLength = 40
name.onChange = proc(sender: Control) =
  echo "now: ", Edit(sender).text

let pass = newEdit(form, "", 16, 56, 240)
pass.password = true                     # shows dots""")
  result["Memo"] = (420, 240, """
let memo = newMemo(form, "", 16, 16, 380, 180)
memo.wordWrap = true
memo.text = "First line\nSecond line"
memo.onChange = proc(sender: Control) =
  echo Memo(sender).lines.len, " lines"

echo memo.text                           # lines joined with "\n"
""")
  result["SpinEdit"] = (360, 100, """
let qty = newSpinEdit(form, 1, 16, 16, 100)      # initial value 1
qty.minValue = 1
qty.maxValue = 99
qty.increment = 1
qty.onChange = proc(sender: Control) =
  echo "quantity: ", SpinEdit(sender).value""")
  result["ComboBox"] = (360, 150, """
let combo = newComboBox(form, csDropDownList, 16, 16, 200)
combo.items = ["Red", "Green", "Blue"]
combo.itemIndex = 0
combo.onChange = proc(sender: Control) =
  let c = ComboBox(sender)
  echo "picked ", c.text, " (", c.itemIndex, ")"

let free = newComboBox(form, csDropDown, 16, 56, 200)   # editable
free.add "apple"
free.add "banana"
""")
  result["ListBox"] = (360, 220, """
let list = newListBox(form, 16, 16, 200, 160)
list.items = ["Apples", "Pears", "Plums"]
list.add "Cherries"
list.itemIndex = 0
list.onChange = proc(sender: Control) =
  let lb = ListBox(sender)
  if lb.itemIndex >= 0: echo "selected: ", lb[lb.itemIndex]""")
  result["TrackBar"] = (360, 100, """
let volume = newTrackBar(form, 16, 16, 220, 32)
volume.min = 0
volume.max = 100
volume.frequency = 10                    # tick mark every 10
volume.position = 40
volume.onChange = proc(sender: Control) =
  echo "volume ", TrackBar(sender).position""")
  result["RangeSlider"] = (360, 100, """
let price = newRangeSlider(form, 16, 16, 240, 32)
price.min = 0
price.max = 100
price.setRange(20, 80)
price.onChange = proc(sender: Control) =
  let rs = RangeSlider(sender)
  echo rs.lowValue, "..", rs.highValue""")
  result["ProgressBar"] = (360, 120, """
let bar = newProgressBar(form, 16, 16, 260, 18)
bar.max = 100
bar.step = 10

let timer = newTimer(form, 300)
timer.onTimer = proc(sender: Timer) =
  bar.stepIt()                           # position += step
  if bar.position >= bar.max: timer.enabled = false
timer.enabled = true

let busy = newProgressBar(form, 16, 48, 260, 18)
busy.style = pbsMarquee                  # indeterminate""")
  result["ScrollBar"] = (360, 240, """
let bar = newScrollBar(form, sbVertical, 300, 16, 12, 200)
bar.setRange(0, 1000, pageSize = 100)    # position goes 0 .. 900
bar.smallChange = 10
bar.largeChange = 100
bar.onChange = proc(sender: Control) =
  echo "top is ", ScrollBar(sender).position""")
  result["TreeView"] = (420, 260, """
let tree = newTreeView(form, 16, 16, 240, 220)
let root = tree.items.addChild(nil, "Projects")  # nil parent = top level
let app = root.addChild("app")
app.addChild("main.nim")
app.addChild("util.nim")
root.addChild("docs")
root.expand()

tree.onChange = proc(sender: Control, node: TreeNode) =
  echo "selected ", node.text""")
  result["ShellTreeView"] = (420, 260, """
let folders = newShellTreeView(form, "", 16, 16, 240, 220)   # "" = the whole computer
folders.path = "~"                    # the home folder

folders.onChange = proc(sender: Control, node: TreeNode) =
  echo "selected ", folders.path""")
  result["ShellListView"] = (480, 260, """
let files = newShellListView(form, "~", 16, 16, 420, 200)
files.filter = "*.txt;*.md"
files.onOpenFile = proc(sender: Control, path: string) =
  Application.openFile(path)""")
  result["ListView"] = (480, 260, """
let lv = newListView(form, 16, 16, 420, 200)
lv.viewStyle = vsReport
lv.columns.add("Name", 180)
lv.columns.add("Size", 80)
lv.items.add("readme.md", "2 KB")        # caption, then sub-items
lv.items.add("main.nim", "14 KB")

lv.onSelectItem = proc(sender: Control, item: ListItem, selected: bool) =
  if selected: echo item.caption, " / ", item.subItems[0]""")
  result["ListColumn"] = (480, 260, """
let lv = newListView(form, 16, 16, 420, 200)
lv.viewStyle = vsReport

let name = lv.columns.add("Name", 180)   # add returns the ListColumn
name.minWidth = 80
let size = lv.columns.add("Size", 80)
size.alignment = taRight
lv.items.add("readme.md", "2 KB")""")
  result["TreeColumn"] = (480, 260, """
let tree = newTreeView(form, 16, 16, 420, 200)
let name = tree.columns.add("Name", 260)   # add returns the TreeColumn
name.minWidth = 80
tree.columns.add("Size", 80, taRight)
let src = tree.items.addChild(nil, "src")
src.addChild("main.nim").subItems = @["14 KB"]
src.expand()""")
  result["DrawGrid"] = (480, 220, """
let big = newDrawGrid(form, 16, 16, 420, 160)
big.colCount = 50
big.rowCount = 1_000_000
big.fixedRows = 1
big.onDrawCell = proc(sender: Control, c: Canvas, col, row: int,
                      rect: RectF, state: GridDrawStates) =
  big.drawCellText(c, rect, $col & "," & $row, state)""")
  result["StringGrid"] = (480, 240, """
let grid = newStringGrid(form, 16, 16, 420, 200)
grid.colCount = 3
grid.rowCount = 4
grid.fixedRows = 1                       # header row
grid.cells[0, 0] = "Item"
grid.cells[1, 0] = "Qty"
grid.cells[2, 0] = "Price"
grid.cells[0, 1] = "Pen"
grid.cells[1, 1] = "12"
grid.options = {goColSizing, goEditing, goTabs}   # resize columns, edit in place
grid.colWidths[0] = 160
grid.onSelectionChanged = proc(sender: Control) =
  echo "cell ", grid.col, ",", grid.row, " = ", grid.cells[grid.col, grid.row]""")
  result["CodeEdit"] = (560, 360, """
let ed = newCodeEdit(form, "", 8, 8, 540, 340)
ed.align = alClient
ed.language = "nim"                      # or ed.highlighter = newNimHighlighter()
ed.text = "proc hello() =\n  echo \"hi\"\n"
ed.tabWidth = 2
ed.onCaretMove = proc(sender: Control, line, col: int) =
  echo "Ln ", line + 1, ", Col ", col + 1
ed.onModifiedChanged = proc(sender: Control) =
  echo "modified: ", CodeEdit(sender).modified

ed.addMarker(0, mkBreakpoint)            # an icon in the gutter
discard ed.find("echo")                  # selects the first match""")
  result["RichView"] = (480, 340, """
let view = newRichView(form, left = 16, top = 16, width = 440, height = 300)
view.document = RichDocument(blocks: @[
  RichBlock(kind: rbHeading, level: 1, runs: @[
    RichRun(text: "Release notes")]),
  RichBlock(kind: rbParagraph, runs: @[
    RichRun(text: "Use "),
    RichRun(text: "nimvcl", styles: {rsCode}),
    RichRun(text: " with "),
    RichRun(text: "bold", styles: {rsBold}),
    RichRun(text: " and "),
    RichRun(text: "clickable links", styles: {rsLink},
            href: "https://github.com/Vyrnexis/nimvcl"),
    RichRun(text: ".")]),
  RichBlock(kind: rbListItem, runs: @[
    RichRun(text: "Word-wrapped layout with automatic vertical scrollbar.")]),
  RichBlock(kind: rbCodeBlock, code: "import nimvcl\nApplication.run(newForm())")])
view.onLinkClick = proc(sender: Control, href: string) =
  echo "clicked link: ", href""")
  result["Timer"] = (360, 100, """
let clock = newLabel(form, "", 16, 16, 200)
let tick = newTimer(form, 1000)                  # owner, interval in ms
tick.onTimer = proc(sender: Timer) =
  clock.caption = "tick"
tick.enabled = true                              # a new timer is off""")
  result["ImageList"] = (420, 260, """
let icons = newImageList(16, 16)         # logical size of every icon
let dot = newImage(16, 16)
for y in 0 ..< 16:
  for x in 0 ..< 16:
    dot.setPixel(x, y, rgb(40 + x * 12, 110, 220 - y * 8))
let folder = icons.add(dot)              # returns index 0
let file = icons.add(dot)

let tree = newTreeView(form, 16, 16, 220, 200)
tree.images = icons
let root = tree.items.addChild(nil, "Project")
root.imageIndex = folder
root.addChild("main.nim").imageIndex = file""")
  result["MainMenu"] = (420, 200, """
let menu = newMainMenu(form)                     # becomes form.menu
let file = menu.addItem("&File")
file.addItem("&Open...", proc(s: MenuItem) = echo "open", shortcut("Ctrl+O"))
file.addSeparator()
file.addItem("E&xit", proc(s: MenuItem) = form.close(), shortcut("Alt+F4"))""")
  result["PopupMenu"] = (420, 200, """
let ctx = newPopupMenu(form)                     # right click menu
ctx.addItem("Copy", proc(s: MenuItem) = echo "copy")
ctx.addItem("Paste")

let area = newPanel(form, "Right-click me", 16, 16, 240, 120)
attachPopupMenu(area, ctx)                       # right click, Shift+F10, Menu key""")
  result["MenuItem"] = (420, 200, """
let menu = newMainMenu(form)
let view = menu.addItem("&View")
let status = view.addItem("&Status bar")         # addItem returns the MenuItem
status.checked = true
status.autoCheck = true                          # toggles itself when clicked
status.onClick = proc(s: MenuItem) = echo "status bar: ", s.checked
view.addSeparator()
view.addItem("&Zoom in", proc(s: MenuItem) = echo "zoom", shortcut("Ctrl++"))""")
  result["ActionList"] = (360, 140, """
let acts = newActionList(form)           # owned by the form: shortcuts work
let save = newAction(acts, "&Save", shortcut = shortcut("Ctrl+S"))
save.onExecute = proc(a: Action) = echo "saving"

let btn = newButton(form, "", 16, 16, 90, 30)
btn.action = save                        # takes the caption and the hint""")
  result["Action"] = (360, 160, """
let acts = newActionList(form)
let save = newAction(acts, "&Save", shortcut = shortcut("Ctrl+S"))
save.hint = "Save the document"
save.onExecute = proc(a: Action) = echo "saving"

let menu = newMainMenu(form)
let file = menu.addItem("&File")
file.addItem("Save").action = save       # menu item

let btn = newButton(form, "", 16, 16, 90, 30)
btn.action = save                        # button: takes caption and hint""")
  result["Component"] = (360, 120, """
# Every control and every non-visual component is a Component: it has a name
# and an owner, and the owner frees it.
let b = newButton(form, "Hello", 16, 16, 100, 30)
b.name = "helloButton"
echo b.name, " is owned by ", b.owner.name""")
  result["Control"] = (360, 140, """
# Control is abstract: these properties and events work on every control.
let b = newButton(form, "Hover me", 16, 16, 120, 32)
b.hint = "A tooltip"
b.anchors = {akLeft, akTop}
b.visible = true
b.enabled = true
b.onMouseEnter = proc(sender: Control) = echo "enter"
b.onMouseLeave = proc(sender: Control) = echo "leave"
""")
  result["Container"] = (360, 160, """
# Container is abstract: panels, group boxes and forms are containers.
let panel = newPanel(form, "", 16, 16, 280, 100)
panel.padding = spacing(8)
let top = newLabel(panel, "Aligned to the top")
top.align = alTop
let rest = newButton(panel, "Fills the rest")
rest.align = alClient""")
  result["ScrollingControl"] = (360, 200, """
# ScrollingControl is abstract: list boxes, trees, grids and editors share
# its scroll bar properties.
let list = newListBox(form, 16, 16, 200, 120)
list.items = ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight"]
list.vScrollMode = sbmAuto
list.wheelLines = 3
list.onScroll = proc(sender: Control) = echo "scrolled"
""")
  result["TextView"] = (420, 200, """
# TextView is abstract: RichView and DiffView share selecting and copying.
let view = newRichView(form, 16, 16, 380, 160)
view.markdown = "Select **this** and copy it."
let text: TextView = view
text.selectAll()""")
  result["TabBase"] = (420, 220, """
# TabBase is abstract: PageControl and TabControl share the tab strip options.
let pages = newPageControl(form, 16, 16, 380, 160)
newTabSheet(pages, "One")
newTabSheet(pages, "Two")
pages.tabPosition = tpBottom
pages.closeButtons = true
pages.onChange = proc(sender: Control) = echo "tab changed"
""")
  result["ColorPicker"] = (420, 280, """
let picker = newColorPicker(form, hex"#3b82f6", 16, 16, 388, 240)
picker.showAlpha = true
picker.onChange = proc(sender: Control) =
  echo "selected: ", picker.selectedColor
""")
  result["ColorSwatchGrid"] = (420, 140, """
let swatches = newColorSwatchGrid(form, 16, 16, 388, 96)
swatches.onPick = proc(sender: Control, color: Color) =
  echo "swatch: ", color
""")
  result["DiffView"] = (560, 280, """
let diff = newDiffView(form, 16, 16, 528, 248)
diff.align = alClient
diff.setTexts("let x = 1\necho x\n", "let x = 2\nlet y = 3\necho x + y\n",
              leftCaption = "Old", rightCaption = "New")
""")
  result["FindBar"] = (500, 260, """
let ed = newCodeEdit(form, "alpha\nbeta\nalpha\n", 16, 76, 468, 168)
ed.language = "nim"
let bar = newFindBar(form, 16, 12)
bar.editor = ed
bar.setFindText("alpha")
""")
  result["DockSite"] = (500, 280, """
let site = newDockSite(form, 0, 0, 500, 280)
site.align = alClient
let files = newDockPanel(site, "files", "Files")
newLabel(files, "Project tree", 12, 12)
let log = newDockPanel(site, "log", "Output")
newLabel(log, "Ready", 12, 12)
site.dock(files)
site.dock(log, files, dsBottom)
""")
  result["DockPanel"] = (500, 280, """
let site = newDockSite(form, 0, 0, 500, 280)
site.align = alClient
let panel = newDockPanel(site, "notes", "Notes")
newMemo(panel, "Dockable content", 12, 12, 240, 120)
site.dock(panel)
""")
  result["ObjectInspector"] = (520, 320, """
let btn = newButton(form, "Save", 16, 16, 100, 32)
btn.name = "SaveButton"
let ins = newObjectInspector(form, 180, 0, 340, 320)
ins.align = alRight
ins.inspect(btn)
""")
  result["ColorDialog"] = (360, 140, """
let dlg = newColorDialog(form, hex"#3b82f6", title = "Choose Accent")
let btn = newButton(form, "Pick colour...", 16, 16, 130, 32)
btn.onClick = proc(sender: Control) =
  if dlg.executeModal():
    form.color = dlg.color
""")
  result["FontDialog"] = (360, 140, """
let lbl = newLabel(form, "Sample text", 16, 64)
let dlg = newFontDialog(form, lbl.font, title = "Choose Font")
let btn = newButton(form, "Pick font...", 16, 16, 130, 32)
btn.onClick = proc(sender: Control) =
  if dlg.executeModal():
    lbl.font = dlg.font
""")
  result["FileDialogBase"] = (360, 140, """
# FileDialogBase is abstract: OpenDialog, SaveDialog and SelectFolderDialog
# inherit its title, initialDir and execution methods.
let dlg = newOpenDialog(form)
dlg.title = "Open a file"
let btn = newButton(form, "Open...", 16, 16, 110, 32)
btn.onClick = proc(sender: Control) =
  if dlg.executeModal():
    echo dlg.fileName
""")
  result["OpenDialog"] = (360, 140, """
let dlg = newOpenDialog(form)
dlg.title = "Open text file"
dlg.filters = @[("Text files", "txt;md"), ("All files", "*")]
let btn = newButton(form, "Open...", 16, 16, 110, 32)
btn.onClick = proc(sender: Control) =
  if dlg.executeModal():
    echo dlg.fileName
""")
  result["SaveDialog"] = (360, 140, """
let dlg = newSaveDialog(form)
dlg.title = "Save report"
dlg.filters = @[("Text files", "txt"), ("All files", "*")]
let btn = newButton(form, "Save...", 16, 16, 110, 32)
btn.onClick = proc(sender: Control) =
  if dlg.executeModal():
    echo dlg.fileName
""")
  result["SelectFolderDialog"] = (360, 140, """
let dlg = newSelectFolderDialog(form)
dlg.title = "Choose folder"
let btn = newButton(form, "Folder...", 16, 16, 110, 32)
btn.onClick = proc(sender: Control) =
  if dlg.executeModal():
    echo dlg.fileName
""")
  result["TrayIcon"] = (360, 140, """
let menu = newPopupMenu(form)
menu.addItem("Show window", proc(s: MenuItem) = form.bringToFront())
menu.addItem("Quit", proc(s: MenuItem) = Application.terminate())
let tray = newTrayIcon(form, tooltip = "My App")
tray.popupMenu = menu
let btn = newButton(form, "Show tray icon", 16, 16, 140, 32)
btn.onClick = proc(sender: Control) = tray.show()
""")
  result["Accordion"] = (360, 220, """
let acc = newAccordion(form, 16, 16, 320, 180)
let general = acc.addSection("General", expanded = true)
newCheckBox(general, "Start with the system", left = 12, top = 40)
let network = acc.addSection("Network")     # opening one closes the others
newLabel(network, "Proxy: none", 12, 40)

network.onToggle = proc(sender: Control) =
  echo "network open: ", CollapsiblePanel(sender).expanded""")
  result["BusyIndicator"] = (360, 100, """
let busy = newBusyIndicator(form, "Working...", active = true, 16, 16, 160, 28)

let btn = newButton(form, "Start / stop", 200, 16, 120, 28)
btn.onClick = proc(sender: Control) =
  busy.active = not busy.active""")
  result["CalendarView"] = (360, 280, """
let picked = newLabel(form, "Pick a day", 16, 240, 240)

let cal = newCalendarView(form, 2026, 5, 14, 16, 16, 240, 210)
cal.minDate = "2026-01-01"
cal.onChange = proc(sender: Control) =
  picked.caption = CalendarView(sender).dateIso""")
  result["CheckGroup"] = (360, 180, """
let days = newCheckGroup(form, "Run on", 16, 16, 240, 110)
days.columns = 2
days.items = @["Mon", "Tue", "Wed", "Thu"]
days.setChecked(0, true)
days.onChange = proc(sender: Control) =
  echo "checked: ", CheckGroup(sender).checkedIndices""")
  result["CheckListBox"] = (360, 220, """
let parts = newCheckListBox(form, 16, 16, 220, 180)
parts.items = @["Documentation", "Examples", "Tests"]
parts.setChecked(1, true)
parts.onCheckChange = proc(sender: Control) =
  echo "checked: ", CheckListBox(sender).checkedItems""")
  result["CollapsiblePanel"] = (360, 220, """
let panel = newCollapsiblePanel(form, "Connection", true, 16, 16, 320, 120)
newLabel(panel, "Host:", 12, 44)
newEdit(panel, "localhost", 80, 40, 220)

panel.onToggle = proc(sender: Control) =
  echo "open: ", CollapsiblePanel(sender).expanded""")
  result["DataModule"] = (360, 120, """
let clock = newLabel(form, "Waiting...", 16, 16, 240)

# a DataModule owns non-visual components; freeing it frees them
let shared = newDataModule(form)
shared.onDestroy = proc(sender: DataModule) = echo "released"

var seconds = 0
let timer = newTimer(shared, 1000)
timer.onTimer = proc(sender: Timer) =
  inc seconds
  clock.caption = "Open for " & $seconds & " s"
timer.enabled = true""")
  result["DataSource"] = (360, 160, """
type Person = object
  name: string
  age: int

let people = newDataList(@[Person(name: "Ada", age: 36),
                           Person(name: "Alan", age: 41)])
let source = newDataSource(form)

let nameEdit = newEdit(form, "", 16, 16, 220)
nameEdit.dataSource = source
nameEdit.dataField = "name"
let ageSpin = newSpinEdit(form, 0, 16, 56, 100)
ageSpin.dataSource = source
ageSpin.dataField = "age"
source.data = people                     # shows the first row

let prior = newButton(form, "Prior", 16, 104, 90, 30)
prior.onClick = proc(sender: Control) = discard source.prior()
let next = newButton(form, "Next", 116, 104, 90, 30)
next.onClick = proc(sender: Control) = discard source.next()""")
  result["DateEdit"] = (360, 120, """
let due = newDateEdit(form, "2026-05-14", 16, 16, 170)
due.minDate = "2026-01-01"
due.dateFormat = "dd/MM/yyyy"
due.onChange = proc(sender: Control) =
  echo "due: ", DateEdit(sender).dateIso""")
  result["DirectoryEdit"] = (420, 120, """
let folder = newDirectoryEdit(form, "", 16, 16, 340)
folder.placeholder = "Output folder"
folder.dialogTitle = "Choose the output folder"
folder.onChange = proc(sender: Control) =
  echo "folder: ", DirectoryEdit(sender).directory""")
  result["FileNameEdit"] = (420, 120, """
let source = newFileNameEdit(form, "", 16, 16, 340)
source.placeholder = "Source file"
source.filter = "Nim files|nim\nAll files|*"
source.onChange = proc(sender: Control) =
  echo "file: ", FileNameEdit(sender).fileName""")
  result["FloatSpinEdit"] = (360, 100, """
let scale = newFloatSpinEdit(form, 1.0, 16, 16, 140)
scale.minValue = 0.25
scale.maxValue = 4.0
scale.increment = 0.25
scale.onChange = proc(sender: Control) =
  echo "scale: ", FloatSpinEdit(sender).value""")
  result["FormStorage"] = (420, 220, """
let side = newPanel(form, "Drag the splitter")
side.align = alLeft
side.width = 160
newSplitter(form, alLeft)
let option = newCheckBox(form, "Remember me", left = 200, top = 16)

# restores before the form is first shown, saves when it closes
let storage = newFormStorage(form)
storage.section = "FormStorageExample"
storage.onSave = proc(s: FormStorage) =
  s["remember"] = $option.checked
storage.onRestore = proc(s: FormStorage) =
  option.checked = s.get("remember") == "true"
""")
  result["LinkLabel"] = (420, 120, """
let about = newLinkLabel(form,
  "Read the <a href=\"https://github.com/Vyrnexis/nimvcl\">documentation</a>.",
  16, 16)
about.onLinkClick = proc(sender: Control, href: string) =
  discard Application.openUrl(href)      # opens only when clicked""")
  result["MaskEdit"] = (360, 100, """
let phone = newMaskEdit(form, "(000) 000-0000;1;_", 16, 16, 180)
phone.onChange = proc(sender: Control) =
  let e = MaskEdit(sender)
  if e.isComplete: echo "phone: ", e.text""")
  result["Notifier"] = (360, 120, """
let notifier = newNotifier(form)         # connects on the first `notify`
notifier.onAction = proc(id: uint32, actionKey: string) =
  if actionKey == "open": form.bringToFront()

let btn = newButton(form, "Notify me", 16, 16, 120, 32)
btn.onClick = proc(sender: Control) =
  if notifier.notify("Export finished", "report.pdf is ready.",
                     actions = [NotifyAction(id: "open", label: "Open")]) == 0:
    showMessage("Notifications are not available here.")""")
  result["PrintDialog"] = (360, 120, """
let dialog = newPrintDialog(form)
dialog.title = "Print the list"

let btn = newButton(form, "Print...", 16, 16, 110, 32)
btn.onClick = proc(sender: Control) =
  let printer = newPrinter("Shopping list")
  if not dialog.execute(printer): return
  try:
    printer.beginDoc()
    let page = printer.contentRect
    printer.canvas.drawText("Bread, milk, apples", font(size = 12),
                            page.x, page.y, clBlack)
    printer.endDoc()                     # prints, or writes the PDF file
  except PrintError as e:
    printer.abort()
    showMessage(e.msg)""")
  result["RadioGroup"] = (360, 180, """
let mode = newRadioGroup(form, "Mode", 16, 16, 240, 110)
mode.columns = 2
mode.items = @["Fast", "Balanced", "Thorough"]
mode.itemIndex = 1
mode.onChange = proc(sender: Control) =
  let g = RadioGroup(sender)
  echo "mode: ", g.items[g.itemIndex]""")
  result["SearchEdit"] = (360, 100, """
let search = newSearchEdit(form, "Search fruit", 16, 16, 240)
search.suggestions = @["apple", "apricot", "banana", "cherry"]
search.onSearch = proc(sender: Control) =    # after a pause, or on Enter
  echo "search: ", SearchEdit(sender).text""")
  result["Shape"] = (360, 160, """
let badge = newShape(form, skRoundRect, 16, 16, 120, 80)
badge.fillColor = rgb(59, 130, 246)
badge.strokeColor = rgb(29, 78, 216)
badge.strokeWidth = 2
badge.cornerRadius = 12
badge.onClick = proc(sender: Control) =
  badge.shape = if badge.shape == skEllipse: skRoundRect else: skEllipse""")
  result["ShortcutEdit"] = (360, 100, """
let keys = newShortcutEdit(form, shortcut("Ctrl+S"), 16, 16, 200)
keys.requireModifier = true
keys.onChange = proc(sender: Control) =
  echo "shortcut: ", ShortcutEdit(sender).text""")
  result["SimpleChart"] = (440, 260, """
let chart = newSimpleChart(form, "Builds per day", ckBar, 16, 16, 400, 180)
chart.addPoint("Mon", 12)
chart.addPoint("Tue", 18)
chart.addPoint("Wed", 9)

let btn = newButton(form, "Bar / line", 16, 212, 110, 30)
btn.onClick = proc(sender: Control) =
  chart.chartKind = if chart.chartKind == ckBar: ckLine else: ckBar""")
  result["TaskDialog"] = (360, 120, """
let ask = newTaskDialog(form)
ask.caption = "Unsaved changes"
ask.title = "Save the changes to notes.txt?"
ask.text = "They are lost if you do not save them."
ask.mainIcon = tdiWarning
ask.buttons = @["&Save", "Do&n't save"]
ask.commonButtons = {mbCancel}

let btn = newButton(form, "Close file...", 16, 16, 130, 32)
btn.onClick = proc(sender: Control) =
  if ask.execute(): echo "button ", ask.buttonIndex""")
  result["TimeEdit"] = (360, 100, """
let opens = newTimeEdit(form, "09:30", 16, 16, 130)
opens.minTime = "06:00"
opens.maxTime = "22:00"
opens.onChange = proc(sender: Control) =
  echo "opens at ", TimeEdit(sender).timeIso""")
  result["Toast"] = (360, 130, """
let toast = newToast(form, "", tkInfo, 16, 60, 320, 36)
toast.duration = 3000                    # ms; 0 stays until dismissed
toast.visible = false
toast.onDismiss = proc(sender: Control) = echo "dismissed"

let btn = newButton(form, "Save", 16, 16, 90, 30)
btn.onClick = proc(sender: Control) =
  toast.show("Project saved", tkSuccess)""")
  result["Validator"] = (360, 160, """
let email = newEdit(form, "", 16, 16, 240)
email.placeholder = "Email address"
let check = newValidator(form, email)
check.required = true
check.kind = vkEmail
check.validateOn = voExit                # shows the error when focus leaves

let ok = newButton(form, "OK", 16, 64, 90, 30)
ok.isDefault = true
ok.onClick = proc(sender: Control) =
  if validateAll(form): showMessage("Thank you")""")
  result["ValueListEditor"] = (420, 220, """
let settings = newValueListEditor(form, 16, 16, 340, 180)
settings.strings = @["Host=localhost", "Port=8080", "Mode=fast"]
settings.keyOptions = {koEdit, koUnique}
settings.itemEditors["Mode"] = gekList
settings.itemPickLists["Mode"] = @["fast", "safe", "debug"]
settings.onStringsChange = proc(sender: Control) =
  echo settings.values["Host"], ":", settings.values["Port"]""")

# The same examples as a declarative `form` (docs/forms.md). `pre` is
# declared before the form (a `frame`, say), `body` goes inside `form MainForm:`
# after the caption and size. Whatever builds items at run time (nodes, cells,
# menus, ...) sits in an `init:` block.
type DslExample = tuple[pre, body: string]

proc dslTable(): Table[string, DslExample] =
  result = initTable[string, DslExample]()
  result["Form"] = ("", """
position = poScreenCenter
onCloseQuery = proc(sender: Form, canClose: var bool) =
  echo "closing?"
  canClose = true
onClose = proc(sender: Form, action: var CloseAction) =
  echo "closed"

Button bye:
  caption = "Close"
  left = 16; top = 16; width = 90; height = 30
  onClick: self.close()""")
  result["Label"] = ("", """
Label nameLbl:
  caption = "&Name:"
  left = 16; top = 20
  focusControl = self.nameEdit           # Alt+N focuses the edit
Edit nameEdit:
  left = 80; top = 16; width = 200

Label note:
  caption = "Long text that wraps inside the label."
  left = 16; top = 60; width = 200; height = 60
  wordWrap = true
  muted = true                           # follows theme switches""")
  result["Button"] = ("", """
Button ok:
  caption = "&OK"
  left = 16; top = 16; width = 90; height = 30
  isDefault = true                       # Enter anywhere clicks it
  onClick: showMessage("Saved")

Button closeBtn:
  caption = "Close"
  left = 116; top = 16; width = 90; height = 30
  modalResult = mrCancel                 # closes a modal form
  isCancel = true                        # Esc clicks it""")
  result["CheckBox"] = ("", """
CheckBox wrap:
  caption = "&Word wrap"
  checked = true
  left = 16; top = 16
  onChange: echo "wrap is ", self.wrap.checked

CheckBox tri:
  caption = "Three states"
  left = 16; top = 48
  allowGrayed = true
  state = cbGrayed""")
  result["RadioButton"] = ("", """
proc picked(sender: Control) =
  if RadioButton(sender).checked: echo RadioButton(sender).caption

GroupBox sizeBox:
  caption = "Size"
  left = 16; top = 16; width = 180; height = 110
  RadioButton small:
    caption = "Small"; checked = true
    left = 12; top = 28
    onChange = picked
  RadioButton medium:
    caption = "Medium"
    left = 12; top = 54
    onChange = picked
  RadioButton large:
    caption = "Large"
    left = 12; top = 80
    onChange = picked""")
  result["ToggleSwitch"] = ("", """
ToggleSwitch dark:
  caption = "&Dark mode"
  left = 16; top = 16
  onChange: echo "dark mode: ", self.dark.checked

ToggleSwitch compact:
  checked = true
  left = 16; top = 52""")
  result["SegmentedControl"] = ("", """
SegmentedControl view:
  items = @["Day", "Week", "Month"]
  itemIndex = 1
  left = 16; top = 16; width = 240
  onChange: echo "selected: ", self.view.items[self.view.itemIndex]""")
  result["Panel"] = ("", """
Panel card:
  left = 16; top = 16; width = 260; height = 140
  borderStyle = pbSingle                 # rounded card
  padding = spacing(8)
  Label cardTitle:
    caption = "Account"
    align = alTop
  Edit user:
    align = alTop""")
  result["GroupBox"] = ("", """
GroupBox group:
  caption = "Options"
  left = 16; top = 16; width = 200; height = 130
  CheckBox enabledBox:
    caption = "Enabled"; checked = true
    left = 12; top = 28
  CheckBox visibleBox:
    caption = "Visible"
    left = 12; top = 56
  CheckBox sortedBox:
    caption = "Sorted"
    left = 12; top = 84""")
  result["Frame"] = ("""
frame AddressFrame:
  width = 260; height = 140
  Edit street:
    placeholder = "Street"
    left = 12; top = 12; width = 230
  Edit city:
    placeholder = "City"
    left = 12; top = 48; width = 230
  Button apply:
    caption = "Apply"
    left = 12; top = 90; width = 90; height = 28
""", """
AddressFrame address:                    # a frame is a child like any other
  left = 16; top = 16
init:
  self.address.street.text = "Main St" """)
  result["Bevel"] = ("", """
Label heading:
  caption = "Settings"
  left = 16; top = 12

Bevel line:                              # horizontal rule
  shape = bsTopLine
  left = 16; top = 40; width = 300; height = 1
  anchors = {akLeft, akTop, akRight}

Bevel outline:                           # outline only
  shape = bsFrame
  left = 16; top = 56; width = 300; height = 60""")
  result["PaintBox"] = ("", """
var level = 0.6'f32

PaintBox box:
  left = 16; top = 16; width = 240; height = 120
  onPaint = proc(sender: Control, c: Canvas) =
    let r = sender.clientRect
    c.fillRoundRect(r, 6, rgb(30, 41, 59))
    c.fillRoundRect(rectF(0, 0, r.w * self.level, r.h), 6, rgb(34, 197, 94))
    c.textRect($int(self.level * 100) & "%", font(size = 16), r, clWhite,
               taCenter, vaCenter)
  onClick:
    self.level = if self.level > 0.9: 0.1 else: self.level + 0.1
    sender.invalidate()                  # ask for a repaint""")
  result["ImageControl"] = ("", """
ImageControl pic:
  left = 16; top = 16; width = 160; height = 120
  proportional = true                    # keep the aspect ratio
  center = true
init:
  # draw your own pixels, or use loadImage("logo.png")
  let gradient = newImage(64, 64)
  for y in 0 ..< 64:
    for x in 0 ..< 64:
      gradient.setPixel(x, y, rgb(x * 4, y * 4, 128))
  self.pic.picture = gradient""")
  result["ScrollBox"] = ("", """
ScrollBox box:
  left = 16; top = 16; width = 300; height = 200
  vScrollMode = sbmAuto                  # bars only when needed
init:
  for i in 0 ..< 20:
    newCheckBox(self.box, "Option " & $i, left = 8, top = float32(8 + i * 28))""")
  result["Splitter"] = ("", """
Panel leftPanel:
  caption = "Left"
  align = alLeft
  width = 180
Splitter split:                          # right after the control it resizes
  align = alLeft
  minSize = 80
Panel rightPanel:
  caption = "Right"
  align = alClient""")
  result["FlowPanel"] = ("", """
FlowPanel flow:
  left = 16; top = 16; width = 320; height = 160
  hGap = 8; vGap = 8
  padding = spacing(8)
init:
  for i in 1 .. 10:
    newButton(self.flow, "Item " & $i, 0, 0, 80, 28)   # wraps at the panel width""")
  result["GridPanel"] = ("", """
GridPanel grid:
  left = 16; top = 16; width = 360; height = 100
  columns = @[gsAbsolute(90), gsPercent(100)]   # fixed, then the rest
  rows = @[gsAuto(), gsAuto()]                  # as tall as the content
  padding = spacing(8)
  Label nameLbl:                         # cell 0,0
    caption = "Name:"
  Edit nameEdit:                         # cell 0,1
    placeholder = "Your name"
  Label cityLbl:                         # cell 1,0
    caption = "City:"
  Edit cityEdit:                         # cell 1,1
    placeholder = "Your city" """)
  result["StatusBar"] = ("", """
StatusBar status:                        # alBottom by default
  sizeGrip = true
init:
  let msg = self.status.addPanel("Ready", 220)
  let pos = self.status.addPanel("Ln 1, Col 1", 120, taRight)
  msg.text = "Saved"                     # panels repaint themselves
  pos.text = "Ln 4, Col 12" """)
  result["StatusPanel"] = ("", """
StatusBar status
init:
  let msg = self.status.addPanel("Ready", 220)   # addPanel returns the StatusPanel
  let pos = self.status.addPanel("Ln 1, Col 1", 120, taRight)
  msg.text = "Saved"
  pos.text = "Ln 4, Col 12"
  pos.alignment = taCenter""")
  result["ToolBar"] = ("", """
ToolBar bar:
  ToolButton openBtn:
    caption = "Open"
    hint = "Open a file"
    onClick: echo "open"
  ToolButton gap:                        # a gap
    kind = tbsSeparator
  ToolButton boldBtn:                    # toggles `down`
    caption = "Bold"
    kind = tbsCheck
    onClick: echo "bold is ", self.boldBtn.down""")
  result["ToolButton"] = ("", """
ToolBar bar:
  ToolButton saveBtn:
    caption = "Save"
    hint = "Save the document"
    onClick: echo "saved"
  ToolButton boldBtn:                    # a check button
    caption = "Bold"
    kind = tbsCheck
    down = true
    onClick: echo "bold is ", self.boldBtn.down""")
  result["TabControl"] = ("", """
TabControl tabs:
  tabs = @["One", "Two", "Three"]
  left = 16; top = 16; width = 380; height = 150
  tabIndex = 1
  onChange: echo "tab ", self.tabs.tabIndex""")
  result["PageControl"] = ("", """
PageControl pages:
  left = 16; top = 16; width = 380; height = 180
  TabSheet general:
    caption = "&General"
    CheckBox startup:
      caption = "Start with the system"
      left = 12; top = 12
  TabSheet advanced:
    caption = "&Advanced"
    CheckBox verbose:
      caption = "Verbose logging"
      left = 12; top = 12
  activePage = self.advanced
  onChange: echo "page ", self.pages.activePageIndex""")
  result["TabSheet"] = ("", """
PageControl pages:
  left = 16; top = 16; width = 380; height = 180
  TabSheet sheet:                        # the page and its tab
    caption = "&Settings"
    tabVisible = true
    Label hello:                         # anything a container can hold
      caption = "Anything a container can hold:"
      left = 12; top = 12
    Button apply:
      caption = "Apply"
      left = 12; top = 40; width = 90; height = 28""")
  result["Edit"] = ("", """
Edit nameEdit:
  placeholder = "Your name"
  left = 16; top = 16; width = 240
  maxLength = 40
  onChange: echo "now: ", self.nameEdit.text

Edit passEdit:
  left = 16; top = 56; width = 240
  password = true                        # shows dots""")
  result["Memo"] = ("", """
Memo memo:
  left = 16; top = 16; width = 380; height = 180
  wordWrap = true
  text = "First line\nSecond line"
  onChange: echo self.memo.lines.len, " lines"
init:
  echo self.memo.text                    # lines joined with "\n" """)
  result["SpinEdit"] = ("", """
SpinEdit qty:
  left = 16; top = 16; width = 100
  value = 1
  minValue = 1
  maxValue = 99
  increment = 1
  onChange: echo "quantity: ", self.qty.value""")
  result["ComboBox"] = ("", """
ComboBox combo:
  style = csDropDownList
  left = 16; top = 16; width = 200
  items = ["Red", "Green", "Blue"]
  itemIndex = 0
  onChange: echo "picked ", self.combo.text, " (", self.combo.itemIndex, ")"

ComboBox editable:                        # editable
  style = csDropDown
  left = 16; top = 56; width = 200
init:
  self.editable.add "apple"
  self.editable.add "banana" """)
  result["ListBox"] = ("", """
ListBox list:
  left = 16; top = 16; width = 200; height = 160
  items = ["Apples", "Pears", "Plums"]
  itemIndex = 0
  onChange:
    if self.list.itemIndex >= 0: echo "selected: ", self.list[self.list.itemIndex]
init:
  self.list.add "Cherries" """)
  result["TrackBar"] = ("", """
TrackBar volume:
  left = 16; top = 16; width = 220; height = 32
  min = 0
  max = 100
  frequency = 10                         # tick mark every 10
  position = 40
  onChange: echo "volume ", self.volume.position""")
  result["RangeSlider"] = ("", """
RangeSlider price:
  left = 16; top = 16; width = 240; height = 32
  min = 0
  max = 100
  lowValue = 20
  highValue = 80
  onChange: echo self.price.valueText""")
  result["ProgressBar"] = ("", """
ProgressBar bar:
  left = 16; top = 16; width = 260; height = 18
  max = 100
  step = 10
ProgressBar busy:
  left = 16; top = 48; width = 260; height = 18
  style = pbsMarquee                     # indeterminate
init:
  let timer = newTimer(self, 300)
  timer.onTimer = proc(sender: Timer) =
    self.bar.stepIt()                    # position += step
    if self.bar.position >= self.bar.max: timer.enabled = false
  timer.enabled = true""")
  result["ScrollBar"] = ("", """
ScrollBar bar:
  kind = sbVertical
  left = 300; top = 16; width = 12; height = 200
  smallChange = 10
  largeChange = 100
  onChange: echo "top is ", self.bar.position
init:
  self.bar.setRange(0, 1000, pageSize = 100)   # position goes 0 .. 900""")
  result["TreeView"] = ("", """
TreeView tree:
  left = 16; top = 16; width = 240; height = 220
  onChange = proc(sender: Control, node: TreeNode) =
    echo "selected ", node.text
init:
  let root = self.tree.items.addChild(nil, "Projects")  # nil parent = top level
  let app = root.addChild("app")
  app.addChild("main.nim")
  app.addChild("util.nim")
  root.addChild("docs")
  root.expand()""")
  result["ShellTreeView"] = ("", """
ShellTreeView folders:
  left = 16; top = 16; width = 240; height = 220
  onChange = proc(sender: Control, node: TreeNode) =
    echo "selected ", self.folders.path
init:
  self.folders.path = "~"""")
  result["ShellListView"] = ("", """
ShellListView files:
  left = 16; top = 16; width = 420; height = 200
  filter = "*.txt;*.md"
  onOpenFile = proc(sender: Control, path: string) =
    Application.openFile(path)
init:
  self.files.directory = "~"""")
  result["ListView"] = ("", """
ListView lv:
  left = 16; top = 16; width = 420; height = 200
  viewStyle = vsReport
  onSelectItem = proc(sender: Control, item: ListItem, selected: bool) =
    if selected: echo item.caption, " / ", item.subItems[0]
init:
  self.lv.columns.add("Name", 180)
  self.lv.columns.add("Size", 80)
  self.lv.items.add("readme.md", "2 KB")   # caption, then sub-items
  self.lv.items.add("main.nim", "14 KB")""")
  result["ListColumn"] = ("", """
ListView lv:
  left = 16; top = 16; width = 420; height = 200
  viewStyle = vsReport
init:
  let nameCol = self.lv.columns.add("Name", 180)   # add returns the ListColumn
  nameCol.minWidth = 80
  let sizeCol = self.lv.columns.add("Size", 80)
  sizeCol.alignment = taRight
  self.lv.items.add("readme.md", "2 KB")""")
  result["TreeColumn"] = ("", """
TreeView tree:
  left = 16; top = 16; width = 420; height = 200
init:
  let nameCol = self.tree.columns.add("Name", 260)   # add returns the TreeColumn
  nameCol.minWidth = 80
  self.tree.columns.add("Size", 80, taRight)
  let src = self.tree.items.addChild(nil, "src")
  src.addChild("main.nim").subItems = @["14 KB"]
  src.expand()""")
  result["DrawGrid"] = ("", """
DrawGrid big:
  left = 16; top = 16; width = 420; height = 160
  colCount = 50
  rowCount = 1_000_000
  fixedRows = 1
  onDrawCell = proc(sender: Control, c: Canvas, col, row: int,
                    rect: RectF, state: GridDrawStates) =
    self.big.drawCellText(c, rect, $col & "," & $row, state)""")
  result["StringGrid"] = ("", """
StringGrid grid:
  left = 16; top = 16; width = 420; height = 200
  colCount = 3
  rowCount = 4
  fixedRows = 1                          # header row
  options = {goColSizing, goEditing, goTabs}   # resize columns, edit in place
  onSelectionChanged:
    echo "cell ", self.grid.col, ",", self.grid.row, " = ",
         self.grid.cells[self.grid.col, self.grid.row]
init:
  self.grid.colWidths[0] = 160
  self.grid.cells[0, 0] = "Item"
  self.grid.cells[1, 0] = "Qty"
  self.grid.cells[2, 0] = "Price"
  self.grid.cells[0, 1] = "Pen"
  self.grid.cells[1, 1] = "12" """)
  result["CodeEdit"] = ("", """
CodeEdit ed:
  align = alClient
  language = "nim"                       # or highlighter = newNimHighlighter()
  text = "proc hello() =\n  echo \"hi\"\n"
  tabWidth = 2
  onCaretMove = proc(sender: Control, line, col: int) =
    echo "Ln ", line + 1, ", Col ", col + 1
  onModifiedChanged: echo "modified: ", self.ed.modified
init:
  self.ed.addMarker(0, mkBreakpoint)     # an icon in the gutter
  discard self.ed.find("echo")           # selects the first match""")
  result["RichView"] = ("", """
RichView view:
  left = 16; top = 16; width = 440; height = 300
  document = RichDocument(blocks: @[
    RichBlock(kind: rbHeading, level: 1, runs: @[
      RichRun(text: "Release notes")]),
    RichBlock(kind: rbParagraph, runs: @[
      RichRun(text: "Use "),
      RichRun(text: "nimvcl", styles: {rsCode}),
      RichRun(text: " with "),
      RichRun(text: "bold", styles: {rsBold}),
      RichRun(text: " and "),
      RichRun(text: "clickable links", styles: {rsLink},
              href: "https://github.com/Vyrnexis/nimvcl"),
      RichRun(text: ".")]),
    RichBlock(kind: rbListItem, runs: @[
      RichRun(text: "Word-wrapped layout with automatic vertical scrollbar.")]),
    RichBlock(kind: rbCodeBlock, code: "import nimvcl\nApplication.run(newForm())")])
  onLinkClick = proc(sender: Control, href: string) =
    echo "clicked link: ", href""")
  result["Timer"] = ("", """
Label clock:
  left = 16; top = 16; width = 200
init:
  let tick = newTimer(self, 1000)       # owner, interval in ms
  tick.onTimer = proc(sender: Timer) =
    self.clock.caption = "tick"
  tick.enabled = true                   # a new timer is off""")
  result["ImageList"] = ("", """
TreeView tree:
  left = 16; top = 16; width = 220; height = 200
init:
  let icons = newImageList(16, 16)       # logical size of every icon
  let dot = newImage(16, 16)
  for y in 0 ..< 16:
    for x in 0 ..< 16:
      dot.setPixel(x, y, rgb(40 + x * 12, 110, 220 - y * 8))
  let folder = icons.add(dot)            # returns index 0
  let file = icons.add(dot)

  self.tree.images = icons
  let root = self.tree.items.addChild(nil, "Project")
  root.imageIndex = folder
  root.addChild("main.nim").imageIndex = file""")
  result["MainMenu"] = ("", """
init:
  let menu = newMainMenu(self)           # becomes form.menu
  let file = menu.addItem("&File")
  file.addItem("&Open...", proc(s: MenuItem) = echo "open", shortcut("Ctrl+O"))
  file.addSeparator()
  file.addItem("E&xit", proc(s: MenuItem) = self.close(), shortcut("Alt+F4"))""")
  result["PopupMenu"] = ("", """
Panel area:
  caption = "Right-click me"
  left = 16; top = 16; width = 240; height = 120
init:
  let ctx = newPopupMenu(self)           # right click menu
  ctx.addItem("Copy", proc(s: MenuItem) = echo "copy")
  ctx.addItem("Paste")
  attachPopupMenu(self.area, ctx)        # right click, Shift+F10, Menu key""")
  result["MenuItem"] = ("", """
init:
  let menu = newMainMenu(self)
  let view = menu.addItem("&View")
  let status = view.addItem("&Status bar")   # addItem returns the MenuItem
  status.checked = true
  status.autoCheck = true                # toggles itself when clicked
  status.onClick = proc(s: MenuItem) = echo "status bar: ", s.checked
  view.addSeparator()
  view.addItem("&Zoom in", proc(s: MenuItem) = echo "zoom", shortcut("Ctrl++"))""")
  result["ActionList"] = ("", """
Button btn:
  left = 16; top = 16; width = 90; height = 30
init:
  let acts = newActionList(self)         # owned by the form: shortcuts work
  let save = newAction(acts, "&Save", shortcut = shortcut("Ctrl+S"))
  save.onExecute = proc(a: Action) = echo "saving"
  self.btn.action = save                 # takes the caption and the hint""")
  result["Action"] = ("", """
Button btn:
  left = 16; top = 16; width = 90; height = 30
init:
  let acts = newActionList(self)
  let save = newAction(acts, "&Save", shortcut = shortcut("Ctrl+S"))
  save.hint = "Save the document"
  save.onExecute = proc(a: Action) = echo "saving"

  let menu = newMainMenu(self)
  let file = menu.addItem("&File")
  file.addItem("Save").action = save     # menu item
  self.btn.action = save                 # button: takes caption and hint""")
  result["Component"] = ("", """
# Every control and every non-visual component is a Component: it has a name
# and an owner, and the owner frees it. A named child gets its field name.
Button hello:
  caption = "Hello"
  left = 16; top = 16; width = 100; height = 30
init:
  echo self.hello.name, " is owned by ", self.hello.owner.name""")
  result["Control"] = ("", """
# Control is abstract: these properties and events work on every control.
Button hover:
  caption = "Hover me"
  hint = "A tooltip"
  left = 16; top = 16; width = 120; height = 32
  anchors = {akLeft, akTop}
  visible = true
  enabled = true
  onMouseEnter: echo "enter"
  onMouseLeave: echo "leave" """)
  result["Container"] = ("", """
# Container is abstract: panels, group boxes and forms are containers.
Panel panel:
  left = 16; top = 16; width = 280; height = 100
  padding = spacing(8)
  Label header:
    caption = "Aligned to the top"
    align = alTop
  Button rest:
    caption = "Fills the rest"
    align = alClient""")
  result["ScrollingControl"] = ("", """
# ScrollingControl is abstract: list boxes, trees, grids and editors share
# its scroll bar properties.
ListBox list:
  left = 16; top = 16; width = 200; height = 120
  items = ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight"]
  vScrollMode = sbmAuto
  wheelLines = 3
  onScroll: echo "scrolled" """)
  result["TextView"] = ("", """
# TextView is abstract: RichView and DiffView share selecting and copying.
RichView notes:
  left = 16; top = 16; width = 380; height = 160
  markdown = "Select **this** and copy it."
""")
  result["TabBase"] = ("", """
# TabBase is abstract: PageControl and TabControl share the tab strip options.
PageControl pages:
  left = 16; top = 16; width = 380; height = 160
  tabPosition = tpBottom
  closeButtons = true
  onChange: echo "tab changed"
  TabSheet one:
    caption = "One"
  TabSheet two:
    caption = "Two" """)
  result["ColorPicker"] = ("", """
ColorPicker picker:
  left = 16; top = 16; width = 388; height = 240
  selectedColor = hex"#3b82f6"
  showAlpha = true
  onChange: echo "selected: ", self.picker.selectedColor""")
  result["ColorSwatchGrid"] = ("", """
ColorSwatchGrid swatches:
  left = 16; top = 16; width = 388; height = 96
  onPick = proc(sender: Control, color: Color) =
    echo "swatch: ", color""")
  result["DiffView"] = ("", """
DiffView diff:
  align = alClient
init:
  self.diff.setTexts("let x = 1\necho x\n", "let x = 2\nlet y = 3\necho x + y\n",
                     leftCaption = "Old", rightCaption = "New")""")
  result["FindBar"] = ("", """
FindBar bar:
  left = 16; top = 12
CodeEdit ed:
  left = 16; top = 76; width = 468; height = 168
  language = "nim"
  text = "alpha\nbeta\nalpha\n"
init:
  self.bar.editor = self.ed
  self.bar.setFindText("alpha")""")
  result["DockSite"] = ("", """
DockSite site:
  align = alClient
init:
  let files = newDockPanel(self.site, "files", "Files")
  newLabel(files, "Project tree", 12, 12)
  let log = newDockPanel(self.site, "log", "Output")
  newLabel(log, "Ready", 12, 12)
  self.site.dock(files)
  self.site.dock(log, files, dsBottom)""")
  result["DockPanel"] = ("", """
DockSite site:
  align = alClient
init:
  let panel = newDockPanel(self.site, "notes", "Notes")
  newMemo(panel, "Dockable content", 12, 12, 240, 120)
  self.site.dock(panel)""")
  result["ObjectInspector"] = ("", """
Button btn:
  caption = "Save"
  left = 16; top = 16; width = 100; height = 32
ObjectInspector ins:
  align = alRight; width = 340
init:
  self.ins.inspect(self.btn)""")
  result["ColorDialog"] = ("", """
Button btn:
  caption = "Pick colour..."
  left = 16; top = 16; width = 130; height = 32
  onClick:
    let dlg = newColorDialog(self, hex"#3b82f6", title = "Choose Accent")
    if dlg.executeModal(): self.color = dlg.color""")
  result["FontDialog"] = ("", """
Label lbl:
  caption = "Sample text"
  left = 16; top = 64
Button btn:
  caption = "Pick font..."
  left = 16; top = 16; width = 130; height = 32
  onClick:
    let dlg = newFontDialog(self, self.lbl.font, title = "Choose Font")
    if dlg.executeModal(): self.lbl.font = dlg.font""")
  result["FileDialogBase"] = ("", """
# FileDialogBase is abstract: OpenDialog, SaveDialog and SelectFolderDialog
# inherit its title, initialDir and execution methods.
Button btn:
  caption = "Open..."
  left = 16; top = 16; width = 110; height = 32
  onClick:
    let dlg = newOpenDialog(self)
    dlg.title = "Open a file"
    if dlg.executeModal(): echo dlg.fileName""")
  result["OpenDialog"] = ("", """
Button btn:
  caption = "Open..."
  left = 16; top = 16; width = 110; height = 32
  onClick:
    let dlg = newOpenDialog(self)
    dlg.title = "Open text file"
    dlg.filters = @[("Text files", "txt;md"), ("All files", "*")]
    if dlg.executeModal(): echo dlg.fileName""")
  result["SaveDialog"] = ("", """
Button btn:
  caption = "Save..."
  left = 16; top = 16; width = 110; height = 32
  onClick:
    let dlg = newSaveDialog(self)
    dlg.title = "Save report"
    dlg.filters = @[("Text files", "txt"), ("All files", "*")]
    if dlg.executeModal(): echo dlg.fileName""")
  result["SelectFolderDialog"] = ("", """
Button btn:
  caption = "Folder..."
  left = 16; top = 16; width = 110; height = 32
  onClick:
    let dlg = newSelectFolderDialog(self)
    dlg.title = "Choose folder"
    if dlg.executeModal(): echo dlg.fileName""")
  result["TrayIcon"] = ("", """
Button btn:
  caption = "Show tray icon"
  left = 16; top = 16; width = 140; height = 32
init:
  let menu = newPopupMenu(self)
  menu.addItem("Show window", proc(s: MenuItem) = self.bringToFront())
  menu.addItem("Quit", proc(s: MenuItem) = Application.terminate())
  let tray = newTrayIcon(self, tooltip = "My App")
  tray.popupMenu = menu
  self.btn.onClick = proc(sender: Control) = tray.show()""")

  result["Accordion"] = ("", """
Accordion acc:
  left = 16; top = 16; width = 320; height = 180
init:
  let general = self.acc.addSection("General", expanded = true)
  newCheckBox(general, "Start with the system", left = 12, top = 40)
  let network = self.acc.addSection("Network")   # opening one closes the others
  newLabel(network, "Proxy: none", 12, 40)
  network.onToggle = proc(sender: Control) =
    echo "network open: ", CollapsiblePanel(sender).expanded""")
  result["BusyIndicator"] = ("", """
BusyIndicator busy:
  caption = "Working..."
  active = true
  left = 16; top = 16; width = 160; height = 28
Button toggle:
  caption = "Start / stop"
  left = 200; top = 16; width = 120; height = 28
  onClick: self.busy.active = not self.busy.active""")
  result["CalendarView"] = ("", """
Label picked:
  caption = "Pick a day"
  left = 16; top = 240; width = 240
CalendarView cal:
  left = 16; top = 16; width = 240; height = 210
  dateIso = "2026-05-14"
  minDate = "2026-01-01"
  onChange: self.picked.caption = self.cal.dateIso""")
  result["CheckGroup"] = ("", """
CheckGroup days:
  caption = "Run on"
  left = 16; top = 16; width = 240; height = 110
  columns = 2
  items = @["Mon", "Tue", "Wed", "Thu"]
  onChange: echo "checked: ", self.days.checkedIndices
init:
  self.days.setChecked(0, true)""")
  result["CheckListBox"] = ("", """
CheckListBox parts:
  left = 16; top = 16; width = 220; height = 180
  items = @["Documentation", "Examples", "Tests"]
  onCheckChange: echo "checked: ", self.parts.checkedItems
init:
  self.parts.setChecked(1, true)""")
  result["CollapsiblePanel"] = ("", """
CollapsiblePanel panel:
  caption = "Connection"
  left = 16; top = 16; width = 320; height = 120
  onToggle: echo "open: ", self.panel.expanded
  Label hostLbl:
    caption = "Host:"
    left = 12; top = 44
  Edit hostEdit:
    text = "localhost"
    left = 80; top = 40; width = 220""")
  result["DataModule"] = ("", """
Label clock:
  caption = "Waiting..."
  left = 16; top = 16; width = 240
init:
  # a DataModule owns non-visual components; freeing it frees them
  let shared = newDataModule(self)
  shared.onDestroy = proc(sender: DataModule) = echo "released"
  var seconds = 0
  let timer = newTimer(shared, 1000)
  timer.onTimer = proc(sender: Timer) =
    inc seconds
    self.clock.caption = "Open for " & $seconds & " s"
  timer.enabled = true""")
  result["DataSource"] = ("""
type Person = object
  name: string
  age: int
""", """
Edit nameEdit:
  left = 16; top = 16; width = 220
  dataField = "name"
SpinEdit ageSpin:
  left = 16; top = 56; width = 100
  dataField = "age"
Button prior:
  caption = "Prior"
  left = 16; top = 104; width = 90; height = 30
Button next:
  caption = "Next"
  left = 116; top = 104; width = 90; height = 30
init:
  let source = newDataSource(self)
  self.nameEdit.dataSource = source
  self.ageSpin.dataSource = source
  source.data = newDataList(@[Person(name: "Ada", age: 36),
                              Person(name: "Alan", age: 41)])
  self.prior.onClick = proc(sender: Control) = discard source.prior()
  self.next.onClick = proc(sender: Control) = discard source.next()""")
  result["DateEdit"] = ("", """
DateEdit due:
  left = 16; top = 16; width = 170
  dateIso = "2026-05-14"
  minDate = "2026-01-01"
  dateFormat = "dd/MM/yyyy"
  onChange: echo "due: ", self.due.dateIso""")
  result["DirectoryEdit"] = ("", """
DirectoryEdit folder:
  left = 16; top = 16; width = 340
  placeholder = "Output folder"
  dialogTitle = "Choose the output folder"
  onChange: echo "folder: ", self.folder.directory""")
  result["FileNameEdit"] = ("", """
FileNameEdit source:
  left = 16; top = 16; width = 340
  placeholder = "Source file"
  filter = "Nim files|nim\nAll files|*"
  onChange: echo "file: ", self.source.fileName""")
  result["FloatSpinEdit"] = ("", """
FloatSpinEdit scale:
  left = 16; top = 16; width = 140
  minValue = 0.25
  maxValue = 4.0
  increment = 0.25
  value = 1.0
  onChange: echo "scale: ", self.scale.value""")
  result["FormStorage"] = ("", """
Panel side:
  caption = "Drag the splitter"
  align = alLeft
  width = 160
Splitter split:
  align = alLeft
CheckBox option:
  caption = "Remember me"
  left = 200; top = 16
init:
  # restores before the form is first shown, saves when it closes
  let storage = newFormStorage(self)
  storage.section = "FormStorageExample"
  storage.onSave = proc(s: FormStorage) =
    s["remember"] = $self.option.checked
  storage.onRestore = proc(s: FormStorage) =
    self.option.checked = s.get("remember") == "true" """)
  result["LinkLabel"] = ("", """
LinkLabel about:
  caption = "Read the <a href=\"https://github.com/Vyrnexis/nimvcl\">documentation</a>."
  left = 16; top = 16
  onLinkClick = proc(sender: Control, href: string) =
    discard Application.openUrl(href)    # opens only when clicked""")
  result["MaskEdit"] = ("", """
MaskEdit phone:
  editMask = "(000) 000-0000;1;_"
  left = 16; top = 16; width = 180
  onChange:
    if self.phone.isComplete: echo "phone: ", self.phone.text""")
  result["Notifier"] = ("", """
Button btn:
  caption = "Notify me"
  left = 16; top = 16; width = 120; height = 32
init:
  let notifier = newNotifier(self)       # connects on the first `notify`
  notifier.onAction = proc(id: uint32, actionKey: string) =
    if actionKey == "open": self.bringToFront()
  self.btn.onClick = proc(sender: Control) =
    if notifier.notify("Export finished", "report.pdf is ready.",
                       actions = [NotifyAction(id: "open", label: "Open")]) == 0:
      showMessage("Notifications are not available here.")""")
  result["PrintDialog"] = ("", """
Button btn:
  caption = "Print..."
  left = 16; top = 16; width = 110; height = 32
init:
  let dialog = newPrintDialog(self)
  dialog.title = "Print the list"
  self.btn.onClick = proc(sender: Control) =
    let printer = newPrinter("Shopping list")
    if not dialog.execute(printer): return
    try:
      printer.beginDoc()
      let page = printer.contentRect
      printer.canvas.drawText("Bread, milk, apples", font(size = 12),
                              page.x, page.y, clBlack)
      printer.endDoc()                   # prints, or writes the PDF file
    except PrintError as e:
      printer.abort()
      showMessage(e.msg)""")
  result["RadioGroup"] = ("", """
RadioGroup mode:
  caption = "Mode"
  left = 16; top = 16; width = 240; height = 110
  columns = 2
  items = @["Fast", "Balanced", "Thorough"]
  itemIndex = 1
  onChange: echo "mode: ", self.mode.items[self.mode.itemIndex]""")
  result["SearchEdit"] = ("", """
SearchEdit search:
  placeholder = "Search fruit"
  left = 16; top = 16; width = 240
  suggestions = @["apple", "apricot", "banana", "cherry"]
  onSearch: echo "search: ", self.search.text     # after a pause, or on Enter""")
  result["Shape"] = ("", """
Shape badge:
  shape = skRoundRect
  left = 16; top = 16; width = 120; height = 80
  fillColor = rgb(59, 130, 246)
  strokeColor = rgb(29, 78, 216)
  strokeWidth = 2
  cornerRadius = 12
  onClick:
    self.badge.shape = if self.badge.shape == skEllipse: skRoundRect else: skEllipse""")
  result["ShortcutEdit"] = ("", """
ShortcutEdit keys:
  shortcut = shortcut("Ctrl+S")
  left = 16; top = 16; width = 200
  requireModifier = true
  onChange: echo "shortcut: ", self.keys.text""")
  result["SimpleChart"] = ("", """
SimpleChart chart:
  title = "Builds per day"
  left = 16; top = 16; width = 400; height = 180
Button kind:
  caption = "Bar / line"
  left = 16; top = 212; width = 110; height = 30
  onClick:
    self.chart.chartKind = if self.chart.chartKind == ckBar: ckLine else: ckBar
init:
  self.chart.addPoint("Mon", 12)
  self.chart.addPoint("Tue", 18)
  self.chart.addPoint("Wed", 9)""")
  result["TaskDialog"] = ("", """
Button btn:
  caption = "Close file..."
  left = 16; top = 16; width = 130; height = 32
init:
  let ask = newTaskDialog(self)
  ask.caption = "Unsaved changes"
  ask.title = "Save the changes to notes.txt?"
  ask.text = "They are lost if you do not save them."
  ask.mainIcon = tdiWarning
  ask.buttons = @["&Save", "Do&n't save"]
  ask.commonButtons = {mbCancel}
  self.btn.onClick = proc(sender: Control) =
    if ask.execute(): echo "button ", ask.buttonIndex""")
  result["TimeEdit"] = ("", """
TimeEdit opens:
  left = 16; top = 16; width = 130
  timeIso = "09:30"
  minTime = "06:00"
  maxTime = "22:00"
  onChange: echo "opens at ", self.opens.timeIso""")
  result["Toast"] = ("", """
Toast toast:
  left = 16; top = 60; width = 320; height = 36
  duration = 3000                        # ms; 0 stays until dismissed
  visible = false
  onDismiss: echo "dismissed"
Button save:
  caption = "Save"
  left = 16; top = 16; width = 90; height = 30
  onClick: self.toast.show("Project saved", tkSuccess)""")
  result["Validator"] = ("", """
Edit email:
  placeholder = "Email address"
  left = 16; top = 16; width = 240
Button ok:
  caption = "OK"
  left = 16; top = 64; width = 90; height = 30
  isDefault = true
  onClick:
    if validateAll(self): showMessage("Thank you")
init:
  let check = newValidator(self, self.email)
  check.required = true
  check.kind = vkEmail
  check.validateOn = voExit              # shows the error when focus leaves""")
  result["ValueListEditor"] = ("", """
ValueListEditor settings:
  left = 16; top = 16; width = 340; height = 180
  strings = @["Host=localhost", "Port=8080", "Mode=fast"]
  keyOptions = {koEdit, koUnique}
  onStringsChange:
    echo self.settings.values["Host"], ":", self.settings.values["Port"]
init:
  self.settings.itemEditors["Mode"] = gekList
  self.settings.itemPickLists["Mode"] = @["fast", "safe", "debug"]""")

proc indentBody(s: string, n: int): string =
  ## Indent every non-blank line by `n` spaces.
  let pad = ' '.repeat(n)
  for line in s.strip(leading = false, trailing = true).strip(chars = {'\n'}).splitLines:
    result.add (if line.len > 0: pad & line else: "") & "\n"

proc dslProgramOf(name: string, ex: Example, d: DslExample): string =
  ## The `form MainForm:` version of `programOf`.
  result = "import nimvcl\n" & extraImport(name) & "\n"
  if d.pre.strip.len > 0:
    result.add d.pre.strip(leading = false, trailing = true).strip(chars = {'\n'}) & "\n\n"
  result.add "form MainForm:\n" &
    "  caption = \"" & name & "\"\n" &
    "  width = " & $ex.w & "; height = " & $ex.h & "\n" &
    indentBody(d.body, 2) & "\n" &
    "Application.run(newMainForm())\n"

# ------------------------------------------------------------ formatting

proc fmtFloat(f: float): string =
  result = formatFloat(f, ffDecimal, 2)
  result.trimZeros()

proc fmtColor(c: Color): string =
  if c.a == 0: return "theme default"
  result = "#" & toHex(int(c.r), 2) & toHex(int(c.g), 2) & toHex(int(c.b), 2)
  if c.a != 255: result.add toHex(int(c.a), 2)

proc fmtValue(p: PropInfo, v: PropValue): string =
  case v.kind
  of pkBool: $v.b
  of pkInt: $v.i
  of pkEnum:
    if v.i >= 0 and v.i < p.enumNames.len: p.enumNames[v.i] else: $v.i
  of pkFloat: fmtFloat(v.f)
  of pkString: "\"" & v.s & "\""
  of pkSet:
    var names: seq[string]
    for i, n in p.enumNames:
      if hasBit(v.bits, i): names.add n
    "{" & names.join(", ") & "}"
  of pkColor: fmtColor(v.color)
  of pkFont:
    let fam = if v.font.family.len == 0: "default family" else: v.font.family
    var s = fam & ", " & fmtFloat(v.font.size) & " px"
    if v.font.style.len > 0:
      var st: seq[string]
      for x in v.font.style: st.add $x
      s.add ", {" & st.join(", ") & "}"
    s
  of pkSpacing:
    fmtFloat(v.spacing.left) & ", " & fmtFloat(v.spacing.top) & ", " &
      fmtFloat(v.spacing.right) & ", " & fmtFloat(v.spacing.bottom)
  of pkConstraints:
    let c = v.cons
    if c.minWidth == 0 and c.minHeight == 0 and c.maxWidth == 0 and c.maxHeight == 0:
      "none"
    else:
      "min " & fmtFloat(c.minWidth) & "x" & fmtFloat(c.minHeight) &
        ", max " & fmtFloat(c.maxWidth) & "x" & fmtFloat(c.maxHeight)
  of pkObject: "nil"
  of pkImage: "nil"
  of pkImages: "[]"
  of pkStrings: (if v.strs.len == 0: "[]" else: $v.strs.len & " lines")
  of pkCollection: "(collection)"
  of pkEvent: "nil"

proc defaultText(ci: ClassInfo, p: PropInfo): string =
  if ci.abstract: return "&mdash;"
  try:
    escHtml(fmtValue(p, ci.defaultOf(p)))
  except CatchableError:
    "&mdash;"

proc typeText(p: PropInfo): string =
  if p.kind == pkCollection and p.coll != nil:
    "collection of " & p.coll.childClass
  elif p.typeName.len > 0: p.typeName
  else: $p.kind

proc catName(c: PropCategory): string =
  case c
  of pcLayout: "Layout"
  of pcAppearance: "Appearance"
  of pcBehaviour: "Behaviour"
  of pcData: "Data"
  of pcEvents: "Events"

proc signature(p: PropInfo): string =
  var parts: seq[string]
  for a in p.params: parts.add a.name & ": " & a.typeName
  result = "proc(" & parts.join(", ") & ")"
  if p.returnType.len > 0: result.add ": " & p.returnType

# ----------------------------------------------------------------- pages

const SiteCss = """
:root {
  --bg: #ffffff; --bg-alt: #f4f6fa; --bg-side: #f0f3f8; --fg: #1b2330;
  --fg-muted: #5d6b82; --border: #d9dfeb; --accent: #1f5fbf; --accent-fg: #ffffff;
  --accent-soft: #e3edfb; --code-bg: #f4f6fa; --thumb-bg: #eef1f7; --shadow: 0 1px 3px rgba(20,30,50,.10);
  --abstract: #8a5a00; --abstract-bg: #fdf1d6;
}
:root[data-theme="dark"] {
  --bg: #12161e; --bg-alt: #1a202b; --bg-side: #161b24; --fg: #e3e8f1;
  --fg-muted: #98a4ba; --border: #2b3445; --accent: #6ea8ff; --accent-fg: #0b1220;
  --accent-soft: #1d2a42; --code-bg: #1a202b; --thumb-bg: #1a202b; --shadow: 0 1px 3px rgba(0,0,0,.5);
  --abstract: #f0c36a; --abstract-bg: #3a2f14;
}
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    --bg: #12161e; --bg-alt: #1a202b; --bg-side: #161b24; --fg: #e3e8f1;
    --fg-muted: #98a4ba; --border: #2b3445; --accent: #6ea8ff; --accent-fg: #0b1220;
    --accent-soft: #1d2a42; --code-bg: #1a202b; --thumb-bg: #1a202b; --shadow: 0 1px 3px rgba(0,0,0,.5);
    --abstract: #f0c36a; --abstract-bg: #3a2f14;
  }
}
* { box-sizing: border-box; }
html { scroll-behavior: smooth; }
body {
  margin: 0; background: var(--bg); color: var(--fg);
  font: 15px/1.55 system-ui, -apple-system, "Segoe UI", Roboto, "Noto Sans", sans-serif;
}
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
code, pre, kbd { font-family: ui-monospace, "SF Mono", "Cascadia Code", Consolas, "DejaVu Sans Mono", monospace; font-size: .92em; }
code { background: var(--code-bg); padding: .1em .35em; border-radius: 4px; }
.on-dark { display: none; }
:root[data-theme="dark"] .on-light { display: none; }
:root[data-theme="dark"] .on-dark { display: block; }
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) .on-light { display: none; }
  :root:not([data-theme="light"]) .on-dark { display: block; }
}

.topbar {
  position: sticky; top: 0; z-index: 20; display: flex; align-items: center; gap: 14px;
  height: 52px; padding: 0 16px; background: var(--accent); color: var(--accent-fg);
}
.topbar a { color: var(--accent-fg); }
.topbar .brand { font-weight: 700; font-size: 1.05rem; letter-spacing: .2px; }
.topbar .brand small { font-weight: 400; opacity: .8; margin-left: 6px; }
.topbar .spacer { flex: 1; }
.topbar button, .topbar .btn {
  border: 1px solid rgba(255,255,255,.55); background: transparent; color: var(--accent-fg);
  padding: 4px 12px; border-radius: 6px; font: inherit; cursor: pointer;
}
.topbar button:hover { background: rgba(255,255,255,.18); }
#navToggle { display: none; }

.layout { display: flex; align-items: flex-start; }
.sidebar {
  position: sticky; top: 52px; flex: 0 0 270px; height: calc(100vh - 52px); overflow-y: auto;
  padding: 14px 12px 40px; background: var(--bg-side); border-right: 1px solid var(--border);
}
.sidebar input[type="search"] {
  width: 100%; padding: 7px 10px; border: 1px solid var(--border); border-radius: 6px;
  background: var(--bg); color: var(--fg); font: inherit;
}
.sidebar h3 {
  margin: 18px 6px 4px; font-size: .74rem; text-transform: uppercase; letter-spacing: .08em;
  color: var(--fg-muted);
}
.sidebar ul { list-style: none; margin: 0; padding: 0; }
.sidebar li a {
  display: block; padding: 3px 8px; border-radius: 5px; color: var(--fg); font-size: .93rem;
}
.sidebar li a:hover { background: var(--accent-soft); text-decoration: none; }
.sidebar li a.current { background: var(--accent); color: var(--accent-fg); font-weight: 600; }
.sidebar li a.abstract { font-style: italic; color: var(--fg-muted); }
.sidebar li a.current.abstract { color: var(--accent-fg); }
.sidebar .none { display: none; padding: 8px; color: var(--fg-muted); }

main { flex: 1; min-width: 0; padding: 24px 32px 80px; max-width: 1100px; }
h1 { margin: 0 0 6px; font-size: 2rem; line-height: 1.2; }
h2 { margin: 34px 0 10px; font-size: 1.3rem; padding-bottom: 6px; border-bottom: 1px solid var(--border); }
h3 { margin: 20px 0 8px; font-size: 1.05rem; }
.lead { color: var(--fg-muted); font-size: 1.05rem; margin: 6px 0 14px; }

.badge {
  display: inline-block; padding: 1px 10px; border-radius: 999px; font-size: .78rem; font-weight: 600;
  background: var(--accent-soft); color: var(--accent); vertical-align: middle; margin-right: 4px;
}
.badge.abstract { background: var(--abstract-bg); color: var(--abstract); }
.badge.muted { background: var(--bg-alt); color: var(--fg-muted); border: 1px solid var(--border); }

.chain { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; margin: 10px 0; }
.chain .sep { color: var(--fg-muted); }
.chain .node { padding: 2px 10px; border-radius: 6px; border: 1px solid var(--border); background: var(--bg-alt); }
.chain .node.current { background: var(--accent); border-color: var(--accent); color: var(--accent-fg); font-weight: 600; }
.chain .node.root { color: var(--fg-muted); border-style: dashed; }

pre {
  position: relative; margin: 10px 0; padding: 14px 16px; overflow-x: auto;
  background: var(--code-bg); border: 1px solid var(--border); border-radius: 8px; line-height: 1.5;
}
pre code { background: none; padding: 0; font-size: .9rem; }
.copy {
  position: absolute; top: 8px; right: 8px; padding: 2px 9px; font: inherit; font-size: .78rem;
  border: 1px solid var(--border); background: var(--bg); color: var(--fg-muted);
  border-radius: 5px; cursor: pointer; opacity: 0; transition: opacity .15s;
}
pre:hover .copy, .copy:focus { opacity: 1; }

/* example block: `form` DSL | Imperative tabs (site.js adds the bar; no JS shows both listings) */
.example { margin: 10px 0; }
.example pre { margin: 0; }
.example:not(.ready) pre + pre { margin-top: 10px; }
.example.ready pre { border-radius: 0 0 8px 8px; }
.example.ready pre[hidden] { display: none; }
.extabs {
  display: flex; align-items: center; gap: 2px; padding: 4px 8px 0;
  background: var(--bg-alt); border: 1px solid var(--border); border-bottom: 0; border-radius: 8px 8px 0 0;
}
.extab {
  padding: 4px 12px 5px; font: inherit; font-size: .84rem; color: var(--fg-muted);
  background: none; border: 0; border-bottom: 2px solid transparent; cursor: pointer;
}
.extab:hover { color: var(--fg); }
.extab[aria-selected="true"] { color: var(--fg); font-weight: 600; border-bottom-color: var(--accent); }
.extab:focus-visible, .extabs .copy:focus-visible { outline: 2px solid var(--accent); outline-offset: -2px; border-radius: 4px; }
.extabs .copy { position: static; margin: 0 0 4px auto; opacity: 1; }

.preview {
  display: inline-block; max-width: 100%; padding: 14px; background: var(--thumb-bg);
  border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow);
}
.preview img { max-width: 100%; height: auto; border-radius: 4px; }
.note { color: var(--fg-muted); font-size: .9rem; margin: 6px 0 0; }

table { width: 100%; border-collapse: collapse; margin: 8px 0 14px; font-size: .93rem; }
th, td { text-align: left; padding: 6px 10px; border-bottom: 1px solid var(--border); vertical-align: top; }
th { background: var(--bg-alt); font-size: .78rem; text-transform: uppercase; letter-spacing: .05em; color: var(--fg-muted); }
td.name { font-weight: 600; white-space: nowrap; }
td.def { color: var(--fg-muted); }
.tablewrap { overflow-x: auto; }
details { margin: 10px 0; border: 1px solid var(--border); border-radius: 8px; background: var(--bg); }
details > summary { cursor: pointer; padding: 8px 14px; font-weight: 600; background: var(--bg-alt); border-radius: 8px; }
details[open] > summary { border-bottom: 1px solid var(--border); border-radius: 8px 8px 0 0; }
details > .tablewrap { padding: 4px 10px; }
.empty { color: var(--fg-muted); font-style: italic; margin: 6px 0; }
.kids a { margin-right: 10px; }

.hero { padding: 6px 0 10px; }
.hero h1 { font-size: 2.3rem; }
.search-big {
  width: 100%; max-width: 560px; padding: 11px 14px; font: inherit; font-size: 1.05rem;
  border: 1px solid var(--border); border-radius: 10px; background: var(--bg); color: var(--fg);
}
.catsec { margin-top: 30px; }
.catsec > p { color: var(--fg-muted); margin: 0 0 10px; }
.grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(230px, 1fr)); gap: 14px; }
.card {
  display: flex; flex-direction: column; border: 1px solid var(--border); border-radius: 10px;
  background: var(--bg); overflow: hidden; color: var(--fg); box-shadow: var(--shadow);
  transition: transform .12s, border-color .12s;
}
.card:hover { transform: translateY(-2px); border-color: var(--accent); text-decoration: none; }
.card .thumb {
  height: 112px; display: flex; align-items: center; justify-content: center;
  background: var(--thumb-bg); padding: 8px; overflow: hidden;
}
.card .thumb img { max-width: 100%; max-height: 96px; width: auto; height: auto; }
.card .thumb .glyph { font-size: .85rem; color: var(--fg-muted); border: 1px dashed var(--border); padding: 6px 12px; border-radius: 8px; }
.card .meta { padding: 10px 12px 12px; }
.card .meta strong { display: block; font-size: 1rem; }
.card .meta span { display: block; color: var(--fg-muted); font-size: .86rem; line-height: 1.4; margin-top: 2px; }
footer { margin-top: 50px; padding-top: 14px; border-top: 1px solid var(--border); color: var(--fg-muted); font-size: .86rem; }

@media (max-width: 860px) {
  #navToggle { display: inline-block; }
  .sidebar {
    position: fixed; top: 52px; left: 0; z-index: 15; width: 280px; max-width: 86vw;
    transform: translateX(-100%); transition: transform .18s;
  }
  body.nav-open .sidebar { transform: none; box-shadow: 0 0 30px rgba(0,0,0,.35); }
  main { padding: 18px 16px 60px; }
  h1 { font-size: 1.6rem; }
}
"""

const SiteJs = """
(function () {
  var root = document.documentElement;
  var KEY = "nimvcl-docs-theme";
  function stored() { try { return localStorage.getItem(KEY); } catch (e) { return null; } }
  function remember(v) { try { localStorage.setItem(KEY, v); } catch (e) {} }
  function systemDark() {
    return !!(window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches);
  }
  function effective() {
    var t = root.getAttribute("data-theme");
    return t ? t : (systemDark() ? "dark" : "light");
  }
  var saved = stored();
  if (saved === "light" || saved === "dark") root.setAttribute("data-theme", saved);

  function label(btn) {
    btn.textContent = effective() === "dark" ? "☀ Light" : "☾ Dark";
  }

  document.addEventListener("DOMContentLoaded", function () {
    var btn = document.getElementById("themeToggle");
    if (btn) {
      label(btn);
      btn.addEventListener("click", function () {
        var next = effective() === "dark" ? "light" : "dark";
        root.setAttribute("data-theme", next);
        remember(next);
        label(btn);
      });
    }

    var nav = document.getElementById("navToggle");
    if (nav) nav.addEventListener("click", function () { document.body.classList.toggle("nav-open"); });

    // live filter: sidebar entries and index cards
    function filter(q) {
      q = q.trim().toLowerCase();
      var anyTotal = false;
      document.querySelectorAll("[data-filter-group]").forEach(function (group) {
        var any = false;
        group.querySelectorAll("[data-search]").forEach(function (el) {
          var hit = q === "" || el.getAttribute("data-search").indexOf(q) !== -1;
          el.style.display = hit ? "" : "none";
          if (hit) any = true;
        });
        group.style.display = any ? "" : "none";
        if (any) anyTotal = true;
      });
      document.querySelectorAll(".none").forEach(function (el) {
        el.style.display = anyTotal ? "none" : "block";
      });
    }
    document.querySelectorAll("input[data-filter]").forEach(function (input) {
      input.addEventListener("input", function () {
        filter(input.value);
        document.querySelectorAll("input[data-filter]").forEach(function (o) {
          if (o !== input) o.value = input.value;
        });
      });
    });
    document.addEventListener("keydown", function (e) {
      if (e.key === "/" && !/input|textarea/i.test((document.activeElement || {}).tagName || "")) {
        var f = document.querySelector("input[data-filter]");
        if (f) { e.preventDefault(); f.focus(); }
      }
    });

    // copy buttons: on plain code blocks, and in the tab bar of an example
    function copyText(text, b) {
      function done() { b.textContent = "Copied"; setTimeout(function () { b.textContent = "Copy"; }, 1400); }
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done, function () {});
      } else {
        var ta = document.createElement("textarea");
        ta.value = text; document.body.appendChild(ta); ta.select();
        try { document.execCommand("copy"); done(); } catch (e) {}
        document.body.removeChild(ta);
      }
    }
    function codeOf(pre) {
      var code = pre.querySelector("code");
      return code ? code.textContent : pre.textContent;
    }
    function copyButton() {
      var b = document.createElement("button");
      b.className = "copy"; b.type = "button"; b.textContent = "Copy";
      return b;
    }
    document.querySelectorAll("pre").forEach(function (pre) {
      if (pre.closest(".example")) return;
      var b = copyButton();
      b.addEventListener("click", function () { copyText(codeOf(pre), b); });
      pre.appendChild(b);
    });

    // example tabs: `form` DSL | Imperative, the choice is remembered
    var styleKey = "nimvcl-example-style";
    function savedStyle() {
      try { if (localStorage.getItem(styleKey) === "imperative") return "imperative"; } catch (e) {}
      return "dsl";
    }
    var examples = [];
    document.querySelectorAll(".example").forEach(function (box) {
      var pres = {};
      box.querySelectorAll("pre[data-style]").forEach(function (p) { pres[p.getAttribute("data-style")] = p; });
      if (!pres.dsl || !pres.imperative) return;
      var bar = document.createElement("div");
      bar.className = "extabs"; bar.setAttribute("role", "tablist");
      var tabs = {};
      [["dsl", "form DSL"], ["imperative", "Imperative"]].forEach(function (t) {
        var tab = document.createElement("button");
        tab.className = "extab"; tab.type = "button"; tab.setAttribute("role", "tab");
        tab.textContent = t[1];
        tab.addEventListener("click", function () { choose(t[0], true); });
        tab.addEventListener("keydown", function (e) {
          if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
            e.preventDefault(); choose(t[0] === "dsl" ? "imperative" : "dsl", true);
            tabs[current()].focus();
          }
        });
        tabs[t[0]] = tab; bar.appendChild(tab);
      });
      var cp = copyButton();
      cp.addEventListener("click", function () { copyText(codeOf(pres[current()]), cp); });
      bar.appendChild(cp);
      box.insertBefore(bar, box.firstChild);
      box.classList.add("ready");
      function current() { return pres.dsl.hidden ? "imperative" : "dsl"; }
      function show(style) {
        ["dsl", "imperative"].forEach(function (k) {
          pres[k].hidden = k !== style;
          tabs[k].setAttribute("aria-selected", k === style ? "true" : "false");
          tabs[k].tabIndex = k === style ? 0 : -1;
        });
      }
      examples.push(show);
      show(savedStyle());
    });
    function choose(style, save) {
      examples.forEach(function (show) { show(style); });
      if (save) { try { localStorage.setItem(styleKey, style); } catch (e) {} }
    }
  });
})();
"""

type
  Site = object
    version: string
    classes: seq[ClassInfo]
    shots: seq[string]            ## classes with a screenshot of their own
    byCat: array[6, seq[ClassInfo]]

proc hasShot(s: Site, name: string): bool = name in s.shots

proc shotOwner(s: Site, name: string): string =
  ## Name whose screenshot shows `name`, "" when there is none.
  if s.hasShot(name): return name
  let h = hostOf(name)
  if h.len > 0 and s.hasShot(h): return h

proc descOf(name: string): string = Descriptions.getOrDefault(name, "")

proc classLink(name, prefix: string): string =
  ## Link to a class page; `prefix` is "components/" from the index page and
  ## "" from another class page.
  "<a href=\"" & prefix & name & ".html\"><code>" & escHtml(name) & "</code></a>"

proc navHtml(s: Site, current, prefix: string): string =
  ## `prefix` is "components/" on the index page and "" on a class page.
  result = "<aside class=\"sidebar\" id=\"sidebar\">\n" &
    "<input type=\"search\" data-filter placeholder=\"Filter components  ( / )\" " &
    "aria-label=\"Filter components\" autocomplete=\"off\">\n"
  for i, c in Cats:
    if s.byCat[i].len == 0: continue
    result.add "<div data-filter-group>\n<h3>" & escHtml(c.title) & "</h3>\n<ul>\n"
    for ci in s.byCat[i]:
      var cls = ""
      if ci.name == current: cls.add "current"
      if ci.abstract: cls.add (if cls.len > 0: " abstract" else: "abstract")
      result.add "<li data-search=\"" & escHtml(ci.name.toLowerAscii & " " & c.title.toLowerAscii) &
        "\"><a href=\"" & prefix & escHtml(ci.name) & ".html\"" &
        (if cls.len > 0: " class=\"" & cls & "\"" else: "") & ">" &
        escHtml(ci.name) & "</a></li>\n"
    result.add "</ul>\n</div>\n"
  result.add "<p class=\"none\">No component matches.</p>\n</aside>\n"

proc pageHtml(s: Site, title, rootPrefix, current, navPrefix, body: string): string =
  ## `rootPrefix` is "" on the index and "../" on a class page.
  result = "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n" &
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n" &
    "<title>" & escHtml(title) & "</title>\n" &
    "<link rel=\"stylesheet\" href=\"" & rootPrefix & "style.css\">\n" &
    "<script src=\"" & rootPrefix & "site.js\"></script>\n</head>\n<body>\n" &
    "<header class=\"topbar\">\n" &
    "<button id=\"navToggle\" type=\"button\" aria-label=\"Toggle navigation\">&#9776;</button>\n" &
    "<a class=\"brand\" href=\"" & rootPrefix & "index.html\">nimvcl<small>Component Reference &middot; v" &
    escHtml(s.version) & "</small></a>\n<span class=\"spacer\"></span>\n" &
    "<a class=\"btn\" href=\"" & RepoUrl & "\">GitHub</a>\n" &
    "<button id=\"themeToggle\" type=\"button\" aria-label=\"Switch between light and dark theme\">Theme</button>\n" &
    "</header>\n<div class=\"layout\">\n" &
    navHtml(s, current, navPrefix) &
    "<main>\n" & body &
    "<footer>nimvcl " & escHtml(s.version) & " &middot; generated by <code>nimble gendocs</code> from the property registry &middot; " &
    "<a href=\"" & RepoUrl & "\">Source on GitHub</a></footer>\n</main>\n</div>\n</body>\n</html>\n"

proc shotImgs(name, prefix: string, w = 0, h = 0): string =
  ## The light and the dark screenshot; the site theme shows one of them.
  let dims = if w > 0: " width=\"" & $w & "\" height=\"" & $h & "\"" else: ""
  "<img class=\"on-light\" src=\"" & prefix & "img/" & name & "-light.png\" alt=\"" &
    escHtml(name) & " (light theme)\"" & dims & " loading=\"lazy\">" &
  "<img class=\"on-dark\" src=\"" & prefix & "img/" & name & "-dark.png\" alt=\"" &
    escHtml(name) & " (dark theme)\"" & dims & " loading=\"lazy\">"

proc indexHtml(s: Site): string =
  var body = "<section class=\"hero\">\n<h1>nimvcl Component Reference</h1>\n" &
    "<p class=\"lead\">Every registered class of nimvcl " & escHtml(s.version) &
    ": a Delphi VCL-style UI library for Nim, drawn with SDL3. " & $s.classes.len &
    " classes, each with live light and dark screenshots, properties, events and a copy-pasteable example.</p>\n" &
    "<input class=\"search-big\" type=\"search\" data-filter placeholder=\"Search components  ( / )\" " &
    "aria-label=\"Search components\" autocomplete=\"off\">\n</section>\n"
  for i, c in Cats:
    if s.byCat[i].len == 0: continue
    body.add "<section class=\"catsec\" data-filter-group>\n<h2>" & escHtml(c.title) & "</h2>\n<p>" &
      escHtml(c.blurb) & "</p>\n<div class=\"grid\">\n"
    for ci in s.byCat[i]:
      let owner = s.shotOwner(ci.name)
      let thumb =
        if owner.len > 0: shotImgs(owner, "")
        else: "<span class=\"glyph\">" & (if ci.abstract: "abstract class" else: "non-visual") & "</span>"
      body.add "<a class=\"card\" href=\"components/" & escHtml(ci.name) & ".html\" data-search=\"" &
        escHtml(ci.name.toLowerAscii & " " & descOf(ci.name).toLowerAscii) & "\">" &
        "<div class=\"thumb\">" & thumb & "</div><div class=\"meta\"><strong>" & escHtml(ci.name) &
        "</strong><span>" & escHtml(descOf(ci.name)) & "</span></div></a>\n"
    body.add "</div>\n</section>\n"
  body.add "<p class=\"none\">No component matches.</p>\n"
  body.add "<section class=\"catsec\"><h2>Getting started</h2>\n<p>Install with <code>nimble install nimvcl</code>, " &
    "then <code>import nimvcl</code>. See the <a href=\"" & RepoUrl & "#readme\">README</a> and the " &
    "<a href=\"" & RepoUrl & "/tree/main/docs\">guides</a>. Published at <a href=\"" & SiteUrl & "\">" &
    SiteUrl & "</a>; build it locally with <code>nimble gendocs</code>.</p></section>\n"
  pageHtml(s, "nimvcl Component Reference", "", "", "components/", body)

proc propTable(owner: ClassInfo, props: seq[PropInfo], showFrom: bool): string =
  result = "<div class=\"tablewrap\"><table>\n<thead><tr><th>Name</th><th>Type</th><th>Category</th><th>Default</th>" &
    (if showFrom: "<th>Declared in</th>" else: "") & "</tr></thead>\n<tbody>\n"
  for p in props:
    result.add "<tr><td class=\"name\"><code>" & escHtml(p.name) & "</code></td><td><code>" &
      escHtml(typeText(p)) & "</code></td><td>" & catName(p.category) & "</td><td class=\"def\">" &
      (let d = defaultText(owner, p); if d == "&mdash;": d else: "<code>" & d & "</code>") & "</td>"
    if showFrom:
      result.add "<td>" & classLink(p.declaredIn.name, "") & "</td>"
    result.add "</tr>\n"
  result.add "</tbody></table></div>\n"

proc eventTable(props: seq[PropInfo], showFrom: bool): string =
  result = "<div class=\"tablewrap\"><table>\n<thead><tr><th>Name</th><th>Type</th><th>Signature</th>" &
    (if showFrom: "<th>Declared in</th>" else: "") & "</tr></thead>\n<tbody>\n"
  for p in props:
    result.add "<tr><td class=\"name\"><code>" & escHtml(p.name) & "</code></td><td><code>" &
      escHtml(p.typeName) & "</code></td><td><code>" & escHtml(signature(p)) & "</code></td>"
    if showFrom:
      result.add "<td>" & classLink(p.declaredIn.name, "") & "</td>"
    result.add "</tr>\n"
  result.add "</tbody></table></div>\n"

proc section(title, content: string): string =
  "<h2>" & title & "</h2>\n" & content

proc exampleHtml(name: string, ex: Example, d: DslExample): string =
  ## The example block: a `form` DSL and an imperative listing behind a tab bar
  ## (site.js adds the buttons; without it both listings are shown).
  let imp = "<pre data-style=\"imperative\"><code class=\"language-nim\">" &
    escHtml(programOf(name, ex)) & "</code></pre>\n"
  "<div class=\"example\">\n<pre data-style=\"dsl\"><code class=\"language-nim\">" &
    escHtml(dslProgramOf(name, ex, d)) & "</code></pre>\n" & imp & "</div>\n"

proc classHtml(s: Site, ci: ClassInfo, examples: Table[string, Example],
               dslExamples: Table[string, DslExample]): string =
  let cat = Cats[catIndex(categoryOf(ci))]
  var chain: seq[ClassInfo]
  var c = ci
  while c != nil:
    chain.add c
    c = c.parent
  chain.reverse()

  var body = "<h1>" & escHtml(ci.name) & "</h1>\n<p>" &
    "<span class=\"badge\">" & escHtml(cat.title) & "</span>" &
    (if ci.abstract: "<span class=\"badge abstract\">abstract</span>" else: "") &
    (if ci.nimType != ci.name: "<span class=\"badge muted\">Nim type " & escHtml(ci.nimType) & "</span>" else: "") &
    "</p>\n"
  if descOf(ci.name).len > 0:
    body.add "<p class=\"lead\">" & escHtml(descOf(ci.name)) & "</p>\n"

  # import and inheritance
  let m = moduleOf(ci.name)
  let imp =
    if ci.name in OutsideUmbrella: "import nimvcl\nimport " & m & "   # not part of `import nimvcl`"
    else: "import nimvcl\n# or only the module that declares it:\nimport " & m
  body.add "<pre><code>" & escHtml(imp) & "</code></pre>\n"
  body.add "<div class=\"chain\" aria-label=\"Inheritance chain\"><span class=\"node root\" " &
    "title=\"every registered object is an Obj (RootRef)\">Obj</span>"
  for k in chain:
    body.add "<span class=\"sep\">&rarr;</span>"
    if k == ci: body.add "<span class=\"node current\">" & escHtml(k.name) & "</span>"
    else: body.add "<a class=\"node\" href=\"" & escHtml(k.name) & ".html\">" & escHtml(k.name) & "</a>"
  body.add "</div>\n"

  # preview
  let owner = s.shotOwner(ci.name)
  var pv = ""
  if owner.len > 0:
    let w = 420
    let h = if isLarge(owner): 220 else: 120
    pv = "<div class=\"preview\">" & shotImgs(owner, "../", w, h) & "</div>\n"
    if owner != ci.name:
      pv.add "<p class=\"note\">Shown inside a " & classLink(owner, "") & ".</p>\n"
    else:
      pv.add "<p class=\"note\">Rendered live by nimvcl in the current theme; use the theme button in the top bar to switch.</p>\n"
  elif ci.abstract:
    pv = "<p class=\"empty\">Abstract class: it cannot be created, so it has no preview of its own.</p>\n"
  else:
    pv = "<p class=\"empty\">A non-visual component: it has no surface of its own to preview.</p>\n"
  body.add section("Preview", pv)

  # example
  body.add section("Example", exampleHtml(ci.name, examples[ci.name], dslExamples[ci.name]))

  # properties
  var declared, inherited, devents, ievents: seq[PropInfo]
  for p in ci.propsOf:
    if p.kind == pkEvent:
      if p.declaredIn == ci: devents.add p else: ievents.add p
    else:
      if p.declaredIn == ci: declared.add p else: inherited.add p
  var props = ""
  if declared.len > 0:
    props.add "<h3>Declared properties</h3>\n" & propTable(ci, declared, false)
  else:
    props.add "<h3>Declared properties</h3>\n<p class=\"empty\">None: " &
      escHtml(ci.name) & " adds no properties of its own.</p>\n"
  if inherited.len > 0:
    props.add "<details><summary>Inherited properties (" & $inherited.len & ")</summary>\n" &
      propTable(ci, inherited, true) & "</details>\n"
  body.add section("Properties", props)

  var evs = ""
  if devents.len > 0:
    evs.add "<h3>Declared events</h3>\n" & eventTable(devents, false)
  else:
    evs.add "<h3>Declared events</h3>\n<p class=\"empty\">None: " & escHtml(ci.name) &
      " adds no events of its own.</p>\n"
  if ievents.len > 0:
    evs.add "<details><summary>Inherited events (" & $ievents.len & ")</summary>\n" &
      eventTable(ievents, true) & "</details>\n"
  body.add section("Events", evs)

  # descendants
  var kids: seq[string]
  for k in s.classes:
    if k.parent == ci: kids.add k.name
  if kids.len > 0:
    kids.sort(ciLess)
    var links: seq[string]
    for k in kids: links.add classLink(k, "")
    body.add section("Descendants", "<p class=\"kids\">" & links.join(" ") & "</p>\n")

  pageHtml(s, ci.name & " - nimvcl Component Reference", "../", ci.name, "", body)

# ----------------------------------------------------------- completeness

proc classProblems(classes: seq[ClassInfo], examples: Table[string, Example],
                   dslExamples: Table[string, DslExample]): seq[string] =
  ## What a class still lacks. A newly registered class fails the build until
  ## it is described, placed, and has both examples.
  result = @[]
  var names: seq[string] = @[]
  for ci in classes:
    names.add ci.name
    if descOf(ci.name).len == 0: result.add ci.name & ": no description"
    if moduleOf(ci.name).len == 0: result.add ci.name & ": no module"
    if categoryOf(ci).len == 0: result.add ci.name & ": no category"
    if ci.name notin examples: result.add ci.name & ": no imperative example"
    if ci.name notin dslExamples: result.add ci.name & ": no DSL example"
  for name in examples.keys:
    if name notin names: result.add name & ": imperative example of an unknown class"
  for name in dslExamples.keys:
    if name notin names: result.add name & ": DSL example of an unknown class"

proc previewProblems(s: Site): seq[string] =
  result = @[]
  for ci in s.classes:
    # a PopupMenu is a Control only so that it can own items: nothing to show
    if not ci.abstract and ci.isA(classByName("Control")) and ci.name != "PopupMenu" and
       s.shotOwner(ci.name).len == 0:
      result.add ci.name & ": visual class without a preview"

proc linkProblems(outDir: string, classes: seq[ClassInfo]): seq[string] =
  ## Relative `href`s and `src`s of the generated pages that lead nowhere.
  result = @[]
  var pages = @[outDir / "index.html"]
  for ci in classes: pages.add outDir / "components" / (ci.name & ".html")
  for page in pages:
    let html = readFile(page)
    for attr in ["href=\"", "src=\""]:
      var i = html.find(attr)
      while i >= 0:
        let start = i + attr.len
        let stop = html.find('"', start)
        let target = html[start ..< stop].split('#')[0]
        if target.len > 0 and "://" notin target and
           not fileExists(page.parentDir / target):
          result.add page.relativePath(outDir) & ": broken link " & target
        i = html.find(attr, stop)

# ------------------------------------------------------------------ output

const
  OwnMark = ".nimvcl-gendocs"
  Footer = "generated by <code>nimble gendocs</code>"

proc prepareOutDir(dir: string) =
  ## `--out` can name anything, so nothing is removed as a whole: only the
  ## pages and screenshots of an earlier run, and only where one left its mark.
  if dir.len == 0: quit "--out: needs a directory"
  for path in [dir, dir / OwnMark, dir / "index.html", dir / "site.js",
               dir / "style.css", dir / "components", dir / "img"]:
    if symlinkExists(path): quit "refusing to write through link " & path
  if dirExists(dir):
    var empty = true
    for _ in walkDir(dir):
      empty = false
      break
    let index = dir / "index.html"
    # sites written before the mark existed are known by their footer
    let ours = fileExists(dir / OwnMark) or
      (fileExists(index) and Footer in readFile(index))
    if not empty and not ours:
      quit "refusing to write into " & dir & ": it is not empty and gendocs did not make it"
  createDir(dir / "components")
  createDir(dir / "img")
  # Treat the user's path literally, even if it contains glob characters.
  for folder in ["components", "img"]:
    for kind, path in walkDir(dir / folder):
      if kind in {pcLinkToFile, pcLinkToDir}: quit "refusing to write through link " & path
  writeFile(dir / OwnMark, "")
  for kind, page in walkDir(dir / "components"):
    if kind == pcFile and page.endsWith(".html") and Footer in readFile(page):
      let name = splitFile(page).name
      removeFile(page)
      for suffix in ["-light.png", "-dark.png"]:
        removeFile(dir / "img" / (name & suffix))

# ------------------------------------------------------------------ main

proc main() =
  var outDir = "build/docs_site"
  var examplesDir = ""
  for kind, key, val in getopt():
    if kind in {cmdLongOption, cmdShortOption}:
      case key
      of "out": outDir = val
      of "examples": examplesDir = val
      else: quit "unknown option: --" & key & "\nusage: gendocs [--out:<dir>] [--examples:<dir>]"

  # headless: no real window is needed
  if getEnv("SDL_VIDEO_DRIVER").len == 0: putEnv("SDL_VIDEO_DRIVER", "offscreen")
  if getEnv("SDL_RENDER_DRIVER").len == 0: putEnv("SDL_RENDER_DRIVER", "software")
  Application.init()
  dateSettings = englishDateSettings()
  Application.forceScale = ShotScale
  # the standard classes register themselves when `dsl/props_std` is imported

  var site = Site(version: readVersion(), classes: allClasses())
  site.classes.sort(proc(a, b: ClassInfo): int = ciLess(a.name, b.name))
  for ci in site.classes:
    site.byCat[catIndex(categoryOf(ci))].add ci

  let examples = exampleTable()
  let dslExamples = dslTable()
  var problems = classProblems(site.classes, examples, dslExamples)
  if problems.len > 0:
    quit "incomplete reference:\n  " & problems.join("\n  ")
  prepareOutDir(outDir)
  site.shots = takeShots(outDir, site.classes, problems)
  problems.add previewProblems(site)
  writeFile(outDir / "style.css", SiteCss)
  writeFile(outDir / "site.js", SiteJs)
  writeFile(outDir / "index.html", indexHtml(site))
  for ci in site.classes:
    writeFile(outDir / "components" / (ci.name & ".html"), classHtml(site, ci, examples, dslExamples))

  problems.add linkProblems(outDir, site.classes)
  if examplesDir.len > 0:
    createDir(examplesDir)
    for ci in site.classes:
      let ex = examples[ci.name]
      writeFile(examplesDir / (ci.name & "_dsl.nim"), dslProgramOf(ci.name, ex, dslExamples[ci.name]))
      writeFile(examplesDir / (ci.name & "_imp.nim"), programOf(ci.name, ex))
      # the class page says this module declares the class
      writeFile(examplesDir / (ci.name & "_mod.nim"),
        "import " & moduleOf(ci.name) & "\n" &
        "when not declared(" & ci.nimType & "):\n" &
        "  {.error: \"" & moduleOf(ci.name) & " does not declare " & ci.nimType & "\".}\n")
  Application.shutdown()
  if problems.len > 0:
    quit "incomplete reference:\n  " & problems.join("\n  ")
  echo "nimvcl ", site.version, ": ", site.classes.len, " class pages, ",
       site.shots.len, " previews (", site.shots.len * 2, " PNGs) -> ", outDir

main()
