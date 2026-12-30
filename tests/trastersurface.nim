## Headless tests for `RasterSurface`: pixel read/write, bounds clamping,
## dirty-rect coalescing, revision tracking, partial SDL3 streaming texture
## uploads, and drawing onto a headless `Form`/`PaintBox`.

import std/[unittest, os]
import sdl3 except Color, Cursor
import nimvcl
import nimvcl/graphics/rastersurface

type SoftTarget = object
  surf: ptr Surface
  renderer: Renderer
  ctx: RenderContext

proc openSoftTarget(w, h: int, scale: float32 = 1.0): SoftTarget =
  result.surf = createSurface(cint(float32(w) * scale), cint(float32(h) * scale),
                              PIXELFORMAT_RGBA32)
  doAssert result.surf != nil, sdlError()
  result.renderer = createSoftwareRenderer(result.surf)
  doAssert result.renderer != nil, sdlError()
  result.ctx = newRenderContext(result.renderer, scale)

proc closeSoftTarget(t: var SoftTarget) =
  t.ctx.close()
  destroyRenderer t.renderer
  destroySurface t.surf

proc readTargetRgba(renderer: Renderer): ptr Surface =
  let raw = renderReadPixels(renderer, nil)
  doAssert raw != nil, sdlError()
  result = convertSurface(raw, PIXELFORMAT_RGBA32)
  destroySurface raw
  doAssert result != nil, sdlError()

func surfacePixel(s: ptr Surface, x, y: int): Color =
  let o = y * s.pitch + x * 4
  Color(r: s.pixels[o], g: s.pixels[o + 1], b: s.pixels[o + 2], a: s.pixels[o + 3])

suite "RasterSurface pixels and bounds":
  test "construction with default and custom fill":
    let empty = newRasterSurface(8, 6)
    check empty.width == 8 and empty.height == 6
    check empty.pixels.len == 8 * 6 * 4
    check empty.pitch == 32
    check empty.revision == 0'u64
    check not empty.hasDirtyRegions
    check empty.getPixel(0, 0) == clTransparent
    check empty.getPixel(7, 5) == clTransparent

    let filled = newRasterSurface(10, 5, rgba(12, 34, 56, 200))
    check filled.revision == 0'u64
    check not filled.hasDirtyRegions
    check filled.getPixel(0, 0) == rgba(12, 34, 56, 200)
    check filled.getPixel(9, 4) == rgba(12, 34, 56, 200)

  test "zero and negative dimensions clamp safely":
    let z = newRasterSurface(0, 0)
    check z.width == 0 and z.height == 0 and z.pixels.len == 0
    z.setPixel(0, 0, clWhite)
    z.fillRect(pixelRect(0, 0, 5, 5), clWhite)
    z.clear(clWhite)
    z.blitRgba(0, 0, 1, 1, [255'u8, 0, 0, 255])
    check z.getPixel(0, 0) == clTransparent
    check not z.hasDirtyRegions
    check z.revision == 0'u64

    let neg = newRasterSurface(-4, -2, clWhite)
    check neg.width == 0 and neg.height == 0 and neg.pixels.len == 0

  test "setPixel, getPixel and out-of-bounds clamping":
    let s = newRasterSurface(8, 8)
    let c = rgba(200, 100, 50, 180)
    s.setPixel(3, 4, c)
    check s.getPixel(3, 4) == c
    check s.getPixel(2, 4) == clTransparent
    check s.revision == 1'u64
    check s.dirtyRegions == @[pixelRect(3, 4, 1, 1)]

    # Out-of-bounds reads return clTransparent; writes are safe no-ops
    check s.getPixel(-1, 0) == clTransparent
    check s.getPixel(0, -1) == clTransparent
    check s.getPixel(8, 0) == clTransparent
    check s.getPixel(0, 8) == clTransparent

    s.setPixel(-1, 2, clWhite)
    s.setPixel(2, -1, clWhite)
    s.setPixel(8, 2, clWhite)
    s.setPixel(2, 8, clWhite)
    check s.revision == 1'u64
    check s.dirtyRegions == @[pixelRect(3, 4, 1, 1)]

  test "clear fills all pixels and marks full bounds dirty":
    let s = newRasterSurface(12, 9)
    s.setPixel(1, 1, clWhite)
    let r0 = s.revision
    s.clear(rgb(40, 80, 120))
    check s.revision == r0 + 1
    check s.dirtyRegions == @[pixelRect(0, 0, 12, 9)]
    check s.getPixel(0, 0) == rgb(40, 80, 120)
    check s.getPixel(11, 8) == rgb(40, 80, 120)

    s.clear(clTransparent)
    check s.getPixel(5, 5) == clTransparent

  test "fillRect clips to surface bounds":
    let s = newRasterSurface(10, 10, clBlack)
    s.fillRect(pixelRect(-3, -2, 6, 5), rgb(255, 0, 0))
    check s.dirtyRegions == @[pixelRect(0, 0, 3, 3)]
    check s.revision == 1'u64
    check s.getPixel(0, 0) == rgb(255, 0, 0)
    check s.getPixel(2, 2) == rgb(255, 0, 0)
    check s.getPixel(3, 2) == clBlack
    check s.getPixel(2, 3) == clBlack

    # Overflow right/bottom
    s.clearDirty()
    s.fillRect(8, 7, 10, 10, rgb(0, 255, 0))
    check s.dirtyRegions == @[pixelRect(8, 7, 2, 3)]
    check s.getPixel(9, 9) == rgb(0, 255, 0)
    check s.getPixel(7, 7) == clBlack

    # Completely outside or empty: no-op
    let rev = s.revision
    s.clearDirty()
    s.fillRect(pixelRect(10, 0, 4, 4), clWhite)
    s.fillRect(pixelRect(-5, -5, 5, 5), clWhite)
    s.fillRect(pixelRect(2, 2, 0, 4), clWhite)
    s.fillRect(rectF(2, 2, -1, 4), clWhite)
    check s.revision == rev
    check not s.hasDirtyRegions

  test "blitRgba copies and clips accurately":
    let s = newRasterSurface(6, 6, clBlack)
    # 3x2 source sprite with unique pixel colors
    var src = newSeq[uint8](3 * 2 * 4)
    for y in 0 ..< 2:
      for x in 0 ..< 3:
        let o = (y * 3 + x) * 4
        src[o] = uint8((x + 1) * 50)
        src[o + 1] = uint8((y + 1) * 80)
        src[o + 2] = 10
        src[o + 3] = 255

    # Partially clipped at top-left (-1, -1): only src(1..2, 1) lands at dst(0..1, 0)
    s.blitRgba(-1, -1, 3, 2, src)
    check s.dirtyRegions == @[pixelRect(0, 0, 2, 1)]
    check s.getPixel(0, 0) == rgba(100, 160, 10, 255)
    check s.getPixel(1, 0) == rgba(150, 160, 10, 255)
    check s.getPixel(2, 0) == clBlack
    check s.getPixel(0, 1) == clBlack

    # Partially clipped at bottom-right (4, 5): only src(0..1, 0) lands at dst(4..5, 5)
    s.clearDirty()
    s.blitRgba(4, 5, 3, 2, src)
    check s.dirtyRegions == @[pixelRect(4, 5, 2, 1)]
    check s.getPixel(4, 5) == rgba(50, 80, 10, 255)
    check s.getPixel(5, 5) == rgba(100, 80, 10, 255)

    # Guard against short source buffer and completely out-of-bounds blit
    let rev = s.revision
    s.clearDirty()
    s.blitRgba(0, 0, 3, 2, [1'u8, 2, 3])
    s.blitRgba(10, 10, 3, 2, src)
    check s.revision == rev
    check not s.hasDirtyRegions

  test "blitRgba self-blit vertical overlap preserves source rows":
    let s = newRasterSurface(1, 3)
    s.setPixel(0, 0, rgba(1, 0, 0, 255))
    s.setPixel(0, 1, rgba(2, 0, 0, 255))
    s.setPixel(0, 2, rgba(3, 0, 0, 255))
    s.clearDirty()
    let rev0 = s.revision
    s.blitRgba(0, 1, 1, 2, s.pixels)
    check s.getPixel(0, 0) == rgba(1, 0, 0, 255)
    check s.getPixel(0, 1) == rgba(1, 0, 0, 255)
    check s.getPixel(0, 2) == rgba(2, 0, 0, 255)
    check s.dirtyRegions == @[pixelRect(0, 1, 1, 2)]
    check s.revision == rev0 + 1

  test "blitRgba differential check against snapshot oracle for overlaps and slices":
    proc makePattern(w, h: int): RasterSurface =
      result = newRasterSurface(w, h)
      for i in 0 ..< result.pixels.len:
        result.pixels[i] = uint8((i * 37 + 13) and 0xFF)
      result.clearDirty()

    proc referenceBlit(dstW, dstH: int, dstPixels: seq[uint8],
                       dstX, dstY, srcW, srcH: int,
                       srcPixels: openArray[uint8]): tuple[pixels: seq[uint8], dirty: Rect] =
      result.pixels = dstPixels
      result.dirty = pixelRect(0, 0, 0, 0)
      if dstW <= 0 or dstH <= 0 or srcW <= 0 or srcH <= 0: return
      if srcPixels.len div 4 < srcW or (srcPixels.len div 4) div srcW < srcH: return
      let snap = @srcPixels
      var minX = high(int)
      var minY = high(int)
      var maxX = low(int)
      var maxY = low(int)
      for sy in 0 ..< srcH:
        let dy = dstY + sy
        if dy < 0 or dy >= dstH: continue
        for sx in 0 ..< srcW:
          let dx = dstX + sx
          if dx < 0 or dx >= dstW: continue
          let doff = (dy * dstW + dx) * 4
          let soff = (sy * srcW + sx) * 4
          for k in 0 ..< 4:
            result.pixels[doff + k] = snap[soff + k]
          if dx < minX: minX = dx
          if dy < minY: minY = dy
          if dx > maxX: maxX = dx
          if dy > maxY: maxY = dy
      if maxX >= minX and maxY >= minY:
        result.dirty = pixelRect(minX, minY, maxX - minX + 1, maxY - minY + 1)

    # 1. Exhaustive same-stride self-blits (horizontal, vertical, diagonal, clipped, oob)
    for (w, h) in [(1, 3), (3, 1), (4, 4), (5, 3)]:
      for dstY in -h .. h:
        for dstX in -w .. w:
          for srcH in [1, h]:
            let s = makePattern(w, h)
            let expected = referenceBlit(w, h, s.pixels, dstX, dstY, w, srcH, s.pixels)
            let revBefore = s.revision
            s.blitRgba(dstX, dstY, w, srcH, s.pixels)
            check s.pixels == expected.pixels
            if expected.dirty.w > 0:
              check s.dirtyRegions == @[expected.dirty]
              check s.revision == revBefore + 1
            else:
              check not s.hasDirtyRegions
              check s.revision == revBefore

    # 2. Different-stride overlapping self-blits, including crossing rows where both
    # top-to-bottom and bottom-to-top in-place orders would corrupt source data.
    block:
      let s = makePattern(4, 5)
      let expected = referenceBlit(4, 5, s.pixels, 1, 0, 2, 5,
                                   s.pixels.toOpenArray(20, s.pixels.high))
      s.blitRgba(1, 0, 2, 5, s.pixels.toOpenArray(20, s.pixels.high))
      check s.pixels == expected.pixels
      check s.dirtyRegions == @[expected.dirty]

    for (dstW, dstH, srcW, srcH) in [(4, 4, 2, 4), (4, 4, 3, 4), (3, 4, 4, 3), (5, 4, 2, 6)]:
      for byteOff in [0, 1, 2, 3, 4, 5, 12]:
        let s0 = makePattern(dstW, dstH)
        if s0.pixels.len - byteOff < srcW * srcH * 4: continue
        for dstY in -2 .. 2:
          for dstX in -2 .. 2:
            let s = makePattern(dstW, dstH)
            let expected = referenceBlit(dstW, dstH, s.pixels, dstX, dstY, srcW, srcH,
                                         s.pixels.toOpenArray(byteOff, s.pixels.high))
            s.blitRgba(dstX, dstY, srcW, srcH, s.pixels.toOpenArray(byteOff, s.pixels.high))
            check s.pixels == expected.pixels
            if expected.dirty.w > 0:
              check s.dirtyRegions == @[expected.dirty]
            else:
              check not s.hasDirtyRegions

    # 3. Same-stride unaligned byte-offset sub-slices (dstLo < srcLo and dstLo > srcLo)
    for byteOff in [1, 2, 3, 4, 5, 7, 16]:
      for dstY in [-1, 0, 1]:
        for dstX in [-1, 0, 1]:
          let s = makePattern(4, 4)
          let expected = referenceBlit(4, 4, s.pixels, dstX, dstY, 4, 3,
                                       s.pixels.toOpenArray(byteOff, s.pixels.high))
          s.blitRgba(dstX, dstY, 4, 3, s.pixels.toOpenArray(byteOff, s.pixels.high))
          check s.pixels == expected.pixels

  test "overflow-safe clipping and size arithmetic":
    expect ValueError:
      discard newRasterSurface(high(cint).int, 2)
    expect ValueError:
      discard newRasterSurface(high(int), high(int))

    let s = newRasterSurface(4, 4, clBlack)
    let src = @[255'u8, 0, 0, 255]
    let rev0 = s.revision

    # Huge source dimensions must not overflow srcW * srcH * 4
    s.blitRgba(0, 0, high(int), high(int), src)
    s.blitRgba(0, 0, 1 shl 31, 1 shl 31, src)
    s.blitRgba(0, 0, 1, high(int), src)
    s.blitRgba(0, 0, high(int), 1, src)
    s.blitRgba(0, 0, low(int), 1, src)

    # Extreme destination coordinates must clip safely without signed overflow
    s.blitRgba(high(int), 0, 1, 1, src)
    s.blitRgba(0, high(int), 1, 1, src)
    s.blitRgba(high(int) - 1, high(int) - 1, 1, 1, src)
    s.blitRgba(low(int), 0, 1, 1, src)
    s.blitRgba(0, low(int), 1, 1, src)
    s.blitRgba(low(int) + 1, low(int) + 1, 1, 1, src)
    check s.revision == rev0
    check not s.hasDirtyRegions
    check s.getPixel(0, 0) == clBlack

    # Extreme int and float rects clip safely for fillRect and markDirty
    s.fillRect(high(int), 0, 4, 4, clWhite)
    s.fillRect(low(int), 0, 4, 4, clWhite)
    s.fillRect(0, 0, low(int), 4, clWhite)
    s.markDirty(low(int), low(int), 5, 5)
    s.markDirty(rectF(NaN, 0, 2, 2))
    s.markDirty(rectF(0, 0, NaN, 2))
    s.markDirty(rectF(-Inf, 0, Inf, 2))
    check s.revision == rev0
    check not s.hasDirtyRegions

    # Spanning across valid surface with huge width/height clamps to surface bounds
    s.fillRect(-10, 1, high(int), 2, rgb(10, 20, 30))
    check s.dirtyRegions == @[pixelRect(0, 1, 4, 2)]
    check s.getPixel(0, 1) == rgb(10, 20, 30)
    check s.getPixel(3, 2) == rgb(10, 20, 30)
    check s.getPixel(0, 0) == clBlack
    check s.getPixel(0, 3) == clBlack

    s.clearDirty()
    s.fillRect(rectF(-1e30'f32, 2.0'f32, 2e30'f32, 1.0'f32), rgb(40, 50, 60))
    check s.dirtyRegions == @[pixelRect(0, 2, 4, 1)]
    check s.getPixel(0, 2) == rgb(40, 50, 60)
    check s.getPixel(3, 2) == rgb(40, 50, 60)

    # Preserve float32 RectF right/bottom rounding (0.2'f32 + 0.8'f32 == 1.0'f32)
    let f = newRasterSurface(4, 4, clBlack)
    f.fillRect(rectF(0.2'f32, 0'f32, 0.8'f32, 1'f32), rgb(200, 100, 50))
    check f.dirtyRegions == @[pixelRect(0, 0, 1, 1)]
    check f.getPixel(0, 0) == rgb(200, 100, 50)
    check f.getPixel(1, 0) == clBlack
    check f.getPixel(0, 1) == clBlack

    f.clearDirty()
    f.fillRect(rectF(0'f32, 0.2'f32, 1'f32, 0.8'f32), rgb(50, 100, 200))
    check f.dirtyRegions == @[pixelRect(0, 0, 1, 1)]
    check f.getPixel(0, 0) == rgb(50, 100, 200)
    check f.getPixel(1, 0) == clBlack
    check f.getPixel(0, 1) == clBlack

    f.clearDirty()
    f.markDirty(rectF(0.2'f32, 0'f32, 0.8'f32, 1'f32))
    check f.dirtyRegions == @[pixelRect(0, 0, 1, 1)]

suite "RasterSurface dirty rects and revision":
  test "overlapping, touching, and chain-merging rects coalesce":
    let s = newRasterSurface(100, 100)
    s.markDirty(pixelRect(0, 0, 10, 10))
    s.markDirty(pixelRect(20, 0, 10, 10))
    check s.dirtyRegions.len == 2

    # Overlaps first rect
    s.markDirty(pixelRect(5, 5, 10, 10))
    check s.dirtyRegions.len == 2
    check pixelRect(0, 0, 15, 15) in s.dirtyRegions

    # Bridges first and second rects into a single union
    s.markDirty(pixelRect(15, 0, 5, 10))
    check s.dirtyRegions == @[pixelRect(0, 0, 30, 15)]
    check s.revision == 4'u64

  test "more than MaxDirtyRects disjoint rects coalesce cleanly to full bounds":
    let s = newRasterSurface(300, 100)
    # 32 disjoint 2x2 rects spaced 4 px apart stay separate
    for i in 0 ..< MaxDirtyRects:
      s.markDirty(pixelRect(i * 4, 0, 2, 2))
    check s.dirtyRegions.len == MaxDirtyRects
    check s.revision == uint64(MaxDirtyRects)

    # 33rd disjoint rect collapses to full bounds
    s.markDirty(pixelRect(MaxDirtyRects * 4, 0, 2, 2))
    check s.dirtyRegions == @[pixelRect(0, 0, 300, 100)]
    check s.revision == uint64(MaxDirtyRects + 1)

    # Further marks keep 1 full-bounds rect while still bumping revision
    for i in 0 ..< 20:
      s.setPixel(i * 5, 50, clWhite)
    check s.dirtyRegions == @[pixelRect(0, 0, 300, 100)]
    check s.revision == uint64(MaxDirtyRects + 21)

    # After clearDirty, fine-grained tracking resumes
    s.clearDirty()
    check not s.hasDirtyRegions
    s.setPixel(7, 9, clWhite)
    check s.dirtyRegions == @[pixelRect(7, 9, 1, 1)]

suite "RasterSurface SDL3 sync and draw":
  setup:
    doAssert initSdl(InitFlags(0)), sdlError()
    doAssert initTtf(), sdlError()
  teardown:
    quitTtf()
    quitSdl()

  test "a resized surface gets a texture of its new size":
    var t = openSoftTarget(40, 30, 1.0)
    try:
      let s = newRasterSurface(16, 16, clWhite)
      defer: s.releaseTexture()
      check s.syncTexture(t.renderer)
      s.fillRect(pixelRect(12, 12, 4, 4), clBlack)    # outside the new size
      s.width = 8
      s.height = 4
      s.pixels.setLen(8 * 4 * 4)
      check s.syncTexture(t.renderer)
      var w, h: cfloat
      check getTextureSize(s.texture, w, h)
      check w == 8 and h == 4
      check not s.hasDirtyRegions
    finally:
      closeSoftTarget t

  test "partial sub-rect SDL_UpdateTexture uploads only changed pixels":
    var t = openSoftTarget(40, 30, 1.0)
    try:
      let bg = rgba(210, 80, 40, 255)
      let s = newRasterSurface(40, 30, bg)
      defer: s.releaseTexture()

      # Initial sync creates streaming texture and uploads full buffer
      check s.syncTexture(t.renderer)
      check s.texture != nil
      check s.lastUploadCount == 1
      check s.totalUploadCount == 1'u64
      check s.uploadedRevision == s.revision
      check not s.hasDirtyRegions

      # Re-syncing while clean uploads nothing
      check s.syncTexture(t.renderer)
      check s.lastUploadCount == 0
      check s.totalUploadCount == 1'u64

      # Render initial state and verify channel order (RGBA8)
      block:
        let c = beginFrame(t.ctx)
        c.clear clBlack
        c.draw(s, 0, 0)
        c.endFrame()
        let img = readTargetRgba(t.renderer)
        defer: destroySurface img
        check surfacePixel(img, 0, 0) == bg
        check surfacePixel(img, 20, 15) == bg
        check surfacePixel(img, 39, 29) == bg

      # Mutate two disjoint sub-rects and verify partial upload updates exact regions
      let red = rgb(240, 20, 30)
      let green = rgb(25, 220, 60)
      s.fillRect(pixelRect(4, 6, 8, 5), red)
      s.fillRect(pixelRect(24, 18, 6, 4), green)
      check s.dirtyRegions.len == 2
      check s.revision == 2'u64

      let c = beginFrame(t.ctx)
      c.clear clBlack
      c.draw(s, rectF(0, 0, 40, 30))
      c.endFrame()
      check s.lastUploadCount == 2
      check s.totalUploadCount == 3'u64
      check s.uploadedRevision == s.revision
      check not s.hasDirtyRegions

      let img = readTargetRgba(t.renderer)
      defer: destroySurface img
      # Sub-rect 1 corners and interior
      check surfacePixel(img, 4, 6) == red
      check surfacePixel(img, 11, 10) == red
      check surfacePixel(img, 3, 6) == bg
      check surfacePixel(img, 12, 10) == bg
      # Sub-rect 2 corners and interior
      check surfacePixel(img, 24, 18) == green
      check surfacePixel(img, 29, 21) == green
      check surfacePixel(img, 23, 18) == bg
      check surfacePixel(img, 30, 21) == bg
      # Untouched background
      check surfacePixel(img, 0, 0) == bg
      check surfacePixel(img, 18, 12) == bg
    finally:
      closeSoftTarget(t)

  test "draw honors Canvas translate, Rect overload, and HiDPI scale":
    var t = openSoftTarget(50, 40, 2.0)
    try:
      let s = newRasterSurface(10, 8, rgb(10, 90, 200))
      defer: s.releaseTexture()
      s.setPixel(0, 0, rgb(255, 240, 0))

      let c = beginFrame(t.ctx)
      c.clear clWhite
      c.pushTranslate(12, 7)
      c.draw(s, pixelRect(3, 2, 10, 8))
      c.popTranslate()
      c.endFrame()

      let img = readTargetRgba(t.renderer)
      defer: destroySurface img
      # Logical (15, 9) at scale 2.0 -> device (30, 18)
      check surfacePixel(img, 30, 18) == rgb(255, 240, 0)
      check surfacePixel(img, 31, 19) == rgb(255, 240, 0)
      check surfacePixel(img, 32, 18) == rgb(10, 90, 200)
      check surfacePixel(img, 29, 18) == clWhite
      check surfacePixel(img, 30, 17) == clWhite
    finally:
      closeSoftTarget(t)

  test "renderer change recreates streaming texture and empty surface returns false":
    var t1 = openSoftTarget(16, 16)
    var t2 = openSoftTarget(16, 16)
    try:
      let zero = newRasterSurface(0, 0)
      check not zero.syncTexture(t1.renderer)

      let s = newRasterSurface(16, 16, rgb(30, 140, 220))
      check not s.syncTexture(nil)
      check s.syncTexture(t1.renderer)
      let firstTex = s.texture
      check firstTex != nil

      # Switching renderer replaces the texture and uploads full contents
      check s.syncTexture(t2.renderer)
      check s.texture != nil
      check s.lastUploadCount == 1

      let c = beginFrame(t2.ctx)
      c.clear clBlack
      c.draw(s, 0, 0)
      c.endFrame()
      let img = readTargetRgba(t2.renderer)
      defer: destroySurface img
      check surfacePixel(img, 8, 8) == rgb(30, 140, 220)

      s.releaseTexture()
      check s.texture == nil
    finally:
      closeSoftTarget(t2)
      closeSoftTarget(t1)

  test "renderer teardown invalidates the cache and a reopened target gets all pixels":
    let s = newRasterSurface(16, 16, rgb(20, 30, 40))
    var first = openSoftTarget(16, 16)
    doAssert s.syncTexture(first.renderer)
    closeSoftTarget(first)
    check s.texture == nil
    check s.getPixel(1, 1) == rgb(20, 30, 40)
    s.setPixel(2, 2, clWhite)
    var second = openSoftTarget(16, 16)
    defer: closeSoftTarget(second)
    let c = beginFrame(second.ctx)
    c.draw(s, 0, 0)
    c.endFrame()
    let img = readTargetRgba(second.renderer)
    defer: destroySurface(img)
    check surfacePixel(img, 1, 1) == rgb(20, 30, 40)
    check surfacePixel(img, 2, 2) == clWhite
    s.releaseTexture()
    s.releaseTexture()
    check s.texture == nil

  test "scoped destruction cleans up SDL texture before renderer close":
    var t = openSoftTarget(16, 16)
    try:
      block:
        let s = newRasterSurface(16, 16, rgb(90, 40, 180))
        check s.syncTexture(t.renderer)
        check s.texture != nil
      # `s` was destroyed here via `=destroy` while `t.renderer` is still alive
    finally:
      closeSoftTarget(t)

  test "RenderContext.resetDevice invalidates only surfaces on that renderer":
    var t1 = openSoftTarget(16, 16)
    var t2 = openSoftTarget(16, 16)
    try:
      let s1 = newRasterSurface(16, 16, rgb(15, 200, 90))
      let s2 = newRasterSurface(16, 16, rgb(200, 90, 15))
      defer:
        s1.releaseTexture()
        s2.releaseTexture()
      check s1.syncTexture(t1.renderer)
      check s2.syncTexture(t2.renderer)
      check s1.texture != nil and s2.texture != nil
      check not s1.hasDirtyRegions
      let uploads1 = s1.totalUploadCount

      t1.ctx.resetDevice()
      check s1.texture == nil
      check s2.texture != nil
      check s1.getPixel(4, 4) == rgb(15, 200, 90)

      # Next draw recreates streaming texture and re-uploads full CPU pixels
      let c = beginFrame(t1.ctx)
      c.clear clBlack
      c.draw(s1, 0, 0)
      c.endFrame()
      check s1.texture != nil
      check s1.totalUploadCount == uploads1 + 1'u64
      let img = readTargetRgba(t1.renderer)
      defer: destroySurface(img)
      check surfacePixel(img, 4, 4) == rgb(15, 200, 90)
    finally:
      closeSoftTarget(t2)
      closeSoftTarget(t1)

suite "RasterSurface headless Form and PaintBox":
  setup:
    Application.init()
    Application.forceScale = 1
  teardown:
    for f in openForms(): f.freeWindow()
    Application.forceScale = 0

  test "draws inside PaintBox and reflects partial updates":
    let f = newForm(nil, 120, 100)
    let pb = newPaintBox(f, 20, 15, 64, 48)
    let surf = newRasterSurface(64, 48, rgb(30, 60, 180))
    surf.fillRect(pixelRect(4, 4, 16, 12), rgb(230, 50, 40))

    var paintCalls = 0
    pb.onPaint = proc(sender: Control, c: Canvas) =
      inc paintCalls
      c.draw(surf, sender.clientRect)

    let path = getTempDir() / "nimvcl_rastersurface_test.bmp"
    try:
      f.show()
      discard f.paintIfDirty()
      check paintCalls >= 1
      check not surf.hasDirtyRegions
      check surf.texture != nil

      doAssert f.screenshot(path, full = true)
      block:
        let raw = loadBMP(path.cstring)
        doAssert raw != nil, sdlError()
        let bmp = convertSurface(raw, PIXELFORMAT_RGBA32)
        destroySurface raw
        defer: destroySurface bmp
        # PaintBox at (20, 15): local (4, 4) -> form (24, 19), local (40, 30) -> form (60, 45)
        check surfacePixel(bmp, 26, 21) == rgb(230, 50, 40)
        check surfacePixel(bmp, 60, 45) == rgb(30, 60, 180)

      # Partial pixel update and repaint
      surf.fillRect(pixelRect(32, 24, 10, 10), rgb(40, 210, 70))
      check surf.dirtyRegions == @[pixelRect(32, 24, 10, 10)]
      pb.invalidate()
      discard f.paintIfDirty()
      check not surf.hasDirtyRegions
      check surf.lastUploadCount == 1
      check surf.uploadedRevision == surf.revision

      doAssert f.screenshot(path, full = false)
      block:
        let raw = loadBMP(path.cstring)
        doAssert raw != nil, sdlError()
        let bmp = convertSurface(raw, PIXELFORMAT_RGBA32)
        destroySurface raw
        defer: destroySurface bmp
        # Updated green rect at local (32..42, 24..34) -> form (52..62, 39..49)
        check surfacePixel(bmp, 55, 42) == rgb(40, 210, 70)
        # Previously drawn red rect untouched
        check surfacePixel(bmp, 26, 21) == rgb(230, 50, 40)
    finally:
      surf.releaseTexture()
      if fileExists(path): removeFile(path)
      f.freeWindow()
