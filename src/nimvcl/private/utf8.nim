## UTF-8 validation shared by the text models and the D-Bus code. Pure Nim.

func utf8SeqLen*(s: string, i: int): int =
  ## Length of the valid UTF-8 sequence at `i`, 0 if it is invalid.
  let b0 = ord(s[i])
  if b0 < 0x80: return 1
  func cont(s: string, j: int): int {.inline.} =
    if j < s.len: ord(s[j]) else: 0
  template isC(x: int): bool = (x and 0xC0) == 0x80
  if b0 in 0xC2 .. 0xDF:
    if isC(cont(s, i + 1)): return 2
  elif b0 in 0xE0 .. 0xEF:
    let b1 = cont(s, i + 1)
    let lo = if b0 == 0xE0: 0xA0 else: 0x80
    let hi = if b0 == 0xED: 0x9F else: 0xBF
    if b1 in lo .. hi and isC(cont(s, i + 2)): return 3
  elif b0 in 0xF0 .. 0xF4:
    let b1 = cont(s, i + 1)
    let lo = if b0 == 0xF0: 0x90 else: 0x80
    let hi = if b0 == 0xF4: 0x8F else: 0xBF
    if b1 in lo .. hi and isC(cont(s, i + 2)) and isC(cont(s, i + 3)): return 4
  0

func utf8Safe*(s: string): string =
  ## `s` with invalid UTF-8 bytes (overlong forms and surrogates included)
  ## replaced by U+FFFD and NULs by `?`. libdbus aborts the process when it is
  ## given anything else, so every string sent over D-Bus goes through here.
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    let n = utf8SeqLen(s, i)
    if n == 0:
      result.add "\xEF\xBF\xBD"
      inc i
    elif s[i] == '\0':
      result.add '?'
      inc i
    else:
      for k in i ..< i + n: result.add s[k]
      i += n
