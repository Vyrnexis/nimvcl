## Headless performance benchmark suite for nimvcl.
##
## Run headlessly:
##   SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=software \
##     nim c -d:release --hints:off --outdir:build/bench -r scripts/bench.nim [--check]
##
## Pass `--check` to exit non-zero if any benchmark exceeds its budget.

import std/[monotimes, os, strutils, times]
import sdl3 except Color, Cursor
import nimvcl
import nimvcl/controls/virtualization
import nimvcl/graphics/rastersurface

type
  BenchResult = object
    name: string
    elapsedMs: float
    budgetMs: float
    passed: bool

var sinkU64 {.volatile.}: uint64 = 0

template measureMs(body: untyped): float =
  let t0 = getMonoTime()
  body
  let t1 = getMonoTime()
  float(inNanoseconds(t1 - t0)) / 1_000_000.0

proc buildControlTree(w, h: float32): Form =
  ## Builds a Form with 1,000 nested Panel/Button/Label controls:
  ## 50 Panels x (10 Buttons + 9 Labels + 1 Panel = 20 controls each = 1,000 controls).
  result = newForm(nil, w, h)
  for p in 0 ..< 50:
    let col = p mod 5
    let row = p div 5
    let panel = newPanel(result, "Panel " & $p,
      float32(col * 250 + 8), float32(row * 90 + 8), 240, 82)
    panel.align = alNone
    for i in 0 ..< 10:
      let btn = newButton(panel, "B" & $i,
        float32(4 + (i mod 5) * 46), float32(4 + (i div 5) * 24), 42, 20)
      btn.align = alNone
    for i in 0 ..< 9:
      let lbl = newLabel(panel, "L" & $i,
        float32(4 + (i mod 5) * 46), float32(54 + (i div 5) * 14))
      lbl.align = alNone

proc benchLayoutAndPaint(results: var seq[BenchResult]) =
  let form = buildControlTree(1280, 960)
  defer:
    form.freeWindow()

  # 1. Layout pass (1,000 controls)
  let layoutMs = measureMs:
    layout(form)
  results.add BenchResult(
    name: "Layout pass (1,000 controls)",
    elapsedMs: layoutMs,
    budgetMs: 50.0,
    passed: layoutMs <= 50.0,
  )

  # 2. Headless paint pass (1,000 controls)
  form.show()
  form.invalidate()
  var painted = false
  let paintMs = measureMs:
    painted = form.paintIfDirty()
  if not painted:
    quit("Expected paintIfDirty() to paint the form", 2)
  results.add BenchResult(
    name: "Headless paint pass (1,000 controls)",
    elapsedMs: paintMs,
    budgetMs: 250.0,
    passed: paintMs <= 250.0,
  )

proc benchVirtualExtentIndex(results: var seq[BenchResult]) =
  # 3. VirtualExtentIndex (10,000,000 logical items, 500 sparse measurements, 1,000 queries)
  var idx = initVirtualExtentIndex(10_000_000, 24'f32)
  for i in 0 ..< 500:
    let itemIdx = i * 19_993
    let ext = float32(16 + (i mod 7) * 8)
    idx.setMeasurement(itemIdx, ext)

  let cfg = VirtualizationConfig(
    estimatedItemExtent: 24'f32,
    overscanBefore: 120'f32,
    overscanAfter: 120'f32,
    maxMaterializedItems: 128,
  )
  let total = idx.totalExtent
  var checksum = 0'u64

  let virtMs = measureMs:
    for q in 0 ..< 1_000:
      let frac = float32(q) / 1000.0'f32
      let offset = total * frac
      let plan = idx.planVirtualRange(
        VirtualViewport(offset: offset, extent: 600'f32),
        cfg,
      )
      checksum += uint64(plan.visible.first + plan.items.len)

  sinkU64 = checksum
  results.add BenchResult(
    name: "VirtualExtentIndex (10M items, 500 sparse, 1k queries)",
    elapsedMs: virtMs,
    budgetMs: 50.0,
    passed: virtMs <= 50.0,
  )

proc benchRasterSurface(results: var seq[BenchResult]) =
  # 4. RasterSurface dirty-rect updates (20,000 1px updates on 2048x2048 + syncTexture)
  let surf = createSurface(64, 64, PIXELFORMAT_RGBA32)
  doAssert surf != nil, sdlError()
  let renderer = createSoftwareRenderer(surf)
  doAssert renderer != nil, sdlError()
  defer:
    destroyRenderer(renderer)
    destroySurface(surf)

  let raster = newRasterSurface(2048, 2048, rgba(16, 24, 32, 255))
  defer:
    raster.releaseTexture()
  doAssert raster.syncTexture(renderer)

  let col = rgba(240, 120, 40, 255)
  var synced = false
  let rasterMs = measureMs:
    for i in 0 ..< 20_000:
      let x = (i * 73) and 2047
      let y = (i * 137) and 2047
      raster.setPixel(x, y, col)
    synced = raster.syncTexture(renderer)

  if not synced:
    quit("Expected RasterSurface.syncTexture() to succeed", 2)
  results.add BenchResult(
    name: "RasterSurface (20k 1px updates + syncTexture, 2048x2048)",
    elapsedMs: rasterMs,
    budgetMs: 100.0,
    passed: rasterMs <= 100.0,
  )

proc benchOklchMixing(results: var seq[BenchResult]) =
  # 5. OKLCH color mixing (100,000 mixOklch calls)
  let a = hex"#3366cc"
  let b = hex"#ff8000"
  var checksum = 0'u64

  let oklchMs = measureMs:
    for i in 0 ..< 100_000:
      let t = float32(i and 1023) / 1023.0'f32
      let c = mixOklch(a, b, t)
      checksum += uint64(c.r) + uint64(c.g) + uint64(c.b)

  sinkU64 = checksum
  results.add BenchResult(
    name: "OKLCH color mixing (100,000 mixOklch calls)",
    elapsedMs: oklchMs,
    budgetMs: 150.0,
    passed: oklchMs <= 150.0,
  )

proc printTable(results: seq[BenchResult]) =
  let nameW = 56
  echo "| " & alignLeft("Benchmark", nameW) & " | " &
    align("Time (ms)", 10) & " | " &
    align("Budget (ms)", 11) & " | " &
    alignLeft("Status", 6) & " |"
  echo "| " & repeat('-', nameW) & " | " &
    repeat('-', 10) & " | " &
    repeat('-', 11) & " | " &
    repeat('-', 6) & " |"
  for r in results:
    let status = if r.passed: "PASS" else: "FAIL"
    let tStr = formatFloat(r.elapsedMs, ffDecimal, 3)
    let bStr = formatFloat(r.budgetMs, ffDecimal, 1)
    echo "| " & alignLeft(r.name, nameW) & " | " &
      align(tStr, 10) & " | " &
      align(bStr, 11) & " | " &
      alignLeft(status, 6) & " |"

proc main() =
  var checkMode = false
  for arg in commandLineParams():
    if arg == "--check":
      checkMode = true

  if getEnv("SDL_VIDEO_DRIVER").len == 0:
    putEnv("SDL_VIDEO_DRIVER", "offscreen")
  if getEnv("SDL_RENDER_DRIVER").len == 0:
    putEnv("SDL_RENDER_DRIVER", "software")

  Application.init()
  Application.forceScale = 1

  var results: seq[BenchResult]
  benchLayoutAndPaint(results)
  benchVirtualExtentIndex(results)
  benchRasterSurface(results)
  benchOklchMixing(results)

  printTable(results)

  if checkMode:
    for r in results:
      if not r.passed:
        quit(1)

main()
