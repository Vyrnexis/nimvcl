## Pure side-by-side alignment. Lines use zero-based source indices, with
## -1 for a filler. Spans are half-open byte offsets into the source line.
import std/[algorithm, strutils]
import ./textutil

type
  DiffSpan* = tuple[first, stop: int]
  DiffRow* = object
    left*, right*: int
    changed*: bool
    leftSpans*, rightSpans*: seq[DiffSpan]
  LineDiff* = object
    left*, right*: seq[string]
    rows*: seq[DiffRow]
    changes*: seq[int]  ## First aligned row of each contiguous change.
  Match = tuple[x, y: int]

proc middle(a, b: seq[string], start, n, m, limit: int): seq[Match] =
  # Bounded Myers. For edit distance d store only its d+1 diagonals,
  # indexed by number of deletions j (diagonal = 2*j-d). If the budget
  # runs out, leave the unmatched middle as a single replacement.
  if n == 0 or m == 0 or abs(n - m) > limit: return
  var trace = @[@[0]]  # equal prefix was already removed
  var budget = 2_000_000
  template insert(prev: seq[int], j: int): bool =
    j == 0 or (j < prev.len and prev[j - 1] < prev[j])
  for d in 1 .. min(limit, n + m):
    var frontier = newSeq[int](d + 1)
    for j in 0 .. d:
      var x = if insert(trace[^1], j): trace[^1][j] else: trace[^1][j - 1] + 1
      var y = x - 2*j + d
      while x < n and y < m and a[start + x] == b[start + y]:
        dec budget
        if budget == 0: return
        inc x
        inc y
      frontier[j] = x
      if x == n and y == m:
        var k = j
        for depth in countdown(d, 1):
          let ins = insert(trace[depth - 1], k)
          if not ins: dec k
          let px = trace[depth - 1][k]
          while x > px + ord(not ins):
            dec x
            dec y
            result.add (start + x, start + y)
          if ins: dec y
          else: dec x
        result.reverse()
        return
    trace.add move(frontier)

iterator matches(a, b: seq[string], limit: int): Match =
  var first = 0
  while first < min(a.len, b.len) and a[first] == b[first]:
    yield (first, first)
    inc first
  var lastA = a.len
  var lastB = b.len
  while lastA > first and lastB > first and a[lastA-1] == b[lastB-1]:
    dec lastA
    dec lastB
  for pair in middle(a, b, first, lastA - first, lastB - first, limit):
    yield pair
  for i in 0 .. a.len - lastA:  # include an end sentinel to flush the final gap
    yield (lastA + i, lastB + i)

proc words(line: string): seq[string] =
  result = @[]
  var i = 0
  while i < line.len:
    let start = i
    let cls = charClass(runeAt(line, i))
    i = nextBoundary(line, i)
    if cls != ccOther:
      while i < line.len and charClass(runeAt(line, i)) == cls:
        i = nextBoundary(line, i)
    result.add line[start ..< i]

proc markWords(row: var DiffRow, left, right: string) =
  # Keep minified files from allocating a token for every byte.
  if left.len + right.len > 16_384: return
  let a = words(left)
  let b = words(right)
  var i, j, x, y: int
  for pair in matches(a, b, 32):
    template mark(parts, idx, pos, target, spans: untyped) =
      let start = pos
      while idx < target:
        pos += parts[idx].len
        inc idx
      if pos > start: spans.add (start, pos)
      if idx < parts.len:
        pos += parts[idx].len
        inc idx
    mark(a, i, x, pair.x, row.leftSpans)
    mark(b, j, y, pair.y, row.rightSpans)

proc linesOf(text: string): seq[string] =
  # Treat CRLF and LF alike, but keep a final newline as an empty last line.
  var invalid = 0
  if text.len > 0: result = repairUtf8(text, invalid).splitLines()

proc lineDiff*(oldText, newText: string): LineDiff =
  result.left = linesOf(oldText)
  result.right = linesOf(newText)
  var i, j: int
  for pair in matches(result.left, result.right, 512):
    if i < pair.x or j < pair.y: result.changes.add result.rows.len
    while i < pair.x or j < pair.y:
      var row = DiffRow(left: -1, right: -1, changed: true)
      if i < pair.x: row.left = i
      if j < pair.y: row.right = j
      if row.left >= 0 and row.right >= 0:
        row.markWords(result.left[i], result.right[j])
      result.rows.add move(row)
      if i < pair.x: inc i
      if j < pair.y: inc j
    if i < result.left.len:
      result.rows.add DiffRow(left: i, right: j)
      inc i
      inc j
