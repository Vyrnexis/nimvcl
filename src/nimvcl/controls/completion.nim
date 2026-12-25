## Built-in completion list control for `CodeEdit` (C3).
## Reuses `Control` / `Theme` / `Canvas` and sits inside a `PopupWindow`
## with `takesFocus = false` and `inputToOwner = true`.

import std/[unicode, math]
import ../graphics/context
import ./common

type
  CompletionKind* = enum
    ckVariable, ckFunction, ckType, ckField, ckConstant, ckKeyword, ckModule, ckText

  CompletionItem* = object
    text*: string         ## shown and filtered
    insertText*: string   ## "" = text
    detail*: string       ## shown muted at the right
    kind*: CompletionKind

  CompletionMatch* = object
    index*: int           ## index in the unfiltered `items` seq
    prefix*: bool         ## true = prefix match (ranked before subsequence)
    matchStart*: int      ## byte offset of match start in `text` (for prefix highlight)
    matchLen*: int        ## byte length of matched prefix (0 if subsequence)

  CompletionPickProc* = proc(item: CompletionItem)

  CompletionList* = ref object of Control
    fAllItems: seq[CompletionItem]
    fMatches: seq[CompletionMatch]
    fSelected: int
    fHover: int
    fScrollTop: int
    fMaxRows: int
    fPrefix: string
    measureWith*: Control ## measures the text while the list has no window
    onPick*: CompletionPickProc

const
  DefaultMaxCompletionRows* = 8
  CompPadX = 6'f32
  CompBadgeW = 18'f32
  CompGap = 6'f32
  CompDetailGap = 16'f32
  CompRowPadY = 3'f32

# ----------------------------------------------------------------- matching

func toLowerRunes(s: string): seq[Rune] =
  result = newSeqOfCap[Rune](s.len)
  var i = 0
  while i < s.len:
    var r: Rune
    fastRuneAt(s, i, r, true)
    result.add toLower(r)

func matchCompletion*(text: string, qRunes: openArray[Rune],
                      isPrefix: var bool, matchLen: var int): bool =
  ## Case-insensitive Unicode match. Checks prefix first, then subsequence.
  isPrefix = false
  matchLen = 0
  if qRunes.len == 0:
    isPrefix = true
    return true
  if text.len == 0: return false
  # Check prefix match
  var i = 0
  var q = 0
  while q < qRunes.len and i < text.len:
    var r: Rune
    fastRuneAt(text, i, r, true)
    if toLower(r) != qRunes[q]: break
    inc q
  if q == qRunes.len:
    isPrefix = true
    matchLen = i
    return true
  # Check subsequence match
  i = 0
  q = 0
  while q < qRunes.len and i < text.len:
    var r: Rune
    fastRuneAt(text, i, r, true)
    if toLower(r) == qRunes[q]:
      inc q
    if q == qRunes.len:
      isPrefix = false
      matchLen = 0
      return true
  false

func filterCompletionItems*(items: openArray[CompletionItem],
                            prefix: string): seq[CompletionMatch] =
  ## Filters `items` against `prefix` (case-insensitive). Prefix matches come
  ## before subsequence matches; relative order within each tier is preserved
  ## (stable).
  result = @[]
  if items.len == 0: return
  if prefix.len == 0:
    result = newSeqOfCap[CompletionMatch](items.len)
    for i in 0 ..< items.len:
      result.add CompletionMatch(index: i, prefix: true, matchStart: 0, matchLen: 0)
    return
  let qRunes = toLowerRunes(prefix)
  if qRunes.len == 0:
    result = newSeqOfCap[CompletionMatch](items.len)
    for i in 0 ..< items.len:
      result.add CompletionMatch(index: i, prefix: true, matchStart: 0, matchLen: 0)
    return
  var prefixHits: seq[CompletionMatch] = @[]
  var subseqHits: seq[CompletionMatch] = @[]
  for i, it in items:
    var isPref = false
    var mlen = 0
    if matchCompletion(it.text, qRunes, isPref, mlen):
      if isPref:
        prefixHits.add CompletionMatch(index: i, prefix: true, matchStart: 0, matchLen: mlen)
      else:
        subseqHits.add CompletionMatch(index: i, prefix: false, matchStart: 0, matchLen: 0)
  result = newSeqOfCap[CompletionMatch](prefixHits.len + subseqHits.len)
  for m in prefixHits: result.add m
  for m in subseqHits: result.add m

# ------------------------------------------------------------------ visuals

func kindLetter(k: CompletionKind): string =
  case k
  of ckVariable: "v"
  of ckFunction: "f"
  of ckType: "T"
  of ckField: "F"
  of ckConstant: "c"
  of ckKeyword: "k"
  of ckModule: "m"
  of ckText: "t"

func isDarkColor(c: Color): bool =
  let lum = 0.299'f32 * float32(c.r) + 0.587'f32 * float32(c.g) + 0.114'f32 * float32(c.b)
  lum < 128'f32

func kindColor(k: CompletionKind, dark: bool): Color =
  if dark:
    case k
    of ckVariable: rgb(130, 195, 255)
    of ckFunction: rgb(198, 148, 255)
    of ckType: rgb(95, 210, 190)
    of ckField: rgb(125, 200, 235)
    of ckConstant: rgb(255, 190, 110)
    of ckKeyword: rgb(245, 145, 165)
    of ckModule: rgb(225, 205, 120)
    of ckText: rgb(175, 185, 195)
  else:
    case k
    of ckVariable: rgb(25, 105, 195)
    of ckFunction: rgb(115, 55, 190)
    of ckType: rgb(20, 130, 115)
    of ckField: rgb(30, 115, 160)
    of ckConstant: rgb(185, 95, 15)
    of ckKeyword: rgb(180, 45, 75)
    of ckModule: rgb(140, 105, 15)
    of ckText: rgb(100, 110, 120)

# ----------------------------------------------------------- CompletionList

proc initCompletionList*(l: CompletionList, owner: Component = nil) =
  l.initControl(owner)
  l.fAllItems = @[]
  l.fMatches = @[]
  l.fSelected = -1
  l.fHover = -1
  l.fScrollTop = 0
  l.fMaxRows = DefaultMaxCompletionRows
  l.fPrefix = ""
  l.tabStop = false

proc newCompletionList*(owner: Component = nil): CompletionList =
  new result
  result.initCompletionList(owner)

func items*(l: CompletionList): seq[CompletionItem] = l.fAllItems
func selected*(l: CompletionList): int = l.fSelected
func hoverIndex*(l: CompletionList): int = l.fHover
func scrollTop*(l: CompletionList): int = l.fScrollTop
func maxRows*(l: CompletionList): int = l.fMaxRows
func matchCount*(l: CompletionList): int = l.fMatches.len
func visibleRows*(l: CompletionList): int =
  let maxR = max(l.fMaxRows, 1)
  if l.fMatches.len == 0: 0 else: min(l.fMatches.len, maxR)

proc `maxRows=`*(l: CompletionList, v: int) =
  l.fMaxRows = max(v, 1)
  l.invalidate()

proc measurer(l: CompletionList): Control =
  if l.canMeasure or l.measureWith == nil: Control(l) else: l.measureWith

proc rowHeight*(l: CompletionList): float32 =
  let m = l.measurer
  if m.canMeasure:
    ceil(m.renderCtx.fontMetrics(l.font).lineHeight + CompRowPadY * 2)
  else:
    ceil(l.font.size * 1.25'f32 + CompRowPadY * 2)

proc desiredSize*(l: CompletionList, minW = 220'f32, maxW = 520'f32): SizeF =
  ## The size that shows the matches (the first 100 decide the width).
  let bw = l.theme.borderWidth
  let h = float32(l.visibleRows) * l.rowHeight + 2 * bw
  var bestW = minW
  let font = l.font
  let boldF = font.bold()             # the matched part is drawn bold
  let m = l.measurer
  for i in 0 ..< min(l.fMatches.len, 100):
    if bestW >= maxW: break
    let it = l.fAllItems[l.fMatches[i].index]
    var w = 2 * bw + CompPadX * 2 + CompBadgeW + CompGap + m.textWidth(it.text, boldF)
    if it.detail.len > 0:
      w += CompDetailGap + m.textWidth(it.detail, font)
    if w > bestW: bestW = w
  result = sizeF(clamp(ceil(bestW), minW, maxW), h)

proc ensureVisible*(l: CompletionList) =
  if l.fSelected < 0 or l.fMatches.len == 0: return
  let vis = max(l.fMaxRows, 1)
  if l.fSelected < l.fScrollTop:
    l.fScrollTop = l.fSelected
  elif l.fSelected >= l.fScrollTop + vis:
    l.fScrollTop = l.fSelected - vis + 1
  let maxScroll = max(l.fMatches.len - vis, 0)
  l.fScrollTop = clamp(l.fScrollTop, 0, maxScroll)

proc setItems*(l: CompletionList, items: seq[CompletionItem], prefix: string) =
  l.fAllItems = items
  l.fPrefix = prefix
  l.fMatches = filterCompletionItems(l.fAllItems, prefix)
  l.fSelected = if l.fMatches.len > 0: 0 else: -1
  l.fHover = -1
  l.fScrollTop = 0
  l.invalidate()

proc applyFilter*(l: CompletionList, prefix: string): int =
  l.fPrefix = prefix
  l.fMatches = filterCompletionItems(l.fAllItems, prefix)
  l.fSelected = if l.fMatches.len > 0: 0 else: -1
  l.fHover = -1
  l.fScrollTop = 0
  l.invalidate()
  result = l.fMatches.len

proc selectedItem*(l: CompletionList): tuple[ok: bool, item: CompletionItem] =
  result = (false, CompletionItem())
  if l.fSelected in 0 ..< l.fMatches.len:
    let idx = l.fMatches[l.fSelected].index
    if idx in 0 ..< l.fAllItems.len:
      result = (true, l.fAllItems[idx])

proc `selected=`*(l: CompletionList, v: int) =
  let nv = if l.fMatches.len == 0: -1 else: clamp(v, 0, l.fMatches.high)
  if nv == l.fSelected: return
  l.fSelected = nv
  l.ensureVisible()
  l.invalidate()

proc moveSelection*(l: CompletionList, delta: int) =
  if l.fMatches.len == 0:
    l.fSelected = -1
    return
  var nv = l.fSelected
  if nv < 0:
    nv = if delta >= 0: 0 else: l.fMatches.high
  else:
    nv = clamp(nv + delta, 0, l.fMatches.high)
  if nv != l.fSelected:
    l.fSelected = nv
    l.ensureVisible()
    l.invalidate()

proc rowAtY(l: CompletionList, y: float32): int =
  let bw = l.theme.borderWidth
  if y < bw or y >= l.height - bw: return -1
  let rh = l.rowHeight
  if rh <= 0: return -1
  let idx = l.fScrollTop + int(floor((y - bw) / rh))
  if idx in 0 ..< l.fMatches.len: idx else: -1

method doMouseMove*(l: CompletionList, shift: ShiftState, x, y: float32) =
  let idx = l.rowAtY(y)
  var changed = false
  if idx != l.fHover:
    l.fHover = idx
    changed = true
  if idx >= 0 and idx != l.fSelected:
    l.fSelected = idx
    changed = true
  if changed: l.invalidate()
  procCall doMouseMove(Control(l), shift, x, y)

method doMouseLeave*(l: CompletionList) =
  if l.fHover != -1:
    l.fHover = -1
    l.invalidate()
  procCall doMouseLeave(Control(l))

method doMouseDown*(l: CompletionList, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft:
    let idx = l.rowAtY(y)
    if idx in 0 ..< l.fMatches.len:
      l.fSelected = idx
      let item = l.fAllItems[l.fMatches[idx].index]
      l.invalidate()
      procCall doMouseDown(Control(l), button, shift, x, y)
      let h = l.onPick                # last: it closes the list
      if h != nil: h(item)
      return
  procCall doMouseDown(Control(l), button, shift, x, y)

method doMouseWheel*(l: CompletionList, shift: ShiftState, dx, dy: float32,
                     handled: var bool) =
  let vis = max(l.fMaxRows, 1)
  if not handled and dy != 0 and l.fMatches.len > vis:
    let step = if dy > 0: -1 else: 1
    let maxScroll = l.fMatches.len - vis
    let next = clamp(l.fScrollTop + step, 0, maxScroll)
    if next != l.fScrollTop:
      l.fScrollTop = next
      l.invalidate()
    handled = true
  procCall doMouseWheel(Control(l), shift, dx, dy, handled)

method paint*(l: CompletionList, c: Canvas) =
  let t = l.theme
  let r = l.clientRect
  let bw = t.borderWidth
  let dark = isDarkColor(t.surface)
  c.fillRoundRect(r, t.radius, t.surface)
  let rh = l.rowHeight
  let font = l.font
  let boldF = font.bold()
  let fm = c.fontMetrics(font)
  let lh = fm.lineHeight
  let vis = max(l.fMaxRows, 1)
  let last = min(l.fScrollTop + vis, l.fMatches.len)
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
    let m = l.fMatches[i]
    let it = l.fAllItems[m.index]
    let textCol = if sel: t.selectionText else: t.text
    let detailCol = if sel: t.selectionText.withAlpha(190) else: t.textMuted
    let badgeCol = if sel: t.selectionText else: kindColor(it.kind, dark)
    let badgeBg = if sel: t.selectionText.withAlpha(35) else: kindColor(it.kind, dark).withAlpha(30)
    let ty = rowY + floor((rh - lh) / 2)
    let bx = bw + CompPadX
    let badgeRect = rectF(bx, rowY + 2, CompBadgeW, max(rh - 4, 1))
    c.fillRoundRect(badgeRect, 3'f32, badgeBg)
    let kch = kindLetter(it.kind)
    let km = c.measureText(kch, boldF)
    c.drawText(kch, boldF, bx + floor((CompBadgeW - km.w) / 2), ty, badgeCol)

    var x = bx + CompBadgeW + CompGap
    var textEnd = x
    if m.matchLen > 0 and m.matchStart >= 0 and m.matchStart + m.matchLen <= it.text.len:
      let pre = it.text[0 ..< m.matchStart]
      let mid = it.text[m.matchStart ..< m.matchStart + m.matchLen]
      let post = it.text[m.matchStart + m.matchLen .. ^1]
      if pre.len > 0:
        c.drawText(pre, font, x, ty, textCol)
        x += c.measureText(pre, font).w
      if mid.len > 0:
        c.drawText(mid, boldF, x, ty, textCol)
        x += c.measureText(mid, boldF).w
      if post.len > 0:
        c.drawText(post, font, x, ty, textCol)
        x += c.measureText(post, font).w
      textEnd = x
    else:
      c.drawText(it.text, font, x, ty, textCol)
      textEnd = x + c.measureText(it.text, font).w

    if it.detail.len > 0:
      let dw = c.measureText(it.detail, font).w
      let dx = r.w - bw - CompPadX - dw
      if dx >= textEnd + CompDetailGap:
        c.drawText(it.detail, font, dx, ty, detailCol)
  c.popClip()
  c.strokeRoundRect(r, t.radius, t.border, bw)
