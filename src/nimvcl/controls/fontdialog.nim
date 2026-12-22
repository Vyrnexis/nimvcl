## Reusable modal font dialog (`FontDialogForm`, `FontDialog`, `pickFont`) and
## grouped font family discovery shared with `ObjectInspector`.
##
## `FontDialogForm` lets the user pick a font family (grouped into Bundled,
## Project, and System families with quick filtering), logical size (spin box
## plus preset sizes), and style flags (`fsBold`, `fsItalic`, `fsUnderline`,
## `fsStrikeOut`), with a live preview. Any existing `FontSpec.color` is
## preserved and reflected in the preview.
##
## Modal API:
##
## * `pickFont(spec, title, projectFamilies, useRegistered): bool` — opens the
##   modal dialog; returns `true` and updates `spec` once on OK. Esc, Cancel,
##   or closing the window returns `false` and preserves the initial `FontSpec`.
## * `FontDialog` component (`newFontDialog`, `execute` / `executeModal`) —
##   reusable VCL-style dialog component with `title`, `font`,
##   `projectFamilies`, `useRegisteredFamilies`, `previewText`, `minSize`,
##   `maxSize`, and a testable `runModal` hook.
## * `newFontDlg` — builds `FontDialogForm` without showing it (for headless
##   tests and custom hosts).

import std/[strutils, sets, math]
import ../graphics/[color, geometry, canvas, font]
import ../core/[types, component, control, form, theme]
import ../dsl/formmacro
import ./[common, label, button, edit, spinedit, checkbox, panel, listbox,
          paintbox, viewsupport]

const
  FontGroupBundled* = "-- Bundled --"
  FontGroupProject* = "-- Project --"
  FontGroupSystem* = "-- System (may be missing on other machines) --"
    ## Group headers of grouped font family lists; not selectable.

  DefaultPreviewText* = "AaBbYyZz 0123456789"
  DefaultFontSizes* = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72]
  DefaultMinFontSize* = 4
  DefaultMaxFontSize* = 200

  DlgPad = 14'f32
  Gap = 8'f32
  BtnW = 88'f32
  BtnH = 28'f32
  DlgW = 480'f32
  DlgH = 436'f32

# ------------------------------------------------------- shared discovery

proc isFontGroupHeader*(s: string): bool =
  ## True when `s` is one of the non-selectable group header strings.
  s in [FontGroupBundled, FontGroupProject, FontGroupSystem]

proc collectFontFamilies*(projectFamilies: openArray[string]): seq[string] =
  ## Grouped font family list shared by `FontDialog` and `ObjectInspector`:
  ## `FontGroupBundled` (`sans`, `mono`), `FontGroupProject` (`projectFamilies`),
  ## and `FontGroupSystem` (`systemFontFamilies()`), deduplicated
  ## case-insensitively. Empty groups omit their header.
  result = @[FontGroupBundled, DefaultFamily, MonoFamily]
  var seen = [DefaultFamily.toLowerAscii, MonoFamily.toLowerAscii].toHashSet
  var group: seq[string]
  for n in projectFamilies:
    if n.len > 0 and not seen.containsOrIncl(n.toLowerAscii):
      group.add n
  if group.len > 0:
    result.add FontGroupProject
    result.add group
  group.setLen 0
  for n in systemFontFamilies():
    if n.len > 0 and not seen.containsOrIncl(n.toLowerAscii):
      group.add n
  if group.len > 0:
    result.add FontGroupSystem
    result.add group

proc defaultFontFamilies*(): seq[string] =
  ## Grouped font families using `registeredFontFamilies()` for the Project
  ## group.
  collectFontFamilies(registeredFontFamilies())

proc filterFontFamilyItems(allItems: seq[string], query: string): seq[string] =
  ## Filters grouped family items by case-insensitive substring `query`,
  ## keeping group headers only when their group has at least one match.
  result = @[]
  let q = query.strip.toLowerAscii
  if q.len == 0: return allItems
  var pendingHeader = ""
  var groupHasMatch = false
  for item in allItems:
    if isFontGroupHeader(item):
      pendingHeader = item
      groupHasMatch = false
    elif q in item.toLowerAscii:
      if not groupHasMatch and pendingHeader.len > 0:
        result.add pendingHeader
        groupHasMatch = true
      result.add item

func firstSelectableIndex(items: openArray[string]): int =
  for i, s in items:
    if not isFontGroupHeader(s): return i
  -1

func lastSelectableIndex(items: openArray[string]): int =
  for i in countdown(items.high, 0):
    if not isFontGroupHeader(items[i]): return i
  -1

func stepSelectableIndex(items: openArray[string], start, delta: int): int =
  if items.len == 0: return -1
  var i = clamp(start + delta, 0, items.high)
  let dir = if delta >= 0: 1 else: -1
  while i in 0 ..< items.len and isFontGroupHeader(items[i]):
    i += dir
  if i in 0 ..< items.len: return i
  # Reached an edge header; fall back to the nearest selectable item.
  if dir > 0: lastSelectableIndex(items) else: firstSelectableIndex(items)

func findFamilyIndex(items: openArray[string], family: string): int =
  let want = if family.strip.len == 0: DefaultFamily else: family.strip
  for i, s in items:
    if not isFontGroupHeader(s) and cmpIgnoreCase(s, want) == 0:
      return i
  -1

func formatFontSummary(spec: FontSpec): string =
  let fam = if spec.family.len > 0: spec.family else: DefaultFamily
  let sz = if abs(spec.size - round(spec.size)) < 0.001'f32: $int(round(spec.size))
           else: formatFloat(spec.size, ffDecimal, 1)
  result = fam & ", " & sz & " px"
  var styles: seq[string]
  if fsBold in spec.style: styles.add "Bold"
  if fsItalic in spec.style: styles.add "Italic"
  if fsUnderline in spec.style: styles.add "Underline"
  if fsStrikeOut in spec.style: styles.add "Strikeout"
  if styles.len > 0:
    result.add ", " & styles.join(" ")

# ---------------------------------------------------------- FontDialogForm

form FontDialogForm:
  borderStyle = bsSingle
  position = poScreenCenter
  var fSelectedFont: FontSpec
  var fAllFamilies: seq[string]
  var fVisibleFamilies: seq[string]
  var fLastFamilyIdx = -1
  var fPreviewText = DefaultPreviewText
  var fSyncing = false
  var fSizeEdited = false
  var fSizes: seq[int]          ## the presets inside the size limits (what `sizeList` shows)

  Label familyLbl:
    caption = "&Family:"
  Edit familyFilter:
    placeholder = "Filter font families..."
  ListBox familyList:
    style = lbOwnerDraw
    itemHeight = 24
    multiSelect = false

  Label sizeLbl:
    caption = "&Size:"
  SpinEdit sizeSpin:
    minValue = DefaultMinFontSize
    maxValue = DefaultMaxFontSize
  ListBox sizeList:
    multiSelect = false

  GroupBox styleBox:
    caption = "Style"
    CheckBox boldCheck:
      caption = "&Bold"
    CheckBox italicCheck:
      caption = "&Italic"
    CheckBox underlineCheck:
      caption = "&Underline"
    CheckBox strikeOutCheck:
      caption = "Strike&out"

  Label previewLbl:
    caption = "Preview:"
  Label summaryLbl:
    muted = true
    alignment = taRight
    autoSize = false
  PaintBox previewBox:
    discard

  Button okBtn:
    caption = "OK"
    isDefault = true
    modalResult = mrOk
  Button cancelBtn:
    caption = "Cancel"
    isCancel = true
    modalResult = mrCancel

  proc fit(self: FontDialogForm) =
    let famW = 248'f32
    let sizeX = DlgPad + famW + 12'f32
    let sizeW = 80'f32
    let styleX = sizeX + sizeW + 12'f32
    let styleW = DlgW - styleX - DlgPad

    self.familyLbl.setBounds(DlgPad, DlgPad, famW, 18)
    self.familyFilter.setBounds(DlgPad, DlgPad + 22, famW, 26)
    self.familyList.setBounds(DlgPad, DlgPad + 54, famW, 198)

    self.sizeLbl.setBounds(sizeX, DlgPad, sizeW, 18)
    self.sizeSpin.setBounds(sizeX, DlgPad + 22, sizeW, 26)
    self.sizeList.setBounds(sizeX, DlgPad + 54, sizeW, 198)

    self.styleBox.setBounds(styleX, DlgPad + 16, styleW, 148)
    let cbW = max(styleW - 20'f32, 60'f32)
    self.boldCheck.setBounds(10, 26, cbW, 24)
    self.italicCheck.setBounds(10, 54, cbW, 24)
    self.underlineCheck.setBounds(10, 82, cbW, 24)
    self.strikeOutCheck.setBounds(10, 110, cbW, 24)

    let py = DlgPad + 262
    self.previewLbl.setBounds(DlgPad, py, 80, 18)
    self.summaryLbl.setBounds(DlgPad + 84, py, DlgW - 2 * DlgPad - 84, 18)
    self.previewBox.setBounds(DlgPad, py + 22, DlgW - 2 * DlgPad, 84)

    let by = DlgH - DlgPad - BtnH
    self.cancelBtn.setBounds(DlgW - DlgPad - BtnW, by, BtnW, BtnH)
    self.okBtn.setBounds(DlgW - DlgPad - 2 * BtnW - Gap, by, BtnW, BtnH)
    self.setBounds(self.left, self.top, DlgW, DlgH)

  onShow:
    let d = FontDialogForm(sender)
    d.activeControl = d.familyList

func selectedFont*(d: FontDialogForm): FontSpec =
  ## The currently chosen `FontSpec` (preserving `color`).
  d.fSelectedFont

func visibleFamilies*(d: FontDialogForm): seq[string] =
  ## Currently visible family list entries (including active group headers).
  d.fVisibleFamilies

func previewText*(d: FontDialogForm): string = d.fPreviewText
proc `previewText=`*(d: FontDialogForm, v: string) =
  d.fPreviewText = if v.len > 0: v else: DefaultPreviewText
  d.previewBox.invalidate()

proc refreshPreview(d: FontDialogForm) =
  d.summaryLbl.caption = formatFontSummary(d.fSelectedFont)
  d.previewBox.invalidate()

proc syncSizeList(d: FontDialogForm) =
  let curSz = int(round(d.fSelectedFont.size))
  var idx = -1
  for i, s in d.fSizes:
    if s == curSz:
      idx = i
      break
  d.sizeList.itemIndex = idx

proc syncFromFont(d: FontDialogForm) =
  d.fSyncing = true
  # a size outside the limits is brought inside (the spin box shows it that way,
  # so OK must return the same); in-range fractions are kept
  let lo = float32(d.sizeSpin.minValue)
  let hi = float32(d.sizeSpin.maxValue)
  if d.fSelectedFont.size < lo: d.fSelectedFont.size = lo
  elif d.fSelectedFont.size > hi: d.fSelectedFont.size = hi
  let idx = findFamilyIndex(d.fVisibleFamilies, d.fSelectedFont.family)
  d.familyList.itemIndex = idx
  d.fLastFamilyIdx = idx
  let clampedSz = clamp(int(round(if d.fSelectedFont.size > 0: d.fSelectedFont.size else: DefaultFontSize)),
                        d.sizeSpin.minValue, d.sizeSpin.maxValue)
  d.sizeSpin.value = clampedSz
  d.syncSizeList()
  d.boldCheck.checked = fsBold in d.fSelectedFont.style
  d.italicCheck.checked = fsItalic in d.fSelectedFont.style
  d.underlineCheck.checked = fsUnderline in d.fSelectedFont.style
  d.strikeOutCheck.checked = fsStrikeOut in d.fSelectedFont.style
  d.fSyncing = false
  d.refreshPreview()

proc setFont*(d: FontDialogForm, spec: FontSpec) =
  ## Loads `spec` into the dialog controls and updates the live preview.
  d.fSizeEdited = false
  d.fSelectedFont = spec
  if d.fSelectedFont.size <= 0:
    d.fSelectedFont.size = DefaultFontSize
  d.syncFromFont()

proc commitSize*(d: FontDialogForm) =
  ## A typed integer can equal the rounded display of a fractional size.
  ## Only replace the original size if the user actually edited it.
  d.sizeSpin.commit()
  if d.fSizeEdited:
    d.fSelectedFont.size = float32(d.sizeSpin.value)
    d.fSizeEdited = false

proc setFilter*(d: FontDialogForm, query: string) =
  ## Filters the visible font family list by `query` (case-insensitive).
  if d.familyFilter.text != query:
    d.fSyncing = true
    d.familyFilter.text = query
    d.fSyncing = false
  let filtered = filterFontFamilyItems(d.fAllFamilies, query)
  d.fVisibleFamilies = filtered
  d.fSyncing = true
  d.familyList.items = filtered
  let idx = findFamilyIndex(filtered, d.fSelectedFont.family)
  d.familyList.itemIndex = idx
  d.fLastFamilyIdx = idx
  d.fSyncing = false
  d.familyList.invalidate()

proc selectFamily*(d: FontDialogForm, family: string): bool {.discardable.} =
  ## Selects `family` in the family list (case-insensitive) and updates the
  ## chosen font. Returns `false` if `family` is a group header or not visible.
  if isFontGroupHeader(family): return false
  let idx = findFamilyIndex(d.fVisibleFamilies, family)
  if idx < 0: return false
  d.fSyncing = true
  d.familyList.itemIndex = idx
  d.fLastFamilyIdx = idx
  d.fSyncing = false
  d.fSelectedFont.family = d.fVisibleFamilies[idx]
  d.refreshPreview()
  true

proc drawFamilyRow(d: FontDialogForm, cv: Canvas, index: int, rect: RectF,
                   state: ItemStates) =
  let t = d.theme
  if index notin 0 ..< d.familyList.count: return
  let text = d.familyList.items[index]
  if isFontGroupHeader(text):
    cv.fillRect(rect, t.surfaceAlt)
    cv.textRect(text, d.font.bold,
                rectF(rect.x + 8, rect.y, max(rect.w - 16, 0), rect.h),
                t.textMuted, taLeft, vaCenter)
  else:
    if isSelected in state:
      cv.fillRect(rect, if d.familyList.focused: t.selection else: t.selectionInactive)
    elif isHot in state:
      cv.fillRect(rect, t.hover)
    let col =
      if isSelected in state and d.familyList.focused: t.selectionText
      else: t.text
    cv.textRect(text, d.font,
                rectF(rect.x + 12, rect.y, max(rect.w - 20, 0), rect.h),
                col, taLeft, vaCenter)

proc paintPreview(d: FontDialogForm, cv: Canvas) =
  let t = d.theme
  let r = d.previewBox.clientRect
  cv.fillRoundRect(r, t.radius, t.surface)
  let inner = r.inflate(-6'f32)
  if not inner.isEmpty:
    cv.pushClip(inner)
    let ink = if d.fSelectedFont.color.a > 0: d.fSelectedFont.color else: t.text
    cv.textRect(d.fPreviewText, d.fSelectedFont, inner, ink, taCenter, vaCenter)
    cv.popClip()
  cv.strokeRoundRect(r, t.radius, t.borderStrong, t.borderWidth)

proc newFontDlg*(initial: FontSpec, title = "Choose Font",
                 projectFamilies: openArray[string] = @[],
                 useRegistered = true,
                 minSize = DefaultMinFontSize,
                 maxSize = DefaultMaxFontSize,
                 previewText = DefaultPreviewText): FontDialogForm =
  ## Builds the font dialog without showing it (for tests and custom hosts).
  ## When `useRegistered` is `true` and `projectFamilies` is empty, families
  ## registered via `registerFontFamily*` populate the Project group. Pass
  ## `useRegistered = false` to supply an explicit (possibly empty) project
  ## family list (matching `ObjectInspector.onGetFontFamilies`).
  result = newFontDialogForm()
  let d = result
  d.caption = title
  d.fPreviewText = if previewText.len > 0: previewText else: DefaultPreviewText
  d.sizeSpin.minValue = max(minSize, 1)
  d.sizeSpin.maxValue = max(maxSize, d.sizeSpin.minValue)
  d.fit()

  d.familyLbl.focusControl = d.familyFilter
  d.sizeLbl.focusControl = d.sizeSpin

  if projectFamilies.len > 0 or not useRegistered:
    d.fAllFamilies = collectFontFamilies(projectFamilies)
  else:
    d.fAllFamilies = defaultFontFamilies()
  d.fVisibleFamilies = d.fAllFamilies
  d.familyList.items = d.fVisibleFamilies

  var sizeStrs: seq[string]
  for s in DefaultFontSizes:
    if s >= d.sizeSpin.minValue and s <= d.sizeSpin.maxValue:
      d.fSizes.add s
      sizeStrs.add $s
  d.sizeList.items = sizeStrs

  d.familyList.onDrawItem = proc(s: Control, cv: Canvas, index: int, rect: RectF,
                                 state: ItemStates) =
    d.drawFamilyRow(cv, index, rect, state)

  d.previewBox.onPaint = proc(s: Control, cv: Canvas) =
    d.paintPreview(cv)

  d.familyFilter.onChange = proc(s: Control) =
    if d.fSyncing: return
    d.setFilter(d.familyFilter.text)

  d.familyFilter.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
    if shift == {} and key == keyDown and d.fVisibleFamilies.len > 0:
      key = Key(0)
      d.familyList.setFocus()
      if d.familyList.itemIndex < 0 or
         isFontGroupHeader(d.fVisibleFamilies[d.familyList.itemIndex]):
        let first = firstSelectableIndex(d.fVisibleFamilies)
        if first >= 0:
          d.familyList.itemIndex = first

  d.familyList.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
    if shift * {ssCtrl, ssAlt, ssSuper} != {} or d.fVisibleFamilies.len == 0: return
    let items = d.fVisibleFamilies
    let cur = d.familyList.itemIndex
    var next = -2
    case key
    of keyDown: next = stepSelectableIndex(items, if cur < 0: -1 else: cur, 1)
    of keyUp: next = stepSelectableIndex(items, if cur < 0: items.len else: cur, -1)
    of keyHome: next = firstSelectableIndex(items)
    of keyEnd: next = lastSelectableIndex(items)
    of keyPageDown:
      let step = max(int(d.familyList.height / 24'f32) - 1, 1)
      next = stepSelectableIndex(items, if cur < 0: 0 else: cur, step)
    of keyPageUp:
      let step = max(int(d.familyList.height / 24'f32) - 1, 1)
      next = stepSelectableIndex(items, if cur < 0: items.high else: cur, -step)
    else: discard
    if next != -2:
      key = Key(0)
      if next >= 0:
        d.familyList.itemIndex = next

  d.familyList.onChange = proc(s: Control) =
    if d.fSyncing: return
    let idx = d.familyList.itemIndex
    if idx notin 0 ..< d.fVisibleFamilies.len: return
    let item = d.fVisibleFamilies[idx]
    if isFontGroupHeader(item):
      d.fSyncing = true
      d.familyList.itemIndex = d.fLastFamilyIdx
      d.fSyncing = false
      return
    d.fLastFamilyIdx = idx
    d.fSelectedFont.family = item
    d.refreshPreview()

  d.sizeSpin.edit.onChange = proc(s: Control) =
    if not d.fSyncing: d.fSizeEdited = true

  d.sizeSpin.onChange = proc(s: Control) =
    if d.fSyncing: return
    d.fSelectedFont.size = float32(d.sizeSpin.value)
    d.fSyncing = true
    d.syncSizeList()
    d.fSyncing = false
    d.refreshPreview()

  d.sizeList.onChange = proc(s: Control) =
    if d.fSyncing: return
    let idx = d.sizeList.itemIndex
    if idx notin 0 ..< d.fSizes.len: return
    let sz = d.fSizes[idx]
    d.fSelectedFont.size = float32(sz)
    d.fSyncing = true
    d.sizeSpin.value = sz
    d.fSyncing = false
    d.refreshPreview()

  proc syncStyles(s: Control) =
    if d.fSyncing: return
    var st: set[FontStyle]
    if d.boldCheck.checked: st.incl fsBold
    if d.italicCheck.checked: st.incl fsItalic
    if d.underlineCheck.checked: st.incl fsUnderline
    if d.strikeOutCheck.checked: st.incl fsStrikeOut
    d.fSelectedFont.style = st
    d.refreshPreview()

  d.boldCheck.onChange = syncStyles
  d.italicCheck.onChange = syncStyles
  d.underlineCheck.onChange = syncStyles
  d.strikeOutCheck.onChange = syncStyles

  d.okBtn.onClick = proc(s: Control) =
    # Commit any typed digits in the size spin box before closing.
    d.commitSize()

  d.setFont(initial)

# --------------------------------------------------- FontDialog & modal API

type
  FontDialog* = ref object of Component
    ## Reusable modal font dialog component (Delphi `TFontDialog` analogue).
    title*: string
    font*: FontSpec
    projectFamilies*: seq[string]
    useRegisteredFamilies*: bool
      ## True (default): fall back to `registeredFontFamilies()` when
      ## `projectFamilies` is empty. False: use only `projectFamilies`.
    previewText*: string
    minSize*, maxSize*: int
    runModal*: proc(d: Form): ModalResult {.closure.}
      ## Optional modal runner hook (default `executeModalForm`); tests can
      ## replace this to drive the dialog without opening a modal loop.

proc newFontDialog*(owner: Component = nil, initial = font(),
                    title = "Choose Font"): FontDialog {.discardable.} =
  new result
  result.initComponent(owner)
  result.title = title
  result.font = initial
  result.useRegisteredFamilies = true
  result.previewText = DefaultPreviewText
  result.minSize = DefaultMinFontSize
  result.maxSize = DefaultMaxFontSize

proc execute*(d: FontDialog): bool =
  ## Shows the font dialog modally. Returns `true` and updates `d.font` once on
  ## OK; Esc, Cancel, or closing the window returns `false` and leaves `d.font`
  ## unchanged.
  let title = if d.title.len > 0: d.title else: "Choose Font"
  let dlg = newFontDlg(d.font, title, d.projectFamilies,
                       useRegistered = d.useRegisteredFamilies,
                       minSize = d.minSize, maxSize = d.maxSize,
                       previewText = d.previewText)
  let res = if d.runModal != nil: d.runModal(dlg) else: dlg.executeModalForm()
  if res == mrOk:
    dlg.commitSize()
    d.font = dlg.selectedFont
    return true
  false

proc executeModal*(d: FontDialog): bool =
  ## Alias of `execute` matching `OpenDialog.executeModal`.
  d.execute()

proc pickFont*(spec: var FontSpec, title = "Choose Font",
               projectFamilies: openArray[string] = @[],
               useRegistered = true): bool =
  ## Shows a modal font picker initialized to `spec`. On OK, updates `spec`
  ## once and returns `true`. On Esc, Cancel, or window close, `spec` is
  ## preserved and `false` is returned.
  let dlg = newFontDlg(spec, title, projectFamilies, useRegistered)
  if dlg.executeModalForm() == mrOk:
    dlg.commitSize()
    spec = dlg.selectedFont
    return true
  false
