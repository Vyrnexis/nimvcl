## `LinkLabel`: static text with clickable inline links (VCL TLinkLabel).
##
## `caption` holds plain text and links written as `<a href="address">text</a>`
## or `<a>text</a>` (where the href defaults to the link text). `&lt;`, `&gt;`
## and `&amp;` are decoded. Any malformed tag is shown as plain text.
##
## `LinkLabel` never opens links by itself: handle `onLinkClick` and call
## `Application.openUrl(href)` when you want to launch a URL.
##
## Tab focuses the label only when it contains at least one link. Left and Right
## move between links; Enter and Space activate the focused link.

import std/strutils
import ../graphics/context
import ./common, ./richview
export richview.LinkClickEvent

type
  LinkSpan = object
    text: string
    linkIdx: int          ## -1 for plain text

  LinkInfo = object
    href: string
    rects: seq[RectF]

  PlacedRun = object
    text: string
    rect: RectF
    linkIdx: int

  LinkLabel* = ref object of Control
    fAlignment: HAlign
    fWordWrap: bool
    fLinkColor: Color     ## alpha 0: follow theme accent
    fSpans: seq[LinkSpan]
    fLinks: seq[LinkInfo]
    fRuns: seq[PlacedRun]
    fHoverLink: int
    fPressedLink: int
    fFocusedLink: int
    fLayoutDirty: bool
    fLastCaption: string
    fLastWidth: float32
    fLastFont: FontSpec
    fLastScale: float32   ## 0: laid out without a window
    onLinkClick*: LinkClickEvent

# ------------------------------------------------------------------ parsing

func decodeEntities(s: string): string =
  ## Decodes `&lt;`, `&gt;` and `&amp;` in one pass.
  if s.find('&') < 0: return s
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    if s[i] == '&':
      if i + 4 <= s.len and s[i ..< i + 4] == "&lt;":
        result.add '<'
        i += 4
        continue
      if i + 4 <= s.len and s[i ..< i + 4] == "&gt;":
        result.add '>'
        i += 4
        continue
      if i + 5 <= s.len and s[i ..< i + 5] == "&amp;":
        result.add '&'
        i += 5
        continue
    result.add s[i]
    inc i

proc parseOpenAnchor(s: string, start: int): tuple[ok: bool, afterGt: int, hasHref: bool, href: string] =
  ## Parses `<a ...>` starting at `start` (which points to `<`).
  if start + 2 >= s.len or s[start] != '<': return
  if s[start + 1] != 'a' and s[start + 1] != 'A': return
  var i = start + 2
  if i >= s.len: return
  if s[i] == '>':
    return (true, i + 1, false, "")
  if s[i] notin {' ', '\t'}: return
  while i < s.len and s[i] in {' ', '\t'}: inc i
  if i >= s.len: return
  if s[i] == '>':
    return (true, i + 1, false, "")
  # Expect href="value" or href='value'
  if i + 5 > s.len or toLowerAscii(s[i ..< i + 4]) != "href": return
  i += 4
  while i < s.len and s[i] in {' ', '\t'}: inc i
  if i >= s.len or s[i] != '=': return
  inc i
  while i < s.len and s[i] in {' ', '\t'}: inc i
  if i >= s.len or s[i] notin {'"', '\''}: return
  let quote = s[i]
  inc i
  let valStart = i
  while i < s.len and s[i] != quote: inc i
  if i >= s.len: return
  let rawHref = s[valStart ..< i]
  inc i
  while i < s.len and s[i] in {' ', '\t'}: inc i
  if i >= s.len or s[i] != '>': return
  result = (true, i + 1, true, decodeEntities(rawHref))

proc findCloseAnchor(s: string, start: int): tuple[ok: bool, closeStart, afterClose: int] =
  ## Finds `</a>` (case-insensitive) at or after `start`.
  result = (false, 0, 0)
  var i = start
  while i + 4 <= s.len:
    if s[i] == '<' and s[i + 1] == '/' and
       (s[i + 2] == 'a' or s[i + 2] == 'A') and s[i + 3] == '>':
      return (true, i, i + 4)
    inc i

proc appendPlain(spans: var seq[LinkSpan], raw: string) =
  if raw.len == 0: return
  let decoded = decodeEntities(raw)
  if spans.len > 0 and spans[^1].linkIdx == -1:
    spans[^1].text.add decoded
  else:
    spans.add LinkSpan(text: decoded, linkIdx: -1)

proc parseLinks(caption: string, spans: var seq[LinkSpan], links: var seq[LinkInfo]) =
  spans.setLen 0
  links.setLen 0
  var i = 0
  var plainStart = 0
  while i < caption.len:
    if caption[i] == '<':
      let open = parseOpenAnchor(caption, i)
      if open.ok:
        let close = findCloseAnchor(caption, open.afterGt)
        if close.ok:
          appendPlain(spans, caption[plainStart ..< i])
          let linkText = decodeEntities(caption[open.afterGt ..< close.closeStart])
          if linkText.len > 0:             # else there is nothing to click
            spans.add LinkSpan(text: linkText, linkIdx: links.len)
            links.add LinkInfo(href: if open.hasHref: open.href else: linkText)
          i = close.afterClose
          plainStart = i
          continue
    inc i
  appendPlain(spans, caption[plainStart .. ^1])

# ----------------------------------------------------------------- properties

proc ensureParsed(l: LinkLabel) =
  if l.fLastCaption != l.caption:
    l.fLastCaption = l.caption
    parseLinks(l.caption, l.fSpans, l.fLinks)
    if l.fHoverLink >= 0: l.cursor = crDefault
    l.fHoverLink = -1
    l.fPressedLink = -1
    if l.fLinks.len == 0: l.fFocusedLink = -1
    elif l.fFocusedLink >= l.fLinks.len or (l.focused and l.fFocusedLink < 0):
      l.fFocusedLink = 0
    l.fLayoutDirty = true

proc displayText*(l: LinkLabel): string =
  ## The caption as shown: without the link tags.
  result = ""
  l.ensureParsed()
  for sp in l.fSpans: result.add sp.text

func alignment*(l: LinkLabel): HAlign = l.fAlignment
proc `alignment=`*(l: LinkLabel, v: HAlign) =
  if v == l.fAlignment: return
  l.fAlignment = v
  l.fLayoutDirty = true
  l.invalidate()

func wordWrap*(l: LinkLabel): bool = l.fWordWrap
proc `wordWrap=`*(l: LinkLabel, v: bool) =
  if v == l.fWordWrap: return
  l.fWordWrap = v
  l.fLayoutDirty = true
  l.invalidate()
  if l.autoSize: l.requestLayout()

func linkColor*(l: LinkLabel): Color = l.fLinkColor
proc `linkColor=`*(l: LinkLabel, v: Color) =
  ## Fixed link colour; alpha 0 (default) follows the theme's accent colour.
  if v == l.fLinkColor: return
  l.fLinkColor = v
  l.invalidate()

proc linkCount*(l: LinkLabel): int =
  ## Number of parsed links in `caption`.
  l.ensureParsed()
  l.fLinks.len

proc linkHref*(l: LinkLabel, index: int): string =
  ## Href of the link at `index`.
  l.ensureParsed()
  l.fLinks[index].href

proc focusedLink*(l: LinkLabel): int =
  ## Index of the keyboard-focused link, or -1 if none.
  l.ensureParsed()
  l.fFocusedLink

# ------------------------------------------------------------------- layout

type Token = object
  text: string
  linkIdx: int
  isNewline: bool

proc tokenize(spans: seq[LinkSpan]): seq[Token] =
  result = @[]
  for sp in spans:
    var i = 0
    while i < sp.text.len:
      if sp.text[i] == '\n':
        result.add Token(text: "", linkIdx: sp.linkIdx, isNewline: true)
        inc i
      elif sp.text[i] == ' ':
        let start = i
        while i < sp.text.len and sp.text[i] == ' ': inc i
        result.add Token(text: sp.text[start ..< i], linkIdx: sp.linkIdx)
      else:
        let start = i
        while i < sp.text.len and sp.text[i] != ' ' and sp.text[i] != '\n': inc i
        result.add Token(text: sp.text[start ..< i], linkIdx: sp.linkIdx)

proc linkFont(base: FontSpec): FontSpec =
  result = base
  result.style.incl fsUnderline

proc measurePiece(l: LinkLabel, text: string, isLink: bool): SizeF =
  if text.len == 0: return sizeF(0, 0)
  let f = if isLink: linkFont(l.font) else: l.font
  if l.canMeasure:
    l.measure(text, f)
  else:
    sizeF(float32(text.len) * l.font.size * 0.55'f32, l.font.size * 1.25'f32)

proc lineHeightOf(l: LinkLabel): float32 =
  if l.canMeasure:
    ceil(l.measure("Ag", l.font).h)
  else:
    ceil(l.font.size * 1.25'f32)

proc layoutRuns(l: LinkLabel, maxW: float32): SizeF =
  l.ensureParsed()
  l.fRuns.setLen 0
  for i in 0 ..< l.fLinks.len:
    l.fLinks[i].rects.setLen 0

  let lh = l.lineHeightOf
  let toks = tokenize(l.fSpans)
  let wrap = l.fWordWrap and maxW > 0

  var lines: seq[seq[PlacedRun]] = @[]
  var lineWidths: seq[float32] = @[]
  var cur: seq[PlacedRun] = @[]
  var curW = 0'f32

  proc flushLine() =
    lines.add cur
    lineWidths.add curW
    cur = @[]
    curW = 0'f32

  for tok in toks:
    if tok.isNewline:
      flushLine()
      continue
    let isLink = tok.linkIdx >= 0
    let w = l.measurePiece(tok.text, isLink).w
    if wrap and cur.len > 0 and curW + w > maxW:
      flushLine()
      if tok.text.strip().len == 0:
        continue
    cur.add PlacedRun(text: tok.text, rect: rectF(curW, 0, w, lh), linkIdx: tok.linkIdx)
    curW += w
  flushLine()

  let boxW = if maxW > 0: maxW else: 0'f32
  var widest = 0'f32
  var y = 0'f32
  for li, ln in lines:
    let lw = lineWidths[li]
    if lw > widest: widest = lw
    let xOff =
      if boxW <= 0 or l.fAlignment == taLeft: 0'f32
      elif l.fAlignment == taCenter: max((boxW - lw) * 0.5'f32, 0'f32)
      else: max(boxW - lw, 0'f32)
    for run in ln:
      let r = rectF(run.rect.x + xOff, y, run.rect.w, run.rect.h)
      l.fRuns.add PlacedRun(text: run.text, rect: r, linkIdx: run.linkIdx)
      if run.linkIdx >= 0:
        l.fLinks[run.linkIdx].rects.add r
    y += lh

  result = sizeF(ceil(widest) + 2, ceil(y))

proc ensureLayout(l: LinkLabel) =
  l.ensureParsed()
  let scale = if l.canMeasure: l.renderCtx.scale else: 0'f32
  if not l.fLayoutDirty and l.fLastWidth == l.width and l.fLastFont == l.font and
      l.fLastScale == scale: return
  l.fLastScale = scale
  l.fLastWidth = l.width
  l.fLastFont = l.font
  l.fLayoutDirty = false
  discard l.layoutRuns(l.width)

proc linkAt(l: LinkLabel, x, y: float32): int =
  l.ensureLayout()
  let pt = pointF(x, y)
  for i, lk in l.fLinks:
    for r in lk.rects:
      if r.contains(pt): return i
  -1

proc activateLink(l: LinkLabel, idx: int) =
  if not l.isEnabled or idx < 0 or idx >= l.fLinks.len: return
  let h = l.onLinkClick
  if h != nil: h(l, l.fLinks[idx].href)

# ------------------------------------------------------------------ methods

method preferredSize*(l: LinkLabel): SizeF =
  if not l.canMeasure: return sizeF(l.width, l.height)
  l.ensureParsed()
  let maxW = if l.fWordWrap and l.width > 0: l.width else: 0'f32
  let sz = l.layoutRuns(maxW)
  l.fLayoutDirty = true
  if l.fWordWrap and l.width > 0:
    result = sizeF(l.width, sz.h)
  else:
    result = sz

method canFocus*(l: LinkLabel): bool =
  l.ensureParsed()
  l.isVisible and l.isEnabled and l.fLinks.len > 0

method doEnter*(l: LinkLabel) =
  procCall doEnter(Control(l))
  l.ensureParsed()
  if l.fLinks.len > 0 and (l.fFocusedLink < 0 or l.fFocusedLink >= l.fLinks.len):
    l.fFocusedLink = 0
  l.invalidate()

method doExit*(l: LinkLabel) =
  l.fPressedLink = -1
  procCall doExit(Control(l))
  l.invalidate()

method doMouseMove*(l: LinkLabel, shift: ShiftState, x, y: float32) =
  procCall doMouseMove(Control(l), shift, x, y)
  let hit = if l.isEnabled: l.linkAt(x, y) else: -1
  if hit != l.fHoverLink:
    l.fHoverLink = hit
    l.cursor = if hit >= 0: crHand else: crDefault
    l.invalidate()

method doMouseLeave*(l: LinkLabel) =
  if l.fHoverLink >= 0:
    l.fHoverLink = -1
    l.cursor = crDefault
    l.invalidate()
  procCall doMouseLeave(Control(l))

method doMouseDown*(l: LinkLabel, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  procCall doMouseDown(Control(l), button, shift, x, y)
  if button != mbLeft or not l.isEnabled: return
  let hit = l.linkAt(x, y)
  l.fPressedLink = hit
  if hit >= 0:
    l.fFocusedLink = hit
    l.invalidate()

method doMouseUp*(l: LinkLabel, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  procCall doMouseUp(Control(l), button, shift, x, y)
  if button != mbLeft: return
  let pressed = l.fPressedLink
  l.fPressedLink = -1
  if pressed >= 0 and l.isEnabled and l.linkAt(x, y) == pressed:
    l.activateLink(pressed)

method captureLost*(l: LinkLabel) =
  l.fPressedLink = -1
  procCall captureLost(Control(l))

method doKeyDown*(l: LinkLabel, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(l), key, shift)
  if key == Key(0) or not l.isEnabled or shift * {ssCtrl, ssAlt, ssSuper} != {}: return
  l.ensureParsed()
  if l.fLinks.len == 0: return
  if key == keyLeft:
    if l.fFocusedLink > 0: dec l.fFocusedLink
    elif l.fFocusedLink < 0: l.fFocusedLink = 0
    key = Key(0)
    l.invalidate()
  elif key == keyRight:
    if l.fFocusedLink < 0: l.fFocusedLink = 0
    elif l.fFocusedLink < l.fLinks.high: inc l.fFocusedLink
    key = Key(0)
    l.invalidate()
  elif key == keyEnter or key == keySpace:
    if l.fFocusedLink >= 0 and l.fFocusedLink < l.fLinks.len:
      l.activateLink(l.fFocusedLink)
    key = Key(0)

method paint*(l: LinkLabel, c: Canvas) =
  let t = l.theme
  l.ensureLayout()
  let en = l.isEnabled
  let plainCol = l.ink(t, l.color, en, t.text)
  let baseLinkCol = if l.fLinkColor.a > 0: l.fLinkColor else: t.accent
  let ulFont = linkFont(l.font)

  for run in l.fRuns:
    if run.linkIdx >= 0:
      let col =
        if not en: l.ink(t, l.color, false, baseLinkCol)
        elif run.linkIdx == l.fHoverLink: mix(baseLinkCol, t.accentText, 0.18)
        else: baseLinkCol
      c.textRect(run.text, ulFont, run.rect, col, taLeft, vaTop,
                 wrap = false, ellipsis = false)
    else:
      c.textRect(run.text, l.font, run.rect, plainCol, taLeft, vaTop,
                 wrap = false, ellipsis = false)

  if en and l.focusVisible and l.fFocusedLink >= 0 and l.fFocusedLink < l.fLinks.len:
    # One ring per line; the words and spaces of a link are separate rects.
    var ring = RectF()
    for r in l.fLinks[l.fFocusedLink].rects:
      if ring.w > 0 and r.y == ring.y: ring.w = r.right - ring.x
      else:
        if ring.w > 0: drawFocusRing(c, ring, t, 2)
        ring = r
    if ring.w > 0: drawFocusRing(c, ring, t, 2)

  procCall paint(Control(l), c)

# -------------------------------------------------------------- construction

proc initLinkLabel*(l: LinkLabel, owner: Component = nil) =
  l.initControl(owner)
  l.fHoverLink = -1
  l.fPressedLink = -1
  l.fFocusedLink = -1
  l.fLayoutDirty = true
  l.setBounds(0, 0, 80, 20)
  l.autoSize = true

proc newLinkLabel*(parent: Container = nil, caption = "", left = 0'f32, top = 0'f32,
                   width = -1'f32, height = -1'f32): LinkLabel {.discardable.} =
  new result
  result.initLinkLabel(parent)
  result.caption = caption
  if width >= 0 or height >= 0: result.autoSize = false
  result.placeControl(parent, left, top, width, height)
