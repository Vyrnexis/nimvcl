## `FormStorage`: a non-visual component that persists a form's normal size,
## position, maximized state, all its `Splitter` positions/collapsed states,
## and custom key/value pairs in an INI file.
##
## Placed on a `Form`, it restores automatically before the form is first shown
## and saves when the form closes. Multiple forms can share one INI file without
## overwriting each other's sections. Unreadable, damaged, or missing files
## change nothing and never raise.

import std/[os, math, strutils, tables]
import ../graphics/geometry
import ../core/[component, control, form]
import ../platform/window
import ./splitter

type
  FormStorageEvent* = proc(sender: FormStorage)

  IniSection = object
    name: string
    order: seq[string]
    values: Table[string, string]

  IniDoc = object
    order: seq[string]
    sections: Table[string, IniSection]

  FormStorage* = ref object of Component
    fActive: bool
    fFileName: string
    fSection: string
    fValues: Table[string, string]
    fDesigning: bool
    fBusy: bool
    onSave*: FormStorageEvent
    onRestore*: FormStorageEvent

var gTmpCounter = 0

# ----------------------------------------------------------------- INI helpers

func escapeVal(s: string, key = false): string =
  ## Blanks at the ends would be trimmed by the reader, and a "=" ends a key.
  result = newStringOfCap(s.len)
  for i, ch in s:
    case ch
    of ' ': result.add(if i == 0 or i == s.high: "\\s" else: " ")
    of '\t': result.add "\\t"
    of '=': result.add(if key: "\\e" else: "=")
    of '\\': result.add "\\\\"
    of '\n': result.add "\\n"
    of '\r': result.add "\\r"
    else: result.add ch

func unescapeVal(s: string): string =
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    if s[i] == '\\' and i + 1 < s.len:
      case s[i + 1]
      of '\\': result.add '\\'
      of 'n': result.add '\n'
      of 'r': result.add '\r'
      of 's': result.add ' '
      of 't': result.add '\t'
      of 'e': result.add '='
      else: result.add s[i + 1]
      i += 2
    else:
      result.add s[i]
      inc i

func ensureSection(doc: var IniDoc, name: string): var IniSection =
  if name notin doc.sections:
    doc.order.add name
    doc.sections[name] = IniSection(
      name: name,
      order: @[],
      values: initTable[string, string]()
    )
  doc.sections[name]

proc setIniValue(doc: var IniDoc, section, key, val: string) =
  let sec = addr doc.ensureSection(section)
  if key notin sec.values:
    sec.order.add key
  sec.values[key] = val

proc parseIni(content: string): IniDoc =
  result = IniDoc(
    order: @[],
    sections: initTable[string, IniSection]()
  )
  var current = ""
  for rawLine in content.splitLines():
    let line = rawLine.strip()
    if line.len == 0 or line[0] == ';' or line[0] == '#':
      continue
    if line[0] == '[':
      let closeIdx = line.find(']')
      if closeIdx > 1:
        current = line[1 ..< closeIdx].strip()
        discard result.ensureSection(current)
      continue
    if current.len == 0:
      continue
    let eqIdx = line.find('=')
    if eqIdx <= 0:
      continue
    let key = unescapeVal(line[0 ..< eqIdx].strip())
    if key.len == 0:
      continue
    let val = unescapeVal(line[eqIdx + 1 .. ^1].strip())
    result.setIniValue(current, key, val)

func serializeIni(doc: IniDoc): string =
  result = ""
  for i, secName in doc.order:
    if secName notin doc.sections:
      continue
    if result.len > 0:
      result.add "\n"
    result.add "["
    result.add secName
    result.add "]\n"
    let sec = doc.sections[secName]
    for key in sec.order:
      if key in sec.values:
        result.add escapeVal(key, key = true)
        result.add "="
        result.add escapeVal(sec.values[key])
        result.add "\n"

proc readIniSafe(path: string): tuple[ok: bool, doc: IniDoc] =
  ## Not ok: there is no such file, or it cannot be read.
  result = (false, IniDoc(order: @[], sections: initTable[string, IniSection]()))
  if path.len == 0:
    return
  try:
    if not fileExists(path):
      return
    let content = readFile(path)
    result = (true, parseIni(content))
  except CatchableError:
    result = (false, IniDoc(order: @[], sections: initTable[string, IniSection]()))

proc writeIniAtomic(path: string, doc: IniDoc): bool =
  result = false
  if path.len == 0:
    return false
  var path = path
  inc gTmpCounter
  let suffix = ".tmp." & $getCurrentProcessId() & "." & $gTmpCounter
  var tmpPath = ""
  try:
    if symlinkExists(path): path = expandFilename(path)     # keep the link itself
    let dir = parentDir(path)
    tmpPath = path & suffix
    if dir.len > 0 and not dirExists(dir):
      createDir(dir)
    writeFile(tmpPath, serializeIni(doc))
    moveFile(tmpPath, path)
    result = true
  except CatchableError:
    try:
      if tmpPath.len > 0 and fileExists(tmpPath):
        removeFile(tmpPath)
    except CatchableError:
      discard
    result = false

# ----------------------------------------------------------- geometry clamping

func applyConstraintsToSize(w, h, minW, minH, maxW, maxH: float32): tuple[w, h: float32] =
  var rw = max(w, 1'f32)
  var rh = max(h, 1'f32)
  if maxW > 0'f32: rw = min(rw, maxW)
  if maxH > 0'f32: rh = min(rh, maxH)
  if minW > 0'f32: rw = max(rw, minW)
  if minH > 0'f32: rh = max(rh, minH)
  (rw, rh)

func intersectArea(a, b: RectF): float32 =
  let ix0 = max(a.x, b.x)
  let iy0 = max(a.y, b.y)
  let ix1 = min(a.x + a.w, b.x + b.w)
  let iy1 = min(a.y + a.h, b.y + b.h)
  if ix1 <= ix0 or iy1 <= iy0: 0'f32
  else: (ix1 - ix0) * (iy1 - iy0)

func clampRectToDisplays*(r: RectF, displays: openArray[RectF],
                          minW, minH, maxW, maxH: float32): RectF =
  ## Clamps a saved window rect against available displays and form constraints.
  ## If `r` is completely off every display, moves it onto the nearest display.
  let sz = applyConstraintsToSize(r.w, r.h, minW, minH, maxW, maxH)
  if displays.len == 0:
    return rectF(r.x, r.y, sz.w, sz.h)

  var bestIdx = 0
  var bestArea = 0'f32
  var hasOverlap = false
  for i in 0 ..< displays.len:
    let area = intersectArea(r, displays[i])
    if area > bestArea:
      bestArea = area
      bestIdx = i
      hasOverlap = true

  if not hasOverlap:
    let cx = r.x + sz.w * 0.5'f32
    let cy = r.y + sz.h * 0.5'f32
    var bestDist = Inf.float32
    for i in 0 ..< displays.len:
      let d = displays[i]
      let dx = (d.x + d.w * 0.5'f32) - cx
      let dy = (d.y + d.h * 0.5'f32) - cy
      let dist = dx * dx + dy * dy
      if dist < bestDist:
        bestDist = dist
        bestIdx = i

  let target = displays[bestIdx]
  var cw = min(sz.w, max(target.w, 1'f32))
  var ch = min(sz.h, max(target.h, 1'f32))
  let cs = applyConstraintsToSize(cw, ch, minW, minH, maxW, maxH)
  cw = min(cs.w, max(target.w, 1'f32))
  ch = min(cs.h, max(target.h, 1'f32))
  let maxX = max(target.x, target.x + target.w - cw)
  let maxY = max(target.y, target.y + target.h - ch)
  rectF(clamp(r.x, target.x, maxX), clamp(r.y, target.y, maxY), cw, ch)

# ------------------------------------------------------------- splitter helper

proc collectSplitters(c: Container, acc: var seq[Splitter]) =
  if c == nil: return
  for ch in c.children:
    if ch of Splitter:
      acc.add Splitter(ch)
    if ch of Container:
      collectSplitters(Container(ch), acc)

func splitterKey(s: Splitter, idx: int): string =
  if s.name.len > 0: "splitter." & s.name
  else: "splitter." & $idx

proc parseFloatSafe(s: string, outVal: var float32): bool =
  result = false
  if s.len == 0: return false
  try:
    let v = parseFloat(s)
    if classify(v) in {fcNan, fcInf, fcNegInf}: return false
    outVal = float32(v)
    result = true
  except ValueError:
    result = false

proc parseBoolSafe(s: string, outVal: var bool): bool =
  result = false
  let low = s.toLowerAscii()
  if low == "true" or low == "1" or low == "yes":
    outVal = true
    result = true
  elif low == "false" or low == "0" or low == "no":
    outVal = false
    result = true

# ----------------------------------------------------------------- properties

func active*(fs: FormStorage): bool = fs.fActive
proc `active=`*(fs: FormStorage, v: bool) = fs.fActive = v

func fileName*(fs: FormStorage): string = fs.fFileName
proc `fileName=`*(fs: FormStorage, v: string) = fs.fFileName = v

func section*(fs: FormStorage): string = fs.fSection
proc `section=`*(fs: FormStorage, v: string) = fs.fSection = v

proc `[]=`*(fs: FormStorage, key: string, value: string) =
  ## Stores a custom string value under `key` for the next `save()`.
  if key.len == 0: return
  fs.fValues[key] = value

proc get*(fs: FormStorage, key: string, default = ""): string =
  ## Returns the stored value for `key`, or `default` when absent.
  result = default
  if key in fs.fValues:
    result = fs.fValues[key]

proc effectiveFileName*(fs: FormStorage): string =
  if fs.fFileName.len > 0:
    return fs.fFileName
  var appName = ""
  try:
    appName = splitFile(getAppFilename()).name
  except CatchableError:
    appName = ""
  if appName.len == 0:
    appName = "nimvcl"
  getConfigDir() / appName / "forms.ini"

proc ownerForm(fs: FormStorage): Form =
  if fs != nil and fs.owner != nil and fs.owner of Form:
    Form(fs.owner)
  else:
    nil

proc effectiveSection*(fs: FormStorage): string =
  result = "Form"
  if fs.fSection.len > 0: result = fs.fSection
  else:
    let f = fs.ownerForm
    if f != nil and f.name.len > 0: result = f.name
  result = result.multiReplace(("]", ")"), ("\n", " "), ("\r", " ")).strip()
  if result.len == 0: result = "Form"

# ------------------------------------------------------------- save / restore

proc save*(fs: FormStorage): bool =
  ## Saves the owning form's normal bounds, maximized state, splitters, and
  ## custom values to the INI file (preserving other sections). Never raises on
  ## I/O or format errors. Returns `false` in design mode, when inactive, or on
  ## failure.
  result = false
  if fs == nil or fs.fDesigning or not fs.fActive or fs.fBusy:
    return false
  let f = fs.ownerForm
  if f == nil:
    return false
  fs.fBusy = true
  try:
    let h = fs.onSave
    if h != nil:
      h(fs)
    let path = fs.effectiveFileName
    let secName = fs.effectiveSection
    let readRes = readIniSafe(path)
    if not readRes.ok and (fileExists(path) or dirExists(path)):
      return false                    # it holds what we cannot read: leave it alone
    var doc = readRes.doc
    let st = f.windowState
    if st != wsMinimized:
      if st == wsNormal and not f.fullScreen:
        f.recordNormalBounds()
      let b = f.normalBounds
      doc.setIniValue(secName, "left", $int(round(b.x)))
      doc.setIniValue(secName, "top", $int(round(b.y)))
      doc.setIniValue(secName, "width", $int(round(b.w)))
      doc.setIniValue(secName, "height", $int(round(b.h)))
      doc.setIniValue(secName, "maximized", $(st == wsMaximized))
    var splitters: seq[Splitter] = @[]
    collectSplitters(f, splitters)
    for i, sp in splitters:
      let base = splitterKey(sp, i)
      let n = sp.neighbour
      if n != nil:
        let curSz = if sp.align in {alTop, alBottom}: n.height else: n.width
        let sz = if sp.collapsed and sp.savedSize > 0'f32: sp.savedSize else: curSz
        if sz > 0'f32 or not sp.collapsed:
          doc.setIniValue(secName, base & ".size", $int(round(sz)))
      doc.setIniValue(secName, base & ".collapsed", $sp.collapsed)
    for k, v in fs.fValues.pairs:
      doc.setIniValue(secName, "key." & k, v)
    result = writeIniAtomic(path, doc)
  finally:
    fs.fBusy = false

proc restore*(fs: FormStorage): bool =
  ## Restores the owning form's bounds, maximized state, splitters, and custom
  ## values from the INI file. Missing, unreadable, or damaged files change
  ## nothing and never raise. Returns `true` when the section was found.
  result = false
  if fs == nil or fs.fDesigning or not fs.fActive or fs.fBusy:
    return false
  let f = fs.ownerForm
  if f == nil:
    return false
  fs.fBusy = true
  try:
    let path = fs.effectiveFileName
    let secName = fs.effectiveSection
    let readRes = readIniSafe(path)
    if not readRes.ok or secName notin readRes.doc.sections:
      return false
    let sec = readRes.doc.sections[secName]
    result = true

    # Custom values
    for k, v in sec.values.pairs:
      if k.startsWith("key.") and k.len > 4:
        fs.fValues[k[4 .. ^1]] = v

    # Form bounds
    var l = f.left
    var t = f.top
    var w = f.width
    var h = f.height
    var hasLeft = false
    var hasTop = false
    var hasWidth = false
    var hasHeight = false
    if "left" in sec.values: hasLeft = parseFloatSafe(sec.values["left"], l)
    if "top" in sec.values: hasTop = parseFloatSafe(sec.values["top"], t)
    if "width" in sec.values: hasWidth = parseFloatSafe(sec.values["width"], w)
    if "height" in sec.values: hasHeight = parseFloatSafe(sec.values["height"], h)
    if hasWidth or hasHeight or hasLeft or hasTop:
      let k = f.constraints
      let displays = allDisplayUsableBounds(forcedScale(), userZoom())
      let clamped = clampRectToDisplays(rectF(l, t, w, h), displays,
                                        k.minWidth, k.minHeight, k.maxWidth, k.maxHeight)
      if hasLeft and hasTop and not isWaylandDriver():
        f.position = poDesigned
        f.setBounds(clamped.x, clamped.y, clamped.w, clamped.h)
      else:
        f.setBounds(f.left, f.top, clamped.w, clamped.h)
      f.recordNormalBounds()

    # Window state (only wsMaximized / wsNormal; never restore minimized)
    if "maximized" in sec.values:
      var isMax = false
      if parseBoolSafe(sec.values["maximized"], isMax):
        f.windowState = if isMax: wsMaximized else: wsNormal

    # Splitters
    var splitters: seq[Splitter] = @[]
    collectSplitters(f, splitters)
    for i, sp in splitters:
      let base = splitterKey(sp, i)
      let sizeKey = base & ".size"
      let colKey = base & ".collapsed"
      var hasSize = false
      var sz = 0'f32
      if sizeKey in sec.values:
        hasSize = parseFloatSafe(sec.values[sizeKey], sz)
      let n = sp.neighbour
      if hasSize and sz > 0'f32 and n != nil:
        # not `resizeTo`: before the first layout (or on a page not shown yet)
        # it would cut the size to a parent that has no real size
        if sp.collapsed: sp.collapsed = false
        let upright = sp.align in {alTop, alBottom}
        let most = (if upright: f.height else: f.width) - sp.minSize
        let size = max(min(sz, most), sp.minSize)
        if upright: n.height = size else: n.width = size
      if colKey in sec.values:
        var col = false
        if parseBoolSafe(sec.values[colKey], col):
          sp.collapsed = col

    let ev = fs.onRestore
    if ev != nil:
      ev(fs)
  finally:
    fs.fBusy = false

# ------------------------------------------------------------------ lifecycle

method beforeFormShow*(fs: FormStorage) =
  if fs.fDesigning or not fs.fActive: return
  discard fs.restore()

method beforeFormClose*(fs: FormStorage) =
  if fs.fDesigning or not fs.fActive: return
  discard fs.save()

method prepareForDesign*(fs: FormStorage) =
  fs.fDesigning = true
  procCall prepareForDesign(Component(fs))

method releaseResources*(fs: FormStorage) =
  fs.fValues.clear()
  procCall releaseResources(Component(fs))

proc initFormStorage*(fs: FormStorage, owner: Component = nil) =
  fs.initComponent(owner)
  fs.fActive = true
  fs.fFileName = ""
  fs.fSection = ""
  fs.fValues = initTable[string, string]()

proc newFormStorage*(owner: Component = nil): FormStorage {.discardable.} =
  new result
  result.initFormStorage(owner)
