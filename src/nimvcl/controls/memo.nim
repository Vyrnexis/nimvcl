## `Memo`: a multi-line text editor (VCL TMemo) on top of `ScrollingControl`.
##
## The text model (lines, selection, undo, word logic) lives in
## `memomodel.nim`; this file adds layout, drawing, mouse and keyboard
## handling, scrolling, the caret blink, IME composition and the clipboard.
##
## Text
## ----
## `text` joins the lines with "\n". `lines` is a view onto the lines:
## `memo.lines.add "x"`, `insert`, `delete`, `clear`, `lines[i]`, `lines.count`,
## `for s in memo.lines`. An empty memo has ONE empty line (`lines.count == 1`);
## `lines.add` on a memo that is still pristine (empty text, never edited, no
## line added yet) fills that line instead of adding a second one; after any
## edit or add (also `text = ""`, which makes it pristine again) it appends.
## The line API and `text=` are programmatic: they work when `readOnly` and
## clear the undo history. `selStart`/`selLength` are byte offsets in the
## joined `text`; `caretPos` is `(line, column)` with a BYTE column.
## `maxLength` counts runes of the whole text (a line break is one rune).
##
## Layout
## ------
## Tabs are drawn 4 space-widths wide (a fixed width, not tab stops).
## `wordWrap` wraps lines at the viewport width (after the last space that
## fits, else inside a word) and removes horizontal scrolling; off, long lines
## scroll horizontally. `scrollBars` chooses the axes that may show a bar
## (always automatic: only while the content exceeds the viewport).
##
## Large texts: only the lines in view (plus the caret line) are drawn, and
## per-line widths and wrap breaks are cached and dropped only for the edited
## lines. A Fenwick tree maps lines to visual rows in O(log n) (wrap mode),
## the widest line is tracked with a count of the lines at that width (so
## editing never needs a rescan unless the last widest line got narrower), and
## positions are float64, so a million lines scroll to the exact pixel.
## Up to 500 lines everything is measured at once and the scroll range is
## always exact. A bigger document is measured in the background, a few
## milliseconds at a time (a timer, so typing and scrolling stay responsive):
## the horizontal extent (no wrap) and the row count (`wordWrap`) are exact for
## the lines measured so far and converge to the exact value within a fraction
## of a second (about 1 s per million lines); `extentsExact` tells when the
## sweep is done, `measureAll` finishes it synchronously (tests, or before
## reading `visualRowCount` of a huge text). While wrapping, the view stays
## anchored on the same text when the rows above it are measured.
##
## Keys
## ----
## Arrows, Home/End (line, or visual line when wrapping), Ctrl+Home/End,
## PgUp/PgDn, Ctrl+Left/Right (word); Shift extends. Up/Down keep the pixel
## column. Backspace/Delete (Ctrl = word), Ctrl+A/C/X/V/Z/Y, Ctrl+Shift+Z,
## Ctrl+Insert, Shift+Insert, Shift+Delete. Enter inserts a line break when
## `wantReturns` (default true; the key is then consumed, so it never reaches a
## default button), Tab inserts a TAB when `wantTabs` (default false; else
## focus moves). Mouse: click, drag (auto-scrolls outside), Shift+click, double
## click selects a word, triple click a line.
##
## IME: the composition is drawn inline at the caret and underlined; the commit
## arrives as text input. The clipboard hooks are those of `Edit`
## (`editClipboardGet` / `editClipboardSet`).

import std/[monotimes, times, strutils]
import ../graphics/context
import ../core/[timer, form]
import ./common, ./scrolling, ./memomodel, ./edit, ./textutil, ./search, ./findbar
export memomodel.MemoPos, scrolling, search.SearchOptions, search.RegexError

type
  MemoScrollBars* = enum msNone, msHorizontal, msVertical, msBoth

  LineLayout = object
    valid: bool
    wrapW: float32            ## wrap width this layout was made for (0: none)
    width: float32            ## width of the whole line (no wrap)
    breaks: seq[int32]        ## byte start of visual lines 1 ..

  Memo* = ref object of ScrollingControl
    fBorder: BorderStyle
    fAlignment: HAlign
    model: MemoModel
    layouts: seq[LineLayout]
    fRows: seq[int32]         ## visual rows per line (wrap mode)
    fFen: seq[int32]          ## Fenwick tree over fRows
    fTotalRows: int
    fFenDirty: bool           ## fRows changed in size: the tree is rebuilt on its next use
    fUpdating: int            ## beginUpdate nesting
    fUpdDirty: bool           ## something changed while updating
    fMaxW: float32            ## widest measured line (no wrap)
    fMaxCount: int            ## measured lines whose width equals fMaxW
    fMaxDirty: bool           ## the last widest line changed: fMaxW is only an upper bound
    fSweep: int               ## lines [0, fSweep) are all measured (background sweep)
    sweeper: Timer
    fWrapW: float32
    fWrap, fWantTabs, fWantReturns, fFollowEnd, fFollowPending: bool
    fHideSelection: bool
    fModified: bool
    fScrollBars: MemoScrollBars
    fPlaceholder: string
    fEol: bool                ## caret drawn at the end of the previous visual line
    fDesiredX: float32        ## pixel column kept by Up/Down; < 0: none
    fPreparing, fChanged, fSelChanged, fLastMeasure: bool
    fPristine: bool           ## empty and untouched: `lines.add` fills line 0
    fLastFont: FontSpec
    fLastRowH: float32
    caretOn: bool
    blink, dragTimer: Timer
    dragging: bool
    dragX, dragY: float32
    composition: string
    compCursor: int
    compLine, compCol: int
    lastDblAt: MonoTime
    lastDblX, lastDblY: float32
    fFindText: string
    fFindOpts: SearchOptions
    fSearch: Searcher
    fFindBar: FindBar
    fFindStatusDirty: bool
    onChange*: NotifyEvent
    onSelectionChange*: NotifyEvent

  MemoLines* = object
    m: Memo

const
  BlinkMs = 530
  DragScrollMs = 45
  PadX = 6'f32
  PadY = 4'f32
  FullMeasureLines = 500
  TabSpaces = 4
  BreakMark = 5'f32           ## width of the selected line break
  MatchColor = hex"#f59e0b"   ## match highlight tint (as in CodeEdit / TextView)
  MaxCountScanLines = 20_000  ## the counter looks at no more lines after each key

# ----------------------------------------------------------------- metrics


proc tw(e: Memo, s: string): float32 =
  ## Raw logical width of a tab-free string.
  if s.len == 0: return 0
  if e.canMeasure:
    let ctx = e.renderCtx
    return ctx.measureWidthDevice(s, e.font) / ctx.scale
  float32(runeCount(s)) * e.font.size * 0.55'f32

proc tabW(e: Memo): float32 =
  if e.canMeasure: float32(TabSpaces) * e.tw(" ")
  else: float32(TabSpaces) * e.font.size * 0.55'f32

proc rowH(e: Memo): float32 =
  if e.canMeasure: ceil(e.renderCtx.fontMetrics(e.font).lineHeight)
  else: ceil(e.font.size * 1.25'f32)

proc fitCount(e: Memo, seg: string, w: float32): int =
  ## Bytes of `seg` (no tabs) that fit in `w` logical px.
  if seg.len == 0 or w <= 0: return 0
  if e.canMeasure:
    let ctx = e.renderCtx
    if w * ctx.scale < 1: return 0       # < 1 device px: SDL_ttf would treat it as unlimited
    return snapIndex(seg, ctx.fitPrefix(seg, e.font, w * ctx.scale))
  let per = max(e.font.size * 0.55'f32, 1'f32)
  var n = 0
  var i = 0
  while i < seg.len and float32(n + 1) * per <= w:
    i = nextBoundary(seg, i)
    inc n
  i

proc slotIn(e: Memo, seg: string, x: float32): int =
  ## Nearest caret slot (byte index) of `seg` (no tabs) for `x`.
  if x <= 0 or seg.len == 0: return 0
  if not e.canMeasure:
    let per = max(e.font.size * 0.55'f32, 1'f32)
    var n = 0
    var i = 0
    while i < seg.len and float32(n) + 0.5 < x / per:
      i = nextCluster(seg, i)
      inc n
    return i
  let ctx = e.renderCtx
  let xd = x * ctx.scale
  let n = snapCluster(seg, ctx.fitPrefix(seg, e.font, xd))
  if n >= seg.len: return seg.len
  let n2 = nextCluster(seg, n)
  let w1 = ctx.measureWidthDevice(seg[0 ..< n], e.font)
  let w2 = ctx.measureWidthDevice(seg[0 ..< n2], e.font)
  if xd - w1 < w2 - xd: n else: n2

proc widthTabs(e: Memo, s: string, a, b: int): float32 =
  ## Width of `s[a ..< b]`, tabs included.
  if b <= a: return 0
  var i = a
  var tab = -1'f32
  while i < b:
    let t = s.find('\t', i, b - 1)
    let stop = if t < 0: b else: t
    if stop > i: result += e.tw(s[i ..< stop])
    if t < 0: break
    if tab < 0: tab = e.tabW
    result += tab
    i = t + 1

proc slotTabs(e: Memo, s: string, a, b: int, x: float32): int =
  ## Nearest caret slot in `[a, b]` of `s` for `x` measured from `a`.
  var i = a
  var base = 0'f32
  let tab = e.tabW
  while i < b:
    let t = s.find('\t', i, b - 1)
    let stop = if t < 0: b else: t
    if t < 0: return i + e.slotIn(s[i ..< b], x - base)
    if stop > i:
      let seg = s[i ..< stop]
      let w = e.tw(seg)
      if x < base + w: return i + e.slotIn(seg, x - base)
      base += w
    if x < base + tab / 2: return t
    if x < base + tab: return t + 1
    base += tab
    i = t + 1
  b

const FitWindow = 512         ## bytes measured at a time when wrapping

proc fitEnd(e: Memo, s: string, a: int, w: float32): int =
  ## End of the longest piece starting at `a` that fits `w` (at least one
  ## rune); `s.len` when the rest fits. Works on windows of the line, so the
  ## cost of a break does not grow with the length of the rest of the line.
  var x = 0'f32
  var i = a
  let tab = e.tabW
  while i < s.len:
    var wEnd = min(s.len, i + FitWindow)
    while wEnd < s.len and (ord(s[wEnd]) and 0xC0) == 0x80: dec wEnd   # not inside a rune
    let t = s.find('\t', i, wEnd - 1)
    let stop = if t < 0: wEnd else: t
    if stop > i:
      let seg = s[i ..< stop]
      let n = e.fitCount(seg, w - x)
      if n < seg.len: return max(i + n, nextBoundary(s, a))
      x += e.tw(seg)
    if t < 0:
      if wEnd >= s.len: return s.len
      i = stop                              # the run goes on in the next window
      continue
    if x + tab > w: return (if t > a: t else: t + 1)
    x += tab
    i = t + 1
  s.len

proc computeBreaks(e: Memo, s: string, w: float32): seq[int32] =
  result = @[]
  var start = 0
  while true:
    let en = e.fitEnd(s, start, w)
    if en >= s.len: break
    var b = en
    if s[en] == ' ': b = en + 1
    else:
      var j = en
      while j > start + 1 and s[j - 1] notin {' ', '\t'}: dec j
      if j > start + 1 or (j == start + 1 and s[start] in {' ', '\t'}): b = j
    if b <= start: b = nextBoundary(s, start)
    if b >= s.len: break
    result.add int32(b)
    start = b

# ---------------------------------------------------------- generic helpers

# ------------------------------------------------------------ rows (Fenwick)

proc rebuildFen(e: Memo) =
  let n = e.model.lineCount
  e.fFenDirty = false
  if not e.fWrap:
    e.fTotalRows = n
    return
  e.fRows.setLen n
  e.fFen.setLen n + 1
  e.fTotalRows = 0
  for i in 0 ..< n:
    if e.fRows[i] <= 0: e.fRows[i] = 1
    e.fFen[i + 1] = e.fRows[i]
    e.fTotalRows += int(e.fRows[i])
  e.fFen[0] = 0
  for i in 1 .. n:
    let j = i + (i and -i)
    if j <= n: e.fFen[j] += e.fFen[i]

proc ensureFen(e: Memo) =
  ## Lines were inserted or deleted (wrap mode): one rebuild covers however
  ## many changes came since the tree was last used.
  if e.fFenDirty: e.rebuildFen()

proc fenPrefix(e: Memo, k: int): int =
  var j = k
  while j > 0:
    result += int(e.fFen[j])
    j -= j and -j

proc fenPush(e: Memo) =
  ## A line with `fRows` already set was appended: extends the tree in O(log n).
  let k = e.fFen.len                     # index of the new line (1-based)
  let r = int(e.fRows[k - 1])
  e.fFen.add int32(r + e.fenPrefix(k - 1) - e.fenPrefix(k - (k and -k)))
  e.fTotalRows += r

proc fenTruncate(e: Memo, n: int) =
  ## The tree for the first `n` lines (the others were cut off the end).
  e.fFen.setLen n + 1
  e.fTotalRows = e.fenPrefix(n)

proc totalRows(e: Memo): int =
  e.ensureFen()
  e.fTotalRows

proc rowStart(e: Memo, line: int): int =
  ## First visual row of `line`.
  if not e.fWrap: return line
  e.ensureFen()
  var k = min(line, e.model.lineCount)
  while k > 0:
    result += int(e.fFen[k])
    k -= k and -k

proc lineAtRow(e: Memo, row: int): int =
  let n = e.model.lineCount
  if not e.fWrap: return clamp(row, 0, n - 1)
  e.ensureFen()
  var pos = 0
  var rem = max(row, 0)
  var pw = 1
  while pw * 2 <= n: pw *= 2
  while pw > 0:
    if pos + pw <= n and int(e.fFen[pos + pw]) <= rem:
      pos += pw
      rem -= int(e.fFen[pos])
    pw = pw div 2
  min(pos, n - 1)

proc setRows(e: Memo, line, nr: int) =
  let d = nr - int(e.fRows[line])
  if d == 0: return
  e.fRows[line] = int32(nr)
  if e.fFenDirty: return                  # the rebuild takes it from fRows
  var k = line + 1
  let n = e.model.lineCount
  while k <= n:
    e.fFen[k] += int32(d)
    k += k and -k
  e.fTotalRows += d

# ------------------------------------------------------------------- text

proc isComposing*(e: Memo): bool = e.composition.len > 0

proc lineText(e: Memo, i: int): string =
  if e.composition.len > 0 and i == e.compLine:
    let l = e.model.line(i)
    let c = min(e.compCol, l.len)
    l[0 ..< c] & e.composition & l[c .. ^1]
  else: e.model.line(i)

proc dropLayout(e: Memo, i: int) =
  ## Line `i` changed: forget its layout (keeps the widest-line bookkeeping and
  ## the background-sweep watermark right).
  if i < 0 or i >= e.layouts.len: return
  if i < e.fSweep: e.fSweep = i
  if e.layouts[i].valid:
    if not e.fWrap and e.layouts[i].width >= e.fMaxW:
      dec e.fMaxCount
      if e.fMaxCount <= 0: e.fMaxDirty = true
    e.layouts[i].valid = false

proc ensureLayout(e: Memo, i: int) =
  if i < 0 or i >= e.layouts.len: return
  if e.layouts[i].valid and e.layouts[i].wrapW == e.fWrapW: return
  let text = e.lineText(i)
  var lay = LineLayout(valid: true, wrapW: e.fWrapW)
  if e.fWrap:
    lay.width = e.widthTabs(text, 0, text.len)
    # a line that fits needs no break search (one measurement instead of many)
    if lay.width > e.fWrapW: lay.breaks = e.computeBreaks(text, e.fWrapW)
    e.setRows(i, lay.breaks.len + 1)
  else:
    lay.width = e.widthTabs(text, 0, text.len)
    if lay.width > e.fMaxW:
      e.fMaxW = lay.width
      e.fMaxCount = 1
      e.fMaxDirty = false          # larger than the old upper bound: exact again
    elif lay.width == e.fMaxW:
      inc e.fMaxCount
      e.fMaxDirty = false
  e.layouts[i] = lay

proc vlineCount(e: Memo, i: int): int =
  e.ensureLayout(i)
  if e.fWrap: e.layouts[i].breaks.len + 1 else: 1

proc vlineBounds(e: Memo, i, k: int, textLen: int): (int, int) =
  let lay = e.layouts[i]
  let a = if k == 0 or not e.fWrap: 0 else: int(lay.breaks[k - 1])
  let b = if e.fWrap and k < lay.breaks.len: int(lay.breaks[k]) else: textLen
  (a, b)

# ---------------------------------------------------------------- geometry

proc wrapWidth(e: Memo): float32 =
  if not e.fWrap: 0'f32 else: max(e.viewport.w - 2 * PadX, 16'f32)

proc invalidateLayouts(e: Memo) =
  for i in 0 ..< e.layouts.len: e.layouts[i].valid = false
  e.fSweep = 0
  e.fMaxW = 0
  e.fMaxCount = 0
  e.fMaxDirty = false

proc rescanMax(e: Memo) =
  ## Exact widest line among the measured lines (O(n), only after the last
  ## widest line became narrower).
  var m = 0'f32
  var c = 0
  for i in 0 ..< e.layouts.len:
    if e.layouts[i].valid:
      let w = e.layouts[i].width
      if w > m:
        m = w
        c = 1
      elif w == m: inc c
  e.fMaxW = m
  e.fMaxCount = c
  e.fMaxDirty = false

proc measureVisible(e: Memo) =
  let n = e.model.lineCount
  if n <= FullMeasureLines:
    for i in 0 ..< n: e.ensureLayout(i)
    if not e.fWrap:
      var w = 0'f32
      for i in 0 ..< n: w = max(w, e.layouts[i].width)
      e.fMaxW = w
      e.fMaxDirty = true            # counts are rebuilt when the text grows past this
    e.fSweep = n
    return
  let rh = e.rowH
  let vp = e.viewport
  let top = e.scrollPosY
  let r0 = max(int(floor((top - PadY) / rh)), 0)
  let r1 = int(ceil((top + float64(vp.h) - PadY) / rh)) + 1
  let l0 = e.lineAtRow(r0)
  let l1 = min(e.lineAtRow(r1), l0 + 300)
  for i in l0 .. l1: e.ensureLayout(i)
  e.ensureLayout(e.model.caret.line)
  if e.fMaxDirty and not e.fWrap: e.rescanMax()

proc kickSweep(e: Memo)

proc prepare(e: Memo) =
  ## Brings caches and the scroll range up to date for the current size,
  ## font, scroll position and text.
  if e.fPreparing: return
  e.fPreparing = true
  defer: e.fPreparing = false
  let meas = e.canMeasure
  let f = e.font
  let rh = e.rowH
  if meas != e.fLastMeasure or f.family != e.fLastFont.family or
     f.size != e.fLastFont.size or f.style != e.fLastFont.style or rh != e.fLastRowH:
    e.fLastMeasure = meas
    e.fLastFont = f
    e.fLastRowH = rh
    e.fMaxW = 0
    e.invalidateLayouts()
  for _ in 0 ..< 3:
    let w = e.wrapWidth
    if w != e.fWrapW:
      e.fWrapW = w
      e.invalidateLayouts()
    let bx = e.scrollPosX
    let by = e.scrollPosY
    e.measureVisible()
    let vp = e.viewport
    let cw = if e.fWrap: 0.0 else: float64(e.fMaxW) + 2 * float64(PadX) + 1
    let ch = float64(e.totalRows) * float64(rh) + 2 * float64(PadY)
    e.setContentSize(cw, ch)
    if e.wrapWidth == e.fWrapW and e.scrollPosX == bx and
       e.scrollPosY == by and e.viewport.h == vp.h:
      break
  e.kickSweep()

method scrollLineSize*(e: Memo): SizeF = sizeF(32, max(e.rowH, 1))

# ------------------------------------------------- background measurement

const
  SweepMs = 4                  ## timer interval of the background sweep
  SweepBudgetMs = 5.0          ## work per tick

proc sweepStep(e: Memo, budgetMs: float): bool =
  ## Measures unmeasured lines for about `budgetMs`; true when all are done.
  let n = e.model.lineCount
  if n <= FullMeasureLines:
    e.prepare()
    return true
  e.prepare()                            # current wrap width and viewport
  if e.fSweep >= n: return true
  let t0 = getMonoTime()
  let rh = float64(max(e.rowH, 1))
  # keep the text in view anchored when rows above it change (wrap mode)
  let anchor = e.lineAtRow(max(int(floor((e.scrollPosY - float64(PadY)) / rh)), 0))
  let r0 = e.rowStart(anchor)
  var i = e.fSweep
  var cnt = 0
  while i < n:
    e.ensureLayout(i)
    inc i
    inc cnt
    if (cnt and 31) == 0 and
       float((getMonoTime() - t0).inMicroseconds) > budgetMs * 1000: break
  e.fSweep = i
  if e.fMaxDirty and not e.fWrap: e.rescanMax()
  e.prepare()                            # new content size
  if e.fWrap:
    let dr = e.rowStart(anchor) - r0
    if dr != 0: e.scrollBy(0, float64(dr) * rh)
  i >= n

proc kickSweep(e: Memo) =
  ## Starts the background sweep when a big text has unmeasured lines.
  if e.model.lineCount <= FullMeasureLines or e.fSweep >= e.model.lineCount: return
  if not e.isShowing:
    if e.sweeper != nil: e.sweeper.enabled = false
    return
  if e.sweeper == nil:
    e.sweeper = newTimer(nil, SweepMs)
    e.sweeper.onTimer = proc(t: Timer) =
      if not e.isShowing or e.sweepStep(SweepBudgetMs): t.enabled = false
  if not e.sweeper.enabled: e.sweeper.enabled = true

proc extentsExact*(e: Memo): bool =
  ## True when every line is measured, so the scroll range (widest line, or
  ## the visual row count with `wordWrap`) is exact. Always true up to 500
  ## lines; bigger texts converge in the background after loading, editing
  ## the first lines or resizing a wrapped memo.
  e.prepare()
  e.model.lineCount <= FullMeasureLines or e.fSweep >= e.model.lineCount

proc measureAll*(e: Memo) =
  ## Finishes the background measurement now (a million lines take about a
  ## second). Afterwards `extentsExact` is true.
  discard e.sweepStep(1e12)

method contentScrolled*(e: Memo) =
  procCall contentScrolled(ScrollingControl(e))
  if not e.fPreparing: e.prepare()

method doResize*(e: Memo) =
  procCall doResize(ScrollingControl(e))
  e.prepare()

proc caretDisplayCol(e: Memo): int =
  let c = e.model.caret
  if e.composition.len > 0 and c.line == e.compLine: e.compCol + e.compCursor
  else: c.col

proc alignOffset(e: Memo, lineW: float32): float32 {.inline.} =
  if e.fAlignment == taLeft: return 0'f32
  let avail = max(e.viewport.w - 2 * PadX, 0'f32)
  if lineW >= avail: return 0'f32
  case e.fAlignment
  of taLeft: 0'f32
  of taCenter: floor((avail - lineW) / 2)
  of taRight: avail - lineW

proc rowAlignOffset(e: Memo, line: int, text: string, a, b: int): float32 =
  if e.fAlignment == taLeft: return 0'f32
  let w = if e.fWrap: e.widthTabs(text, a, b) else: e.layouts[line].width
  e.alignOffset(w)

proc rowAndX(e: Memo, line, col: int, eol: bool): (int, float32) =
  ## Visual row and x (from the text origin) of byte `col` of `line` (displayed text).
  e.ensureLayout(line)
  let text = e.lineText(line)
  var k = 0
  if e.fWrap:
    let br = e.layouts[line].breaks
    while k < br.len and int(br[k]) <= col: inc k
    if eol and k > 0 and int(br[k - 1]) == col: dec k
  let (a, b) = e.vlineBounds(line, k, text.len)
  let ox = e.rowAlignOffset(line, text, a, b)
  (e.rowStart(line) + k, ox + e.widthTabs(text, a, min(col, text.len)))

proc posAtRowX(e: Memo, row: int, x: float32): (MemoPos, bool) =
  ## Model position nearest to visual `row` and `x` (from the text origin).
  let r = clamp(row, 0, max(e.totalRows - 1, 0))
  let line = e.lineAtRow(r)
  let n = e.vlineCount(line)
  let k = clamp(r - e.rowStart(line), 0, n - 1)
  let text = e.model.line(line)
  let (a, b) = e.vlineBounds(line, k, text.len)
  let ox = e.rowAlignOffset(line, text, a, b)
  var col = e.slotTabs(text, a, b, x - ox)
  var eol = false
  if k < n - 1 and col >= b:
    col = b
    eol = true
  ((line, col), eol)

proc textOrigin(e: Memo): PointF =
  ## Origin of the text (row 0, x 0) in client coordinates. Use `rowTop` for
  ## the y of a row of a big text: it subtracts in float64.
  let vp = e.viewport
  pointF(vp.x + PadX - e.scrollPos.x, vp.y + PadY - e.scrollPos.y)

proc rowTop(e: Memo, row: int): float32 =
  ## Client y of visual row `row` (exact for millions of rows).
  e.viewport.y + float32(float64(PadY) + float64(row) * float64(e.rowH) - e.scrollPosY)

proc rowAtY(e: Memo, y: float32): int =
  ## Visual row under client y (float64 arithmetic).
  int(floor((float64(y - e.viewport.y) - float64(PadY) + e.scrollPosY) /
            float64(max(e.rowH, 1))))

proc posAtPoint*(e: Memo, x, y: float32): MemoPos =
  ## Model position a click at client (x, y) would put the caret on.
  e.prepare()
  let o = e.textOrigin
  e.posAtRowX(e.rowAtY(y), x - o.x)[0]

proc caretRect*(e: Memo): RectF =
  ## The caret in client coordinates (1 px wide, one text row tall).
  e.prepare()
  let c = e.model.caret
  let (row, x) = e.rowAndX(c.line, e.caretDisplayCol, e.fEol)
  let o = e.textOrigin
  rectF(o.x + x, e.rowTop(row), 1, e.rowH)

proc scrollCaretIntoView*(e: Memo) =
  ## Scrolls the minimum distance that shows the caret.
  e.prepare()
  let c = e.model.caret
  let (row, x) = e.rowAndX(c.line, e.caretDisplayCol, e.fEol)
  let m = min(24'f32, max(e.viewport.w / 4, 1))
  # the first/last row also reveal the padding above/below the text
  let rh = float64(e.rowH)
  let y0 = if row == 0: 0.0 else: float64(PadY) + float64(row) * rh
  let y1 = float64(PadY) + float64(row + 1) * rh +
           (if row >= e.totalRows - 1: float64(PadY) else: 0.0)
  e.scrollIntoView(float64(PadX + x - m), y0, float64(2 * m + 1), y1 - y0)

# ------------------------------------------------------------------ helpers

proc updateIme(e: Memo) =
  if e.focused:
    let h = e.host
    if h of UiRoot: UiRoot(h).updateTextInput()

proc resetBlink(e: Memo) =
  e.caretOn = true
  if e.blink != nil and e.blink.enabled:
    e.blink.enabled = false
    e.blink.enabled = true

proc updateFindStatus(e: Memo)
proc findNext*(e: Memo, forward = true): bool {.discardable.}

proc touched(e: Memo, follow = true) =
  ## Text, selection, composition or size changed.
  if e.fUpdating > 0:                  # between beginUpdate and endUpdate
    e.fUpdDirty = true
    return
  e.resetBlink()
  e.prepare()
  if follow: e.scrollCaretIntoView()
  e.updateIme()
  e.invalidate()
  if e.fFindStatusDirty and e.fFindBar != nil:
    e.fFindStatusDirty = false
    e.updateFindStatus()
  if e.fChanged:
    e.fChanged = false
    e.notifyValue(done = not e.focused)
    if e.onChange != nil: e.onChange(e)
  if e.fSelChanged:
    e.fSelChanged = false
    if e.onSelectionChange != nil: e.onSelectionChange(e)

proc stopDrag(e: Memo) =
  e.dragging = false
  if e.dragTimer != nil: e.dragTimer.enabled = false

proc modelChanged(e: Memo, first, oldN, newN: int) =
  e.fChanged = true
  e.fPristine = false
  if e.fSearch != nil: e.fFindStatusDirty = true
  for i in first ..< min(first + oldN, e.layouts.len): e.dropLayout(i)
  if oldN != newN:
    e.layouts.spliceSeq(first, oldN, newN)
    if e.fWrap:
      e.fRows.spliceSeq(first, oldN, newN)
      for i in first ..< first + newN: e.fRows[i] = 1
  e.fSweep = min(e.fSweep, first)
  for i in first + min(oldN, newN) ..< first + newN:
    e.layouts[i] = LineLayout()
  if oldN != newN:
    let count = e.model.lineCount
    if not e.fWrap: e.rebuildFen()
    elif e.fFenDirty: discard                # rebuilt once, when next needed
    elif oldN == 0 and first == count - newN and e.fFen.len == first + 1:
      for _ in 0 ..< newN: e.fenPush()       # appended at the end: O(log n) each
    elif newN == 0 and first == count and e.fFen.len == count + oldN + 1:
      e.fenTruncate count                    # cut off the end
    else: e.fFenDirty = true
  if newN <= 16:                  # a small edit: measure it now, extents stay exact
    for i in first ..< min(first + newN, e.layouts.len): e.ensureLayout(i)

# ------------------------------------------------------------ construction

func borderStyle*(x: Memo): BorderStyle = x.fBorder
proc `borderStyle=`*(x: Memo, v: BorderStyle) =
  ## `bsSingle` (default): the usual border and focus ring; `bsNone`: none,
  ## so the control can sit flush in a panel.
  if v == x.fBorder: return
  x.fBorder = v
  x.invalidate()

func alignment*(e: Memo): HAlign = e.fAlignment
proc `alignment=`*(e: Memo, v: HAlign) =
  ## Horizontal alignment of each visual line and the placeholder. Lines wider
  ## than the viewport behave as left aligned.
  if v == e.fAlignment: return
  e.fAlignment = v
  e.invalidate()

proc initMemo*(e: Memo, owner: Component = nil) =
  e.initScrollingControl(owner)
  e.fBorder = bsSingle
  e.model = newMemoModel()
  e.layouts = @[LineLayout()]
  e.fFen = @[0'i32, 1]
  e.fRows = @[1'i32]
  e.fTotalRows = 1
  e.fWantReturns = true
  e.fPristine = true
  e.fScrollBars = msBoth
  e.fDesiredX = -1
  e.tabStop = true
  e.cursor = crIBeam
  e.padding = spacing(1)
  e.setBounds(0, 0, 240, 120)
  e.model.onChanged = proc(first, oldN, newN: int) = e.modelChanged(first, oldN, newN)
  e.model.onSelection = proc() = e.fSelChanged = true

proc newMemo*(parent: Container = nil, text = "", left = 0'f32, top = 0'f32,
              width = -1'f32, height = -1'f32): Memo {.discardable.} =
  new result
  result.initMemo(parent)
  if text.len > 0:
    result.model.setText(text)
    result.fChanged = false
  placeControl(result, parent, left, top, width, height)

# -------------------------------------------------------------- properties

proc text*(e: Memo): string = e.model.text
proc isAtEnd(e: Memo): bool =
  e.prepare()
  e.scrollPosY >= e.maxScrollY - 2.0

proc scrollToEnd(e: Memo) =
  e.prepare()
  e.scrollTo(e.scrollPosX, e.maxScrollY)

proc `text=`*(e: Memo, v: string) =
  ## Replaces the text (caret to the start, undo history cleared, scrolled to
  ## the top unless `followEnd` keeps it at the end). Fires `onChange` when the
  ## text differs.
  let stayEnd = e.fFollowEnd and e.isAtEnd()
  if e.composition.len > 0:
    e.composition = ""
    if e.layouts.len > 0: e.dropLayout(min(e.compLine, e.layouts.high))
  e.stopDrag()
  e.fMaxDirty = true
  let same = not e.model.setText(v)     # compared after sanitising / maxLength
  if same: e.fChanged = false
  e.fModified = false
  e.fPristine = e.model.lineCount == 1 and e.model.line(0).len == 0
  if stayEnd:
    e.touched(follow = false)
    if e.fUpdating > 0: e.fFollowPending = true
    else: e.scrollToEnd()
  else:
    e.touched()

proc beginUpdate*(e: Memo) =
  ## Batches changes: no layout, scrolling, repaint or `onChange` until the
  ## matching `endUpdate` (nestable). Appending many lines in between stays
  ## linear.
  inc e.fUpdating

proc endUpdate*(e: Memo) =
  ## Ends a `beginUpdate`; the outermost call does the one refresh (and fires
  ## `onChange` once when the text changed).
  if e.fUpdating == 0: return
  dec e.fUpdating
  if e.fUpdating == 0 and e.fUpdDirty:
    e.fUpdDirty = false
    e.touched(follow = false)
    if e.fFollowPending:
      e.fFollowPending = false
      e.scrollToEnd()

proc lineCount*(e: Memo): int = e.model.lineCount
proc lineAt*(e: Memo, i: int): string = e.model.line(i)

proc wordWrap*(e: Memo): bool = e.fWrap
proc `wordWrap=`*(e: Memo, v: bool) =
  if v == e.fWrap: return
  e.fWrap = v
  e.fEol = false
  e.fMaxW = 0
  e.fWrapW = -1
  e.fRows.setLen 0
  e.fRows.setLen e.model.lineCount
  e.rebuildFen()
  e.invalidateLayouts()
  e.prepare()
  e.touched()

func hideSelection*(e: Memo): bool = e.fHideSelection
proc `hideSelection=`*(e: Memo, v: bool) =
  ## When true, an unfocused memo does not paint its selection (default false).
  if v == e.fHideSelection: return
  e.fHideSelection = v
  e.invalidate()

func modified*(e: Memo): bool = e.fModified
  ## True after a user edit; false after `text=` or `lines=`. Settable.
proc `modified=`*(e: Memo, v: bool) = e.fModified = v

proc readOnly*(e: Memo): bool = e.model.readOnly
proc `readOnly=`*(e: Memo, v: bool) =
  if v == e.model.readOnly: return
  e.model.readOnly = v
  if v: e.composition = ""
  e.updateIme()
  e.invalidate()

proc maxLength*(e: Memo): int = e.model.maxLength
proc `maxLength=`*(e: Memo, v: int) = e.model.maxLength = v

proc wantTabs*(e: Memo): bool = e.fWantTabs
proc `wantTabs=`*(e: Memo, v: bool) = e.fWantTabs = v
proc wantReturns*(e: Memo): bool = e.fWantReturns
proc `wantReturns=`*(e: Memo, v: bool) = e.fWantReturns = v
func followEnd*(e: Memo): bool = e.fFollowEnd
proc `followEnd=`*(e: Memo, v: bool) = e.fFollowEnd = v
  ## When true, text appended while the memo is scrolled to the end keeps it
  ## there, as in a log (default false).

proc scrollBars*(e: Memo): MemoScrollBars = e.fScrollBars
proc `scrollBars=`*(e: Memo, v: MemoScrollBars) =
  e.fScrollBars = v
  e.hScrollMode = if v in {msHorizontal, msBoth}: sbmAuto else: sbmNever
  e.vScrollMode = if v in {msVertical, msBoth}: sbmAuto else: sbmNever
  e.prepare()

proc placeholder*(e: Memo): string = e.fPlaceholder
proc `placeholder=`*(e: Memo, v: string) =
  if v == e.fPlaceholder: return
  e.fPlaceholder = v
  e.invalidate()
proc textHint*(e: Memo): string = e.fPlaceholder
proc `textHint=`*(e: Memo, v: string) = e.placeholder = v

proc caretPos*(e: Memo): MemoPos = e.model.caret
proc `caretPos=`*(e: Memo, v: MemoPos) =
  e.fEol = false
  e.model.setCaret(v)
  e.touched()
proc caretLine*(e: Memo): int = e.model.caret.line
proc caretCol*(e: Memo): int = e.model.caret.col

proc selStart*(e: Memo): int = e.model.selStart
proc `selStart=`*(e: Memo, v: int) =
  e.fEol = false
  e.model.setCaret(e.model.posAtOffset(v))
  e.touched()
proc selLength*(e: Memo): int = e.model.selLength
func selectionEnd(start, length: int): int =
  # posAtOffset clamps to the document end after this addition.
  let first = max(start, 0)
  first + clamp(length, 0, high(int) - first)

proc `selLength=`*(e: Memo, v: int) =
  let a = e.model.selStartPos
  e.model.select(a, e.model.posAtOffset(selectionEnd(e.model.offsetOf(a), v)))
  e.touched()
proc selText*(e: Memo): string = e.model.selectedText
proc flattenBreaks(s: string): string
proc replaceRange*(e: Memo, first, last: MemoPos, s: string): bool {.discardable.} =
  ## Replaces `[first, last)` with `s` as one undo step. Works when `readOnly`,
  ## respects `maxLength` and `wantReturns`, and fires `onChange`.
  let endPos = if last < first: first else: last
  let stayEnd = e.fFollowEnd and endPos >= e.model.docEnd and e.isAtEnd()
  let t = if e.fWantReturns: s else: flattenBreaks(s)
  result = e.model.replaceRange(first, last, t)
  if result:
    e.fEol = false
    e.fDesiredX = -1
    if stayEnd:
      e.touched(follow = false)
      if e.fUpdating > 0: e.fFollowPending = true
      else: e.scrollToEnd()
    else:
      e.touched()
proc insertText*(e: Memo, s: string): bool {.discardable.} =
  ## Replaces the selection (or inserts at the caret) with `s` as one undo step.
  ## Works when `readOnly`, respects `maxLength` and `wantReturns`, and fires
  ## `onChange`.
  e.replaceRange(e.model.selStartPos, e.model.selEndPos, s)
proc `selText=`*(e: Memo, v: string) =
  ## Replaces the selection (or inserts at the caret) with `v`.
  discard e.insertText(v)
proc select*(e: Memo, start, length: int) =
  let a = e.model.posAtOffset(start)
  e.model.select(a, e.model.posAtOffset(selectionEnd(start, length)))
  e.touched()
proc selectAll*(e: Memo) = e.model.selectAll(); e.touched()
proc clearSelection*(e: Memo) = e.model.setCaret(e.model.caret); e.touched()
proc clear*(e: Memo) = e.text = ""

proc canUndo*(e: Memo): bool = e.model.canUndo
proc canRedo*(e: Memo): bool = e.model.canRedo
proc undo*(e: Memo): bool {.discardable.} =
  result = e.model.undo()
  if result: e.fModified = true
  e.fEol = false
  e.touched()
proc redo*(e: Memo): bool {.discardable.} =
  result = e.model.redo()
  if result: e.fModified = true
  e.fEol = false
  e.touched()

proc copyToClipboard*(e: Memo) =
  if e.model.hasSelection: editClipboardSet(e.model.selectedText)

proc cutToClipboard*(e: Memo) =
  if e.readOnly or not e.model.hasSelection: return
  editClipboardSet(e.model.selectedText)
  if e.model.deleteSelection(): e.fModified = true
  e.fEol = false
  e.fDesiredX = -1
  e.touched()

proc flattenBreaks(s: string): string =
  ## wantReturns = false: every line break (typed, IME or pasted) becomes a space.
  s.replace("\r\n", " ").replace('\n', ' ').replace('\r', ' ')

proc publishPrimary(e: Memo) =
  let m = e.model
  if not m.hasSelection: return
  let a = m.selStartPos
  let b = m.selEndPos
  var total = 0
  if a.line == b.line:
    total = b.col - a.col
  else:
    total = m.lineLen(a.line) - a.col + 1
    var l = a.line + 1
    while l < b.line and total <= MaxPrimarySelectionBytes:
      total += m.lineLen(l) + 1
      inc l
    total += b.col
  if total <= MaxPrimarySelectionBytes:
    editPrimarySet(m.selectedText)

proc pasteFromClipboard*(e: Memo) =
  if e.readOnly: return
  let s = editClipboardGet()
  if s.len > 0:
    var t = s
    if not e.fWantReturns: t = flattenBreaks(t)
    if e.model.insert(t): e.fModified = true
    e.fEol = false
    e.fDesiredX = -1
    e.touched()

proc topLine*(e: Memo): int =
  ## The first (possibly partial) visible line.
  e.prepare()
  e.lineAtRow(max(int(floor((e.scrollPosY - float64(PadY)) / float64(max(e.rowH, 1)))), 0))

proc visualRowCount*(e: Memo): int =
  ## Visual rows of the (measured) text; equals `lineCount` without wrapping.
  e.prepare()
  e.totalRows

proc visualRowOfCaret*(e: Memo): int =
  e.prepare()
  let c = e.model.caret
  e.rowAndX(c.line, e.caretDisplayCol, e.fEol)[0]

proc rowHeight*(e: Memo): float32 = e.rowH

proc compositionText*(e: Memo): string = e.composition
proc showsPlaceholder*(e: Memo): bool =
  e.model.lineCount == 1 and e.model.line(0).len == 0 and e.composition.len == 0 and
    e.fPlaceholder.len > 0
proc caretVisible*(e: Memo): bool =
  let h = e.host
  e.caretOn and e.focused and e.isEnabled and
    not (h of UiRoot and UiRoot(h).windowInactive)

# -------------------------------------------------------------- lines view

func lines*(e: Memo): MemoLines = MemoLines(m: e)
proc count*(l: MemoLines): int = l.m.model.lineCount
proc len*(l: MemoLines): int = l.m.model.lineCount
proc `[]`*(l: MemoLines, i: int): string = l.m.model.line(i)
proc programmatic(e: Memo) = e.touched(follow = false)
proc `[]=`*(l: MemoLines, i: int, s: string) =
  l.m.model.setLine(i, s)
  l.m.programmatic()
proc insert*(l: MemoLines, i: int, s: string) =
  l.m.model.insertLine(i, s)
  l.m.programmatic()
proc add*(l: MemoLines, s: string) =
  let stayEnd = l.m.fFollowEnd and l.m.isAtEnd()
  let m = l.m.model
  if l.m.fPristine and m.lineCount == 1 and m.line(0).len == 0:
    m.setText(s)                        # splits at "\n" like a later add does
  else: m.insertLine(m.lineCount, s)
  l.m.programmatic()
  if stayEnd:
    if l.m.fUpdating > 0: l.m.fFollowPending = true
    else: l.m.scrollToEnd()
proc addStrings*(l: MemoLines, items: openArray[string]) =
  ## Appends the strings as lines (each splits at "\n" like `add`) as one
  ## change: one `onChange`, one layout. The caret, the selection and the undo
  ## history stay (a pristine memo is filled like `add` does).
  if items.len == 0: return
  let stayEnd = l.m.fFollowEnd and l.m.isAtEnd()
  let m = l.m.model
  if l.m.fPristine and m.lineCount == 1 and m.line(0).len == 0:
    var t = items[0]
    for i in 1 ..< items.len: t.add '\n' & items[i]
    m.setText(t)
    l.m.programmatic()
    if stayEnd:
      if l.m.fUpdating > 0: l.m.fFollowPending = true
      else: l.m.scrollToEnd()
    return
  m.appendLines(items)
  l.m.programmatic()
  if stayEnd:
    if l.m.fUpdating > 0: l.m.fFollowPending = true
    else: l.m.scrollToEnd()
proc delete*(l: MemoLines, i: int) =
  l.m.model.deleteLineAt(i)
  l.m.programmatic()
proc clear*(l: MemoLines) = l.m.text = ""
proc text*(l: MemoLines): string = l.m.text
proc `text=`*(l: MemoLines, s: string) = l.m.text = s
iterator items*(l: MemoLines): string =
  for i in 0 ..< l.m.model.lineCount: yield l.m.model.line(i)

# ------------------------------------------------------------------ methods

method canFocus*(e: Memo): bool = e.isVisible and e.isEnabled
method wantsTextInput*(e: Memo): bool = not e.model.readOnly
method textInputRect*(e: Memo): RectF = e.caretRect

method hasEditMenu*(e: Memo): bool = true

method editCommands*(e: Memo): set[EditCommand] =
  result = {}
  let sel = e.model.hasSelection
  if sel: result.incl cmdCopy
  if e.model.docEnd != (0, 0): result.incl cmdSelectAll
  if e.readOnly: return
  result.incl cmdPaste
  if sel: result = result + {cmdCut, cmdDelete}
  if e.canUndo: result.incl cmdUndo
  if e.canRedo: result.incl cmdRedo

method runEditCommand*(e: Memo, cmd: EditCommand) =
  case cmd
  of cmdNone: discard
  of cmdUndo: e.undo()
  of cmdRedo: e.redo()
  of cmdCut: e.cutToClipboard()
  of cmdCopy: e.copyToClipboard()
  of cmdPaste: e.pasteFromClipboard()
  of cmdDelete:
    if e.model.deleteSelection():
      e.fModified = true
      e.fEol = false
      e.fDesiredX = -1
      e.touched()
  of cmdSelectAll: e.selectAll()

method preferredSize*(e: Memo): SizeF = sizeF(e.width, e.height)

method doEnter*(e: Memo) =
  procCall doEnter(ScrollingControl(e))
  if e.blink == nil:
    e.blink = newTimer(nil, BlinkMs)
    e.blink.onTimer = proc(t: Timer) =
      if not e.isShowing:
        t.enabled = false
        return
      let h = e.host
      if not e.focused or (h of UiRoot and UiRoot(h).windowInactive): return
      e.caretOn = not e.caretOn
      e.invalidate(e.caretRect.inflate(1, 1))   # only the caret area
  e.caretOn = true
  e.blink.enabled = e.isShowing
  e.touched(follow = false)

method visibilityChanged*(e: Memo) =
  if e.blink != nil and e.focused:
    e.blink.enabled = e.isShowing
    if e.isShowing: e.caretOn = true
  if not e.isShowing:
    if e.sweeper != nil: e.sweeper.enabled = false
    e.stopDrag()
  else:
    e.kickSweep()
  procCall visibilityChanged(ScrollingControl(e))

method hasValue*(e: Memo): bool = true
method valueText*(e: Memo): string = e.text
method setValueText*(e: Memo, s: string): bool =
  if s != e.text: e.text = s
  true

method doExit*(e: Memo) =
  if e.composition.len > 0:
    e.composition = ""
    e.dropLayout(min(e.compLine, e.layouts.high))
  e.stopDrag()
  if e.blink != nil: e.blink.enabled = false
  e.caretOn = false
  procCall doExit(ScrollingControl(e))
  e.invalidate()

proc `memo=`*(b: FindBar, m: Memo)

method releaseResources*(e: Memo) =
  ## `free` stops the memo's timers and detaches any linked `FindBar`.
  e.stopDrag()
  if e.fFindBar != nil: e.fFindBar.memo = nil
  for t in [e.blink, e.dragTimer, e.sweeper]:
    if t != nil: t.free()
  procCall releaseResources(ScrollingControl(e))

method doMouseDown*(e: Memo, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  procCall doMouseDown(Control(e), button, shift, x, y)
  if e.composition.len > 0: return
  if button == mbMiddle:
    if e.readOnly: return
    let s = editPrimaryGet()
    if s.len == 0: return
    e.prepare()
    e.model.setCaret(e.posAtPoint(x, y))
    var t = s
    if not e.fWantReturns: t = flattenBreaks(t)
    if e.model.insert(t): e.fModified = true
    e.fEol = false
    e.fDesiredX = -1
    e.touched()
    return
  if button != mbLeft: return
  let m = e.model
  let now = getMonoTime()
  e.fDesiredX = -1
  e.fEol = false
  if ssDouble in shift:
    m.selectWord(e.posAtPoint(x, y))
    e.lastDblAt = now
    e.lastDblX = x
    e.lastDblY = y
    e.stopDrag()
  elif (now - e.lastDblAt).inMilliseconds < 600 and abs(x - e.lastDblX) <= 4 and
       abs(y - e.lastDblY) <= 4:
    m.selectLine(e.posAtPoint(x, y).line)       # third click of a triple click
    e.lastDblAt = MonoTime()
    e.stopDrag()
  else:
    let p = e.model.snapPos(e.posAtPoint(x, y))
    m.setCaret(p, extend = ssShift in shift)
    # remember the visual-line side of a click at a wrap boundary
    e.prepare()
    let o = e.textOrigin
    e.fEol = e.posAtRowX(e.rowAtY(y), x - o.x)[1]
    e.dragging = true
    e.dragX = x
    e.dragY = y
  e.touched()

proc dragTo(e: Memo) =
  let o = e.textOrigin
  let (p, eol) = e.posAtRowX(e.rowAtY(e.dragY), e.dragX - o.x)
  e.model.setCaret(p, extend = true)
  e.fEol = eol

method doMouseMove*(e: Memo, shift: ShiftState, x, y: float32) =
  procCall doMouseMove(Control(e), shift, x, y)
  if not e.dragging: return
  if ssLeft notin shift:
    e.stopDrag()
    return
  e.dragX = x
  e.dragY = y
  e.prepare()
  e.dragTo()
  let vp = e.viewport
  let outside = y < vp.y or y > vp.bottom or (not e.fWrap and (x < vp.x or x > vp.right))
  if outside:
    if e.dragTimer == nil:
      e.dragTimer = newTimer(nil, DragScrollMs)
      e.dragTimer.onTimer = proc(t: Timer) =
        if not e.dragging: return
        let vp = e.viewport
        let rh = e.rowH
        if e.dragY < vp.y: e.scrollBy(0, -rh)
        elif e.dragY > vp.bottom: e.scrollBy(0, rh)
        if not e.fWrap:
          if e.dragX < vp.x: e.scrollBy(-20, 0)
          elif e.dragX > vp.right: e.scrollBy(20, 0)
        e.prepare()
        e.dragTo()
        e.touched(follow = false)
    e.dragTimer.enabled = true
  elif e.dragTimer != nil:
    e.dragTimer.enabled = false
  e.touched(follow = false)

method doMouseUp*(e: Memo, button: MouseButton, shift: ShiftState, x, y: float32) =
  procCall doMouseUp(Control(e), button, shift, x, y)
  if button == mbLeft:
    e.stopDrag()
    e.publishPrimary()

method captureLost*(e: Memo) =
  e.stopDrag()
  procCall captureLost(ScrollingControl(e))

proc moveVisual(e: Memo, delta: int, extend: bool) =
  ## Up/Down/PgUp/PgDn: by visual rows, keeping the pixel column.
  e.prepare()
  let c = e.model.caret
  let (row, x) = e.rowAndX(c.line, c.col, e.fEol)
  let want = if e.fDesiredX >= 0: e.fDesiredX else: x
  let target = row + delta
  if target < 0:
    e.model.setCaret((0, 0), extend)
    e.fEol = false
  elif target >= e.totalRows:
    e.model.setCaret(e.model.docEnd, extend)
    e.fEol = false
  else:
    let (p, eol) = e.posAtRowX(target, want)
    e.model.setCaret(p, extend)
    e.fEol = eol
  e.fDesiredX = want

proc visualHomeEnd(e: Memo, home, extend: bool) =
  e.prepare()
  let c = e.model.caret
  let n = e.vlineCount(c.line)
  var k = 0
  if e.fWrap:
    let br = e.layouts[c.line].breaks
    while k < br.len and int(br[k]) <= c.col: inc k
    if e.fEol and k > 0 and int(br[k - 1]) == c.col: dec k
  let (a, b) = e.vlineBounds(c.line, k, e.model.lineLen(c.line))
  if home:
    e.model.setCaret((c.line, a), extend)
    e.fEol = false
  else:
    e.model.setCaret((c.line, b), extend)
    e.fEol = k < n - 1

method doKeyDown*(e: Memo, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(e), key, shift)
  if key == Key(0): return
  let m = e.model
  let ctrl = ssCtrl in shift
  let shf = ssShift in shift
  if ssAlt in shift or ssSuper in shift: return
  let keepX = key in [keyUp, keyDown, keyPageUp, keyPageDown]
  let page = max(int(e.viewport.h / max(e.rowH, 1)) - 1, 1)
  let prevAnchor = m.anchor
  let prevCaret = m.caret
  var handled = true
  var follow = true
  if not keepX: e.fDesiredX = -1
  if key == keyLeft:
    e.fEol = false
    if ctrl: m.moveWordLeft(shf) else: m.moveLeft(shf)
  elif key == keyRight:
    e.fEol = false
    if ctrl: m.moveWordRight(shf) else: m.moveRight(shf)
  elif key == keyUp: e.moveVisual(-1, shf)
  elif key == keyDown: e.moveVisual(1, shf)
  elif key == keyPageUp:
    e.scrollBy(0, -float32(page) * e.rowH)
    e.moveVisual(-page, shf)
  elif key == keyPageDown:
    e.scrollBy(0, float32(page) * e.rowH)
    e.moveVisual(page, shf)
  elif key == keyHome:
    e.fEol = false
    if ctrl: m.moveDocStart(shf)
    elif e.fWrap: e.visualHomeEnd(true, shf)
    else: m.moveHome(shf)
  elif key == keyEnd:
    e.fEol = false
    if ctrl: m.moveDocEnd(shf)
    elif e.fWrap: e.visualHomeEnd(false, shf)
    else: m.moveEnd(shf)
  elif key == keyBackspace:
    e.fEol = false
    if m.deleteBackward(word = ctrl): e.fModified = true
  elif key == keyDelete:
    e.fEol = false
    if shf and not ctrl: e.cutToClipboard()
    elif m.deleteForward(word = ctrl): e.fModified = true
  elif key == keyEnter and e.fWantReturns and not m.readOnly and not ctrl:
    e.fEol = false
    if m.insert("\n"): e.fModified = true
  elif key == keyTab and e.fWantTabs and not m.readOnly and not ctrl and not shf:
    e.fEol = false
    if m.insert("\t"): e.fModified = true
  elif key == keyInsert:
    if ctrl and not shf: e.copyToClipboard()
    elif shf and not ctrl: e.pasteFromClipboard()
    else: handled = false
  elif ctrl and key == 'a'.key: m.selectAll()
  elif ctrl and key == 'c'.key: e.copyToClipboard()
  elif ctrl and key == 'x'.key: e.cutToClipboard()
  elif ctrl and key == 'v'.key: e.pasteFromClipboard()
  elif ctrl and key == 'z'.key:
    e.fEol = false
    if shf:
      if m.redo(): e.fModified = true
    elif m.undo(): e.fModified = true
  elif ctrl and key == 'y'.key:
    e.fEol = false
    if m.redo(): e.fModified = true
  elif key == keyF3 and not ctrl and e.fSearch != nil:
    discard e.findNext(not shf)
    follow = false
  else: handled = false
  if handled:
    if m.anchor != prevAnchor or m.caret != prevCaret:
      e.publishPrimary()
    key = Key(0)
    e.touched(follow)

method doKeyPress*(e: Memo, text: var string) =
  procCall doKeyPress(Control(e), text)
  let had = e.composition.len > 0
  if had:
    e.composition = ""
    e.dropLayout(min(e.compLine, e.layouts.high))
  var t = text
  t = t.replace("\t", "")                     # Tab is a key, handled in doKeyDown
  if not e.fWantReturns: t = flattenBreaks(t)
  if t.len > 0 and not e.readOnly:
    e.fEol = false
    e.fDesiredX = -1
    if e.model.insert(t): e.fModified = true
  if had or t.len > 0: e.touched()

method doTextEditing*(e: Memo, text: string, cursor, selLen: int) =
  if e.readOnly: return
  if e.composition.len > 0 or text.len > 0:
    e.dropLayout(min(e.compLine, e.layouts.high))
  e.composition = text
  if text.len > 0:
    if not (e.compLine == e.model.caret.line and e.compCol == e.model.caret.col):
      e.compLine = e.model.caret.line
      e.compCol = e.model.caret.col
    let n = runeCount(text)
    let c = if cursor < 0: n else: min(cursor, n)
    var b = 0
    for _ in 0 ..< c: b = nextBoundary(text, b)
    e.compCursor = b
    e.dropLayout(e.compLine)
  e.touched()

# --------------------------------------------------------------------- paint

proc underline(c: Canvas, x0, x1, baseline: float32, thick: float32, col: Color) =
  let s = c.scale
  let h = max(round(thick * s), 1'f32) / s
  c.fillRect(rectF(x0, baseline, max(x1 - x0, 0), h), col)

proc drawRun(e: Memo, c: Canvas, text: string, a, b: int, x0, y: float32,
             col: Color) =
  ## Draws `text[a ..< b]` with its first byte at x0 (tabs skipped).
  if b <= a: return
  var i = a
  var x = x0
  let tab = e.tabW
  while i < b:
    let t = text.find('\t', i, b - 1)
    let stop = if t < 0: b else: t
    if stop > i:
      let seg = text[i ..< stop]
      c.drawText(seg, e.font, x, y, col)
      x += e.tw(seg)
    if t < 0: break
    x += tab
    i = t + 1

method paint*(e: Memo, c: Canvas) =
  e.prepare()
  let t = e.theme
  let enabled = e.isEnabled
  let foc = e.focused
  let r = e.clientRect
  let bg = e.fieldFill(t, enabled)
  let hot = e.host of UiRoot and UiRoot(e.host).hovered == Control(e)
  let bc =
    if not enabled: t.border
    elif foc: t.accent
    elif hot: t.borderStrong
    else: t.border
  c.fillFrame(r, t, e.fBorder, bg)
  c.strokeFrame(r, t, e.fBorder, bc, t.borderWidth)

  let vp = e.viewport
  let rh = e.rowH
  let font = e.font
  let fm = c.fontMetrics(font)
  let o = e.textOrigin
  let textCol = e.ink(t, bg, enabled)
  let model = e.model
  c.pushClip(vp)

  if e.showsPlaceholder:
    let px = o.x + e.alignOffset(e.tw(e.fPlaceholder))
    c.drawText(e.fPlaceholder, font, px, e.rowTop(0),
               if enabled: legible(t.textMuted, bg) else: t.textDisabled)
  else:
    let n = model.lineCount
    let firstRow = max(int(floor((e.scrollPosY - float64(PadY)) / float64(rh))), 0)
    var line = e.lineAtRow(firstRow)
    var k = firstRow - e.rowStart(line)
    var row = firstRow
    let selA = model.selStartPos
    let selB = model.selEndPos
    let composing = e.composition.len > 0
    let showSel = not composing and selA != selB and enabled and (foc or not e.fHideSelection)
    let selCol = if foc: t.selection else: t.selectionInactive
    let selTxt = if foc: t.selectionText else: textCol
    while line < n and e.rowTop(row) < vp.bottom:
      e.ensureLayout(line)
      let text = e.lineText(line)
      var lineMatches: seq[tuple[a, b: int]] = @[]
      if e.fSearch != nil and not composing:
        for mt in e.fSearch.matchesIn(text):
          lineMatches.add mt
      let nv = if e.fWrap: e.layouts[line].breaks.len + 1 else: 1
      if k >= nv: k = nv - 1
      while k < nv and e.rowTop(row) < vp.bottom:
        let (a, b) = e.vlineBounds(line, k, text.len)
        let y = e.rowTop(row)
        if y + rh > vp.y:
          let rx = o.x + e.rowAlignOffset(line, text, a, b)
          if lineMatches.len > 0:
            for mt in lineMatches:
              let ma = max(mt.a, a)
              let mb = min(mt.b, b)
              if mb > ma:
                let mx = rx + e.widthTabs(text, a, ma)
                let mw = e.widthTabs(text, ma, mb)
                c.fillRect(rectF(mx, y, mw, rh), MatchColor.withAlpha(70))
                c.frameRect(rectF(mx, y, mw, rh), MatchColor.withAlpha(150), 1)
          var lo = 0
          var hi = 0
          var brk = false
          if showSel and line >= selA.line and line <= selB.line:
            lo = if line == selA.line: selA.col else: 0
            hi = if line == selB.line: selB.col else: text.len
            lo = max(lo, a)
            hi = min(hi, b)
            brk = line < selB.line and k == nv - 1
          if showSel and (hi > lo or brk):
            let x0 = rx + (if hi > lo: e.widthTabs(text, a, lo) else: e.widthTabs(text, a, b))
            var wsel = if hi > lo: e.widthTabs(text, lo, hi) else: 0'f32
            if brk: wsel += BreakMark
            c.fillRect(rectF(x0, y, wsel, rh), selCol)
            e.drawRun(c, text, a, lo, rx, y, textCol)
            if hi > lo:
              e.drawRun(c, text, lo, hi, rx + e.widthTabs(text, a, lo), y, selTxt)
              e.drawRun(c, text, hi, b, rx + e.widthTabs(text, a, hi), y, textCol)
          elif b > a:
            e.drawRun(c, text, a, b, rx, y, textCol)
          if composing and line == e.compLine:
            let ca = max(e.compCol, a)
            let cb = min(e.compCol + e.composition.len, b)
            if cb > ca:
              let base = y + fm.ascent + 1.5'f32
              underline(c, rx + e.widthTabs(text, a, ca), rx + e.widthTabs(text, a, cb),
                        base, 1, textCol)
              let sa = max(e.compCol + e.compCursor, a)
              if sa < cb:
                underline(c, rx + e.widthTabs(text, a, sa), rx + e.widthTabs(text, a, cb),
                          base, 2, t.accent)
        inc row
        inc k
      inc line
      k = 0

  if e.caretVisible:
    let s = c.scale
    let cr = e.caretRect
    let cw = max(round(s), 1'f32) / s
    c.fillRect(rectF(floor(cr.x * s) / s, cr.y, cw, cr.h), e.ink(t, bg))
  c.popClip()
  if foc and enabled and e.fBorder != bsNone:
    drawFocusRing(c, r, t)
  procCall paint(Control(e), c)

# ------------------------------------------------------------------ find/replace

func findText*(e: Memo): string =
  ## Current search pattern ("" when no search is active).
  e.fFindText

func searchOptions*(e: Memo): SearchOptions =
  ## Options used by the most recent `find`.
  e.fFindOpts

proc updateFindStatus(e: Memo) =
  if e.fFindBar == nil:
    return
  if e.fSearch == nil:
    let bad = e.fFindText.len > 0
    e.fFindBar.setStatus(if bad: "Invalid pattern" else: "", bad)
    return
  var count = 0
  var current = 0
  let a = e.model.selStartPos
  let b = e.model.selEndPos
  let n = e.model.lineCount
  let scanLines = min(n, MaxCountScanLines)
  var capped = n > MaxCountScanLines
  for line in 0 ..< scanLines:
    let s = e.model.line(line)
    for mt in e.fSearch.matchesIn(s):
      inc count
      if a == (line, mt.a) and b == (line, mt.b):
        current = count
      if count >= 1000 and n > MaxCountScanLines:
        capped = true
        break
    if capped and count >= 1000:
      break
  if count == 0 and capped and e.model.hasSelection:
    e.fFindBar.setStatus("Found")            # past the lines counted
  elif count == 0:
    e.fFindBar.setStatus("No results", true)
  elif current > 0 and not capped:
    e.fFindBar.setStatus($current & " of " & $count)
  elif capped:
    e.fFindBar.setStatus($count & "+ found")
  else:
    e.fFindBar.setStatus($count & " found")

proc stepMatch(e: Memo, forward: bool, start: MemoPos): bool =
  let n = e.model.lineCount
  if e.fSearch == nil or n == 0:
    return false
  for i in 0 .. n:
    let line = (start.line + (if forward: i else: n - i mod n)) mod n
    let s = e.model.line(line)
    var hitA = -1
    var hitB = -1
    for mt in e.fSearch.matchesIn(s):
      if forward:
        if i > 0 or line != start.line or mt.a >= start.col:
          hitA = mt.a
          hitB = mt.b
          break
      elif i > 0 or line != start.line or mt.b <= start.col:
        hitA = mt.a
        hitB = mt.b
    if hitA >= 0 and hitB > hitA:
      e.fEol = false
      e.model.select((line, hitA), (line, hitB))
      e.touched()
      return true
  false

proc findNext*(e: Memo, forward = true): bool {.discardable.} =
  ## Selects the next or previous match of the last `find`, wrapping around.
  let start = if forward: e.model.selEndPos else: e.model.selStartPos
  result = e.stepMatch(forward, start)
  e.fFindStatusDirty = false
  e.updateFindStatus()

proc find*(e: Memo, text: string, opts = SearchOptions(ignoreCase: true)): bool {.discardable.} =
  ## Marks matches of `text` in view and selects the first one from the current
  ## selection on. Passing `""` clears the search. Returns false when nothing
  ## matched or when `opts.regex` has an invalid pattern.
  e.fFindText = text
  e.fFindOpts = opts
  e.fSearch = nil
  e.fFindStatusDirty = false
  if text.len > 0:
    try:
      e.fSearch = newSearcher(text, opts)
    except RegexError:
      discard
  if e.fSearch == nil:
    e.invalidate()
    if text.len > 0:
      e.model.setCaret(e.model.selStartPos)
      e.touched(follow = false)
    e.updateFindStatus()
    return false
  e.invalidate()
  result = e.stepMatch(true, e.model.selStartPos)
  if not result:
    e.model.setCaret(e.model.selStartPos)
    e.touched(follow = false)
  e.updateFindStatus()

proc replaceCurrent*(e: Memo, replacement: string): bool {.discardable.} =
  ## Replaces the currently selected match (one undo step), honouring
  ## `readOnly`, `maxLength`, `wantReturns` and regex capture groups (`$1`).
  ## Advances to the next match. If the selection is not a match, selects the
  ## next match and returns false.
  if e.readOnly or e.fSearch == nil:
    return false
  let a = e.model.selStartPos
  let b = e.model.selEndPos
  var matched = false
  if a.line == b.line and b.col > a.col:
    let line = e.model.line(a.line)
    for mt in e.fSearch.matchesIn(line):
      if mt.a == a.col and mt.b == b.col:
        matched = true
        break
  if not matched:
    discard e.findNext(true)
    return false
  let line = e.model.line(a.line)
  let raw = e.fSearch.replacementForLine(line, a.col, replacement)
  if e.fSearch.aborted:
    return false
  let ins = if e.fWantReturns: raw else: flattenBreaks(raw)
  result = e.model.replaceRange(a, b, ins)
  if result:
    e.fModified = true
    e.fEol = false
    e.fDesiredX = -1
    e.fFindStatusDirty = false
    e.touched()
  discard e.findNext(true)

proc tooComplex(e: Memo): int =
  result = 0
  if e.fFindBar != nil:
    e.fFindBar.setStatus("Pattern too complex: nothing replaced", true)

proc replaceAll*(e: Memo, pattern, replacement: string,
                 opts = SearchOptions(ignoreCase: true)): int {.discardable.} =
  ## Replaces every match of `pattern` with `replacement` in ONE undo step,
  ## honouring `readOnly`, `maxLength`, `wantReturns` and regex capture groups
  ## (`$1`). Returns the number of replaced matches; 0, with nothing changed,
  ## when the result would be longer than `maxLength`.
  result = 0
  if e.readOnly or pattern.len == 0:
    return 0
  var s: Searcher = nil
  try:
    s = newSearcher(pattern, opts)
  except RegexError:
    if e.fFindBar != nil: e.fFindBar.setStatus("Invalid pattern", true)
    return 0
  let n = e.model.lineCount
  var hasFirst = false
  var firstPos: MemoPos = (0, 0)
  var lastPos: MemoPos = (0, 0)
  var outText = ""
  var count = 0
  var lastLine = -1
  var lastCol = 0

  for lineIdx in 0 ..< n:
    let line = e.model.line(lineIdx)
    var lineCursor = 0
    for mt in s.matchesIn(line):
      if not hasFirst:
        hasFirst = true
        firstPos = (lineIdx, mt.a)
      else:
        if lineIdx > lastLine:
          outText.add e.model.line(lastLine)[lastCol .. ^1]
          outText.add '\n'
          for mid in lastLine + 1 ..< lineIdx:
            outText.add e.model.line(mid)
            outText.add '\n'
          lineCursor = 0
        outText.add line[lineCursor ..< mt.a]
      let raw = s.replacementForLine(line, mt.a, replacement)
      if s.aborted: return e.tooComplex()
      outText.add(if e.fWantReturns: raw else: flattenBreaks(raw))
      lastLine = lineIdx
      lastCol = mt.b
      lineCursor = mt.b
      lastPos = (lineIdx, mt.b)
      inc count
    if s.aborted: return e.tooComplex()

  if not hasFirst or count == 0:
    return 0
  # `replaceRange` cuts what it inserts to `maxLength`, and here that includes
  # the text between the matches: all or nothing
  if e.maxLength > 0 and e.model.runeLen - runeCount(e.model.textBetween(firstPos, lastPos)) +
      runeCount(outText) > e.maxLength:
    if e.fFindBar != nil: e.fFindBar.setStatus("Too long", true)
    return 0
  if e.model.replaceRange(firstPos, lastPos, outText):
    e.fModified = true
    e.fEol = false
    e.fDesiredX = -1
    e.fFindStatusDirty = false
    e.touched(follow = false)
    result = count
  if e.fFindBar != nil:
    if result == 0: e.fFindBar.setStatus("No results", true)
    else: e.fFindBar.setStatus($result & " replaced")

# ------------------------------------------------------------------ FindBar link

type
  MemoFindLink = ref object of FindTargetLink
    bar: FindBar
    memo: Memo

proc barOpts(b: FindBar): SearchOptions =
  SearchOptions(ignoreCase: not b.matchCase,
                wholeWord: b.wholeWord,
                regex: b.useRegex)

proc findFromBar(l: MemoFindLink) =
  if l.memo == nil: return
  l.memo.find(l.bar.findText, barOpts(l.bar))

method targetFindChange(l: MemoFindLink) = l.findFromBar()
method targetOptionsChange(l: MemoFindLink) = l.findFromBar()
method targetStep(l: MemoFindLink, forward: bool) =
  if l.memo != nil: l.memo.findNext(forward)
method targetReplace(l: MemoFindLink) =
  if l.memo != nil and not l.memo.readOnly:
    discard l.memo.replaceCurrent(l.bar.replaceText)
method targetReplaceAll(l: MemoFindLink) =
  if l.memo != nil and not l.memo.readOnly:
    l.bar.setStatus("No results", true)      # `replaceAll` says it better if it can
    l.memo.replaceAll(l.bar.findText, l.bar.replaceText, barOpts(l.bar))
method targetClose(l: MemoFindLink) =
  if l.memo == nil: return
  l.bar.visible = false
  if l.memo.canFocus: l.memo.setFocus()
method targetVisibilityChanged(l: MemoFindLink) =
  if l.memo == nil: return
  if l.bar.visible: l.findFromBar()
  else: l.memo.find("")
method targetRelease(l: MemoFindLink) =
  let m = l.memo
  l.memo = nil
  if m == nil: return
  m.fFindBar = nil
  m.find("")

proc memo*(b: FindBar): Memo =
  ## The `Memo` this standalone `FindBar` drives, or nil.
  if b.targetLink != nil and b.targetLink of MemoFindLink: MemoFindLink(b.targetLink).memo
  else: nil

proc `memo=`*(b: FindBar, m: Memo) =
  ## Links a standalone `FindBar` to `m` (nil unlinks). Setting this unlinks
  ## any previously linked `CodeEdit` or `TextView`.
  if b.memo == m and (m != nil or b.targetLink == nil or not (b.targetLink of MemoFindLink)): return
  if b.targetLink != nil:
    let old = b.targetLink
    b.targetLink = nil
    old.targetRelease()
  b.setStatus("")
  if m == nil: return
  if m.fFindBar != nil: m.fFindBar.memo = nil
  let link = MemoFindLink(bar: b, memo: m)
  b.targetLink = link
  m.fFindBar = b
  if b.visible: link.findFromBar()
