## Registers the stock controls and components with the property registry
## (`props.nim`): every public control with its designer properties and events.
## Importing this module is enough; `nfm.nim` and the object inspector import it.
##
## Dock sites store their panels, while runtime layouts use saveLayout.
## ObjectInspector registers itself when its module is imported.
##
## Item data is stored as string lists:
##
## * `TreeView.items` is an indented outline (two spaces per level),
##   `ListView.items` has one line per item, both with the sub-items separated by
##   tabs, `StringGrid.cells` one line per row with its cells separated by tabs.
## * `ListView` and `TreeView` add `itemImages` (the image index of each item,
##   in order; `TreeView` also `itemSelectedImages`) and `checkedItems` (the
##   indexes of the checked items), applied after `items`. They are hidden in
##   the object inspector: the items editor sets them with `items`.
## * `DrawGrid.colWidths` / `rowHeights` are comma-separated sizes
##   ("64, 120, 64"), empty while every size is the default;
##   `StringGrid.colAlignments` is written the same way ("taLeft, taRight").

import std/[strutils, unicode]
import ../graphics/[color, font, image, canvas]
import ../core/[types, component, control, form, timer, datamodule]
import ../controls/[common, label, linklabel, button, checkbox, radiobutton, panel, paintbox,
                    bevel, imagectl, edit, frame, scrollbar, scrolling, scrollbox,
                    listbox, menus, progressbar, trackbar, rangeslider, validator, datasource, spinedit, splitter,
                    statusbar, toolbar, pagecontrol, flowpanel, memo, combobox,
                    imagelist, treeview, listview, shellviews, grids, valuelist, actions, codeedit,
                    codemodel, toggleswitch, segmentedcontrol, richview,
                    colordialog, fontdialog, dialogs, taskdialog, printer, formstorage, trayicon, notifier, docking, diffview, findbar,
                    checklistbox, pathedit, searchedit, shortcutedit, maskedit, calendar, collapsible, feedback, shapes]
import ./props
export props

# ------------------------------------------------------ accessor helpers

proc getItems(c: ListBox): seq[string] =
  for s in c.items: result.add s
proc setItems(c: ListBox, v: seq[string]) = c.items = v
proc getItems(c: ComboBox): seq[string] =
  for s in c.items: result.add s
proc setItems(c: ComboBox, v: seq[string]) = c.items = v
proc getItems(c: SegmentedControl): seq[string] = c.items
proc setItems(c: SegmentedControl, v: seq[string]) = c.items = v
proc getTabs(c: TabControl): seq[string] = c.tabs
proc setTabs(c: TabControl, v: seq[string]) = c.tabs = v
proc getLvItems(c: ListView): seq[string] = c.itemLines
proc setLvItems(c: ListView, v: seq[string]) = c.itemLines = v
proc getTvItems(c: TreeView): seq[string] = c.nodeLines
proc setTvItems(c: TreeView, v: seq[string]) = c.nodeLines = v
proc getLvImages(c: ListView): seq[string] = c.itemImages
proc setLvImages(c: ListView, v: seq[string]) = c.itemImages = v
proc getLvChecked(c: ListView): seq[string] = c.checkedItems
proc setLvChecked(c: ListView, v: seq[string]) = c.checkedItems = v
proc getTvImages(c: TreeView): seq[string] = c.itemImages
proc setTvImages(c: TreeView, v: seq[string]) = c.itemImages = v
proc getTvSelImages(c: TreeView): seq[string] = c.itemSelectedImages
proc setTvSelImages(c: TreeView, v: seq[string]) = c.itemSelectedImages = v
proc getTvChecked(c: TreeView): seq[string] = c.checkedItems
proc setTvChecked(c: TreeView, v: seq[string]) = c.checkedItems = v
proc getCells(g: StringGrid): seq[string] = g.cellLines
proc setCells(g: StringGrid, v: seq[string]) = g.cellLines = v
proc getColWidths(g: DrawGrid): string = g.colWidthsText
proc setColWidths(g: DrawGrid, v: string) = g.colWidthsText = v
proc getRowHeights(g: DrawGrid): string = g.rowHeightsText
proc setRowHeights(g: DrawGrid, v: string) = g.rowHeightsText = v
proc getColAlignments(g: StringGrid): string = g.colAlignmentsText
proc setColAlignments(g: StringGrid, v: string) = g.colAlignmentsText = v
proc getColEditors(g: DrawGrid): string = g.colEditorsText
proc setColEditors(g: DrawGrid, v: string) = g.colEditorsText = v
proc getColPickLists(g: DrawGrid): seq[string] = g.colPickListsLines
proc setColPickLists(g: DrawGrid, v: seq[string]) = g.colPickListsLines = v
proc getCount(c: ListBox): int = c.virtualCount
proc setCount(c: ListBox, v: int) = c.count = v
proc getPasswordChar(e: Edit): string = e.passwordCharText
proc setPasswordChar(e: Edit, v: string) = e.passwordChar = v
proc getLines(m: Memo): seq[string] = m.text.splitLines
proc setLines(m: Memo, v: seq[string]) = m.text = v.join("\n")

proc getCols(g: GridPanel): string = gridSizesToText(g.columns)
proc setCols(g: GridPanel, v: string) = g.columns = parseGridSizes(v)
proc getRows(g: GridPanel): string = gridSizesToText(g.rows)
proc setRows(g: GridPanel, v: string) = g.rows = parseGridSizes(v)

proc getShortcut(c: ShortcutEdit): string = $c.shortcut
proc setShortcut(c: ShortcutEdit, v: string) = c.shortcut = shortcut(v)
proc getShortcut(m: MenuItem): string = $m.shortcut
proc setShortcut(m: MenuItem, v: string) = m.shortcut = shortcut(v)
proc getShortcut(a: Action): string = $a.shortcut
proc setShortcut(a: Action, v: string) = a.shortcut = shortcut(v)
proc getSecondary(a: Action): seq[string] =
  for sc in a.secondaryShortcuts: result.add $sc
proc setSecondary(a: Action, v: seq[string]) =
  var l: seq[Shortcut]
  for t in v:
    let sc = shortcut(t)
    if sc.isSet: l.add sc
  a.secondaryShortcuts = l

proc scrollKids(c: ScrollingControl): seq[Obj] =
  for ch in c.children:
    if Control(ch) != Control(c.hScrollBar) and Control(ch) != Control(c.vScrollBar):
      result.add Obj(ch)

proc menuKids(root: MenuItem): seq[Obj] =
  for it in root: result.add Obj(it)

proc attachMenuItem(parent, child: Obj) =
  let it = MenuItem(child)
  if parent of MenuItem: MenuItem(parent).add it
  elif parent of MainMenu: MainMenu(parent).add it
  elif parent of PopupMenu: PopupMenu(parent).add it
  else: raise newException(PropError, "a menu item needs a menu or a menu item as parent")

proc newPanelOf(parent: Obj): StatusPanel =
  if parent == nil or not (parent of StatusBar):
    raise newException(PropError, "a status panel needs a StatusBar as parent")
  StatusBar(parent).addPanel()

proc newColumnOf(parent: Obj): ListColumn =
  if parent == nil or not (parent of ListView):
    raise newException(PropError, "a list column needs a ListView as parent")
  ListView(parent).columns.add()

proc newTreeColumnOf(parent: Obj): TreeColumn =
  if parent == nil or not (parent of TreeView):
    raise newException(PropError, "a tree column needs a TreeView as parent")
  TreeView(parent).columns.add()

proc newActionOf(owner: Component, parent: Obj): Action =
  if parent != nil and parent of ActionList: newAction(ActionList(parent))
  else: newAction(owner)

proc actionKids(l: ActionList): seq[Obj] =
  for a in l.components:
    if a of Action: result.add Obj(a)

proc columnKids(lv: ListView): seq[Obj] =
  for c in lv.columns: result.add Obj(c)

proc treeColumnKids(tv: TreeView): seq[Obj] =
  result = @[]
  for c in tv.columns: result.add Obj(c)

# ----------------------------------------------------------------- base

registerClass(Component, parent = nil, abstract = true):
  category Behaviour:
    name: string
    tag: int

registerClass(Control, parent = Component, abstract = true):
  category Layout:
    left: float32
    top: float32
    width: float32
    height: float32
    align: Align
    anchors: Anchors
    anchorLeftControl: Control
    anchorLeftSide: AnchorSideRef
    anchorLeftSpace: float32
    anchorTopControl: Control
    anchorTopSide: AnchorSideRef
    anchorTopSpace: float32
    anchorRightControl: Control
    anchorRightSide: AnchorSideRef
    anchorRightSpace: float32
    anchorBottomControl: Control
    anchorBottomSide: AnchorSideRef
    anchorBottomSpace: float32
    gridRow: int
    gridColumn: int
    gridRowSpan: int
    gridColumnSpan: int
    margins: Spacing
    constraints: SizeConstraints
    autoSize: bool
  category Appearance:
    font: FontSpec
    parentFont: bool
    color: Color
    parentColor: bool
    cursor: Cursor
  category Behaviour:
    visible: bool
    enabled: bool
    hint: string
    tabOrder: int
    tabStop: bool
    popupMenu: PopupMenu
    action: Action
    dragMode: DragMode
    dragCursor: Cursor
  category Events:
    onClick: NotifyEvent
    onDblClick: NotifyEvent
    onMouseEnter: NotifyEvent
    onMouseLeave: NotifyEvent
    onEnter: NotifyEvent
    onExit: NotifyEvent
    onResize: NotifyEvent
    onMouseDown: MouseEvent
    onMouseUp: MouseEvent
    onContextPopup: ContextPopupEvent
    onMouseMove: MouseMoveEvent
    onMouseWheel: MouseWheelEvent
    onKeyDown: KeyEvent
    onKeyUp: KeyEvent
    onKeyPress: KeyPressEvent
    onPaint: PaintEvent
    onStartDrag: NotifyEvent
    onDragOver: DragOverEvent
    onDragDrop: DragDropEvent
    onEndDrag: EndDragEvent
  nostore parentFont, parentColor
  defaultWhen font, parentFont
  defaultWhen color, parentColor

block:
  let ctl = classByName("Control")
  for name in ["gridRow", "gridColumn", "gridRowSpan", "gridColumnSpan"]:
    ctl.findProp(name).available = proc(o: Obj): bool =
      Control(o).parent != nil and Control(o).parent of GridPanel
  ctl.findProp("font").inherited = proc(o: Obj): PropValue =
    let c = Control(o)
    pvFont(if c.parent != nil: c.parent.font else: c.theme.font)
  ctl.findProp("color").inherited = proc(o: Obj): PropValue =
    pvColor(Control(o).inheritedColor())

registerClass(Container, parent = Control, abstract = true,
              kids = toObjs(self.children)):
  category Layout:
    padding: Spacing
  category Events:
    onPaintOver: PaintEvent

registerClass(ScrollingControl, parent = Container, abstract = true,
              kids = scrollKids(self)):
  category Behaviour:
    hScrollMode: ScrollBarMode
    vScrollMode: ScrollBarMode
    wheelLines: int
  category Events:
    onScroll: NotifyEvent

# ----------------------------------------------------------------- form

registerClass(Form, parent = Container, create = newForm(owner)):
  category Appearance:
    caption: string
    position: FormPosition
    borderStyle: BorderStyle
    formStyle: FormStyle
    windowState: WindowState
    borderIcons: BorderIcons
    opacity: float32
    fullScreen: bool
    icon: Image
  category Behaviour:
    menu: MainMenu
    activeControl: Control
    keyPreview: bool
  category Events:
    onCreate: NotifyEvent
    onShow: NotifyEvent
    onHide: NotifyEvent
    onActivate: NotifyEvent
    onDeactivate: NotifyEvent
    onClose: FormCloseEvent
    onCloseQuery: FormCloseQueryEvent
    onDropFiles: FormDropFilesEvent
    onDropText: FormDropTextEvent
  # a MainMenu object in the form is its menu already (its constructor sets it)
  skipWhen menu, (self.menu != nil and self.menu.parent == Container(self))

# ------------------------------------------------- text and buttons

registerClass(Label, parent = Control):
  category Appearance:
    caption: string
    alignment: HAlign
    layout: VAlign
    wordWrap: bool
    ellipsisPosition: EllipsisPosition
    showAccelChar: bool
    transparent: bool
    muted: bool
    textRole: ThemeColor
  category Behaviour:
    focusControl: Control
  category Data:
    dataSource: DataSource
    dataField: string
  skipWhen textRole, self.muted

registerClass(LinkLabel, parent = Control):
  category Appearance:
    caption: string
    alignment: HAlign
    wordWrap: bool
    linkColor: Color
  category Events:
    onLinkClick: LinkClickEvent

registerClass(Button, parent = Control):
  category Appearance:
    caption: string
    flat: bool
  category Behaviour:
    isDefault: bool
    isCancel: bool
    modalResult: ModalResult
  category Data:
    images: ImageList
    imageIndex: int
    imageAlignment: ImageAlignment

registerClass(CheckBox, parent = Control):
  category Appearance:
    caption: string
  category Behaviour:
    allowGrayed: bool
    state: CheckBoxState
    checked: bool
  category Data:
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
  nostore checked

registerClass(RadioButton, parent = Control):
  category Appearance:
    caption: string
  category Behaviour:
    checked: bool
  category Data:
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent

registerClass(ToggleSwitch, parent = Control):
  category Appearance:
    caption: string
  category Behaviour:
    checked: bool
  category Data:
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent

registerClass(SegmentedControl, parent = Control):
  category Data:
    prop items, seq[string], getItems, setItems
    itemIndex: int
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
  keepWhen itemIndex, (self.itemIndex < 0 and self.items.len > 0)   # items select the first

# ---------------------------------------------- containers and layout

registerClass(Panel, parent = Container):
  category Appearance:
    caption: string
    borderStyle: PanelBorder
    alignment: HAlign
    textRole: ThemeColor

registerClass(GroupBox, parent = Container):
  category Appearance:
    caption: string

registerClass(Frame, parent = Panel)

registerClass(RadioGroup, parent = GroupBox, kids = noKids()):
  category Data:
    items: seq[string]
    itemIndex: int
    dataSource: DataSource
    dataField: string
  category Layout:
    columns: int
  category Events:
    onChange: NotifyEvent

registerClass(CheckGroup, parent = GroupBox, kids = noKids()):
  category Data:
    items: seq[string]
    checkedIndexLines: seq[string]
  category Layout:
    columns: int
  category Events:
    onChange: NotifyEvent

registerClass(FileNameEdit, parent = Container, kids = noKids()):
  category Data:
    fileName: string
    placeholder: string
    dialogTitle: string
    filter: string
    saveMode: bool
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
    onBrowse: FileNameBrowseEvent
    onValidationError: FileNameErrorEvent

registerClass(DirectoryEdit, parent = Container, kids = noKids()):
  category Data:
    directory: string
    placeholder: string
    dialogTitle: string
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
    onBrowse: DirectoryBrowseEvent

registerClass(FloatSpinEdit, parent = Container, kids = noKids()):
  category Data:
    value: float64
    minValue: float64
    maxValue: float64
    increment: float64
    decimals: int
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent

registerClass(CalendarView, parent = Control):
  category Behaviour:
    firstDayOfWeek: FirstDayOfWeek
  category Data:
    year: int
    month: int
    day: int
    dateIso: string
    minDate: string
    maxDate: string
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
    onPick: NotifyEvent

registerClass(DateEdit, parent = Container, kids = noKids()):
  category Behaviour:
    allowEmpty: bool
    firstDayOfWeek: FirstDayOfWeek
  category Data:
    dateIso: string
    dateFormat: string
    minDate: string
    maxDate: string
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
    onDropDown: NotifyEvent
    onCloseUp: NotifyEvent

registerClass(TimeEdit, parent = Container, kids = noKids()):
  category Behaviour:
    allowEmpty: bool
    showSeconds: bool
  category Data:
    timeIso: string
    timeFormat: string
    minTime: string
    maxTime: string
    hour: int
    minute: int
    second: int
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent

registerClass(CollapsiblePanel, parent = Container):
  category Layout:
    expandedHeight: float32
  category Appearance:
    caption: string
    expanded: bool
    headerHeight: float32
  category Events:
    onToggle: NotifyEvent
  keepWhen expandedHeight, (not self.expanded)   # the stored height is the header's

registerClass(Accordion, parent = Container):
  category Behaviour:
    allowMultiple: bool

registerClass(BusyIndicator, parent = Control):
  category Appearance:
    caption: string
    active: bool

registerClass(Toast, parent = Control):
  category Appearance:
    kind: ToastKind
    message: string
    dismissible: bool
  category Behaviour:
    duration: int
  category Events:
    onDismiss: NotifyEvent

registerClass(Shape, parent = Control):
  category Appearance:
    shape: ShapeKind
    fillColor: Color
    strokeColor: Color
    strokeWidth: float32
    cornerRadius: float32

registerClass(SimpleChart, parent = Control):
  category Appearance:
    chartKind: ChartKind
    title: string
    barColor: Color
  category Data:
    labels: seq[string]
    valueLines: seq[string]
    pointColorLines: seq[string]

registerClass(Bevel, parent = Control):
  category Appearance:
    shape: BevelShape

registerClass(PaintBox, parent = Control)

registerClass(ImageControl, parent = Control):
  category Appearance:
    stretch: bool
    proportional: bool
    center: bool
    transparent: bool
  category Data:
    picture: Image
    images: ImageList
    imageIndex: int
addAlias("Image", "ImageControl")

registerClass(ScrollBox, parent = ScrollingControl):
  category Layout:
    autoContentSize: bool

registerClass(Splitter, parent = Control):
  category Behaviour:
    minSize: float32
    collapsible: bool
    collapsed: bool
  category Events:
    onMoved: NotifyEvent
    onCollapsedChange: NotifyEvent

registerClass(FlowPanel, parent = Panel):
  category Layout:
    flowStyle: FlowStyle
    hGap: float32
    vGap: float32

registerClass(GridPanel, parent = Panel):
  category Layout:
    prop columns, string, getCols, setCols
    prop rows, string, getRows, setRows

registerClass(StatusBar, parent = Control, kids = toObjs(self.panels)):
  category Appearance:
    autoHint: bool
    simplePanel: bool
    simpleText: string
    sizeGrip: bool
  category Data:
    images: ImageList
  category Events:
    onPanelClick: StatusPanelEvent
    onPanelDblClick: StatusPanelEvent

registerClass(StatusPanel, parent = nil, create = newPanelOf(parent),
              protoParent = newStatusBar(nil)):
  category Appearance:
    text: string
    width: float32
    alignment: HAlign
    imageIndex: int

registerClass(ToolBar, parent = Container):
  category Appearance:
    flat: bool
  category Behaviour:
    overflowMenu: bool
  category Data:
    images: ImageList
  category Events:
    onBuildOverflowMenu: OverflowMenuBuilder

registerClass(ToolButton, parent = Control):
  category Appearance:
    caption: string
    showCaption: bool
    image: Image
  category Behaviour:
    kind: ToolButtonKind
    groupIndex: int
    allowAllUp: bool
    down: bool
    dropDownMenu: PopupMenu
  category Data:
    imageIndex: int

registerClass(TabBase, parent = Container, abstract = true):
  category Appearance:
    showTabs: bool
    tabPosition: TabPosition
    closeButtons: bool
  category Behaviour:
    tabIndex: int
    allowTabReorder: bool
  category Data:
    images: ImageList
  category Events:
    onChange: NotifyEvent
    onChanging: TabChangingEvent
    onTabClose: TabCloseEvent
    onTabMoved: TabMovedEvent

registerClass(TabControl, parent = TabBase):
  category Data:
    prop tabs, seq[string], getTabs, setTabs

registerClass(PageControl, parent = TabBase):
  category Behaviour:
    activePage: TabSheet
  nostore activePage

registerClass(TabSheet, parent = Container):
  category Appearance:
    caption: string
    tabVisible: bool
    imageIndex: int
    marked: bool

# ----------------------------------------------------------- input

registerClass(Edit, parent = Control):
  category Appearance:
    borderStyle: EditBorder
    alignment: HAlign
    hideSelection: bool
    placeholder: string
  category Behaviour:
    password: bool
    prop passwordChar, string, getPasswordChar, setPasswordChar
    readOnly: bool
    maxLength: int
    charCase: EditCharCase
    numbersOnly: bool
    autoSelect: bool
    suggestMinChars: int
    suggestMode: SuggestMode
    maxSuggestions: int
  category Data:
    text: string
    dataSource: DataSource
    dataField: string
    suggestions: seq[string]
  category Events:
    onChange: NotifyEvent
    onPaste: PasteEvent
    onGetSuggestions: GetSuggestionsEvent
    onSuggestionPicked: SuggestionPickedEvent
  skipWhen password, (self.isPassword and self.passwordChar != DefaultPasswordChar)
  skipWhen passwordChar, (self.passwordChar == DefaultPasswordChar)

registerClass(SearchEdit, parent = Container, kids = noKids()):
  category Appearance:
    placeholder: string
  category Behaviour:
    readOnly: bool
    searchDelay: int
    suggestMinChars: int
    suggestMode: SuggestMode
    maxSuggestions: int
  category Data:
    dataSource: DataSource
    dataField: string
    text: string
    suggestions: seq[string]
  category Events:
    onChange: NotifyEvent
    onSearch: NotifyEvent
    onGetSuggestions: GetSuggestionsEvent
    onSuggestionPicked: SuggestionPickedEvent

registerClass(ShortcutEdit, parent = Control):
  category Appearance:
    placeholder: string
  category Behaviour:
    requireModifier: bool
    readOnly: bool
  category Data:
    dataSource: DataSource
    dataField: string
    prop shortcut, string, getShortcut, setShortcut
  category Events:
    onChange: NotifyEvent
    onValidateShortcut: ValidateShortcutEvent

registerClass(MaskEdit, parent = Edit):
  category Data:
    editMask: string
    text: string

registerClass(Memo, parent = ScrollingControl):
  category Appearance:
    borderStyle: BorderStyle
    alignment: HAlign
    hideSelection: bool
    scrollBars: MemoScrollBars
    placeholder: string
  category Behaviour:
    wordWrap: bool
    readOnly: bool
    maxLength: int
    wantTabs: bool
    wantReturns: bool
    followEnd: bool
  category Data:
    prop lines, seq[string], getLines, setLines
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
    onSelectionChange: NotifyEvent

registerClass(SpinEdit, parent = Container, kids = noKids()):
  category Behaviour:
    minValue: int
    maxValue: int
    increment: int
    value: int
  category Data:
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent

registerClass(ComboBox, parent = Container, kids = noKids()):
  category Appearance:
    style: ComboStyle
    borderStyle: BorderStyle
    dropDownCount: int
    dropDownWidth: float32
    dropStyle: ListBoxStyle
    placeholder: string
  category Behaviour:
    autoComplete: bool
    sorted: bool
    maxLength: int
    typeAheadTimeout: int
  category Data:
    prop items, seq[string], getItems, setItems
    itemValues: seq[string]
    itemIndex: int
    text: string
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
    onSelect: NotifyEvent
    onDropDown: NotifyEvent
    onCloseUp: NotifyEvent
    onDrawItem: DrawItemEvent
  # items with an empty text select it, as the text is empty too
  keepWhen itemIndex, (self.itemIndex < 0 and self.items.indexOf("") >= 0)
  skipWhen text, (self.itemIndex >= 0)

registerClass(ListBox, parent = ScrollingControl, kids = noKids()):
  category Appearance:
    borderStyle: BorderStyle
    style: ListBoxStyle
    itemHeight: float32
    showFocusRect: bool
    horizontalExtent: float32
    showClippedHints: bool
  category Behaviour:
    multiSelect: bool
    extendedSelect: bool
    sorted: bool
    typeAheadTimeout: int
  category Data:
    prop items, seq[string], getItems, setItems
    itemValues: seq[string]
    prop count, int, getCount, setCount
    itemIndex: int
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent
    onSelect: NotifyEvent
    onData: DataEvent
    onMeasureItem: MeasureItemEvent
    onDrawItem: DrawItemEvent

registerClass(CheckListBox, parent = ListBox, kids = noKids()):
  category Data:
    items: seq[string]         # not the ListBox setter: this one keeps the checks
    itemIndex: int
    checkedIndexLines: seq[string]
  category Events:
    onCheckChange: NotifyEvent

registerClass(TrackBar, parent = Control):
  keepWhen width, (self.orientation != orHorizontal)      # see ScrollBar
  keepWhen height, (self.orientation != orHorizontal)
  category Behaviour:
    orientation: Orientation
    min: int
    max: int
    position: int
    frequency: int
    lineSize: int
    pageSize: int
  category Data:
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent

registerClass(RangeSlider, parent = Control):
  keepWhen width, (self.orientation != orHorizontal)      # see ScrollBar
  keepWhen height, (self.orientation != orHorizontal)
  category Behaviour:
    orientation: Orientation
    min: int
    max: int
    minGap: int
    lowValue: int
    highValue: int
    activeThumb: ActiveThumb
    frequency: int
    lineSize: int
    pageSize: int
  category Data:
    dataSource: DataSource
    dataField: string
  category Events:
    onChange: NotifyEvent

registerClass(ProgressBar, parent = Control):
  keepWhen width, (self.orientation != orHorizontal)      # see ScrollBar
  keepWhen height, (self.orientation != orHorizontal)
  category Appearance:
    style: ProgressStyle
    orientation: Orientation
  category Behaviour:
    min: int
    max: int
    step: int
    position: int
    showInTaskbar: bool
  category Events:
    onChange: NotifyEvent

registerClass(ScrollBar, parent = Control):
  # the loader sets `kind` first, which swaps the default size
  keepWhen width, (self.kind != sbVertical)
  keepWhen height, (self.kind != sbVertical)
  category Behaviour:
    kind: ScrollBarKind
    min: float32
    max: float32
    pageSize: float32
    position: float32
    smallChange: float32
    largeChange: float32
    showArrows: bool
    wheelLines: int
  category Events:
    onChange: NotifyEvent
    onScroll: ScrollEvent

# ------------------------------------------------------------ views

registerClass(TreeView, parent = ScrollingControl,
              kids = treeColumnKids(self)):
  category Appearance:
    borderStyle: BorderStyle
    showLines: bool
    showRoot: bool
    showButtons: bool
    rowSelect: bool
    hideSelection: bool
    showClippedHints: bool
    checkboxes: bool
    showHeader: bool
    gridLines: bool
    indent: float32
    itemHeight: float32
  category Behaviour:
    readOnly: bool
    multiSelect: bool
    extendedSelect: bool
    propagateChecks: bool
    sortColumn: int
    sortOrder: SortOrder
    slowClickDelay: int
    typeAheadTimeout: int
  category Data:
    prop items, seq[string], getTvItems, setTvItems
    prop itemImages, seq[string], getTvImages, setTvImages
    prop itemSelectedImages, seq[string], getTvSelImages, setTvSelImages
    prop checkedItems, seq[string], getTvChecked, setTvChecked
    images: ImageList
  category Events:
    onChange: TreeNodeEvent
    onChanging: TreeAllowEvent
    onExpanding: TreeAllowEvent
    onCollapsing: TreeAllowEvent
    onExpanded: TreeNodeEvent
    onCollapsed: TreeNodeEvent
    onChecked: TreeNodeEvent
    onEditing: TreeAllowEvent
    onEdited: TreeEditedEvent
    onCustomDrawItem: TreeDrawEvent
    onCustomDrawSubItem: TreeDrawSubItemEvent
    onColumnClick: TreeColumnEvent
    onColumnResize: TreeColumnEvent
  hide itemImages, itemSelectedImages, checkedItems

registerClass(TreeColumn, parent = nil, create = newTreeColumnOf(parent),
              protoParent = newTreeView(nil)):
  category Appearance:
    caption: string
    width: float32
    minWidth: float32
    maxWidth: float32
    alignment: HAlign
    resizable: bool
  category Behaviour:
    tag: int

registerClass(ListView, parent = ScrollingControl,
              kids = columnKids(self)):
  category Appearance:
    borderStyle: BorderStyle
    viewStyle: ListViewStyle
    showHeader: bool
    gridLines: bool
    rowSelect: bool
    hotTrack: bool
    checkboxes: bool
    itemHeight: float32
    cellWidth: float32
    showClippedHints: bool
  category Behaviour:
    readOnly: bool
    multiSelect: bool
    extendedSelect: bool
    allowColumnReorder: bool
    sortColumn: int
    sortOrder: SortOrder
    slowClickDelay: int
    typeAheadTimeout: int
    ownerData: bool
  category Data:
    prop items, seq[string], getLvItems, setLvItems
    prop itemImages, seq[string], getLvImages, setLvImages
    prop checkedItems, seq[string], getLvChecked, setLvChecked
    itemsCount: int
    smallImages: ImageList
    largeImages: ImageList
    dataSource: DataSource
    dataFields: seq[string]
  category Events:
    onChange: NotifyEvent
    onSelectItem: ListSelectEvent
    onItemChecked: ListItemEvent
    onItemDblClick: ListItemDblClickEvent
    onColumnClick: ListColumnEvent
    onColumnResize: ListColumnEvent
    onColumnMoved: ListColumnMovedEvent
    onSelectionChanged: ListSelectionEvent
    onData: ListItemEvent
    onEditing: ListAllowEvent
    onEdited: ListEditedEvent
    onCustomDrawItem: ListDrawItemEvent
    onCustomDrawSubItem: ListDrawSubItemEvent
  hide itemImages, checkedItems
  skipWhen itemsCount, (not self.ownerData)      # then it is the number of `items`

classByName("ListView").findProp("itemsCount").available = proc(o: Obj): bool =
  ListView(o).ownerData

registerClass(ListColumn, parent = nil, create = newColumnOf(parent),
              protoParent = newListView(nil)):
  category Appearance:
    caption: string
    width: float32
    minWidth: float32
    maxWidth: float32
    alignment: HAlign
    resizable: bool
    stretch: bool
  category Behaviour:
    tag: int

# Their items, columns and pictures are their own business, so these do not
# inherit the properties of `TreeView` and `ListView`.
registerClass(ShellTreeView, parent = ScrollingControl, kids = noKids()):
  category Appearance:
    borderStyle: BorderStyle
    showLines: bool
    showRoot: bool
    showButtons: bool
    rowSelect: bool
    hideSelection: bool
    showClippedHints: bool
    indent: float32
    itemHeight: float32
  category Behaviour:
    root: string
    path: string
    showHidden: bool
    showFiles: bool
    readOnly: bool
    multiSelect: bool
    typeAheadTimeout: int
  category Data:
    fileList: ShellListView
  category Events:
    onChange: TreeNodeEvent
    onChanging: TreeAllowEvent
    onExpanding: TreeAllowEvent
    onCollapsing: TreeAllowEvent
    onExpanded: TreeNodeEvent
    onCollapsed: TreeNodeEvent
    onEditing: TreeAllowEvent
    onEdited: TreeEditedEvent
    onCustomDrawItem: TreeDrawEvent

registerClass(ShellListView, parent = ScrollingControl, kids = noKids()):
  category Appearance:
    borderStyle: BorderStyle
    viewStyle: ListViewStyle
    showHeader: bool
    gridLines: bool
    rowSelect: bool
    hotTrack: bool
    itemHeight: float32
    cellWidth: float32
    showClippedHints: bool
  category Behaviour:
    directory: string
    filter: string
    showHidden: bool
    showFolders: bool
    autoNavigate: bool
    sortColumn: int
    sortOrder: SortOrder
    readOnly: bool
    multiSelect: bool
    allowColumnReorder: bool
    typeAheadTimeout: int
  category Events:
    onChange: NotifyEvent
    onDirectoryChange: NotifyEvent
    onOpenFile: OpenFileEvent
    onSelectItem: ListSelectEvent
    onSelectionChanged: ListSelectionEvent
    onItemDblClick: ListItemDblClickEvent
    onColumnClick: ListColumnEvent
    onColumnResize: ListColumnEvent
    onData: ListItemEvent
    onEditing: ListAllowEvent
    onEdited: ListEditedEvent
    onCustomDrawItem: ListDrawItemEvent
    onCustomDrawSubItem: ListDrawSubItemEvent

registerClass(DrawGrid, parent = ScrollingControl, kids = noKids()):
  category Appearance:
    borderStyle: BorderStyle
    horzLines: bool
    vertLines: bool
    showClippedHints: bool
    defaultColWidth: float32
    defaultRowHeight: float32
    minColWidth: float32
    minRowHeight: float32
    prop colWidths, string, getColWidths, setColWidths
    prop rowHeights, string, getRowHeights, setRowHeights
    prop colEditors, string, getColEditors, setColEditors
    prop colPickLists, seq[string], getColPickLists, setColPickLists
  category Behaviour:
    colCount: int
    rowCount: int
    fixedCols: int
    fixedRows: int
    options: GridOptions
    hotTrack: bool
  category Events:
    onSelectCell: SelectCellEvent
    onDrawCell: DrawCellEvent
    onSelectionChanged: NotifyEvent
    onFixedCellClick: GridCellEvent
    onColWidthChanged: GridIndexEvent
    onRowHeightChanged: GridIndexEvent
    onGetEditText: GetEditTextEvent
    onSetEditText: SetEditTextEvent
    onValidateCell: ValidateCellEvent
    onGetEditorKind: GetEditorKindEvent
    onGetPickList: GetPickListEvent
    onEditButtonClick: GridCellEvent
    onColumnMoved: GridMoveEvent
    onMeasureColumn: MeasureColumnEvent

registerClass(StringGrid, parent = DrawGrid):
  category Appearance:
    prop colAlignments, string, getColAlignments, setColAlignments
  category Behaviour:
    sortOnHeaderClick: bool
  category Data:
    prop cells, seq[string], getCells, setCells
    dataSource: DataSource
    dataFields: seq[string]
  category Events:
    onHeaderClick: GridIndexEvent

registerClass(ValueListEditor, parent = StringGrid):
  category Appearance:
    showTitles: bool
    titleCaptions: seq[string]
    stretchValue: bool
  category Behaviour:
    keyOptions: KeyOptions
  category Data:
    strings: seq[string]
  category Events:
    onStringsChange: NotifyEvent
  hide colCount, rowCount, fixedCols, fixedRows, cells, colAlignments,
       colEditors, colPickLists, sortOnHeaderClick, dataSource, dataFields
  nostore colCount, rowCount, fixedCols, fixedRows, cells, colAlignments,
          colEditors, colPickLists, sortOnHeaderClick, dataSource, dataFields

registerClass(CodeEdit, parent = ScrollingControl, kids = noKids()):
  category Appearance:
    borderStyle: BorderStyle
    showLineNumbers: bool
    showWhitespace: bool
    showIndentGuides: bool
    highlightCurrentLine: bool
    highlightBrackets: bool
    markerColumn: bool
    showMinimap: bool
    wordWrap: bool
    stickyScroll: bool
    stickyMaxLines: int
  category Behaviour:
    language: string
    readOnly: bool
    folding: bool
    tabWidth: int
    insertSpaces: bool
    lineEnding: LineEnding
    encoding: TextEncoding
    ensureTrailingNewline: bool
    autoHighlighter: bool
    autoComplete: bool
    autoCompleteMin: int
    completionTriggers: string
    wordCompletion: bool
    fileName: string
    hoverDelay: float
  category Data:
    text: string
  category Events:
    onChange: NotifyEvent
    onModifiedChanged: NotifyEvent
    onCaretMove: CaretMoveEvent
    onGutterClick: GutterClickEvent
    onOverwriteChange: NotifyEvent
    onLinesMove: LinesMoveEvent
    onCtrlClick: CodeClickEvent
    onHover: CodeHoverEvent
    onHoverEnd: CodeEditEvent
    onCompletion: CompletionEvent
    onCompletionAccept: CompletionAcceptEvent
  # Even plain text must override a highlighter guessed from the file name.
  keepWhen language, (self.autoHighlighter and self.fileName.len > 0)

registerClass(TextView, parent = ScrollingControl, abstract = true, kids = noKids()):
  category Events:
    onSelectionChange: NotifyEvent

registerClass(RichView, parent = TextView, kids = noKids()):
  category Behaviour:
    followEnd: bool
    maxBlocks: int
  category Appearance:
    markerText: string
  category Data:
    markdown: seq[string]
  category Events:
    onLinkClick: LinkClickEvent
    onLinkHover: LinkClickEvent

registerClass(ColorPicker, parent = Container, kids = noKids()):
  category Data:
    presetColors: seq[string]
    dataSource: DataSource
    dataField: string
  category Appearance:
    initialColor: Color
    selectedColor: Color
    showAlpha: bool
    showComparison: bool
  category Events:
    onChange: NotifyEvent

registerClass(ColorSwatchGrid, parent = Control):
  category Data:
    presetColors: seq[string]
  category Layout:
    columns: int
  category Events:
    onPick: ColorPickEvent

registerClass(DiffView, parent = TextView, kids = noKids())

registerClass(FindBar, parent = Container, kids = noKids()):
  category Behaviour:
    replaceMode: bool
    editor: CodeEdit
    textView: TextView
    memo: Memo
  category Events:
    onStep: FindStepEvent
    onFindChange: NotifyEvent
    onOptionsChange: NotifyEvent
    onReplace: NotifyEvent
    onReplaceAll: NotifyEvent
    onClose: NotifyEvent

proc dockKids(site: DockSite): seq[Obj] =
  for c in site.formChildren: result.add Obj(c)

registerClass(DockSite, parent = Container, kids = dockKids(self)):
  category Events:
    onDock: DockPanelEvent
    onUndock: DockPanelEvent
    onActivate: DockPanelEvent
    onPanelStateChanged: DockPanelEvent
    onClose: DockCloseEvent
    onLayoutChanged: NotifyEvent
registerClass(DockPanel, parent = Container):
  category Appearance:
    caption: string
    images: ImageList
    imageIndex: int
  category Behaviour:
    closable: bool

# ------------------------------------------------ non-visual components

registerClass(ColorDialog, parent = Component):
  category Data:
    presetColors: seq[string]
  category Appearance:
    title: string
    color: Color
    showAlpha: bool

registerClass(FontDialog, parent = Component):
  category Appearance:
    title: string
    font: FontSpec
    previewText: string
  category Behaviour:
    minSize: int
    maxSize: int
    useRegisteredFamilies: bool
  category Data:
    projectFamilies: seq[string]

registerClass(FileDialogBase, parent = Component, abstract = true):
  category Appearance:
    title: string
  category Behaviour:
    initialDir: string

registerClass(OpenDialog, parent = FileDialogBase):
  category Behaviour:
    multiSelect: bool
  category Data:
    filterItems: seq[string]
registerClass(SaveDialog, parent = FileDialogBase):
  category Behaviour:
    defaultExt: string
  category Data:
    filterItems: seq[string]
registerClass(SelectFolderDialog, parent = FileDialogBase):
  category Behaviour:
    multiSelect: bool

registerClass(TaskDialog, parent = Component):
  category Appearance:
    caption: string
    title: string
    text: string
    mainIcon: TaskDialogIcon
    expandedText: string
    verificationText: string
  category Behaviour:
    commonButtons: MsgDlgButtons
    buttons: seq[string]
    defaultButton: int
    verificationChecked: bool
  category Events:
    onVerificationClick: TaskDialogEvent

registerClass(PrintDialog, parent = Component):
  category Appearance:
    title: string
  category Behaviour:
    allowFile: bool
    copies: int
    minPage: int
    maxPage: int
    fromPage: int
    toPage: int
    printRange: PrintRange

registerClass(FormStorage, parent = Component):
  category Behaviour:
    active: bool
    fileName: string
    section: string
  category Events:
    onSave: FormStorageEvent
    onRestore: FormStorageEvent

registerClass(TrayIcon, parent = Component):
  category Appearance:
    tooltip: string
    iconPath: string
    picture: Image
    images: ImageList
    imageIndex: int
  category Behaviour:
    popupMenu: PopupMenu
    visible: bool
  category Events:
    onClick: TrayClickEvent

registerClass(Notifier, parent = Component):
  category Behaviour:
    appName: string
    appIcon: string
  category Events:
    onAction: NotifyActionCallback
    onClosed: NotifyClosedCallback

registerClass(Timer, parent = Component):
  category Behaviour:
    interval: int
    enabled: bool
  category Events:
    onTimer: TimerEvent

registerClass(Validator, parent = Component):
  category Behaviour:
    control: Control
    enabled: bool
    required: bool
    kind: ValidatorKind
    pattern: string
    minLength: int
    maxLength: int
    minValue: float64
    maxValue: float64
    useRange: bool
    message: string
    validateOn: ValidateOn
  category Events:
    onValidate: ValidateEvent

registerClass(DataSource, parent = Component):
  category Events:
    onIndexChange: DataSourceEvent
    onDataChange: DataSourceEvent
    onValidate: DataValidateEvent
    onError: DataErrorEvent

registerClass(DataModule, parent = Component):
  category Layout:
    width: float32
    height: float32
  category Events:
    onCreate: DataModuleEvent
    onDestroy: DataModuleEvent

registerClass(ImageList, parent = Component,
              create = newImageList(16, 16, asOwner(owner, parent))):
  category Appearance:
    width: float32
    height: float32
  category Data:
    images: seq[Image]

registerClass(MainMenu, parent = Control, kids = menuKids(self.items)):
  category Data:
    images: ImageList

registerClass(PopupMenu, parent = Component, kids = menuKids(self.items)):
  category Data:
    images: ImageList
  category Events:
    onPopup: PopupEvent

registerClass(MenuItem, parent = Component,
              create = newMenuItem(owner = asOwner(owner, parent)),
              attach = attachMenuItem(parent, child),
              kids = menuKids(self)):
  category Appearance:
    caption: string
    hint: string
    imageIndex: int
    prop shortcut, string, getShortcut, setShortcut
    action: Action
  category Behaviour:
    enabled: bool
    visible: bool
    checked: bool
    radioItem: bool
    groupIndex: int
    autoCheck: bool
  category Events:
    onClick: MenuItemEvent

registerClass(ActionList, parent = Component, kids = actionKids(self)):
  category Data:
    images: ImageList
  category Events:
    onExecute: ActionListEvent
    onUpdate: ActionListEvent

registerClass(Action, parent = Component, create = newActionOf(owner, parent)):
  category Appearance:
    caption: string
    hint: string
    imageIndex: int
    prop shortcut, string, getShortcut, setShortcut
    prop secondaryShortcuts, seq[string], getSecondary, setSecondary
  category Behaviour:
    editCommand: EditCommand
    category: string
    enabled: bool
    visible: bool
    autoCheck: bool
    groupIndex: int
    checked: bool
  category Events:
    onExecute: ActionEvent
    onUpdate: ActionEvent

# ------------------------------------------------------------- collections
# The owned items a designer edits in a collection editor (Delphi's `Columns`,
# `Panels`, `Items`, pages, tool buttons). They are written to a form file as
# child objects; the `pkCollection` property only gives the inspector a "..."
# button and the editor the operations.

proc controlItems[T: Control](o: Obj): seq[Obj] =
  for c in Container(o).children:
    if c of T: result.add Obj(c)

proc controlOps[T: Control](cls: string): CollectionOps =
  CollectionOps(
    items: proc(o: Obj): seq[Obj] = controlItems[T](o),
    add: proc(o: Obj): Obj = classByName(cls).createObject(Component(o), o),
    remove: proc(o, child: Obj) = Control(child).free(),
    move: proc(o, child: Obj, newIndex: int) =
      let c = Container(o)
      let kids = controlItems[T](o)
      let old = kids.find(child)
      if old < 0 or newIndex notin 0 ..< kids.len or old == newIndex: return
      let target = Control(kids[newIndex])
      c.removeControl(Control(child))
      c.insertControl(Control(child), c.children.find(target) + (if newIndex > old: 1 else: 0)))

proc menuRootOf(o: Obj): MenuItem =
  if o of MenuItem: MenuItem(o)
  elif o of MainMenu: MainMenu(o).items
  else: PopupMenu(o).items

proc menuOps(): CollectionOps =
  CollectionOps(
    items: proc(o: Obj): seq[Obj] = menuKids(menuRootOf(o)),
    add: proc(o: Obj): Obj = classByName("MenuItem").createObject(Component(o), o),
    remove: proc(o, child: Obj) =
      let it = MenuItem(child)
      let par = it.parent
      if par != nil: par.delete(par.indexOf(it))
      if it.owner != nil: it.owner.removeComponent(it),
    move: proc(o, child: Obj, newIndex: int) =
      let par = MenuItem(child).parent
      if par != nil and newIndex in 0 ..< par.count: par.insert(MenuItem(child), newIndex))

proc panelOps(): CollectionOps =
  CollectionOps(
    items: proc(o: Obj): seq[Obj] = toObjs(StatusBar(o).panels),
    add: proc(o: Obj): Obj = classByName("StatusPanel").createObject(Component(o), o),
    remove: proc(o, child: Obj) =
      let b = StatusBar(o)
      b.deletePanel(b.panels.find(StatusPanel(child))),
    move: proc(o, child: Obj, newIndex: int) =
      let b = StatusBar(o)
      b.movePanel(b.panels.find(StatusPanel(child)), newIndex))

proc columnOps(): CollectionOps =
  CollectionOps(
    items: proc(o: Obj): seq[Obj] = columnKids(ListView(o)),
    add: proc(o: Obj): Obj = classByName("ListColumn").createObject(Component(o), o),
    remove: proc(o, child: Obj) = ListView(o).columns.delete(ListColumn(child).index),
    move: proc(o, child: Obj, newIndex: int) =
      ListView(o).columns.move(ListColumn(child).index, newIndex))

proc treeColumnOps(): CollectionOps =
  CollectionOps(
    items: proc(o: Obj): seq[Obj] = treeColumnKids(TreeView(o)),
    add: proc(o: Obj): Obj = classByName("TreeColumn").createObject(Component(o), o),
    remove: proc(o, child: Obj) = TreeView(o).columns.delete(TreeColumn(child).index),
    move: proc(o, child: Obj, newIndex: int) =
      TreeView(o).columns.move(TreeColumn(child).index, newIndex))

proc actionOps(): CollectionOps =
  CollectionOps(
    items: proc(o: Obj): seq[Obj] = actionKids(ActionList(o)),
    add: proc(o: Obj): Obj = classByName("Action").createObject(Component(o), o),
    remove: proc(o, child: Obj) = Action(child).free())

proc addColl(cls, name, childClass: string, ops: CollectionOps) =
  classByName(cls).addCollection(name, childClass, ops)

addColl "ListView", "columns", "ListColumn", columnOps()
addColl "TreeView", "columns", "TreeColumn", treeColumnOps()
addColl "StatusBar", "panels", "StatusPanel", panelOps()
addColl "MainMenu", "items", "MenuItem", menuOps()
addColl "PopupMenu", "items", "MenuItem", menuOps()
addColl "MenuItem", "items", "MenuItem", menuOps()
addColl "PageControl", "pages", "TabSheet", controlOps[TabSheet]("TabSheet")
addColl "ActionList", "actions", "Action", actionOps()
addColl "ToolBar", "buttons", "ToolButton", controlOps[ToolButton]("ToolButton")

# ------------------------------------------------------------ default events

block:
  ## What a double click on an object in a designer creates a handler for.
  proc setDefaultEvent(cls, event: string) =
    classByName(cls).defaultEvent = event
  setDefaultEvent "Control", "onClick"
  setDefaultEvent "Form", "onCreate"
  setDefaultEvent "DataModule", "onCreate"
  for cls in ["Edit", "Memo", "ComboBox", "ListBox", "CheckBox", "RadioButton",
              "ToggleSwitch", "SegmentedControl", "TrackBar", "RangeSlider", "ScrollBar", "SpinEdit",
              "CheckListBox", "RadioGroup", "CheckGroup", "FileNameEdit", "DirectoryEdit",
              "FloatSpinEdit", "CalendarView", "DateEdit", "TimeEdit", "SearchEdit", "ShortcutEdit", "MaskEdit",
              "ShellTreeView"]:
    setDefaultEvent cls, "onChange"
  setDefaultEvent "ShellListView", "onOpenFile"
  setDefaultEvent "PaintBox", "onPaint"
  setDefaultEvent "ColorPicker", "onChange"
  setDefaultEvent "ColorSwatchGrid", "onPick"
  setDefaultEvent "FindBar", "onFindChange"
  setDefaultEvent "RichView", "onLinkClick"
  setDefaultEvent "LinkLabel", "onLinkClick"
  setDefaultEvent "Timer", "onTimer"
  setDefaultEvent "Notifier", "onAction"
  setDefaultEvent "Validator", "onValidate"
  setDefaultEvent "TaskDialog", "onVerificationClick"
  setDefaultEvent "FormStorage", "onSave"
  setDefaultEvent "DataSource", "onIndexChange"
  setDefaultEvent "MenuItem", "onClick"
  setDefaultEvent "Action", "onExecute"
  setDefaultEvent "ActionList", "onExecute"
