## `RichView`: read-only rich document viewer with vertical scrolling.
##
## Displays a `RichDocument` composed of headings, paragraphs, bulleted list
## items, and fenced code blocks. Inline runs support bold, italic, inline code
## chips, and clickable underlined links (`onLinkClick`). Tab focuses the
## viewer once. Arrow keys select a link and Enter or Space opens it.
##
## For a log or a chat, add blocks with `appendBlock`: only the new block is laid
## out and the text on screen stays where it is. `followEnd` keeps the end in
## view while the user is there, and `maxBlocks` drops the oldest blocks.

import std/[deques, strutils]
import ../graphics/context
import ./common, ./scrolling, ./textutil

type
  RichRunStyle* = enum rsBold, rsItalic, rsCode, rsLink

  RichRun* = object
    text*: string
    styles*: set[RichRunStyle]
    href*: string

  RichBlockKind* = enum rbParagraph, rbHeading, rbListItem, rbCodeBlock

  RichBlock* = object
    kind*: RichBlockKind
    level*: int
    runs*: seq[RichRun]
    code*: string

  RichDocument* = object
    blocks*: seq[RichBlock]

  LinkClickEvent* = proc (sender: Control, href: string)

  LaidBoxKind = enum lbCodeBg, lbBullet

  LaidBox = object
    kind: LaidBoxKind
    rect: RectF

  LaidSpan = object
    text: string
    rect: RectF
    font: FontSpec
    styles: set[RichRunStyle]
    href: string
    isCodeChip: bool

  LaidBlock = object
    ## A block and its layout. Spans and boxes are relative to `top`, so blocks
    ## can be added and dropped without touching the others.
    src: RichBlock
    top, height: float64     # `top` counts from an arbitrary origin, see `yOf`
    spans: seq[LaidSpan]
    links: seq[Slice[int]]   # span indices of each link run, with wrapped lines
    boxes: seq[LaidBox]
    right: float32           # right edge of the widest line
    wrapped: bool            # depends on the width

  LinkPos = tuple[blk, link: int]

  LayoutKey = tuple          ## what a layout was made for
    width: float32
    font, mono: FontSpec
    scale: float32           # 0: not measurable yet (no window)

  RichView* = ref object of ScrollingControl
    fBlocks: Deque[LaidBlock]
    fLaid: int               # the blocks before this one have a layout
    fLayoutKey: LayoutKey
    fTrimmed: float64        # height dropped at the top and still in `scrollPos`
    fMaxBlocks: int
    fFollowEnd: bool
    fAtEnd: bool             # the user left the view at the end
    fPlacing: bool           # `scrollPos` changes because of a layout
    fLink: LinkPos
    fHoverHref: string
    fPressedHref: string
    onLinkClick*: LinkClickEvent

const
  CodeBlockPad = 8'f32
  CodeBlockRadius = 6'f32
  CodeChipPadX = 4'f32
  CodeChipPadY = 1'f32
  CodeChipRadius = 4'f32
  BulletIndent = 18'f32
  BulletSize = 4.5'f32
  LineGap = 3'f32
  HeadingGap = 10'f32

# ---------------------------------------------------------------- properties

proc ensureLayout*(r: RichView)

func blockCount*(r: RichView): int = r.fBlocks.len

proc document*(r: RichView): RichDocument =
  ## A copy of all blocks.
  result = RichDocument(blocks: newSeqOfCap[RichBlock](r.fBlocks.len))
  for b in r.fBlocks: result.blocks.add b.src

proc dropOldest(r: RichView, count: int) =
  ## Forgets the first `count` blocks. The next layout moves `scrollPos` by
  ## their height, so the text on screen stays in place.
  let n = min(count, r.fBlocks.len)
  if n <= 0: return
  if n < r.fLaid: r.fTrimmed += r.fBlocks[n].top - r.fBlocks[0].top
  else: r.fTrimmed = r.contentH            # nothing that was on screen is left
  for _ in 1 .. n: r.fBlocks.popFirst()
  r.fLaid = max(r.fLaid - n, 0)
  r.fLink = if r.fLink.blk < n: (0, 0) else: (r.fLink.blk - n, r.fLink.link)

proc trimBlocks(r: RichView) =
  if r.fMaxBlocks > 0: r.dropOldest(r.fBlocks.len - r.fMaxBlocks)

proc `document=`*(r: RichView, doc: RichDocument) =
  ## Replaces everything and shows the top, or the end when `followEnd` is set
  ## and the end was in view.
  let first = if r.fMaxBlocks > 0: max(doc.blocks.len - r.fMaxBlocks, 0) else: 0
  r.fBlocks.clear()
  for i in first ..< doc.blocks.len: r.fBlocks.addLast LaidBlock(src: doc.blocks[i])
  r.fLaid = 0
  r.fTrimmed = 0
  r.fLink = (0, 0)
  r.fHoverHref = ""
  r.fPressedHref = ""
  if not (r.fFollowEnd and r.fAtEnd): r.scrollTo(0, 0)
  r.invalidate()

proc appendBlocks*(r: RichView, blocks: openArray[RichBlock]) =
  ## Adds `blocks` at the end without laying out the others. The visible text
  ## stays where it is, unless `followEnd` keeps the end in view.
  if blocks.len == 0: return
  for b in blocks: r.fBlocks.addLast LaidBlock(src: b)
  r.trimBlocks()
  if r.canMeasure: r.ensureLayout()        # else the first paint does it
  r.invalidate()

proc appendBlock*(r: RichView, blk: RichBlock) =
  ## Adds one block at the end, see `appendBlocks`.
  r.appendBlocks([blk])

proc clear*(r: RichView) = r.document = RichDocument()

func maxBlocks*(r: RichView): int = r.fMaxBlocks
proc `maxBlocks=`*(r: RichView, v: int) =
  ## The oldest blocks go when there are more than this many; 0 (the default)
  ## keeps all.
  r.fMaxBlocks = max(v, 0)
  r.trimBlocks()
  r.invalidate()

func followEnd*(r: RichView): bool = r.fFollowEnd
proc `followEnd=`*(r: RichView, v: bool) =
  ## When true, a view that is scrolled to the end stays there as blocks are
  ## added or the size changes, as in a log (default false).
  r.fFollowEnd = v
  r.fAtEnd = r.scrollPosY >= r.maxScrollY - 1
  r.invalidate()

func scrollY*(r: RichView): float32 = float32(r.scrollPosY)
proc `scrollY=`*(r: RichView, v: float32) =
  r.ensureLayout()
  r.scrollTo(0, float64(v))

proc scrollToEnd*(r: RichView) =
  r.ensureLayout()
  r.scrollTo(0, r.maxScrollY)

proc `padding=`*(r: RichView, v: float32) =
  ## Convenience setter for uniform padding in logical px.
  Container(r).padding = spacing(v)

# ------------------------------------------------------------------- layout

proc tokenize(text: string): seq[string] =
  ## Splits `text` into words, whitespace runs, and explicit `\n` breaks.
  result = @[]
  var i = 0
  while i < text.len:
    if text[i] == '\n':
      result.add "\n"
      inc i
    elif text[i] in {' ', '\t'}:
      let start = i
      while i < text.len and text[i] in {' ', '\t'}: inc i
      result.add text[start ..< i]
    else:
      let start = i
      while i < text.len and text[i] notin {' ', '\t', '\n'}: inc i
      result.add text[start ..< i]

proc headingSize(base: float32, level: int): float32 =
  case level
  of 0, 1: round(base * 1.6'f32)
  of 2: round(base * 1.35'f32)
  of 3: round(base * 1.15'f32)
  else: round(base * 1.05'f32)

proc spanFont(r: RichView, base: FontSpec, styles: set[RichRunStyle],
              t: Theme): FontSpec =
  result = base
  if rsCode in styles:
    result.family = t.monoFont.family
    result.size = max(base.size - 1'f32, 10'f32)
  if rsBold in styles: result.style.incl fsBold
  if rsItalic in styles: result.style.incl fsItalic
  if rsLink in styles: result.style.incl fsUnderline

proc layoutRuns(r: RichView, lb: var LaidBlock, baseFont: FontSpec,
                startX, maxW: float32, y: var float32, t: Theme) =
  let defaultLineH = r.textHeight(baseFont)
  var x = startX
  var lineH = defaultLineH
  var lineStart = lb.spans.len

  template finishLine() =
    # Vertically align spans on the line to bottom-ish / center of lineH
    for idx in lineStart ..< lb.spans.len:
      let sh = lb.spans[idx].rect.h
      if sh < lineH:
        lb.spans[idx].rect.y += floor((lineH - sh) / 2)
    y += lineH + LineGap
    x = startX
    lineH = defaultLineH
    lineStart = lb.spans.len

  for run in lb.src.runs:
    let f = r.spanFont(baseFont, run.styles, t)
    let isChip = rsCode in run.styles
    let first = lb.spans.len
    let tokens = tokenize(run.text)
    for tok in tokens:
      if tok == "\n":
        finishLine()
        continue
      let isSpace = tok[0] in {' ', '\t'}
      if isSpace and x == startX:
        continue
      let tw = r.textWidth(tok, f)
      let th = r.textHeight(f)
      let itemW = if isChip: tw + 2 * CodeChipPadX else: tw
      let itemH = if isChip: th + 2 * CodeChipPadY else: th
      if x > startX and x + itemW > startX + maxW:
        lb.wrapped = true
        finishLine()
        if isSpace: continue
      lb.spans.add LaidSpan(
        text: tok,
        rect: rectF(x, y, itemW, itemH),
        font: f,
        styles: run.styles,
        href: run.href,
        isCodeChip: isChip
      )
      x += itemW
      lb.right = max(lb.right, x)
      if itemH > lineH: lineH = itemH

    if rsLink in run.styles and run.href.len > 0 and lb.spans.len > first:
      lb.links.add(first .. lb.spans.high)

  if lb.spans.len > lineStart or lb.src.runs.len == 0:
    finishLine()

proc layoutBlock(r: RichView, lb: var LaidBlock, w: float32, t: Theme) =
  ## Lays out one block for the width `w`.
  lb.spans.setLen 0
  lb.links.setLen 0
  lb.boxes.setLen 0
  lb.right = 0
  lb.wrapped = false
  let baseFont = r.font
  var y = 0'f32
  case lb.src.kind
  of rbHeading:
    let hf = baseFont.withSize(headingSize(baseFont.size, lb.src.level)).bold
    r.layoutRuns(lb, hf, 0, w, y, t)
    y += 4'f32
  of rbParagraph:
    r.layoutRuns(lb, baseFont, 0, w, y, t)
    y += 6'f32
  of rbListItem:
    let lineH = r.textHeight(baseFont)
    lb.boxes.add LaidBox(
      kind: lbBullet,
      rect: rectF(6'f32, floor((lineH - BulletSize) / 2),
                  BulletSize, BulletSize)
    )
    r.layoutRuns(lb, baseFont, BulletIndent, max(w - BulletIndent, 20'f32), y, t)
    y += 2'f32
  of rbCodeBlock:
    var mf = t.monoFont
    mf.size = max(baseFont.size - 1'f32, 10'f32)
    let lineH = r.textHeight(mf)
    y += CodeBlockPad
    let innerW = max(w - 2 * CodeBlockPad, 20'f32)
    let lines = lb.src.code.split('\n')
    for ln in lines:
      if ln.len == 0:
        y += lineH + LineGap
      else:
        # Soft-wrap very long code lines if they exceed innerW
        let lw = r.textWidth(ln, mf)
        if lw <= innerW:
          lb.spans.add LaidSpan(
            text: ln,
            rect: rectF(CodeBlockPad, y, lw, lineH),
            font: mf,
            styles: {rsCode}
          )
          lb.right = max(lb.right, CodeBlockPad + lw + CodeBlockPad)
          y += lineH + LineGap
        else:
          lb.wrapped = true
          let approxChars = max(int(floor(innerW / max(lw / float32(ln.len), 1'f32))), 1)
          var pos = 0
          while pos < ln.len:
            var endPos = snapIndex(ln, min(pos + approxChars, ln.len))
            if endPos <= pos: endPos = nextBoundary(ln, pos)
            let chunk = ln[pos ..< endPos]
            lb.spans.add LaidSpan(
              text: chunk,
              rect: rectF(CodeBlockPad, y, r.textWidth(chunk, mf), lineH),
              font: mf,
              styles: {rsCode}
            )
            y += lineH + LineGap
            pos = endPos
    y += CodeBlockPad - LineGap
    lb.boxes.add LaidBox(
      kind: lbCodeBg,
      rect: rectF(0, 0, w, max(y, lineH + 2 * CodeBlockPad))   # painted at full width
    )
    y += 8'f32

  lb.height = float64(y)

proc yOf(r: RichView, i: int): float64 =
  ## Where block `i` starts in the content.
  r.fBlocks[i].top - r.fBlocks[0].top

proc blockAtY(r: RichView, y: float64): int =
  ## The last laid out block that starts at or above `y`; 0 when `y` is above
  ## all, -1 without blocks.
  var lo = 0
  var hi = r.fLaid
  while lo < hi:
    let mid = (lo + hi) div 2
    if r.yOf(mid) <= y: lo = mid + 1
    else: hi = mid
  result = if r.fLaid == 0: -1 else: max(lo - 1, 0)

proc layoutFrom(r: RichView, first: int, w: float32, keepUnwrapped: bool) =
  ## Lays out the blocks from `first` on. With `keepUnwrapped` only the width
  ## changed, so a block whose lines still fit just moves.
  let t = r.theme
  let w = max(w, 40'f32)
  for i in first ..< r.fBlocks.len:
    if not (keepUnwrapped and i < r.fLaid and not r.fBlocks[i].wrapped and
            r.fBlocks[i].right <= w):
      r.layoutBlock(r.fBlocks[i], w, t)
    var top = 0.0
    if i > 0:
      top = r.fBlocks[i - 1].top + r.fBlocks[i - 1].height
      if r.fBlocks[i].src.kind == rbHeading: top += HeadingGap
    r.fBlocks[i].top = top
  r.fLaid = r.fBlocks.len

proc fullHeight(r: RichView): float64 =
  if r.fLaid == 0: 0.0 else: r.yOf(r.fLaid - 1) + r.fBlocks[r.fLaid - 1].height

proc place(r: RichView, h, y: float64) =
  ## New content height and position. Scrolling up comes first, so the old
  ## position is not clamped to the new height on the way.
  let was = r.fPlacing
  r.fPlacing = true
  if y < r.scrollPosY: r.scrollTo(0, y)
  r.setContentSize(0, h)
  r.scrollTo(0, y)
  r.fPlacing = was

proc layoutKey(r: RichView): LayoutKey =
  (r.viewport.w, r.font, r.theme.monoFont,
   (if r.canMeasure: r.renderCtx.scale else: 0'f32))

proc ensureLayout*(r: RichView) =
  ## Lays out what needs it: new blocks, or all when the viewport width, the
  ## font, the theme's code font or the display scale changed. The first visible
  ## block then keeps its place.
  if r.fPlacing: return                    # called from an `onScroll` handler
  let follow = r.fFollowEnd and r.fAtEnd
  # Twice at most: showing or hiding the scroll bar changes the width.
  for pass in 1 .. 2:
    let now = r.layoutKey
    let was = r.fLayoutKey
    if now == was and r.fLaid == r.fBlocks.len and r.fTrimmed == 0 and
        r.contentH == r.fullHeight: break
    var y = max(r.scrollPosY - r.fTrimmed, 0.0)
    r.fTrimmed = 0
    if now == was: r.layoutFrom(r.fLaid, now.width, false)
    else:
      let anchor = r.blockAtY(y)
      # A share of the height, as the block may get more or fewer lines.
      let into = if anchor >= 0: (y - r.yOf(anchor)) / max(r.fBlocks[anchor].height, 1)
                 else: 0.0
      r.layoutFrom(0, now.width, now.font == was.font and now.mono == was.mono and
                                 now.scale == was.scale)
      if y > 0 and anchor >= 0:
        y = round(r.yOf(anchor) + min(into, 1.0) * r.fBlocks[anchor].height)
    r.fLayoutKey = now
    r.place(r.fullHeight, y)
  if follow and r.scrollPosY < r.maxScrollY:
    r.fPlacing = true
    r.scrollTo(0, r.maxScrollY)
    r.fPlacing = false

method contentScrolled*(r: RichView) =
  if not r.fPlacing: r.fAtEnd = r.scrollPosY >= r.maxScrollY - 1
  procCall contentScrolled(ScrollingControl(r))

# ------------------------------------------------------------------- links

func linkHref(r: RichView, p: LinkPos): string =
  if p.blk < 0: ""
  else: r.fBlocks[p.blk].spans[r.fBlocks[p.blk].links[p.link].a].href

func nextLink(r: RichView, p: LinkPos, step: int): LinkPos =
  ## The link after (`step` 1) or before (-1) `p`; `p` when there is none.
  let i = p.link + step
  if i >= 0 and i < r.fBlocks[p.blk].links.len: return (p.blk, i)
  var b = p.blk + step
  while b >= 0 and b < r.fLaid:
    let n = r.fBlocks[b].links.len
    if n > 0: return (b, (if step > 0: 0 else: n - 1))
    b += step
  result = p

func currentLink(r: RichView): LinkPos =
  ## The link the keyboard is on: `fLink`, else the first one after it. A `blk`
  ## of -1 means there is none.
  result = (-1, 0)
  if r.fLink.blk < r.fLaid:
    if r.fLink.link < r.fBlocks[r.fLink.blk].links.len: return r.fLink
    let next = r.nextLink(r.fLink, 1)
    if next != r.fLink: result = next

proc revealLink(r: RichView) =
  let p = r.currentLink
  if p.blk < 0: return
  let link = r.fBlocks[p.blk].links[p.link]
  let top = r.fBlocks[p.blk].spans[link.a].rect.y
  let bottom = r.fBlocks[p.blk].spans[link.b].rect.bottom
  r.scrollIntoView(0, r.yOf(p.blk) + float64(top), 1, float64(bottom - top))
  r.invalidate()

# ------------------------------------------------------------------ hit test

proc linkPosAt(r: RichView, x, y: float32): LinkPos =
  result = (-1, 0)
  let vp = r.viewport
  if not vp.contains(pointF(x, y)): return
  let cy = float64(y - vp.y) + r.scrollPosY
  let b = r.blockAtY(cy)
  if b < 0: return
  let pt = pointF(x - vp.x, float32(cy - r.yOf(b)))
  for i, link in r.fBlocks[b].links:
    for j in link:
      if r.fBlocks[b].spans[j].rect.contains(pt): return (b, i)

proc linkAt*(r: RichView, x, y: float32): string =
  ## Returns the `href` of the link at client coordinates `(x, y)`, or "".
  r.linkHref(r.linkPosAt(x, y))

# -------------------------------------------------------------------- events

method canFocus*(r: RichView): bool =
  if not r.isVisible or not r.isEnabled: return false
  result = false
  for b in r.fBlocks:
    if b.src.kind == rbCodeBlock: continue
    for run in b.src.runs:
      if rsLink in run.styles and run.href.len > 0 and
          run.text.find(AllChars - {' ', '\t', '\n'}) >= 0:
        return true

method doEnter*(r: RichView) =
  if r.focusVisible:
    r.ensureLayout()
    r.revealLink()
  procCall doEnter(ScrollingControl(r))

method doExit*(r: RichView) =
  r.fLink = (0, 0)
  procCall doExit(ScrollingControl(r))

method doKeyDown*(r: RichView, key: var Key, shift: ShiftState) =
  procCall doKeyDown(ScrollingControl(r), key, shift)
  if not r.focused or not r.isEnabled or shift * {ssCtrl, ssAlt} != {}: return
  if key notin [keyLeft, keyUp, keyRight, keyDown, keyEnter, keySpace]: return
  r.ensureLayout()
  var p = r.currentLink
  if p.blk < 0: return
  let activate = key in [keyEnter, keySpace]
  if not activate: p = r.nextLink(p, if key in [keyLeft, keyUp]: -1 else: 1)
  r.fLink = p
  key = Key(0)
  let href = r.linkHref(p)
  r.revealLink()
  if activate and r.onLinkClick != nil: r.onLinkClick(r, href)

method scrollLineSize*(r: RichView): SizeF =
  let lh = r.textHeight(r.font) + LineGap
  sizeF(lh, lh)

method beforeLayout*(r: RichView) =
  procCall beforeLayout(ScrollingControl(r))
  r.ensureLayout()

method doMouseMove*(r: RichView, shift: ShiftState, x, y: float32) =
  r.ensureLayout()
  let href = r.linkAt(x, y)
  r.cursor = if href.len > 0: crHand else: crDefault
  if href != r.fHoverHref:
    r.fHoverHref = href
    r.invalidate()
  procCall doMouseMove(ScrollingControl(r), shift, x, y)

method doMouseLeave*(r: RichView) =
  r.cursor = crDefault
  if r.fHoverHref.len > 0:
    r.fHoverHref = ""
    r.invalidate()
  procCall doMouseLeave(ScrollingControl(r))

method doMouseDown*(r: RichView, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and r.isEnabled:
    r.ensureLayout()
    let p = r.linkPosAt(x, y)
    r.fPressedHref = r.linkHref(p)
    if p.blk >= 0: r.fLink = p
  procCall doMouseDown(ScrollingControl(r), button, shift, x, y)

method doMouseUp*(r: RichView, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft and r.isEnabled:
    let href = r.linkAt(x, y)
    let pressed = r.fPressedHref
    r.fPressedHref = ""
    if href.len > 0 and href == pressed:
      let h = r.onLinkClick
      if h != nil: h(r, href)
  else:
    r.fPressedHref = ""
  procCall doMouseUp(ScrollingControl(r), button, shift, x, y)

method captureLost*(r: RichView) =
  r.fPressedHref = ""
  procCall captureLost(ScrollingControl(r))

# --------------------------------------------------------------------- paint

proc paintBlock(r: RichView, c: Canvas, i: int, w, visTop, visBot: float32,
                t: Theme, textCol: Color) =
  ## Paints block `i`; the canvas is translated to its top.
  template lb: untyped = r.fBlocks[i]
  for b in lb.boxes:
    case b.kind
    of lbCodeBg:
      let box = rectF(b.rect.x, b.rect.y, w, b.rect.h)
      c.fillRoundRect(box, CodeBlockRadius, t.surfaceAlt)
      c.strokeRoundRect(box, CodeBlockRadius, t.border, t.borderWidth)
    of lbBullet:
      c.fillEllipse(b.rect, t.textMuted)

  for sp in lb.spans:
    if sp.rect.bottom < visTop or sp.rect.y > visBot: continue
    if sp.isCodeChip:
      c.fillRoundRect(sp.rect, CodeChipRadius, t.surfaceAlt)
      c.strokeRoundRect(sp.rect, CodeChipRadius, t.border, 1'f32)
      c.drawText(sp.text, sp.font, sp.rect.x + CodeChipPadX,
                 sp.rect.y + CodeChipPadY, r.ink(t, t.surfaceAlt, r.isEnabled))
    elif rsLink in sp.styles:
      let linkCol =
        if not r.isEnabled: t.textDisabled
        elif sp.href == r.fHoverHref and sp.href.len > 0: mix(t.accent, t.accentText, 0.18)
        else: t.accent
      c.drawText(sp.text, sp.font, sp.rect.x, sp.rect.y, linkCol)
    else:
      c.drawText(sp.text, sp.font, sp.rect.x, sp.rect.y, textCol)

proc paintLinkFocus(r: RichView, c: Canvas, p: LinkPos, t: Theme) =
  let link = r.fBlocks[p.blk].links[p.link]
  var line = r.fBlocks[p.blk].spans[link.a].rect
  for i in link.a + 1 .. link.b:
    let rect = r.fBlocks[p.blk].spans[i].rect
    if rect.y != line.y:
      drawFocusRing(c, line, t, 2)
      line = rect
    else:
      line.w = rect.right - line.x
  drawFocusRing(c, line, t, 2)

method paint*(r: RichView, c: Canvas) =
  r.ensureLayout()
  let t = r.theme
  let bg = if r.ownColor: r.color else: t.surface
  c.fillRect(r.clientRect, bg)
  let vp = r.viewport
  let textCol = r.ink(t, bg, r.isEnabled)
  let focused = if r.focusVisible: r.currentLink else: (-1, 0)
  let first = r.blockAtY(r.scrollPosY)

  c.pushClip(vp)
  if first >= 0:
    # A focus ring reaches a little past its block, so start one earlier.
    for i in max(first - 1, 0) ..< r.fLaid:
      # float64 until here: a long log is taller than float32 can place exactly
      let y = float32(r.yOf(i) - r.scrollPosY)
      if y > vp.h + 4: break
      c.pushTranslate(vp.x, vp.y + y)
      r.paintBlock(c, i, vp.w, -y, vp.h - y, t, textCol)
      if focused.blk == i: r.paintLinkFocus(c, focused, t)
      c.popTranslate()
  c.popClip()
  procCall paint(Control(r), c)

# -------------------------------------------------------------- construction

proc initRichView*(r: RichView, owner: Component = nil) =
  r.initScrollingControl(owner, scrollsChildren = false)
  r.tabStop = true
  r.hScrollMode = sbmNever
  r.vScrollMode = sbmAuto
  Container(r).padding = spacing(12)
  r.fAtEnd = true                          # nothing to scroll yet
  r.setBounds(0, 0, 320, 240)

proc newRichView*(parent: Container = nil, left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): RichView {.discardable.} =
  new result
  result.initRichView(parent)
  result.placeControl(parent, left, top, width, height)
