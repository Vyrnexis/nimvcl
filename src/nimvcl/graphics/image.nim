## CPU-side images.
##
## An `Image` owns an SDL surface (RGBA32 pixels in system memory). Surfaces are
## not bound to a renderer, so an `Image` can be freed by the GC at any time.
## The GPU texture is created lazily by the `RenderContext` that draws it and
## re-uploaded when `generation` changes.

import std/[assertions, os, strutils]
import std/atomics
import sdl3 except Color
import sdl3_image
import ./color
import ../private/safefile

type
  ImageError* = object of CatchableError

  ImageObj = object
    surface: ptr Surface
    id: uint64
    generation: uint32
    fSource: string

  Image* = ref ImageObj
    ## Pixel image. `width`/`height` are in pixels (not logical units).

  ImageFormat* = enum ifPng, ifJpeg, ifBmp

var nextImageId: Atomic[uint64]   # images may be loaded on worker threads

proc `=destroy`(x: ImageObj) =
  if x.surface != nil: destroySurface(x.surface)
  `=destroy`(x.fSource)       # a custom `=destroy` replaces the generated field cleanup

proc `=copy`(a: var ImageObj, b: ImageObj) {.error.}

proc wrap(surf: ptr Surface, what: string): Image =
  if surf == nil:
    raise newException(ImageError, what & ": " & $getError())
  var s = surf
  if s.format != PIXELFORMAT_RGBA32:
    let conv = convertSurface(s, PIXELFORMAT_RGBA32)
    destroySurface(s)
    if conv == nil:
      raise newException(ImageError, what & ": " & $getError())
    s = conv
  Image(surface: s, id: nextImageId.fetchAdd(1'u64) + 1, generation: 0)

func source*(img: Image): string = img.fSource
  ## Where the image came from: the path it was loaded with (`loadImage`), or
  ## the project-relative path a form file stores for it ("" for an image made
  ## in memory). The form file writer saves this path for `picture` properties.

proc `source=`*(img: Image, v: string) = img.fSource = v

proc loadImage*(path: string): Image =
  ## Loads PNG, JPEG, BMP, ... through SDL_image. Raises `ImageError`. The
  ## image's `source` is `path`.
  result = wrap(sdl3_image.load(path.cstring), "loadImage " & path)
  result.source = path

proc imageFromMemory*(data: openArray[byte]): Image =
  ## Decodes an encoded image held in memory. Raises `ImageError`.
  if data.len == 0: raise newException(ImageError, "imageFromMemory: empty data")
  let io = ioFromConstMem(unsafeAddr data[0], data.len.csize_t)
  wrap(sdl3_image.loadIO(io, true), "imageFromMemory")

proc imageFromMemory*(data: string, source = ""): Image =
  ## Decodes the bytes of an encoded image file held in a string (what
  ## `staticRead` returns) and records `source` (see `source`).
  if data.len == 0: raise newException(ImageError, "imageFromMemory: empty data")
  let io = ioFromConstMem(unsafeAddr data[0], data.len.csize_t)
  result = wrap(sdl3_image.loadIO(io, true), "imageFromMemory " & source)
  result.source = source

proc newImage*(width, height: int, fill = Color()): Image =
  ## Blank image (transparent by default).
  if width <= 0 or height <= 0:
    raise newException(ImageError, "newImage: width and height must be positive")
  let surf = createSurface(width.cint, height.cint, PIXELFORMAT_RGBA32)
  result = wrap(surf, "newImage")
  if fill != Color():
    for y in 0 ..< height:
      for x in 0 ..< width:
        let o = y * surf.pitch + x * 4
        surf.pixels[o] = fill.r
        surf.pixels[o + 1] = fill.g
        surf.pixels[o + 2] = fill.b
        surf.pixels[o + 3] = fill.a
  else:
    for y in 0 ..< height:
      zeroMem(addr surf.pixels[y * surf.pitch], width * 4)

proc imageFromRgba*(width, height: int, pixels: openArray[uint8]): Image =
  ## Copies tightly packed RGBA bytes (R, G, B, A order, `width*height*4`).
  if width <= 0 or height <= 0:
    raise newException(ImageError, "imageFromRgba: width and height must be positive")
  if pixels.len div 4 < width or (pixels.len div 4) div width < height:
    raise newException(ImageError, "imageFromRgba: not enough pixel data")
  result = newImage(width, height)
  let surf = result.surface
  for y in 0 ..< height:
    copyMem(addr surf.pixels[y * surf.pitch], unsafeAddr pixels[y * width * 4], width * 4)

func width*(img: Image): int = img.surface.w.int
func height*(img: Image): int = img.surface.h.int
func id*(img: Image): uint64 = img.id
  ## Unique id, used as the texture cache key.
func generation*(img: Image): uint32 = img.generation
  ## Bumped by every pixel change; caches re-upload when it differs.

proc surface*(img: Image): ptr Surface = img.surface
  ## The backing surface (for the graphics layer).

proc touch*(img: Image) =
  ## Call after writing pixels directly, so textures are re-uploaded.
  inc img.generation

proc getPixel*(img: Image, x, y: int): Color =
  doAssert x in 0 ..< img.width and y in 0 ..< img.height
  let o = y * img.surface.pitch + x * 4
  let p = img.surface.pixels
  Color(r: p[o], g: p[o + 1], b: p[o + 2], a: p[o + 3])

proc setPixel*(img: Image, x, y: int, c: Color) =
  ## Writes one pixel and bumps the generation.
  doAssert x in 0 ..< img.width and y in 0 ..< img.height
  let o = y * img.surface.pitch + x * 4
  let p = img.surface.pixels
  p[o] = c.r
  p[o + 1] = c.g
  p[o + 2] = c.b
  p[o + 3] = c.a
  inc img.generation

proc premultiply*(surf: ptr Surface) =
  ## Multiplies the colours of RGBA pixels by their alpha (for the graphics layer).
  let p = surf.pixels
  for y in 0 ..< surf.h.int:
    for x in 0 ..< surf.w.int:
      let o = y * surf.pitch.int + x * 4
      let a = p[o + 3].int
      for c in 0 .. 2:
        p[o + c] = uint8((p[o + c].int * a + 127) div 255)

proc unpremultiply*(surf: ptr Surface) =
  ## Undoes `premultiply`.
  let p = surf.pixels
  for y in 0 ..< surf.h.int:
    for x in 0 ..< surf.w.int:
      let o = y * surf.pitch.int + x * 4
      let a = p[o + 3].int
      if a > 0:
        for c in 0 .. 2:
          p[o + c] = uint8(min((p[o + c].int * 255 + a div 2) div a, 255))

proc scaledImage*(img: Image, maxDim: int): Image =
  ## Smoothly downscales `img` to fit within `maxDim` x `maxDim` pixels, keeping
  ## the aspect ratio. Returns `img` itself when it already fits (or when
  ## `maxDim` < 1). The size is halved repeatedly before the final step, so large
  ## icons do not alias when drawn small. Raises `ImageError`.
  if img == nil or maxDim < 1 or (img.width <= maxDim and img.height <= maxDim):
    return img
  let edge = max(img.width, img.height)
  let tw = max(img.width * maxDim div edge, 1).cint
  let th = max(img.height * maxDim div edge, 1).cint

  var cur = convertSurface(img.surface, PIXELFORMAT_RGBA32)    # private copy
  if cur == nil:
    raise newException(ImageError, "scaledImage: " & $getError())
  # Filter premultiplied colors, so transparent pixels do not darken the edges.
  premultiply(cur)

  template resize(w, h: cint) =
    let next = scaleSurface(cur, w, h, SCALEMODE_LINEAR)
    destroySurface(cur)
    if next == nil:
      raise newException(ImageError, "scaledImage: " & $getError())
    cur = next

  while cur.w div 2 >= tw and cur.h div 2 >= th:
    resize(cur.w div 2, cur.h div 2)
  resize(tw, th)
  unpremultiply(cur)
  result = wrap(cur, "scaledImage")
  result.source = img.source

proc loadImageScaled*(path: string, maxDim: int): Image =
  ## `loadImage` followed by `scaledImage`. The image's `source` is `path`.
  scaledImage(loadImage(path), maxDim)

proc copy*(img: Image): Image =
  ## An image of its own with the same pixels and `source`.
  result = wrap(duplicateSurface(img.surface), "copy")
  result.source = img.source

proc flattened*(img: Image, background = Color(r: 255, g: 255, b: 255, a: 255)): Image =
  ## A copy without transparency, drawn on `background`.
  result = newImage(img.width, img.height, background)
  if not blitSurface(img.surface, nil, result.surface, nil):
    raise newException(ImageError, "flattened: " & $getError())

func isOpaque(img: Image): bool =
  for y in 0 ..< img.height:
    for x in 0 ..< img.width:
      if img.surface.pixels[y * img.surface.pitch.int + x * 4 + 3] < 255: return false
  result = true

proc saveBitmap(img: Image, io: IOStream): bool =
  ## 24 bits per pixel without transparency: the form every program reads.
  if not img.isOpaque: return sdl3.saveBMP_IO(img.surface, io, false)
  let plain = convertSurface(img.surface, PIXELFORMAT_BGR24)
  if plain == nil: return false
  defer: destroySurface(plain)
  result = sdl3.saveBMP_IO(plain, io, false)

proc written(io: IOStream): string =
  ## What was written to a memory stream. Raises `ImageError`.
  let size = getIOSize(io)
  if size <= 0 or seekIO(io, 0, IO_SEEK_SET) != 0:
    raise newException(ImageError, "encode: " & $getError())
  result = newString(int(size))
  if readIO(io, addr result[0], csize_t(size)) != csize_t(size):
    raise newException(ImageError, "encode: " & $getError())

proc encodeSurface*(surf: ptr Surface): string =
  ## A PNG file in the surface's own pixel format (for the graphics layer).
  let io = ioFromDynamicMem()
  if io == nil: raise newException(ImageError, "encode: " & $getError())
  defer: discard closeIO(io)
  if not sdl3_image.savePNG_IO(surf, io, false):
    raise newException(ImageError, "encode: " & $getError())
  result = io.written

proc encode*(img: Image, format = ifPng, quality = 90): string =
  ## The bytes of an image file in this format, for `imageFromMemory` or to store.
  ## `quality` (1 .. 100) counts for JPEG. JPEG has no transparency: the
  ## image is put on white. Raises `ImageError`.
  let source = if format == ifJpeg: img.flattened else: img
  let io = ioFromDynamicMem()
  if io == nil: raise newException(ImageError, "encode: " & $getError())
  defer: discard closeIO(io)
  let ok = case format
           of ifPng: sdl3_image.savePNG_IO(source.surface, io, false)
           of ifJpeg: sdl3_image.saveJPG_IO(source.surface, io, false, clamp(quality, 1, 100).cint)
           of ifBmp: saveBitmap(source, io)
  if not ok: raise newException(ImageError, "encode: " & $getError())
  result = io.written

proc saveToFile*(img: Image, path: string, quality = 90) =
  ## Writes the image; the extension (png, jpg, jpeg, bmp) chooses the
  ## format, see `encode`. `source` stays as it is. Raises `ImageError`, also for
  ## another extension, and `IOError` when the file cannot be written; an old
  ## file is then left as it was (see `writeFileAtomic`).
  let format = case path.splitFile.ext.toLowerAscii
               of ".png": ifPng
               of ".jpg", ".jpeg": ifJpeg
               of ".bmp": ifBmp
               else: raise newException(ImageError, "saveToFile: unknown extension: " & path)
  writeFileAtomic(path, img.encode(format, quality))
