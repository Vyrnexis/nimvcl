## Colour emoji as images, for controls that lay out text word by word
## (`RichView`).
##
## SDL_ttf cannot scale the bitmaps of a font such as Noto Color Emoji, so an
## emoji is drawn once at a fixed size, scaled down smoothly and kept. The system's
## emoji font is used: Noto Color Emoji on Linux, Segoe UI Emoji on Windows, Apple
## Color Emoji on macOS. Without one the text font's own symbols remain.

import std/[os, strutils, tables]
import sdl3 except Color, Image
import sdl3_ttf except Color, Font
import ./image
import ../platform/events

const
  RenderPx = 109'f32               ## the size of Noto's bitmaps; others scale to it
  MaxCached = 1000

  SystemFonts = [
    "/usr/share/fonts/noto/NotoColorEmoji.ttf",                      # Arch, openSUSE
    "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf",             # Debian, Ubuntu
    "/usr/share/fonts/google-noto-color-emoji-fonts/NotoColorEmoji.ttf",   # Fedora
    "/usr/share/fonts/google-noto-emoji/NotoColorEmoji.ttf",
    "/System/Library/Fonts/Apple Color Emoji.ttc"]

  # Characters below U+1F000 that are emoji by themselves (Unicode's
  # Emoji_Presentation); the others only become one with U+FE0F after them.
  BasicEmoji = [
    0x231A, 0x231B, 0x23E9, 0x23EA, 0x23EB, 0x23EC, 0x23F0, 0x23F3, 0x25FD, 0x25FE,
    0x2614, 0x2615, 0x2648, 0x2649, 0x264A, 0x264B, 0x264C, 0x264D, 0x264E, 0x264F,
    0x2650, 0x2651, 0x2652, 0x2653, 0x267F, 0x2693, 0x26A1, 0x26AA, 0x26AB, 0x26BD,
    0x26BE, 0x26C4, 0x26C5, 0x26CE, 0x26D4, 0x26EA, 0x26F2, 0x26F3, 0x26F5, 0x26FA,
    0x26FD, 0x2705, 0x270A, 0x270B, 0x2728, 0x274C, 0x274E, 0x2753, 0x2754, 0x2755,
    0x2757, 0x2795, 0x2796, 0x2797, 0x27B0, 0x27BF, 0x2B1B, 0x2B1C, 0x2B50, 0x2B55]

var
  fontPath = ""
  fontChosen = false
  cache: Table[tuple[text: string, height: int], Image]   # nil: not in the font

proc usable(path: string): bool

proc emojiFont*(): string =
  ## The font colour emoji come from; "" when there is none.
  if not fontChosen:
    fontChosen = true
    for p in SystemFonts:
      if usable(p):
        fontPath = p
        break
    when defined(windows):
      let p = getEnv("WINDIR", "C:\\Windows") / "Fonts" / "seguiemj.ttf"
      if usable(p): fontPath = p
  result = fontPath

proc setEmojiFont*(path: string) =
  ## Uses another font, or none with "". Call it before the first text is shown.
  fontPath = path
  fontChosen = true
  cache.clear()

func isEmoji*(cluster: string): bool =
  ## Whether a whole character (see `nextCluster`) is shown as a colour emoji.
  result = false
  if cluster.len < 3: return
  let b = ord(cluster[0])
  var cp = b
  if b >= 0xF0 and cluster.len >= 4:
    cp = (b and 7) shl 18 or (ord(cluster[1]) and 63) shl 12 or
         (ord(cluster[2]) and 63) shl 6 or (ord(cluster[3]) and 63)
    result = cp in 0x1F300 .. 0x1F64F or cp in 0x1F680 .. 0x1F6FF or
             cp in 0x1F7E0 .. 0x1F7F0 or cp in 0x1F900 .. 0x1F9FF or
             cp in 0x1FA70 .. 0x1FAFF or cp in 0x1F1E6 .. 0x1F1FF or
             cp in 0x1F191 .. 0x1F19A or cp in 0x1F232 .. 0x1F23A or
             cp in [0x1F004, 0x1F0CF, 0x1F18E, 0x1F201, 0x1F21A, 0x1F22F, 0x1F250, 0x1F251]
  elif b >= 0xE0 and b < 0xF0:
    cp = (b and 15) shl 12 or (ord(cluster[1]) and 63) shl 6 or (ord(cluster[2]) and 63)
    result = cp in BasicEmoji
  # A variation selector asks for text (U+FE0E) or for an emoji (U+FE0F).
  for i in 1 .. cluster.len - 3:
    if cluster[i] == '\xEF' and cluster[i + 1] == '\xB8':
      # after an ASCII character only in a keycap, as in "1\uFE0F\u20E3"
      if cluster[i + 2] == '\x8F': return b >= 0x80 or cluster.endsWith("\u20E3")
      if cluster[i + 2] == '\x8E': return false

proc render(path, cluster: string): Image =
  ## The emoji at its fixed size, nil when the font does not have it.
  result = nil
  ensureTtf()                              # text may be laid out before a window shows
  # Opened per emoji: a kept font would have to be closed before SDL_ttf stops.
  let f = openFont(path.cstring, RenderPx)
  if f == nil: return
  defer: closeFont(f)
  let drawn = renderTextBlended(f, cluster.cstring, csize_t(cluster.len),
                                sdl3.Color(r: 0, g: 0, b: 0, a: 255))
  if drawn == nil: return
  defer: destroySurface(drawn)
  let surf = convertSurface(drawn, PIXELFORMAT_RGBA32)
  if surf == nil: return
  defer: destroySurface(surf)
  let w = int(surf.w)
  let h = int(surf.h)
  if w < 1 or h < 1 or w > h * 2: return   # several glyphs: not one emoji here
  var px = newSeq[uint8](w * h * 4)
  var colored = false
  for y in 0 ..< h:
    let row = cast[ptr UncheckedArray[uint8]](cast[uint](surf.pixels) +
                                              uint(y * int(surf.pitch)))
    copyMem(addr px[y * w * 4], row, w * 4)
    if not colored:
      for x in 0 ..< w:
        if row[x * 4 + 3] > 0 and (row[x * 4] or row[x * 4 + 1] or row[x * 4 + 2]) > 8:
          colored = true
          break
  # Black only is the box of a missing glyph, or a colour format SDL_ttf cannot read.
  if colored: result = imageFromRgba(w, h, px)

proc usable(path: string): bool =
  fileExists(path) and render(path, "\u{1F600}") != nil

proc emojiImage*(cluster: string, height: int): Image =
  ## The emoji scaled to `height` device pixels, or nil without a font that has it.
  let key = (cluster, height)
  if key in cache: return cache[key]
  result = nil
  if emojiFont().len > 0 and height > 0:
    result = render(emojiFont(), cluster)
    if result != nil and result.height > height:
      # `scaledImage` wants the longer side; rounded up, as it rounds down itself
      let w = (result.width * height + result.height - 1) div result.height
      result = scaledImage(result, max(w, height))
  if cache.len >= MaxCached: cache.clear()  # rarely; the visible ones come back
  cache[key] = result
