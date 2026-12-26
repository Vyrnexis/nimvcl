## `FileNameEdit`, `DirectoryEdit`, and `FloatSpinEdit`: compound input controls
## pairing an `Edit` with browse or numeric step buttons.

import std/[strutils, math, parseutils]
import ./common, ./edit, ./editbase, ./button, ./dialogs

const BrowseButtonWidth = 28'f32

# --------------------------------------------------------------- FileNameEdit

type
  FileNameBrowseEvent* = proc(sender: FileNameEdit, chosen: var string): bool
    ## Replaces the file dialog: put the path in `chosen` and return true, or
    ## return false to cancel.
  FileNameErrorEvent* = proc(sender: FileNameEdit, message: string)
  FileNameEdit* = ref object of EditBase
    button*: Button
    dialogTitle*: string
    filter*: string
    saveMode*: bool
    fLastError: string
    onBrowse*: FileNameBrowseEvent
    onValidationError*: FileNameErrorEvent

func lastError*(fe: FileNameEdit): string = fe.fLastError

proc parseFilterLines*(filter: string): seq[string] =
  ## Splits `filter` into trimmed non-empty lines and validates each
  ## `Label|pattern` pair, raising `ValueError` on malformed entries.
  result = @[]
  for raw in filter.splitLines():
    let line = raw.strip()
    if line.len == 0: continue
    let sep = line.find('|')
    if sep <= 0 or sep == line.high:
      raise newException(ValueError, "Expected a label and pattern, e.g. Images|png;jpg")
    let label = line[0 ..< sep].strip()
    let pattern = line[sep + 1 .. ^1].strip()
    if label.len == 0 or pattern.len == 0:
      raise newException(ValueError, "Expected a label and pattern, e.g. Images|png;jpg")
    result.add label & "|" & pattern

func fileName*(fe: FileNameEdit): string =
  if fe.edit != nil: fe.edit.text else: ""

proc `fileName=`*(fe: FileNameEdit, v: string) =
  if fe.edit != nil and fe.edit.text != v:
    fe.edit.text = v

func placeholder*(fe: FileNameEdit): string =
  if fe.edit != nil: fe.edit.placeholder else: ""

proc `placeholder=`*(fe: FileNameEdit, v: string) =
  if fe.edit != nil: fe.edit.placeholder = v

proc browse*(fe: FileNameEdit): bool {.discardable.} =
  fe.fLastError = ""
  var chosen = fe.fileName
  let ok =
    if fe.onBrowse != nil:
      fe.onBrowse(fe, chosen)
    else:
      var parsedFilters: seq[string] = @[]
      if fe.filter.len > 0:
        try:
          parsedFilters = parseFilterLines(fe.filter)
        except ValueError as e:
          fe.fLastError = e.msg
          if fe.onValidationError != nil: fe.onValidationError(fe, e.msg)
          return false
      if fe.saveMode:
        let d = newSaveDialog(fe)
        try:
          if fe.dialogTitle.len > 0: d.title = fe.dialogTitle
          if parsedFilters.len > 0: d.filterItems = parsedFilters
          let res = d.executeModal()
          if res: chosen = d.fileName
          res
        finally:
          if d.owner != nil: d.owner.removeComponent(d)
      else:
        let d = newOpenDialog(fe)
        try:
          if fe.dialogTitle.len > 0: d.title = fe.dialogTitle
          if parsedFilters.len > 0: d.filterItems = parsedFilters
          let res = d.executeModal()
          if res: chosen = d.fileName
          res
        finally:
          if d.owner != nil: d.owner.removeComponent(d)
  if ok:
    fe.fileName = chosen
  ok

method hasValue*(fe: FileNameEdit): bool = true
method valueText*(fe: FileNameEdit): string = fe.fileName
method setValueText*(fe: FileNameEdit, s: string): bool =
  fe.fileName = s
  true

method onEditChanged*(fe: FileNameEdit, byCode: bool) =
  fe.notifyValue(done = byCode)
  let h = fe.onChange
  if h != nil: h(fe)

proc initFileNameEdit*(fe: FileNameEdit, owner: Component = nil) =
  fe.initEditBase(owner)
  fe.button = newButton(fe, "...", width = BrowseButtonWidth)
  fe.button.align = alRight
  fe.button.onClick = proc(s: Control) =
    if not fe.edit.readOnly: fe.browse()

proc newFileNameEdit*(parent: Container = nil, fileName = "", left = 0'f32, top = 0'f32,
                      width = 220'f32, height = 28'f32): FileNameEdit {.discardable.} =
  new result
  result.initFileNameEdit(parent)
  if fileName.len > 0: result.fileName = fileName
  result.placeControl(parent, left, top, width, height)

# -------------------------------------------------------------- DirectoryEdit

type
  DirectoryBrowseEvent* = proc(sender: DirectoryEdit, chosen: var string): bool
    ## Like `FileNameBrowseEvent`, for a folder.
  DirectoryEdit* = ref object of EditBase
    button*: Button
    dialogTitle*: string
    onBrowse*: DirectoryBrowseEvent

func directory*(de: DirectoryEdit): string =
  if de.edit != nil: de.edit.text else: ""

proc `directory=`*(de: DirectoryEdit, v: string) =
  if de.edit != nil and de.edit.text != v:
    de.edit.text = v

func placeholder*(de: DirectoryEdit): string =
  if de.edit != nil: de.edit.placeholder else: ""

proc `placeholder=`*(de: DirectoryEdit, v: string) =
  if de.edit != nil: de.edit.placeholder = v

proc browse*(de: DirectoryEdit): bool {.discardable.} =
  var chosen = de.directory
  let ok =
    if de.onBrowse != nil:
      de.onBrowse(de, chosen)
    else:
      let d = newSelectFolderDialog(de)
      try:
        if de.dialogTitle.len > 0: d.title = de.dialogTitle
        let res = d.executeModal()
        if res: chosen = d.fileName
        res
      finally:
        if d.owner != nil: d.owner.removeComponent(d)
  if ok:
    de.directory = chosen
  ok

method hasValue*(de: DirectoryEdit): bool = true
method valueText*(de: DirectoryEdit): string = de.directory
method setValueText*(de: DirectoryEdit, s: string): bool =
  de.directory = s
  true

method onEditChanged*(de: DirectoryEdit, byCode: bool) =
  de.notifyValue(done = byCode)
  let h = de.onChange
  if h != nil: h(de)

proc initDirectoryEdit*(de: DirectoryEdit, owner: Component = nil) =
  de.initEditBase(owner)
  de.button = newButton(de, "...", width = BrowseButtonWidth)
  de.button.align = alRight
  de.button.onClick = proc(s: Control) =
    if not de.edit.readOnly: de.browse()

proc newDirectoryEdit*(parent: Container = nil, directory = "", left = 0'f32, top = 0'f32,
                       width = 220'f32, height = 28'f32): DirectoryEdit {.discardable.} =
  new result
  result.initDirectoryEdit(parent)
  if directory.len > 0: result.directory = directory
  result.placeControl(parent, left, top, width, height)

# -------------------------------------------------------------- FloatSpinEdit

type
  FloatSpinEdit* = ref object of EditBase
    upButton*, downButton*: Button
    fValue, fMin, fMax, fIncrement: float64
    fDecimals: int

proc formatFloatVal(v: float64, decs: int): string =
  let d = clamp(decs, 0, 6)
  result = formatFloat(v, ffDecimal, d)
  if d == 0: result.removeSuffix('.')        # formatFloat gives "1."

proc syncFloatText(fs: FloatSpinEdit) =
  if fs.edit == nil: return
  fs.edit.text = formatFloatVal(fs.fValue, fs.fDecimals)

proc isFiniteFloat(v: float64): bool =
  v.classify notin {fcNan, fcInf, fcNegInf}

proc clampFloat(fs: FloatSpinEdit, v: float64): float64 =
  ## `v` rounded to `decimals`, never outside the range: next to a limit that
  ## has more decimals it is rounded inwards, or stays as it is when the range
  ## holds no rounded value.
  let lo = min(fs.fMin, fs.fMax)
  let hi = max(fs.fMin, fs.fMax)
  let factor = pow(10.0, float64(clamp(fs.fDecimals, 0, 6)))
  let inside = clamp(v, lo, hi)
  result = round(inside * factor) / factor
  if result > hi: result = floor(hi * factor) / factor
  elif result < lo: result = ceil(lo * factor) / factor
  if result < lo or result > hi: result = inside

func value*(fs: FloatSpinEdit): float64 = fs.fValue

proc `value=`*(fs: FloatSpinEdit, v: float64) =
  if not v.isFiniteFloat():
    fs.syncFloatText()
    return
  let next = fs.clampFloat(v)
  let changed = next != fs.fValue
  fs.fValue = next
  fs.syncFloatText()
  if changed:
    fs.notifyValue()
    let h = fs.onChange
    if h != nil: h(fs)

method hasValue*(fs: FloatSpinEdit): bool = true
method valueText*(fs: FloatSpinEdit): string = $fs.fValue
method setValueText*(fs: FloatSpinEdit, s: string): bool =
  var v = 0.0
  result = s.len > 0 and parseFloat(s, v) == s.len and v.isFiniteFloat()
  if result: fs.value = v

func minValue*(fs: FloatSpinEdit): float64 = fs.fMin
proc `minValue=`*(fs: FloatSpinEdit, v: float64) =
  if not v.isFiniteFloat(): return
  fs.fMin = v
  if fs.fMax < v: fs.fMax = v         # the other limit follows, as in SpinEdit
  fs.value = fs.fValue

func maxValue*(fs: FloatSpinEdit): float64 = fs.fMax
proc `maxValue=`*(fs: FloatSpinEdit, v: float64) =
  if not v.isFiniteFloat(): return
  fs.fMax = v
  if fs.fMin > v: fs.fMin = v
  fs.value = fs.fValue

func increment*(fs: FloatSpinEdit): float64 = fs.fIncrement
proc `increment=`*(fs: FloatSpinEdit, v: float64) =
  fs.fIncrement = if v.isFiniteFloat() and v > 0: v else: 0.1

func decimals*(fs: FloatSpinEdit): int = fs.fDecimals
proc `decimals=`*(fs: FloatSpinEdit, v: int) =
  fs.fDecimals = clamp(v, 0, 6)
  fs.value = fs.fValue               # what is shown is the value

method commitText*(fs: FloatSpinEdit) =
  if fs.edit == nil: return
  try:
    let parsed = parseFloat(fs.edit.text.strip())
    fs.value = parsed                  # restores the text when it is not finite
  except ValueError:
    fs.syncFloatText()

method canStep*(fs: FloatSpinEdit): bool = true
method canStepPages*(fs: FloatSpinEdit): bool = true

proc step*(fs: FloatSpinEdit, delta: int) =
  fs.commitText()
  fs.value = fs.fValue + float64(delta) * fs.fIncrement

method stepValue*(fs: FloatSpinEdit, dir: int, count = 1) =
  fs.step(dir * count)

method doMouseWheel*(fs: FloatSpinEdit, shift: ShiftState, dx, dy: float32,
                     handled: var bool) =
  if not handled and dy != 0 and fs.edit.focused and not fs.edit.readOnly:
    let n = max(int(abs(dy)), 1)
    fs.stepValue(if dy > 0: 1 else: -1, n)
    handled = true
  procCall doMouseWheel(Control(fs), shift, dx, dy, handled)

proc initFloatSpinEdit*(fs: FloatSpinEdit, owner: Component = nil) =
  fs.initEditBase(owner)
  fs.fMin = 0
  fs.fMax = 100
  fs.fIncrement = 0.1
  fs.fDecimals = 2
  fs.fValue = 0
  fs.downButton = newButton(fs, "-", width = 22'f32)
  fs.downButton.align = alRight
  fs.downButton.onClick = proc(s: Control) =
    if not fs.edit.readOnly: fs.step(-1)
  fs.upButton = newButton(fs, "+", width = 22'f32)
  fs.upButton.align = alRight
  fs.upButton.onClick = proc(s: Control) =
    if not fs.edit.readOnly: fs.step(1)
  fs.syncFloatText()

proc newFloatSpinEdit*(parent: Container = nil, value = 0.0, left = 0'f32, top = 0'f32,
                       width = 120'f32, height = 28'f32): FloatSpinEdit {.discardable.} =
  new result
  result.initFloatSpinEdit(parent)
  result.value = value
  result.placeControl(parent, left, top, width, height)
