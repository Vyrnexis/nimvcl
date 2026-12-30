## `RenderContext`: everything that is bound to one renderer.
##
## Ownership rules:
##  * User-visible values (`FontSpec`, `Image`, `Color`) hold no renderer-bound
##    SDL handles.
##  * The context borrows the `Renderer` and owns the TTF text engine plus
##    caches of fonts, texts and textures. It is created and closed on the UI
##    thread, and `close` MUST run before the renderer is destroyed.
##  * Destruction frees no SDL handle; in debug builds a guard field asserts
##    that `close` ran (the managed fields are freed normally).
##
## Cache entries record the frame they were last used in; `endFrame` (through
## `sweep`) destroys the ones idle for more than `maxIdleFrames` frames.

import std/assertions
import std/[tables, math, algorithm, hashes]
import sdl3, sdl3_ttf
import ./font, ./image, ./aa, ./path

const
  ResolvedSlots = 32              ## direct-mapped memo of font resolutions
  DefaultMaxIdleFrames* = 120     ## frames an unused cache entry survives
  SweepEvery = 8                  ## frames between idle sweeps (at most half the idle window)
  DefaultTextCacheCap* = 2048     ## hard limit on cached text objects

type
  ## `align` is the wrap alignment: a property of the rasterised font handle
  ## in SDL_ttf (changing it relayouts every text using that font), so wrapped
  ## centred/right text gets its own handle.
  ## `path` is an id into `RenderContext.paths`: keys are plain numbers, so
  ## building and hashing one allocates nothing.
  FontKey = tuple[path: int32, px64: int32, style: uint32, align: uint8]
  TextKey = tuple[text: string, font: FontKey, wrapPx: int32]

  FontEntry = object
    font: Font
    fallbacks: seq[Font]
    fallbacksOpen: bool           # the global fallback fonts were tried
    textRefs: int
    lastUsed: int

  ResolvedKey = object
    ## Memo of `resolveFont` for one (family, size, style): what the font key
    ## needs, without the wrap alignment.
    used: bool
    family: string
    size: float32
    style: set[FontStyle]
    path: int32
    px64: int32
    ttfStyle: uint32

  TextEntry = object
    text: ptr Text
    lastUsed: int

  TexEntry = object
    tex: Texture
    generation: uint32
    lastUsed: int

  CloseGuard = object
    ## Scalar-only debug guard with its own `=destroy`, so that the enclosing
    ## object keeps its generated destructor (a custom `=destroy` on an object
    ## replaces the destruction of its managed fields: tables, strings, seqs).
    live: bool                    # a renderer is attached and `close` not yet run

  RenderContextObj = object
    guard: CloseGuard
    renderer: Renderer
    engine: TextEngine
    scale: float32
    frame: int
    closed: bool
    epoch: int                    # font registry epoch the caches were built for
    fontClient: int               # id for font.registerFontClient
    fonts: Table[FontKey, FontEntry]
    paths: seq[string]            # font files seen; FontKey.path indexes it
    pathIds: Table[string, int32]
    resolved: array[ResolvedSlots, ResolvedKey]
    texts: Table[TextKey, TextEntry]
    textures: Table[uint64, TexEntry]
    maxIdleFrames*: int
    textCacheCap*: int
    geo*: GeoBuf                  # reusable vertex buffers for the Canvas
    raster*: Rasterizer           # the same for its paths
    scratch: Texture              # where `drawPixels` puts them
    scratchW, scratchH: cint
    scratchUsed: int

  RenderContext* = ref RenderContextObj

  FontMetrics* = object
    ## Logical pixels.
    ascent*, descent*, lineHeight*: float32

proc `=destroy`(g: CloseGuard) =
  when not defined(release) and not defined(danger):
    doAssert not g.live,
      "RenderContext was not closed before being freed: call close() on the UI thread"

proc `=copy`(a: var CloseGuard, b: CloseGuard) {.error.}
proc `=dup`(b: CloseGuard): CloseGuard {.error.}

func quantiseScale(s: float32): float32 =
  ## Scales are kept in steps of 1/64 (the font cache key resolution), so tiny
  ## differences (from rounding window sizes) never flush the caches.
  max(round(s * 64) / 64, 1'f32 / 64)

proc newRenderContext*(renderer: Renderer, scale: float32 = 1): RenderContext =
  ## Creates a context for `renderer` (borrowed, not owned). Needs SDL_ttf
  ## initialised. Raises `IOError` if the text engine cannot be created.
  let eng = createRendererTextEngine(renderer)
  if eng == nil:
    raise newException(IOError, "createRendererTextEngine: " & $getError())
  let epoch = fontRegistryEpoch()
  RenderContext(guard: CloseGuard(live: renderer != nil), renderer: renderer, engine: eng, scale: quantiseScale(scale),
                maxIdleFrames: DefaultMaxIdleFrames,
                textCacheCap: DefaultTextCacheCap, epoch: epoch,
                fontClient: registerFontClient(epoch))

func renderer*(ctx: RenderContext): Renderer = ctx.renderer
func scale*(ctx: RenderContext): float32 = ctx.scale
func frameCount*(ctx: RenderContext): int = ctx.frame   # not `frame`: that is the frame macro
func isClosed*(ctx: RenderContext): bool = ctx.closed

func fontCount*(ctx: RenderContext): int = ctx.fonts.len
  ## Number of cached rasterised fonts (for tests and diagnostics).
func textCount*(ctx: RenderContext): int = ctx.texts.len
  ## Number of cached text objects.
func textureCount*(ctx: RenderContext): int = ctx.textures.len
  ## Number of cached textures.

proc destroyTexts(ctx: RenderContext) =
  for k, e in ctx.texts.pairs:
    if e.text != nil: destroyText(e.text)
  ctx.texts.clear()
  for _, e in ctx.fonts.mpairs: e.textRefs = 0

proc destroyFontEntry(e: FontEntry) =
  # closing the primary font detaches its fallbacks; they are closed after it
  if e.font != nil: closeFont(e.font)
  for f in e.fallbacks: closeFont(f)

proc destroyFonts(ctx: RenderContext) =
  for _, e in ctx.fonts.pairs: destroyFontEntry(e)
  ctx.fonts.clear()

proc destroyTextures(ctx: RenderContext) =
  for _, e in ctx.textures.pairs:
    if e.tex != nil: destroyTexture(e.tex)
  ctx.textures.clear()

proc dropScratch(ctx: RenderContext) =
  if ctx.scratch != nil: destroyTexture(ctx.scratch)
  ctx.scratch = nil
  ctx.scratchW = 0
  ctx.scratchH = 0

var deviceResetHooks: seq[proc(r: Renderer) {.nimcall.}]

proc addDeviceResetHook*(hook: proc(r: Renderer) {.nimcall.}) =
  ## Registers a UI-thread callback invoked when a renderer's textures are
  ## invalidated (device reset or loss), so external texture caches (such as
  ## `RasterSurface`) release stale textures bound to that renderer.
  if hook != nil and hook notin deviceResetHooks:
    deviceResetHooks.add hook

proc notifyDeviceReset*(renderer: Renderer) =
  ## Runs all registered device-reset hooks for `renderer`.
  for h in deviceResetHooks:
    h(renderer)

proc ensureTextEngine(ctx: RenderContext) =
  if ctx.engine != nil: return
  ctx.engine = createRendererTextEngine(ctx.renderer)
  if ctx.engine == nil:
    raise newException(IOError, "createRendererTextEngine: " & $getError())

proc resetDevice*(ctx: RenderContext) =
  ## Drops every GPU texture bound to `ctx.renderer` (cached image textures,
  ## streaming scratch texture, shaped text objects and the SDL_ttf renderer
  ## text engine with its internal glyph atlases) and notifies external caches
  ## after `SDL_EVENT_RENDER_DEVICE_RESET`. CPU-side font handles are kept;
  ## GPU resources are recreated lazily on the next draw.
  if ctx == nil or ctx.closed: return
  ctx.destroyTexts()
  if ctx.engine != nil:
    destroyRendererTextEngine(ctx.engine)
    ctx.engine = nil
  ctx.destroyTextures()
  ctx.dropScratch()
  if ctx.renderer != nil:
    notifyDeviceReset(ctx.renderer)
    ctx.engine = createRendererTextEngine(ctx.renderer)

proc flushFontCaches(ctx: RenderContext) =
  ctx.destroyTexts()      # texts first: they reference the fonts
  ctx.destroyFonts()
  for r in ctx.resolved.mitems: r.used = false   # file choices and sizes changed

proc setScale*(ctx: RenderContext, s: float32) =
  ## Changes the display scale. Fonts are rasterised at `size * scale`, so on a
  ## change the font and text caches are destroyed (textures are kept). The
  ## scale is quantised to 1/64 before it is compared.
  let s = quantiseScale(s)
  if s != ctx.scale:
    ctx.scale = s
    ctx.flushFontCaches()

proc close*(ctx: RenderContext) =
  ## Destroys every cached SDL handle (texts, engine, fonts, textures) in that
  ## order. Idempotent. Must run on the UI thread before the renderer dies.
  if ctx.closed: return
  ctx.destroyTexts()
  if ctx.engine != nil:
    destroyRendererTextEngine(ctx.engine)
    ctx.engine = nil
  ctx.destroyFonts()
  ctx.destroyTextures()
  ctx.dropScratch()
  dropFontClient(ctx.fontClient)
  ctx.closed = true
  ctx.guard.live = false

proc destroy*(ctx: RenderContext) = ctx.close()

proc checkOpen(ctx: RenderContext) =
  doAssert not ctx.closed, "RenderContext used after close()"

proc beginFrameTick*(ctx: RenderContext) =
  ## Advances the frame counter (called by `beginFrame`). This is the only place
  ## where the caches are flushed after the font registry changed (families or
  ## fallbacks): never mid-frame, where text pointers are still in use.
  ctx.checkOpen()
  let e = fontRegistryEpoch()
  if e != ctx.epoch:
    ctx.epoch = e
    ctx.flushFontCaches()
    updateFontClient(ctx.fontClient, e)
  inc ctx.frame

# ------------------------------------------------------------------- fonts

proc pathId(ctx: RenderContext, path: string): int32 =
  ctx.pathIds.withValue(path, id): return id[]
  result = int32(ctx.paths.len)
  ctx.paths.add path
  ctx.pathIds[path] = result

proc fontKey(ctx: RenderContext, spec: FontSpec, align = 0'u8): FontKey =
  let size = if spec.size <= 0: DefaultFontSize else: spec.size
  let slot = int(cast[uint](hash(spec.family) !& hash(size) !& hash(spec.style)) mod
                 ResolvedSlots)
  let m = addr ctx.resolved[slot]
  if not (m.used and m.size == size and m.style == spec.style and
          m.family == spec.family):
    let r = resolveFont(spec)
    m.used = true
    m.family = spec.family
    m.size = size
    m.style = spec.style
    m.path = ctx.pathId(r.path)
    m.px64 = max(int32(round(size * ctx.scale * 64)), 1)     # 0 cannot be opened
    m.ttfStyle = r.ttfStyle
  (m.path, m.px64, m.ttfStyle, align)

proc openFontAt(path: string, px: float32): Font =
  let (data, len) = embeddedFontData(path)
  if data != nil:   # static memory; the IO is closed with the font, the bytes stay
    let io = ioFromConstMem(data, csize_t(len))
    if io == nil: return nil
    result = openFontIO(io, true, px)
  else:
    result = openFont(path.cstring, px)

proc openEntry(ctx: RenderContext, key: FontKey): FontEntry =
  let px = key.px64.float32 / 64
  let path = ctx.paths[key.path]
  var f = openFontAt(path, px)
  if f == nil:   # an unreadable file (a system font SDL_ttf cannot open): use the bundled sans
    let alt = resolveFont(font()).path
    if alt != path: f = openFontAt(alt, px)
  if f == nil:
    raise newException(IOError, "openFont " & path & ": " & $getError())
  setFontHinting(f, hintingLight)
  setFontStyle(f, key.style)
  setFontWrapAlignment(f, HorizontalAlignment(key.align))
  result.font = f

proc openFallbacks(e: var FontEntry, key: FontKey) =
  ## Attaches the global fallback fonts (symbols, CJK, ...). SDL_ttf needs them
  ## before it shapes a glyph the primary font lacks. They can be large files,
  ## so this only runs for text outside ASCII (see `fontFor`).
  e.fallbacksOpen = true
  let px = key.px64.float32 / 64
  for p in fallbackFontFiles():
    let fb = openFont(p.cstring, px)
    if fb == nil: continue       # e.g. a bitmap font that cannot take this size
    setFontStyle(fb, key.style)
    if addFallbackFont(e.font, fb): e.fallbacks.add fb
    else: closeFont(fb)

func needsFallbacks(text: string): bool =
  ## The text has characters the primary (Latin) font may lack.
  for ch in text:
    if ch >= '\x80': return true

proc fontFor(ctx: RenderContext, key: FontKey, text = ""): Font =
  ## The cached font for `key`, opened on first use. Pass the text that is about
  ## to be shaped or measured so the fallback fonts are attached when needed.
  var e: ptr FontEntry
  ctx.fonts.withValue(key, found): e = found
  if e == nil:
    ctx.fonts[key] = ctx.openEntry(key)
    ctx.fonts.withValue(key, found): e = found
  e.lastUsed = ctx.frame
  if not e.fallbacksOpen and text.needsFallbacks: e[].openFallbacks(key)
  e.font

proc fontMetrics*(ctx: RenderContext, spec: FontSpec): FontMetrics =
  ## Ascent, descent (positive) and line height in logical pixels.
  ctx.checkOpen()
  let f = ctx.fontFor(ctx.fontKey(spec))
  let s = ctx.scale
  FontMetrics(ascent: getFontAscent(f).float32 / s,
              descent: abs(getFontDescent(f).float32) / s,
              lineHeight: getFontHeight(f).float32 / s)

# ------------------------------------------------------------------- texts

proc getText*(ctx: RenderContext, str: string, spec: FontSpec, wrapPx = 0,
              align: HorizontalAlignment = horizontalAlignLeft): ptr Text =
  ## Cached shaped text for (string, font, wrap width in DEVICE px). `align`
  ## aligns the lines of a wrapped paragraph (ignored when `wrapPx` is 0). The
  ## pointer stays valid until the next `sweep`, `setScale` or `close`; do not
  ## keep it across frames.
  ctx.checkOpen()
  ctx.ensureTextEngine()
  let al = if wrapPx > 0: uint8(ord(align)) else: 0'u8
  let fk = ctx.fontKey(spec, al)
  let key: TextKey = (str, fk, int32(max(wrapPx, 0)))
  ctx.texts.withValue(key, e):
    # the font stays alive (the text holds a ref) and its fallbacks were
    # attached when this text was shaped
    e.lastUsed = ctx.frame
    return e.text
  let f = ctx.fontFor(fk, str)
  let t = createText(ctx.engine, f, str.cstring, str.len.csize_t)
  if t == nil:
    raise newException(IOError, "createText: " & $getError())
  if wrapPx > 0: discard setTextWrapWidth(t, wrapPx.cint)
  ctx.texts[key] = TextEntry(text: t, lastUsed: ctx.frame)
  ctx.fonts.withValue(fk, v): inc v.textRefs
  t

proc measureDevice*(ctx: RenderContext, str: string, spec: FontSpec,
                    wrapPx = 0, align: HorizontalAlignment = horizontalAlignLeft
                   ): tuple[w, h: float32] =
  ## Text size in device pixels (height of an empty string is one line). Pass
  ## the `align` the text is drawn with: the shaped text is then shared.
  ctx.checkOpen()
  if str.len == 0:
    let f = ctx.fontFor(ctx.fontKey(spec))
    return (0'f32, getFontHeight(f).float32)
  let t = ctx.getText(str, spec, wrapPx, align)
  var w, h: cint
  discard getTextSize(t, w, h)
  (w.float32, h.float32)

proc measureWidthDevice*(ctx: RenderContext, str: string, spec: FontSpec): float32 =
  ## Width of a single line of text in device pixels, without creating a
  ## cached text object. Use it for bulk measuring (e.g. sweeping every line
  ## of a big document); `measureDevice` is cheaper for text that is drawn.
  ctx.checkOpen()
  if str.len == 0: return 0
  let f = ctx.fontFor(ctx.fontKey(spec), str)
  var mw: cint
  var ml: csize_t
  if not measureString(f, str.cstring, str.len.csize_t, 0, mw, ml):
    return ctx.measureDevice(str, spec).w
  mw.float32

proc fitPrefix*(ctx: RenderContext, str: string, spec: FontSpec,
                maxPx: float32): int =
  ## Number of leading bytes of `str` that fit in `maxPx` device pixels.
  ctx.checkOpen()
  if maxPx < 1: return 0        # SDL_ttf treats a width of 0 as unlimited
  let f = ctx.fontFor(ctx.fontKey(spec), str)
  var mw: cint
  var ml: csize_t
  if not measureString(f, str.cstring, str.len.csize_t, cint(max(maxPx, 0)), mw, ml):
    return 0
  ml.int

# whole-cache sweeping helpers (the font a text uses is looked up by key)
proc sweep*(ctx: RenderContext) =
  ## Destroys cache entries unused for more than `maxIdleFrames` frames and
  ## trims the text cache to `textCacheCap`. Entries used this frame are kept.
  ctx.checkOpen()
  let limit = ctx.frame - ctx.maxIdleFrames
  # texts first (they reference fonts)
  var dead: seq[TextKey]
  for k, e in ctx.texts.pairs:
    if e.lastUsed < limit: dead.add k
  if ctx.texts.len - dead.len > ctx.textCacheCap:
    # over the cap: evict least recently used, never the current frame's
    var live: seq[(int, TextKey)]
    for k, e in ctx.texts.pairs:
      if e.lastUsed >= limit and e.lastUsed < ctx.frame: live.add (e.lastUsed, k)
    live.sort(proc (a, b: (int, TextKey)): int = cmp(a[0], b[0]))
    var excess = ctx.texts.len - dead.len - (ctx.textCacheCap * 3 div 4)
    for (_, k) in live:
      if excess <= 0: break
      dead.add k
      dec excess
  for k in dead:
    var e: TextEntry
    if ctx.texts.pop(k, e):
      destroyText(e.text)
      ctx.fonts.withValue(k.font, v): dec v.textRefs
  var deadFonts: seq[FontKey]
  for k, e in ctx.fonts.pairs:
    if e.lastUsed < limit and e.textRefs <= 0: deadFonts.add k
  for k in deadFonts:
    var e: FontEntry
    if ctx.fonts.pop(k, e): destroyFontEntry(e)
  var deadTex: seq[uint64]
  for k, e in ctx.textures.pairs:
    if e.lastUsed < limit: deadTex.add k
  for k in deadTex:
    var e: TexEntry
    if ctx.textures.pop(k, e): destroyTexture(e.tex)
  if ctx.scratchUsed < limit:
    ctx.dropScratch()
    reset ctx.raster

proc sweepIdle*(ctx: RenderContext) =
  ## `sweep` once every few frames (walking every cache entry each frame costs
  ## more than the entries it frees), and at once when the text cache is over
  ## its cap.
  let every = max(1, min(SweepEvery, ctx.maxIdleFrames div 2))
  if ctx.frame mod every == 0 or ctx.texts.len > ctx.textCacheCap: ctx.sweep()

# ---------------------------------------------------------------- textures

proc textureFor*(ctx: RenderContext, img: Image): Texture =
  ## Texture for `img`, created on first use and re-uploaded when the image's
  ## generation changed.
  ctx.checkOpen()
  let surf = img.surface
  ctx.textures.withValue(img.id, e):
    if e.generation != img.generation:
      # SDL can choose a different texture format when importing a surface.
      # Raw updates, unlike the initial import, do not convert the pixels.
      let format = getNumberProperty(getTextureProperties(e.tex),
                                     PROP_TEXTURE_FORMAT_NUMBER, 0)
      let upload = if format == ord(surf.format): surf
                   else: convertSurface(surf, cast[PixelFormat](uint32(format)))
      if upload != nil:
        if updateTexture(e.tex, nil, cast[ptr uint8](upload.pixels), upload.pitch):
          e.generation = img.generation
        if upload != surf: destroySurface(upload)
    e.lastUsed = ctx.frame
    return e.tex
  let t = createTextureFromSurface(ctx.renderer, surf)
  if t == nil:
    raise newException(IOError, "createTextureFromSurface: " & $getError())
  discard setTextureScaleMode(t, SCALEMODE_LINEAR)
  ctx.textures[img.id] = TexEntry(tex: t, generation: img.generation,
                                  lastUsed: ctx.frame)
  t

proc drawPixels*(ctx: RenderContext, pixels: seq[uint8], x, y, w, h: int) =
  ## Draws `w` x `h` RGBA pixels at a place in the target, one to one. All calls
  ## share one texture: SDL draws what is waiting before it is written again.
  ## Empty rectangles, unrepresentable pitches and short buffers draw nothing.
  ctx.checkOpen()
  if w <= 0 or h <= 0 or w > high(cint) div 4 or h > high(cint): return
  # SDL reads a full rectangle. Divide before multiplying to avoid overflow.
  if h > pixels.len div (w * 4): return
  let (cw, ch) = (cint(w), cint(h))
  if ctx.scratch == nil or ctx.scratchW < cw or ctx.scratchH < ch:
    let (tw, th) = (max(ctx.scratchW, cw), max(ctx.scratchH, ch))
    ctx.dropScratch()
    ctx.scratch = createTexture(ctx.renderer, PIXELFORMAT_RGBA32, TEXTUREACCESS_STREAMING,
                                tw, th)
    if ctx.scratch == nil:
      raise newException(IOError, "createTexture: " & $getError())
    ctx.scratchW = tw
    ctx.scratchH = th
    discard setTextureBlendMode(ctx.scratch, BLENDMODE_BLEND)
    discard setTextureScaleMode(ctx.scratch, SCALEMODE_NEAREST)
  ctx.scratchUsed = ctx.frame
  var area = Rect(x: 0, y: 0, w: cw, h: ch)
  if not updateTexture(ctx.scratch, addr area, unsafeAddr pixels[0], cw * 4): return
  var src = FRect(x: 0, y: 0, w: float32(w), h: float32(h))
  var dst = FRect(x: float32(x), y: float32(y), w: float32(w), h: float32(h))
  discard renderTexture(ctx.renderer, ctx.scratch, addr src, addr dst)

proc textSurface*(ctx: RenderContext, str: string, spec: FontSpec, color: sdl3.Color,
                  wrapPx = 0, align: HorizontalAlignment = horizontalAlignLeft): ptr Surface =
  ## The text as pixels (`PIXELFORMAT_ARGB8888`), for drawing it turned; the
  ## caller destroys them. Nil when there is nothing to see.
  ctx.checkOpen()
  let f = ctx.fontFor(ctx.fontKey(spec, uint8(ord(align))), str)
  result = renderTextBlendedWrapped(f, str.cstring, str.len.csize_t, color, wrapPx.cint)
  if result != nil and result.format != PIXELFORMAT_ARGB8888:
    let conv = convertSurface(result, PIXELFORMAT_ARGB8888)
    destroySurface(result)
    result = conv

type FontFileInfo* = object
  ## What a font file says about itself.
  family*: string             ## "" when the file cannot be read as a font
  style*: set[FontStyle]      ## fsBold / fsItalic of the face

proc fontFileInfo*(path: string): FontFileInfo =
  ## Family name and bold/italic flags of a TTF/OTF file (SDL_ttf). Initialises
  ## SDL_ttf for the call when the application has not done so yet.
  let wasInit = wasInit() > 0
  if not wasInit and not sdl3_ttf.init(): return
  let f = openFont(path.cstring, 16)
  if f != nil:
    let n = getFontFamilyName(f)
    if n != nil: result.family = $n
    let st = getFontStyle(f)
    if (st and 0x01'u32) != 0: result.style.incl fsBold
    if (st and 0x02'u32) != 0: result.style.incl fsItalic
    closeFont(f)
  if not wasInit: sdl3_ttf.quit()
