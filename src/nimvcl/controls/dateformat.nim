## Pure (SDL-free) date formatting, parsing and calendar arithmetic.

import std/[strutils, times]
from std/unicode import nil
import ../platform/localedate

proc isLeapYear*(y: int): bool =
  (y mod 4 == 0 and y mod 100 != 0) or (y mod 400 == 0)

proc daysInMonth*(y, m: int): int =
  case clamp(m, 1, 12)
  of 1, 3, 5, 7, 8, 10, 12: 31
  of 4, 6, 9, 11: 30
  of 2: (if isLeapYear(y): 29 else: 28)
  else: 30

proc dayOfWeek*(y, m, d: int): int =
  ## 0 = Sunday .. 6 = Saturday (Sakamoto's algorithm).
  const offsets = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
  var yr = y
  if m < 3: dec yr
  (yr + yr div 4 - yr div 100 + yr div 400 + offsets[clamp(m, 1, 12) - 1] + d) mod 7

proc formatIsoDate*(y, m, d: int): string =
  align($y, 4, '0') & "-" & align($m, 2, '0') & "-" & align($d, 2, '0')

proc parseIsoDate*(s: string): tuple[ok: bool, y, m, d: int] =
  let parts = s.strip().split('-')
  if parts.len != 3: return (false, 0, 0, 0)
  try:
    let y = parseInt(parts[0])
    let m = parseInt(parts[1])
    let d = parseInt(parts[2])
    if y < 1 or y > 9999 or m < 1 or m > 12: return (false, 0, 0, 0)
    if d < 1 or d > daysInMonth(y, m): return (false, 0, 0, 0)
    (true, y, m, d)
  except ValueError:
    (false, 0, 0, 0)

proc addDays*(y, m, d, delta: int): tuple[y, m, d: int] =
  ## The date `delta` days after (or before) a valid one, held between
  ## 0001-01-01 and 9999-12-31.
  const MaxSpan = 4_000_000
  var y = y
  var m = m
  var d = d + clamp(delta, -MaxSpan, MaxSpan)
  while d > daysInMonth(y, m):
    if y == 9999 and m == 12: return (9999, 12, 31)
    d -= daysInMonth(y, m)
    inc m
    if m > 12:
      m = 1
      inc y
  while d < 1:
    if y == 1 and m == 1: return (1, 1, 1)
    dec m
    if m < 1:
      m = 12
      dec y
    d += daysInMonth(y, m)
  (y, m, d)

proc compareDates*(y1, m1, d1, y2, m2, d2: int): int =
  if y1 != y2: return cmp(y1, y2)
  if m1 != m2: return cmp(m1, m2)
  cmp(d1, d2)

proc formatDate*(y, m, d: int, fmt: string, settings: DateSettings): string =
  ## Formats `(y, m, d)` using tokens `d`, `dd`, `m`, `mm`, `mmm`, `mmmm`,
  ## `yy`, `yyyy`, single-quoted literals (`'...'`, `''` for literal `'`),
  ## and any other literal text.
  let pattern = if fmt.len > 0: fmt else: settings.shortDateFormat
  let cm = clamp(m, 1, 12)
  let cd = clamp(d, 1, daysInMonth(clamp(y, 1, 9999), cm))
  let cy = clamp(y, 1, 9999)
  var i = 0
  result = ""
  while i < pattern.len:
    let ch = pattern[i]
    if ch == '\'':
      inc i
      if i < pattern.len and pattern[i] == '\'':
        result.add '\''
        inc i
      else:
        while i < pattern.len:
          if pattern[i] == '\'':
            if i + 1 < pattern.len and pattern[i + 1] == '\'':
              result.add '\''
              i += 2
            else:
              inc i
              break
          else:
            result.add pattern[i]
            inc i
    elif ch == 'd' or ch == 'D':
      var j = i
      while j < pattern.len and (pattern[j] == 'd' or pattern[j] == 'D'): inc j
      let n = j - i
      if n >= 2: result.add align($cd, 2, '0')
      else: result.add $cd
      i = j
    elif ch == 'm' or ch == 'M':
      var j = i
      while j < pattern.len and (pattern[j] == 'm' or pattern[j] == 'M'): inc j
      let n = j - i
      if n >= 4: result.add settings.longMonthNames[cm - 1]
      elif n == 3: result.add settings.shortMonthNames[cm - 1]
      elif n == 2: result.add align($cm, 2, '0')
      else: result.add $cm
      i = j
    elif ch == 'y' or ch == 'Y':
      var j = i
      while j < pattern.len and (pattern[j] == 'y' or pattern[j] == 'Y'): inc j
      let n = j - i
      if n <= 2: result.add align($(cy mod 100), 2, '0')
      else: result.add align($cy, 4, '0')
      i = j
    else:
      result.add ch
      inc i

type
  TokenKind = enum tkDay, tkMonth, tkMonthName, tkYear

proc formatOrder(fmt: string): seq[TokenKind] =
  result = @[]
  var i = 0
  while i < fmt.len:
    let ch = fmt[i]
    if ch == '\'':
      inc i
      while i < fmt.len:
        if fmt[i] == '\'':
          if i + 1 < fmt.len and fmt[i + 1] == '\'': i += 2
          else:
            inc i
            break
        else:
          inc i
    elif ch == 'd' or ch == 'D':
      var j = i
      while j < fmt.len and (fmt[j] == 'd' or fmt[j] == 'D'): inc j
      result.add tkDay
      i = j
    elif ch == 'm' or ch == 'M':
      var j = i
      while j < fmt.len and (fmt[j] == 'm' or fmt[j] == 'M'): inc j
      if j - i >= 3: result.add tkMonthName
      else: result.add tkMonth
      i = j
    elif ch == 'y' or ch == 'Y':
      var j = i
      while j < fmt.len and (fmt[j] == 'y' or fmt[j] == 'Y'): inc j
      result.add tkYear
      i = j
    else:
      inc i

proc sameName(name, low: string): bool =
  ## Short names may end in a dot ("févr."), which the splitter drops.
  unicode.toLower(name).strip(leading = false, chars = {'.'}) == low

proc matchMonthName(tok: string, settings: DateSettings): int =
  let low = unicode.toLower(tok)
  if low.len == 0: return 0
  let eng = englishDateSettings()
  for i in 0 ..< 12:
    if sameName(settings.longMonthNames[i], low) or
       sameName(settings.shortMonthNames[i], low): return i + 1
  for i in 0 ..< 12:
    if sameName(eng.longMonthNames[i], low) or
       sameName(eng.shortMonthNames[i], low): return i + 1
  0

proc expandTwoDigitYear(yy: int): int =
  ## Maps a 2-digit year into `[now - 50, now + 49]`.
  let refYear = now().year
  let lo = refYear - 50
  let century = (lo div 100) * 100
  var candidate = century + yy
  if candidate < lo: candidate += 100
  if candidate >= lo + 100: candidate -= 100
  candidate

proc splitDateParts(s: string): seq[string] =
  ## The numbers and words of `s`; "12月" is a number and a word.
  result = @[]
  var cur = ""
  for ch in s:
    let digit = ch in {'0'..'9'}
    let word = ch in {'a'..'z', 'A'..'Z'} or ord(ch) >= 128
    if cur.len > 0 and (not (digit or word) or digit != (cur[0] in {'0'..'9'})):
      result.add cur
      cur = ""
    if digit or word: cur.add ch
  if cur.len > 0:
    result.add cur

proc isAllDigits(s: string): bool =
  if s.len == 0: return false
  for ch in s:
    if ch notin {'0'..'9'}: return false
  true

proc parseDate*(s: string, fmt: string, settings: DateSettings): tuple[ok: bool, y, m, d: int] =
  ## Parses a date string according to `fmt` (or `settings.shortDateFormat`).
  ## Always accepts ISO `YYYY-MM-DD`, is lenient about separators and missing
  ## leading zeros, accepts month names, and maps 2-digit years into a window
  ## 50 years back and 49 ahead.
  let trimmed = s.strip()
  if trimmed.len == 0:
    return (false, 0, 0, 0)
  let isoParts = trimmed.split('-')
  if isoParts.len == 3 and isoParts[0].len == 4:
    let iso = parseIsoDate(trimmed)
    if iso.ok:
      return iso

  var y = -1
  var m = -1
  var d = -1
  var numbers: seq[string] = @[]
  for tok in splitDateParts(trimmed):
    if isAllDigits(tok): numbers.add tok
    elif m < 0:
      let mn = matchMonthName(tok, settings)
      if mn > 0: m = mn                  # other words are part of the format
  if numbers.len != (if m > 0: 2 else: 3):
    return (false, 0, 0, 0)

  let pattern = if fmt.len > 0: fmt else: settings.shortDateFormat
  var order = formatOrder(pattern)
  for i, kind in order:
    if kind == tkMonthName: order[i] = tkMonth
  if order.len != 3 or order[0] == order[1] or order[0] == order[2] or
     order[1] == order[2] or (numbers[0].len == 4 and order[0] != tkYear):
    order = @[tkYear, tkMonth, tkDay]
  var next = 0
  for kind in order:
    if kind == tkMonth and m > 0: continue
    let tok = numbers[next]
    inc next
    if tok.len > 4: return (false, 0, 0, 0)
    let n = parseInt(tok)
    case kind
    of tkDay: d = n
    of tkMonth, tkMonthName: m = n
    of tkYear: y = (if tok.len <= 2: expandTwoDigitYear(n) else: n)

  if y < 1 or y > 9999 or m < 1 or m > 12:
    return (false, 0, 0, 0)
  if d < 1 or d > daysInMonth(y, m):
    return (false, 0, 0, 0)
  (true, y, m, d)

# ---------------------------------------------------------------- time helpers

proc timeToSeconds*(h, m, s: int): int =
  clamp(h, 0, 23) * 3600 + clamp(m, 0, 59) * 60 + clamp(s, 0, 59)

proc secondsToTime*(total: int): tuple[h, m, s: int] =
  let day = 24 * 3600
  let t = ((total mod day) + day) mod day
  (t div 3600, (t mod 3600) div 60, t mod 60)

proc formatIsoTime*(h, m, s: int, showSeconds = false): string =
  result = align($clamp(h, 0, 23), 2, '0') & ":" & align($clamp(m, 0, 59), 2, '0')
  if showSeconds:
    result.add ":" & align($clamp(s, 0, 59), 2, '0')

proc is12HourFormat*(fmt: string, settings: DateSettings): bool =
  let pattern = (if fmt.len > 0: fmt else: settings.timeFormat).toLowerAscii
  "am/pm" in pattern or "a/p" in pattern or "tt" in pattern

proc formatTime*(h, m, s: int, fmt: string, settings: DateSettings,
                 showSeconds = false): string =
  let ch = clamp(h, 0, 23)
  let cm = clamp(m, 0, 59)
  let cs = clamp(s, 0, 59)
  if is12HourFormat(fmt, settings):
    let h12 = if ch == 0: 12 elif ch > 12: ch - 12 else: ch
    let mer = if ch < 12: " AM" else: " PM"
    result = align($h12, 2, '0') & ":" & align($cm, 2, '0')
    if showSeconds:
      result.add ":" & align($cs, 2, '0')
    result.add mer
  else:
    result = formatIsoTime(ch, cm, cs, showSeconds)

proc parseIsoTime*(s: string): tuple[ok: bool, h, m, sec: int] =
  let parts = s.strip().split(':')
  if parts.len != 2 and parts.len != 3:
    return (false, 0, 0, 0)
  try:
    let h = parseInt(parts[0])
    let m = parseInt(parts[1])
    let sec = if parts.len == 3: parseInt(parts[2]) else: 0
    if h < 0 or h > 23 or m < 0 or m > 59 or sec < 0 or sec > 59:
      return (false, 0, 0, 0)
    (true, h, m, sec)
  except ValueError:
    (false, 0, 0, 0)

proc parseTime*(s: string): tuple[ok: bool, h, m, sec: int] =
  ## Lenient time parser accepting `"9"`, `"930"`, `"093045"`, `"9:30"`,
  ## `"9.30"`, `"9:30:45"`, `"9:30 pm"`, `"12:00 am"`, etc.
  var t = s.strip().toLowerAscii
  if t.len == 0:
    return (false, 0, 0, 0)
  var hasAm = false
  var hasPm = false
  if t.endsWith("am") or t.endsWith("a.m."):
    hasAm = true
    t = t[0 ..< (if t.endsWith("am"): t.len - 2 else: t.len - 4)].strip()
  elif t.endsWith("pm") or t.endsWith("p.m."):
    hasPm = true
    t = t[0 ..< (if t.endsWith("pm"): t.len - 2 else: t.len - 4)].strip()
  elif t.endsWith("a") and t.len > 1 and t[^2] notin {'a'..'z'}:
    hasAm = true
    t = t[0 ..< t.len - 1].strip()
  elif t.endsWith("p") and t.len > 1 and t[^2] notin {'a'..'z'}:
    hasPm = true
    t = t[0 ..< t.len - 1].strip()
  if t.len == 0:
    return (false, 0, 0, 0)

  var h = 0
  var m = 0
  var sec = 0
  if isAllDigits(t):
    try:
      case t.len
      of 1, 2:
        h = parseInt(t)
      of 3:
        h = parseInt(t[0 .. 0])
        m = parseInt(t[1 .. 2])
      of 4:
        h = parseInt(t[0 .. 1])
        m = parseInt(t[2 .. 3])
      of 5:
        h = parseInt(t[0 .. 0])
        m = parseInt(t[1 .. 2])
        sec = parseInt(t[3 .. 4])
      of 6:
        h = parseInt(t[0 .. 1])
        m = parseInt(t[2 .. 3])
        sec = parseInt(t[4 .. 5])
      else:
        return (false, 0, 0, 0)
    except ValueError:
      return (false, 0, 0, 0)
  else:
    var parts: seq[string] = @[]
    var cur = ""
    for ch in t:
      if ch in {'0'..'9'}:
        cur.add ch
      elif ch in {':', '.', ' ', '-'}:
        if cur.len > 0:
          parts.add cur
          cur = ""
      else:
        return (false, 0, 0, 0)
    if cur.len > 0:
      parts.add cur
    if parts.len < 1 or parts.len > 3:
      return (false, 0, 0, 0)
    try:
      h = parseInt(parts[0])
      if parts.len >= 2: m = parseInt(parts[1])
      if parts.len == 3: sec = parseInt(parts[2])
    except ValueError:
      return (false, 0, 0, 0)

  if hasAm or hasPm:
    if h < 1 or h > 12:
      return (false, 0, 0, 0)
    if hasAm and h == 12: h = 0
    elif hasPm and h < 12: h += 12
  if h < 0 or h > 23 or m < 0 or m > 59 or sec < 0 or sec > 59:
    return (false, 0, 0, 0)
  (true, h, m, sec)
