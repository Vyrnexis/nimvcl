## Drawing on an `Image` with a `Canvas`: a chart as a PNG file, an icon made in
## code, a page for the printer. Needs no window.

import sdl3 except Color
import ./[image, context, canvas]
from ../platform/events import ensureTtf

proc drawOn*(img: Image, draw: proc(c: Canvas), scale: float32 = 1) =
  ## Calls `draw` with a canvas on `img`; what the image shows already stays
  ## below. At `scale` 2 an image of 200 x 100 pixels is 100 x 50 logical pixels to
  ## the canvas, and everything is drawn twice as large. UI thread only. Raises
  ## `ImageError`.
  ##
  ## Every call starts without cached fonts, so draw everything in one.
  ensureTtf()
  let surf = img.surface
  let r = createSoftwareRenderer(surf)
  if r == nil: raise newException(ImageError, "drawOn: " & $getError())
  # blending over transparent pixels is only right for premultiplied ones
  surf.premultiply()
  var ctx: RenderContext = nil
  try:
    ctx = newRenderContext(r, scale)
    let c = beginFrame(ctx)
    try: draw(c)
    finally: c.endFrame()
  finally:
    discard flushRenderer(r)
    if ctx != nil: ctx.close()
    destroyRenderer(r)
    surf.unpremultiply()
    img.touch()
