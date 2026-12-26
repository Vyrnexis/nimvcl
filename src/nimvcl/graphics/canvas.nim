## `Canvas`: immediate-mode 2D drawing over a `RenderContext`.
##
## All coordinates are LOGICAL pixels (float32); the canvas multiplies by the
## context's scale. Create one per frame with `beginFrame` and finish with
## `endFrame`. Coordinates passed to drawing calls are relative to the current
## translate offset.
##
## Crispness rules: `fillRect`, `frameRect`, `drawImage` and the rounded
## shapes snap their edges to whole device pixels; text origins are snapped to
## device pixels. `line` and `fillPolygon`/ellipses are not snapped (the caller
## picks the coordinates), and are anti-aliased.
##
## `fillPath`, `strokePath` and every shape filled with a gradient are drawn
## pixel by pixel on the CPU (see `path`): fine for icons, charts and drawings,
## slower than the plain shapes for large areas that change all the time.
##
## `pushTransform` turns, scales or shears everything drawn until
## `popTransform`. Upright shapes keep their snapped edges.

import std/assertions
import std/[math, strutils]
import sdl3 except Color
import sdl3_ttf
import ./color, ./geometry, ./font, ./image, ./aa, ./path, ./context

type
  HAlign* = enum taLeft, taCenter, taRight
  VAlign* = enum vaTop, vaCenter, vaBottom

  Canvas* = ref object
    ## Per-frame drawing surface. Not thread safe.
    ctx: RenderContext
    ox, oy: float32                  # current translate (logical)
    offsets: seq[(float32, float32)]
    transforms: seq[tuple[m: Matrix2D, on: bool, offsets: int]]
    m: Matrix2D                      # the current transform; its tx, ty are `ox`, `oy`
    mOn: bool                        # `m` is more than a translation
    upright: bool                    # `m` only moves and scales evenly
    zoom: float32                    # how much larger `m` draws, on average
    clips: seq[RectF]                # absolute logical rects; [0] is the full target
    ended: bool
    savedClip: Rect                  # the renderer state found by beginFrame,
    savedClipOn: bool                # put back by endFrame (host mode)
    savedBlend: BlendMode
    clipOn: bool                     # the renderer's clip rect is `appliedClip`
    appliedClip: Rect

const Ellipsis = "\u2026"

func ctx*(c: Canvas): RenderContext = c.ctx
func scale*(c: Canvas): float32 = c.ctx.scale

proc applyClip(c: Canvas) =
  ## Makes the renderer's clip rect match the top of the clip stack (skipping
  ## the SDL call when it already does, the common case for nested controls).
  let s = c.ctx.scale
  let r = renderer(c.ctx)
  if c.clips.len <= 1:
    if c.clipOn:
      discard setRenderClipRect(r, nil)
      c.clipOn = false
  else:
    let cl = c.clips[^1]
    let x0 = round(cl.x * s)
    let y0 = round(cl.y * s)
    let x1 = round(cl.right * s)
    let y1 = round(cl.bottom * s)
    var rc = Rect(x: x0.cint, y: y0.cint, w: max(x1 - x0, 0).cint,
                  h: max(y1 - y0, 0).cint)
    if c.clipOn and rc.x == c.appliedClip.x and rc.y == c.appliedClip.y and
       rc.w == c.appliedClip.w and rc.h == c.appliedClip.h: return
    discard setRenderClipRect(r, addr rc)
    c.appliedClip = rc
    c.clipOn = true

proc beginFrame*(ctx: RenderContext): Canvas =
  ## Starts a frame: advances the cache clock, resets the clip and translate
  ## stacks and enables alpha blending. The renderer's clip rectangle and draw
  ## blend mode found here are restored by `endFrame` (the host app's state).
  ctx.beginFrameTick()
  var w, h: cint
  discard getCurrentRenderOutputSize(ctx.renderer, w, h)
  result = Canvas(ctx: ctx, m: identity(), upright: true, zoom: 1)
  result.savedClipOn = renderClipEnabled(ctx.renderer) and
                       getRenderClipRect(ctx.renderer, result.savedClip)
  if not getRenderDrawBlendMode(ctx.renderer, result.savedBlend):
    result.savedBlend = BLENDMODE_NONE
  result.clips.add rectF(0, 0, w.float32 / ctx.scale, h.float32 / ctx.scale)
  discard setRenderDrawBlendMode(ctx.renderer, BLENDMODE_BLEND)
  discard setRenderClipRect(ctx.renderer, nil)

proc endFrame*(c: Canvas) =
  ## Ends the frame: restores the renderer's clip rectangle and blend mode to
  ## what they were at `beginFrame` and sweeps idle cache entries (every few frames). Does not
  ## present; the caller owns `renderPresent` (or reads pixels back).
  if c.ended: return
  c.ended = true
  let r = renderer(c.ctx)
  if c.savedClipOn: discard setRenderClipRect(r, addr c.savedClip)
  else: discard setRenderClipRect(r, nil)
  discard setRenderDrawBlendMode(r, c.savedBlend)
  c.ctx.sweepIdle()

# ------------------------------------------------------------- state stacks

proc pushTranslate*(c: Canvas, dx, dy: float32) =
  ## Moves the origin by (dx, dy) until the matching `popTranslate`.
  c.offsets.add (c.ox, c.oy)
  c.ox += c.m.a * dx + c.m.c * dy
  c.oy += c.m.b * dx + c.m.d * dy

proc popTranslate*(c: Canvas) =
  doAssert c.offsets.len > 0, "popTranslate without pushTranslate"
  (c.ox, c.oy) = c.offsets.pop()

func currentTransform*(c: Canvas): Matrix2D =
  ## From local coordinates to those of the whole target (logical pixels).
  result = c.m
  result.tx = c.ox
  result.ty = c.oy

proc setTransform(c: Canvas, m: Matrix2D) =
  c.m = m
  c.m.tx = 0
  c.m.ty = 0
  (c.ox, c.oy) = (m.tx, m.ty)
  c.mOn = not m.isTranslation
  c.upright = m.b == 0 and m.c == 0 and m.a == m.d and m.a > 0
  c.zoom = sqrt(abs(m.determinant))

proc pushTransform*(c: Canvas, m: Matrix2D) =
  ## Everything until the matching `popTransform` is drawn through `m`, on top of
  ## what is in effect already. For example
  ## `c.pushTransform(rotation(-90, 20, 100))` turns around the point (20, 100).
  c.transforms.add (c.currentTransform, c.mOn, c.offsets.len)
  c.setTransform(c.currentTransform * m)

proc popTransform*(c: Canvas) =
  doAssert c.transforms.len > 0, "popTransform without pushTransform"
  let last = c.transforms.pop()
  doAssert c.offsets.len == last.offsets, "pushTranslate without popTranslate"
  c.setTransform(last.m)
  c.mOn = last.on

func absRect(c: Canvas, r: RectF): RectF {.inline.} =
  ## In the coordinates of the target; around it when it is turned.
  if c.mOn: c.currentTransform.apply(r) else: r.offset(c.ox, c.oy)

proc pushClip*(c: Canvas, rect: RectF) =
  ## Intersects the clip with `rect` (in current local coordinates). The clip is
  ## always upright: a turned rect clips to the rectangle around it.
  c.clips.add intersect(c.clips[^1], c.absRect(rect))
  c.applyClip()

proc popClip*(c: Canvas) =
  doAssert c.clips.len > 1, "popClip without pushClip"
  discard c.clips.pop()
  c.applyClip()

func clipDepth*(c: Canvas): int = c.clips.len - 1

func currentClip*(c: Canvas): RectF =
  ## Current clip in LOCAL coordinates (the target bounds when nothing is pushed).
  if c.mOn: c.currentTransform.inverse.apply(c.clips[c.clips.high])
  else: c.clips[c.clips.high].offset(-c.ox, -c.oy)

func isClippedOut*(c: Canvas, rect: RectF): bool =
  ## True when `rect` (local coordinates) cannot touch any visible pixel.
  not c.clips[c.clips.high].intersects(c.absRect(rect))

# ---------------------------------------------------------- device helpers

func dev(c: Canvas, v: float32): float32 {.inline.} = round(v * c.ctx.scale)

proc setColor(c: Canvas, col: Color) =
  discard setRenderDrawColor(renderer(c.ctx), col.r, col.g, col.b, col.a)

proc solidMode(c: Canvas, col: Color) {.inline.} =
  ## Opaque fills skip blending (a plain store instead of per-pixel blending,
  ## several times faster on the software renderer); `blendMode` restores it.
  if col.a == 255: discard setRenderDrawBlendMode(renderer(c.ctx), BLENDMODE_NONE)

proc blendMode(c: Canvas, col: Color) {.inline.} =
  if col.a == 255: discard setRenderDrawBlendMode(renderer(c.ctx), BLENDMODE_BLEND)

# Device-pixel rect with snapped edges.
func snapRect(c: Canvas, r: RectF): FRect =
  let s = c.ctx.scale
  let a = c.absRect(r)
  let x0 = round(a.x * s)
  let y0 = round(a.y * s)
  let x1 = round(a.right * s)
  let y1 = round(a.bottom * s)
  FRect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)

func unit(c: Canvas): float32 {.inline.} = c.ctx.scale * c.zoom
  ## Device pixels per local one.

func toDevice(c: Canvas): Matrix2D = scaling(c.ctx.scale) * c.currentTransform

func devPoint(c: Canvas, x, y: float32): FPoint {.inline.} =
  let s = c.ctx.scale
  if c.mOn:
    let p = c.currentTransform.apply(pointF(x, y))
    FPoint(x: p.x * s, y: p.y * s)
  else: FPoint(x: (x + c.ox) * s, y: (y + c.oy) * s)

proc flushGeo(c: Canvas) =
  if not c.ctx.geo.isEmpty:
    discard renderGeometry(renderer(c.ctx), nil, c.ctx.geo.verts, c.ctx.geo.idx)
  c.ctx.geo.clear()

# ------------------------------------------------------------------- paths

func deviceClip(c: Canvas): RectF =
  let s = c.ctx.scale
  let r = c.clips[c.clips.high]
  let (x, y) = (round(r.x * s), round(r.y * s))
  rectF(x, y, round(r.right * s) - x, round(r.bottom * s) - y)

proc drawRaster(c: Canvas) =
  let r = addr c.ctx.raster
  c.ctx.drawPixels(r.pixels, r.x, r.y, r.w, r.h)

proc fillContours(c: Canvas, contours: openArray[Contour], brush: Brush, rule: FillRule) =
  if c.ctx.raster.rasterize(contours, c.toDevice, rule, brush, c.deviceClip): c.drawRaster()

func tolerance(c: Canvas): float32 = 0.1'f32 / max(c.unit, 1e-3)
  ## A tenth of a device pixel, in local coordinates.

func invisible(b: Brush): bool = b.kind == bkSolid and b.color.a == 0

proc fillPath*(c: Canvas, path: PathData, brush: Brush, rule = frNonZero) =
  ## Fills any path, anti-aliased; open figures are closed. Not pixel snapped.
  if not brush.invisible: c.fillContours(path.flatten(c.tolerance), brush, rule)

proc fillPath*(c: Canvas, path: PathData, color: Color, rule = frNonZero) =
  c.fillPath(path, solidBrush(color), rule)

proc strokePath*(c: Canvas, path: PathData, brush: Brush, pen = pen()) =
  ## Draws the lines of a path, centred on them, with corners, ends and dashes as
  ## `pen` says. Where a see-through line crosses itself it is not darker.
  if not brush.invisible:
    c.fillContours(path.strokeOutline(pen, c.tolerance), brush, frNonZero)

proc strokePath*(c: Canvas, path: PathData, color: Color, pen = pen()) =
  c.strokePath(path, solidBrush(color), pen)

func snapped(c: Canvas, r: RectF): RectF =
  ## `r` with its edges on device pixels, as `fillRect` draws it.
  if not c.upright: return r
  let d = c.snapRect(r)
  let s = c.unit
  rectF((d.x / c.ctx.scale - c.ox) / c.zoom, (d.y / c.ctx.scale - c.oy) / c.zoom, d.w / s, d.h / s)

proc fillRect*(c: Canvas, rect: RectF, brush: Brush) =
  ## Fills a rect, for example with a gradient; the brush uses the same
  ## coordinates as `rect`.
  if rect.isEmpty: return
  var p = PathData()
  p.addRect(c.snapped(rect))
  c.fillPath(p, brush)

proc fillRoundRect*(c: Canvas, rect: RectF, radius: float32, brush: Brush) =
  if rect.isEmpty: return
  var p = PathData()
  p.addRoundRect(c.snapped(rect), radius)
  c.fillPath(p, brush)

proc fillEllipse*(c: Canvas, rect: RectF, brush: Brush) =
  if rect.isEmpty: return
  var p = PathData()
  p.addEllipse(c.snapped(rect))
  c.fillPath(p, brush)

proc strokeInside(c: Canvas, rect: RectF, width: float32, color: Color, ellipse: bool,
                  radius = 0'f32) =
  ## The outline of a turned shape, inside `rect`.
  if rect.isEmpty: return
  let w = min(width, min(rect.w, rect.h) / 2)
  let r = rect.inflate(-w / 2)
  var p = PathData()
  if ellipse: p.addEllipse(r) else: p.addRoundRect(r, max(radius - w / 2, 0))
  c.strokePath(p, color, pen(w))

# --------------------------------------------------------------- primitives

proc clear*(c: Canvas, color: Color) =
  ## Fills the whole render target; like SDL_RenderClear it ignores the clip.
  c.setColor color
  discard renderClear(renderer(c.ctx))

proc fillRect*(c: Canvas, rect: RectF, color: Color) =
  ## Fills a rect with edges snapped to device pixels (not anti-aliased).
  if not c.upright:
    c.fillRect(rect, solidBrush(color))
    return
  let r = c.snapRect(rect)
  if r.w <= 0 or r.h <= 0 or color.a == 0: return
  c.setColor color
  c.solidMode color
  discard renderFillRect(renderer(c.ctx), r)
  c.blendMode color

proc clearRect*(c: Canvas, rect: RectF, color: Color) =
  ## Overwrites `rect` (edges snapped to device pixels, honours the clip) with
  ## `color` as is, alpha included, without blending: the partial-repaint
  ## counterpart of `clear`, which ignores the clip.
  let r = c.snapRect(rect)
  if r.w <= 0 or r.h <= 0: return
  c.setColor color
  discard setRenderDrawBlendMode(renderer(c.ctx), BLENDMODE_NONE)
  discard renderFillRect(renderer(c.ctx), r)
  discard setRenderDrawBlendMode(renderer(c.ctx), BLENDMODE_BLEND)

proc frameRect*(c: Canvas, rect: RectF, color: Color, width: float32 = 1) =
  ## Rectangular border of `width` logical px drawn INSIDE `rect`. The border
  ## thickness is rounded to whole device pixels (at least 1), so 1 logical px
  ## is crisp at 1x, 1.5x and 2x.
  if not c.upright:
    c.strokeInside(rect, width, color, false)
    return
  let r = c.snapRect(rect)
  if r.w <= 0 or r.h <= 0 or color.a == 0: return
  let bw = min(max(round(width * c.unit), 1'f32), min(r.w, r.h) / 2)
  c.setColor color
  c.solidMode color
  defer: c.blendMode color
  let rr = renderer(c.ctx)
  if r.h <= 2 * bw or r.w <= 2 * bw:
    discard renderFillRect(rr, r)
    return
  discard renderFillRect(rr, FRect(x: r.x, y: r.y, w: r.w, h: bw))                       # top
  discard renderFillRect(rr, FRect(x: r.x, y: r.y + r.h - bw, w: r.w, h: bw))            # bottom
  discard renderFillRect(rr, FRect(x: r.x, y: r.y + bw, w: bw, h: r.h - 2 * bw))         # left
  discard renderFillRect(rr, FRect(x: r.x + r.w - bw, y: r.y + bw, w: bw, h: r.h - 2 * bw)) # right

func wholePx(v: float32): bool {.inline.} = abs(v - round(v)) < 1e-3

proc fillRoundRect*(c: Canvas, rect: RectF, radius: float32, color: Color) =
  ## Anti-aliased filled rounded rect; edges snapped to device pixels.
  ## With a whole-pixel radius of 3 device px or more the interior is plain rects and only the four
  ## corner discs go through the geometry renderer (much cheaper on the
  ## software renderer); other radii use one full anti-aliased shape.
  if color.a == 0: return
  if not c.upright:
    c.fillRoundRect(rect, radius, solidBrush(color))
    return
  let r = c.snapRect(rect)
  if r.w <= 0 or r.h <= 0: return
  let rad = clamp(radius * c.unit, 0'f32, min(r.w, r.h) / 2)
  if rad >= 3 and wholePx(rad):
    let rr = round(rad)
    c.setColor color
    c.solidMode color
    # The geometry renderer samples pixel (px, py) at (px + 1, py + 1), so a
    # single-shape fill covers cols x .. x+w-2 and rows y .. y+h-2 fully, with a
    # half-covered feather pixel around. The corner geometry owns everything up
    # to half a pixel short of the corner centres; the rects take the rest.
    let rd = renderer(c.ctx)
    discard renderFillRect(rd, FRect(x: r.x, y: r.y + rr - 1, w: r.w - 1, h: r.h - 2 * rr + 1))
    discard renderFillRect(rd, FRect(x: r.x + rr - 1, y: r.y, w: r.w - 2 * rr + 1, h: rr - 1))
    discard renderFillRect(rd, FRect(x: r.x + rr - 1, y: r.y + r.h - rr, w: r.w - 2 * rr + 1, h: rr - 1))
    c.blendMode color
    c.ctx.geo.addFillRoundCorners(r.x, r.y, r.w, r.h, rr, color)
  else:
    c.ctx.geo.addFillRoundRect(r.x, r.y, r.w, r.h, radius * c.unit, color)
  c.flushGeo()

proc strokeRoundRect*(c: Canvas, rect: RectF, radius: float32, color: Color,
                      width: float32 = 1) =
  ## Anti-aliased rounded border of `width` logical px, drawn inside `rect`.
  ## The thickness is rounded to whole device pixels (at least 1), like `frameRect`.
  if color.a == 0: return
  if not c.upright:
    c.strokeInside(rect, width, color, false, radius)
    return
  let r = c.snapRect(rect)
  if r.w <= 0 or r.h <= 0: return
  c.ctx.geo.addStrokeRoundRect(r.x, r.y, r.w, r.h, radius * c.unit,
                               max(width * c.unit, 1'f32), color)
  c.flushGeo()

proc fillEllipse*(c: Canvas, rect: RectF, color: Color) =
  ## Anti-aliased ellipse inscribed in `rect`.
  if color.a == 0: return
  if not c.upright:
    c.fillEllipse(rect, solidBrush(color))
    return
  let r = c.snapRect(rect)
  c.ctx.geo.addFillEllipse(r.x, r.y, r.w, r.h, color)
  c.flushGeo()

proc strokeEllipse*(c: Canvas, rect: RectF, color: Color, width: float32 = 1) =
  ## Anti-aliased ellipse outline of `width` logical px, drawn inside `rect`
  ## (thickness rounded to whole device pixels, at least 1).
  if color.a == 0: return
  if not c.upright:
    c.strokeInside(rect, width, color, true)
    return
  let r = c.snapRect(rect)
  c.ctx.geo.addStrokeEllipse(r.x, r.y, r.w, r.h, max(width * c.unit, 1'f32), color)
  c.flushGeo()

proc line*(c: Canvas, x1, y1, x2, y2: float32, color: Color, width: float32 = 1) =
  ## Anti-aliased line, centred on the segment, butt caps. Not pixel snapped:
  ## an axis-aligned 1 px line is crisp only if it sits on a pixel centre
  ## (e.g. y = n + 0.5 at 1x).
  if color.a == 0: return
  let a = c.devPoint(x1, y1)
  let b = c.devPoint(x2, y2)
  c.ctx.geo.addLine(a.x, a.y, b.x, b.y, width * c.unit, color)
  c.flushGeo()

proc fillPolygon*(c: Canvas, points: openArray[PointF], color: Color) =
  ## Anti-aliased filled polygon. CONVEX polygons only (any winding): concave
  ## shapes would be filled incorrectly; use `fillPath` for those. Points are not
  ## snapped.
  if color.a == 0 or points.len < 3: return
  var pts = newSeqOfCap[FPoint](points.len)
  for p in points: pts.add c.devPoint(p.x, p.y)
  c.ctx.geo.addFillPolygon(pts, color)
  c.flushGeo()

proc drawTexture*(c: Canvas, tex: Texture, src: FRect, dst: RectF) =
  ## Draws a part of a texture of the canvas's renderer into `dst` (for
  ## `drawImage` and other sources of pixels).
  var sr = src
  if c.upright:
    var d = c.snapRect(dst)
    if d.w > 0 and d.h > 0:
      discard renderTexture(renderer(c.ctx), tex, addr sr, addr d)
  else:
    var origin = c.devPoint(dst.x, dst.y)
    var right = c.devPoint(dst.right, dst.y)
    var down = c.devPoint(dst.x, dst.bottom)
    discard renderTextureAffine(renderer(c.ctx), tex, addr sr, addr origin, addr right, addr down)

proc drawImage*(c: Canvas, img: Image, dst: RectF, src: RectF = RectF(),
                alpha: uint8 = 255) =
  ## Draws `img` stretched into `dst` (logical). `src` is in IMAGE pixels; an
  ## empty `src` (the default) means the whole image. `alpha` modulates opacity.
  if img == nil or alpha == 0 or dst.isEmpty: return
  let tex = c.ctx.textureFor(img)
  discard setTextureAlphaMod(tex, alpha)
  c.drawTexture(tex, if src.isEmpty: FRect(x: 0, y: 0, w: img.width.float32, h: img.height.float32)
                     else: FRect(x: src.x, y: src.y, w: src.w, h: src.h), dst)

# -------------------------------------------------------------------- text

proc measureText*(c: Canvas, text: string, font: FontSpec,
                  maxWidth: float32 = 0): SizeF =
  ## Size in logical px. `maxWidth` > 0 wraps at that width.
  let wrap = if maxWidth > 0: max(int(floor(maxWidth * c.ctx.scale)), 1) else: 0
  let (w, h) = c.ctx.measureDevice(text, font, wrap)
  sizeF(w / c.ctx.scale, h / c.ctx.scale)

proc fontMetrics*(c: Canvas, font: FontSpec): FontMetrics =
  ## Ascent, descent and line height in logical px.
  c.ctx.fontMetrics(font)

iterator decorations(c: Canvas, t: ptr Text, font: FontSpec): FRect =
  ## Underline and strike-out, drawn here because SDL_ttf's renderer engine clips
  ## the underline and renders the strike as a light gap. One rect per laid-out
  ## line (works for wrapped and multi-line text), in device px from the text's
  ## corner.
  let s = c.ctx.scale
  let px = (if font.size <= 0: DefaultFontSize else: font.size) * s
  let fm = c.ctx.fontMetrics(font)
  let thick = max(round(px / 14), 1'f32)
  let gap = max(round(px * 0.09), 1'f32)           # baseline to underline top
  for i in 0 ..< t.num_lines:
    var sub: SubString
    if not getTextSubStringForLine(t, i.cint, sub): continue
    let baseline = sub.rect.y.float32 + fm.ascent * s
    let x = sub.rect.x.float32
    let w = sub.rect.w.float32
    if fsUnderline in font.style:
      yield FRect(x: x, y: round(baseline) + gap, w: w, h: thick)
    if fsStrikeOut in font.style:      # around the middle of the x-height
      yield FRect(x: x, y: round(baseline - 0.3 * fm.ascent * s - thick / 2), w: w, h: thick)

proc drawTextDev(c: Canvas, text: string, font: FontSpec, dx, dy: float32,
                 color: Color, wrapPx = 0, align = horizontalAlignLeft) =
  if text.len == 0 or color.a == 0: return
  let t = c.ctx.getText(text, font, wrapPx, align)
  discard setTextColor(t, color.r, color.g, color.b, color.a)
  discard drawRendererText(t, dx, dy)
  if font.style * {fsUnderline, fsStrikeOut} != {}:
    c.setColor color
    for r in c.decorations(t, font):
      discard renderFillRect(renderer(c.ctx), FRect(x: dx + r.x, y: dy + r.y, w: r.w, h: r.h))

func zoomed(c: Canvas, font: FontSpec): FontSpec =
  ## The font as large as the transform shows it, so turned text stays sharp.
  result = font
  result.size = (if font.size <= 0: DefaultFontSize else: font.size) * c.zoom

proc drawTextTurned(c: Canvas, text: string, big: FontSpec, x, y: float32, color: Color,
                    wrapPx = 0, align = horizontalAlignLeft) =
  ## Text in the `zoomed` font `big`, through the transform.
  if text.len == 0 or color.a == 0 or c.zoom < 1e-3: return
  let surf = c.ctx.textSurface(text, big, sdl3.Color(r: color.r, g: color.g, b: color.b, a: color.a),
                               wrapPx, align)
  if surf == nil: return
  defer: destroySurface(surf)
  var m = c.toDevice * translation(x, y) * scaling(1 / c.unit)
  if c.upright:                        # one to one: on whole pixels it is as sharp as ever
    m.tx = round(m.tx)
    m.ty = round(m.ty)
  const AlphaByte = when cpuEndian == littleEndian: 3 else: 0
  if c.ctx.raster.warpAlpha(cast[ptr UncheckedArray[uint8]](addr surf.pixels[AlphaByte]),
      surf.w.int, surf.h.int, surf.pitch.int, 4, m, color, c.deviceClip):
    c.drawRaster()
  if big.style * {fsUnderline, fsStrikeOut} == {}: return
  let t = c.ctx.getText(text, big, wrapPx, align)
  for r in c.decorations(t, big):
    c.fillRect(rectF(x + r.x / c.unit, y + r.y / c.unit, r.w / c.unit, r.h / c.unit), color)

proc drawText*(c: Canvas, text: string, font: FontSpec, x, y: float32, color: Color) =
  ## Draws `text` with its top-left at (x, y). Embedded newlines break lines.
  if c.mOn:
    c.drawTextTurned(text, c.zoomed(font), x, y, color)
    return
  c.drawTextDev(text, font, c.dev(x + c.ox), c.dev(y + c.oy), color)

func firstLine(s: string): string =
  let i = s.find('\n')
  if i < 0: s else: s[0 ..< i]

proc fitLine(c: Canvas, text: string, font: FontSpec, maxPx: float32,
             ellipsis: bool): tuple[str: string, w, h: float32] =
  ## The line to draw in `maxPx` device px and its size: `text` itself when it
  ## fits (or `ellipsis` is off), else shortened with an ellipsis (empty when
  ## not even that fits).
  let full = c.ctx.measureDevice(text, font)
  if not ellipsis or full.w <= maxPx: return (text, full.w, full.h)
  let ew = c.ctx.measureDevice(Ellipsis, font).w
  if ew > maxPx: return ("", 0'f32, 0'f32)
  var n = c.ctx.fitPrefix(text, font, maxPx - ew)
  n = min(n, text.len)
  while n > 0 and text[n - 1] in {' ', '\t'}: dec n
  let cut = text[0 ..< n] & Ellipsis
  let size = c.ctx.measureDevice(cut, font)
  (cut, size.w, size.h)

proc textRect*(c: Canvas, text: string, font: FontSpec, rect: RectF, color: Color,
               hAlign = taLeft, vAlign = vaTop, wrap = false, ellipsis = true) =
  ## Draws text aligned inside `rect` and clipped to it.
  ## Single line (`wrap = false`): only the first line of `text` is shown, and
  ## when it does not fit it is cut with "…" (if `ellipsis`).
  ## `wrap = true`: a paragraph wrapped at the rect width (hAlign applies to
  ## each line), vertically aligned as a block, clipped to the rect.
  if rect.isEmpty or text.len == 0 or color.a == 0: return
  if c.mOn and c.zoom < 1e-3: return          # nothing to see, and no font is that small
  let u = c.unit
  let big = if c.mOn: c.zoomed(font) else: font
  # the rect in device px: where it is on the target, or from its own corner when
  # the text goes through a transform
  let r = if c.mOn: FRect(x: 0, y: 0, w: rect.w * u, h: rect.h * u) else: c.snapRect(rect)
  var str = text
  var wrapPx = 0
  var tw, th: float32
  let al = case hAlign           # wrapped text aligns its lines inside the text object
           of taLeft: horizontalAlignLeft
           of taCenter: horizontalAlignCenter
           of taRight: horizontalAlignRight
  if wrap:
    wrapPx = int(r.w)
    (tw, th) = c.ctx.measureDevice(str, big, wrapPx, al)
  else:
    (str, tw, th) = c.fitLine(firstLine(text), big, r.w, ellipsis)
    if str.len == 0: return
  var x = r.x
  case hAlign
  of taLeft: discard
  of taCenter: x = r.x + (r.w - tw) / 2
  of taRight: x = r.x + r.w - tw
  var y = r.y
  case vAlign
  of vaTop: discard
  of vaCenter: y = r.y + (r.h - th) / 2
  of vaBottom: y = r.y + r.h - th
  let needClip = wrap or tw > r.w or th > r.h
  if needClip:
    c.pushClip(rect)
  if c.mOn:
    c.drawTextTurned(str, big, rect.x + (if wrap: 0'f32 else: x / u), rect.y + y / u, color, wrapPx, al)
  elif wrap:
    # the paragraph box is r.w wide, so alignment happens inside the text object
    c.drawTextDev(str, font, r.x, round(y), color, wrapPx, al)
  else:
    c.drawTextDev(str, font, round(x), round(y), color)
  if needClip: c.popClip()
