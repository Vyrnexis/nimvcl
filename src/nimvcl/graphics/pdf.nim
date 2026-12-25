## A PDF file made of page pictures, for `Printer`. The pictures are stored
## without loss. The compressed data of an RGB PNG file is what a PDF file wants
## too and is copied. Some builds of SDL_image only write PNG files with
## transparency, though; those pictures are compressed here (`zlibRgb`).

import std/[strutils, unicode]
import sdl3
import ./image

type
  PdfPage* = object
    png*: string                  ## the picture, see `pagePng`
    width*, height*: float32      ## size on paper in points (1/72 inch)

func be32(s: string, at: int): int =
  result = 0
  for i in at .. at + 3: result = result shl 8 or ord(s[i])

proc pagePng*(img: Image): string =
  ## The picture as a PNG file, RGB if SDL_image can; transparency is ignored.
  ## Raises `ImageError`.
  let plain = convertSurface(img.surface, PIXELFORMAT_RGB24)
  if plain == nil: raise newException(ImageError, "pagePng: " & $getError())
  try: result = encodeSurface(plain)
  finally: destroySurface(plain)

type BitWriter = object
  data: string
  bits: uint64
  count: int

proc put(b: var BitWriter, value: uint32, count: int) {.inline.} =
  ## Lowest bit first; `count` is at most 16.
  b.bits = b.bits or (uint64(value) shl b.count)
  b.count += count
  while b.count >= 8:
    b.data.add char(b.bits and 0xFF)
    b.bits = b.bits shr 8
    b.count -= 8

func reversed(v: uint32, count: int): uint32 =
  result = 0
  for i in 0 ..< count: result = result or (((v shr i) and 1) shl (count - 1 - i))

type FixedCodes = array[288, tuple[code: uint32, bits: int]]

func fixedCodes(): FixedCodes =
  ## The Huffman codes a deflate stream may use without describing them.
  result = default(FixedCodes)
  for v in 0 .. 287:
    let (first, base, bits) = if v < 144: (0, 0x30, 8)
                              elif v < 256: (144, 0x190, 9)
                              elif v < 280: (256, 0, 7)
                              else: (280, 0xC0, 8)
    result[v] = (reversed(uint32(base + v - first), bits), bits)

func log2(v: int): int =
  result = 0
  while v shr (result + 1) > 0: inc result

proc putMatch(b: var BitWriter, codes: FixedCodes, size, dist: int) =
  if size == 258: b.put(codes[285].code, codes[285].bits)
  elif size < 11:
    let c = codes[254 + size]
    b.put(c.code, c.bits)
  else:
    let extra = log2(size - 3) - 2                # four codes for each number of bits
    let v = size - 3
    let c = codes[257 + 4 * (extra + 1) + ((v shr extra) and 3)]
    b.put(c.code, c.bits)
    b.put(uint32(v and ((1 shl extra) - 1)), extra)
  let d = dist - 1
  if d < 4: b.put(reversed(uint32(d), 5), 5)
  else:
    let extra = log2(d) - 1
    b.put(reversed(uint32(2 * (extra + 1) + ((d shr extra) and 1)), 5), 5)
    b.put(uint32(d and ((1 shl extra) - 1)), extra)

proc zlibRgb*(pixels: openArray[uint8], rowBytes: int): string =
  ## Compresses RGB rows. It only looks for a repeat of the pixel at the left and of
  ## the row above, which is what the pages of a document are full of.
  const Near = 3
  let codes = fixedCodes()
  let n = pixels.len
  var b = BitWriter(data: "\x78\x01")
  b.put(1, 1)                                     # the last block
  b.put(1, 2)                                     # with the fixed codes
  let above = if rowBytes in 1 .. 32768: rowBytes else: Near

  template matchAt(at, dist: int): int =
    var size = 0
    if at >= dist:
      let limit = min(258, n - at)
      while size < limit and pixels[at + size] == pixels[at + size - dist]: inc size
    size

  var at = 0
  while at < n:
    var dist = above
    var size = matchAt(at, above)
    if size < 258 and above != Near:
      let other = matchAt(at, Near)
      if other >= size: (size, dist) = (other, Near)
    if size >= 3:
      b.putMatch(codes, size, dist)
      at += size
    else:
      let c = codes[pixels[at]]
      b.put(c.code, c.bits)
      inc at
  b.put(codes[256].code, codes[256].bits)
  if b.count > 0: b.put(0, 8 - b.count)
  result = move b.data
  var (lo, hi) = (1'u32, 0'u32)                   # Adler-32
  var i = 0
  while i < n:
    let stop = min(i + 5552, n)                   # as far as 32 bits go
    while i < stop:
      lo += pixels[i]
      hi += lo
      inc i
    lo = lo mod 65521
    hi = hi mod 65521
  for v in [hi, lo]:
    result.add char(v shr 8)
    result.add char(v and 0xFF)

type Picture = object
  w, h: int
  data: string
  predictor: bool                 # the rows are filtered as in a PNG file

proc copiedPicture(png: string): Picture =
  ## The compressed pixels of a complete 8-bit RGB file that is not interlaced,
  ## as they are; `w` is 0 for any other.
  result = Picture()
  if not png.startsWith("\x89PNG\r\n\x1A\n\0\0\0\rIHDR") or png.len < 33 or
     png.substr(24, 28) != "\8\2\0\0\0": return
  var pic = Picture(w: png.be32(16), h: png.be32(20), predictor: true)
  var at = 33
  while at + 12 <= png.len:
    let size = png.be32(at)
    if size < 0 or size > png.len - at - 12: return
    case png.substr(at + 4, at + 7)
    of "IDAT": pic.data.add png.substr(at + 8, at + 7 + size)
    of "IEND":
      if pic.w > 0 and pic.h > 0 and pic.data.len > 0: result = move(pic)
      return
    else: discard
    at += 12 + size

proc pngPicture(png: string): Picture =
  ## Raises `ImageError` when it is not a picture.
  result = copiedPicture(png)
  if result.w > 0: return
  let img = imageFromMemory(png)
  result.w = img.width
  result.h = img.height
  let rowBytes = img.width * 3
  var rgb = newSeq[uint8](rowBytes * img.height)
  let surf = img.surface
  for y in 0 ..< img.height:
    for x in 0 ..< img.width:
      copyMem(addr rgb[y * rowBytes + x * 3], addr surf.pixels[y * surf.pitch.int + x * 4], 3)
  result.data = zlibRgb(rgb, rowBytes)

func pdfText(s: string): string =
  ## A PDF string of any text: UTF-16 in hexadecimal.
  result = "<FEFF"
  for r in s.runes:
    let v = int(r)
    if v < 0x10000: result.add toHex(v, 4)
    else: result.add toHex(0xD800 + (v - 0x10000) shr 10, 4) & toHex(0xDC00 + ((v - 0x10000) and 0x3FF), 4)
  result.add ">"

proc number(v: float32): string = formatFloat(v, ffDecimal, 2)

proc pdfDocument*(pages: openArray[PdfPage], title = ""): string =
  ## The bytes of the file. Raises `ImageError` when a page is not a picture
  ## or its size is not a positive number.
  for p in pages:
    if not (p.width > 0 and p.height > 0 and p.width < Inf and p.height < Inf):
      raise newException(ImageError, "a page of " & $p.width & " x " & $p.height)
  result = "%PDF-1.5\n%\xE2\xE3\xCF\xD3\n"
  var offsets: seq[int] = @[]
  template obj(body: untyped) =
    offsets.add result.len
    result.add $offsets.len & " 0 obj\n"
    body
    result.add "\nendobj\n"
  # 1 catalog, 2 pages, 3 information, then three objects for each page
  obj: result.add "<< /Type /Catalog /Pages 2 0 R >>"
  obj:
    result.add "<< /Type /Pages /Count " & $pages.len & " /Kids ["
    for i in 0 ..< pages.len: result.add $(4 + i * 3) & " 0 R "
    result.add "] >>"
  obj: result.add "<< /Producer (nimvcl) /Title " & pdfText(title) & " >>"
  for i, p in pages:
    let first = 4 + i * 3
    let pic = pngPicture(p.png)
    let content = "q " & number(p.width) & " 0 0 " & number(p.height) & " 0 0 cm /P Do Q"
    obj:
      result.add "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 " & number(p.width) & " " &
        number(p.height) & "] /Resources << /XObject << /P " & $(first + 2) &
        " 0 R >> >> /Contents " & $(first + 1) & " 0 R >>"
    obj:
      result.add "<< /Length " & $content.len & " >>\nstream\n" & content & "\nendstream"
    obj:
      result.add "<< /Type /XObject /Subtype /Image /Width " & $pic.w & " /Height " & $pic.h &
        " /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode"
      if pic.predictor:
        result.add " /DecodeParms << /Predictor 15 /Colors 3 /BitsPerComponent 8 /Columns " &
          $pic.w & " >>"
      result.add " /Length " & $pic.data.len & " >>\nstream\n"
      result.add pic.data
      result.add "\nendstream"
  let table = result.len
  result.add "xref\n0 " & $(offsets.len + 1) & "\n0000000000 65535 f \n"
  for o in offsets: result.add align($o, 10, '0') & " 00000 n \n"
  result.add "trailer\n<< /Size " & $(offsets.len + 1) & " /Root 1 0 R /Info 3 0 R >>\nstartxref\n" &
    $table & "\n%%EOF\n"
