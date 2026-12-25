## Word wrap for `CodeEdit`: where a line breaks into rows (`wrapLine`), and
## which row of the document belongs to which line (`WrapMap`). Pure Nim, no SDL.
##
## `WrapMap` keeps one number per line, the rows it takes, and a Fenwick tree over
## the lines that are not folded away, so a row is found in O(log n) for any
## size of document. The break positions are not kept: they are cheap to work
## out again for the few lines in view.

import ./textutil

type
  MeasureCluster* = proc(text: string, a, b: int): float32 {.closure.}
    ## Width of the one non-ASCII character `text[a ..< b]`.

  WrapRule* = object
    width*: float32               ## a row holds this much (<= 0: no wrapping)
    advance*: float32             ## width of every ASCII character
    tabWidth*: int                ## in characters
    measure*: MeasureCluster

  WrapMap* = ref object
    rows: seq[int32]              ## per line, folded or not
    tree: seq[int32]              ## Fenwick tree over the rows of visible lines
    total: int
    dirty: bool                   ## `tree` and `total` must be rebuilt
    hidden: seq[tuple[a, b: int]] ## the folded lines `tree` leaves out

func fitsUnbroken(text: string, r: WrapRule): bool =
  ## Quick yes for a line that is surely narrow enough: most of them. No byte is
  ## wider than one advance, except a tab.
  let room = int((r.width + 0.01'f32) / r.advance)
  if text.len > room: return false
  if text.len * r.tabWidth <= room: return true
  var tabs = 0
  for ch in text: tabs += ord(ch == '\t')
  text.len + tabs * (r.tabWidth - 1) <= room

proc wrapLine*(text: string, r: WrapRule, starts: var seq[int], indent: var float32) =
  ## Breaks `text` into rows. `starts` gets the byte index of every row but the
  ## first (empty: one row), `indent` the x where those rows begin: that of the
  ## text of the line, so wrapped code keeps its shape, but at most half a row.
  ##
  ## A row ends after a blank or next to a CJK character, or, in a word longer
  ## than a row, anywhere. One blank may stick out at the right, so that a
  ## row never begins with the space that ended the last word.
  starts.setLen 0
  indent = 0
  if r.width <= 0 or r.advance <= 0 or text.fitsUnbroken(r): return
  let limit = r.width + 0.01'f32
  let tabPx = r.advance * float32(r.tabWidth)
  var first = true                # still in the leading blanks
  var rowStart = 0
  var breakAt = 0                 # best place for the next row to begin
  var x = 0'f32
  var i = 0
  while i < text.len:
    let ch = text[i]
    var j = i + 1
    var w = r.advance
    if ch == '\t':
      w = tabPx - (x - tabPx * float32(int(x / tabPx + 0.001'f32)))
    elif ch >= '\x80' or (j < text.len and text[j] >= '\x80'):
      j = nextCluster(text, i)
      if j > i + 1: w = r.measure(text, i, j)
      if ch >= '\xE3': breakAt = i
    let blank = ch == ' ' or ch == '\t'
    if first and not blank:
      first = false
      indent = min(x, r.width / 2)
    if x + w > limit and i > rowStart:
      let next = if blank: j elif breakAt > rowStart: breakAt else: i
      if next >= text.len: break
      starts.add next
      rowStart = next
      i = next
      x = indent
      continue
    x += w
    i = j
    if (blank and not first) or ch >= '\xE3': breakAt = j

proc newWrapMap*(lines: int): WrapMap =
  ## A map of `lines` lines of one row each.
  result = WrapMap(rows: newSeq[int32](lines), dirty: true)
  for i in 0 ..< lines: result.rows[i] = 1

func lineCount*(m: WrapMap): int = m.rows.len
func rowsOf*(m: WrapMap, line: int): int = int(m.rows[line])
  ## The rows of `line`, also while it is folded away.

func isHidden(m: WrapMap, line: int): bool =
  var lo = 0
  var hi = m.hidden.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    if m.hidden[mid].b < line: lo = mid + 1 else: hi = mid
  lo < m.hidden.len and m.hidden[lo].a <= line

proc setRows*(m: WrapMap, line, n: int) =
  let d = int32(n) - m.rows[line]
  if d == 0: return
  m.rows[line] = int32(n)
  if m.dirty or m.isHidden(line): return
  m.total += int(d)
  var i = line + 1
  while i <= m.rows.len:
    m.tree[i] += d
    i += i and -i

proc splice*(m: WrapMap, first, oldN, newN: int) =
  ## `oldN` lines from `first` became `newN`. Give the new ones their rows.
  if oldN == newN: return
  m.rows.respliceSeq(first, oldN, newN)
  for i in first ..< first + newN: m.rows[i] = 1
  m.dirty = true

proc setHidden*(m: WrapMap, ranges: openArray[tuple[a, b: int]]) =
  ## The folded lines: sorted, disjoint ranges.
  if m.hidden == ranges: return
  m.hidden = @ranges
  m.dirty = true

proc ensure(m: WrapMap) =
  if not m.dirty: return
  m.dirty = false
  let n = m.rows.len
  m.tree.setLen n + 1
  m.tree[0] = 0
  m.total = 0
  var k = 0
  for i in 0 ..< n:
    while k < m.hidden.len and m.hidden[k].b < i: inc k
    let r = if k < m.hidden.len and m.hidden[k].a <= i: 0'i32 else: m.rows[i]
    m.tree[i + 1] = r
    m.total += int(r)
  for i in 1 .. n:
    let j = i + (i and -i)
    if j <= n: m.tree[j] += m.tree[i]

proc rowCount*(m: WrapMap): int =
  m.ensure()
  m.total

proc lineToRow*(m: WrapMap, line: int): int =
  ## The first row of `line`; for a folded line the last row of its header.
  m.ensure()
  result = 0
  var i = line
  while i > 0:
    result += int(m.tree[i])
    i -= i and -i
  if m.isHidden(line): dec result

proc rowToLine*(m: WrapMap, row: int): tuple[line, k: int] =
  ## The line on `row`, and which of its rows that is.
  m.ensure()
  var step = 1
  while step * 2 <= m.rows.len: step *= 2
  var at = 0
  var rest = clamp(row, 0, max(m.total - 1, 0))
  while step > 0:
    if at + step <= m.rows.len and int(m.tree[at + step]) <= rest:
      at += step
      rest -= int(m.tree[at])
    step = step shr 1
  (min(at, m.rows.high), rest)
