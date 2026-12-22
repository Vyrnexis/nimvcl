## Read-only, side-by-side source comparison. Both halves share one pair
## of scroll bars and the same aligned rows, even for unequal line lengths.
import std/[algorithm, strutils, tables]
import ../graphics/context
import ./[common, scrolling, button, highlight, linediff, codemodel, textutil]
export linediff

type
  LongLine = ref object
    offsets: seq[int]
    tokens: seq[Token]

  DiffView* = ref object of ScrollingControl
    data: LineDiff
    captions: array[bool, string]
    lexer: Highlighter
    states: array[bool, seq[LexState]]
    longLines: array[bool, Table[int, LongLine]]
    prevBtn, nextBtn: Button
    current, columns: int
    cell, rowH, gutter: float32

const
  Header = 66'f32
  TabSize = 4
  IndexStride = 256  # A multiple of TabSize, so tabs never skip an index.
  LongLineBytes = 4096

func comparison*(v: DiffView): lent LineDiff = v.data
func changeCount*(v: DiffView): int = v.data.changes.len
func currentChange*(v: DiffView): int = v.current  ## One-based, zero if identical.
func leftCaption*(v: DiffView): string = v.captions[false]
func rightCaption*(v: DiffView): string = v.captions[true]

method canFocus*(v: DiffView): bool = v.isVisible and v.isEnabled
method scrollLineSize*(v: DiffView): SizeF = sizeF(2 * v.cell, v.rowH)

proc metrics(v: DiffView) =
  let font = v.theme.monoFont
  let oldHeight = v.rowH
  let top = v.scrollPosY
  # Match CodeEdit's fractional advance instead of rounding each glyph.
  const probe = repeat("M", 64)
  v.cell = if v.canMeasure:
             v.renderCtx.measureWidthDevice(probe, font) / probe.len.float32 / v.renderCtx.scale
           else: font.size * 0.6'f32
  v.cell = max(v.cell, 1'f32)
  v.rowH = max(v.textHeight(font) + 4, 18'f32)
  v.gutter = float32(($max(v.data.left.len, v.data.right.len)).len + 3) * v.cell
  # Each pane shows half the viewport. One pixel of horizontal motion
  # in both panes consumes two pixels of the combined content width.
  v.setContentSize(2 * (v.gutter.float64 + float64(v.columns + 1) * v.cell),
                   Header + float64(v.data.rows.len) * v.rowH)
  if oldHeight > 0 and oldHeight != v.rowH:
    v.scrollTo(v.scrollPosX, top / oldHeight * v.rowH)

proc pageStep(v: DiffView): float32 =
  max(v.viewport.h - Header - v.rowH, v.rowH)

method beforeLayout*(v: DiffView) =
  v.metrics()
  procCall beforeLayout(ScrollingControl(v))
  v.vScrollBar.largeChange = v.pageStep

proc selectChange(v: DiffView, index: int) =
  if v.changeCount == 0: return
  v.current = (index + v.changeCount) mod v.changeCount + 1
  let row = v.data.changes[v.current - 1]
  let context = min(3, max(0, int((v.viewport.h - Header) / v.rowH) div 3))
  v.scrollTo(v.scrollPosX, float64(max(0, row - context)) * v.rowH)
  v.invalidate()

proc nextChange*(v: DiffView) = v.selectChange(v.current)
proc previousChange*(v: DiffView) = v.selectChange(v.current - 2)

func advance(line: string, i, col: var int) =
  if line[i] == '\t': col = (col div TabSize + 1) * TabSize
  else: inc col
  i = nextBoundary(line, i)

proc prepare(v: DiffView, right: bool, lines: seq[string]) =
  # Keep the incoming lexer state per source line. Filler rows never
  # participate in multiline comments or strings.
  v.states[right].setLen(0)
  v.longLines[right].clear()
  var state: LexState
  var tokens: seq[Token]
  for idx in 0 ..< lines.len:
    template line: untyped = lines[idx]
    if v.lexer != nil:
      v.states[right].add state
      tokens.setLen(0)
      state = v.lexer.lexLineGuarded(line, state, tokens)
    if line.len < LongLineBytes:
      v.columns = max(v.columns, visualWidth(line, TabSize))
    else:
      # Preserve lexical context even when a string/comment starts offscreen.
      let cached = LongLine(tokens: move(tokens))
      var i, col: int
      while i < line.len:
        if col mod IndexStride == 0: cached.offsets.add i
        advance(line, i, col)
      v.columns = max(v.columns, col)
      v.longLines[right][idx] = cached

proc setComparison*(v: DiffView, data: sink LineDiff, leftCaption = "Old",
                    rightCaption = "New", lexer: Highlighter = nil) =
  v.data = data
  v.captions = [leftCaption, rightCaption]
  v.lexer = lexer
  v.columns = 0
  v.prepare(false, v.data.left)
  v.prepare(true, v.data.right)
  v.metrics()
  v.vScrollBar.largeChange = v.pageStep
  v.current = 0
  v.prevBtn.enabled = v.changeCount > 0
  v.nextBtn.enabled = v.changeCount > 0
  v.scrollTo(0, 0)
  v.nextChange()
  v.invalidate()

proc setTexts*(v: DiffView, oldText, newText: string, leftCaption = "Old",
               rightCaption = "New", lexer: Highlighter = nil) =
  v.setComparison(lineDiff(oldText, newText), leftCaption, rightCaption, lexer)

method doKeyDown*(v: DiffView, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(v), key, shift)
  if not v.isEnabled or (shift - {ssShift}) != {}: return
  let page = v.pageStep
  case key
  of keyF7:
    if ssShift in shift: v.previousChange()
    else: v.nextChange()
  of keyUp: v.scrollBy(0, -v.rowH)
  of keyDown: v.scrollBy(0, v.rowH)
  of keyLeft: v.scrollBy(-2 * v.cell, 0)
  of keyRight: v.scrollBy(2 * v.cell, 0)
  of keyPageUp: v.scrollBy(0, -page)
  of keyPageDown: v.scrollBy(0, page)
  of keyHome: v.scrollTo(0, 0)
  of keyEnd: v.scrollTo(0, v.maxScrollY)
  else: return
  key = Key(0)

proc drawLine(v: DiffView, c: Canvas, box: RectF, line: string, spans: seq[DiffSpan],
              cached: LongLine, tokens: openArray[Token], strong: Color, styles: SyntaxStyles) =
  let font = v.theme.monoFont
  let offset = v.scrollPosX / 2
  let first = max(0, int(offset / v.cell) - 2)
  let limit = int((offset + box.w) / v.cell) + 3
  var i, col: int
  if cached != nil:
    let slot = min(first div IndexStride, cached.offsets.high)
    i = cached.offsets[slot]
    col = slot * IndexStride
  while i < line.len and col < first:
    advance(line, i, col)
  var token = upperBound(tokens, i, proc(t: Token, pos: int): int = cmp(t.stop, pos))
  var span = upperBound(spans, i, proc(s: DiffSpan, pos: int): int = cmp(s.stop, pos))
  c.pushClip(box)
  while i < line.len and col < limit:
    let x = box.x + float32(col.float64 * v.cell - offset)
    while token < tokens.len and tokens[token].stop <= i: inc token
    while span < spans.len and spans[span].stop <= i: inc span
    let marked = span < spans.len and spans[span].first <= i
    var stop = line.len
    if token < tokens.len: stop = tokens[token].stop
    if span < spans.len:
      stop = min(stop, if marked: spans[span].stop else: spans[span].first)
    let start = i
    let firstCol = col
    if line[i] == '\t':
      advance(line, i, col)
    else:
      while i < stop and line[i] != '\t' and col < min(limit, firstCol + 128):
        i = nextBoundary(line, i)
        inc col
    if marked:
      c.fillRect(rectF(x, box.y, float32(col - firstCol) * v.cell, box.h), strong)
    if line[start] != '\t':
      let kind = if token < tokens.len: tokens[token].kind else: tkText
      # SDL_ttf stops at NUL. Keep the original byte indices for diff spans.
      let run = line[start ..< i]
      c.drawText(if '\0' in run: run.replace("\0", "␀") else: run,
                 font, x, box.y + 2, styles[kind].color)
  c.popClip()

proc drawSource(v: DiffView, c: Canvas, box: RectF, line: string, spans: seq[DiffSpan],
                right: bool, idx: int, strong: Color, styles: SyntaxStyles) =
  let cached = v.longLines[right].getOrDefault(idx)
  if cached != nil:
    v.drawLine(c, box, line, spans, cached, cached.tokens, strong, styles)
  else:
    var tokens: seq[Token]
    if v.lexer != nil:
      discard v.lexer.lexLineGuarded(line, v.states[right][idx], tokens)
    v.drawLine(c, box, line, spans, nil, tokens, strong, styles)

method paint*(v: DiffView, c: Canvas) =
  let t = v.theme
  let styles = syntaxStylesFor(t)
  let vp = v.viewport
  let half = vp.w / 2
  c.fillRect(v.clientRect, t.surface)
  c.fillRect(rectF(0, 0, vp.w, Header), t.surfaceAlt)
  let counter = if v.changeCount == 0: "No changes"
                else: "Change " & $v.current & " of " & $v.changeCount
  c.textRect(counter, t.font, rectF(280, 0, max(0'f32, vp.w - 288), 38),
             t.text, taLeft, vaCenter)
  let first = int(v.scrollPosY / v.rowH)
  let last = min(v.data.rows.high, first + int(vp.h / v.rowH) + 1)
  for right in [false, true]:
    let x = if right: half else: 0'f32
    let tint = if not right: t.danger
               elif t.surface.g < 128: hex"#48d584"
               else: hex"#16843f"
    c.textRect(v.captions[right], t.font.bold, rectF(x + 8, 38, max(0'f32, half - 16), 28),
               t.text, taLeft, vaCenter)
    c.pushClip(rectF(x, Header, half, max(0'f32, vp.h - Header)))
    for k in first .. last:
      let y = Header + float32(float64(k) * v.rowH - v.scrollPosY)
      template row: untyped = v.data.rows[k]
      let idx = if right: row.right else: row.left
      if row.changed:
        let bg = if idx < 0: t.surfaceAlt else: mix(t.surface, tint, 0.16)
        c.fillRect(rectF(x, y, half, v.rowH), bg)
        if v.current > 0 and k == v.data.changes[v.current-1]:
          c.fillRect(rectF(x, y, half, 2), t.accent)
      if idx < 0: continue
      let sign = if not row.changed: "  " elif right: " +" else: " -"
      c.drawText($(idx+1) & sign, t.monoFont, x + 3, y + 2,
                 if row.changed: tint else: t.textMuted)
      if half <= v.gutter: continue
      let box = rectF(x + v.gutter, y, half - v.gutter, v.rowH)
      let strong = mix(t.surface, tint, 0.38)
      if right:
        v.drawSource(c, box, v.data.right[idx], row.rightSpans, right, idx, strong, styles)
      else:
        v.drawSource(c, box, v.data.left[idx], row.leftSpans, right, idx, strong, styles)
    c.popClip()
  c.fillRect(rectF(half, 38, 1, max(0'f32, vp.h - 38)), t.border)
  procCall paint(Control(v), c)

proc initDiffView*(v: DiffView, owner: Component = nil) =
  v.initScrollingControl(owner)
  v.tabStop = true
  v.setBounds(0, 0, 800, 480)
  v.prevBtn = newButton(v, "Previous (Shift+F7)", 6, 5, 154, 28)
  v.nextBtn = newButton(v, "Next (F7)", 166, 5, 100, 28)
  v.prevBtn.onClick = proc(s: Control) = DiffView(s.parent).previousChange()
  v.nextBtn.onClick = proc(s: Control) = DiffView(s.parent).nextChange()
  for btn in [v.prevBtn, v.nextBtn]:
    btn.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
      DiffView(s.parent).doKeyDown(key, shift)
  v.setComparison(LineDiff())

proc newDiffView*(parent: Container = nil, left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): DiffView {.discardable.} =
  new result
  result.initDiffView(parent)
  result.placeControl(parent, left, top, width, height)
