## `Shape` and `SimpleChart`: geometric primitives and lightweight bar, line and
## pie charts.

import std/[math, strutils]
import ./common
import ../graphics/path

# ---------------------------------------------------------------------- Shape

type
  ShapeKind* = enum skRectangle, skRoundRect, skEllipse, skCircle

  Shape* = ref object of Control
    fShape: ShapeKind
    fFillColor: Color
    fStrokeColor: Color
    fStrokeWidth: float32
    fCornerRadius: float32

func shape*(s: Shape): ShapeKind = s.fShape
proc `shape=`*(s: Shape, v: ShapeKind) =
  if v == s.fShape: return
  s.fShape = v
  s.invalidate()

func fillColor*(s: Shape): Color = s.fFillColor
proc `fillColor=`*(s: Shape, v: Color) =
  if v == s.fFillColor: return
  s.fFillColor = v
  s.invalidate()

func strokeColor*(s: Shape): Color = s.fStrokeColor
proc `strokeColor=`*(s: Shape, v: Color) =
  if v == s.fStrokeColor: return
  s.fStrokeColor = v
  s.invalidate()

func strokeWidth*(s: Shape): float32 = s.fStrokeWidth
proc `strokeWidth=`*(s: Shape, v: float32) =
  let w = max(0'f32, v)
  if w == s.fStrokeWidth: return
  s.fStrokeWidth = w
  s.invalidate()

func cornerRadius*(s: Shape): float32 = s.fCornerRadius
proc `cornerRadius=`*(s: Shape, v: float32) =
  let r = max(0'f32, v)
  if r == s.fCornerRadius: return
  s.fCornerRadius = r
  s.invalidate()

method paint*(s: Shape, canvas: Canvas) =
  let r = s.clientRect
  let fill = if s.fFillColor.a > 0: s.fFillColor else: s.theme.surfaceAlt
  let stroke = if s.fStrokeColor.a > 0: s.fStrokeColor else: s.theme.borderStrong
  case s.fShape
  of skRectangle:
    canvas.fillRect(r, fill)
    if s.fStrokeWidth > 0: canvas.frameRect(r, stroke, s.fStrokeWidth)
  of skRoundRect:
    canvas.fillRoundRect(r, s.fCornerRadius, fill)
    if s.fStrokeWidth > 0: canvas.strokeRoundRect(r, s.fCornerRadius, stroke, s.fStrokeWidth)
  of skEllipse:
    canvas.fillEllipse(r, fill)
    if s.fStrokeWidth > 0: canvas.strokeEllipse(r, stroke, s.fStrokeWidth)
  of skCircle:
    let d = min(r.w, r.h)
    let cr = rectF(r.x + (r.w - d) / 2'f32, r.y + (r.h - d) / 2'f32, d, d)
    canvas.fillEllipse(cr, fill)
    if s.fStrokeWidth > 0: canvas.strokeEllipse(cr, stroke, s.fStrokeWidth)
  procCall paint(Control(s), canvas)

proc initShape*(s: Shape, owner: Component = nil) =
  s.initControl(owner)
  s.fShape = skRectangle
  s.fStrokeWidth = 1'f32
  s.fCornerRadius = 6'f32

proc newShape*(parent: Container = nil, shape = skRectangle,
               left = 0'f32, top = 0'f32, width = 80'f32, height = 80'f32): Shape {.discardable.} =
  new result
  result.initShape(parent)
  result.fShape = shape
  result.placeControl(parent, left, top, width, height)

# ---------------------------------------------------------------- SimpleChart

type
  ChartKind* = enum ckBar, ckLine, ckPie

  SimpleChart* = ref object of Control
    fChartKind: ChartKind
    fTitle: string
    fLabels: seq[string]
    fValues: seq[float32]
    fBarColor: Color
    fPointColors: seq[Color]

func chartKind*(c: SimpleChart): ChartKind = c.fChartKind
proc `chartKind=`*(c: SimpleChart, v: ChartKind) =
  if v == c.fChartKind: return
  c.fChartKind = v
  c.invalidate()

func title*(c: SimpleChart): string = c.fTitle
proc `title=`*(c: SimpleChart, v: string) =
  if v == c.fTitle: return
  c.fTitle = v
  c.invalidate()

func labels*(c: SimpleChart): seq[string] = c.fLabels
proc `labels=`*(c: SimpleChart, v: seq[string]) =
  c.fLabels = v
  c.invalidate()

proc finite(v: float32): float32 =
  if v.classify in {fcNan, fcInf, fcNegInf}:
    raise newException(ValueError, "Chart value must be finite: " & $v)
  v

func values*(c: SimpleChart): seq[float32] = c.fValues
proc `values=`*(c: SimpleChart, v: seq[float32]) =
  ## Raises `ValueError`, without changing the chart, for a NaN or infinity.
  for x in v: discard finite(x)
  c.fValues = v
  c.invalidate()

func valueLines*(c: SimpleChart): seq[string] =
  ## Chart point values as text (what a form file stores for `valueLines`).
  result = @[]
  for v in c.fValues: result.add $v

proc `valueLines=`*(c: SimpleChart, v: seq[string]) =
  ## Parses and replaces chart values from text lines; raises `ValueError`
  ## without modifying the chart if any entry is malformed or non-finite.
  var next: seq[float32] = @[]
  for raw in v:
    next.add finite(float32(parseFloat(raw.strip())))
  c.fValues = next
  c.invalidate()

func barColor*(c: SimpleChart): Color = c.fBarColor
proc `barColor=`*(c: SimpleChart, v: Color) =
  if v == c.fBarColor: return
  c.fBarColor = v
  c.invalidate()

func pointColors*(c: SimpleChart): seq[Color] = c.fPointColors
proc `pointColors=`*(c: SimpleChart, v: seq[Color]) =
  ## A colour for each value; one with alpha 0, or missing, is chosen by the chart.
  c.fPointColors = v
  c.invalidate()

func pointColorLines*(c: SimpleChart): seq[string] =
  ## The point colours as text such as "#3b82f6", an empty one for alpha 0 (what a
  ## form file stores).
  result = @[]
  for v in c.fPointColors: result.add (if v.a == 0: "" else: $v)

proc `pointColorLines=`*(c: SimpleChart, v: seq[string]) =
  ## Raises `ValueError`, without changing the chart, for text that is not a colour.
  var next: seq[Color] = @[]
  for raw in v:
    let s = raw.strip
    next.add (if s.len == 0: Color() else: parseColor(s))
  c.pointColors = next

proc colorOf*(c: SimpleChart, i: int): Color =
  ## The colour value `i` is drawn in. Without `pointColors` the slices of a pie
  ## differ in hue, beginning with `barColor`.
  if i >= 0 and i < c.fPointColors.len and c.fPointColors[i].a > 0: return c.fPointColors[i]
  result = if c.fBarColor.a > 0: c.fBarColor else: c.theme.accent
  if c.fChartKind == ckPie and i > 0:
    # the golden angle: neighbours differ much, and no hue comes back soon
    let base = result.toOklch
    result = oklch(base.l, max(base.c, 0.12), base.h + float32(i) * 137.5)

proc addPoint*(c: SimpleChart, label: string, val: float32) =
  ## Raises `ValueError` for a NaN or infinity.
  discard finite(val)
  c.fLabels.add label
  c.fValues.add val
  c.invalidate()

proc clear*(c: SimpleChart) =
  ## Removes the points. `pointColors` stay, like the other settings.
  c.fLabels.setLen(0)
  c.fValues.setLen(0)
  c.invalidate()

func plotRect(c: SimpleChart): RectF =
  let top = if c.fTitle.len > 0: 26'f32 else: 10'f32
  rectF(12, top, max(c.width - 24, 10), max(c.height - 24 - top, 10))

type ValueRange = tuple[lo, hi: float]

func valueRange(c: SimpleChart): ValueRange =
  ## The values the plot spans: always 0, so bars start at the base line.
  result = (0.0, 0.0)
  for v in c.fValues:
    result.lo = min(result.lo, float(v))
    result.hi = max(result.hi, float(v))
  if result.lo == result.hi: result.hi = 1

func yOf(p: RectF, range: ValueRange, v: float): float32 =
  p.bottom - float32((v - range.lo) / (range.hi - range.lo)) * p.h

func pointRect(c: SimpleChart, i: int, p: RectF, range: ValueRange): RectF =
  let stepW = p.w / float32(c.fValues.len)
  let x = p.x + float32(i) * stepW
  let y = p.yOf(range, float(c.fValues[i]))
  case c.fChartKind
  of ckBar:
    let base = p.yOf(range, 0)
    rectF(x + 3, min(y, base), max(4'f32, stepW - 6), abs(y - base))
  of ckLine, ckPie: rectF(x + stepW / 2 - 3, y - 3, 6, 6)

func pieRect(c: SimpleChart): RectF =
  let p = rectF(12, c.plotRect.y, max(c.width - 24, 10), max(c.height - c.plotRect.y - 10, 10))
  let d = min(p.h, p.w)
  rectF(p.x, p.y + (p.h - d) / 2, d, d)

func pieAngles*(c: SimpleChart, i: int): tuple[start, sweep: float32] =
  ## The slice of value `i` in degrees, clockwise, 0 at three o'clock; the first
  ## one begins at the top. Zero and negative values have no slice.
  var total, before = 0.0
  for k, v in c.fValues:
    if v > 0:
      total += float(v)
      if k < i: before += float(v)
  if total <= 0 or i < 0 or i >= c.fValues.len or c.fValues[i] <= 0: return (-90'f32, 0'f32)
  (float32(before / total * 360 - 90), float32(float(c.fValues[i]) / total * 360))

proc slicePath(c: SimpleChart, i: int): PathData =
  result = PathData()
  let (start, sweep) = c.pieAngles(i)
  let r = c.pieRect
  if sweep > 0:
    result.addPie(r.x + r.w / 2, r.y + r.h / 2, r.w / 2, r.h / 2, start, sweep)

proc pointRect*(c: SimpleChart, i: int): RectF =
  ## What is drawn for value `i`, in client coordinates: the bar between the
  ## base line and the value, the dot of a `ckLine` chart
  ## (lines join the dots), or the area around a slice of a pie.
  if i < 0 or i >= c.fValues.len: rectF(0, 0, 0, 0)
  elif c.fChartKind == ckPie: c.slicePath(i).bounds
  else: c.pointRect(i, c.plotRect, c.valueRange)

proc paintPie(c: SimpleChart, canvas: Canvas) =
  let th = c.theme
  let r = c.pieRect
  let back = if c.ownColor: c.color else: th.surface
  var slices = 0
  for v in c.fValues:
    if v > 0: inc slices
  for i in 0 ..< c.fValues.len:
    let p = c.slicePath(i)
    if p.isEmpty: continue
    canvas.fillPath(p, c.colorOf(i))
    if slices > 1: canvas.strokePath(p, back, pen(1.5, join = ljRound))   # a gap between slices
  # the legend, right of the pie, as far as there is room
  let x = r.right + 16
  let w = c.width - x - 10
  if w < 40: return
  const RowH = 20'f32
  let top = c.plotRect.y
  let rows = max(int((c.height - top - 6) / RowH), 0)
  let more = slices > rows
  var row = 0
  let f = c.effectiveFont
  for i, v in c.fValues:
    if v <= 0: continue
    let line = rectF(x, top + float32(row) * RowH, w, RowH)
    if row >= rows: break
    if more and row == rows - 1:
      canvas.textRect("+ " & $(slices - row), f, line, th.textMuted, taLeft, vaCenter)
      break
    canvas.fillRoundRect(rectF(line.x, line.y + 4, 12, 12), 3, c.colorOf(i))
    let share = $int(round(c.pieAngles(i).sweep / 3.6)) & "%"
    let shareW = canvas.measureText(share, f).w
    canvas.textRect(share, f, line, th.textMuted, taRight, vaCenter)
    if i < c.fLabels.len:
      canvas.textRect(c.fLabels[i], f, rectF(line.x + 18, line.y, max(line.w - 24 - shareW, 0), RowH),
                      th.text, taLeft, vaCenter)
    inc row

proc paintChart(c: SimpleChart, canvas: Canvas) =
  let th = c.theme
  let r = c.clientRect
  canvas.fillRect(r, if c.ownColor: c.color else: th.surface)
  canvas.frameRect(r, th.border)
  if c.fTitle.len > 0:
    canvas.drawText(c.fTitle, c.effectiveFont, 10'f32, 6'f32, th.text)
  let n = c.fValues.len
  if n == 0: return
  if c.fChartKind == ckPie:
    c.paintPie(canvas)
    return
  let p = c.plotRect
  let col = if c.fBarColor.a > 0: c.fBarColor else: th.accent
  let stepW = p.w / float32(n)
  let range = c.valueRange
  if range.lo < 0:
    let y = p.yOf(range, 0)
    canvas.line(p.x, y, p.right, y, th.border)
  var last = pointF(0, 0)
  for i in 0 ..< n:
    let m = c.pointRect(i, p, range)
    case c.fChartKind
    of ckPie: discard
    of ckBar: canvas.fillRect(m, c.colorOf(i))
    of ckLine:
      let at = pointF(m.x + m.w / 2, m.y + m.h / 2)
      if i > 0: canvas.line(last.x, last.y, at.x, at.y, col, 2)
      canvas.fillEllipse(m, c.colorOf(i))
      last = at
    if i < c.fLabels.len:
      canvas.drawText(c.fLabels[i], c.effectiveFont, p.x + float32(i) * stepW + 3'f32,
                      p.bottom + 4'f32, th.textMuted)

method paint*(c: SimpleChart, canvas: Canvas) =
  c.paintChart(canvas)
  procCall paint(Control(c), canvas)

proc initSimpleChart*(c: SimpleChart, owner: Component = nil) =
  c.initControl(owner)
  c.fChartKind = ckBar

proc newSimpleChart*(parent: Container = nil, title = "", chartKind = ckBar,
                     left = 0'f32, top = 0'f32, width = 280'f32, height = 180'f32): SimpleChart {.discardable.} =
  new result
  result.initSimpleChart(parent)
  result.fTitle = title
  result.fChartKind = chartKind
  result.placeControl(parent, left, top, width, height)
