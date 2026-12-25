## The painting of `CodeEdit`: rows, gutter, pinned headers, minimap. Included by
## `codeedit.nim`, whose private layout it uses.

# --------------------------------------------------------------------- paint

proc drawMarkerIcon(e: CodeEdit, c: Canvas, r: RectF, kind: MarkerKind) =
  if e.fMarkerPainter != nil and e.fMarkerPainter(c, r, kind): return
  let t = e.theme
  let s = min(r.w, r.h) - 6
  let cx = r.x + r.w / 2
  let cy = r.y + r.h / 2
  let box = rectF(cx - s / 2, cy - s / 2, s, s)
  case kind
  of mkBookmark:
    let x0 = cx - s * 0.32
    let x1 = cx + s * 0.32
    let y0 = cy - s * 0.5
    let y1 = cy + s * 0.5
    c.fillPolygon([pointF(x0, y0), pointF(x1, y0), pointF(x1, y1), pointF(cx, y1 - s * 0.28),
                   pointF(x0, y1)], t.accent)
  of mkBreakpoint:
    c.fillEllipse(box, hex"#e5484d")
  of mkError:
    c.fillEllipse(box, t.danger)
    c.line(cx - s * 0.2, cy - s * 0.2, cx + s * 0.2, cy + s * 0.2, clWhite, 1.4)
    c.line(cx - s * 0.2, cy + s * 0.2, cx + s * 0.2, cy - s * 0.2, clWhite, 1.4)
  of mkWarning:
    c.fillPolygon([pointF(cx, cy - s * 0.55), pointF(cx + s * 0.6, cy + s * 0.45),
                   pointF(cx - s * 0.6, cy + s * 0.45)], hex"#f59e0b")
  of mkInfo:
    c.fillEllipse(box, hex"#3b82f6")
    c.line(cx, cy - s * 0.05, cx, cy + s * 0.25, clWhite, 1.4)
    c.fillRect(rectF(cx - 0.7, cy - s * 0.27, 1.4, 1.4), clWhite)
  of mkCurrent:
    c.fillPolygon([pointF(cx - s * 0.5, cy - s * 0.28), pointF(cx + s * 0.05, cy - s * 0.28),
                   pointF(cx + s * 0.05, cy - s * 0.5), pointF(cx + s * 0.55, cy),
                   pointF(cx + s * 0.05, cy + s * 0.5), pointF(cx + s * 0.05, cy + s * 0.28),
                   pointF(cx - s * 0.5, cy + s * 0.28)], hex"#eab308")
  of mkUser0: c.fillRoundRect(box.inflate(-1), 2, hex"#a855f7")
  of mkUser1: c.fillRoundRect(box.inflate(-1), 2, hex"#14b8a6")
  of mkUser2: c.fillRoundRect(box.inflate(-1), 2, hex"#f97316")
  of mkUser3: c.fillRoundRect(box.inflate(-1), 2, hex"#64748b")

proc drawChevron(c: Canvas, r: RectF, open: bool, col: Color) =
  let cx = r.x + r.w / 2
  let cy = r.y + r.h / 2
  if open:
    c.line(cx - 3.5, cy - 1.5, cx, cy + 2, col, 1.4)
    c.line(cx, cy + 2, cx + 3.5, cy - 1.5, col, 1.4)
  else:
    c.line(cx - 1.5, cy - 3.5, cx + 2, cy, col, 1.4)
    c.line(cx + 2, cy, cx - 1.5, cy + 3.5, col, 1.4)

proc underline(c: Canvas, x0, x1, baseline: float32, thick: float32, col: Color) =
  let s = c.scale
  let h = max(round(thick * s), 1'f32) / s
  c.fillRect(rectF(x0, baseline, max(x1 - x0, 0), h), col)

proc squiggle(c: Canvas, x0, x1, top: float32, col: Color, left, right: float32) =
  ## A wavy line from x0 to x1 whose crests sit on `top`: 45 degree strokes
  ## between device-pixel centres, two logical px high. Only the part inside
  ## [left, right] is drawn; the phase stays tied to x0 so scrolling does not
  ## make the wave crawl.
  let s = c.scale
  let h = max(round(2 * s), 2'f32) / s
  let th = max(round(1 * s), 1'f32) / s
  let y0 = (floor(top * s) + 0.5'f32) / s
  let y1 = y0 + h
  let xs = round(x0 * s) / s
  var k = 0
  if left > xs: k = int(floor((left - xs) / (2 * h))) * 2
  var x = xs + float32(k) * h
  let stop = min(x1, right)
  while x < stop:
    let nx = min(x + h, x1)
    let f = (nx - x) / h
    let (ya, yb) = if k mod 2 == 0: (y1, y1 - (y1 - y0) * f) else: (y0, y0 + (y1 - y0) * f)
    c.line(x, ya, nx, yb, col, th)
    x = nx
    inc k

func charStrings(): array[128, string] =
  result = default(array[128, string])
  for i in 0 .. 127: result[i] = $char(i)
let singleChars = charStrings()

proc drawPiece(e: CodeEdit, c: Canvas, text: string, a, b: int, x0, y: float32,
               font: FontSpec, col: Color, left, right: float32): float32 =
  ## Draws the tab-free `text[a ..< b]` with its first byte at x0 and returns
  ## its width. Only chunks inside [left, right] are drawn; blank pieces are
  ## drawn as nothing.
  var i = a
  var x = x0
  let adv = e.fAdv
  while i < b:
    var j = min(i + ChunkBytes, b)
    while j < b and (text[j].uint8 and 0xC0) == 0x80: inc j     # keep codepoints whole
    var w: float32
    var ascii = true
    for k in i ..< j:
      if text[k] >= '\x80':
        ascii = false
        break
    if ascii: w = adv * float32(j - i)
    else: w = e.measureRun(text[i ..< j])
    if x + w >= left and x <= right:
      var blank = true
      for k in i ..< j:
        if text[k] != ' ':
          blank = false
          break
      if not blank and ascii and fsBold in font.style:
        # synthetic bold widens every glyph: keep each one on its cell
        for k in i ..< j:
          if text[k] != ' ':
            c.drawText(singleChars[ord(text[k])], font, x + adv * float32(k - i), y, col)
      elif not blank: c.drawText(text[i ..< j], font, x, y, col)
    x += w
    i = j
  x - x0

proc matchingBracket(e: CodeEdit): BracketMatch =
  let m = e.fModel
  let cv = (version: m.version, pos: m.caret)
  if e.fBrCache.valid and e.fBrCache.version == cv.version and e.fBrCache.pos == cv.pos:
    return e.fBrCache.bm
  var hl = e.fHl
  if hl != nil and m.caret.line > hl.cleanCount + ExactAhead: hl = nil
  result = findMatchingBracket(m, hl, m.caret, maxLines = if hl == nil: 2000 else: 20000)
  e.fBrCache = (version: cv.version, pos: cv.pos, bm: result, valid: true)

proc visibleMatches(e: CodeEdit, first, last: int): lent seq[Match] =
  ## The matches of the find bar in the lines `first .. last`; kept for as long
  ## as the text, the lines shown and the search stay the same.
  if not e.hasVisibleFindBar:
    e.fVisKey = (-1, 0, 0, 0)
    e.fVisMatches.setLen 0
    return e.fVisMatches
  let s = e.ensureSearcher()
  let key = (version: e.fModel.version, first: first, last: last, gen: e.fSearcherGen)
  if s == nil:
    e.fVisKey = (-1, 0, 0, 0)
    e.fVisMatches.setLen 0
    return e.fVisMatches
  if key == e.fVisKey: return e.fVisMatches
  e.fVisKey = key
  e.fVisMatches.setLen 0
  let m = e.fModel
  for mt in s.matches(m, (first, 0), (last, m.lineLen(last))):
    e.fVisMatches.add mt
    if e.fVisMatches.len >= MaxVisMatches: break
  e.fVisMatches

proc drawTokens(e: CodeEdit, c: Canvas, text: string, toks: openArray[Token],
                sp: RowSpan, x0, ty: float32, enabled: bool, textArea: RectF) =
  ## Draws the row `sp` of a line from the tokens of the line: neighbours of the
  ## same style are merged and drawn piece by piece (split at tabs).
  let t = e.theme
  let bg = e.fieldFill(t, enabled)
  var w = Walk(i: sp.a, x: sp.x)
  var i = 0
  if sp.a > 0:                      # the first token that reaches into the row
    i = toks.lowerBound(sp.a, proc(t: Token, col: int): int = (if t.stop <= col: -1 else: 0))
  while i < toks.len and toks[i].start < sp.b:
    var j = i + 1
    let st = e.fStyles[toks[i].kind]
    while j < toks.len and sameStyle(e.fStyles[toks[j].kind], st): inc j
    let a = max(toks[i].start, sp.a)
    let b = min(toks[j - 1].stop, sp.b)
    let font = e.fFonts[toks[i].kind]
    i = j
    e.walkTo(text, w, a)
    var p = a
    while p < b:
      var q = text.find('\t', p, b - 1)
      if q < 0: q = b
      if q > p:
        let pw = e.drawPiece(c, text, p, q, x0 + w.x, ty, font,
                             if not enabled: t.textDisabled
                             elif st.color == t.text: e.ink(t, bg)   # plain text: `font.color`
                             elif e.ownColor: legible(st.color, bg)
                             else: st.color,
                             textArea.x - 4, textArea.right + 4)
        w.x += pw
        w.i = q
      if q < b: e.walkTo(text, w, q + 1)
      p = q + 1
    if w.x + x0 > textArea.right + 4: break

proc paintMiniRow(e: CodeEdit, c: Canvas, s: string, toks: openArray[Token],
                  sp: RowSpan, x, y, maxW: float32, ink: Color, tabW: int) =
  ## One row in the minimap: a 1px bar of a pixel per column for every
  ## run of non-blank characters of one token kind.
  let lim = int(maxW)
  var col = int(sp.x / max(e.fAdv, 1))
  var i = sp.a
  var ti = 0
  if sp.a > 0:
    ti = toks.lowerBound(sp.a, proc(t: Token, at: int): int = (if t.stop <= at: -1 else: 0))
  var runStart = -1
  var runKind = tkText
  template flush(endCol: int) =
    if runStart >= 0:
      let ec = min(endCol, lim)
      if ec > runStart:
        let base = if runKind == tkText: ink else: e.fStyles[runKind].color
        c.fillRect(rectF(x + float32(runStart), y, float32(ec - runStart), 1),
                   base.withAlpha(120))
      runStart = -1
  let stop = min(sp.b, s.len)           # `sp` counts a composition, `s` has none
  while i < stop and col < lim:
    let ch = s[i]
    if ch == ' ' or ch == '\t':
      flush(col)
      col += (if ch == '\t': tabW else: 1)
      inc i
      continue
    while ti < toks.len and toks[ti].stop <= i: inc ti
    let k = if ti < toks.len and toks[ti].start <= i: toks[ti].kind else: tkText
    if runStart >= 0 and k != runKind: flush(col)
    if runStart < 0:
      runStart = col
      runKind = k
    if (ord(ch) and 0xC0) != 0x80: inc col
    inc i
  flush(col)

const
  StickyTint = 0.07'f32      ## how far the pinned rows lean toward the text colour
  StickyShadow = 4'f32       ## pixels of shadow under the pinned rows

proc paintSticky(e: CodeEdit, c: Canvas, lines: openArray[int], bg, ink, gbg,
                 numMuted: Color, baseOff: float32, textArea: RectF,
                 enabled: bool) =
  ## The pinned header rows, over the rows below them.
  let t = e.theme
  let vp = e.viewport
  let rh = e.rowH
  let m = e.fModel
  let gw = e.gutterW
  let h = float32(lines.len) * rh
  let area = rectF(vp.x, vp.y, gw + textArea.w, h)
  # a tint toward the text colour sets the pinned rows apart from the code
  # below in light and dark themes alike
  let band = mixOklch(bg, ink, StickyTint)
  c.pushClip(area)
  c.fillRect(area, band)
  if gw > 0:
    c.fillRect(rectF(vp.x, vp.y, gw, h), mixOklch(gbg, ink, StickyTint))
    c.fillRect(rectF(vp.x + gw - 1, vp.y, 1, h), t.border)
  for k, line in lines:
    let y = vp.y + float32(k) * rh
    var mk = e.fMarkers.lowerBound(Marker(line: line, kind: mkBookmark), markerLess)
    while mk < e.fMarkers.len and e.fMarkers[mk].line == line:
      e.drawMarkerIcon(c, rectF(vp.x, y, e.markerW, rh), e.fMarkers[mk].kind)
      inc mk
    if e.numbersW > 0:
      let s = $(line + 1)
      c.drawText(s, e.font, vp.x + e.markerW + e.numbersW - NumPadR - float32(s.len) * e.fAdv,
                 y + baseOff, if line == m.caret.line: ink else: numMuted)
  c.pushClip(rectF(textArea.x, vp.y, textArea.w, h))
  # taken once: each exact lex moves the frontier, which would let the next
  # header reach further and chain synchronous lexes in one paint
  let exactTo = if e.fHl == nil: 0 else: e.fHl.cleanCount + ExactAhead
  for k, line in lines:
    template text: untyped = m.line(line)
    var toks: seq[Token] = @[]
    if e.fHl == nil: toks = @[Token(start: 0, len: text.len, kind: tkText)]
    elif line <= exactTo: toks = e.fHl.tokens(line)
    else: discard e.fHl.lexLineGuarded(text, LexState(0), toks)     # huge file, far jump
    e.drawTokens(c, text, toks, e.lineSpan(line, 0), e.textX0, vp.y + float32(k) * rh + baseOff, enabled, textArea)
  c.popClip()
  c.fillRect(rectF(area.x, area.bottom - 1, area.w, 1), t.borderStrong)
  c.popClip()
  # a soft shadow under the band, fading over a few pixels
  c.pushClip(rectF(area.x, area.bottom, area.w, StickyShadow))
  for i in 0 ..< int(StickyShadow):
    let f = 1'f32 - float32(i) / StickyShadow
    c.fillRect(rectF(area.x, area.bottom + float32(i), area.w, 1), t.shadow.mulAlpha(f))
  c.popClip()

method paint*(e: CodeEdit, c: Canvas) =
  e.refreshMetrics()
  e.refreshStyles()
  e.syncContent()
  let t = e.theme
  let enabled = e.isEnabled
  let foc = e.focused
  let r = e.clientRect
  let hot = e.host of UiRoot and UiRoot(e.host).hovered == Control(e)
  let bg = e.fieldFill(t, enabled)
  let ink = e.ink(t, bg, enabled)
  let bc =
    if not enabled: t.border
    elif foc: t.accent
    elif hot: t.borderStrong
    else: t.border
  c.fillFrame(r, t, e.fBorder, bg)

  let vp = e.viewport
  let rh = e.rowH
  let adv = e.fAdv
  let gw = e.gutterW
  let m = e.fModel
  let mw = e.minimapWidth
  let textArea = rectF(vp.x + gw, vp.y, max(vp.w - gw - mw, 0), vp.h)
  let x0 = e.textX0
  let fm = c.fontMetrics(e.font)
  let baseOff = max(floor((rh - (fm.ascent + fm.descent)) / 2), 0)
  let nRows = e.rowCount
  let firstRow = max(int(floor((e.scrollPosY - float64(PadY)) / float64(rh))), 0)

  # the visible rows, and the lines they show
  var rows: seq[RowSpan] = @[]
  var rowLines: seq[int] = @[]
  var row = firstRow
  while row < nRows and e.rowTop(row) < vp.bottom:
    let sp = e.rowSpan(row)
    rows.add sp
    if rowLines.len == 0 or rowLines[^1] != sp.line: rowLines.add sp.line
    inc row
  e.prepareTokens(rowLines)
  let sel0 = m.selection
  let selA = sel0.startPos
  let selB = sel0.endPos
  let composing = e.compActive
  let showSel = not composing and not sel0.isEmpty and enabled
  # the selection keeps its colour while the find bar has the focus
  let selFoc = foc or e.findBarFocused
  let selCol = if selFoc: t.selection else: t.selectionInactive
  let caretLine = m.caret.line
  # the selections of the extra carets that touch the rows in view
  var extraSels: seq[Selection] = @[]
  if not composing and enabled and rowLines.len > 0:
    for xc in e.fExtraCarets:
      let s = sel(xc.anchor, xc.pos)
      if not s.isEmpty and s.endPos.line >= rowLines[0] and s.startPos.line <= rowLines[^1]:
        extraSels.add s
  let bm = if e.fHiBrackets and enabled: e.matchingBracket() else: BracketMatch()
  if rowLines.len > 0: discard e.visibleMatches(rowLines[0], rowLines[^1])
  else: e.fVisMatches.setLen 0
  template matches: untyped = e.fVisMatches
  var mi = 0
  let lineHi = mix(bg, t.accent, 0.07'f32)
  let guideCol = mix(bg, ink, 0.12'f32)
  let wsCol = mix(bg, ink, 0.30'f32)
  let matchCol = hex"#f59e0b"
  # the decorations that touch the rows in view, with their colours
  var decos: seq[tuple[a, b: CodePos, kind: DecorationKind, col: Color, empty: bool]] = @[]
  if rowLines.len > 0 and e.fDecos.len > 0 and enabled:
    let l0 = rowLines[0]
    let l1 = rowLines[^1]
    for l in e.fDecos:
      for d in l.items:
        let (a, b) = decoRange(m, d)
        if b.line < l0 or a.line > l1: continue
        let col =
          if d.color.a != 0: d.color
          else:
            case d.kind
            of dkSquiggleError: t.danger
            of dkSquiggleWarning: hex"#f59e0b"
            of dkSquiggleInfo: hex"#3b82f6"
            of dkUnderline: t.accent
            of dkBackground: t.accent.withAlpha(46)
        decos.add (a, b, d.kind, col, d.startPos == d.endPos)
  template decoSpan(dc: untyped, sp: RowSpan, text: string, body: untyped) =
    ## Runs `body` with `xa`, `xb` set to the part of `dc` on row `sp` (if any).
    if sp.line >= dc.a.line and sp.line <= dc.b.line:
      let from0 = if sp.line == dc.a.line: min(dc.a.col, text.len) else: 0
      let to0 = if sp.line == dc.b.line: dc.b.col else: text.len
      let lo = max(from0, sp.a)
      let hi = if sp.last: to0 else: min(to0, sp.b)
      if hi > lo or (from0 == to0 and lo == hi and (sp.last or lo < sp.b)):
        let xa {.inject.} = x0 + e.xInRow(text, sp, lo)
        var xb {.inject.} = x0 + e.xInRow(text, sp, hi)
        if hi > text.len: xb += adv * float32(hi - text.len)   # past the end of the line
        if dc.empty and xb - xa < adv: xb = xa + adv
        if xb > xa: body

  c.pushClip(textArea)
  for ri, sp in rows:
    let line = sp.line
    let y = e.rowTop(firstRow + ri)
    let rowRect = rectF(textArea.x, y, textArea.w, rh)
    if c.isClippedOut(rowRect): continue
    template text: untyped = e.displayText(line)        # no copies of the line
    template plainText: untyped = m.line(line)
    template drawSel(sa, sb: CodePos) =
      if line >= sa.line and line <= sb.line:
        let lo = if line == sa.line: max(sa.col, sp.a) else: sp.a
        let hi = if line == sb.line: min(sb.col, sp.b) else: sp.b
        let xa = x0 + e.xInRow(m.line(line), sp, lo)
        var xb = x0 + e.xInRow(m.line(line), sp, hi)
        if line < sb.line and sp.last: xb += adv * 0.7'f32          # the selected line break
        if hi >= lo and xb > xa: c.fillRect(rectF(xa, y, xb - xa, rh), selCol)
    # current line
    if e.fHiLine and line == caretLine and enabled and (not showSel or selFoc):
      c.fillRect(rowRect, lineHi)
    elif e.hasMarker(line, mkCurrent):
      c.fillRect(rowRect, hex"#eab308".withAlpha(46))
    # background decorations
    for dc in decos:
      if dc.kind == dkBackground:
        decoSpan(dc, sp, plainText):
          c.fillRect(rectF(xa, y, xb - xa, rh), dc.col)
    # matches of the find bar: in order and disjoint, so one walk along the line
    while mi < matches.len and (matches[mi].a.line < line or
          (matches[mi].a.line == line and matches[mi].b.col <= sp.a and
           matches[mi].a.col < sp.a)): inc mi
    var walk = Walk(i: sp.a, x: sp.x)
    var mk = mi                    # a match may go on in the next row
    while mk < matches.len and matches[mk].a.line == line and
          (sp.last or matches[mk].a.col < sp.b):
      let mt = matches[mk]
      inc mk
      e.walkTo(plainText, walk, max(mt.a.col, sp.a))
      let xa = x0 + walk.x
      if xa > textArea.right: break           # the rest is out of view
      e.walkTo(plainText, walk, min(mt.b.col, sp.b))
      let xb = x0 + walk.x
      if xb < textArea.x: continue
      c.fillRect(rectF(xa, y + 1, max(xb - xa, 2), rh - 2), matchCol.withAlpha(70))
      c.frameRect(rectF(xa, y + 1, max(xb - xa, 2), rh - 2), matchCol.withAlpha(150), 1)
    # selection
    if showSel: drawSel(selA, selB)
    for xs in extraSels: drawSel(xs.startPos, xs.endPos)
    # bracket match
    if bm.found:
      for p in [bm.a, bm.b]:
        if p.line == line and p.col >= sp.a and p.col < sp.b:
          let xa = x0 + e.xInRow(plainText, sp, p.col)
          let xb = x0 + e.xInRow(plainText, sp, nextBoundary(plainText, p.col))
          c.fillRect(rectF(xa, y + 1, xb - xa, rh - 2), t.accent.withAlpha(46))
          c.frameRect(rectF(xa, y + 1, xb - xa, rh - 2), t.accent.withAlpha(150), 1)
    # indent guides
    if e.fShowGuides and plainText.len > 0:
      let iw = indentWidth(plainText, m.tabWidth)
      if iw > 0:
        var k = 0
        while (k + 1) * m.tabWidth <= iw:
          let gx = x0 + float32(k * m.tabWidth) * adv
          if sp.k > 0 and gx >= x0 + sp.x: break
          c.fillRect(rectF(gx, y, 1, rh), guideCol)
          inc k
    # text
    let ty = y + baseOff
    if text.len > 0:
      let useTokens = e.fHl != nil and not (composing and line == e.compLine)
      if not useTokens:
        e.drawTokens(c, text, [Token(start: 0, len: text.len, kind: tkText)],
                     sp, x0, ty, enabled, textArea)
      else:
        if e.fApprox:
          let k = e.winIndex(line)
          if k >= 0:
            e.drawTokens(c, text, e.fWinToks[k], sp, x0, ty, enabled, textArea)
          else:
            e.drawTokens(c, text, emptyTokens, sp, x0, ty, enabled, textArea)
        else:
          e.drawTokens(c, text, e.fHl.tokens(line), sp, x0, ty, enabled, textArea)
    # whitespace marks
    if e.fShowWs and text.len > 0:
      var w = Walk(i: sp.a, x: sp.x)
      var i = sp.a
      while i < sp.b:
        let ch = text[i]
        if ch == ' ' or ch == '\t':
          e.walkTo(text, w, i)
          let xs = x0 + w.x
          if xs > textArea.right: break
          if ch == ' ':
            let d = max(rh * 0.09'f32, 1.4'f32)
            c.fillRect(rectF(xs + adv / 2 - d / 2, y + rh / 2 - d / 2, d, d), wsCol)
          else:
            e.walkTo(text, w, i + 1)
            let xe = x0 + w.x
            let cy = y + rh / 2
            c.line(xs + 2, cy, xe - 3, cy, wsCol, 1)
            c.line(xe - 6, cy - 3, xe - 3, cy, wsCol, 1)
            c.line(xe - 6, cy + 3, xe - 3, cy, wsCol, 1)
        inc i
    # the folded pill
    if sp.last and e.isCollapsed(line):
      let pr = e.pillRect(line)
      c.fillRoundRect(pr, 3, mix(bg, ink, 0.10'f32))
      c.strokeRoundRect(pr, 3, mix(bg, ink, 0.22'f32), 1)
      let cy = pr.y + pr.h / 2 + 2
      for k in -1 .. 1:
        c.fillRect(rectF(pr.x + pr.w / 2 + float32(k) * 4.5 - 1, cy - 1.5, 2, 2), t.textMuted)
    # squiggles and underlines
    if decos.len > 0:
      let base = y + baseOff + fm.ascent
      for dc in decos:
        if dc.kind == dkBackground: continue
        decoSpan(dc, sp, plainText):
          if dc.kind == dkUnderline:
            underline(c, xa, xb, min(base + 1.5'f32, y + rh - 1), 1, dc.col)
          else:
            let top = min(base + 1'f32, y + rh - 3)
            squiggle(c, xa, xb, top, dc.col, textArea.x - 4, textArea.right + 4)
    # IME underline
    if composing and line == e.compLine:
      let base = y + baseOff + fm.ascent + 1.5'f32
      let ce = e.compCol + e.composition.len
      if ce > sp.a and e.compCol < sp.b:
        let cb = e.xInRow(text, sp, ce)
        underline(c, x0 + e.xInRow(text, sp, max(e.compCol, sp.a)), x0 + cb, base, 1, ink)
        let sa = e.xInRow(text, sp, max(e.compCol + e.compCursor, sp.a))
        if sa < cb: underline(c, x0 + sa, x0 + cb, base, 2, t.accent)

  # caret
  if e.caretVisible and rowLines.len > 0:
    var carets: seq[RectF] = @[]
    if not e.isHidden(caretLine): carets.add e.caretRect
    for xc in e.fExtraCarets:
      let l = xc.pos.line
      if l < rowLines[0] or l > rowLines[^1] or e.isHidden(l): continue
      let w = if e.fOverwrite: adv else: 2'f32
      carets.add rectF(e.textX0 + e.xOfPos(xc.pos), e.rowTop(e.posRow(xc.pos)), w, rh)
    for cr in carets:
      if cr.y + cr.h > vp.y and cr.y < vp.bottom:
        let s = c.scale
        if e.fOverwrite:
          c.fillRect(rectF(floor(cr.x * s) / s, cr.y, cr.w, cr.h), ink.withAlpha(90))
          c.frameRect(rectF(floor(cr.x * s) / s, cr.y, cr.w, cr.h), ink, 1)
        else:
          c.fillRect(rectF(floor(cr.x * s) / s, cr.y, max(round(1.5'f32 * s), 1'f32) / s, cr.h),
                     ink)
  c.popClip()

  # gutter
  let gbg = if e.ownColor: e.headerFill(t, bg) else: mix(bg, t.surfaceAlt, 0.55'f32)
  let numMuted = mix(gbg, (if e.ownColor: legible(t.textMuted, gbg) else: t.textMuted), 0.85'f32)
  if gw > 0:
    let gutterRect = rectF(vp.x, vp.y, gw, vp.h)
    c.pushClip(gutterRect)
    c.fillRect(gutterRect, gbg)
    c.fillRect(rectF(gutterRect.right - 1, vp.y, 1, vp.h), t.border)
    let mw = e.markerW
    let nw = e.numbersW
    let numFont = e.font
    for ri, sp in rows:
      if sp.k > 0: continue                  # the gutter tells of lines, not rows
      let line = sp.line
      let y = e.rowTop(firstRow + ri)
      if c.isClippedOut(rectF(vp.x, y, gw, rh)): continue
      # markers
      if e.fMarkers.len > 0:
        let cell = rectF(vp.x, y, mw, rh)
        let k0 = e.fMarkers.lowerBound(Marker(line: line, kind: mkBookmark), markerLess)
        var k = k0
        while k < e.fMarkers.len and e.fMarkers[k].line == line:
          e.drawMarkerIcon(c, cell, e.fMarkers[k].kind)
          inc k
      # number
      if nw > 0:
        let s = $(line + 1)
        let right = vp.x + mw + nw - NumPadR
        let col = if line == caretLine: ink else: numMuted
        c.drawText(s, numFont, right - float32(s.len) * adv, y + baseOff, col)
      # fold chevron
      if e.fFold != nil and e.fFold.canFold(line):
        let cell = rectF(vp.x + mw + nw, y, FoldColW, rh)
        let folded = e.fFold.isCollapsed(line)
        let col = if folded: ink elif e.fGutterHot: t.textMuted else: numMuted
        drawChevron(c, cell, not folded, col)
    c.popClip()

  # sticky scroll
  let pinned = e.stickyHeaders
  if pinned.len > 0:
    e.paintSticky(c, pinned, bg, ink, gbg, numMuted, baseOff, textArea, enabled)

  # minimap
  if mw > 0:
    let mr = rectF(vp.right - mw, vp.y, mw, vp.h)
    c.pushClip(mr)
    c.fillRect(mr, mix(bg, t.surfaceAlt, 0.35'f32))
    c.fillRect(rectF(mr.x, mr.y, 1, mr.h), t.border)
    let first = e.minimapFirst
    let shown = max(min(nRows - first, int(mr.h / MiniRowH)), 0)
    # the part of the text in view
    let topRow = (e.scrollPosY - float64(PadY)) / float64(rh)
    let thumbH = min(max(vp.h / rh * MiniRowH, 4'f32), mr.h)
    let thumbY = clamp(mr.y + float32((topRow - float64(first)) * float64(MiniRowH)),
                       mr.y, max(mr.bottom - thumbH, mr.y))
    let thumb = rectF(mr.x + 1, thumbY, mr.w - 1, thumbH)
    c.fillRect(thumb, t.accent.withAlpha(36))
    c.frameRect(thumb, t.accent.withAlpha(110), 1)
    # the text, one 2px strip per row
    if shown > 0:
      for k in 0 ..< shown:
        let sp = e.rowSpan(first + k)
        let line = sp.line
        let y = mr.y + float32(k) * MiniRowH
        let hl = e.fHl != nil and line < e.fHl.cleanCount
        if hl: e.paintMiniRow(c, m.line(line), e.fHl.tokens(line), sp, mr.x + 4, y,
                              mw - 8, ink, m.tabWidth)
        else: e.paintMiniRow(c, m.line(line), emptyTokens, sp, mr.x + 4, y, mw - 8, ink,
                             m.tabWidth)
    # hotspots: the matches in view and the markers of the gutter
    template tick(row: int, x: float32, col: Color) =
      let rw = row - first
      if rw >= 0 and rw < shown:
        c.fillRect(rectF(x, mr.y + float32(rw) * MiniRowH, 3, MiniRowH), col)
    for mt in matches: tick(e.posRow(mt.a), mr.x + 1, matchCol)
    for mk in e.fMarkers:
      let col =
        case mk.kind
        of mkError, mkBreakpoint: t.danger
        of mkWarning: matchCol
        else: t.accent
      tick(e.lineRow(mk.line), mr.right - 4, col)
    c.popClip()

  # border over everything inside
  c.strokeFrame(r, t, e.fBorder, bc, t.borderWidth)
  if foc and enabled and e.fBorder != bsNone: drawFocusRing(c, r, t)
  procCall paint(Control(e), c)
