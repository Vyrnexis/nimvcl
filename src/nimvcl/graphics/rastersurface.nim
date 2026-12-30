## CPU-side RGBA8 pixel surface with coalesced dirty-rect tracking and partial
## SDL3 streaming texture uploads.
##
## `RasterSurface` owns a tightly packed RGBA8 pixel buffer (`width * height * 4`
## bytes) and a lazily-created `TEXTUREACCESS_STREAMING` SDL3 texture. Pixel
## mutations record dirty sub-rectangles (coalescing overlapping/adjacent rects
## and collapsing to full bounds past `MaxDirtyRects`), so `syncTexture` uploads
## only the changed regions via `updateTexture`.

import std/math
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
    w, h: int                     # the size `handle` was created with
    prev, next: ptr RasterTex
    linked: bool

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

var rasterHead: ptr RasterTex   # UI-thread intrusive list of surfaces with a live SDL texture

proc linkRasterTex(slot: ptr RasterTex) {.raises: [].} =
  if slot == nil or slot.linked: return
  slot.prev = nil
  slot.next = rasterHead
  if rasterHead != nil:
    rasterHead.prev = slot
  rasterHead = slot
  slot.linked = true

proc unlinkRasterTex(slot: ptr RasterTex) {.raises: [].} =
  if slot == nil or not slot.linked: return
  if slot.prev != nil:
    slot.prev.next = slot.next
  elif rasterHead == slot:
    rasterHead = slot.next
  if slot.next != nil:
    slot.next.prev = slot.prev
  slot.prev = nil
  slot.next = nil
  slot.linked = false

proc forgetTexture(userdata, value: pointer) {.cdecl, raises: [].} =
  # SDL also destroys textures when their renderer is closed. The slot is
  # embedded in a non-copyable ref object and only touched on the UI thread.
  let slot = cast[ptr RasterTex](value)
  unlinkRasterTex(slot)
  slot.handle = nil
  slot.renderer = nil

proc destroyCached(slot: ptr RasterTex) =
  if slot == nil: return
  let tex = slot.handle
  if tex == nil:
    if slot.linked:
      assert isMainThread(), "release raster textures on the SDL main thread"
      unlinkRasterTex(slot)
    return
  assert isMainThread(), "release raster textures on the SDL main thread"
  # Detach the slot before releasing our reference, even when another
  # consumer holds an SDL texture reference past this surface's lifetime.
  unlinkRasterTex(slot)
  slot.handle = nil
  slot.renderer = nil
  discard clearProperty(getTextureProperties(tex), RasterOwner)
  destroyTexture(tex)

proc `=destroy`(t: RasterTex) =
  destroyCached(cast[ptr RasterTex](unsafeAddr t))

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

func hasEnoughBytes(byteLen, w, h: int): bool {.inline.} =
  if w <= 0 or h <= 0 or byteLen <= 0:
    return false
  let totalPixels = byteLen div 4
  totalPixels >= w and (totalPixels div w) >= h

func hasValidPixels(s: RasterSurface): bool {.inline.} =
  s != nil and s.width <= high(cint).int div 4 and s.height <= high(cint).int and
    hasEnoughBytes(s.pixels.len, s.width, s.height)

func clipSpan(dst, srcLen, dstLimit: int): tuple[dstStart, srcStart, count: int] {.inline.} =
  if srcLen <= 0 or dstLimit <= 0 or dst >= dstLimit:
    return (0, 0, 0)
  if dst < 0:
    # dst < 0 and srcLen > 0 => dst + srcLen cannot overflow signed int.
    let endPos = dst + srcLen
    if endPos <= 0:
      return (0, 0, 0)
    return (0, srcLen - endPos, min(endPos, dstLimit))
  else:
    return (dst, 0, min(srcLen, dstLimit - dst))

func clipToSurface(s: RasterSurface, x, y, w, h: int): Rect =
  if not s.hasValidPixels() or w <= 0 or h <= 0:
    return Rect(x: 0, y: 0, w: 0, h: 0)
  let sx = clipSpan(x, w, s.width)
  let sy = clipSpan(y, h, s.height)
  if sx.count <= 0 or sy.count <= 0:
    return Rect(x: 0, y: 0, w: 0, h: 0)
  Rect(x: sx.dstStart.cint, y: sy.dstStart.cint,
       w: sx.count.cint, h: sy.count.cint)

func clipToSurface(s: RasterSurface, r: Rect): Rect {.inline.} =
  s.clipToSurface(r.x.int, r.y.int, r.w.int, r.h.int)

func clipFloatToSurface(s: RasterSurface, r: RectF): Rect =
  if not s.hasValidPixels() or r.isEmpty:
    return Rect(x: 0, y: 0, w: 0, h: 0)
  let x0f = floor(r.x.float64)
  let y0f = floor(r.y.float64)
  let x1f = ceil(r.right.float64)
  let y1f = ceil(r.bottom.float64)
  let sw = s.width.float64
  let sh = s.height.float64
  # Negated comparisons also reject NaN safely.
  if not (x0f < sw and y0f < sh and x1f > 0.0 and y1f > 0.0):
    return Rect(x: 0, y: 0, w: 0, h: 0)
  let x0 = int(clamp(x0f, 0.0, sw))
  let y0 = int(clamp(y0f, 0.0, sh))
  let x1 = int(clamp(x1f, 0.0, sw))
  let y1 = int(clamp(y1f, 0.0, sh))
  if x1 <= x0 or y1 <= y0:
    return Rect(x: 0, y: 0, w: 0, h: 0)
  Rect(x: x0.cint, y: y0.cint, w: (x1 - x0).cint, h: (y1 - y0).cint)

func touches(a, b: Rect): bool {.inline.} =
  ## True when `a` and `b` overlap or share an edge/corner.
  let ax1 = a.x.int64 + a.w.int64
  let ay1 = a.y.int64 + a.h.int64
  let bx1 = b.x.int64 + b.w.int64
  let by1 = b.y.int64 + b.h.int64
  a.x.int64 <= bx1 and b.x.int64 <= ax1 and a.y.int64 <= by1 and b.y.int64 <= ay1

func unionRect(a, b: Rect): Rect {.inline.} =
  let x0 = min(a.x.int64, b.x.int64)
  let y0 = min(a.y.int64, b.y.int64)
  let x1 = max(a.x.int64 + a.w.int64, b.x.int64 + b.w.int64)
  let y1 = max(a.y.int64 + a.h.int64, b.y.int64 + b.h.int64)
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
  var byteCount = 0
  if width > 0 and height > 0:
    if width > high(cint).int div 4 or height > high(cint).int or
       width > high(int) div 4 or height > (high(int) div 4) div width:
      raise newException(ValueError, "newRasterSurface: dimensions overflow RGBA8 surface limits")
    byteCount = width * height * 4
  result = RasterSurface(
    width: width,
    height: height,
    pixels: newSeq[uint8](byteCount),
  )
  if width > 0 and height > 0 and fill != clTransparent:
    result.fillPixelsRect(result.fullBounds, fill)

proc releaseTexture*(s: RasterSurface) =
  ## Destroys the cached SDL texture (if any) without clearing CPU pixels.
  ## Call on the SDL main thread, preferably before renderer teardown.
  ## Closing the renderer first also invalidates the cached texture.
  if s != nil: destroyCached(addr s.gpu)

proc invalidateRasterTextures*(renderer: Renderer) =
  ## Releases cached streaming textures bound to `renderer` (or all renderers
  ## when `renderer` is nil), keeping CPU pixels intact for full re-upload on
  ## the next `syncTexture` or `draw`.
  assert isMainThread(), "invalidate raster textures on the SDL main thread"
  var cur = rasterHead
  while cur != nil:
    let next = cur.next
    if renderer == nil or cur.renderer == renderer:
      destroyCached(cur)
    cur = next

addDeviceResetHook(invalidateRasterTextures)

func texture*(s: RasterSurface): Texture {.inline.} =
  ## The cached SDL streaming texture, or `nil` before first sync / after release.
  if s == nil: nil else: s.gpu.handle

# ------------------------------------------------------------- dirty rects

proc markDirtyClipped(s: RasterSurface, clipped: Rect) =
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

proc markDirty*(s: RasterSurface, r: Rect) =
  ## Marks `r` (clipped to surface bounds) as dirty, coalescing overlapping or
  ## adjacent rects and collapsing to full bounds past `MaxDirtyRects`.
  ## Increments `revision` whenever the clipped rect is non-empty.
  s.markDirtyClipped(s.clipToSurface(r))

proc markDirty*(s: RasterSurface, x, y, w, h: int) {.inline.} =
  s.markDirtyClipped(s.clipToSurface(x, y, w, h))

proc markDirty*(s: RasterSurface, r: RectF) {.inline.} =
  s.markDirtyClipped(s.clipFloatToSurface(r))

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
  if not s.hasValidPixels(): return
  let full = s.fullBounds
  s.fillPixelsRect(full, c)
  s.dirtyRects.setLen(1)
  s.dirtyRects[0] = full
  inc s.revision

proc setPixel*(s: RasterSurface, x, y: int, c: Color) =
  ## Sets pixel `(x, y)` to `c`. Out-of-bounds coordinates are ignored safely.
  if not s.hasValidPixels() or x < 0 or y < 0 or x >= s.width or y >= s.height: return
  let o = (y * s.width + x) * 4
  s.pixels[o] = c.r
  s.pixels[o + 1] = c.g
  s.pixels[o + 2] = c.b
  s.pixels[o + 3] = c.a
  s.markDirtyClipped(Rect(x: x.cint, y: y.cint, w: 1, h: 1))

func getPixel*(s: RasterSurface, x, y: int): Color =
  ## Reads pixel `(x, y)`, returning `clTransparent` if out of bounds.
  if not s.hasValidPixels() or x < 0 or y < 0 or x >= s.width or y >= s.height:
    return clTransparent
  let o = (y * s.width + x) * 4
  Color(r: s.pixels[o], g: s.pixels[o + 1], b: s.pixels[o + 2], a: s.pixels[o + 3])

proc fillClipped(s: RasterSurface, clipped: Rect, c: Color) =
  if clipped.w <= 0 or clipped.h <= 0: return
  s.fillPixelsRect(clipped, c)
  s.markDirtyClipped(clipped)

proc fillRect*(s: RasterSurface, r: Rect, c: Color) =
  ## Fills `r` (clipped to surface bounds) with `c` and marks the clipped region dirty.
  s.fillClipped(s.clipToSurface(r), c)

proc fillRect*(s: RasterSurface, x, y, w, h: int, c: Color) {.inline.} =
  s.fillClipped(s.clipToSurface(x, y, w, h), c)

proc fillRect*(s: RasterSurface, r: RectF, c: Color) {.inline.} =
  s.fillClipped(s.clipFloatToSurface(r), c)

proc blitRgba*(s: RasterSurface, dstX, dstY, srcW, srcH: int,
               pixels: openArray[uint8]) =
  ## Copies tightly packed RGBA8 pixels (`srcW * srcH * 4` bytes) into `s` at
  ## `(dstX, dstY)`, clipping safely to surface bounds and marking the written
  ## region dirty. Safely handles overlapping buffers (including self-blits).
  if not s.hasValidPixels() or not hasEnoughBytes(pixels.len, srcW, srcH):
    return
  let sx = clipSpan(dstX, srcW, s.width)
  let sy = clipSpan(dstY, srcH, s.height)
  if sx.count <= 0 or sy.count <= 0:
    return
  let x0 = sx.dstStart
  let y0 = sy.dstStart
  let copyW = sx.count
  let copyH = sy.count
  let srcOffX = sx.srcStart
  let srcOffY = sy.srcStart
  let rowBytes = copyW * 4

  let dstFirstIdx = (y0 * s.width + x0) * 4
  let dstLastByte = (((y0 + copyH - 1) * s.width + x0 + copyW) * 4) - 1
  let srcFirstIdx = (srcOffY * srcW + srcOffX) * 4
  let srcLastByte = (((srcOffY + copyH - 1) * srcW + srcOffX + copyW) * 4) - 1

  let dstLo = cast[uint](addr s.pixels[dstFirstIdx])
  let dstHi = cast[uint](addr s.pixels[dstLastByte]) + 1'u
  let srcLo = cast[uint](unsafeAddr pixels[srcFirstIdx])
  let srcHi = cast[uint](unsafeAddr pixels[srcLastByte]) + 1'u
  let overlaps = dstLo < srcHi and srcLo < dstHi

  if not overlaps:
    for row in 0 ..< copyH:
      let dstIdx = ((y0 + row) * s.width + x0) * 4
      let srcIdx = ((srcOffY + row) * srcW + srcOffX) * 4
      copyMem(addr s.pixels[dstIdx], unsafeAddr pixels[srcIdx], rowBytes)
  elif srcW == s.width:
    if dstLo > srcLo:
      for row in countdown(copyH - 1, 0):
        let dstIdx = ((y0 + row) * s.width + x0) * 4
        let srcIdx = ((srcOffY + row) * srcW + srcOffX) * 4
        moveMem(addr s.pixels[dstIdx], unsafeAddr pixels[srcIdx], rowBytes)
    elif dstLo < srcLo:
      for row in 0 ..< copyH:
        let dstIdx = ((y0 + row) * s.width + x0) * 4
        let srcIdx = ((srcOffY + row) * srcW + srcOffX) * 4
        moveMem(addr s.pixels[dstIdx], unsafeAddr pixels[srcIdx], rowBytes)
    # When dstLo == srcLo with equal stride, every row maps onto itself.
  else:
    # Different strides can cross in both row directions; stage the source rect.
    var staged = newSeq[uint8](copyH * rowBytes)
    for row in 0 ..< copyH:
      let srcIdx = ((srcOffY + row) * srcW + srcOffX) * 4
      copyMem(addr staged[row * rowBytes], unsafeAddr pixels[srcIdx], rowBytes)
    for row in 0 ..< copyH:
      let dstIdx = ((y0 + row) * s.width + x0) * 4
      copyMem(addr s.pixels[dstIdx], addr staged[row * rowBytes], rowBytes)

  s.markDirtyClipped(Rect(x: x0.cint, y: y0.cint, w: copyW.cint, h: copyH.cint))

# --------------------------------------------------------- SDL3 sync & draw

proc syncTexture*(s: RasterSurface, renderer: Renderer): bool =
  ## Ensures the streaming SDL3 texture exists for `renderer` and uploads only
  ## pending dirty rectangles via `updateTexture`. Returns `false` if the
  ## surface is empty/nil or an SDL call fails.
  if not s.hasValidPixels() or renderer == nil:
    return false
  s.lastUploadCount = 0
  let pitch = cint(s.width * 4)

  assert isMainThread(), "sync raster textures on the SDL main thread"
  # `width` and `height` are public: an upload to a texture of the old size
  # would read past `pixels`, and pending dirty rects may lie outside it.
  if s.gpu.handle != nil and (s.gpu.renderer != renderer or
      s.gpu.w != s.width or s.gpu.h != s.height):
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
    s.gpu.w = s.width
    s.gpu.h = s.height
    linkRasterTex(addr s.gpu)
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
  let sr = if src.isEmpty:
             FRect(x: 0, y: 0, w: s.width.float32, h: s.height.float32)
           else:
             FRect(x: src.x, y: src.y, w: src.w, h: src.h)
  canvas.drawTexture(s.gpu.handle, sr, dest)

proc draw*(canvas: Canvas, s: RasterSurface, dest: Rect, alpha: uint8 = 255) {.inline.} =
  ## Draws `s` into integer logical rect `dest`.
  canvas.draw(s, rectF(dest.x.float32, dest.y.float32, dest.w.float32, dest.h.float32),
              alpha = alpha)

proc draw*(canvas: Canvas, s: RasterSurface, x, y: int, alpha: uint8 = 255) {.inline.} =
  ## Draws `s` at logical position `(x, y)` at its native `width x height` size.
  if s == nil: return
  canvas.draw(s, rectF(x.float32, y.float32, s.width.float32, s.height.float32),
              alpha = alpha)
