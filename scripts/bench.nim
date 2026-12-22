## Headless performance benchmark suite for nimvcl.
##
## Run headlessly:
##   SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=software \
##     nim c -d:release --hints:off --outdir:build/bench -r scripts/bench.nim \
##     [--check] [--warmup=N] [--samples=N]
##
## Pass `--check` to exit non-zero if any budgeted benchmark's median exceeds
## its budget. The changing-color partial-damage raster case is report-only for
## timing, and always verifies rendered pixels against a full texture upload.

import std/[algorithm, cpuinfo, math, monotimes, os, strutils, times]
import sdl3 except Color, Cursor
import nimvcl
import nimvcl/controls/virtualization
import nimvcl/graphics/rastersurface

const
  DefaultWarmup = 3
  DefaultSamples = 9
  RasterSize = 2048
  PartialGridDim = 4
  PartialTileCount = PartialGridDim * PartialGridDim
  PartialCellSize = RasterSize div PartialGridDim
  PartialTileSize = 64

type
  BenchConfig = object
    checkMode: bool
    warmup: int
    samples: int

  BenchStats = object
    minMs: float
    medianMs: float
    p95Ms: float
    maxMs: float

  BenchResult = object
    name: string
    stats: BenchStats
    budgetMs: float
    hasBudget: bool
    passed: bool

var sinkU64 {.volatile.}: uint64 = 0

template measureMs(body: untyped): float =
  let t0 = getMonoTime()
  body
  let t1 = getMonoTime()
  float(inNanoseconds(t1 - t0)) / 1_000_000.0

proc computeStats(samples: seq[float]): BenchStats =
  doAssert samples.len > 0, "computeStats requires at least one sample"
  var sorted = samples
  sorted.sort()
  let n = sorted.len
  let mid = n div 2
  let median = if (n and 1) == 1: sorted[mid]
               else: (sorted[mid - 1] + sorted[mid]) * 0.5
  let p95Idx = min(n - 1, max(0, int(ceil(0.95 * float(n))) - 1))
  result = BenchStats(
    minMs: sorted[0],
    medianMs: median,
    p95Ms: sorted[p95Idx],
    maxMs: sorted[^1],
  )

proc addResult(results: var seq[BenchResult], name: string,
               samples: seq[float], budgetMs: float, hasBudget: bool = true) =
  let stats = computeStats(samples)
  let passed = if hasBudget: stats.medianMs <= budgetMs else: true
  results.add BenchResult(
    name: name,
    stats: stats,
    budgetMs: budgetMs,
    hasBudget: hasBudget,
    passed: passed,
  )

proc calibrateClockMinDeltaNs(): int64 =
  var minPos = high(int64)
  for _ in 0 ..< 64:
    let t0 = getMonoTime()
    let t1 = getMonoTime()
    let d = inNanoseconds(t1 - t0)
    if d > 0 and d < minPos:
      minPos = d
  result = if minPos == high(int64): 0'i64 else: minPos

proc currentBuildMode(): string =
  when defined(danger):
    result = "danger"
  elif defined(release):
    result = "release"
  else:
    result = "debug"

proc safeCStr(s: cstring): string =
  if s == nil: "unknown" else: $s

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

proc markTreeForLayout(c: Container) =
  ## Flags `c` and all descendant containers so each layout sample runs a full pass.
  c.relayout()
  for ch in c.children:
    if ch of Container:
      markTreeForLayout(Container(ch))

proc benchLayoutAndPaint(cfg: BenchConfig, results: var seq[BenchResult]) =
  let form = buildControlTree(1280, 960)
  defer:
    form.freeWindow()

  # 1. Layout pass (1,000 controls)
  var layoutSamples = newSeqOfCap[float](cfg.samples)
  for i in 0 ..< (cfg.warmup + cfg.samples):
    markTreeForLayout(form)
    let ms = measureMs:
      layout(form)
    if i >= cfg.warmup:
      layoutSamples.add ms
  results.addResult("Layout pass (1,000 controls)", layoutSamples, 50.0)

  # 2. Headless paint pass (1,000 controls)
  form.show()
  var paintSamples = newSeqOfCap[float](cfg.samples)
  for i in 0 ..< (cfg.warmup + cfg.samples):
    form.invalidate()
    var painted = false
    let ms = measureMs:
      painted = form.paintIfDirty()
    if not painted:
      quit("Expected paintIfDirty() to paint the form", 2)
    if i >= cfg.warmup:
      paintSamples.add ms
  results.addResult("Headless paint pass (1,000 controls)", paintSamples, 250.0)

proc benchVirtualExtentIndex(cfg: BenchConfig, results: var seq[BenchResult]) =
  # 3. VirtualExtentIndex (10,000,000 logical items, 500 sparse measurements, 1,000 queries)
  var idx = initVirtualExtentIndex(10_000_000, 24'f32)
  for i in 0 ..< 500:
    let itemIdx = i * 19_993
    let ext = float32(16 + (i mod 7) * 8)
    idx.setMeasurement(itemIdx, ext)

  let vcfg = VirtualizationConfig(
    estimatedItemExtent: 24'f32,
    overscanBefore: 120'f32,
    overscanAfter: 120'f32,
    maxMaterializedItems: 128,
  )
  let total = idx.totalExtent
  var checksum = 0'u64

  var virtSamples = newSeqOfCap[float](cfg.samples)
  for s in 0 ..< (cfg.warmup + cfg.samples):
    let ms = measureMs:
      for q in 0 ..< 1_000:
        let frac = float32(q) / 1000.0'f32
        let offset = total * frac
        let plan = idx.planVirtualRange(
          VirtualViewport(offset: offset, extent: 600'f32),
          vcfg,
        )
        checksum += uint64(plan.visible.first + plan.items.len)
    if s >= cfg.warmup:
      virtSamples.add ms

  sinkU64 = checksum
  results.addResult(
    "VirtualExtentIndex (10M items, 500 sparse, 1k queries)",
    virtSamples,
    50.0,
  )

proc benchRasterSurface(cfg: BenchConfig, results: var seq[BenchResult],
                        renderDriverName: var string) =
  # 4. Existing RasterSurface dirty-rect updates (20,000 1px updates on 2048x2048 + syncTexture)
  let surf = createSurface(64, 64, PIXELFORMAT_RGBA32)
  doAssert surf != nil, sdlError()
  let renderer = createSoftwareRenderer(surf)
  doAssert renderer != nil, sdlError()
  defer:
    destroyRenderer(renderer)
    destroySurface(surf)

  renderDriverName = safeCStr(getRendererName(renderer))

  let raster = newRasterSurface(RasterSize, RasterSize, rgba(16, 24, 32, 255))
  defer:
    raster.releaseTexture()
  doAssert raster.syncTexture(renderer)

  var rasterSamples = newSeqOfCap[float](cfg.samples)
  for s in 0 ..< (cfg.warmup + cfg.samples):
    var synced = false
    let ms = measureMs:
      for i in 0 ..< 20_000:
        let x = (i * 73) and 2047
        let y = (i * 137 + (i shr 11)) and 2047
        let col = rgba((i + s) and 255, 120, 40, 255)
        raster.setPixel(x, y, col)
      synced = raster.syncTexture(renderer)
    if not synced:
      quit("Expected RasterSurface.syncTexture() to succeed", 2)
    if s >= cfg.warmup:
      rasterSamples.add ms

  results.addResult(
    "RasterSurface (20k 1px updates + syncTexture, 2048x2048)",
    rasterSamples,
    100.0,
  )

proc applyPartialDamage(s: RasterSurface, step: int, tileBuf: var seq[uint8]) =
  ## Mutates `PartialTileCount` strictly disjoint tiles with changing positions
  ## and per-pixel RGBA colors so dirty rects stay bounded (<= MaxDirtyRects).
  let maxOffset = PartialCellSize - PartialTileSize
  for tileIdx in 0 ..< PartialTileCount:
    let gx = tileIdx mod PartialGridDim
    let gy = tileIdx div PartialGridDim
    let ox = (step * 53 + tileIdx * 97) mod maxOffset
    let oy = (step * 71 + tileIdx * 113) mod maxOffset
    let dstX = gx * PartialCellSize + ox
    let dstY = gy * PartialCellSize + oy
    let baseR = (step * 41 + tileIdx * 37) and 255
    let baseG = (step * 67 + tileIdx * 53) and 255
    let baseB = (step * 89 + tileIdx * 71) and 255
    for ly in 0 ..< PartialTileSize:
      let rowOff = ly * PartialTileSize * 4
      let rowG = (baseG + ly * 3) and 255
      for lx in 0 ..< PartialTileSize:
        let o = rowOff + lx * 4
        tileBuf[o] = uint8((baseR + lx * 4) and 255)
        tileBuf[o + 1] = uint8(rowG)
        tileBuf[o + 2] = uint8((baseB + lx + ly) and 255)
        tileBuf[o + 3] = uint8(200 + ((step + tileIdx + lx + ly) and 55))
    s.blitRgba(dstX, dstY, PartialTileSize, PartialTileSize, tileBuf)

proc renderAndReadRgba(renderer: Renderer, s: RasterSurface): ptr Surface =
  discard setRenderDrawColor(renderer, 255, 0, 255, 255)
  discard renderClear(renderer)
  if not s.syncTexture(renderer):
    quit("Expected RasterSurface.syncTexture() to succeed during verification", 2)
  var sr = FRect(x: 0, y: 0, w: float32(s.width), h: float32(s.height))
  var dr = FRect(x: 0, y: 0, w: float32(s.width), h: float32(s.height))
  if not renderTexture(renderer, s.texture, addr sr, addr dr):
    quit("Expected renderTexture() to succeed during verification: " & $sdlError(), 2)
  let raw = renderReadPixels(renderer, nil)
  if raw == nil:
    quit("Expected renderReadPixels() to succeed during verification: " & $sdlError(), 2)
  result = convertSurface(raw, PIXELFORMAT_RGBA32)
  destroySurface(raw)
  if result == nil:
    quit("Expected convertSurface() to succeed during verification: " & $sdlError(), 2)

proc benchRasterPartialDamage(cfg: BenchConfig, results: var seq[BenchResult]) =
  # 5. Changing-color bounded partial damage (16 disjoint 64x64 tiles on 2048x2048).
  # Uses a single 2048x2048 target so correctness compares the exact partially
  # uploaded texture against a fresh full upload on the same renderer.
  doAssert PartialTileCount <= MaxDirtyRects
  let target = createSurface(RasterSize, RasterSize, PIXELFORMAT_RGBA32)
  doAssert target != nil, sdlError()
  let renderer = createSoftwareRenderer(target)
  doAssert renderer != nil, sdlError()
  defer:
    destroyRenderer(renderer)
    destroySurface(target)

  let bg = rgba(16, 24, 32, 255)
  let partial = newRasterSurface(RasterSize, RasterSize, bg)
  defer:
    partial.releaseTexture()
  doAssert partial.syncTexture(renderer)
  if partial.lastUploadCount != 1:
    quit("Expected initial full upload for partial-damage surface", 2)

  let totalSteps = cfg.warmup + cfg.samples
  var tileBuf = newSeq[uint8](PartialTileSize * PartialTileSize * 4)
  var samples = newSeqOfCap[float](cfg.samples)
  for step in 0 ..< totalSteps:
    var synced = false
    let ms = measureMs:
      applyPartialDamage(partial, step, tileBuf)
      synced = partial.syncTexture(renderer)
    if not synced:
      quit("Expected partial RasterSurface.syncTexture() to succeed", 2)
    if partial.lastUploadCount != PartialTileCount:
      quit("Expected " & $PartialTileCount & " partial uploads, got " &
        $partial.lastUploadCount, 2)
    if partial.hasDirtyRegions or partial.uploadedRevision != partial.revision:
      quit("Expected partial RasterSurface to be clean after syncTexture()", 2)
    if step >= cfg.warmup:
      samples.add ms

  results.addResult(
    "RasterSurface partial (16x64x64 changing + sync)",
    samples,
    0.0,
    hasBudget = false,
  )

  # Correctness check outside timing: compare rendered pixels of `partial`
  # against a fresh texture that receives a single full upload.
  let expectedTotalUploads = uint64(1 + totalSteps * PartialTileCount)
  if partial.totalUploadCount != expectedTotalUploads:
    quit("Expected totalUploadCount=" & $expectedTotalUploads & ", got " &
      $partial.totalUploadCount, 2)

  let partialImg = renderAndReadRgba(renderer, partial)
  defer:
    destroySurface(partialImg)
  if partial.lastUploadCount != 0:
    quit("Expected partial texture to stay clean (no recreation/re-upload) during readback", 2)

  # Force a full upload of the exact same CPU pixels, independently of the
  # dirty tracking being checked. Read back before presenting the target.
  partial.releaseTexture()
  let fullImg = renderAndReadRgba(renderer, partial)
  defer: destroySurface(fullImg)
  doAssert partial.lastUploadCount == 1
  for y in 0 ..< RasterSize:
    if not equalMem(addr partialImg.pixels[y * partialImg.pitch],
                    addr fullImg.pixels[y * fullImg.pitch], RasterSize * 4):
      quit("Partial upload differs from full redraw on row " & $y, 2)
  echo "Partial upload verified against a full redraw of ", RasterSize * RasterSize,
    " pixels (", PartialTileCount, " tiles per step)."

proc benchOklchMixing(cfg: BenchConfig, results: var seq[BenchResult]) =
  # 6. OKLCH color mixing (100,000 mixOklch calls)
  let a = hex"#3366cc"
  let b = hex"#ff8000"
  var checksum = 0'u64

  var oklchSamples = newSeqOfCap[float](cfg.samples)
  for s in 0 ..< (cfg.warmup + cfg.samples):
    let ms = measureMs:
      for i in 0 ..< 100_000:
        let t = float32(i and 1023) / 1023.0'f32
        let c = mixOklch(a, b, t)
        checksum += uint64(c.r) + uint64(c.g) + uint64(c.b)
    if s >= cfg.warmup:
      oklchSamples.add ms

  sinkU64 = checksum
  results.addResult("OKLCH color mixing (100,000 mixOklch calls)", oklchSamples, 150.0)

proc printTable(results: seq[BenchResult]) =
  let nameW = 56
  echo "| " & alignLeft("Benchmark", nameW) & " | " &
    align("Min (ms)", 9) & " | " &
    align("Median (ms)", 11) & " | " &
    align("P95 (ms)", 9) & " | " &
    align("Max (ms)", 9) & " | " &
    align("Budget (ms)", 11) & " | " &
    alignLeft("Status", 6) & " |"
  echo "| " & repeat('-', nameW) & " | " &
    repeat('-', 9) & " | " &
    repeat('-', 11) & " | " &
    repeat('-', 9) & " | " &
    repeat('-', 9) & " | " &
    repeat('-', 11) & " | " &
    repeat('-', 6) & " |"
  for r in results:
    let status = if not r.hasBudget: "INFO"
                 elif r.passed: "PASS"
                 else: "FAIL"
    let minStr = formatFloat(r.stats.minMs, ffDecimal, 3)
    let medStr = formatFloat(r.stats.medianMs, ffDecimal, 3)
    let p95Str = formatFloat(r.stats.p95Ms, ffDecimal, 3)
    let maxStr = formatFloat(r.stats.maxMs, ffDecimal, 3)
    let bStr = if r.hasBudget: formatFloat(r.budgetMs, ffDecimal, 1) else: "-"
    echo "| " & alignLeft(r.name, nameW) & " | " &
      align(minStr, 9) & " | " &
      align(medStr, 11) & " | " &
      align(p95Str, 9) & " | " &
      align(maxStr, 9) & " | " &
      align(bStr, 11) & " | " &
      alignLeft(status, 6) & " |"

proc parseConfig(): BenchConfig =
  result = BenchConfig(
    checkMode: false,
    warmup: DefaultWarmup,
    samples: DefaultSamples,
  )
  for arg in commandLineParams():
    if arg == "--check":
      result.checkMode = true
    elif arg.startsWith("--warmup="):
      let val = arg.substr("--warmup=".len)
      try:
        result.warmup = parseInt(val)
      except ValueError:
        quit("Invalid --warmup value: " & val, 2)
      if result.warmup < 0:
        quit("Expected --warmup >= 0, got " & $result.warmup, 2)
    elif arg.startsWith("--samples="):
      let val = arg.substr("--samples=".len)
      try:
        result.samples = parseInt(val)
      except ValueError:
        quit("Invalid --samples value: " & val, 2)
      if result.samples < 1:
        quit("Expected --samples >= 1, got " & $result.samples, 2)
    elif arg == "--help" or arg == "-h":
      echo "Usage: bench [--check] [--warmup=N] [--samples=N]"
      quit(0)
    else:
      quit("Unknown argument: " & arg, 2)

proc main() =
  let cfg = parseConfig()

  if getEnv("SDL_VIDEO_DRIVER").len == 0:
    putEnv("SDL_VIDEO_DRIVER", "offscreen")
  if getEnv("SDL_RENDER_DRIVER").len == 0:
    putEnv("SDL_RENDER_DRIVER", "software")

  let clockMinDeltaNs = calibrateClockMinDeltaNs()

  Application.init()
  defer: Application.shutdown()
  Application.forceScale = 1

  var results: seq[BenchResult] = @[]
  var activeRenderDriver = "unknown"

  benchLayoutAndPaint(cfg, results)
  benchVirtualExtentIndex(cfg, results)
  benchRasterSurface(cfg, results, activeRenderDriver)
  benchRasterPartialDamage(cfg, results)
  benchOklchMixing(cfg, results)

  echo hostOS, "/", hostCPU, ", CPUs ", countProcessors(), ", Nim ", NimVersion,
    " (", currentBuildMode(), "), SDL ", safeCStr(getCurrentVideoDriver()),
    ", raster renderer ", activeRenderDriver
  echo "Warmups ", cfg.warmup, ", samples ", cfg.samples,
    ", minimum clock delta ", clockMinDeltaNs, " ns. Budgets use the median."
  printTable(results)

  if cfg.checkMode:
    for r in results:
      if r.hasBudget and not r.passed:
        quit(1)

main()
