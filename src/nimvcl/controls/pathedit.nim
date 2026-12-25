## `FileNameEdit`, `DirectoryEdit`, and `FloatSpinEdit`: compound input controls
## pairing an `Edit` with browse or numeric step buttons.

import std/[strutils, math]
import ./common, ./edit, ./button, ./dialogs

const BrowseButtonWidth = 28'f32

# --------------------------------------------------------------- FileNameEdit

type
  FileNameBrowseEvent* = proc(sender: FileNameEdit, chosen: var string): bool
    ## Replaces the file dialog: put the path in `chosen` and return true, or
    ## return false to cancel.
  FileNameErrorEvent* = proc(sender: FileNameEdit, message: string)
  FileNameEdit* = ref object of Container
    edit*: Edit
    button*: Button
    dialogTitle*: string
    filter*: string
    saveMode*: bool
    fLastError: string
    onChange*: NotifyEvent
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

proc initFileNameEdit*(fe: FileNameEdit, owner: Component = nil) =
  fe.initContainer(owner)
  fe.button = newButton(fe, "...", width = BrowseButtonWidth)
  fe.button.align = alRight
  fe.button.onClick = proc(s: Control) = discard fe.browse()
  fe.edit = newEdit(fe)
  fe.edit.align = alClient
  fe.edit.onChange = proc(s: Control) =
    if fe.onChange != nil: fe.onChange(fe)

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
  DirectoryEdit* = ref object of Container
    edit*: Edit
    button*: Button
    dialogTitle*: string
    onChange*: NotifyEvent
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

proc initDirectoryEdit*(de: DirectoryEdit, owner: Component = nil) =
  de.initContainer(owner)
  de.button = newButton(de, "...", width = BrowseButtonWidth)
  de.button.align = alRight
  de.button.onClick = proc(s: Control) = discard de.browse()
  de.edit = newEdit(de)
  de.edit.align = alClient
  de.edit.onChange = proc(s: Control) =
    if de.onChange != nil: de.onChange(de)

proc newDirectoryEdit*(parent: Container = nil, directory = "", left = 0'f32, top = 0'f32,
                       width = 220'f32, height = 28'f32): DirectoryEdit {.discardable.} =
  new result
  result.initDirectoryEdit(parent)
  if directory.len > 0: result.directory = directory
  result.placeControl(parent, left, top, width, height)

# -------------------------------------------------------------- FloatSpinEdit

type
  FloatSpinEdit* = ref object of Container
    edit*: Edit
    upButton*, downButton*: Button
    fValue, fMin, fMax, fIncrement: float32
    fDecimals: int
    fSyncing: bool
    onChange*: NotifyEvent

proc formatFloatVal(v: float32, decs: int): string =
  let d = clamp(decs, 0, 6)
  result = formatFloat(float64(v), ffDecimal, d)
  if d == 0: result.removeSuffix('.')        # formatFloat gives "1."

proc syncFloatText(fs: FloatSpinEdit) =
  if fs.edit == nil: return
  fs.fSyncing = true
  fs.edit.text = formatFloatVal(fs.fValue, fs.fDecimals)
  fs.fSyncing = false

proc isFiniteFloat(v: float32): bool =
  v.classify notin {fcNan, fcInf, fcNegInf}

proc clampFloat(fs: FloatSpinEdit, v: float32): float32 =
  ## `v` rounded to `decimals`, never outside the range: next to a limit that
  ## has more decimals it is rounded inwards, or stays as it is when the range
  ## holds no rounded value.
  let lo = min(fs.fMin, fs.fMax)
  let hi = max(fs.fMin, fs.fMax)
  let factor = pow(10.0, float64(clamp(fs.fDecimals, 0, 6)))
  let inside = clamp(v, lo, hi)
  result = float32(round(float64(inside) * factor) / factor)
  if result > hi: result = float32(floor(float64(hi) * factor) / factor)
  elif result < lo: result = float32(ceil(float64(lo) * factor) / factor)
  if result < lo or result > hi: result = inside

func value*(fs: FloatSpinEdit): float32 = fs.fValue

proc `value=`*(fs: FloatSpinEdit, v: float32) =
  if not v.isFiniteFloat():
    fs.syncFloatText()
    return
  let next = fs.clampFloat(v)
  let changed = abs(next - fs.fValue) > 1e-6'f32
  fs.fValue = next
  fs.syncFloatText()
  if changed and fs.onChange != nil: fs.onChange(fs)

func minValue*(fs: FloatSpinEdit): float32 = fs.fMin
proc `minValue=`*(fs: FloatSpinEdit, v: float32) =
  if not v.isFiniteFloat(): return
  fs.fMin = v
  fs.value = fs.fValue

func maxValue*(fs: FloatSpinEdit): float32 = fs.fMax
proc `maxValue=`*(fs: FloatSpinEdit, v: float32) =
  if not v.isFiniteFloat(): return
  fs.fMax = v
  fs.value = fs.fValue

func increment*(fs: FloatSpinEdit): float32 = fs.fIncrement
proc `increment=`*(fs: FloatSpinEdit, v: float32) =
  fs.fIncrement = if v.isFiniteFloat() and v > 0'f32: v else: 0.1'f32

func decimals*(fs: FloatSpinEdit): int = fs.fDecimals
proc `decimals=`*(fs: FloatSpinEdit, v: int) =
  fs.fDecimals = clamp(v, 0, 6)
  fs.value = fs.fValue               # what is shown is the value

proc commitText*(fs: FloatSpinEdit) =
  if fs.edit == nil: return
  try:
    let parsed = parseFloat(fs.edit.text.strip())
    if parsed.classify in {fcNan, fcInf, fcNegInf}:
      fs.syncFloatText()
      return
    let v = float32(parsed)
    if not v.isFiniteFloat():
      fs.syncFloatText()
      return
    fs.value = v
  except ValueError:
    fs.syncFloatText()

proc step*(fs: FloatSpinEdit, delta: int) =
  fs.commitText()
  fs.value = fs.fValue + float32(delta) * fs.fIncrement

method focusTarget*(fs: FloatSpinEdit): Control = fs.edit

proc initFloatSpinEdit*(fs: FloatSpinEdit, owner: Component = nil) =
  fs.initContainer(owner)
  fs.fMin = 0'f32
  fs.fMax = 100'f32
  fs.fIncrement = 0.1'f32
  fs.fDecimals = 2
  fs.fValue = 0'f32
  fs.downButton = newButton(fs, "-", width = 22'f32)
  fs.downButton.align = alRight
  fs.downButton.onClick = proc(s: Control) = fs.step(-1)
  fs.upButton = newButton(fs, "+", width = 22'f32)
  fs.upButton.align = alRight
  fs.upButton.onClick = proc(s: Control) = fs.step(1)
  fs.edit = newEdit(fs)
  fs.edit.align = alClient
  fs.edit.onExit = proc(s: Control) = fs.commitText()
  fs.edit.onKeyDown = proc(s: Control, key: var Key, sh: ShiftState) =
    case key
    of keyUp:
      fs.step(1)
      key = Key(0)
    of keyDown:
      fs.step(-1)
      key = Key(0)
    of keyEnter:
      fs.commitText()
      fs.edit.selectAll()              # Enter stays available to a default button
    else: discard
  fs.syncFloatText()

proc newFloatSpinEdit*(parent: Container = nil, value = 0'f32, left = 0'f32, top = 0'f32,
                       width = 120'f32, height = 28'f32): FloatSpinEdit {.discardable.} =
  new result
  result.initFloatSpinEdit(parent)
  result.value = value
  result.placeControl(parent, left, top, width, height)
