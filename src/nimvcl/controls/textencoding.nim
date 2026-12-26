## Text encodings for `CodeModel` / `CodeEdit`: UTF-8, UTF-16 (LE/BE),
## Windows-1252, ISO-8859-1 (Latin-1) and ISO-8859-15 (Latin-9).
## Pure Nim: no SDL, no iconv, no `std/encodings`.

import std/unicode
import ./textutil

type
  TextEncoding* = enum
    teUtf8, teUtf16LE, teUtf16BE, teWindows1252, teLatin1, teLatin9

const
  Utf8Bom* = "\xEF\xBB\xBF"
  Utf16LeBom* = "\xFF\xFE"
  Utf16BeBom* = "\xFE\xFF"

  Win1252High: array[32, uint16] = [
    0x20AC'u16, 0x0000'u16, 0x201A'u16, 0x0192'u16,  # 0x80..0x83
    0x201E'u16, 0x2026'u16, 0x2020'u16, 0x2021'u16,  # 0x84..0x87
    0x02C6'u16, 0x2030'u16, 0x0160'u16, 0x2039'u16,  # 0x88..0x8B
    0x0152'u16, 0x0000'u16, 0x017D'u16, 0x0000'u16,  # 0x8C..0x8F
    0x0000'u16, 0x2018'u16, 0x2019'u16, 0x201C'u16,  # 0x90..0x93
    0x201D'u16, 0x2022'u16, 0x2013'u16, 0x2014'u16,  # 0x94..0x97
    0x02DC'u16, 0x2122'u16, 0x0161'u16, 0x203A'u16,  # 0x98..0x9B
    0x0153'u16, 0x0000'u16, 0x017E'u16, 0x0178'u16,  # 0x9C..0x9F
  ]

func encodingName*(enc: TextEncoding): string =
  ## Human-readable name of `enc`.
  case enc
  of teUtf8: "UTF-8"
  of teUtf16LE: "UTF-16 LE"
  of teUtf16BE: "UTF-16 BE"
  of teWindows1252: "Windows-1252"
  of teLatin1: "ISO-8859-1"
  of teLatin9: "ISO-8859-15"

func bomBytes*(enc: TextEncoding): string =
  ## The byte-order mark bytes for `enc`, or `""` for encodings without one.
  case enc
  of teUtf8: Utf8Bom
  of teUtf16LE: Utf16LeBom
  of teUtf16BE: Utf16BeBom
  of teWindows1252, teLatin1, teLatin9: ""

func hasUtf8Bom*(data: string): bool {.inline.} =
  data.len >= 3 and data[0] == '\xEF' and data[1] == '\xBB' and data[2] == '\xBF'

func hasUtf16LeBom*(data: string): bool {.inline.} =
  data.len >= 2 and data[0] == '\xFF' and data[1] == '\xFE'

func hasUtf16BeBom*(data: string): bool {.inline.} =
  data.len >= 2 and data[0] == '\xFE' and data[1] == '\xFF'

func detectEncoding*(data: string): TextEncoding =
  ## Detects the encoding of raw file bytes.
  ## Checks BOM first, then UTF-16 without BOM when the zero-byte pattern is
  ## clear. Otherwise returns `teUtf8` (never guesses an 8-bit encoding).
  if hasUtf8Bom(data): return teUtf8
  if hasUtf16LeBom(data): return teUtf16LE
  if hasUtf16BeBom(data): return teUtf16BE
  if data.len >= 2 and (data.len and 1) == 0:
    let limit = min(data.len, 4096)
    var evenZero = 0
    var oddZero = 0
    var evenTotal = 0
    var oddTotal = 0
    var i = 0
    while i < limit:
      if data[i] == '\0': inc evenZero
      inc evenTotal
      if data[i + 1] == '\0': inc oddZero
      inc oddTotal
      i += 2
    if data.len >= 4:
      if oddZero * 10 >= oddTotal * 6 and evenZero * 10 <= evenTotal:
        return teUtf16LE
      if evenZero * 10 >= evenTotal * 6 and oddZero * 10 <= oddTotal:
        return teUtf16BE
    else:
      let b0 = ord(data[0])
      let b1 = ord(data[1])
      if oddZero == 1 and evenZero == 0 and
         ((b0 >= 0x20 and b0 <= 0x7E) or b0 in [0x09, 0x0A, 0x0D]):
        return teUtf16LE
      if evenZero == 1 and oddZero == 0 and
         ((b1 >= 0x20 and b1 <= 0x7E) or b1 in [0x09, 0x0A, 0x0D]):
        return teUtf16BE
  teUtf8

proc addUtf8(dst: var string, cp: int) {.inline.} =
  if cp <= 0x7F:
    dst.add char(cp)
  elif cp <= 0x7FF:
    dst.add char(0xC0 or (cp shr 6))
    dst.add char(0x80 or (cp and 0x3F))
  elif cp <= 0xFFFF:
    dst.add char(0xE0 or (cp shr 12))
    dst.add char(0x80 or ((cp shr 6) and 0x3F))
    dst.add char(0x80 or (cp and 0x3F))
  elif cp <= 0x10FFFF:
    dst.add char(0xF0 or (cp shr 18))
    dst.add char(0x80 or ((cp shr 12) and 0x3F))
    dst.add char(0x80 or ((cp shr 6) and 0x3F))
    dst.add char(0x80 or (cp and 0x3F))
  else:
    dst.add Replacement

func decodeLatin9Byte(b: int): int {.inline.} =
  case b
  of 0xA4: 0x20AC
  of 0xA6: 0x0160
  of 0xA8: 0x0161
  of 0xB4: 0x017D
  of 0xB8: 0x017E
  of 0xBC: 0x0152
  of 0xBD: 0x0153
  of 0xBE: 0x0178
  else: b

func encodeWin1252Cp(cp: int): int {.inline.} =
  if cp <= 0x7F or (cp >= 0xA0 and cp <= 0xFF):
    return cp
  for i in 0 ..< 32:
    let mapped = int(Win1252High[i])
    if mapped != 0 and mapped == cp:
      return 0x80 + i
  -1

func encodeLatin9Cp(cp: int): int {.inline.} =
  case cp
  of 0x20AC: return 0xA4
  of 0x0160: return 0xA6
  of 0x0161: return 0xA8
  of 0x017D: return 0xB4
  of 0x017E: return 0xB8
  of 0x0152: return 0xBC
  of 0x0153: return 0xBD
  of 0x0178: return 0xBE
  of 0xA4, 0xA6, 0xA8, 0xB4, 0xB8, 0xBC, 0xBD, 0xBE: return -1
  else:
    if cp >= 0 and cp <= 0xFF: return cp
    return -1

func encodeLatin1Cp(cp: int): int {.inline.} =
  if cp >= 0 and cp <= 0xFF: cp else: -1

proc decodeText*(data: string, enc: TextEncoding, invalid: var int, hasBom: var bool): string =
  ## Decodes `data` from `enc` to UTF-8 without a BOM.
  ## Sets `hasBom` if the matching BOM was present and stripped.
  ## Unpaired UTF-16 surrogates, trailing odd bytes and undefined 8-bit bytes
  ## become U+FFFD and are counted in `invalid`.
  hasBom = false
  result = ""
  case enc
  of teUtf8:
    if hasUtf8Bom(data):
      hasBom = true
      result = repairUtf8(data[3 .. ^1], invalid)
    else:
      result = repairUtf8(data, invalid)
  of teUtf16LE, teUtf16BE:
    let le = enc == teUtf16LE
    var i = 0
    if (le and hasUtf16LeBom(data)) or (not le and hasUtf16BeBom(data)):
      hasBom = true
      i = 2
    result = newStringOfCap(max(0, (data.len - i) div 2 + 16))
    while i + 1 < data.len:
      let b0 = ord(data[i])
      let b1 = ord(data[i + 1])
      let u1 = if le: b0 or (b1 shl 8) else: (b0 shl 8) or b1
      i += 2
      if u1 >= 0xD800 and u1 <= 0xDBFF:
        if i + 1 < data.len:
          let c0 = ord(data[i])
          let c1 = ord(data[i + 1])
          let u2 = if le: c0 or (c1 shl 8) else: (c0 shl 8) or c1
          if u2 >= 0xDC00 and u2 <= 0xDFFF:
            i += 2
            let cp = 0x10000 + ((u1 - 0xD800) shl 10) + (u2 - 0xDC00)
            result.addUtf8(cp)
          else:
            result.add Replacement
            inc invalid
        else:
          result.add Replacement
          inc invalid
      elif u1 >= 0xDC00 and u1 <= 0xDFFF:
        result.add Replacement
        inc invalid
      else:
        result.addUtf8(u1)
    if i < data.len:
      result.add Replacement
      inc invalid
  of teLatin1:
    result = newStringOfCap(data.len)
    for c in data:
      result.addUtf8(ord(c))
  of teLatin9:
    result = newStringOfCap(data.len)
    for c in data:
      result.addUtf8(decodeLatin9Byte(ord(c)))
  of teWindows1252:
    result = newStringOfCap(data.len)
    for c in data:
      let b = ord(c)
      if b >= 0x80 and b <= 0x9F:
        let cp = int(Win1252High[b - 0x80])
        if cp == 0:
          result.add Replacement
          inc invalid
        else:
          result.addUtf8(cp)
      else:
        result.addUtf8(b)

proc decodeText*(data: string, enc: TextEncoding): string =
  ## Decodes `data` from `enc` to UTF-8 without a BOM.
  var invalid = 0
  var hasBom = false
  result = decodeText(data, enc, invalid, hasBom)

proc firstUnencodable*(text: string, enc: TextEncoding): int =
  ## Returns the byte index of the first character in UTF-8 `text` that cannot
  ## be represented in `enc`, or -1 if all characters can be encoded.
  if enc == teUtf8: return -1
  var i = 0
  while i < text.len:
    let start = i
    var r: Rune
    fastRuneAt(text, i, r, true)
    let cp = int(r)
    case enc
    of teUtf8:
      discard
    of teUtf16LE, teUtf16BE:
      if cp >= 0xD800 and cp <= 0xDFFF: return start
    of teLatin1:
      if encodeLatin1Cp(cp) < 0: return start
    of teLatin9:
      if encodeLatin9Cp(cp) < 0: return start
    of teWindows1252:
      if encodeWin1252Cp(cp) < 0: return start
  -1

proc addUtf16Unit(dst: var string, u: int, le: bool) {.inline.} =
  if le:
    dst.add char(u and 0xFF)
    dst.add char((u shr 8) and 0xFF)
  else:
    dst.add char((u shr 8) and 0xFF)
    dst.add char(u and 0xFF)

proc appendEncoded*(dst: var string, text: string, enc: TextEncoding) =
  ## Appends UTF-8 `text` encoded in `enc` (without a BOM) to `dst`.
  case enc
  of teUtf8:
    dst.add text
  of teUtf16LE, teUtf16BE:
    let le = enc == teUtf16LE
    var i = 0
    while i < text.len:
      var r: Rune
      fastRuneAt(text, i, r, true)
      let cp = int(r)
      if cp <= 0xFFFF:
        if cp >= 0xD800 and cp <= 0xDFFF:
          dst.addUtf16Unit(0xFFFD, le)
        else:
          dst.addUtf16Unit(cp, le)
      elif cp <= 0x10FFFF:
        let v = cp - 0x10000
        dst.addUtf16Unit(0xD800 + (v shr 10), le)
        dst.addUtf16Unit(0xDC00 + (v and 0x3FF), le)
      else:
        dst.addUtf16Unit(0xFFFD, le)
  of teLatin1:
    var i = 0
    while i < text.len:
      var r: Rune
      fastRuneAt(text, i, r, true)
      let b = encodeLatin1Cp(int(r))
      dst.add if b >= 0: char(b) else: '?'
  of teLatin9:
    var i = 0
    while i < text.len:
      var r: Rune
      fastRuneAt(text, i, r, true)
      let b = encodeLatin9Cp(int(r))
      dst.add if b >= 0: char(b) else: '?'
  of teWindows1252:
    var i = 0
    while i < text.len:
      var r: Rune
      fastRuneAt(text, i, r, true)
      let b = encodeWin1252Cp(int(r))
      dst.add if b >= 0: char(b) else: '?'

proc encodeText*(text: string, enc: TextEncoding, bom = false): string =
  ## Encodes UTF-8 `text` into `enc`. Prepends the BOM when `bom` is true and
  ## the encoding supports one.
  result = ""
  let pre = if bom: bomBytes(enc) else: ""
  if enc == teUtf8:
    if pre.len == 0: return text
    result = newStringOfCap(pre.len + text.len)
    result.add pre
    result.add text
    return
  let est = if enc in {teUtf16LE, teUtf16BE}: pre.len + text.len * 2 else: pre.len + text.len
  result = newStringOfCap(est)
  if pre.len > 0: result.add pre
  result.appendEncoded(text, enc)
