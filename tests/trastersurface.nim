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
