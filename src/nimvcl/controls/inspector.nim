## `ObjectInspector`: the Delphi Object Inspector. A property grid for one or
## several objects (controls, menu items, timers, ...), built on the property
## registry (`dsl/props.nim`, `dsl/props_std.nim`).
##
## Layout, top to bottom: a title line (`name: Class`, or "3 objects"), the tabs
## "Properties" / "Events" with a toggle between grouping by category and a flat
## alphabetical list, then the rows: `name | value`. Categories can be
## collapsed. A property that is a composite (`font`, `margins`, `padding`,
## `constraints`) or a set (`anchors`) expands into sub-rows; a set shows one
## check box per element.
##
## Values are edited in place. Click the value (or press Enter on the row):
##
## * strings and numbers: an `Edit`; Enter applies it, a number that does not
##   parse is rejected (the row stays in edit mode, `lastError` says why);
## * enums and bools: a drop-down `ComboBox` (double click cycles);
## * colours: an editable combo with a colour palette (hex text works too),
##   plus a "..." button and Ctrl+Enter to open a colour picker dialog;
## * fonts: expandable into `family`, `size`, `style` and `color`, plus a "..."
##   button and Ctrl+Enter to open a font picker dialog;
## * references to other objects (`focusControl`, `images`): a combo of the
##   objects of the same form;
## * string lists, images, image lists and collections (columns, panels, menu
##   items...): a "..." button calls `onEditExtra` (the application opens its
##   own dialog; `controls/propeditors.nim` has ready-made ones). Delete on an
##   image row clears it;
## * events: an editable combo of the existing handler names; double click
##   calls `onCreateHandler(target, event)` for a new handler name.
##
## Values that differ from a fresh instance of the class are drawn bold. With
## several targets the rows are the properties all of them have; a value shows
## when all agree (else the cell is blank) and an edit applies to every target.
##
## Keyboard: Up/Down/PageUp/PageDown/Home/End move, Enter edits, Esc cancels,
## Tab applies and edits the next row (Shift+Tab: previous), Left/Right
## collapse and expand, Space toggles a check box.
##
## Every change goes through the registry (`setProp`). Before it is applied
## `onPropertyChanging(sender, target, propName, newValue, accept, message)` can
## refuse it (the old value stays and the message shows in the error line);
## afterwards `onPropertyChanged(sender, target, propName)` is called. A
## sub-property is reported with its dotted name (`font.size`).
##
## This module is not part of the `import nimvcl` umbrella (it pulls in the
## property registry): `import nimvcl/controls/inspector`.

import std/[strutils, algorithm, sets, math]
import ./common, ./scrolling, ./edit, ./combobox, ./listbox, ./viewsupport,
       ./colordialog, ./fontdialog, ./imagelist, ./menus, ./toolbar, ./actions,
       ./pagecontrol, ./hint
import ../core/form
import ./designsurface
import ../graphics/[context, font, image]
import ../dsl/props_std
from ../dsl/nfmsyntax import formatNumber, validNfmName, validHandlerName, isReservedFieldName
export props_std
export fontdialog.FontGroupBundled, fontdialog.FontGroupProject,
       fontdialog.FontGroupSystem, fontdialog.isFontGroupHeader

type
  InspectorTab* = enum itProperties, itEvents

  HeaderPart = enum hpNone, hpProperties, hpEvents, hpToggle

  TipTarget = enum ttNone, ttTitle, ttName, ttValue, ttRow

  HeaderLayout = object
    titleH, tabsH, topH: float32
    titleRect: RectF
    tabs: array[InspectorTab, RectF]
    toggle: RectF
    toggleInTitle: bool
    toggleCompact: bool

  RowKind = enum rkCategory, rkProp

  Row = object
    kind: RowKind
    cat: PropCategory
    info: PropInfo
    key: string               ## stable identity: "font.size", "cat:Layout"
    level: int
    expandable: bool
    expanded: bool
    shown: bool               ## `value`, `mixed`, `modified` are filled (cleared by `dropValueCache`)
    value: PropValue
    mixed: bool
    modified: bool
    overridden: bool          ## `isOverridden` said yes (filled with `modified`)

  EditKind = enum ekNone, ekText, ekCombo

  PropertyChangedEvent* = proc(sender: Control, target: Obj, prop: string)
  PropertyChangedExEvent* = proc(sender: Control, target: Obj, prop: string,
                                 oldValue, newValue: PropValue)
  PropertyChangingEvent* = proc(sender: Control, target: Obj, prop: string,
                                newValue: PropValue, accept: var bool,
                                message: var string)
  CreateHandlerEvent* = proc(sender: Control, target: Obj, event: string): string
  ExtraEditorEvent* = proc(sender: Control, target: Obj, prop: string)
  EditColorEvent* = proc(sender: Control, target: Obj, prop: string,
                         color: var Color): bool
  EditFontEvent* = proc(sender: Control, target: Obj, prop: string,
                        spec: var FontSpec): bool
  HandlerListEvent* = proc(sender: Control, target: Obj, event: string): seq[string]
  ChoicesEvent* = proc(sender: Control, target: Obj, prop: string): seq[Obj]
  FontFamiliesEvent* = proc(sender: Control, target: Obj): seq[string]
  ContextMenuEvent* = proc(sender: Control, prop: string, p: PointF)
  OverriddenEvent* = proc(prop: string): bool

  ObjectInspector* = ref object of ScrollingControl
    fTargets: seq[Obj]
    fTab: InspectorTab
    fFlat: bool
    fRows: seq[Row]
    fSel: int
    fOpen: HashSet[string]
    fClosedCats: set[PropCategory]
    fSplit: float32
    fSplitWanted: float32          # as set; `fSplit` is this, limited by the width
    fHot: int
    fHotExtra: bool
    fEditRow: int
    fEditKind: EditKind
    fEditText: Edit
    fEditCombo: ComboBox
    fEditEscaped: bool          ## the text editor shows line breaks as `\n` (see `escapeBreaks`)
    fEditStart: string          ## what the editor showed when it opened (see `editorState`)
    fChoices: seq[Obj]          ## objects behind the entries of an object combo
    fColorEdit: bool
    fImageList: ImageList       ## linked image list while editing `imageIndex`
    fHasSeedColor: bool
    fSeedColor: Color
    fExtraAccepted: bool
    fDragSplit: bool
    fHeaderFocus: HeaderPart
    fShowClippedHints: bool
    fError: string
    fHandlers: seq[string]
    onPropertyChanged*: PropertyChangedEvent
      ## A value was changed through the inspector (after it was applied).
    onPropertyChangedEx*: PropertyChangedExEvent
      ## Like `onPropertyChanged`, also with the value before the edit and the
      ## one the property holds now (called right before `onPropertyChanged`).
    designer*: FormDesigner
      ## When set, edits go through `designer.setProps` so they are undoable
      ## (one step per edit, several targets one step) and the designer's
      ## `onModified` / `onPropertyChanged` fire. Unset: the property is set
      ## directly.
    onPropertyChanging*: PropertyChangingEvent
      ## Called for each target before an edit is applied. Set `accept = false`
      ## to refuse it: the old value stays and `message` (a default text when
      ## empty) becomes `lastError`, shown in the inspector's error line. No
      ## target changes when any of them refuses. `prop` is the dotted name
      ## (`font.size`); `newValue` is what would be set.
    onCreateHandler*: CreateHandlerEvent
      ## Double click on an event row without a handler: returns the name of a
      ## new handler (""): nothing happens. When nil, `<Name><Event>` is used.
    onEditExtra*: ExtraEditorEvent
      ## The "..." button (or Ctrl+Enter) of a string list, image, image list,
      ## collection, colour or font property was triggered (`setValue` applies
      ## the result). For colour and font rows, `onEditColor` / `onEditFont`
      ## take precedence when set; when neither is set, built-in `ColorDialog`
      ## / `FontDialog` pickers open automatically.
    onEditColor*: EditColorEvent
      ## Optional override for the "..." button / Ctrl+Enter on colour rows
      ## (`color`, `font.color`). Receives the current colour in `color`;
      ## return `true` to apply the updated colour through the inspector's
      ## validation, undo, and multi-selection pipeline, or `false` on cancel.
    onEditFont*: EditFontEvent
      ## Optional override for the "..." button / Ctrl+Enter on font rows
      ## (`font`). Receives the current `FontSpec` in `spec`; return `true` to
      ## apply the updated font through the inspector's validation, undo, and
      ## multi-selection pipeline, or `false` on cancel.
    onGetHandlers*: HandlerListEvent
      ## Handler names offered for an event (besides `knownHandlers`).
    onSelectionChanged*: NotifyEvent
      ## The selected row changed.
    onGetChoices*: ChoicesEvent
      ## The objects offered by an object reference property (`images`,
      ## `popupMenu`, `focusControl`...); only those of the property's class are
      ## shown. When nil the named objects of the target's form are offered
      ## (found by walking up from the target), which is wrong for a target
      ## shown inside a design surface: a designer supplies its form's objects.
    onContextMenu*: ContextMenuEvent
      ## A right click was released over the inspector. The row under the cursor
      ## was selected when the button went down; `prop` is its dotted property
      ## name ("" over a category, empty space or the header) and `p` the point
      ## in the inspector's client coordinates (`clientToForm` for a popup).
      ## Called before the control's own `popupMenu` is served, so the host can
      ## adjust that menu for the row.
    isOverridden*: OverriddenEvent
      ## Host predicate: the value of property `prop` (dotted) differs from the
      ## ancestor's (an inherited form). Such rows show their name in bold. The
      ## answer is cached per row until the next `refresh` / rebuild.
    onGetFontFamilies*: FontFamiliesEvent
      ## The family names of the host's project fonts, offered under "Project" in
      ## the `font.family` drop-down. When nil the families registered with
      ## `registerFontFamily*` are offered.

const
  ExtraKinds = {pkStrings, pkImage, pkImages, pkCollection}
    ## values edited in a dialog the application opens (`onEditExtra`)
  PickerKinds = {pkColor, pkFont}
    ## values that keep inline editing/expansion and also offer a "..." picker
  ExtraBtnW = 20'f32
  ExtraBtnRightPad = 4'f32
  ExtraBtnReserve = 28'f32
  TitleH = 24'f32
  TabsH = 28'f32
  TopH = TitleH + TabsH
  RowH = 24'f32
  TabW = 92'f32
  ToggleW = 64'f32
  IndentW = 14'f32
  Palette = [
    ("black", Color(r: 0, g: 0, b: 0, a: 255)),
    ("white", Color(r: 255, g: 255, b: 255, a: 255)),
    ("gray", Color(r: 128, g: 128, b: 128, a: 255)),
    ("silver", Color(r: 192, g: 192, b: 192, a: 255)),
    ("red", Color(r: 220, g: 38, b: 38, a: 255)),
    ("maroon", Color(r: 128, g: 0, b: 0, a: 255)),
    ("orange", Color(r: 249, g: 115, b: 22, a: 255)),
    ("yellow", Color(r: 250, g: 204, b: 21, a: 255)),
    ("olive", Color(r: 128, g: 128, b: 0, a: 255)),
    ("lime", Color(r: 132, g: 204, b: 22, a: 255)),
    ("green", Color(r: 22, g: 163, b: 74, a: 255)),
    ("teal", Color(r: 13, g: 148, b: 136, a: 255)),
    ("aqua", Color(r: 6, g: 182, b: 212, a: 255)),
    ("blue", Color(r: 37, g: 99, b: 235, a: 255)),
    ("navy", Color(r: 30, g: 58, b: 138, a: 255)),
    ("purple", Color(r: 147, g: 51, b: 234, a: 255)),
    ("fuchsia", Color(r: 217, g: 70, b: 239, a: 255)),
    ("transparent", Color(r: 0, g: 0, b: 0, a: 0))]

# ----------------------------------------------------------- target values

func targets*(ins: ObjectInspector): seq[Obj] = ins.fTargets
func tab*(ins: ObjectInspector): InspectorTab = ins.fTab
func sortedFlat*(ins: ObjectInspector): bool = ins.fFlat
  ## True: one alphabetical list; false (default): grouped by category.
func lastError*(ins: ObjectInspector): string = ins.fError
func rowCount*(ins: ObjectInspector): int = ins.fRows.len
func selectedRow*(ins: ObjectInspector): int = ins.fSel
func splitX*(ins: ObjectInspector): float32 = ins.fSplit
func showClippedHints*(ins: ObjectInspector): bool = ins.fShowClippedHints
  ## Whether clipped inspector titles, names and values show in a tooltip on
  ## hover and keyboard focus (never exposes hidden or password text).
func knownHandlers*(ins: ObjectInspector): seq[string] = ins.fHandlers
proc `knownHandlers=`*(ins: ObjectInspector, v: seq[string]) = ins.fHandlers = v
  ## Handler names offered by the events tab.

proc infoFor(o: Obj, name: string): PropInfo =
  let ci = classOf(o)
  if ci == nil: nil else: ci.findProp(name)

proc commonProps(ins: ObjectInspector): seq[PropInfo] =
  result = @[]
  if ins.fTargets.len == 0: return
  let first = classOf(ins.fTargets[0])
  if first == nil: return
  for p in first.propsOf:
    if p.hidden: continue
    if p.available != nil and not p.available(ins.fTargets[0]): continue
    if p.name == "name" and ins.fTargets.len > 1: continue   # one name for several objects
    var ok = true
    for i in 1 ..< ins.fTargets.len:
      let q = infoFor(ins.fTargets[i], p.name)
      if q == nil or q.kind != p.kind or q.typeName != p.typeName or
         (q.available != nil and not q.available(ins.fTargets[i])):
        ok = false
        break
    if ok: result.add p

proc valueOf(ins: ObjectInspector, info: PropInfo): tuple[v: PropValue, mixed: bool] =
  ## The value of the row for the first target; `mixed` when targets disagree.
  for i, t in ins.fTargets:
    let q = if i == 0: info else: infoFor(t, info.name)
    if q == nil: continue
    var v: PropValue
    try: v = q.get(t)
    except CatchableError: continue
    if i == 0: result.v = v
    elif not (v == result.v): result.mixed = true

proc anyNonDefault(ins: ObjectInspector, info: PropInfo): bool =
  for t in ins.fTargets:
    let q = infoFor(t, info.name)
    if q != nil and not isDefault(t, q): return true

proc dropValueCache(ins: ObjectInspector) =
  ## The targets changed: the rows read their values again when next painted.
  for r in ins.fRows.mitems: r.shown = false

proc rowValue(ins: ObjectInspector, i: int): lent Row =
  ## Row `i` with its value, `mixed` and `modified` flags read from the targets.
  if not ins.fRows[i].shown:
    let info = ins.fRows[i].info
    let (v, mixed) = ins.valueOf(info)
    let modified = ins.anyNonDefault(info)
    ins.fRows[i].value = v
    ins.fRows[i].mixed = mixed
    ins.fRows[i].modified = modified
    ins.fRows[i].overridden = ins.isOverridden != nil and info.name.len > 0 and
                              ins.isOverridden(info.name)
    ins.fRows[i].shown = true
  ins.fRows[i]

# --------------------------------------------------------------- text forms

func catKey(c: PropCategory): string = "cat:" & categoryName(c)

proc objName(o: Obj): string =
  if o == nil: "(none)"
  else:
    let n = objectName(o)
    if n.len > 0: n else: "(" & (if classOf(o) != nil: classOf(o).name else: "object") & ")"

func hasBreaks(s: string): bool = s.find({'\n', '\r'}) >= 0

func escapeBreaks(s: string): string =
  ## A multi-line text for the one-line editor: line breaks as `\n` and `\r`,
  ## a backslash as `\\`.
  s.multiReplace(("\\", "\\\\"), ("\n", "\\n"), ("\r", "\\r"))

func unescapeBreaks(s: string): string =
  ## Undoes `escapeBreaks`; any other backslash stays as typed.
  s.multiReplace(("\\\\", "\\"), ("\\n", "\n"), ("\\r", "\r"))

proc valueText(info: PropInfo, v: PropValue): string =
  case v.kind
  of pkBool: $v.b
  of pkInt: $v.i
  of pkFloat: formatNumber(v.f)
  of pkString: v.s
  of pkEnum: info.enumName(v.i)
  of pkSet:
    var parts: seq[string]
    for i, en in info.enumNames:
      if hasBit(v.bits, i): parts.add en
    "[" & parts.join(", ") & "]"
  of pkColor: v.color.toHex
  of pkFont:
    let fam = if v.font.family.len > 0: v.font.family else: "default"
    fam & ", " & formatNumber(float(v.font.size))
  of pkSpacing:
    "(" & formatNumber(float(v.spacing.left)) & ", " & formatNumber(float(v.spacing.top)) & ", " &
      formatNumber(float(v.spacing.right)) & ", " & formatNumber(float(v.spacing.bottom)) & ")"
  of pkConstraints:
    "(" & formatNumber(float(v.cons.minWidth)) & ", " & formatNumber(float(v.cons.minHeight)) & ", " &
      formatNumber(float(v.cons.maxWidth)) & ", " & formatNumber(float(v.cons.maxHeight)) & ")"
  of pkObject: objName(v.obj)
  of pkImage:
    if v.image == nil: "(none)"
    elif v.image.source.len > 0: v.image.source
    else: "(image)"
  of pkImages:
    if v.imgs.len == 0: "(none)"
    elif v.imgs.len == 1: "(1 image)"
    else: "(" & $v.imgs.len & " images)"
  of pkCollection:
    if v.i == 0: "(empty)"
    elif v.i == 1: "(1 item)"
    else: "(" & $v.i & " items)"
  of pkStrings:
    if v.strs.len == 0: "(empty)"
    elif v.strs.len == 1: "(1 line)"
    else: "(" & $v.strs.len & " lines)"
  of pkEvent: v.handler

# ----------------------------------------------------------------- rows

proc isSetElement(info: PropInfo): bool =
  info.kind == pkBool and not info.stored and '.' in info.name

proc composite(info: PropInfo): bool =
  info.kind in {pkFont, pkSpacing, pkConstraints, pkSet}

proc addPropRows(ins: ObjectInspector, info: PropInfo, level: int) =
  let ex = composite(info) and info.name in ins.fOpen
  ins.fRows.add Row(kind: rkProp, info: info, key: info.name, level: level,
                    expandable: composite(info), expanded: ex)
  if ex:
    for s in subProps(info): ins.addPropRows(s, level + 1)

proc findRowByKey(ins: ObjectInspector, key: string): int =
  for i, r in ins.fRows:
    if r.key == key: return i
  -1

func viewTop(ins: ObjectInspector): float32 = ins.viewport.y

proc updateContent(ins: ObjectInspector) =
  ins.setContentSize(0, float64(ins.fRows.len) * float64(RowH))

proc cancelEdit*(ins: ObjectInspector, refocus = true)
proc editorHasFocus(ins: ObjectInspector): bool

proc `showClippedHints=`*(ins: ObjectInspector, v: bool) =
  ins.fShowClippedHints = v
  if not v: ins.dismissHint()

proc rebuild*(ins: ObjectInspector) =
  ## Recomputes the rows (after targets, tab or grouping changed).
  ins.dismissHint()
  let selKey = if ins.fSel in 0 ..< ins.fRows.len: ins.fRows[ins.fSel].key else: ""
  ins.cancelEdit(refocus = ins.editorHasFocus)
  ins.fRows.setLen 0
  var props: seq[PropInfo]
  for p in ins.commonProps:
    if (ins.fTab == itEvents) == (p.kind == pkEvent): props.add p
  if ins.fFlat:
    props.sort(proc(a, b: PropInfo): int = cmp(a.name.toLowerAscii, b.name.toLowerAscii))
    for p in props: ins.addPropRows(p, 0)
  else:
    for cat in PropCategory:
      var inCat: seq[PropInfo]
      for p in props:
        if p.category == cat: inCat.add p
      if inCat.len == 0: continue
      inCat.sort(proc(a, b: PropInfo): int = cmp(a.name.toLowerAscii, b.name.toLowerAscii))
      ins.fRows.add Row(kind: rkCategory, cat: cat, key: catKey(cat),
                        expandable: true, expanded: cat notin ins.fClosedCats)
      if cat in ins.fClosedCats: continue
      for p in inCat: ins.addPropRows(p, 0)
  ins.fSel = ins.findRowByKey(selKey)
  if ins.fSel < 0 and ins.fRows.len > 0:
    ins.fSel = 0
    for i, r in ins.fRows:
      if r.kind == rkProp:
        ins.fSel = i
        break
  ins.updateContent()
  ins.invalidate()

proc scrollRowIntoView(ins: ObjectInspector, i: int) =
  if i < 0 or i >= ins.fRows.len: return
  ins.scrollIntoView(0, float64(i) * float64(RowH), 1, float64(RowH))

# ---------------------------------------------------------------- public API

proc inspect*(ins: ObjectInspector, objs: openArray[Obj]) =
  ## Shows the properties of `objs` (several: the properties they have in
  ## common). An empty list clears the inspector.
  ins.fTargets = @objs
  ins.fHot = -1
  ins.fError = ""
  ins.rebuild()
  ins.scrollRowIntoView(ins.fSel)
  if ins.onSelectionChanged != nil: ins.onSelectionChanged(ins)

proc inspect*(ins: ObjectInspector, o: Obj) =
  if o == nil: ins.inspect(newSeq[Obj]())
  else: ins.inspect([o])

proc inspect*(ins: ObjectInspector, o: Component) = ins.inspect(Obj(o))

func target*(ins: ObjectInspector): Component =
  ## The single `Component` currently inspected, or nil when none, several, or
  ## a non-`Component` object is inspected.
  if ins.fTargets.len == 1 and ins.fTargets[0] of Component:
    Component(ins.fTargets[0])
  else:
    nil

proc `target=`*(ins: ObjectInspector, v: Component) =
  ## Sets the single inspected component via `inspect`. Self-inspection (and
  ## inspecting a descendant control of the inspector) is ignored.
  if v != nil and v of Control and
     (Control(v) == Control(ins) or ins.isAncestorOf(Control(v))):
    return
  if ins.target == v and (v != nil or ins.fTargets.len == 0): return
  ins.inspect(v)

proc refresh*(ins: ObjectInspector) =
  ## Re-reads the values (after the target changed behind the inspector's back).
  ins.rebuild()

proc `tab=`*(ins: ObjectInspector, v: InspectorTab) =
  if v == ins.fTab: return
  ins.fTab = v
  ins.rebuild()
  ins.scrollTo(0, 0)

proc `sortedFlat=`*(ins: ObjectInspector, v: bool) =
  if v == ins.fFlat: return
  ins.fFlat = v
  ins.rebuild()

proc layoutEditor(ins: ObjectInspector)

proc `splitX=`*(ins: ObjectInspector, v: float32) =
  ## Kept when the inspector is too narrow for it, and used again when it is not.
  ins.dismissHint()
  ins.fSplitWanted = v
  ins.fSplit = clamp(v, 60, max(ins.width - 80, 60))
  ins.layoutEditor()
  ins.invalidate()

proc rowName*(ins: ObjectInspector, i: int): string =
  ## The property name of row `i` ("cat:Layout" for a category row).
  if i in 0 ..< ins.fRows.len: ins.fRows[i].key else: ""

proc indexOfProp*(ins: ObjectInspector, name: string): int =
  ins.findRowByKey(name)

proc rowRect*(ins: ObjectInspector, i: int): RectF =
  ## Row `i` in client coordinates (may lie outside the viewport).
  let vp = ins.viewport
  rectF(vp.x, vp.y + float32(i) * RowH - float32(ins.scrollPosY), vp.w, RowH)

proc nameRect*(ins: ObjectInspector, i: int): RectF =
  let r = ins.rowRect(i)
  rectF(r.x, r.y, ins.fSplit - r.x, r.h)

proc hasExtraButton*(info: PropInfo): bool =
  ## True when a property row shows a "..." dialog button and answers Ctrl+Enter.
  info != nil and info.kind in ExtraKinds + PickerKinds

proc valueRect*(ins: ObjectInspector, i: int): RectF =
  ## The value cell of row `i` in client coordinates.
  let r = ins.rowRect(i)
  rectF(ins.fSplit, r.y, r.right - ins.fSplit, r.h)

proc extraButtonRect*(ins: ObjectInspector, i: int): RectF =
  ## The "..." button rect of row `i` in client coordinates, or an empty rect
  ## when the row has none.
  if i notin 0 ..< ins.fRows.len: return rectF(0, 0, 0, 0)
  let r = ins.fRows[i]
  if r.kind != rkProp or not hasExtraButton(r.info): return rectF(0, 0, 0, 0)
  let vr = ins.valueRect(i)
  if vr.w < ExtraBtnW + ExtraBtnRightPad + 4: return rectF(0, 0, 0, 0)
  rectF(vr.right - ExtraBtnW - ExtraBtnRightPad, vr.y + 3, ExtraBtnW, vr.h - 6)

proc headerLayout(ins: ObjectInspector): HeaderLayout =
  let fnt = ins.font
  let bold = fnt.bold
  let lineH = ceil(ins.textHeight(bold))
  let titleH = max(TitleH, lineH + 6'f32)
  let tabsH = max(TabsH, lineH + 10'f32)
  let topH = titleH + tabsH
  const
    pad = 4'f32
    rightPad = 6'f32
    tabGap = 4'f32
  let propNatW = ceil(ins.textWidth("Properties", bold)) + 16'f32
  let eventsNatW = ceil(ins.textWidth("Events", bold)) + 16'f32
  let propPrefW = max(TabW, propNatW)
  let eventsPrefW = max(TabW, eventsNatW)
  let toggleNatW = max(ceil(ins.textWidth("Groups", fnt)),
                       ceil(ins.textWidth("A-Z", fnt))) + 16'f32
  let togglePrefW = max(ToggleW, toggleNatW)
  result = HeaderLayout(titleH: titleH, tabsH: tabsH, topH: topH)
  if ins.width >= pad + propPrefW + eventsPrefW + tabGap + togglePrefW + rightPad:
    result.titleRect = rectF(8, 1, max(ins.width - 16'f32, 0'f32), titleH - 1)
    result.tabs[itProperties] = rectF(pad, titleH, propPrefW, tabsH)
    result.tabs[itEvents] = rectF(pad + propPrefW, titleH, eventsPrefW, tabsH)
    result.toggle = rectF(ins.width - rightPad - togglePrefW, titleH + 4,
                          togglePrefW, max(tabsH - 8'f32, 0'f32))
  else:
    let toggleW = min(togglePrefW, max(floor(ins.width - rightPad - pad), 0'f32))
    result.toggleCompact = toggleW < toggleNatW - 4'f32
    result.toggle = rectF(ins.width - rightPad - toggleW, 2,
                          toggleW, max(titleH - 4'f32, 0'f32))
    result.toggleInTitle = true
    result.titleRect = rectF(8, 1, max(result.toggle.x - 12'f32, 0'f32), titleH - 1)
    let avail = max(ins.width - 2 * pad, 0'f32)
    var w0 = 0'f32
    var w1 = 0'f32
    if propPrefW + eventsPrefW <= avail:
      w0 = propPrefW
      w1 = eventsPrefW
    elif propNatW + eventsNatW <= avail:
      let extra = floor((avail - (propNatW + eventsNatW)) / 2'f32)
      w0 = propNatW + extra
      w1 = max(avail - w0, 0'f32)
    else:
      let totalNat = propNatW + eventsNatW
      let ratio = if totalNat > 0: propNatW / totalNat else: 0.5'f32
      let lo = floor(avail * 0.35'f32)
      let hi = max(ceil(avail * 0.65'f32), lo)
      w0 = clamp(floor(avail * ratio), lo, hi)
      w1 = max(avail - w0, 0'f32)
    result.tabs[itProperties] = rectF(pad, titleH, w0, tabsH)
    result.tabs[itEvents] = rectF(pad + w0, titleH, w1, tabsH)

method padding*(ins: ObjectInspector): Spacing =
  spacing(0, ins.headerLayout().topH, 0, 0)

proc tabRect*(ins: ObjectInspector, t: InspectorTab): RectF =
  ins.headerLayout().tabs[t]

proc toggleRect*(ins: ObjectInspector): RectF =
  ins.headerLayout().toggle

proc isExpanded*(ins: ObjectInspector, name: string): bool =
  if name.startsWith("cat:"):
    for c in PropCategory:
      if catKey(c) == name: return c notin ins.fClosedCats
  name in ins.fOpen

proc setExpanded*(ins: ObjectInspector, name: string, on: bool) =
  ## Expands or collapses a composite property or a category ("cat:Layout").
  if name.startsWith("cat:"):
    for c in PropCategory:
      if catKey(c) == name:
        if on: ins.fClosedCats.excl c else: ins.fClosedCats.incl c
  elif on: ins.fOpen.incl name
  else: ins.fOpen.excl name
  ins.rebuild()

proc selectRow*(ins: ObjectInspector, i: int) =
  if i < 0 or i >= ins.fRows.len or i == ins.fSel: return
  ins.cancelEdit(refocus = ins.editorHasFocus)
  ins.fSel = i
  ins.scrollRowIntoView(i)
  ins.invalidate()
  if ins.onSelectionChanged != nil: ins.onSelectionChanged(ins)

proc selectProp*(ins: ObjectInspector, name: string): bool {.discardable.} =
  ## Selects the row of property `name`, expanding its parents; false when it
  ## is not shown on the current tab.
  let parts = name.split('.')
  var path = ""
  var expanded = false
  for i in 0 ..< parts.len - 1:
    path = if path.len == 0: parts[i] else: path & "." & parts[i]
    if path notin ins.fOpen:
      ins.fOpen.incl path
      expanded = true
  if expanded: ins.rebuild()
  let i = ins.findRowByKey(name)
  if i < 0: return false
  ins.selectRow i
  true

proc selectedProp*(ins: ObjectInspector): string =
  if ins.fSel in 0 ..< ins.fRows.len and ins.fRows[ins.fSel].kind == rkProp:
    ins.fRows[ins.fSel].key
  else: ""

proc valueTextOf*(ins: ObjectInspector, name: string): string =
  ## The text shown in the value cell of property `name` ("" when mixed or absent).
  let i = ins.findRowByKey(name)
  if i < 0 or ins.fRows[i].kind != rkProp: return ""
  let (v, mixed) = ins.valueOf(ins.fRows[i].info)
  if mixed: "" else: valueText(ins.fRows[i].info, v)

proc overridden*(ins: ObjectInspector, name: string): bool =
  ## Whether `isOverridden` flags property `name` (cached like the value).
  let i = ins.findRowByKey(name)
  i >= 0 and ins.fRows[i].kind == rkProp and ins.rowValue(i).overridden

proc isBold*(ins: ObjectInspector, name: string): bool =
  ## Whether the value of `name` differs from a fresh instance (drawn bold).
  let i = ins.findRowByKey(name)
  i >= 0 and ins.fRows[i].kind == rkProp and ins.anyNonDefault(ins.fRows[i].info)

proc boldFont(f: FontSpec): FontSpec
proc isImageIndexProp(info: PropInfo): bool
proc linkedImageList*(ins: ObjectInspector): ImageList

proc isPasswordTarget(t: Obj): bool =
  t of Edit and Edit(t).isPassword

proc isSensitiveProp(ins: ObjectInspector, info: PropInfo): bool =
  if info == nil or info.hidden: return true
  if info.name == "text":
    for t in ins.fTargets:
      if isPasswordTarget(t): return true
  false

proc isClippedText(ins: ObjectInspector, text: string, fnt: FontSpec, availW: float32): bool =
  if text.len == 0: return false
  if '\n' in text: return true
  if availW <= 0: return true
  if ins.canMeasure:
    let ctx = ins.renderCtx
    ctx.measureDevice(text, fnt).w > availW * ctx.scale + 0.5'f32
  else:
    ins.textWidth(text, fnt) > availW

proc rowNameStyle(ins: ObjectInspector, i: int): tuple[text: string, x: float32, font: FontSpec] =
  ## What the name cell of property row `i` shows, and where it starts.
  let row = ins.fRows[i]
  (row.info.name[row.info.name.rfind('.') + 1 .. ^1],
   ins.nameRect(i).x + 8 + float32(row.level) * 16 + IndentW,
   if ins.isOverridden != nil and ins.rowValue(i).overridden: boldFont(ins.font) else: ins.font)

proc fitNameColumn*(ins: ObjectInspector) =
  ## Makes the name column as wide as the longest name shown. A double click on
  ## the divider does this.
  var w = 0'f32
  for i in 0 ..< ins.fRows.len:
    if ins.fRows[i].kind != rkProp or ins.fRows[i].info == nil: continue
    let (text, x, font) = ins.rowNameStyle(i)
    w = max(w, x + ceil(ins.textWidth(text, font)) + 6)
  if w > 0: ins.splitX = w

proc titleText(ins: ObjectInspector): string =
  if ins.fTargets.len == 1:
    let ci = classOf(ins.fTargets[0])
    result = (let n = objectName(ins.fTargets[0]); if n.len > 0: n else: "(unnamed)") &
             ": " & (if ci != nil: ci.name else: "?") &
             (if ins.fTargets[0] of Component and Component(ins.fTargets[0]).inherited:
                " (inherited)" else: "")
  elif ins.fTargets.len > 1:
    result = $ins.fTargets.len & " objects selected"
  else:
    result = "(nothing selected)"

proc titleHint*(ins: ObjectInspector): string =
  ## Full header title text when clipped ("" otherwise).
  result = ""
  if not ins.fShowClippedHints: return
  let hl = ins.headerLayout()
  let txt = ins.titleText()
  if ins.isClippedText(txt, boldFont(ins.font), hl.titleRect.w):
    result = txt

proc rowHint*(ins: ObjectInspector, i: int, valueSide = false): string =
  ## Full text for row `i`'s name/category (`valueSide = false`) or value
  ## (`valueSide = true`) when clipped and eligible for a tooltip ("" otherwise).
  ## Hidden properties and `text` on password `Edit` targets are never exposed.
  result = ""
  if not ins.fShowClippedHints or i notin 0 ..< ins.fRows.len: return
  let row = ins.fRows[i]
  let rr = ins.rowRect(i)
  let fnt = ins.font
  let bold = boldFont(fnt)
  if row.kind == rkCategory:
    if valueSide: return
    let txt = categoryName(row.cat)
    if ins.isClippedText(txt, bold, max(rr.w - 28, 0)):
      result = txt
    return
  if row.info == nil or row.info.hidden: return
  if not valueSide:
    let nr = ins.nameRect(i)
    let (leafName, nx, nameFont) = ins.rowNameStyle(i)
    if ins.isClippedText(leafName, nameFont, max(nr.right - nx - 4, 0)):
      result = row.info.name
    return
  if ins.isSensitiveProp(row.info): return
  let rv = ins.rowValue(i)
  if rv.mixed: return
  let v = rv.value
  let vr = ins.valueRect(i)
  let hasExtra = hasExtraButton(row.info)
  var tx = vr.x + 6
  if row.info.kind == pkColor:
    tx += 20
  elif isImageIndexProp(row.info):
    let il = ins.linkedImageList()
    if il != nil and v.i >= 0 and il.image(v.i) != nil:
      tx += (vr.h - 8) + 6
  elif isSetElement(row.info):
    tx += CheckSize + 6
  let txt = if isSetElement(row.info): (if v.b: "true" else: "false")
            else: valueText(row.info, v)
  let vf = if rv.modified: bold else: fnt
  let availW = max(vr.right - tx - (if hasExtra: ExtraBtnReserve else: 4), 0)
  if ins.isClippedText(txt, vf, availW):
    result = txt

proc rowKeyHint(ins: ObjectInspector, i: int): string =
  result = ""
  if not ins.fShowClippedHints or i notin 0 ..< ins.fRows.len: return
  let row = ins.fRows[i]
  if row.kind == rkCategory:
    return ins.rowHint(i, valueSide = false)
  let nh = ins.rowHint(i, valueSide = false)
  let vh = ins.rowHint(i, valueSide = true)
  if nh.len > 0 and vh.len > 0:
    result = nh & ": " & vh
  elif vh.len > 0:
    result = vh
  else:
    result = nh

proc rowAt(ins: ObjectInspector, y: float32): int

proc tipTargetAt(ins: ObjectInspector, p: PointF): tuple[kind: TipTarget, row: int] =
  let hl = ins.headerLayout()
  if p.y < hl.topH:
    if hl.titleRect.contains(p): return (ttTitle, -1)
    return (ttNone, -1)
  let i = ins.rowAt(p.y)
  if i < 0: return (ttNone, -1)
  if ins.fRows[i].kind == rkCategory:
    return (ttName, i)
  if ins.extraButtonRect(i).contains(p):
    return (ttNone, -1)
  if p.x >= ins.fSplit: (ttValue, i) else: (ttName, i)

proc tipTextFor(ins: ObjectInspector, kind: TipTarget, row: int): string =
  case kind
  of ttTitle: ins.titleHint()
  of ttName: ins.rowHint(row, valueSide = false)
  of ttValue: ins.rowHint(row, valueSide = true)
  of ttRow: ins.rowKeyHint(row)
  of ttNone: ""

method hasKeyboardHint*(ins: ObjectInspector): bool = ins.fShowClippedHints

method clippedHint*(ins: ObjectInspector, local: PointF, keyboard: bool): tuple[text: string, anchor: RectF] =
  if not ins.fShowClippedHints or ins.fEditKind != ekNone or ins.fDragSplit: return
  if keyboard:
    if ins.fHeaderFocus != hpNone or ins.fSel notin 0 ..< ins.rowCount: return
    result.anchor = ins.rowRect(ins.fSel).intersect(ins.viewport)
    if not result.anchor.isEmpty: result.text = ins.rowKeyHint(ins.fSel)
  else:
    let (kind, row) = ins.tipTargetAt(local)
    result.text = ins.tipTextFor(kind, row)

# ------------------------------------------------------------------ applying

proc vetoed(ins: ObjectInspector, t: Obj, name: string, v: PropValue): bool =
  ## Asks `onPropertyChanging`; true (and `lastError` set) when it refuses.
  if name == "name" and t of Component and Component(t).inherited:
    ins.fError = "`" & Component(t).name & "` comes from the ancestor form and cannot be renamed"
    ins.invalidate()
    return true
  if ins.onPropertyChanging == nil: return false
  var accept = true
  var msg = ""
  ins.onPropertyChanging(ins, t, name, v, accept, msg)
  if accept: return false
  ins.fError = if msg.len > 0: msg else: "`" & name & "` cannot be changed"
  ins.invalidate()
  true

proc validForTargets(ins: ObjectInspector, targets: seq[Obj], name: string,
                     v: PropValue): bool =
  # a name the form file cannot hold (`end`, `a b`, empty...) is refused here, whoever asks
  if (name == "name" and v.kind == pkString and not validNfmName(v.s)) or
     (v.kind == pkEvent and v.handler.len > 0 and not validHandlerName(v.handler)):
    let bad = if v.kind == pkEvent: v.handler else: v.s
    ins.fError = "`" & bad & "` is not a valid " &
                 (if v.kind == pkEvent: "handler" else: "component") & " name"
    ins.invalidate()
    return false
  # a child called like a member of Component/Control/Form would not compile in the form's source
  if name == "name" and v.kind == pkString and isReservedFieldName(v.s):
    for t in targets:
      if not (t of Form):
        ins.fError = "`" & v.s & "` is reserved (a field or property of Component, Control or Form)"
        ins.invalidate()
        return false
  true

proc assign(ins: ObjectInspector, t: Obj, q: PropInfo, name: string, v: PropValue) =
  ## Sets one target (through the designer when there is one) and reports it.
  let old = q.get(t)
  if unchangedProp(q, t, old, v): return
  let wasAssigned = q.kind == pkEvent and q.isAssigned != nil and q.isAssigned(t)
  if ins.designer != nil: ins.designer.setProp(t, name, v)
  else: q.set(t, v)
  let nv = q.get(t)
  if old == nv and not (wasAssigned and q.kind == pkEvent and v.handler.len == 0 and
                        not q.isAssigned(t)):
    return
  ins.dropValueCache()
  if ins.onPropertyChangedEx != nil: ins.onPropertyChangedEx(ins, t, name, old, nv)
  if ins.onPropertyChanged != nil: ins.onPropertyChanged(ins, t, name)

proc applyValues(ins: ObjectInspector, name: string, value: PropValue,
                 preserveFontColor = false): bool =
  ## Sets `value` on every target; false (and `lastError`) when
  ## one refuses. Targets whose value is already unchanged are skipped without
  ## clearing inheritance flags (`parentFont`/`parentColor`), recording undo
  ## steps, or firing change events.
  let targets = ins.fTargets
  if not ins.validForTargets(targets, name, value): return false
  var pending: seq[tuple[t: Obj, q: PropInfo, v: PropValue]]
  for t in targets:
    let q = infoFor(t, name)
    if q == nil: continue
    let cur = q.get(t)
    var v = value
    if preserveFontColor and cur.kind == pkFont: v.font.color = cur.font.color
    if unchangedProp(q, t, cur, v): continue
    if ins.vetoed(t, name, v): return false
    pending.add (t, q, v)
  ins.fError = ""
  result = true
  if pending.len == 0:
    ins.invalidate()
    return true
  if ins.designer != nil: ins.designer.beginGroup()   # all targets: one undo step
  try:
    for item in pending:
      try: ins.assign(item.t, item.q, name, item.v)
      except CatchableError as e:
        ins.fError = e.msg
        result = false
        break
  finally:
    if ins.designer != nil: ins.designer.endGroup()
  ins.dropValueCache()
  ins.invalidate()

proc applyValue(ins: ObjectInspector, row: Row, v: PropValue): bool =
  ## Sets `v` on every target; false (and `lastError`) when one refuses. Each
  ## target that took the value is reported through `onPropertyChanged` at once,
  ## so a failure on a later one does not hide the change of the earlier ones.
  ins.applyValues(row.info.name, v)

proc reportError*(ins: ObjectInspector, msg: string) =
  ## Shows `msg` in the error line (an editor dialog the application ran failed).
  ins.fError = msg
  ins.invalidate()

proc setValue*(ins: ObjectInspector, name: string, v: PropValue): bool {.discardable.} =
  ## Sets a property of all targets as if edited by the user (also one the
  ## inspector does not list, such as a hidden or an events-tab property).
  ins.fExtraAccepted = false
  let i = ins.findRowByKey(name)
  if i >= 0 and ins.fRows[i].kind == rkProp:
    result = ins.applyValue(ins.fRows[i], v)
  else:
    # not listed (a hidden property, another tab): still a property of the targets
    let info = if ins.fTargets.len > 0: infoFor(ins.fTargets[0], name) else: nil
    if info == nil: return false
    result = ins.applyValue(Row(kind: rkProp, info: info, key: name), v)
  ins.fExtraAccepted = result

proc setFontValue*(ins: ObjectInspector, name: string, spec: FontSpec,
                   preserveColor = true): bool {.discardable.} =
  ## Sets a font property of all targets (as from a font picker dialog). When
  ## `preserveColor` is true, each target keeps its own `font.color` within one
  ## validated undo group so dialogs that cannot edit colour never overwrite
  ## colours in a multi-selection.
  ins.fExtraAccepted = false
  let i = ins.findRowByKey(name)
  let info =
    if i >= 0 and ins.fRows[i].kind == rkProp: ins.fRows[i].info
    elif ins.fTargets.len > 0: infoFor(ins.fTargets[0], name)
    else: nil
  if info == nil or info.kind != pkFont: return false
  result = ins.applyValues(info.name, pvFont(spec), preserveFontColor = preserveColor)
  ins.fExtraAccepted = result

proc parseText(info: PropInfo, text: string, v: var PropValue): string =
  ## Parses edited text; returns an error message ("" when fine).
  let t = text.strip()
  case info.kind
  of pkString:
    v = pvString(text)
  of pkInt:
    try: v = pvInt(parseInt(t))
    except ValueError: return "`" & t & "` is not a whole number"
  of pkFloat:
    var f: float
    try: f = parseFloat(t)
    except ValueError: return "`" & t & "` is not a number"
    if not info.takesFloat(f):
      return "`" & t & "` is not a finite number"
    v = pvFloat(f)
  of pkColor:
    for (n, c) in Palette:
      if n == t.toLowerAscii:
        v = pvColor(c)
        return ""
    try: v = pvColor(parseColor(t))
    except ValueError: return "`" & t & "` is not a colour (#rrggbb or a palette name)"
  of pkEvent:
    if t.len > 0 and not validHandlerName(t):
      return "`" & t & "` is not a valid handler name"
    v = pvEvent(t)
  else: return "this property is not edited as text"

# ----------------------------------------------------------------- editors

proc editorOf(ins: ObjectInspector): Control =
  case ins.fEditKind
  of ekText: Control(ins.fEditText)
  of ekCombo: Control(ins.fEditCombo)
  else: nil

proc editorHasFocus(ins: ObjectInspector): bool =
  case ins.fEditKind
  of ekText: ins.fEditText != nil and ins.fEditText.focused
  of ekCombo: ins.fEditCombo != nil and (ins.fEditCombo.focused or ins.fEditCombo.edit.focused)
  else: false

proc editing*(ins: ObjectInspector): bool = ins.fEditKind != ekNone
func editRow*(ins: ObjectInspector): int = (if ins.fEditKind == ekNone: -1 else: ins.fEditRow)
func editText*(ins: ObjectInspector): Edit = ins.fEditText
  ## The in-place text editor (visible while a string or number is edited).
func editCombo*(ins: ObjectInspector): ComboBox = ins.fEditCombo
  ## The in-place combo (enums, bools, colours, objects, events).

proc layoutEditor(ins: ObjectInspector) =
  if ins.fEditKind == ekNone: return
  let r = ins.valueRect(ins.fEditRow)
  let e = ins.editorOf
  var reserve = 0'f32
  if ins.fEditRow in 0 ..< ins.fRows.len and
     ins.fRows[ins.fEditRow].info.kind == pkColor and
     ins.extraButtonRect(ins.fEditRow).w > 0:
    reserve = ExtraBtnReserve
  let vis = rectF(r.x + 1, r.y + 1, max(r.w - 2 - reserve, 20), r.h - 2).intersect(ins.viewport)
  if vis.isEmpty:
    if ins.fEditCombo != nil and ins.fEditCombo.droppedDown: ins.fEditCombo.closeUp()
    e.setBounds(-100, -100, 1, 1)
  else:
    e.setBounds(vis.x, vis.y, vis.w, vis.h)

proc endEditor(ins: ObjectInspector, refocus: bool) =
  ## Hides the editor. `refocus`: the inspector takes the focus back (the
  ## editor ended by a key or from code); false when the editor ended because
  ## the focus is already moving somewhere else.
  let e = ins.editorOf
  ins.fEditKind = ekNone
  ins.fEditRow = -1
  ins.fColorEdit = false
  ins.fImageList = nil
  if e != nil:
    if ins.fEditCombo != nil and ins.fEditCombo.droppedDown: ins.fEditCombo.closeUp()
    e.visible = false
    if refocus: ins.setFocus()
  ins.invalidate()

proc cancelEdit*(ins: ObjectInspector, refocus = true) =
  ## Closes the editor without applying.
  if ins.fEditKind != ekNone:
    ins.endEditor(refocus)
    ins.fError = ""

proc editorState(ins: ObjectInspector): string =
  ## What the open editor shows (text and picked entry); compared with the state
  ## it opened with to tell whether the user changed anything.
  case ins.fEditKind
  of ekText: ins.fEditText.text
  of ekCombo: ins.fEditCombo.text & '\0' & $ins.fEditCombo.itemIndex
  else: ""

proc comboValue(ins: ObjectInspector, row: Row, v: var PropValue): string =
  ## The value picked in the combo for `row`; error text or "".
  let c = ins.fEditCombo
  case row.info.kind
  of pkBool:
    if c.itemIndex < 0: return "pick true or false"
    v = pvBool(c.itemIndex == 1)
  of pkEnum:
    if c.itemIndex < 0: return "pick one of the listed values"
    v = pvEnum(c.itemIndex)
  of pkObject:
    let i = c.itemIndex
    if i < 0 or i > ins.fChoices.len: return "pick an object from the list"
    v = if i == 0: pvObject(nil) else: pvObject(ins.fChoices[i - 1], objectName(ins.fChoices[i - 1]))
  of pkInt:
    if ins.fImageList != nil:
      if c.itemIndex >= 0:
        v = pvInt(c.itemIndex - 1)
      else:
        return parseText(row.info, c.text, v)
    else:
      return "unsupported editor"
  of pkColor, pkEvent:
    return parseText(row.info, c.text, v)
  of pkString:
    if isFontGroupHeader(c.text): return "pick a font family, not a group"
    v = pvString(c.text.strip)
  else: return "unsupported editor"

proc commitEdit*(ins: ObjectInspector, refocus = true): bool {.discardable.} =
  ## Applies the editor's content and closes it; an editor the user did not
  ## change just closes (so leaving a cell never rewrites the values, which
  ## would blank a property the selected objects disagree on). When the content
  ## is invalid (`lastError` is set) nothing is applied and the editor stays
  ## open; false.
  if ins.fEditKind == ekNone: return true
  if ins.editorState == ins.fEditStart:
    ins.cancelEdit(refocus)
    return true
  let row = ins.fRows[ins.fEditRow]
  var v: PropValue
  var err = ""
  case ins.fEditKind
  of ekText:
    let typed = ins.fEditText.text
    err = parseText(row.info, if ins.fEditEscaped: typed.unescapeBreaks else: typed, v)
  of ekCombo: err = ins.comboValue(row, v)
  else: discard
  if err.len > 0:
    ins.fError = err
    ins.invalidate()
    return false
  if not ins.applyValue(row, v): return false
  ins.endEditor(refocus)
  true

proc visitObjects(o: Obj, want: ClassInfo, seen: var HashSet[Obj], found: var seq[Obj]) =
  if o == nil or seen.containsOrIncl(o): return
  let ci = classOf(o)
  if ci != nil and objectName(o).len > 0 and (want == nil or ci.isA(want)):
    found.add o
  for k in kidsOf(o): visitObjects(k, want, seen, found)
  if o of Component:
    for c in Component(o).components: visitObjects(c, want, seen, found)

proc isFocusableChoice(o: Obj): bool =
  ## True when `o` is a Control whose `focusTarget` can take keyboard focus.
  if not (o of Control): return false
  canTakeFocus(Control(o).focusTarget)

proc allowedChoice(ins: ObjectInspector, info: PropInfo, o: Obj): bool =
  ## Property-specific filtering applied on top of class matching for `pkObject`
  ## drop-down choices.
  case info.name
  of "focusControl", "activeControl":
    if o in ins.fTargets: return false
    if not isFocusableChoice(o): return false
  of "activePage":
    if not (o of TabSheet): return false
    for t in ins.fTargets:
      if t of PageControl and Control(o).parent != Container(t):
        return false
  of "target":
    for t in ins.fTargets:
      if t of ObjectInspector:
        if o == t: return false
        if o of Control and ObjectInspector(t).isAncestorOf(Control(o)):
          return false
  else: discard
  true

proc choicesFor(ins: ObjectInspector, info: PropInfo): seq[Obj] =
  ## Named objects of the form of the first target that can be assigned to `info`.
  result = @[]
  if ins.fTargets.len == 0: return
  let want = classByName(info.typeName)
  var listed = initHashSet[Obj]()
  template accept(cand: Obj) =
    let o = cand
    let ci = classOf(o)
    if o != nil and ci != nil and objectName(o).len > 0 and
       (want == nil or ci.isA(want)) and
       ins.allowedChoice(info, o) and
       not listed.containsOrIncl(o):
      result.add o
  if ins.onGetChoices != nil:
    for o in ins.onGetChoices(ins, ins.fTargets[0], info.name):
      accept(o)
    return
  var top: Obj = ins.fTargets[0]
  while top != nil and not (top of Form):
    if top of Control and Control(top).parent != nil:
      top = Control(top).parent
    elif top of Component and Component(top).owner != nil:
      top = Component(top).owner
    else:
      break
  var seen = initHashSet[Obj]()
  var raw: seq[Obj]
  visitObjects(top, want, seen, raw)
  for o in raw: accept(o)

proc objectChoices*(ins: ObjectInspector, prop: string): seq[Obj] =
  ## The named objects offered in the drop-down of an object-reference property
  ## `prop` (`focusControl`, `activeControl`, `activePage`, `images`, `target`,
  ## ...), after class matching and property-specific scoping.
  if ins.fTargets.len == 0: return
  let info = infoFor(ins.fTargets[0], prop)
  if info == nil or info.kind != pkObject: return
  ins.choicesFor(info)

proc linkedImageList*(o: Obj): ImageList =
  ## The `ImageList` that `o`'s `imageIndex` refers to, or nil when none is
  ## linked. Checks parent menus (`MainMenu`/`PopupMenu`/`MenuItem`), parent
  ## `ToolBar`, parent `ActionList`, `o`'s own registered `images` property
  ## (`Button`, `DockPanel`, ...), and a linked `Action`'s `ActionList`.
  if o == nil: return nil
  if o of MenuItem:
    let m = MenuItem(o)
    result = m.images
    if result != nil: return
    var ow = m.owner
    while ow != nil and result == nil:
      if ow of MainMenu: result = MainMenu(ow).images
      elif ow of PopupMenu: result = PopupMenu(ow).images
      elif ow of MenuItem: result = MenuItem(ow).images
      ow = ow.owner
    if result != nil: return
    if m.action != nil and m.action.list != nil:
      return m.action.list.images
    return nil
  if o of ToolButton:
    let tb = ToolButton(o)
    if tb.parent != nil and tb.parent of ToolBar:
      result = ToolBar(tb.parent).images
      if result != nil: return
    if tb.owner != nil and tb.owner of ToolBar:
      result = ToolBar(tb.owner).images
      if result != nil: return
    if tb.action != nil and tb.action.list != nil:
      return tb.action.list.images
    return nil
  if o of Action:
    let a = Action(o)
    if a.list != nil: return a.list.images
    if a.owner != nil and a.owner of ActionList:
      return ActionList(a.owner).images
    return nil
  let ci = classOf(o)
  if ci != nil:
    let p = ci.findProp("images")
    if p != nil and p.kind == pkObject:
      let v = p.get(o)
      if v.kind == pkObject and v.obj != nil and v.obj of ImageList:
        return ImageList(v.obj)
  if o of Control:
    let act = Control(o).action
    if act != nil and act.list != nil:
      return act.list.images
  nil

proc linkedImageList*(ins: ObjectInspector): ImageList =
  ## The common non-nil `ImageList` shared by all current targets of `ins` for
  ## `imageIndex`, or nil when no target is selected, any target has none, or
  ## targets use different image lists.
  if ins.fTargets.len == 0: return nil
  result = linkedImageList(ins.fTargets[0])
  if result == nil: return nil
  for i in 1 ..< ins.fTargets.len:
    if linkedImageList(ins.fTargets[i]) != result: return nil

proc isImageIndexProp(info: PropInfo): bool =
  info.kind == pkInt and info.name == "imageIndex"

proc imageIndexLabel(il: ImageList, idx: int): string =
  if idx < 0: return "-1 (none)"
  let img = if il != nil: il.image(idx) else: nil
  if img != nil and img.source.len > 0: $idx & ": " & img.source
  else: $idx

proc isFamilyProp(info: PropInfo): bool =
  info.kind == pkString and info.name.endsWith(".family")

proc fontFamilyItems*(ins: ObjectInspector): seq[string] =
  ## The entries of the `font.family` drop-down: the group headers
  ## (`FontGroupBundled`, `FontGroupProject`, `FontGroupSystem`) each followed
  ## by its families. A group without families has no header.
  let proj =
    if ins.onGetFontFamilies != nil and ins.fTargets.len > 0:
      ins.onGetFontFamilies(ins, ins.fTargets[0])
    else:
      registeredFontFamilies()
  collectFontFamilies(proj)

proc paletteIndex(c: Color): int =
  for i, (_, p) in Palette:
    if p == c: return i
  -1

func pendingColor*(ins: ObjectInspector, fallback: Color): Color =
  ## While a colour picker is being opened from an inline colour edit, returns
  ## the parsed pending colour; otherwise returns `fallback`.
  if ins.fHasSeedColor: ins.fSeedColor else: fallback

proc beginEdit*(ins: ObjectInspector, row: int, openList = true): bool {.discardable.}

proc restoreColorEdit(ins: ObjectInspector, row: int, prop, text, startState: string,
                      selStart, selLen, caret: int) =
  let idx = if row in 0 ..< ins.fRows.len and ins.fRows[row].key == prop: row
            else: ins.findRowByKey(prop)
  if idx < 0: return
  if ins.beginEdit(idx, openList = false):
    ins.fEditCombo.text = text
    ins.fEditStart = startState
    if selLen > 0:
      ins.fEditCombo.edit.select(selStart, selLen)
    else:
      ins.fEditCombo.edit.caretPos = caret
    ins.invalidate()

proc openExtra*(ins: ObjectInspector, row: int): bool {.discardable.} =
  ## Runs the "..." dialog editor for `row` (colour, font, string list, image,
  ## image list, or collection). For colour and font rows, `onEditColor` /
  ## `onEditFont` take precedence, then `onEditExtra` (used by `attachEditors`),
  ## then the built-in `pickColor` / `pickFont` modal dialogs. Edits route
  ## through `setValue` / `setFontValue` (validation, undo, multi-selection,
  ## change events).
  if row < 0 or row >= ins.fRows.len or ins.fTargets.len == 0: return false
  let r = ins.fRows[row]
  if r.kind != rkProp or not hasExtraButton(r.info): return false
  ins.dismissHint()
  let hadInlineColor = ins.fEditKind == ekCombo and ins.fEditRow == row and
                       r.info.kind == pkColor
  let pendingText = if hadInlineColor: ins.fEditCombo.text else: ""
  let pendingStart = if hadInlineColor: ins.fEditStart else: ""
  let pendingSelStart = if hadInlineColor: ins.fEditCombo.edit.selStart else: 0
  let pendingSelLen = if hadInlineColor: ins.fEditCombo.edit.selLength else: 0
  let pendingCaret = if hadInlineColor: ins.fEditCombo.edit.caretPos else: 0
  ins.cancelEdit(refocus = true)
  ins.selectRow row
  let target = ins.fTargets[0]
  let prop = r.info.name
  let title = (let n = objectName(target); (if n.len > 0: n & "." else: "") & prop)
  case r.info.kind
  of pkColor:
    let (v, _) = ins.valueOf(r.info)
    var seed = if v.kind == pkColor: v.color else: clBlack
    if hadInlineColor:
      var parsed: PropValue
      if parseText(r.info, pendingText, parsed).len == 0 and parsed.kind == pkColor:
        seed = parsed.color
    var accepted = false
    ins.fHasSeedColor = true
    ins.fSeedColor = seed
    try:
      if ins.onEditColor != nil:
        var col = seed
        if ins.onEditColor(ins, target, prop, col):
          accepted = true
          result = ins.setValue(prop, pvColor(col))
      elif ins.onEditExtra != nil:
        ins.fExtraAccepted = false
        ins.onEditExtra(ins, target, prop)
        accepted = ins.fExtraAccepted
        result = accepted
      else:
        var col = seed
        if pickColor(col, title):
          accepted = true
          result = ins.setValue(prop, pvColor(col))
    finally:
      ins.fHasSeedColor = false
    if not accepted and hadInlineColor:
      ins.restoreColorEdit(row, prop, pendingText, pendingStart,
                           pendingSelStart, pendingSelLen, pendingCaret)
    return result
  of pkFont:
    if ins.onEditFont != nil:
      let (v, _) = ins.valueOf(r.info)
      let orig = if v.kind == pkFont: v.font else: font()
      var spec = orig
      if ins.onEditFont(ins, target, prop, spec):
        return ins.setFontValue(prop, spec, preserveColor = (spec.color == orig.color))
      return false
    if ins.onEditExtra != nil:
      ins.fExtraAccepted = false
      ins.onEditExtra(ins, target, prop)
      return ins.fExtraAccepted
    let (v, _) = ins.valueOf(r.info)
    var spec = if v.kind == pkFont: v.font else: font()
    let customProj = ins.onGetFontFamilies != nil
    let proj = if customProj: ins.onGetFontFamilies(ins, target) else: @[]
    if pickFont(spec, title, proj, useRegistered = not customProj):
      return ins.setFontValue(prop, spec, preserveColor = true)
    return false
  of ExtraKinds:
    if ins.onEditExtra != nil:
      ins.fExtraAccepted = false
      ins.onEditExtra(ins, target, prop)
      return ins.fExtraAccepted
    return false
  else:
    return false

proc openExtra*(ins: ObjectInspector, name: string): bool {.discardable.} =
  ## Runs the "..." dialog editor for property `name`.
  ins.openExtra(ins.findRowByKey(name))

proc beginEdit*(ins: ObjectInspector, row: int, openList = true): bool {.discardable.} =
  ## Starts editing the value of row `row` in place. Composite rows expand
  ## instead, set elements toggle, lists and images call `openExtra`.
  if row < 0 or row >= ins.fRows.len or ins.fTargets.len == 0: return false
  let r = ins.fRows[row]
  if r.kind != rkProp: return false
  ins.dismissHint()
  ins.endEditor(refocus = true)
  ins.selectRow row
  ins.fError = ""
  let (v, mixed) = ins.valueOf(r.info)
  if r.expandable:
    ins.setExpanded(r.key, not r.expanded)
    return false
  if isSetElement(r.info):
    return ins.applyValue(r, pvBool(not (v.kind == pkBool and v.b)))
  if r.info.kind in ExtraKinds:
    discard ins.openExtra(row)
    return false
  ins.fEditRow = row
  ins.scrollRowIntoView(row)
  if isFamilyProp(r.info):
    let c = ins.fEditCombo
    ins.fColorEdit = false
    ins.fImageList = nil
    c.autoComplete = true
    c.dropStyle = lbStandard
    c.style = csDropDown
    var items = ins.fontFamilyItems
    c.items = items
    c.text = if mixed: "" else: v.s
    ins.fEditKind = ekCombo
    ins.fEditStart = ins.editorState
    ins.layoutEditor()
    c.visible = true
    c.setFocus()
    c.edit.selectAll()
    if openList: c.dropDown()
    ins.invalidate()
    return true
  if isImageIndexProp(r.info):
    let il = ins.linkedImageList()
    if il != nil:
      let c = ins.fEditCombo
      ins.fColorEdit = false
      ins.fImageList = il
      c.autoComplete = false
      c.dropStyle = lbOwnerDraw
      c.style = csDropDown
      var items = @[imageIndexLabel(il, -1)]
      for k in 0 ..< il.count:
        items.add imageIndexLabel(il, k)
      c.items = items
      if mixed:
        c.itemIndex = -1
        c.text = ""
      elif v.i >= -1 and v.i < il.count:
        c.itemIndex = v.i + 1
      else:
        c.itemIndex = -1
        c.text = $v.i
      ins.fEditKind = ekCombo
      ins.fEditStart = ins.editorState
      ins.layoutEditor()
      c.visible = true
      c.setFocus()
      c.edit.selectAll()
      if openList: c.dropDown()
      ins.invalidate()
      return true
  case r.info.kind
  of pkString, pkInt, pkFloat:
    ins.fEditKind = ekText
    let shown = if mixed: "" else: valueText(r.info, v)
    # an Edit holds one line: line breaks would be lost without a trace
    ins.fEditEscaped = r.info.kind == pkString and shown.hasBreaks
    ins.fEditText.text = if ins.fEditEscaped: shown.escapeBreaks else: shown
    ins.fEditStart = ins.editorState
    ins.layoutEditor()
    ins.fEditText.visible = true
    ins.fEditText.setFocus()
    ins.fEditText.selectAll()
  of pkBool, pkEnum, pkColor, pkObject, pkEvent:
    let c = ins.fEditCombo
    ins.fColorEdit = r.info.kind == pkColor
    ins.fImageList = nil
    c.autoComplete = true
    c.dropStyle = if ins.fColorEdit: lbOwnerDraw else: lbStandard
    case r.info.kind
    of pkBool:
      c.style = csDropDownList
      c.items = ["false", "true"]
      c.itemIndex = if mixed: -1 else: (if v.b: 1 else: 0)
    of pkEnum:
      c.style = csDropDownList
      c.items = r.info.enumNames
      c.itemIndex = if mixed: -1 else: v.i
    of pkColor:
      c.style = csDropDown
      var names: seq[string]
      for (n, _) in Palette: names.add n
      c.items = names
      c.text = if mixed: "" else: v.color.toHex
    of pkObject:
      c.style = csDropDownList
      ins.fChoices = ins.choicesFor(r.info)
      var names = @["(none)"]
      for o in ins.fChoices: names.add objName(o)
      c.items = names
      var idx = -1
      if not mixed:
        idx = 0
        for i, o in ins.fChoices:
          if o == v.obj: idx = i + 1
      c.itemIndex = idx
    else: # pkEvent
      c.style = csDropDown
      var names = ins.fHandlers
      if ins.onGetHandlers != nil:
        for n in ins.onGetHandlers(ins, ins.fTargets[0], r.info.name):
          if n notin names: names.add n
      c.items = names
      c.text = if mixed: "" else: v.handler
    ins.fEditKind = ekCombo
    ins.fEditStart = ins.editorState
    ins.layoutEditor()
    c.visible = true
    c.setFocus()
    if r.info.kind notin {pkColor, pkEvent}:
      if openList: c.dropDown()
    else:
      c.edit.selectAll()
      if openList and r.info.kind == pkColor: c.dropDown()
  else:
    ins.fEditRow = -1
    return false
  ins.invalidate()
  true

proc beginEdit*(ins: ObjectInspector, name: string, openList = true): bool {.discardable.} =
  ins.beginEdit(ins.findRowByKey(name), openList)

proc nextEditable(ins: ObjectInspector, from0, step: int): int =
  var i = from0 + step
  while i in 0 ..< ins.fRows.len:
    let r = ins.fRows[i]
    if r.kind == rkProp and not r.expandable and
       r.info.kind notin ExtraKinds and not isSetElement(r.info):
      return i
    i += step
  -1

proc editorKey(ins: ObjectInspector, key: var Key, shift: ShiftState) =
  if ins.fEditKind == ekNone: return
  if key == keyEnter and shift == {ssCtrl}:
    let row = ins.fEditRow
    if row in 0 ..< ins.fRows.len and hasExtraButton(ins.fRows[row].info):
      key = Key(0)
      discard ins.openExtra(row)
      return
    # a row without a "..." button: Ctrl+Enter commits like Enter
  if key == keyEnter:
    key = Key(0)
    ins.commitEdit()
  elif key == keyEscape:
    key = Key(0)
    ins.cancelEdit()
  elif key == keyTab:
    key = Key(0)
    let cur = ins.fEditRow
    if ins.commitEdit():
      let n = ins.nextEditable(cur, if ssShift in shift: -1 else: 1)
      if n >= 0: ins.beginEdit(n, openList = false)

proc defaultHandlerName(target: Obj, event: string): string =
  let n = objectName(target)
  let ev = if event.startsWith("on") and event.len > 2: event[2 .. ^1] else: event
  (if n.len > 0: n else: "object") & ev

# ------------------------------------------------------------------- painting

proc boldFont(f: FontSpec): FontSpec =
  result = f
  result.style.incl fsBold

proc drawColorSwatch(c: Canvas, r: RectF, col: Color, t: Theme) =
  # checker for transparency
  c.fillRect(r, t.surface)
  if col.a < 255:
    let h = r.w / 2
    c.fillRect(rectF(r.x, r.y, h, r.h / 2), t.border)
    c.fillRect(rectF(r.x + h, r.y + r.h / 2, h, r.h / 2), t.border)
  c.fillRect(r, col)
  c.frameRect(r, t.borderStrong, 1)

proc drawImageThumb(c: Canvas, box: RectF, il: ImageList, index: int, t: Theme) =
  c.fillRect(box, t.surface)
  let img = if il != nil: il.image(index) else: nil
  if img != nil:
    let iw = max(il.width, 1'f32)
    let ih = max(il.height, 1'f32)
    let s = min(box.w / iw, box.h / ih)
    let w = iw * s
    let h = ih * s
    c.drawImage(img, rectF(box.x + (box.w - w) / 2, box.y + (box.h - h) / 2, w, h))
  c.frameRect(box, t.border, 1)

method paint*(ins: ObjectInspector, c: Canvas) =
  let t = ins.theme
  let enabled = ins.isEnabled
  let fnt = ins.font
  let bold = boldFont(fnt)
  let r = ins.clientRect
  c.fillRoundRect(r, t.radius, if enabled: t.surface else: t.surfaceAlt)
  let vp = ins.viewport
  let hl = ins.headerLayout()
  # --- title
  let title = ins.titleText()
  c.fillRect(rectF(1, 1, r.w - 2, hl.titleH - 1), t.surfaceAlt)
  if hl.titleRect.w > 0:
    c.textRect(title, bold, hl.titleRect,
               if ins.fTargets.len > 0: t.text else: t.textMuted, taLeft, vaCenter)
  # --- tabs
  c.line(1, hl.topH, r.w - 1, hl.topH, t.border, 1)
  for tb in InspectorTab:
    let tr = hl.tabs[tb]
    let active = tb == ins.fTab
    c.textRect(if tb == itProperties: "Properties" else: "Events", if active: bold else: fnt,
               tr, if active: t.text else: t.textMuted, taCenter, vaCenter)
    if active and tr.w > 12:
      c.fillRect(rectF(tr.x + 6, hl.topH - 2, tr.w - 12, 2), t.accent)
    elif active and tr.w > 0:
      c.fillRect(rectF(tr.x, hl.topH - 2, tr.w, 2), t.accent)
    let hpart = if tb == itProperties: hpProperties else: hpEvents
    if ins.focused and ins.fHeaderFocus == hpart:
      drawFocusRing(c, tr.inflate(-1), t, 3)
  let tg = hl.toggle
  let toggleText =
    if ins.fFlat: "A-Z"
    elif hl.toggleCompact: "Grp"
    else: "Groups"
  c.fillRoundRect(tg, 4, if ins.fFlat: t.selection else: t.hover)
  c.textRect(toggleText, fnt, tg,
             if ins.fFlat: t.selectionText else: t.text, taCenter, vaCenter)
  if ins.focused and ins.fHeaderFocus == hpToggle:
    drawFocusRing(c, tg, t, 4)
  # --- rows
  c.pushClip(vp)
  let firstRow = max(int(floor(ins.scrollPosY / float64(RowH))), 0)
  let lastRow = min(int(ceil((ins.scrollPosY + float64(vp.h)) / float64(RowH))), ins.fRows.len)
  let focused = ins.focused or ins.fEditKind != ekNone
  for i in firstRow ..< lastRow:
    let row = ins.fRows[i]
    let rr = ins.rowRect(i)
    let sel = i == ins.fSel
    if row.kind == rkCategory:
      c.fillRect(rr, t.surfaceAlt)
      drawChevron(c, pointF(rr.x + 12, rr.y + rr.h / 2), row.expanded, t.textMuted)
      c.textRect(categoryName(row.cat), bold, rectF(rr.x + 24, rr.y, rr.w - 28, rr.h),
                 t.text, taLeft, vaCenter)
      if sel and focused:
        c.strokeRoundRect(rectF(rr.x + 1, rr.y, rr.w - 2, rr.h), 2, t.focusRing, 1)
    else:
      let nr = ins.nameRect(i)
      if sel:
        c.fillRect(rectF(nr.x, nr.y, nr.w, nr.h),
                   if focused and enabled: t.selection else: t.selectionInactive)
      elif i == ins.fHot:
        c.fillRect(rectF(nr.x, nr.y, nr.w, nr.h), t.hover)
      var nx = nr.x + 8 + float32(row.level) * 16
      if row.expandable:
        drawChevron(c, pointF(nx + 3, rr.y + rr.h / 2), row.expanded,
                    if sel and focused: t.selectionText else: t.textMuted)
      nx += IndentW
      let leafName = row.info.name[row.info.name.rfind('.') + 1 .. ^1]
      let nameFont = if ins.isOverridden != nil and ins.rowValue(i).overridden: bold else: fnt
      c.textRect(leafName, nameFont, rectF(nx, rr.y, max(nr.right - nx - 4, 0), rr.h),
                 if sel and focused and enabled: t.selectionText
                 elif not enabled: t.textDisabled else: t.text, taLeft, vaCenter)
      # value cell
      let vr = ins.valueRect(i)
      let hasExtra = hasExtraButton(row.info)
      if not (ins.fEditKind != ekNone and ins.fEditRow == i):
        let rv = ins.rowValue(i)
        let v = rv.value
        let mixed = rv.mixed
        let vf = if rv.modified: bold else: fnt
        var tx = vr.x + 6
        if not mixed:
          if row.info.kind == pkColor:
            c.drawColorSwatch(rectF(tx, vr.y + 5, 14, vr.h - 10), v.color, t)
            tx += 20
          elif isImageIndexProp(row.info):
            let il = ins.linkedImageList()
            if il != nil and v.i >= 0 and il.image(v.i) != nil:
              let sz = vr.h - 8
              c.drawImageThumb(rectF(tx, vr.y + 4, sz, sz), il, v.i, t)
              tx += sz + 6
          elif isSetElement(row.info):
            drawCheckGlyph(c, rectF(tx, vr.y + (vr.h - CheckSize) / 2, CheckSize, CheckSize),
                           if v.b: cbChecked else: cbUnchecked, t, enabled)
            tx += CheckSize + 6
          let txt = if isSetElement(row.info): (if v.b: "true" else: "false")
                    else: valueText(row.info, v)
          c.textRect(txt, vf, rectF(tx, vr.y, max(vr.right - tx - (if hasExtra: ExtraBtnReserve else: 4), 0), vr.h),
                     if row.info.kind in ExtraKinds and txt.startsWith("("): t.textMuted
                     else: t.text, taLeft, vaCenter)
      if hasExtra:
        let br = ins.extraButtonRect(i)
        if not br.isEmpty:
          let hotBtn = i == ins.fHot and ins.fHotExtra
          c.fillRoundRect(br, 3, if hotBtn: t.pressed else: t.hover)
          c.strokeRoundRect(br, 3, if hotBtn: t.borderStrong else: t.border, 1)
          c.textRect("...", fnt, br, t.text, taCenter, vaCenter)
    c.line(rr.x, rr.bottom - 0.5, rr.right, rr.bottom - 0.5, t.border, 1)
    if row.kind == rkProp:
      c.line(ins.fSplit - 0.5, rr.y, ins.fSplit - 0.5, rr.bottom, t.border, 1)
  # the divider below the last row
  let endY = ins.rowRect(ins.fRows.len).y
  if endY < vp.bottom:
    c.line(ins.fSplit - 0.5, endY, ins.fSplit - 0.5, vp.bottom, t.border, 1)
  c.popClip()
  # --- error line
  if ins.fError.len > 0:
    if ins.fEditKind != ekNone:
      let er = ins.valueRect(ins.fEditRow).intersect(vp)
      if not er.isEmpty:
        c.strokeRoundRect(rectF(er.x, er.y, er.w, er.h), 2, t.danger, 1.5)
    c.fillRect(rectF(1, r.h - 23, r.w - 2, 22), t.surface)
    c.textRect(ins.fError, fnt, rectF(8, r.h - 22, r.w - 16, 20), t.danger, taLeft, vaCenter)
  c.strokeRoundRect(r, t.radius, if ins.focused: t.focusRing else: t.borderStrong,
                    if ins.focused: t.focusRingWidth else: t.borderWidth)
  procCall paint(Control(ins), c)

# ----------------------------------------------------------------------- input

method canFocus*(ins: ObjectInspector): bool = ins.isVisible and ins.isEnabled

method scrollLineSize*(ins: ObjectInspector): SizeF = sizeF(20, RowH)

method contentScrolled*(ins: ObjectInspector) =
  ins.dismissHint()
  procCall contentScrolled(ScrollingControl(ins))
  ins.layoutEditor()

method doResize*(ins: ObjectInspector) =
  ins.dismissHint()
  procCall doResize(ScrollingControl(ins))
  ins.fSplit = clamp(ins.fSplitWanted, 60, max(ins.width - 80, 60))
  ins.layoutEditor()

proc rowAt(ins: ObjectInspector, y: float32): int =
  let vp = ins.viewport
  if y < vp.y or y >= vp.bottom: return -1
  let i = int(floor((float64(y - vp.y) + ins.scrollPosY) / float64(RowH)))
  if i in 0 ..< ins.fRows.len: i else: -1

proc handleDouble(ins: ObjectInspector, i: int)

proc onDivider(ins: ObjectInspector, x, y: float32): bool =
  ## Whether the line between the columns can be grabbed here.
  if abs(x - ins.fSplit) > 5 or y < ins.viewport.y or y >= ins.viewport.bottom: return false
  let i = ins.rowAt(y)
  i < 0 or ins.fRows[i].kind != rkCategory      # a category has no columns

method doMouseDown*(ins: ObjectInspector, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  ins.dismissHint()
  if button == mbLeft:
    if ins.fEditKind != ekNone and y >= ins.viewport.y:
      let hitRow = ins.rowAt(y)
      if hitRow == ins.fEditRow and hitRow in 0 ..< ins.fRows.len and
         ins.fRows[hitRow].kind == rkProp and
         ins.fRows[hitRow].info.kind in PickerKinds:
        let br = ins.extraButtonRect(hitRow)
        if not br.isEmpty and x >= br.x - 4:
          discard ins.openExtra(hitRow)
          procCall doMouseDown(Control(ins), button, shift, x, y)
          return
    if ins.fEditKind != ekNone:
      if not ins.commitEdit(): ins.endEditor(refocus = true)
    ins.setFocus()
    let hl = ins.headerLayout()
    if ins.fHeaderFocus != hpNone:
      ins.fHeaderFocus = hpNone
      ins.invalidate()
    if y < hl.topH:
      if hl.toggle.contains(pointF(x, y)):
        ins.sortedFlat = not ins.fFlat
      else:
        for tb in InspectorTab:
          if hl.tabs[tb].contains(pointF(x, y)):
            ins.tab = tb
            break
    elif ins.onDivider(x, y):
      if ssDouble in shift: ins.fitNameColumn()
      else: ins.fDragSplit = true
    else:
      let i = ins.rowAt(y)
      if i >= 0:
        let r = ins.fRows[i]
        ins.selectRow i
        if r.kind == rkCategory:
          ins.setExpanded(r.key, not r.expanded)
        elif r.expandable and x < ins.nameRect(i).x + 8 + float32(r.level) * 16 + IndentW + 2:
          ins.setExpanded(r.key, not r.expanded)
        elif x >= ins.fSplit:
          let br = ins.extraButtonRect(i)
          let onExtraBtn = not br.isEmpty and x >= br.x - 4
          if r.info.kind in ExtraKinds:
            if onExtraBtn: discard ins.openExtra(i)
          elif r.info.kind in PickerKinds and onExtraBtn:
            discard ins.openExtra(i)
          elif ssDouble in shift and r.info.kind in {pkBool, pkEnum, pkEvent}:
            ins.handleDouble(i)
          else:
            ins.beginEdit(i)
  elif button == mbRight:
    ins.setFocus()
    if ins.fHeaderFocus != hpNone:
      ins.fHeaderFocus = hpNone
      ins.invalidate()
    if ins.fEditKind != ekNone:
      if not ins.commitEdit(): ins.endEditor(refocus = true)
    if y >= ins.headerLayout().topH:
      let i = ins.rowAt(y)
      if i >= 0: ins.selectRow i
  procCall doMouseDown(Control(ins), button, shift, x, y)

proc cycleValue(ins: ObjectInspector, row: Row) =
  let (v, _) = ins.valueOf(row.info)
  case row.info.kind
  of pkBool: discard ins.applyValue(row, pvBool(not v.b))
  of pkEnum:
    discard ins.applyValue(row, pvEnum((v.i + 1) mod max(row.info.enumNames.len, 1)))
  else: discard

proc handleDouble(ins: ObjectInspector, i: int) =
  ## Double click on a row: cycle enums/bools, create a handler for events.
  let row = ins.fRows[i]
  if row.kind != rkProp: return
  case row.info.kind
  of pkBool, pkEnum:
    ins.endEditor(refocus = true)
    ins.cycleValue(row)
  of pkEvent:
    let (v, mixed) = ins.valueOf(row.info)
    if mixed or v.handler.len > 0: return
    ins.endEditor(refocus = true)
    if ins.designer != nil: ins.designer.beginGroup()
    try:
      for t in ins.fTargets:
        let q = infoFor(t, row.info.name)
        if q == nil: continue
        var name = ""
        if ins.onCreateHandler != nil: name = ins.onCreateHandler(ins, t, q.name)
        else: name = defaultHandlerName(t, q.name)
        if name.len == 0: continue
        if ins.vetoed(t, q.name, pvEvent(name)): continue
        try: ins.assign(t, q, q.name, pvEvent(name))
        except CatchableError as e: ins.fError = e.msg
    finally:
      if ins.designer != nil: ins.designer.endGroup()
    ins.dropValueCache()
    ins.invalidate()
  else: discard

method doMouseUp*(ins: ObjectInspector, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if ins.fDragSplit:
    ins.fDragSplit = false
    let want = if ins.onDivider(x, y): crSizeWE else: crDefault
    if ins.cursor != want: ins.cursor = want
  procCall doMouseUp(Control(ins), button, shift, x, y)
  if button == mbRight and ins.onContextMenu != nil:
    let i = if y >= ins.headerLayout().topH: ins.rowAt(y) else: -1
    ins.onContextMenu(ins, (if i >= 0 and ins.fRows[i].kind == rkProp: ins.fRows[i].key else: ""),
                      pointF(x, y))

method doMouseMove*(ins: ObjectInspector, shift: ShiftState, x, y: float32) =
  if ins.fDragSplit and ssLeft in shift:
    ins.dismissHint()
    ins.splitX = clamp(x, 60, max(ins.width - 80, 60))
  else:
    ins.fDragSplit = false
    let h = ins.rowAt(y)
    let overExtra = h >= 0 and ins.extraButtonRect(h).contains(pointF(x, y))
    if h != ins.fHot or overExtra != ins.fHotExtra:
      ins.fHot = h
      ins.fHotExtra = overExtra
      ins.invalidate()
    let want = if ins.onDivider(x, y): crSizeWE else: crDefault
    if ins.cursor != want: ins.cursor = want
  procCall doMouseMove(Control(ins), shift, x, y)

method captureLost*(ins: ObjectInspector) =
  ins.fDragSplit = false
  if ins.cursor != crDefault: ins.cursor = crDefault
  procCall captureLost(ScrollingControl(ins))

method doMouseLeave*(ins: ObjectInspector) =
  if ins.fHot != -1 or ins.fHotExtra:
    ins.fHot = -1
    ins.fHotExtra = false
    ins.invalidate()
  if not ins.fDragSplit and ins.cursor != crDefault:
    ins.cursor = crDefault
  procCall doMouseLeave(Control(ins))

method doExit*(ins: ObjectInspector) =
  ins.dismissHint()
  if ins.fHeaderFocus != hpNone:
    ins.fHeaderFocus = hpNone
    ins.invalidate()
  procCall doExit(ScrollingControl(ins))

method releaseResources*(ins: ObjectInspector) =
  ins.dismissHint()
  procCall releaseResources(ScrollingControl(ins))

method doKeyDown*(ins: ObjectInspector, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(ins), key, shift)
  if key == Key(0) or ins.fEditKind != ekNone: return
  if key == keyEnter and shift == {ssCtrl}:
    if ins.fSel in 0 ..< ins.fRows.len and ins.fRows[ins.fSel].kind == rkProp and
       hasExtraButton(ins.fRows[ins.fSel].info):
      key = Key(0)
      discard ins.openExtra(ins.fSel)
    return
  if shift * {ssCtrl, ssAlt, ssSuper} != {}: return
  let n = ins.fRows.len
  if ins.fHeaderFocus != hpNone:
    var handled = true
    case key
    of keyLeft:
      if ins.fHeaderFocus > hpProperties:
        ins.fHeaderFocus = pred(ins.fHeaderFocus)
        ins.invalidate()
    of keyRight:
      if ins.fHeaderFocus < hpToggle:
        ins.fHeaderFocus = succ(ins.fHeaderFocus)
        ins.invalidate()
    of keyEnter, keySpace:
      case ins.fHeaderFocus
      of hpProperties: ins.tab = itProperties
      of hpEvents: ins.tab = itEvents
      of hpToggle: ins.sortedFlat = not ins.fFlat
      of hpNone: discard
    of keyDown, keyEscape:
      ins.fHeaderFocus = hpNone
      ins.invalidate()
    of keyTab:
      if ssShift in shift:
        if ins.fHeaderFocus > hpProperties:
          ins.fHeaderFocus = pred(ins.fHeaderFocus)
          ins.invalidate()
        else:
          ins.fHeaderFocus = hpNone
          ins.invalidate()
          handled = false
      else:
        if ins.fHeaderFocus < hpToggle:
          ins.fHeaderFocus = succ(ins.fHeaderFocus)
          ins.invalidate()
        else:
          ins.fHeaderFocus = hpNone
          ins.invalidate()
          if n == 0: handled = false
    else: handled = false
    if handled: key = Key(0)
    return
  var handled = true
  if key == keyDown: ins.selectRow min(ins.fSel + 1, n - 1)
  elif key == keyUp: ins.selectRow max(ins.fSel - 1, 0)
  elif key == keyHome: ins.selectRow 0
  elif key == keyEnd: ins.selectRow n - 1
  elif key == keyPageDown:
    ins.selectRow min(ins.fSel + max(int(ins.viewport.h / RowH) - 1, 1), n - 1)
  elif key == keyPageUp:
    ins.selectRow max(ins.fSel - max(int(ins.viewport.h / RowH) - 1, 1), 0)
  elif key == keyDelete and ins.fSel in 0 ..< n and
       ins.fRows[ins.fSel].kind == rkProp and
       ins.fRows[ins.fSel].info.kind in {pkImage, pkImages}:
    # Delete clears a picture / an image list
    let r = ins.fRows[ins.fSel]
    discard ins.applyValue(r, if r.info.kind == pkImage: PropValue(kind: pkImage, image: nil)
                              else: PropValue(kind: pkImages, imgs: @[]))
  elif key == keyEnter or key == keySpace:
    if ins.fSel in 0 ..< n:
      let r = ins.fRows[ins.fSel]
      if r.kind == rkCategory: ins.setExpanded(r.key, not r.expanded)
      else: ins.beginEdit(ins.fSel)
  elif key == keyRight or key == keyLeft:
    if ins.fSel in 0 ..< n:
      let r = ins.fRows[ins.fSel]
      if r.expandable and r.expanded == (key == keyLeft):
        ins.setExpanded(r.key, key == keyRight)
      else: handled = false
  elif key == keyTab:
    if ssShift in shift:
      let nx = if ins.fSel in 0 ..< n: ins.nextEditable(ins.fSel, -1) else: -1
      if nx >= 0: ins.beginEdit(nx, openList = false)
      else:
        ins.fHeaderFocus = hpToggle
        ins.invalidate()
    elif ins.fSel in 0 ..< n:
      let nx = ins.nextEditable(ins.fSel, 1)
      if nx >= 0: ins.beginEdit(nx, openList = false)
      else: handled = false
    else: handled = false
  else: handled = false
  if handled: key = Key(0)

proc dispatchDouble*(ins: ObjectInspector, i: int) =
  ## What a double click on row `i` does (also callable from code).
  if i in 0 ..< ins.fRows.len: ins.handleDouble(i)

# ------------------------------------------------------------------- creation

proc initObjectInspector*(ins: ObjectInspector, owner: Component = nil) =
  ins.initScrollingControl(owner)
  ins.setBounds(0, 0, 300, 420)
  ins.tabStop = true
  ins.padding = spacing(0, TopH, 0, 0)
  ins.hScrollMode = sbmNever
  ins.fSplit = 130
  ins.fSplitWanted = 130
  ins.fSel = -1
  ins.fHot = -1
  ins.fEditRow = -1
  ins.fShowClippedHints = true
  ins.fOpen = initHashSet[string]()
  # editors (children, hidden until used)
  let e = newEdit(ins)
  e.visible = false
  e.tabStop = false
  e.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
    ins.editorKey(key, shift)
  e.onExit = proc(s: Control) =
    if ins.fEditKind == ekText:
      if not ins.commitEdit(refocus = false): ins.endEditor(refocus = false)
  ins.fEditText = e
  let cb = newComboBox(ins, csDropDownList)
  cb.visible = false
  cb.tabStop = false
  cb.edit.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
    ins.editorKey(key, shift)
  cb.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
    ins.editorKey(key, shift)
  cb.onSelect = proc(s: Control) =
    if ins.fEditKind == ekCombo: ins.commitEdit()
  cb.onExit = proc(s: Control) =
    if ins.fEditKind == ekCombo and not cb.droppedDown:
      if not ins.commitEdit(refocus = false): ins.endEditor(refocus = false)
  cb.onDrawItem = proc(s: Control, cv: Canvas, index: int, rect: RectF,
                                state: ItemStates) =
    if not ins.fColorEdit and ins.fImageList == nil: return
    let t = ins.theme
    if isSelected in state: cv.fillRect(rect, t.selection)
    elif isHot in state: cv.fillRect(rect, t.hover)
    if ins.fColorEdit:
      if index in 0 ..< Palette.len:
        cv.drawColorSwatch(rectF(rect.x + 6, rect.y + 4, 14, rect.h - 8), Palette[index][1], t)
        cv.textRect(Palette[index][0], ins.font, rectF(rect.x + 26, rect.y, rect.w - 30, rect.h),
                    if isSelected in state: t.selectionText else: t.text, taLeft, vaCenter)
    elif ins.fImageList != nil:
      let il = ins.fImageList
      let imgIdx = index - 1
      let boxSize = max(rect.h - 4, 12'f32)
      let box = rectF(rect.x + 6, rect.y + (rect.h - boxSize) / 2, boxSize, boxSize)
      if imgIdx >= 0:
        cv.drawImageThumb(box, il, imgIdx, t)
      else:
        cv.fillRect(box, t.surface)
        cv.frameRect(box, t.border, 1)
      let tx = box.right + 8
      let txt = imageIndexLabel(il, imgIdx)
      let tc =
        if isSelected in state: t.selectionText
        elif imgIdx < 0: t.textMuted
        else: t.text
      cv.textRect(txt, ins.font, rectF(tx, rect.y, max(rect.right - tx - 4, 0), rect.h),
                  tc, taLeft, vaCenter)
  ins.fEditCombo = cb
  # a double click on an editor (it covers the value cell) acts on the row
  let dbl = proc(s: Control) =
    if ins.fEditKind == ekCombo:
      let row = ins.fEditRow
      ins.handleDouble(row)
  cb.onDblClick = dbl
  cb.edit.onDblClick = dbl

proc newObjectInspector*(parent: Container = nil, left = 0'f32, top = 0'f32,
                         width = -1'f32, height = -1'f32): ObjectInspector {.discardable.} =
  new result
  result.initObjectInspector(parent)
  result.placeControl(parent, left, top, width, height)

registerClass(ObjectInspector, parent = ScrollingControl, kids = noKids()):
  category Appearance:
    sortedFlat: bool
    splitX: float32
  category Data:
    target: Component

include inspector_accessibility
