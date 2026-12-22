## CPU-side RGBA8 pixel surface with coalesced dirty-rect tracking and partial
## SDL3 streaming texture uploads.
##
## `RasterSurface` owns a tightly packed RGBA8 pixel buffer (`width * height * 4`
## bytes) and a lazily-created `TEXTUREACCESS_STREAMING` SDL3 texture. Pixel
## mutations record dirty sub-rectangles (coalescing overlapping/adjacent rects
## and collapsing to full bounds past `MaxDirtyRects`), so `syncTexture` uploads
## only the changed regions via `updateTexture`.

import std/[math, importutils]
import sdl3 except Color
import ./color, ./geometry, ./context, ./canvas

export sdl3.Rect, sdl3.Renderer

const
  MaxDirtyRects* = 32
    ## Maximum disjoint dirty rects kept before collapsing to full surface bounds.
  RasterPixelFormat = when cpuEndian == bigEndian: PIXELFORMAT_RGBA8888
                      else: PIXELFORMAT_RGBA32

type
  RasterTex = object
    handle: Texture
    renderer: Renderer

  RasterSurfaceObj = object
    width*, height*: int
    pixels*: seq[uint8]           ## Tightly packed RGBA8 (R, G, B, A per pixel)
    dirtyRects: seq[Rect]
    revision*: uint64             ## Monotonically incremented on each mutation
    uploadedRevision*: uint64     ## Revision last synced to the SDL texture
    lastUploadCount*: int         ## Number of `updateTexture` calls in last sync
    totalUploadCount*: uint64     ## Cumulative `updateTexture` calls
    gpu: RasterTex

  RasterSurface* = ref RasterSurfaceObj
    ## Mutable RGBA8 pixel buffer with dirty-rect tracking and lazy SDL3 texture.

const RasterOwner = "nimvcl.raster.owner"

proc forgetTexture(userdata, value: pointer) {.cdecl, raises: [].} =
  # SDL also destroys textures when their renderer is closed. The slot is
  # embedded in a non-copyable ref object and only touched on the UI thread.
  let slot = cast[ptr RasterTex](value)
  slot.handle = nil
  slot.renderer = nil

proc destroyCached(tex: Texture) =
  if tex == nil: return
  assert isMainThread(), "release raster textures on the SDL main thread"
  # Detach the slot before releasing our reference, even when another
  # consumer holds an SDL texture reference past this surface's lifetime.
  discard clearProperty(getTextureProperties(tex), RasterOwner)
  destroyTexture(tex)

proc `=destroy`(t: RasterTex) =
  destroyCached(t.handle)

proc `=copy`(a: var RasterTex, b: RasterTex) {.error.}
proc `=copy`(a: var RasterSurfaceObj, b: RasterSurfaceObj) {.error.}

# ------------------------------------------------------------------ helpers

func pixelRect*(x, y, w, h: int): Rect {.inline.} =
  ## Convenience constructor for an integer pixel `Rect`.
  Rect(x: x.cint, y: y.cint, w: w.cint, h: h.cint)

func pitch*(s: RasterSurface): int {.inline.} =
  ## Row stride in bytes (`width * 4`).
  if s == nil: 0 else: s.width * 4

func fullBounds(s: RasterSurface): Rect {.inline.} =
  Rect(x: 0, y: 0, w: s.width.cint, h: s.height.cint)

func clipToSurface(s: RasterSurface, r: Rect): Rect =
  if s == nil or s.width <= 0 or s.height <= 0 or r.w <= 0 or r.h <= 0:
    return Rect(x: 0, y: 0, w: 0, h: 0)
  let x0 = max(r.x.int, 0)
  let y0 = max(r.y.int, 0)
  let x1 = min(r.x.int + r.w.int, s.width)
  let y1 = min(r.y.int + r.h.int, s.height)
  if x1 <= x0 or y1 <= y0:
    return Rect(x: 0, y: 0, w: 0, h: 0)
  Rect(x: x0.cint, y: y0.cint, w: (x1 - x0).cint, h: (y1 - y0).cint)

func rectFromFloat(r: RectF): Rect =
  if r.isEmpty:
    return Rect(x: 0, y: 0, w: 0, h: 0)
  let x0 = int(floor(r.x))
  let y0 = int(floor(r.y))
  let x1 = int(ceil(r.right))
  let y1 = int(ceil(r.bottom))
  Rect(x: x0.cint, y: y0.cint, w: max(x1 - x0, 0).cint, h: max(y1 - y0, 0).cint)

func touches(a, b: Rect): bool {.inline.} =
  ## True when `a` and `b` overlap or share an edge/corner.
  let ax1 = a.x.int + a.w.int
  let ay1 = a.y.int + a.h.int
  let bx1 = b.x.int + b.w.int
  let by1 = b.y.int + b.h.int
  a.x.int <= bx1 and b.x.int <= ax1 and a.y.int <= by1 and b.y.int <= ay1

func unionRect(a, b: Rect): Rect {.inline.} =
  let x0 = min(a.x.int, b.x.int)
  let y0 = min(a.y.int, b.y.int)
  let x1 = max(a.x.int + a.w.int, b.x.int + b.w.int)
  let y1 = max(a.y.int + a.h.int, b.y.int + b.h.int)
  Rect(x: x0.cint, y: y0.cint, w: (x1 - x0).cint, h: (y1 - y0).cint)

proc fillPixelsRect(s: RasterSurface, r: Rect, c: Color) =
  let w = r.w.int
  let h = r.h.int
  let rowBytes = w * 4
  let firstOff = (r.y.int * s.width + r.x.int) * 4
  if c == clTransparent:
    if w == s.width:
      zeroMem(addr s.pixels[firstOff], rowBytes * h)
    else:
      for row in 0 ..< h:
        zeroMem(addr s.pixels[((r.y.int + row) * s.width + r.x.int) * 4], rowBytes)
  else:
    for col in 0 ..< w:
      let o = firstOff + col * 4
      s.pixels[o] = c.r
      s.pixels[o + 1] = c.g
      s.pixels[o + 2] = c.b
      s.pixels[o + 3] = c.a
    for row in 1 ..< h:
      let dstOff = ((r.y.int + row) * s.width + r.x.int) * 4
      copyMem(addr s.pixels[dstOff], addr s.pixels[firstOff], rowBytes)

# --------------------------------------------------------------- lifecycle

proc newRasterSurface*(w, h: int, fill: Color = clTransparent): RasterSurface =
  ## Creates an RGBA8 `RasterSurface` of `w x h` pixels (clamped to >= 0).
  ## No SDL texture is allocated until `syncTexture` or `draw` is called.
  let width = max(w, 0)
  let height = max(h, 0)
  result = RasterSurface(
    width: width,
    height: height,
    pixels: newSeq[uint8](width * height * 4),
  )
  if width > 0 and height > 0 and fill != clTransparent:
    result.fillPixelsRect(result.fullBounds, fill)

proc releaseTexture*(s: RasterSurface) =
  ## Destroys the cached SDL texture (if any) without clearing CPU pixels.
  ## Call on the SDL main thread, preferably before renderer teardown.
  ## Closing the renderer first also invalidates the cached texture.
  if s != nil: destroyCached(s.gpu.handle)

func texture*(s: RasterSurface): Texture {.inline.} =
  ## The cached SDL streaming texture, or `nil` before first sync / after release.
  if s == nil: nil else: s.gpu.handle

# ------------------------------------------------------------- dirty rects

proc markDirty*(s: RasterSurface, r: Rect) =
  ## Marks `r` (clipped to surface bounds) as dirty, coalescing overlapping or
  ## adjacent rects and collapsing to full bounds past `MaxDirtyRects`.
  ## Increments `revision` whenever the clipped rect is non-empty.
  let clipped = s.clipToSurface(r)
  if clipped.w <= 0 or clipped.h <= 0: return
  inc s.revision
  let full = s.fullBounds
  if s.dirtyRects.len == 1 and s.dirtyRects[0] == full:
    return
  if clipped == full:
    s.dirtyRects.setLen(1)
    s.dirtyRects[0] = full
    return
  var cur = clipped
  var i = 0
  while i < s.dirtyRects.len:
    if touches(s.dirtyRects[i], cur):
      cur = unionRect(s.dirtyRects[i], cur)
      s.dirtyRects.delete(i)
      i = 0
    else:
      inc i
  s.dirtyRects.add cur
  if s.dirtyRects.len > MaxDirtyRects:
    s.dirtyRects.setLen(1)
    s.dirtyRects[0] = full

proc markDirty*(s: RasterSurface, x, y, w, h: int) {.inline.} =
  s.markDirty(pixelRect(x, y, w, h))

proc markDirty*(s: RasterSurface, r: RectF) {.inline.} =
  s.markDirty(rectFromFloat(r))

func hasDirtyRegions*(s: RasterSurface): bool {.inline.} =
  s != nil and s.dirtyRects.len > 0

func dirtyRegions*(s: RasterSurface): seq[Rect] =
  if s == nil: @[] else: s.dirtyRects

proc clearDirty*(s: RasterSurface) {.inline.} =
  if s != nil:
    s.dirtyRects.setLen(0)

# ----------------------------------------------------------- pixel helpers

proc clear*(s: RasterSurface, c: Color) =
  ## Fills the entire surface with `c`, marks full bounds dirty, and bumps `revision`.
  if s == nil or s.width <= 0 or s.height <= 0: return
  let full = s.fullBounds
  s.fillPixelsRect(full, c)
  s.dirtyRects.setLen(1)
  s.dirtyRects[0] = full
  inc s.revision

proc setPixel*(s: RasterSurface, x, y: int, c: Color) =
  ## Sets pixel `(x, y)` to `c`. Out-of-bounds coordinates are ignored safely.
  if s == nil or x < 0 or y < 0 or x >= s.width or y >= s.height: return
  let o = (y * s.width + x) * 4
  s.pixels[o] = c.r
  s.pixels[o + 1] = c.g
  s.pixels[o + 2] = c.b
  s.pixels[o + 3] = c.a
  s.markDirty(Rect(x: x.cint, y: y.cint, w: 1, h: 1))

func getPixel*(s: RasterSurface, x, y: int): Color =
  ## Reads pixel `(x, y)`, returning `clTransparent` if out of bounds.
  if s == nil or x < 0 or y < 0 or x >= s.width or y >= s.height:
    return clTransparent
  let o = (y * s.width + x) * 4
  Color(r: s.pixels[o], g: s.pixels[o + 1], b: s.pixels[o + 2], a: s.pixels[o + 3])

proc fillRect*(s: RasterSurface, r: Rect, c: Color) =
  ## Fills `r` (clipped to surface bounds) with `c` and marks the clipped region dirty.
  let clipped = s.clipToSurface(r)
  if clipped.w <= 0 or clipped.h <= 0: return
  s.fillPixelsRect(clipped, c)
  s.markDirty(clipped)

proc fillRect*(s: RasterSurface, x, y, w, h: int, c: Color) {.inline.} =
  s.fillRect(pixelRect(x, y, w, h), c)

proc fillRect*(s: RasterSurface, r: RectF, c: Color) {.inline.} =
  s.fillRect(rectFromFloat(r), c)

proc blitRgba*(s: RasterSurface, dstX, dstY, srcW, srcH: int,
               pixels: openArray[uint8]) =
  ## Copies tightly packed RGBA8 pixels (`srcW * srcH * 4` bytes) into `s` at
  ## `(dstX, dstY)`, clipping safely to surface bounds and marking the written
  ## region dirty.
  if s == nil or s.width <= 0 or s.height <= 0 or srcW <= 0 or srcH <= 0: return
  if pixels.len < srcW * srcH * 4: return
  let x0 = max(dstX, 0)
  let y0 = max(dstY, 0)
  let x1 = min(dstX + srcW, s.width)
  let y1 = min(dstY + srcH, s.height)
  if x1 <= x0 or y1 <= y0: return
  let copyW = x1 - x0
  let copyH = y1 - y0
  let srcOffX = x0 - dstX
  let srcOffY = y0 - dstY
  let rowBytes = copyW * 4
  for row in 0 ..< copyH:
    let dstIdx = ((y0 + row) * s.width + x0) * 4
    let srcIdx = ((srcOffY + row) * srcW + srcOffX) * 4
    copyMem(addr s.pixels[dstIdx], unsafeAddr pixels[srcIdx], rowBytes)
  s.markDirty(Rect(x: x0.cint, y: y0.cint, w: copyW.cint, h: copyH.cint))

# --------------------------------------------------------- SDL3 sync & draw

proc syncTexture*(s: RasterSurface, renderer: Renderer): bool =
  ## Ensures the streaming SDL3 texture exists for `renderer` and uploads only
  ## pending dirty rectangles via `updateTexture`. Returns `false` if the
  ## surface is empty/nil or an SDL call fails.
  if s == nil or renderer == nil or s.width <= 0 or s.height <= 0:
    return false
  s.lastUploadCount = 0
  let pitch = cint(s.width * 4)

  assert isMainThread(), "sync raster textures on the SDL main thread"
  if s.gpu.handle != nil and s.gpu.renderer != renderer:
    s.releaseTexture()

  if s.gpu.handle == nil:
    let tex = createTexture(renderer, RasterPixelFormat, TEXTUREACCESS_STREAMING,
                            s.width.cint, s.height.cint)
    if tex == nil:
      return false
    discard setTextureBlendMode(tex, BLENDMODE_BLEND)
    discard setTextureScaleMode(tex, SCALEMODE_NEAREST)
    if not updateTexture(tex, nil, unsafeAddr s.pixels[0], pitch):
      destroyTexture(tex)
      return false
    if not setPointerPropertyWithCleanup(getTextureProperties(tex), RasterOwner,
        addr s.gpu, forgetTexture, nil):
      destroyTexture(tex)
      return false
    s.gpu.handle = tex
    s.gpu.renderer = renderer
    s.dirtyRects.setLen(0)
    s.uploadedRevision = s.revision
    s.lastUploadCount = 1
    inc s.totalUploadCount
    return true

  if s.dirtyRects.len == 0:
    return true

  let full = s.fullBounds
  if s.dirtyRects.len == 1 and s.dirtyRects[0] == full:
    if not updateTexture(s.gpu.handle, nil, unsafeAddr s.pixels[0], pitch):
      return false
    s.lastUploadCount = 1
    inc s.totalUploadCount
  else:
    for i in 0 ..< s.dirtyRects.len:
      var r = s.dirtyRects[i]
      let offset = (r.y.int * s.width + r.x.int) * 4
      if not updateTexture(s.gpu.handle, addr r, unsafeAddr s.pixels[offset], pitch):
        return false
      inc s.lastUploadCount
      inc s.totalUploadCount

  s.dirtyRects.setLen(0)
  s.uploadedRevision = s.revision
  true

proc snapCanvasRect(c: Canvas, r: RectF): FRect =
  privateAccess(Canvas)
  let s = c.scale
  let x0 = round((r.x + c.ox) * s)
  let y0 = round((r.y + c.oy) * s)
  let x1 = round((r.right + c.ox) * s)
  let y1 = round((r.bottom + c.oy) * s)
  FRect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)

proc draw*(canvas: Canvas, s: RasterSurface, dest: RectF,
           src: RectF = RectF(), alpha: uint8 = 255) =
  ## Syncs dirty regions to the streaming texture and draws `s` into `dest`
  ## (logical canvas coordinates, honoring translate, clip and scale).
  if canvas == nil or s == nil or alpha == 0 or dest.isEmpty or
     s.width <= 0 or s.height <= 0:
    return
  let r = renderer(canvas.ctx)
  if not s.syncTexture(r):
    return
  discard setTextureAlphaMod(s.gpu.handle, alpha)
  var d = snapCanvasRect(canvas, dest)
  if d.w <= 0 or d.h <= 0:
    return
  var sr = if src.isEmpty:
             FRect(x: 0, y: 0, w: s.width.float32, h: s.height.float32)
           else:
             FRect(x: src.x, y: src.y, w: src.w, h: src.h)
  discard renderTexture(r, s.gpu.handle, addr sr, addr d)

proc draw*(canvas: Canvas, s: RasterSurface, dest: Rect, alpha: uint8 = 255) {.inline.} =
  ## Draws `s` into integer logical rect `dest`.
  canvas.draw(s, rectF(dest.x.float32, dest.y.float32, dest.w.float32, dest.h.float32),
              alpha = alpha)

proc draw*(canvas: Canvas, s: RasterSurface, x, y: int, alpha: uint8 = 255) {.inline.} =
  ## Draws `s` at logical position `(x, y)` at its native `width x height` size.
  if s == nil: return
  canvas.draw(s, rectF(x.float32, y.float32, s.width.float32, s.height.float32),
              alpha = alpha)
