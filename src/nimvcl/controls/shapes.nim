## `Shape` and `SimpleChart`: geometric primitives and lightweight bar/line
## charts.

import std/[math, strutils]
import ./common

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
  ChartKind* = enum ckBar, ckLine

  SimpleChart* = ref object of Control
    fChartKind: ChartKind
    fTitle: string
    fLabels: seq[string]
    fValues: seq[float32]
    fBarColor: Color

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

func values*(c: SimpleChart): seq[float32] = c.fValues
proc `values=`*(c: SimpleChart, v: seq[float32]) =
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
    let s = raw.strip()
    let parsed = parseFloat(s)
    if parsed.classify in {fcNan, fcInf, fcNegInf}:
      raise newException(ValueError, "Chart value must be finite: " & s)
    let fv = float32(parsed)
    if fv.classify in {fcNan, fcInf, fcNegInf}:
      raise newException(ValueError, "Chart value must be finite: " & s)
    next.add fv
  c.fValues = next
  c.invalidate()

func barColor*(c: SimpleChart): Color = c.fBarColor
proc `barColor=`*(c: SimpleChart, v: Color) =
  if v == c.fBarColor: return
  c.fBarColor = v
  c.invalidate()

proc addPoint*(c: SimpleChart, label: string, val: float32) =
  c.fLabels.add label
  c.fValues.add val
  c.invalidate()

proc clear*(c: SimpleChart) =
  c.fLabels.setLen(0)
  c.fValues.setLen(0)
  c.invalidate()

method paint*(c: SimpleChart, canvas: Canvas) =
  let th = c.theme
  let r = c.clientRect
  canvas.fillRect(r, if c.ownColor: c.color else: th.surface)
  canvas.frameRect(r, th.border)
  let topPad = if c.fTitle.len > 0: 26'f32 else: 10'f32
  if c.fTitle.len > 0:
    canvas.drawText(c.fTitle, c.effectiveFont, 10'f32, 6'f32, th.text)
  let n = c.fValues.len
  if n == 0: return
  var maxVal = 1'f32
  for v in c.fValues:
    if v > maxVal: maxVal = v
  let plotL = 12'f32
  let plotR = max(plotL + 10'f32, r.w - 12'f32)
  let plotB = max(topPad + 10'f32, r.h - 24'f32)
  let plotH = plotB - topPad
  let plotW = plotR - plotL
  let col = if c.fBarColor.a > 0: c.fBarColor else: th.accent
  let stepW = plotW / float32(n)
  for i, v in c.fValues:
    let h = clamp(v / maxVal, 0'f32, 1'f32) * plotH
    let x = plotL + float32(i) * stepW
    let y = plotB - h
    case c.fChartKind
    of ckBar:
      let bw = max(4'f32, stepW - 6'f32)
      canvas.fillRect(rectF(x + 3'f32, y, bw, h), col)
    of ckLine:
      let px = x + stepW / 2'f32
      canvas.fillEllipse(rectF(px - 3'f32, y - 3'f32, 6'f32, 6'f32), col)
    if i < c.fLabels.len:
      canvas.drawText(c.fLabels[i], c.effectiveFont, x + 3'f32, plotB + 4'f32, th.textMuted)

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
