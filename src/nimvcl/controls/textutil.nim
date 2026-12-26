## Text helpers shared by the editing models (`EditModel`, `MemoModel`,
## `CodeModel`), the search engine and the highlighter caches: UTF-8
## boundaries and repair, word classes and word movement, rune columns, line
## splitting and the in-place splice of parallel per-line sequences. Pure Nim.
##
## Every index is a BYTE index into a valid UTF-8 string; the functions that
## take one snap it to a codepoint boundary first.

import std/unicode
import ../private/utf8
export utf8.utf8SeqLen

type
  CharClass* = enum ccSpace, ccWord, ccOther

const Replacement* = "\xEF\xBF\xBD"        ## U+FFFD

# ---------------------------------------------------------------- boundaries

func isContinuation*(b: char): bool {.inline.} = (ord(b) and 0xC0) == 0x80

func snapIndex*(s: string, i: int): int =
  ## Clamps to 0 .. s.len and moves back to a codepoint boundary.
  result = clamp(i, 0, s.len)
  while result > 0 and result < s.len and isContinuation(s[result]): dec result

func prevBoundary*(s: string, i: int): int =
  result = i - 1
  while result > 0 and isContinuation(s[result]): dec result
  if result < 0: result = 0

func nextBoundary*(s: string, i: int): int =
  if i >= s.len: return s.len
  result = i + 1
  while result < s.len and isContinuation(s[result]): inc result

# ------------------------------------------------------------------ clusters

const
  Zwj = 0x200D
  MaxClusterScan = 64        # caps backward/forward scan on pathological input

func isCombiningMark(cp: int): bool {.inline.} =
  (cp >= 0x0300 and cp <= 0x036F) or
  (cp >= 0x1AB0 and cp <= 0x1AFF) or
  (cp >= 0x1DC0 and cp <= 0x1DFF) or
  (cp >= 0x20D0 and cp <= 0x20FF) or
  (cp >= 0xFE20 and cp <= 0xFE2F)

func isVariationSelector(cp: int): bool {.inline.} =
  cp >= 0xFE00 and cp <= 0xFE0F

func isSkinTone(cp: int): bool {.inline.} =
  cp >= 0x1F3FB and cp <= 0x1F3FF

func isRegionalIndicator(cp: int): bool {.inline.} =
  cp >= 0x1F1E6 and cp <= 0x1F1FF

func isTagChar(cp: int): bool {.inline.} =
  cp >= 0xE0020 and cp <= 0xE007F

func isClusterExtend(cp: int): bool {.inline.} =
  ## Codepoints that attach to the preceding codepoint within a cluster.
  ## U+20E3 (keycap enclosing mark) is inside 0x20D0..0x20FF.
  isCombiningMark(cp) or isVariationSelector(cp) or isSkinTone(cp) or
    isTagChar(cp)

func isJoinable(cp: int): bool {.inline.} =
  ## A joiner binds symbols such as emoji; between letters (Persian, Hindi) it
  ## only changes their shape. Flags pair up without one.
  cp >= 0x2190 and not isRegionalIndicator(cp)

func runeAt*(s: string, i: int): Rune =
  var r: Rune
  fastRuneAt(s, i, r, false)
  r

func prevCluster*(s: string, i: int): int =
  ## Byte index of the start of the grapheme cluster before `i`.
  ## Same contract as `prevBoundary`, keeping combining marks, variation
  ## selectors, skin tones, ZWJ sequences, regional indicator pairs, keycaps
  ## and tag sequences together. Invalid UTF-8 stays safe.
  if i <= 0: return 0
  let p = if i > s.len: s.len else: snapIndex(s, i)
  if p == 0: return 0
  if ord(s[p - 1]) < 0x80 and (p < 2 or ord(s[p - 2]) < 0x80):
    return p - 1
  var cur = prevBoundary(s, p)
  var curCp = int(runeAt(s, cur))
  var steps = 0
  while cur > 0 and steps < MaxClusterScan:
    if isClusterExtend(curCp) or curCp == Zwj:
      cur = prevBoundary(s, cur)
      curCp = int(runeAt(s, cur))
      inc steps
    elif isRegionalIndicator(curCp):
      var riCount = 0
      var q = cur
      while q > 0 and riCount < MaxClusterScan:
        let prev = prevBoundary(s, q)
        if not isRegionalIndicator(int(runeAt(s, prev))): break
        q = prev
        inc riCount
      if (riCount and 1) == 1:
        cur = prevBoundary(s, cur)
      break
    else:
      let prev = prevBoundary(s, cur)
      if isJoinable(curCp) and int(runeAt(s, prev)) == Zwj:
        cur = prev
        curCp = Zwj
        inc steps
      else:
        break
  result = cur

func nextCluster*(s: string, i: int): int =
  ## Byte index of the end of the grapheme cluster starting at `i`.
  ## Same contract as `nextBoundary`, keeping combining marks, variation
  ## selectors, skin tones, ZWJ sequences, regional indicator pairs, keycaps
  ## and tag sequences together. Invalid UTF-8 stays safe.
  if i >= s.len: return s.len
  let start = if i < 0: 0 else: i
  if ord(s[start]) < 0x80 and (start + 1 >= s.len or ord(s[start + 1]) < 0x80):
    return start + 1
  let firstStart = snapIndex(s, start)
  let firstCp = int(runeAt(s, firstStart))
  var p = nextBoundary(s, start)
  if isRegionalIndicator(firstCp):
    var riCount = 0
    var q = firstStart
    while q > 0 and riCount < MaxClusterScan:
      let prev = prevBoundary(s, q)
      if not isRegionalIndicator(int(runeAt(s, prev))): break
      q = prev
      inc riCount
    if (riCount and 1) == 0 and p < s.len and isRegionalIndicator(int(runeAt(s, p))):
      p = nextBoundary(s, p)
  elif firstCp == Zwj: p = firstStart      # a stray one at the start joins too
  var steps = 0
  while p < s.len and steps < MaxClusterScan:
    if ord(s[p]) < 0x80: break
    let cp = int(runeAt(s, p))
    if cp == Zwj:
      p = nextBoundary(s, p)
      inc steps
      if p < s.len and isJoinable(int(runeAt(s, p))):
        p = nextBoundary(s, p)
        inc steps
    elif isClusterExtend(cp):
      p = nextBoundary(s, p)
      inc steps
    else:
      break
  result = p

func snapCluster*(s: string, i: int): int =
  ## Clamps to 0 .. s.len and moves back to the start of the grapheme cluster
  ## containing `i`.
  result = snapIndex(s, i)
  if result == 0 or result == s.len: return
  if ord(s[result]) < 0x80 and ord(s[result - 1]) < 0x80: return
  let prev = prevCluster(s, result)
  if nextCluster(s, prev) > result:
    result = prev

func runeBefore*(s: string, i: int): Rune = runeAt(s, prevBoundary(s, i))

func runeCount*(s: string): int = unicode.runeLen(s)

func runeColOf*(line: string, col: int): int =
  ## Rune column of byte index `col`.
  var i = 0
  while i < col and i < line.len:
    i = nextBoundary(line, i)
    inc result

func byteOfRuneCol*(line: string, rc: int): int =
  var n = 0
  while result < line.len and n < rc:
    result = nextBoundary(line, result)
    inc n

func truncateRunes*(s: string, n: int): string =
  ## The first `n` runes of `s`.
  var count = 0
  var i = 0
  while i < s.len and count < n:
    i = nextBoundary(s, i)
    inc count
  s[0 ..< i]

# --------------------------------------------------------------------- UTF-8

proc firstInvalidUtf8*(s: string, start = 0, stop = -1): int =
  ## Index of the first invalid byte in `s[start ..< stop]`, or -1. `stop < 0`
  ## means the end; both bounds are clamped to `0 .. s.len`.
  let n = if stop < 0: s.len else: min(stop, s.len)
  var i = max(start, 0)
  while i < n:
    if i + 8 <= n:
      var w: uint64
      copyMem(addr w, unsafeAddr s[i], 8)
      if (w and 0x8080808080808080'u64) == 0:
        i += 8
        continue
    if ord(s[i]) < 0x80: inc i
    else:
      let l = utf8SeqLen(s, i)
      if l == 0 or i + l > n: return i
      i += l
  -1

proc repairUtf8*(s: string, invalid: var int, replacement = Replacement): string =
  ## `s` with each invalid byte replaced by `replacement` ("" drops it);
  ## adds the number of bad bytes to `invalid`. Valid text is returned as is.
  if firstInvalidUtf8(s) < 0: return s
  result = newStringOfCap(s.len + 8)
  var i = 0
  while i < s.len:
    let l = utf8SeqLen(s, i)
    if l == 0:
      result.add replacement
      inc invalid
      inc i
    else:
      result.add s[i ..< i + l]
      i += l

proc cleanUtf8*(s: string): string =
  ## `s` without its invalid UTF-8 bytes.
  var n = 0
  repairUtf8(s, n, "")

# ------------------------------------------------------------- word classes

func charClass*(r: Rune): CharClass =
  ## Word classes: identifier characters (letters, digits, `_`), spaces,
  ## everything else.
  let v = int(r)
  if v < 128:
    let c = char(v)
    if c in {'a'..'z', 'A'..'Z', '0'..'9', '_'}: ccWord
    elif c in {' ', '\t', '\v', '\f', '\r', '\n'}: ccSpace
    else: ccOther
  elif r.isWhiteSpace: ccSpace
  elif r.isAlpha: ccWord
  else: ccOther

func isIdentRune*(r: Rune): bool = charClass(r) == ccWord

func wordLeftIn*(s: string, i: int): int =
  ## Start of the word (identifier or punctuation run) before `i`.
  result = snapIndex(s, i)
  while result > 0 and charClass(runeBefore(s, result)) == ccSpace:
    result = prevBoundary(s, result)
  if result > 0:
    let cls = charClass(runeBefore(s, result))
    while result > 0 and charClass(runeBefore(s, result)) == cls:
      result = prevBoundary(s, result)

func wordRightIn*(s: string, i: int): int =
  ## Start of the next word after `i` (skips the current run and the spaces).
  result = snapIndex(s, i)
  if result < s.len:
    let cls = charClass(runeAt(s, result))
    if cls != ccSpace:
      while result < s.len and charClass(runeAt(s, result)) == cls:
        result = nextBoundary(s, result)
  while result < s.len and charClass(runeAt(s, result)) == ccSpace:
    result = nextBoundary(s, result)

func wordRangeIn*(s: string, i: int): (int, int) =
  ## The run of the same class (identifier, spaces, punctuation) around `i`;
  ## at the end of the line the run before it. (0, 0) for an empty line.
  if s.len == 0: return (0, 0)
  var p = snapIndex(s, i)
  if p >= s.len: p = prevBoundary(s, s.len)
  let cls = charClass(runeAt(s, p))
  var a = p
  while a > 0 and charClass(runeBefore(s, a)) == cls: a = prevBoundary(s, a)
  var b = nextBoundary(s, p)
  while b < s.len and charClass(runeAt(s, b)) == cls: b = nextBoundary(s, b)
  (a, b)

func identRangeIn*(s: string, i: int): (int, int) =
  ## The identifier touching `i` (also when the caret is just after it);
  ## (i, i) when there is none.
  let p = snapIndex(s, i)
  var a = p
  var b = p
  while a > 0 and isIdentRune(runeBefore(s, a)): a = prevBoundary(s, a)
  while b < s.len and isIdentRune(runeAt(s, b)): b = nextBoundary(s, b)
  (a, b)

# --------------------------------------------------------------------- lines

proc splitAtNewlines*(s: string): seq[string] =
  ## `s` cut at every "\n" (at least one element).
  result = @[]
  var start = 0
  for i in 0 ..< s.len:
    if s[i] == '\n':
      result.add s[start ..< i]
      start = i + 1
  result.add s[start .. ^1]

func endOfInsert*(start: tuple[line, col: int], s: string): tuple[line, col: int] =
  ## Where the caret is after inserting `s` (lines separated by "\n") at `start`.
  var nl = 0
  var lastNl = -1
  for i in 0 ..< s.len:
    if s[i] == '\n':
      inc nl
      lastNl = i
  if nl == 0: (start.line, start.col + s.len)
  else: (start.line + nl, s.len - lastNl - 1)

proc spliceSeq*[T](s: var seq[T], first, oldN, newN: int) =
  ## Makes room for `newN` entries in place of the `oldN` at `first` with one
  ## move of the tail. The entries in the common range keep their values, the
  ## new ones are default.
  if oldN == newN: return
  if newN < oldN:
    let d = oldN - newN
    for i in first + oldN ..< s.len: s[i - d] = move s[i]
    s.setLen(s.len - d)
  else:
    let d = newN - oldN
    let old = s.len
    s.setLen(old + d)
    for i in countdown(old - 1, first + oldN): s[i + d] = move s[i]
    for i in first + oldN ..< first + newN: s[i] = default(T)

proc respliceSeq*[T](s: var seq[T], first, oldN, newN: int) =
  ## `spliceSeq`, then every entry of the `newN` is reset (per-line caches
  ## whose entries for the changed lines are invalid).
  s.spliceSeq(first, oldN, newN)
  for i in first ..< first + newN: reset s[i]

proc replaceRange*[T](s: var seq[T], first, oldN: int, parts: openArray[T]) =
  ## Replaces `s[first ..< first + oldN]` by `parts` (one move of the tail).
  s.spliceSeq(first, oldN, parts.len)
  for i in 0 ..< parts.len: s[first + i] = parts[i]

const
  UndoByteCap* = 64 * 1024 * 1024
    ## An undo history drops its oldest steps beyond this many bytes of stored
    ## text (the newest step always stays).
