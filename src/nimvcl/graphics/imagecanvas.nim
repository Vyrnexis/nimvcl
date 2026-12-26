## Drawing on an `Image` with a `Canvas`: a chart as a PNG file, an icon made in
## code, a page for the printer. Needs no window.

import sdl3 except Color
import ./[color, image, context, canvas]
from ../platform/events import ensureTtf

type
  CanvasGuard = object
    ## Owns the renderer and its context, so that nothing leaks when an error
    ## skips `close`, and gives the image its plain colours back.
    r: Renderer
    ctx: RenderContext
    premultiplied: Image          ## the image, while its pixels are

  ImageCanvas* = ref object
    ## Draws on one image several times, keeping its fonts: `begin`, draw with
    ## `canvas`, `finish`, and `close` at the end. `drawOn` does it all for one
    ## picture.
    image*: Image
    canvas*: Canvas               ## nil outside `begin` and `finish`
    guard: CanvasGuard

proc `=destroy`(g: CanvasGuard) =
  if g.r != nil:
    if g.premultiplied != nil:
      discard flushRenderer(g.r)
      g.premultiplied.surface.unpremultiply()
      g.premultiplied.touch()
    if g.ctx != nil: g.ctx.close()
    destroyRenderer(g.r)
  `=destroy`(g.ctx)
  `=destroy`(g.premultiplied)
proc `=copy`(a: var CanvasGuard, b: CanvasGuard) {.error.}

proc newImageCanvas*(img: Image, scale: float32 = 1): ImageCanvas =
  ## At `scale` 2 an image of 200 x 100 pixels is 100 x 50 logical pixels to the
  ## canvas. UI thread only. Raises `ImageError`, and `IOError` without fonts.
  ensureTtf()
  let r = createSoftwareRenderer(img.surface)
  if r == nil: raise newException(ImageError, "newImageCanvas: " & $getError())
  result = ImageCanvas(image: img, guard: CanvasGuard(r: r))
  result.guard.ctx = newRenderContext(r, scale)

proc finish*(c: ImageCanvas) =
  ## The picture is complete; `begin` may follow.
  if c.canvas == nil: return
  c.canvas.endFrame()
  c.canvas = nil
  discard flushRenderer(c.guard.r)
  if c.guard.premultiplied != nil: c.image.surface.unpremultiply()
  c.guard.premultiplied = nil
  c.image.touch()

proc begin*(c: ImageCanvas, fill = clTransparent) =
  ## Starts drawing. `fill` replaces what the image shows; without it that stays
  ## below.
  c.finish()
  c.canvas = beginFrame(c.guard.ctx)          # raises when closed
  var fill = fill
  if fill.a < 255:
    # blending over transparent pixels is only right for premultiplied ones
    c.image.surface.premultiply()
    c.guard.premultiplied = c.image
    for v in [addr fill.r, addr fill.g, addr fill.b]:
      v[] = uint8((v[].int * fill.a.int + 127) div 255)
  if fill.a > 0: c.canvas.clearRect(c.canvas.currentClip, fill)

proc close*(c: ImageCanvas) =
  ## Frees the fonts and the renderer; the image stays. Idempotent.
  c.finish()
  if c.guard.r == nil: return
  c.guard.ctx.close()
  destroyRenderer(c.guard.r)
  c.guard.r = nil

proc drawOn*(img: Image, draw: proc(c: Canvas), scale: float32 = 1) =
  ## Calls `draw` with a canvas on `img`; what the image shows already stays
  ## below. See `newImageCanvas` for `scale` and the errors. Every call starts
  ## without cached fonts, so draw everything in one.
  let c = newImageCanvas(img, scale)
  try:
    c.begin()
    draw(c.canvas)
  finally: c.close()
