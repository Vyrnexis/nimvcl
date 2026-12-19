## RenderContext and Image must free their managed fields (tables, strings,
## seqs) when collected, not only the SDL handles.
import std/[unittest, monotimes, strutils]
import sdl3 except Color
import nimvcl

suite "context destruction":
  test "closed contexts and images release their Nim allocations":
    doAssert initSdl(InitFlags(0)), sdlError()
    doAssert initTtf(), sdlError()
    proc cycle() =
      let surf = createSurface(300, 80, PIXELFORMAT_RGBA32)
      let rend = createSoftwareRenderer(surf)
      let ctx = newRenderContext(rend, 1.0)
      let c = beginFrame(ctx)
      for i in 0 ..< 20:
        c.drawText("leak probe " & $i, font("sans", 12 + i.float32), 2, 2, clBlack)
      c.endFrame()
      let img = newImage(8, 8)
      img.source = "some/dynamic/path/" & $getMonoTime().ticks & ".png"
      ctx.close()
      destroyRenderer(rend)
      destroySurface(surf)
    cycle()                                  # warm up fonts and registries
    GC_fullCollect()
    let before = getOccupiedMem()
    for _ in 0 ..< 40: cycle()
    GC_fullCollect()
    let grown = getOccupiedMem() - before
    # one leaked context holds tens of KB; allow small allocator noise
    check grown < 200_000

  test "an image releases its source path":
    # a large `source` makes a leak of the string itself unmistakable
    doAssert initSdl(InitFlags(0)), sdlError()
    proc cycle() =
      let img = newImage(8, 8)
      img.source = repeat('p', 100_000) & $getMonoTime().ticks
      check img.source.len > 100_000
    cycle()
    GC_fullCollect()
    let before = getOccupiedMem()
    for _ in 0 ..< 100: cycle()
    GC_fullCollect()
    let grown = getOccupiedMem() - before
    check grown < 1_000_000                  # a leaked path alone would be 10 MB
