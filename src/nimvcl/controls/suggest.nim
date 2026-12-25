## Lightweight suggestion popup list for `Edit` (and composite edits such as
## `SearchEdit`). Kept separate from `listbox.nim` / `rowview.nim` because
## those import `edit.nim`.

import std/[unicode, math]
import ../graphics/context
import ./common

type
  SuggestMode* = enum
    ## How `Edit.suggestions` are matched against the typed text.
    smPrefix, smContains

  SuggestMatch* = object
    index*: int          ## original index in `suggestions` (or order from callback)
    text*: string
    matchStart*: int     ## byte offset of matched span in `text`
    matchLen*: int       ## byte length of matched span in `text`

  SuggestPickProc* = proc(idx: int, m: SuggestMatch)

  SuggestList* = ref object of Control
    items*: seq[SuggestMatch]
    fSelected: int
    fHover: int
    fScrollTop: int
    fMaxRows: int
    onPick*: SuggestPickProc

const
  DefaultMaxSuggestions* = 8
  DefaultSuggestLimit* = 200
  SuggestPadX = 6'f32
  SuggestRowPadY = 4'f32

# ----------------------------------------------------------------- matching

func matchQuery*(s: string, qRunes: openArray[Rune], mode: SuggestMode,
                 matchStart, matchLen: var int): bool =
  ## Case-insensitive Unicode match without allocating a lowercased copy of `s`.
  matchStart = 0
  matchLen = 0
  let qLen = qRunes.len
  if qLen == 0 or s.len == 0: return false
  var startByte = 0
  while startByte < s.len:
    var i = startByte
    var q = 0
    while q < qLen and i < s.len:
      var r: Rune
      fastRuneAt(s, i, r, true)
      if toLower(r) != qRunes[q]: break
      inc q
    if q == qLen:
      matchStart = startByte
      matchLen = i - startByte
      return true
    if mode == smPrefix: return false
    var skip: Rune
    fastRuneAt(s, startByte, skip, true)
  false

func filterSuggestions*(candidates: openArray[string], query: string,
                        mode: SuggestMode, limit = DefaultSuggestLimit): seq[SuggestMatch] =
  ## Filters `candidates` against `query` (Unicode case-insensitive) without
  ## copying `candidates`, stopping after `limit` matches.
  result = @[]
  if query.len == 0 or limit <= 0: return
  var qRunes: seq[Rune] = @[]
  for r in query.runes: qRunes.add toLower(r)
  if qRunes.len == 0: return
  for i, s in candidates:
    var ms = 0
    var ml = 0
    if matchQuery(s, qRunes, mode, ms, ml):
      result.add SuggestMatch(index: i, text: s, matchStart: ms, matchLen: ml)
      if result.len >= limit: break

func wrapCallbackSuggestions*(items: openArray[string], query: string,
                              mode: SuggestMode): seq[SuggestMatch] =
  ## Wraps items supplied by `onGetSuggestions` without filtering them; still
  ## computes the matched span for bold highlighting when found.
  result = newSeqOfCap[SuggestMatch](items.len)
  var qRunes: seq[Rune] = @[]
  if query.len > 0:
    for r in query.runes: qRunes.add toLower(r)
  for i, s in items:
    var ms = 0
    var ml = 0
    if qRunes.len > 0:
      discard matchQuery(s, qRunes, mode, ms, ml)
    result.add SuggestMatch(index: i, text: s, matchStart: ms, matchLen: ml)

# -------------------------------------------------------------- SuggestList

proc initSuggestList*(l: SuggestList, owner: Component = nil) =
  l.initControl(owner)
  l.fSelected = -1
  l.fHover = -1
  l.fMaxRows = DefaultMaxSuggestions
  l.tabStop = false

proc newSuggestList*(owner: Component = nil): SuggestList =
  new result
  result.initSuggestList(owner)

func selected*(l: SuggestList): int = l.fSelected
func hoverIndex*(l: SuggestList): int = l.fHover
func scrollTop*(l: SuggestList): int = l.fScrollTop
func maxRows*(l: SuggestList): int = l.fMaxRows

proc `maxRows=`*(l: SuggestList, v: int) =
  l.fMaxRows = max(v, 1)
  l.invalidate()

proc rowHeight*(l: SuggestList): float32 =
  if l.canMeasure:
    ceil(l.renderCtx.fontMetrics(l.font).lineHeight + SuggestRowPadY * 2)
  else:
    ceil(l.font.size * 1.25'f32 + SuggestRowPadY * 2)

proc visibleRows*(l: SuggestList): int =
  let maxR = max(l.fMaxRows, 1)
  if l.items.len == 0: 0 else: min(l.items.len, maxR)

proc desiredHeight*(l: SuggestList): float32 =
  float32(l.visibleRows) * l.rowHeight + 2 * l.theme.borderWidth

proc ensureVisible*(l: SuggestList) =
  if l.fSelected < 0 or l.items.len == 0: return
  let vis = max(l.fMaxRows, 1)
  if l.fSelected < l.fScrollTop:
    l.fScrollTop = l.fSelected
  elif l.fSelected >= l.fScrollTop + vis:
    l.fScrollTop = l.fSelected - vis + 1
  let maxScroll = max(l.items.len - vis, 0)
  l.fScrollTop = clamp(l.fScrollTop, 0, maxScroll)

proc setItems*(l: SuggestList, items: sink seq[SuggestMatch]) =
  l.items = items
  l.fSelected = -1
  l.fHover = -1
  l.fScrollTop = 0
  l.invalidate()

proc `selected=`*(l: SuggestList, v: int) =
  let nv = if l.items.len == 0: -1 else: clamp(v, -1, l.items.high)
  if nv == l.fSelected: return
  l.fSelected = nv
  l.ensureVisible()
  l.invalidate()

proc moveSelection*(l: SuggestList, delta: int) =
  ## Moves highlight by `delta`. From -1, Down selects 0 and Up selects the
  ## last item.
  if l.items.len == 0:
    l.fSelected = -1
    return
  var nv = l.fSelected
  if nv < 0:
    nv = if delta > 0: 0 else: l.items.high
  else:
    nv = clamp(nv + delta, 0, l.items.high)
  if nv != l.fSelected:
    l.fSelected = nv
    l.ensureVisible()
    l.invalidate()

proc rowAtY(l: SuggestList, y: float32): int =
  let bw = l.theme.borderWidth
  if y < bw or y >= l.height - bw: return -1
  let rh = l.rowHeight
  if rh <= 0: return -1
  let idx = l.fScrollTop + int(floor((y - bw) / rh))
  if idx in 0 ..< l.items.len: idx else: -1

method doMouseMove*(l: SuggestList, shift: ShiftState, x, y: float32) =
  let idx = l.rowAtY(y)
  if idx != l.fHover:
    l.fHover = idx
    l.invalidate()
  procCall doMouseMove(Control(l), shift, x, y)

method doMouseLeave*(l: SuggestList) =
  if l.fHover != -1:
    l.fHover = -1
    l.invalidate()
  procCall doMouseLeave(Control(l))

method doMouseDown*(l: SuggestList, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft:
    let idx = l.rowAtY(y)
    if idx in 0 ..< l.items.len:
      l.fSelected = idx
      let m = l.items[idx]
      l.invalidate()
      let h = l.onPick
      if h != nil: h(idx, m)
  procCall doMouseDown(Control(l), button, shift, x, y)

method doMouseWheel*(l: SuggestList, shift: ShiftState, dx, dy: float32,
                     handled: var bool) =
  let vis = max(l.fMaxRows, 1)
  if not handled and dy != 0 and l.items.len > vis:
    let step = if dy > 0: -1 else: 1
    let maxScroll = l.items.len - vis
    let next = clamp(l.fScrollTop + step, 0, maxScroll)
    if next != l.fScrollTop:
      l.fScrollTop = next
      l.invalidate()
    handled = true
  procCall doMouseWheel(Control(l), shift, dx, dy, handled)

method paint*(l: SuggestList, c: Canvas) =
  let t = l.theme
  let r = l.clientRect
  let bw = t.borderWidth
  c.fillRoundRect(r, t.radius, t.surface)
  let rh = l.rowHeight
  let font = l.font
  let boldF = font.bold()
  let fm = c.fontMetrics(font)
  let lh = fm.lineHeight
  let vis = max(l.fMaxRows, 1)
  let last = min(l.fScrollTop + vis, l.items.len)
  c.pushClip(r.inflate(-bw))
  for i in l.fScrollTop ..< last:
    let rowY = bw + float32(i - l.fScrollTop) * rh
    let rowRect = rectF(bw, rowY, max(r.w - 2 * bw, 0), rh)
    let sel = i == l.fSelected
    let hot = i == l.fHover
    if sel:
      c.fillRect(rowRect, t.selection)
    elif hot:
      c.fillRect(rowRect, t.hover)
    let textCol = if sel: t.selectionText else: t.text
    let ty = rowY + floor((rh - lh) / 2)
    let m = l.items[i]
    var x = bw + SuggestPadX
    if m.matchLen > 0 and m.matchStart >= 0 and m.matchStart + m.matchLen <= m.text.len:
      let pre = m.text[0 ..< m.matchStart]
      let mid = m.text[m.matchStart ..< m.matchStart + m.matchLen]
      let post = m.text[m.matchStart + m.matchLen .. ^1]
      if pre.len > 0:
        c.drawText(pre, font, x, ty, textCol)
        x += c.measureText(pre, font).w
      if mid.len > 0:
        c.drawText(mid, boldF, x, ty, textCol)
        x += c.measureText(mid, boldF).w
      if post.len > 0:
        c.drawText(post, font, x, ty, textCol)
    else:
      c.drawText(m.text, font, x, ty, textCol)
  c.popClip()
  c.strokeRoundRect(r, t.radius, t.border, bw)
