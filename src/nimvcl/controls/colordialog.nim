## Reusable colour picker control (`ColorPicker`) and modal colour dialog
## (`ColorDialogForm`, `ColorDialog`, `pickColor`).
##
## `ColorPicker` combines a live preview swatch (with a transparency
## checkerboard and optional comparison strip against the initial colour),
## validated hex input (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`), RGBA channel
## `SpinEdit` controls (0..255), and a keyboard-accessible preset swatch grid.
##
## Modal API:
##
## * `pickColor(color, title, showAlpha, presets): bool` — opens the modal
##   dialog; returns `true` and updates `color` once on OK. Esc, Cancel, or
##   closing the window returns `false` and preserves the initial colour.
## * `ColorDialog` component (`newColorDialog`, `execute` / `executeModal`) —
##   reusable VCL-style dialog component with `title`, `color`, `showAlpha`,
##   `presets`, and a testable `runModal` hook.
## * `newColorDlg` — builds `ColorDialogForm` without showing it (for headless
##   tests and custom hosts).

import std/strutils
import ../graphics/[color, geometry, canvas, font]
import ../core/[types, component, control, form, theme]
import ../dsl/formmacro
import ./[common, label, button, edit, spinedit, paintbox]

const
  DefaultColorPresets* = [
    hex"#ef4444", hex"#f97316", hex"#f59e0b", hex"#22c55e",
    hex"#14b8a6", hex"#06b6d4", hex"#3b82f6", hex"#6366f1",
    hex"#a855f7", hex"#ec4899", hex"#ffffff", hex"#f8fafc",
    hex"#94a3b8", hex"#475569", hex"#1e293b", hex"#000000"
  ]
  ColorHexError = "Enter #rgb, #rgba, #rrggbb, or #rrggbbaa"
  DlgPad = 14'f32
  BtnW = 88'f32
  BtnH = 28'f32
  BtnGap = 8'f32
  PickerW = 360'f32
  PickerH = 220'f32

# ------------------------------------------------------------------ helpers

func formatColorHex*(c: Color, includeAlpha = true): string =
  ## Formats `c` as `#rrggbb`, or `#rrggbbaa` when `includeAlpha` is true and
  ## `c.a < 255`.
  if includeAlpha:
    c.toHex
  else:
    rgb(c.r.int, c.g.int, c.b.int).toHex

func parseColorText*(text: string, fallbackAlpha: uint8,
                     preserveAlphaWhenOmitted: bool,
                     parsed: var Color): bool =
  ## Parses `#rgb`, `#rgba`, `#rrggbb`, or `#rrggbbaa` (leading `#` optional).
  ## When `preserveAlphaWhenOmitted` is true and the input has 3 or 6 hex
  ## digits (no alpha channel), `fallbackAlpha` is kept.
  var h = text.strip()
  if h.startsWith("#"): h = h[1 .. ^1]
  if h.len notin [3, 4, 6, 8] or not h.allCharsInSet(HexDigits): return false
  try:
    var c = parseColor(h)
    if preserveAlphaWhenOmitted and h.len in [3, 6]:
      c.a = fallbackAlpha
    parsed = c
    true
  except ValueError:
    false

proc drawCheckerboard*(c: Canvas, r: RectF, t: Theme, cell = 6'f32) =
  ## Theme-aware checkerboard backing for transparent colours.
  if r.w <= 0 or r.h <= 0: return
  let light = t.surface
  let dark = mix(t.surface, t.borderStrong, 0.45'f32)
  c.pushClip(r)
  c.fillRect(r, light)
  let step = max(cell, 2'f32)
  var row = 0
  var y = r.y
  while y < r.bottom:
    var col = row and 1
    var x = r.x
    while x < r.right:
      if (col and 1) == 1:
        c.fillRect(rectF(x, y, min(step, r.right - x), min(step, r.bottom - y)), dark)
      x += step
      inc col
    y += step
    inc row
  c.popClip()

# ---------------------------------------------------------- ColorSwatchGrid

type
  ColorPickEvent* = proc(sender: Control, color: Color) {.closure.}

  ColorSwatchGrid* = ref object of Control
    ## Focusable grid of preset colour swatches. Arrow keys, Home, and End move
    ## the focused swatch; Space or a mouse click picks it.
    fPresets: seq[Color]
    fSelected: Color
    fHasSelected: bool
    fColumns: int
    fFocusedIndex: int
    fHoverIndex: int
    fPressedIndex: int
    fScrollRow: int              ## first visible row (rows beyond the height scroll)
    onPick*: ColorPickEvent

const
  SwatchPad = 3'f32
  SwatchGap = 6'f32
  SwatchRowH = 26'f32
  MaxSwatchRows = 4

func rowCount*(g: ColorSwatchGrid): int =
  ## Rows needed for all the presets at the current column count.
  (g.fPresets.len + max(g.fColumns, 1) - 1) div max(g.fColumns, 1)

func visibleRows*(g: ColorSwatchGrid): int =
  ## Rows that fit in the control's height (at least 1).
  max(int((g.height - 2 * SwatchPad + SwatchGap) / (SwatchRowH + SwatchGap)), 1)

func firstRow*(g: ColorSwatchGrid): int = g.fScrollRow
  ## The first row that is shown (rows beyond `visibleRows` scroll).

proc clampScroll(g: ColorSwatchGrid) =
  g.fScrollRow = clamp(g.fScrollRow, 0, max(g.rowCount - g.visibleRows, 0))

proc revealIndex(g: ColorSwatchGrid, index: int) =
  ## Scrolls so the row of swatch `index` is visible.
  if index < 0 or index >= g.fPresets.len: return
  let row = index div max(g.fColumns, 1)
  if row < g.fScrollRow: g.fScrollRow = row
  elif row >= g.fScrollRow + g.visibleRows: g.fScrollRow = row - g.visibleRows + 1
  g.clampScroll()

func presets*(g: ColorSwatchGrid): seq[Color] = g.fPresets
proc `presets=`*(g: ColorSwatchGrid, v: seq[Color]) =
  g.fPresets = v
  if g.fPresets.len == 0:
    g.fFocusedIndex = -1
  else:
    g.fFocusedIndex = clamp(g.fFocusedIndex, 0, g.fPresets.high)
  g.fHoverIndex = -1
  g.fPressedIndex = -1
  g.clampScroll()
  g.revealIndex(g.fFocusedIndex)
  g.invalidate()

func columns*(g: ColorSwatchGrid): int = g.fColumns
proc `columns=`*(g: ColorSwatchGrid, v: int) =
  let c = max(v, 1)
  if c == g.fColumns: return
  g.fColumns = c
  g.clampScroll()
  g.revealIndex(g.fFocusedIndex)
  g.invalidate()

func focusedIndex*(g: ColorSwatchGrid): int = g.fFocusedIndex
proc `focusedIndex=`*(g: ColorSwatchGrid, v: int) =
  let next = if g.fPresets.len == 0: -1 else: clamp(v, 0, g.fPresets.high)
  if next == g.fFocusedIndex: return
  g.fFocusedIndex = next
  g.revealIndex(next)
  g.invalidate()

proc setCurrentColor*(g: ColorSwatchGrid, c: Color) =
  g.fSelected = c
  g.fHasSelected = true
  g.invalidate()

func swatchRect*(g: ColorSwatchGrid, index: int): RectF =
  ## Bounding rectangle of swatch `index` in client coordinates.
  if index < 0 or index >= g.fPresets.len: return rectF(0, 0, 0, 0)
  let cols = max(g.fColumns, 1)
  let innerW = max(g.width - 2 * SwatchPad, 1'f32)
  let cellW = max((innerW - SwatchGap * float32(cols - 1)) / float32(cols), 8'f32)
  let col = index mod cols
  let row = index div cols - g.fScrollRow
  if row < 0 or row >= g.visibleRows: return rectF(0, 0, 0, 0)   # scrolled out
  rectF(SwatchPad + float32(col) * (cellW + SwatchGap),
        SwatchPad + float32(row) * (SwatchRowH + SwatchGap),
        cellW, SwatchRowH)

func swatchAt*(g: ColorSwatchGrid, x, y: float32): int =
  let pt = pointF(x, y)
  for i in 0 ..< g.fPresets.len:
    if g.swatchRect(i).contains(pt): return i
  -1

proc pickIndex*(g: ColorSwatchGrid, index: int) =
  if index notin 0 ..< g.fPresets.len: return
  g.fFocusedIndex = index
  g.revealIndex(index)
  g.invalidate()
  let h = g.onPick
  if h != nil: h(g, g.fPresets[index])

method canFocus*(g: ColorSwatchGrid): bool =
  g.isVisible and g.isEnabled and g.fPresets.len > 0

method doMouseMove*(g: ColorSwatchGrid, shift: ShiftState, x, y: float32) =
  let h = g.swatchAt(x, y)
  if h != g.fHoverIndex:
    g.fHoverIndex = h
    g.invalidate()
  procCall doMouseMove(Control(g), shift, x, y)

method doMouseLeave*(g: ColorSwatchGrid) =
  if g.fHoverIndex != -1:
    g.fHoverIndex = -1
    g.invalidate()
  procCall doMouseLeave(Control(g))

method doMouseDown*(g: ColorSwatchGrid, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and g.isEnabled:
    let idx = g.swatchAt(x, y)
    g.fPressedIndex = idx
    if idx >= 0:
      g.fFocusedIndex = idx
      g.setFocus()
    g.invalidate()
  procCall doMouseDown(Control(g), button, shift, x, y)

method doMouseUp*(g: ColorSwatchGrid, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft:
    let pressed = g.fPressedIndex
    let idx = g.swatchAt(x, y)
    g.fPressedIndex = -1
    if g.isEnabled and pressed >= 0 and idx == pressed:
      g.pickIndex(idx)
    g.invalidate()
  procCall doMouseUp(Control(g), button, shift, x, y)

method doMouseWheel*(g: ColorSwatchGrid, shift: ShiftState, dx, dy: float32,
                     handled: var bool) =
  let maxRow = max(g.rowCount - g.visibleRows, 0)
  if maxRow > 0 and dy != 0:
    let next = clamp(g.fScrollRow + (if dy > 0: -1 else: 1), 0, maxRow)
    if next != g.fScrollRow:
      g.fScrollRow = next
      g.fHoverIndex = -1
      g.invalidate()
    handled = true
  else:
    procCall doMouseWheel(Control(g), shift, dx, dy, handled)

method captureLost*(g: ColorSwatchGrid) =
  if g.fPressedIndex != -1:
    g.fPressedIndex = -1
    g.invalidate()
  procCall captureLost(Control(g))

method doKeyDown*(g: ColorSwatchGrid, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(g), key, shift)
  if key == Key(0) or g.fPresets.len == 0: return
  if shift * {ssCtrl, ssAlt, ssSuper} != {}: return
  let cols = max(g.fColumns, 1)
  let cur = if g.fFocusedIndex in 0 ..< g.fPresets.len: g.fFocusedIndex else: 0
  case key
  of keyLeft:
    key = Key(0)
    g.focusedIndex = max(cur - 1, 0)
  of keyRight:
    key = Key(0)
    g.focusedIndex = min(cur + 1, g.fPresets.high)
  of keyUp:
    key = Key(0)
    if cur - cols >= 0: g.focusedIndex = cur - cols
  of keyDown:
    key = Key(0)
    if cur + cols <= g.fPresets.high: g.focusedIndex = cur + cols
  of keyHome:
    key = Key(0)
    g.focusedIndex = 0
  of keyEnd:
    key = Key(0)
    g.focusedIndex = g.fPresets.high
  of keySpace:
    key = Key(0)
    g.pickIndex(cur)
  else: discard

method paint*(g: ColorSwatchGrid, c: Canvas) =
  let t = g.theme
  let en = g.isEnabled
  for i, col in g.fPresets:
    let sr = g.swatchRect(i)
    if sr.isEmpty: continue
    c.drawCheckerboard(sr, t, cell = 5'f32)
    c.fillRect(sr, if en: col else: mix(col, t.surface, 0.5'f32))
    let matches = g.fHasSelected and col.r == g.fSelected.r and
                  col.g == g.fSelected.g and col.b == g.fSelected.b
    let hovered = en and i == g.fHoverIndex
    let pressed = en and i == g.fPressedIndex
    let borderCol =
      if pressed or matches: t.accent
      elif hovered: t.text
      else: t.borderStrong
    let borderW = if matches or pressed: 2'f32 else: 1'f32
    c.strokeRoundRect(sr, 3'f32, borderCol, borderW)
    if matches:
      let inner = sr.inflate(-2'f32)
      c.strokeRoundRect(inner, 2'f32, bestContrast(col, clBlack, clWhite), 1'f32)
    if g.focusVisible and i == g.fFocusedIndex:
      drawFocusRing(c, sr, t)
  procCall paint(Control(g), c)

proc initColorSwatchGrid*(g: ColorSwatchGrid, owner: Component = nil) =
  g.initControl(owner)
  g.setBounds(0, 0, PickerW, 66)
  g.tabStop = true
  g.fColumns = 8
  g.fPresets = @DefaultColorPresets
  g.fFocusedIndex = 0
  g.fHoverIndex = -1
  g.fPressedIndex = -1

proc newColorSwatchGrid*(parent: Container = nil, left = 0'f32, top = 0'f32,
                         width = -1'f32, height = -1'f32): ColorSwatchGrid {.discardable.} =
  new result
  result.initColorSwatchGrid(parent)
  result.placeControl(parent, left, top, width, height)

# ------------------------------------------------------------- ColorPicker

type
  ColorPicker* = ref object of Container
    ## Reusable colour picker control with live preview, hex input, RGBA
    ## channels, validation feedback, and keyboard-accessible preset swatches.
    preview*: PaintBox
    hexLbl*: Label
    hexEdit*: Edit
    rLbl*, gLbl*, bLbl*, aLbl*: Label
    rSpin*, gSpin*, bSpin*, aSpin*: SpinEdit
    errorLbl*: Label
    presetsLbl*: Label
    swatches*: ColorSwatchGrid
    onChange*: NotifyEvent
    fSelectedColor: Color
    fInitialColor: Color
    fShowAlpha: bool
    fShowComparison: bool
    fValid: bool
    fError: string
    fSyncing: bool

func selectedColor*(p: ColorPicker): Color = p.fSelectedColor
func initialColor*(p: ColorPicker): Color = p.fInitialColor
func showAlpha*(p: ColorPicker): bool = p.fShowAlpha
func showComparison*(p: ColorPicker): bool = p.fShowComparison
func valid*(p: ColorPicker): bool = p.fValid
func validationError*(p: ColorPicker): string = p.fError
func presets*(p: ColorPicker): seq[Color] = p.swatches.presets

proc setErrorState(p: ColorPicker, msg: string) =
  p.fValid = msg.len == 0
  p.fError = msg
  p.errorLbl.caption = msg
  p.invalidate()

proc syncControls(p: ColorPicker, updateHex = true) =
  p.fSyncing = true
  p.rSpin.value = p.fSelectedColor.r.int
  p.gSpin.value = p.fSelectedColor.g.int
  p.bSpin.value = p.fSelectedColor.b.int
  p.aSpin.value = p.fSelectedColor.a.int
  if updateHex:
    p.hexEdit.text = formatColorHex(p.fSelectedColor, includeAlpha = p.fShowAlpha)
  p.swatches.setCurrentColor(p.fSelectedColor)
  p.preview.invalidate()
  p.fSyncing = false

proc applyColor(p: ColorPicker, c: Color, updateHex = true, notify = true) =
  let changed = c != p.fSelectedColor
  p.fSelectedColor = c
  p.setErrorState("")
  p.syncControls(updateHex = updateHex)
  if changed and notify:
    p.notifyValue()
    let h = p.onChange
    if h != nil: h(p)

proc `selectedColor=`*(p: ColorPicker, c: Color) =
  ## Sets the current colour and synchronises all controls.
  p.applyColor(c, updateHex = true, notify = true)

method hasValue*(p: ColorPicker): bool = true
method valueText*(p: ColorPicker): string = formatColorHex(p.fSelectedColor)
method setValueText*(p: ColorPicker, s: string): bool =
  var c = Color()
  result = parseColorText(s, 255, false, c)
  if result: p.selectedColor = c

proc `initialColor=`*(p: ColorPicker, c: Color) =
  ## Sets the reference colour shown in the comparison strip (and used by
  ## `resetColor`).
  p.fInitialColor = c
  p.preview.invalidate()

proc `showAlpha=`*(p: ColorPicker, v: bool) =
  if v == p.fShowAlpha: return
  p.fShowAlpha = v
  p.aLbl.visible = v
  p.aSpin.visible = v
  if p.fValid:
    p.syncControls(updateHex = true)
  p.invalidate()

proc `showComparison=`*(p: ColorPicker, v: bool) =
  if v == p.fShowComparison: return
  p.fShowComparison = v
  p.preview.invalidate()

proc `presets=`*(p: ColorPicker, v: openArray[Color]) =
  ## Sets the presets. The grid grows by a row per `columns` presets up to
  ## `MaxSwatchRows` rows (the picker grows with it); more scroll.
  p.swatches.presets = @v
  let rows = clamp(p.swatches.rowCount, 2, MaxSwatchRows)
  let h = SwatchPad * 2 + float32(rows) * SwatchRowH + float32(rows - 1) * SwatchGap
  let gridH = max(h, 66'f32)
  p.swatches.setBounds(p.swatches.left, p.swatches.top, p.swatches.width, gridH)
  p.setBounds(p.left, p.top, p.width, PickerH + (gridH - 66'f32))
  # the visible row count changed with the height: keep the scroll in range
  p.swatches.clampScroll()
  p.swatches.revealIndex(p.swatches.focusedIndex)
  p.swatches.invalidate()

proc resetColor*(p: ColorPicker) =
  ## Restores `initialColor`.
  p.applyColor(p.fInitialColor, updateHex = true, notify = true)

proc parsePickerHex(p: ColorPicker, parsed: var Color): bool =
  if not parseColorText(p.hexEdit.text, p.fSelectedColor.a, false, parsed): return false
  # The fourth digit of a partially typed RGB value must not change hidden alpha.
  if not p.fShowAlpha: parsed.a = p.fSelectedColor.a
  true

proc validate*(p: ColorPicker): bool =
  ## Commits any pending channel edits and validates the hex input. Returns
  ## `true` when the input is valid; otherwise shows the error message.
  if p.fValid:
    # Commit any typed spin-box digits before reading the final colour.
    p.rSpin.commit()
    p.gSpin.commit()
    p.bSpin.commit()
    if p.fShowAlpha: p.aSpin.commit()
    return true
  var parsed: Color
  if p.parsePickerHex(parsed):
    p.applyColor(parsed, updateHex = true, notify = true)
    return true
  p.setErrorState(ColorHexError)
  false

proc paintPreview(p: ColorPicker, c: Canvas) =
  let t = p.theme
  let r = p.preview.clientRect
  if p.fShowComparison:
    let topH = round(r.h * 0.68'f32)
    let curRect = rectF(r.x, r.y, r.w, topH)
    let origRect = rectF(r.x, r.y + topH, r.w, r.h - topH)
    c.drawCheckerboard(curRect, t)
    c.fillRect(curRect, p.fSelectedColor)
    c.drawCheckerboard(origRect, t)
    c.fillRect(origRect, p.fInitialColor)
    c.line(r.x, r.y + topH, r.right, r.y + topH, t.borderStrong, 1'f32)
    c.textRect("Original", font(size = 11), origRect,
               bestContrast(mix(t.surface, p.fInitialColor, float32(p.fInitialColor.a) / 255'f32)),
               taCenter, vaCenter)
  else:
    c.drawCheckerboard(r, t)
    c.fillRect(r, p.fSelectedColor)
  c.strokeRoundRect(r, t.radius, t.borderStrong, t.borderWidth)

proc initColorPicker*(p: ColorPicker, owner: Component = nil,
                      initial = clBlack) =
  p.initContainer(owner)
  p.setBounds(0, 0, PickerW, PickerH)
  p.fSelectedColor = initial
  p.fInitialColor = initial
  p.fShowAlpha = true
  p.fShowComparison = true
  p.fValid = true

  p.preview = newPaintBox(p, 0, 0, 88, 96)
  p.preview.onPaint = proc(s: Control, cv: Canvas) = p.paintPreview(cv)
  p.preview.onMouseDown = proc(s: Control, btn: MouseButton, shift: ShiftState,
                               x, y: float32) =
    if btn == mbLeft and p.fShowComparison and y >= round(p.preview.height * 0.68'f32):
      p.resetColor()

  p.hexLbl = newLabel(p, "&Hex:", 104, 4, 42, 20)
  p.hexEdit = newEdit(p, "", 150, 0, 210, 28)
  p.hexEdit.placeholder = "#rrggbb or #rrggbbaa"
  p.hexLbl.focusControl = p.hexEdit

  p.rLbl = newLabel(p, "&R:", 104, 40, 20, 20)
  p.rSpin = newSpinEdit(p, initial.r.int, 126, 36, 98, 26)
  p.rSpin.minValue = 0; p.rSpin.maxValue = 255
  p.rLbl.focusControl = p.rSpin

  p.gLbl = newLabel(p, "&G:", 236, 40, 20, 20)
  p.gSpin = newSpinEdit(p, initial.g.int, 258, 36, 102, 26)
  p.gSpin.minValue = 0; p.gSpin.maxValue = 255
  p.gLbl.focusControl = p.gSpin

  p.bLbl = newLabel(p, "&B:", 104, 74, 20, 20)
  p.bSpin = newSpinEdit(p, initial.b.int, 126, 70, 98, 26)
  p.bSpin.minValue = 0; p.bSpin.maxValue = 255
  p.bLbl.focusControl = p.bSpin

  p.aLbl = newLabel(p, "&A:", 236, 74, 20, 20)
  p.aSpin = newSpinEdit(p, initial.a.int, 258, 70, 102, 26)
  p.aSpin.minValue = 0; p.aSpin.maxValue = 255
  p.aLbl.focusControl = p.aSpin

  p.errorLbl = newLabel(p, "", 0, 104, PickerW, 20)
  p.errorLbl.textRole = tcDanger

  p.presetsLbl = newLabel(p, "&Presets:", 0, 128, 120, 18)
  p.swatches = newColorSwatchGrid(p, 0, 150, PickerW, 66)
  p.presetsLbl.focusControl = p.swatches

  proc onChannelChange(s: Control) =
    if p.fSyncing: return
    let a = if p.fShowAlpha: p.aSpin.value else: p.fSelectedColor.a.int
    p.applyColor(rgba(p.rSpin.value, p.gSpin.value, p.bSpin.value, a),
                 updateHex = true, notify = true)

  p.rSpin.onChange = onChannelChange
  p.gSpin.onChange = onChannelChange
  p.bSpin.onChange = onChannelChange
  p.aSpin.onChange = onChannelChange

  p.hexEdit.onChange = proc(s: Control) =
    if p.fSyncing: return
    var parsed: Color
    if p.parsePickerHex(parsed):
      p.applyColor(parsed, updateHex = false, notify = true)
    else:
      p.setErrorState(ColorHexError)

  p.swatches.onPick = proc(s: Control, preset: Color) =
    # Preserve existing non-zero translucency; picking from transparent (a == 0)
    # uses the preset's own alpha so the chosen colour is visible.
    let alpha =
      if not p.fShowAlpha or (p.fSelectedColor.a > 0 and p.fSelectedColor.a < 255): p.fSelectedColor.a.int
      else: preset.a.int
    p.applyColor(rgba(preset.r.int, preset.g.int, preset.b.int, alpha),
                 updateHex = true, notify = true)

  p.syncControls(updateHex = true)

proc newColorPicker*(parent: Container = nil, selectedColor = clBlack,
                     left = 0'f32, top = 0'f32, width = -1'f32,
                     height = -1'f32): ColorPicker {.discardable.} =
  new result
  result.initColorPicker(parent, selectedColor)
  result.placeControl(parent, left, top, width, height)

# ---------------------------------------------------------- ColorDialogForm

form ColorDialogForm:
  borderStyle = bsSingle
  position = poScreenCenter
  ColorPicker picker:
    discard
  Button okBtn:
    caption = "OK"
    isDefault = true
    modalResult = mrOk
  Button cancelBtn:
    caption = "Cancel"
    isCancel = true
    modalResult = mrCancel
  proc fit(self: ColorDialogForm) =
    let w = PickerW + 2 * DlgPad
    let by = DlgPad + self.picker.height + 10'f32
    let h = by + BtnH + DlgPad
    self.picker.setBounds(DlgPad, DlgPad, PickerW, self.picker.height)
    self.cancelBtn.setBounds(w - DlgPad - BtnW, by, BtnW, BtnH)
    self.okBtn.setBounds(w - DlgPad - 2 * BtnW - BtnGap, by, BtnW, BtnH)
    self.setBounds(self.left, self.top, w, h)
  onShow:
    let d = ColorDialogForm(sender)
    d.activeControl = d.picker.hexEdit
    d.picker.hexEdit.selectAll()

proc chosenColor*(d: ColorDialogForm): Color =
  ## The colour currently selected in the dialog.
  d.picker.selectedColor

proc newColorDlg*(initial: Color, title = "Choose Color", showAlpha = true,
                  presets: openArray[Color] = DefaultColorPresets): ColorDialogForm =
  ## Builds the colour dialog without showing it (for tests and custom hosts).
  result = newColorDialogForm()
  let d = result
  d.caption = title
  d.picker.showAlpha = showAlpha
  d.picker.presets = presets
  d.picker.initialColor = initial
  d.picker.selectedColor = initial
  d.fit()
  d.okBtn.onClick = proc(s: Control) =
    if not d.picker.validate():
      d.modalResult = mrNone
      d.picker.hexEdit.setFocus()
      d.picker.hexEdit.selectAll()

# -------------------------------------------------- ColorDialog & modal API

type
  ColorDialog* = ref object of Component
    ## Reusable modal colour dialog component (Delphi `TColorDialog` analogue).
    title*: string
    color*: Color
    showAlpha*: bool
    presets*: seq[Color]
    runModal*: proc(d: Form): ModalResult {.closure.}
      ## Optional modal runner hook (default `executeModalForm`); tests can
      ## replace this to drive the dialog without opening a modal loop.

proc newColorDialog*(owner: Component = nil, color = clBlack,
                     title = "Choose Color", showAlpha = true): ColorDialog {.discardable.} =
  new result
  result.initComponent(owner)
  result.title = title
  result.color = color
  result.showAlpha = showAlpha
  result.presets = @DefaultColorPresets

proc execute*(d: ColorDialog): bool =
  ## Shows the colour dialog modally. Returns `true` and updates `d.color` once
  ## on OK; Esc, Cancel, or closing the window returns `false` and leaves
  ## `d.color` unchanged.
  let title = if d.title.len > 0: d.title else: "Choose Color"
  let presets = if d.presets.len > 0: d.presets else: @DefaultColorPresets
  let dlg = newColorDlg(d.color, title, d.showAlpha, presets)
  let res = if d.runModal != nil: d.runModal(dlg) else: dlg.executeModalForm()
  if res == mrOk and dlg.picker.validate():
    d.color = dlg.chosenColor
    return true
  false

proc executeModal*(d: ColorDialog): bool =
  ## Alias of `execute` matching `OpenDialog.executeModal`.
  d.execute()

proc pickColor*(color: var Color, title = "Choose Color", showAlpha = true,
                presets: openArray[Color] = DefaultColorPresets): bool =
  ## Shows a modal colour picker initialized to `color`. On OK, updates `color`
  ## once and returns `true`. On Esc, Cancel, or window close, `color` is
  ## preserved and `false` is returned.
  let dlg = newColorDlg(color, title, showAlpha, presets)
  if dlg.executeModalForm() == mrOk and dlg.picker.validate():
    color = dlg.chosenColor
    return true
  false

type PresetOwner = ColorPicker | ColorSwatchGrid | ColorDialog

proc presetColors*[T: PresetOwner](c: T): seq[string] =
  ## One hex colour per line in form files and the string list editor.
  result = @[]
  for value in c.presets: result.add value.toHex

proc `presetColors=`*[T: PresetOwner](c: T, values: seq[string]) =
  var colors: seq[Color]
  for text in values:
    var color: Color
    if not parseColorText(text, 255, false, color):
      raise newException(ValueError, "Invalid preset colour " & text)
    colors.add color
  c.presets = colors
