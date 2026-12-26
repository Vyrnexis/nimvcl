## Vector paths, brushes, pens and transforms, and the rasterizer behind
## `Canvas.fillPath` and `Canvas.strokePath`. Pure Nim, no SDL.
##
## Everything here is in logical pixels until `rasterize`, which works in device
## pixels. Angles are in degrees, clockwise from three o'clock, as in Delphi's
## FireMonkey.
##
## Coverage is exact along a row and sampled `SubRows` times down a pixel; the
## winding number decides what is inside, so overlapping parts of a path or a
## stroke never count twice.

import std/[math, algorithm]
import ./color, ./geometry

type
  Matrix2D* = object
    ## Maps (x, y) to (a*x + c*y + tx, b*x + d*y + ty). `identity()` changes
    ## nothing; an all-zero one maps everything to one point.
    a*, b*, c*, d*, tx*, ty*: float32

  PathVerb = enum pvMove, pvLine, pvCurve, pvClose

  PathData* = object
    ## Lines and curves, in one or more figures. A value: assigning copies it.
    verbs: seq[PathVerb]
    points: seq[PointF]
    start, last: PointF

  FillRule* = enum
    frNonZero       ## overlapping figures drawn the same way round join up
    frEvenOdd       ## every overlap is a hole

  GradientStop* = object
    offset*: float32            ## 0 .. 1 along the gradient
    color*: Color

  BrushKind* = enum bkSolid, bkLinear, bkRadial

  Brush* = object
    ## What a shape is filled with; see `solidBrush`, `linearGradient` and
    ## `radialGradient`.
    kind*: BrushKind
    color*: Color               ## of a solid brush
    p1*, p2*: PointF            ## start and end of a linear gradient; `p1` is
                                ## the centre of a radial one
    radius*: float32
    stops*: seq[GradientStop]

  LineCap* = enum lcButt, lcRound, lcSquare
  LineJoin* = enum ljMiter, ljRound, ljBevel

  Pen* = object
    ## How a line is drawn; see `pen`.
    width*: float32
    cap*: LineCap
    join*: LineJoin
    miterLimit*: float32        ## a longer corner is cut off
    dash*: seq[float32]         ## lengths of line and gap in turn; empty: a solid line
    dashOffset*: float32        ## where in the pattern the line begins

# ------------------------------------------------------------------- matrices

func identity*(): Matrix2D = Matrix2D(a: 1, d: 1)
func translation*(dx, dy: float32): Matrix2D = Matrix2D(a: 1, d: 1, tx: dx, ty: dy)
func scaling*(sx, sy: float32): Matrix2D = Matrix2D(a: sx, d: sy)
func scaling*(s: float32): Matrix2D = scaling(s, s)

func `*`*(outer, inner: Matrix2D): Matrix2D =
  ## The map that does `inner` first, then `outer`.
  Matrix2D(a: outer.a * inner.a + outer.c * inner.b,
           b: outer.b * inner.a + outer.d * inner.b,
           c: outer.a * inner.c + outer.c * inner.d,
           d: outer.b * inner.c + outer.d * inner.d,
           tx: outer.a * inner.tx + outer.c * inner.ty + outer.tx,
           ty: outer.b * inner.tx + outer.d * inner.ty + outer.ty)

func rotation*(degrees: float32): Matrix2D =
  ## Clockwise around the origin.
  let r = degToRad(float(degrees))
  let (s, c) = (float32(sin(r)), float32(cos(r)))
  Matrix2D(a: c, b: s, c: -s, d: c)

func rotation*(degrees, cx, cy: float32): Matrix2D =
  ## Clockwise around (cx, cy).
  translation(cx, cy) * rotation(degrees) * translation(-cx, -cy)

func apply*(m: Matrix2D, p: PointF): PointF =
  pointF(m.a * p.x + m.c * p.y + m.tx, m.b * p.x + m.d * p.y + m.ty)

func apply*(m: Matrix2D, r: RectF): RectF =
  ## The smallest upright rectangle around the mapped one.
  let ps = [m.apply(pointF(r.x, r.y)), m.apply(pointF(r.right, r.y)),
            m.apply(pointF(r.right, r.bottom)), m.apply(pointF(r.x, r.bottom))]
  var (x0, y0, x1, y1) = (ps[0].x, ps[0].y, ps[0].x, ps[0].y)
  for p in ps:
    x0 = min(x0, p.x)
    y0 = min(y0, p.y)
    x1 = max(x1, p.x)
    y1 = max(y1, p.y)
  rectF(x0, y0, x1 - x0, y1 - y0)

func determinant*(m: Matrix2D): float32 = m.a * m.d - m.b * m.c

func isTranslation*(m: Matrix2D): bool =
  m.a == 1 and m.b == 0 and m.c == 0 and m.d == 1

func inverse*(m: Matrix2D): Matrix2D =
  ## Undoes `m`; all zero when that is impossible (a scale of 0).
  let det = m.determinant
  if abs(det) < 1e-12 or det.classify in {fcNan, fcInf, fcNegInf}: return Matrix2D()
  result = Matrix2D(a: m.d / det, b: -m.b / det, c: -m.c / det, d: m.a / det)
  result.tx = -(result.a * m.tx + result.c * m.ty)
  result.ty = -(result.b * m.tx + result.d * m.ty)

# ------------------------------------------------------------- building paths

func isEmpty*(p: PathData): bool = p.verbs.len == 0
func lastPoint*(p: PathData): PointF = p.last
  ## Where the next line starts.

proc clear*(p: var PathData) =
  p.verbs.setLen 0
  p.points.setLen 0
  p.start = PointF()
  p.last = PointF()

proc moveTo*(p: var PathData, x, y: float32) =
  ## Starts a new figure.
  p.verbs.add pvMove
  p.last = pointF(x, y)
  p.start = p.last
  p.points.add p.last

proc needStart(p: var PathData) =
  if p.verbs.len == 0 or p.verbs[^1] == pvClose: p.moveTo(p.last.x, p.last.y)

proc lineTo*(p: var PathData, x, y: float32) =
  p.needStart()
  p.verbs.add pvLine
  p.last = pointF(x, y)
  p.points.add p.last

proc curveTo*(p: var PathData, x1, y1, x2, y2, x, y: float32) =
  ## A cubic Bezier curve to (x, y); (x1, y1) and (x2, y2) are its control points.
  p.needStart()
  p.verbs.add pvCurve
  p.points.add pointF(x1, y1)
  p.points.add pointF(x2, y2)
  p.last = pointF(x, y)
  p.points.add p.last

proc quadCurveTo*(p: var PathData, cx, cy, x, y: float32) =
  ## A quadratic Bezier curve to (x, y) with the control point (cx, cy).
  p.needStart()
  let q = p.last
  p.curveTo(q.x + (cx - q.x) * 2 / 3, q.y + (cy - q.y) * 2 / 3,
            x + (cx - x) * 2 / 3, y + (cy - y) * 2 / 3, x, y)

proc closePath*(p: var PathData) =
  ## A line back to where the figure began, joined there.
  if p.verbs.len == 0 or p.verbs[^1] == pvClose: return
  p.verbs.add pvClose
  p.last = p.start

proc arcCurves(p: var PathData, cx, cy, rx, ry, startAngle, sweep: float32) =
  let n = max(int(ceil(abs(sweep) / 90 - 1e-4)), 1)
  let step = degToRad(float(sweep)) / float(n)
  let k = 4 / 3 * tan(step / 4)
  var a = degToRad(float(startAngle))
  for i in 0 ..< n:
    let (c0, s0) = (cos(a), sin(a))
    a += step
    let (c1, s1) = (cos(a), sin(a))
    p.curveTo(cx + rx * float32(c0 - k * s0), cy + ry * float32(s0 + k * c0),
              cx + rx * float32(c1 + k * s1), cy + ry * float32(s1 - k * c1),
              cx + rx * float32(c1), cy + ry * float32(s1))

proc arcTo*(p: var PathData, cx, cy, rx, ry, startAngle, sweepAngle: float32) =
  ## A part of the ellipse around (cx, cy), joined to the figure with a line. A
  ## positive `sweepAngle` goes clockwise; more than 360 is a whole turn.
  let a = degToRad(float(startAngle))
  let (x, y) = (cx + rx * float32(cos(a)), cy + ry * float32(sin(a)))
  if p.verbs.len == 0 or p.verbs[^1] == pvClose: p.moveTo(x, y)
  else: p.lineTo(x, y)
  p.arcCurves(cx, cy, rx, ry, startAngle, clamp(sweepAngle, -360, 360))

proc addArc*(p: var PathData, cx, cy, rx, ry, startAngle, sweepAngle: float32) =
  ## Like `arcTo`, as a figure of its own.
  let a = degToRad(float(startAngle))
  p.moveTo(cx + rx * float32(cos(a)), cy + ry * float32(sin(a)))
  p.arcCurves(cx, cy, rx, ry, startAngle, clamp(sweepAngle, -360, 360))

proc addPie*(p: var PathData, cx, cy, rx, ry, startAngle, sweepAngle: float32) =
  ## A slice of the ellipse, closed through its centre.
  if abs(sweepAngle) >= 360: p.addArc(cx, cy, rx, ry, startAngle, sweepAngle)
  else:
    p.moveTo(cx, cy)
    p.arcTo(cx, cy, rx, ry, startAngle, sweepAngle)
  p.closePath()

proc addRect*(p: var PathData, r: RectF) =
  p.moveTo(r.x, r.y)
  p.lineTo(r.right, r.y)
  p.lineTo(r.right, r.bottom)
  p.lineTo(r.x, r.bottom)
  p.closePath()

proc addRoundRect*(p: var PathData, r: RectF, radius: float32) =
  let q = clamp(radius, 0, max(min(r.w, r.h) / 2, 0))
  if q <= 0:
    p.addRect(r)
    return
  p.moveTo(r.x + q, r.y)
  p.arcTo(r.right - q, r.y + q, q, q, -90, 90)
  p.arcTo(r.right - q, r.bottom - q, q, q, 0, 90)
  p.arcTo(r.x + q, r.bottom - q, q, q, 90, 90)
  p.arcTo(r.x + q, r.y + q, q, q, 180, 90)
  p.closePath()

proc addEllipse*(p: var PathData, r: RectF) =
  ## The ellipse that fits into `r`.
  p.addArc(r.x + r.w / 2, r.y + r.h / 2, r.w / 2, r.h / 2, 0, 360)
  p.closePath()

proc addPolygon*(p: var PathData, points: openArray[PointF], closed = true) =
  for i, q in points:
    if i == 0: p.moveTo(q.x, q.y) else: p.lineTo(q.x, q.y)
  if closed and points.len > 0: p.closePath()

proc addPath*(p: var PathData, other: PathData, m = identity()) =
  ## Adds the figures of `other`, mapped by `m`.
  if other.verbs.len == 0: return               # the current point stays
  # `other` may be `p` itself: read everything that grows or changes first
  let (nv, np) = (other.verbs.len, other.points.len)
  let (start, last) = (m.apply(other.start), m.apply(other.last))
  for i in 0 ..< nv: p.verbs.add other.verbs[i]
  for i in 0 ..< np: p.points.add m.apply(other.points[i])
  p.start = start
  p.last = last

proc transform*(p: var PathData, m: Matrix2D) =
  for q in p.points.mitems: q = m.apply(q)
  p.start = m.apply(p.start)
  p.last = m.apply(p.last)

func bounds*(p: PathData): RectF =
  ## Around all points, control points included, so it can be larger than what
  ## is drawn.
  if p.points.len == 0: return rectF(0, 0, 0, 0)
  var (x0, y0) = (p.points[0].x, p.points[0].y)
  var (x1, y1) = (x0, y0)
  for q in p.points:
    x0 = min(x0, q.x)
    y0 = min(y0, q.y)
    x1 = max(x1, q.x)
    y1 = max(y1, q.y)
  rectF(x0, y0, x1 - x0, y1 - y0)

# ------------------------------------------------------------- brushes and pens

func solidBrush*(c: Color): Brush = Brush(kind: bkSolid, color: c)

func gradientStop*(offset: float32, color: Color): GradientStop =
  GradientStop(offset: offset, color: color)

func linearGradient*(x1, y1, x2, y2: float32, stops: openArray[GradientStop]): Brush =
  ## Colours change from (x1, y1) to (x2, y2) and stay the same beyond them.
  Brush(kind: bkLinear, p1: pointF(x1, y1), p2: pointF(x2, y2), stops: @stops)

func linearGradient*(x1, y1, x2, y2: float32, first, last: Color): Brush =
  linearGradient(x1, y1, x2, y2, [gradientStop(0, first), gradientStop(1, last)])

func radialGradient*(cx, cy, radius: float32, stops: openArray[GradientStop]): Brush =
  ## Colours change from the centre outwards and stay the same beyond `radius`.
  Brush(kind: bkRadial, p1: pointF(cx, cy), radius: radius, stops: @stops)

func radialGradient*(cx, cy, radius: float32, first, last: Color): Brush =
  radialGradient(cx, cy, radius, [gradientStop(0, first), gradientStop(1, last)])

func pen*(width: float32 = 1, cap = lcButt, join = ljMiter,
          dash: openArray[float32] = [], miterLimit: float32 = 4,
          dashOffset: float32 = 0): Pen =
  Pen(width: width, cap: cap, join: join, miterLimit: miterLimit, dash: @dash,
      dashOffset: dashOffset)

# ------------------------------------------------------------------ flattening

type
  Contour* = object
    ## One figure as straight lines.
    points*: seq[PointF]
    closed*: bool
    smooth: seq[bool]           ## the corner at this point is inside a curve

const
  MaxCurveParts = 200
  Limit = 1e6'f32               # far off any screen; keeps the arithmetic exact enough

func sane(p: PointF): bool =
  abs(p.x) <= Limit and abs(p.y) <= Limit          # false for NaN as well

proc addPoint(c: var Contour, p: PointF, smooth: bool) =
  if c.points.len > 0 and c.points[^1] == p: return
  c.points.add p
  c.smooth.add smooth

proc flatten*(p: PathData, tolerance: float32 = 0.1): seq[Contour] =
  ## The figures as straight lines, off a curve by at most about `tolerance`. A
  ## figure with a point that is not finite, or absurdly far away, is left out.
  result = @[]
  var cur = Contour()
  var ok = true
  var at = 0

  template flush() =
    if ok and cur.points.len > 0: result.add move(cur)
    cur = Contour()
    ok = true

  for v in p.verbs:
    case v
    of pvMove:
      flush()
      ok = p.points[at].sane
      cur.addPoint(p.points[at], false)
      inc at
    of pvLine:
      ok = ok and p.points[at].sane
      cur.addPoint(p.points[at], false)
      inc at
    of pvCurve:
      let (p1, p2, p3) = (p.points[at], p.points[at + 1], p.points[at + 2])
      at += 3
      ok = ok and p1.sane and p2.sane and p3.sane
      if not ok or cur.points.len == 0: continue
      let p0 = cur.points[^1]
      # the second differences bound how far a chord can be off (Wang's formula)
      let dx = max(abs(p0.x - 2 * p1.x + p2.x), abs(p1.x - 2 * p2.x + p3.x))
      let dy = max(abs(p0.y - 2 * p1.y + p2.y), abs(p1.y - 2 * p2.y + p3.y))
      let n = clamp(int(ceil(sqrt(0.75 * hypot(dx, dy) / max(tolerance, 1e-4)))),
                    1, MaxCurveParts)
      for i in 1 .. n:
        if i == n: cur.addPoint(p3, false)
        else:
          let t = float32(i) / float32(n)
          let u = 1 - t
          let (w0, w1, w2, w3) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
          cur.addPoint(pointF(w0 * p0.x + w1 * p1.x + w2 * p2.x + w3 * p3.x,
                              w0 * p0.y + w1 * p1.y + w2 * p2.y + w3 * p3.y), true)
    of pvClose:
      if ok and cur.points.len > 0:
        cur.closed = true
        if cur.points.len > 1 and cur.points[0] == cur.points[^1]:
          cur.points.setLen cur.points.len - 1
          cur.smooth.setLen cur.points.len
      flush()
  flush()

# --------------------------------------------------------------------- strokes

func `-`(a, b: PointF): PointF = pointF(a.x - b.x, a.y - b.y)
func `+`(a, b: PointF): PointF = pointF(a.x + b.x, a.y + b.y)
func `*`(a: PointF, s: float32): PointF = pointF(a.x * s, a.y * s)
func cross(a, b: PointF): float32 = a.x * b.y - a.y * b.x
func dot(a, b: PointF): float32 = a.x * b.x + a.y * b.y
func len(a: PointF): float32 = hypot(a.x, a.y)

proc addPiece(dest: var seq[Contour], points: varargs[PointF]) =
  ## A convex piece of a stroke. All pieces go the same way round, so where they
  ## overlap they join up (`frNonZero`).
  var area = 0'f32
  for i in 0 ..< points.len: area += cross(points[i], points[(i + 1) mod points.len])
  var c = Contour(closed: true)
  if area >= 0:
    for p in points: c.points.add p
  else:
    for i in countdown(points.len - 1, 0): c.points.add points[i]
  dest.add c

proc addFan(dest: var seq[Contour], centre: PointF, radius, first, sweep, tolerance: float32) =
  ## The part of a disc from angle `first` over `sweep` (radians).
  let step = 2 * arccos(clamp(1 - tolerance / max(radius, 1e-3), 0.0'f32, 0.999'f32))
  let n = clamp(int(ceil(abs(sweep) / step)), 1, 128)
  var ps = @[centre]
  for i in 0 .. n:
    let a = first + sweep * float32(i) / float32(n)
    ps.add centre + pointF(cos(a), sin(a)) * radius
  dest.addPiece ps

proc addJoin(dest: var seq[Contour], at, d0, d1: PointF, hw: float32, join: LineJoin,
             miterLimit, tolerance: float32) =
  ## Fills the gap on the outside of a corner; `d0` and `d1` are the directions
  ## of the two lines.
  let turn = cross(d0, d1)
  let along = dot(d0, d1)
  if along > 0 and abs(turn) * hw < tolerance / 2: return     # no gap to see
  let side = if turn > 0: -1'f32 else: 1'f32       # the outside of the corner
  let n0 = pointF(-d0.y, d0.x) * (side * hw)
  let n1 = pointF(-d1.y, d1.x) * (side * hw)
  case join
  of ljRound:
    var sweep = arctan2(cross(n0, n1), dot(n0, n1))
    if along < 0 and abs(turn) < 1e-6: sweep = -side * PI     # straight back: round the front
    dest.addFan(at, hw, arctan2(n0.y, n0.x), sweep, tolerance)
  of ljMiter, ljBevel:
    # 1 / sin(half the angle between the lines) is the length of the corner
    let cosHalf = sqrt(max((1 + along) / 2, 0))
    if join == ljMiter and cosHalf > 1e-3 and 1 / cosHalf <= miterLimit:
      let mid = n0 + n1
      dest.addPiece(at, at + n0, at + mid * (hw / (cosHalf * mid.len)), at + n1)
    else: dest.addPiece(at, at + n0, at + n1)

proc strokeContour(dest: var seq[Contour], c: Contour, pen: Pen, hw, tolerance: float32) =
  let n = c.points.len
  if n == 1:                                       # a dot, if the ends show it
    let p = c.points[0]
    case pen.cap
    of lcRound: dest.addFan(p, hw, 0, 2 * PI, tolerance)
    of lcSquare:
      dest.addPiece(pointF(p.x - hw, p.y - hw), pointF(p.x + hw, p.y - hw),
                    pointF(p.x + hw, p.y + hw), pointF(p.x - hw, p.y + hw))
    of lcButt: discard
    return
  let segs = if c.closed: n else: n - 1
  var first, prev = PointF()
  for i in 0 ..< segs:
    var a = c.points[i]
    var b = c.points[(i + 1) mod n]
    let d = (b - a) * (1 / max((b - a).len, 1e-9))
    if i == 0: first = d
    else:
      dest.addJoin(a, prev, d, hw, if c.smooth.len > i and c.smooth[i]: ljRound else: pen.join,
                   pen.miterLimit, tolerance)
    if not c.closed:
      let side = arctan2(d.x, -d.y)                # the angle of the normal
      if i == 0:
        if pen.cap == lcSquare: a = a - d * hw
        elif pen.cap == lcRound: dest.addFan(a, hw, side, PI, tolerance)
      if i == segs - 1:
        if pen.cap == lcSquare: b = b + d * hw
        elif pen.cap == lcRound: dest.addFan(b, hw, side, -PI, tolerance)
    let o = pointF(-d.y, d.x) * hw
    dest.addPiece(a + o, a - o, b - o, b + o)
    prev = d
  if c.closed: dest.addJoin(c.points[0], prev, first, hw, pen.join, pen.miterLimit, tolerance)

const MaxDashes = 20_000      # in one path: a tiny pattern must not hang the program

proc dashed(contours: seq[Contour], pen: Pen): seq[Contour] =
  var total = 0'f32
  for d in pen.dash:
    if not (d >= 0 and d < Limit): return contours
    total += d
  if total <= 0: return contours
  # an odd pattern is used twice, so lines and gaps stay in turn
  let pattern = if pen.dash.len mod 2 == 1: pen.dash & pen.dash else: pen.dash
  if pen.dash.len mod 2 == 1: total *= 2
  var length = 0'f32
  for c in contours:
    for i in 1 ..< c.points.len: length += (c.points[i] - c.points[i - 1]).len
  if length / total * float32(pattern.len) > MaxDashes: return contours
  result = @[]
  for c in contours:
    var at = 0
    var left = pen.dashOffset mod total
    if not (abs(left) <= total): left = 0            # NaN
    if left < 0: left += total
    while left >= pattern[at] and left > 0:
      left -= pattern[at]
      at = (at + 1) mod pattern.len
    left = pattern[at] - left
    var cur = Contour()
    let n = c.points.len
    if at mod 2 == 0: cur.addPoint(c.points[0], false)
    for i in 0 ..< (if c.closed: n else: n - 1):
      let a = c.points[i]
      let b = c.points[(i + 1) mod n]
      let size = (b - a).len
      var done = 0'f32
      while size - done > left:
        done += left
        let p = a + (b - a) * (done / size)
        if at mod 2 == 0:
          cur.addPoint(p, false)
          result.add move(cur)
          cur = Contour()
        else:
          cur = Contour()
          cur.addPoint(p, false)
        at = (at + 1) mod pattern.len
        left = pattern[at]
      left -= size - done
      if at mod 2 == 0:
        cur.addPoint(b, i + 1 < n and c.smooth.len > i + 1 and c.smooth[i + 1])
    if at mod 2 == 0 and cur.points.len > 0: result.add cur

proc strokeOutline*(p: PathData, pen: Pen, tolerance: float32 = 0.1): seq[Contour] =
  ## The area a pen covers, to be filled with `frNonZero`.
  result = @[]
  if not (pen.width > 0 and pen.width < Limit): return
  var contours = p.flatten(tolerance)
  if pen.dash.len > 0: contours = contours.dashed(pen)
  for c in contours: result.strokeContour(c, pen, pen.width / 2, tolerance)

func contains*(contours: openArray[Contour], q: PointF, rule = frNonZero): bool =
  var winding = 0
  for c in contours:
    for i in 0 ..< c.points.len:
      let a = c.points[i]
      let b = c.points[(i + 1) mod c.points.len]
      if (a.y <= q.y) != (b.y <= q.y):
        if a.x + (q.y - a.y) / (b.y - a.y) * (b.x - a.x) > q.x:
          winding += (if b.y > a.y: 1 else: -1)
  if rule == frEvenOdd: winding mod 2 != 0 else: winding != 0

proc contains*(p: PathData, q: PointF, rule = frNonZero): bool =
  ## Whether the point is inside the filled path, for the mouse.
  p.flatten().contains(q, rule)

# ----------------------------------------------------------------- rasterizing

const SubRows = 16

type
  Edge = object
    # float64: an end may be far away while the middle crosses the picture
    y0, y1: float               ## in sub-rows, y0 < y1
    x, slope: float             ## x at y0
    dir: int8

  Rasterizer* = object
    ## Buffers reused from one path to the next.
    pixels*: seq[uint8]         ## RGBA (not premultiplied), `w * h * 4` bytes
    x*, y*, w*, h*: int         ## the area of `pixels`, in device pixels
    edges: seq[Edge]
    active: seq[int32]
    crossings: seq[tuple[x: float32, dir: int8]]
    cover: seq[float32]         ## coverage of the pixels a span ends in
    runs: seq[float32]          ## change of the full coverage from here on
    table: seq[Color]           ## 256 colours of a gradient

proc fillTable(table: var seq[Color], stops: openArray[GradientStop]) =
  ## Colours are mixed premultiplied: a transparent stop does not tint its
  ## neighbours.
  table.setLen 256
  var sorted = @stops
  for s in sorted.mitems: s.offset = if s.offset > 0: min(s.offset, 1) else: 0
  sorted.sort(proc(a, b: GradientStop): int = cmp(a.offset, b.offset))   # stable
  var at = 0
  for i in 0 .. 255:
    let t = float32(i) / 255
    while at < sorted.len and sorted[at].offset <= t: inc at
    table[i] =
      if sorted.len == 0: Color()
      elif at == 0: sorted[0].color
      elif at == sorted.len: sorted[^1].color
      else:
        let (s0, s1) = (sorted[at - 1], sorted[at])
        let f = (t - s0.offset) / (s1.offset - s0.offset)
        let (w0, w1) = (float32(s0.color.a) * (1 - f), float32(s1.color.a) * f)
        let a = w0 + w1
        template blend(v0, v1: uint8): uint8 =
          if a <= 0: 0'u8 else: uint8((float32(v0) * w0 + float32(v1) * w1) / a + 0.5)
        Color(r: blend(s0.color.r, s1.color.r), g: blend(s0.color.g, s1.color.g),
              b: blend(s0.color.b, s1.color.b), a: uint8(a + 0.5))

proc setEdges(r: var Rasterizer, contours: openArray[Contour], m: Matrix2D) =
  r.edges.setLen 0
  for c in contours:
    let n = c.points.len
    if n < 2: continue
    let first = r.edges.len
    var a = m.apply(c.points[^1])
    for i in 0 ..< n:
      let b = m.apply(c.points[i])
      if not (abs(b.x) < Inf and abs(b.y) < Inf):          # false for NaN as well
        r.edges.setLen first           # without one edge the others fill the wrong side
        break
      let (ay, by) = (float(a.y) * SubRows - 0.5, float(b.y) * SubRows - 0.5)
      if ceil(ay) != ceil(by):         # else it lies between two sub-rows
        r.edges.add Edge(y0: min(ay, by), y1: max(ay, by), x: (if by < ay: b.x else: a.x),
                         slope: (float(b.x) - float(a.x)) / (by - ay),
                         dir: (if by > ay: 1'i8 else: -1'i8))
      a = b
  r.edges.sort(proc(a, b: Edge): int = cmp(a.y0, b.y0))

proc addSpan(r: var Rasterizer, x0, x1: float32) =
  ## One sub-row is inside from x0 to x1 (relative to the area).
  let a = clamp(x0, 0'f32, float32(r.w))
  let b = clamp(x1, 0'f32, float32(r.w))
  if b <= a: return
  let (ia, ib) = (int(a), int(b))
  if ia == ib: r.cover[ia] += b - a
  else:
    r.cover[ia] += float32(ia + 1) - a
    r.cover[ib] += b - float32(ib)
    r.runs[ia + 1] += 1
    r.runs[ib] -= 1

proc sampleRow(r: var Rasterizer, row: int, next: var int, rule: FillRule) =
  ## Coverage of one row of pixels, in sub-rows, into `cover` and `runs`.
  for s in 0 ..< SubRows:
    let sy = float((r.y + row) * SubRows + s)
    while next < r.edges.len and r.edges[next].y0 <= sy:
      r.active.add int32(next)
      inc next
    r.crossings.setLen 0
    var keep = 0
    for i in r.active:
      let e = addr r.edges[i]
      if e.y1 <= sy: continue
      r.active[keep] = i
      inc keep
      let c = (x: float32(e.x + (sy - e.y0) * e.slope - float(r.x)), dir: e.dir)
      var at = r.crossings.len
      r.crossings.add c
      while at > 0 and r.crossings[at - 1].x > c.x:      # few and nearly sorted
        r.crossings[at] = r.crossings[at - 1]
        dec at
      r.crossings[at] = c
    r.active.setLen keep
    var winding = 0
    for i in 0 ..< r.crossings.len - 1:
      winding += r.crossings[i].dir
      if (if rule == frEvenOdd: winding mod 2 != 0 else: winding != 0):
        r.addSpan(r.crossings[i].x, r.crossings[i + 1].x)

proc paintRow(r: var Rasterizer, row: int, brush: Brush, toBrush: Matrix2D): bool =
  ## Colours one row and clears the coverage; false when nothing is covered.
  result = false
  var full = 0'f32
  let sy = float32(r.y + row) + 0.5
  let along = brush.p2 - brush.p1
  let size = dot(along, along)
  for i in 0 ..< r.w:
    full += r.runs[i]
    let cov = min((r.cover[i] + full) / SubRows, 1)
    r.cover[i] = 0
    r.runs[i] = 0
    let o = (row * r.w + i) * 4
    if cov <= 0.001:
      r.pixels[o + 3] = 0
      continue
    result = true
    var col = brush.color
    if brush.kind != bkSolid:
      let p = toBrush.apply(pointF(float32(r.x + i) + 0.5, sy)) - brush.p1
      var t = if brush.kind == bkRadial:
                (if brush.radius > 0: p.len / brush.radius else: 1)
              elif size > 0: dot(p, along) / size
              else: 1
      t = if t > 0: min(t, 1) else: 0                    # also NaN
      col = r.table[int(t * 255 + 0.5)]
    r.pixels[o] = col.r
    r.pixels[o + 1] = col.g
    r.pixels[o + 2] = col.b
    r.pixels[o + 3] = uint8(float32(col.a) * cov + 0.5)
  r.cover[r.w] = 0
  r.runs[r.w] = 0

proc rasterize*(r: var Rasterizer, contours: openArray[Contour], toDevice: Matrix2D,
                rule: FillRule, brush: Brush, clip: RectF): bool =
  ## Draws the filled contours into `pixels`, only inside `clip` (device pixels).
  ## `toDevice` maps the contours and the brush to device pixels. False when
  ## nothing is visible.
  result = false
  r.w = 0
  r.h = 0
  r.setEdges(contours, toDevice)
  if r.edges.len == 0: return false
  var (x0, x1, y1) = (Inf, -Inf, -Inf)
  for e in r.edges:
    let xe = e.x + (e.y1 - e.y0) * e.slope
    x0 = min(x0, min(e.x, xe))
    x1 = max(x1, max(e.x, xe))
    y1 = max(y1, e.y1)
  let y0 = r.edges[0].y0
  # before the conversions: an int does not hold every far away place
  if not (x0 < clip.right and x1 > clip.x and y0 / SubRows < clip.bottom and
          (y1 + 1) / SubRows > clip.y): return false
  r.x = int(floor(max(x0, clip.x)))
  r.y = int(floor(max(y0 / SubRows, clip.y)))
  let right = int(ceil(min(x1, clip.right)))
  let bottom = int(ceil(min((y1 + 1) / SubRows, clip.bottom)))
  if right <= r.x or bottom <= r.y: return false
  r.w = right - r.x
  r.h = bottom - r.y
  r.pixels.setLen r.w * r.h * 4
  r.cover.setLen 0
  r.cover.setLen r.w + 1                                # zeroed
  r.runs.setLen 0
  r.runs.setLen r.w + 1
  r.active.setLen 0
  if brush.kind != bkSolid: r.table.fillTable(brush.stops)
  let toBrush = toDevice.inverse
  var next = 0
  for row in 0 ..< r.h:
    r.sampleRow(row, next, rule)
    if r.paintRow(row, brush, toBrush): result = true

proc warpAlpha*(r: var Rasterizer, alpha: ptr UncheckedArray[uint8], w, h, pitch, step: int,
                toDevice: Matrix2D, color: Color, clip: RectF): bool =
  ## Like `rasterize` for a picture in one colour, such as text: `alpha` has `h`
  ## rows of `w` values, `step` bytes apart, and `toDevice` maps its pixels to
  ## the target. Smooth when turned.
  result = false
  r.w = 0
  r.h = 0
  if not toDevice.apply(pointF(0, 0)).sane: return
  let area = intersect(toDevice.apply(rectF(-1, -1, float32(w + 2), float32(h + 2))), clip)
  if area.isEmpty: return
  let back = toDevice.inverse
  if back == Matrix2D(): return
  r.x = int(floor(area.x))
  r.y = int(floor(area.y))
  r.w = int(ceil(area.right)) - r.x
  r.h = int(ceil(area.bottom)) - r.y
  r.pixels.setLen r.w * r.h * 4

  template at(x, y: int): float32 =
    (if x < 0 or y < 0 or x >= w or y >= h: 0'f32 else: float32(alpha[y * pitch + x * step]))

  for row in 0 ..< r.h:
    # the centre of a pixel of the picture is at .5
    var p = back.apply(pointF(float32(r.x) + 0.5, float32(r.y + row) + 0.5))
    p = pointF(p.x - 0.5, p.y - 0.5)
    for i in 0 ..< r.w:
      let o = (row * r.w + i) * 4
      let (fx, fy) = (floor(p.x), floor(p.y))
      r.pixels[o + 3] = 0
      if fx >= -1 and fy >= -1 and fx < float32(w) and fy < float32(h):
        let (x, y) = (int(fx), int(fy))
        let (u, v) = (p.x - fx, p.y - fy)
        let a = (at(x, y) * (1 - u) + at(x + 1, y) * u) * (1 - v) +
                (at(x, y + 1) * (1 - u) + at(x + 1, y + 1) * u) * v
        if a >= 0.5:
          r.pixels[o] = color.r
          r.pixels[o + 1] = color.g
          r.pixels[o + 2] = color.b
          r.pixels[o + 3] = uint8(a + 0.5)
          result = true
      p.x += back.a
      p.y += back.b
