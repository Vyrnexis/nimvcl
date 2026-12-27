## `RichView`: read-only rich document viewer with vertical scrolling.
##
## Displays a `RichDocument` composed of headings, paragraphs, bulleted list
## items, and fenced code blocks. Inline runs support bold, italic, underline,
## strikeout, colours, inline code chips, and clickable links (`onLinkClick`).
##
## Keyboard: Up, Down, PageUp, PageDown, Home and End scroll; Up and Down stop at
## links on the way. Left and Right go to the previous or next link, and Enter or
## Space opens it.
##
## For a log or a chat, add blocks with `appendBlock`: only the new block is laid
## out and the text on screen stays where it is. `followEnd` keeps the end in
## view while the user is there, and `maxBlocks` drops the oldest blocks.

import std/[deques, options, strutils]
import ../graphics/[context, image, emoji]
import ./[common, scrolling, textutil, textview, richdoc, markdown]
export richdoc, textview

type
  LinkClickEvent* = proc (sender: Control, href: string)

  LaidBoxKind = enum lbCodeBg, lbBullet

  LaidBox = object
    kind: LaidBoxKind
    rect: RectF

  LaidSpan = object
    ## A piece of one run on one line.
    text: string
    image: Image             # drawn instead of the text: a picture or an emoji
    rect: RectF
    font: FontSpec
    run: int                 # index in the block's runs, -1 in a code block
    first: int               # where it starts in the block's plain text

  LaidLine = object
    top, bottom: float32
    spans: Slice[int]
    first: int               # its place in the block's text; for a line without spans

  LaidBlock = object
    ## A block and its layout. Spans and boxes are relative to `top`, so blocks
    ## can be added and dropped without touching the others.
    src: RichBlock
    top, height: float64     # `top` counts from an arbitrary origin, see `yOf`
    spans: seq[LaidSpan]
    lines: seq[LaidLine]
    links: seq[Slice[int]]   # span indices of each link run, with wrapped lines
    boxes: seq[LaidBox]
    right: float32           # right edge of the widest line
    wrapped: bool            # depends on the width

  LinkPos = tuple[blk, link: int]

  LayoutKey = tuple          ## what a layout was made for
    width: float32
    font, mono: FontSpec
    scale: float32           # 0: not measurable yet (no window)

  RichView* = ref object of TextView
    fBlocks: Deque[LaidBlock]
    fLaid: int               # the blocks before this one have a layout
    fRestack: int            # `top` is wrong from this block on
    fMarker: int             # the marker line is above this block, 0: none
    fMarkerText: string
    fMarkdown: seq[string]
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
    onLinkHover*: LinkClickEvent
      ## The mouse moved onto a link, or off it (`href` is then "").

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
  MarkerPad = 4'f32
  EmojiSize = 1.25'f32       # height of an emoji, in font sizes

# ---------------------------------------------------------------- properties

proc ensureLayout*(r: RichView)
proc setHover(r: RichView, href: string)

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
  r.fRestack = max(r.fRestack - n, 0)
  r.fMarker = max(r.fMarker - n, 0)
  r.fLink = if r.fLink.blk < n: (0, 0) else: (r.fLink.blk - n, r.fLink.link)
  r.dropLines(n)                           # last: it may call `onSelectionChange`

proc trimBlocks(r: RichView) =
  if r.fMaxBlocks > 0: r.dropOldest(r.fBlocks.len - r.fMaxBlocks)

proc `document=`*(r: RichView, doc: RichDocument) =
  ## Replaces everything and shows the top, or the end when `followEnd` is set
  ## and the end was in view.
  let first = if r.fMaxBlocks > 0: max(doc.blocks.len - r.fMaxBlocks, 0) else: 0
  r.forgetSelection()
  r.fBlocks.clear()
  for i in first ..< doc.blocks.len: r.fBlocks.addLast LaidBlock(src: doc.blocks[i])
  r.fLaid = 0
  r.fRestack = 0
  r.fMarker = 0
  r.fMarkdown = @[]
  r.fTrimmed = 0
  r.fLink = (0, 0)
  r.fPressedHref = ""
  if not (r.fFollowEnd and r.fAtEnd): r.scrollTo(0, 0)
  if r.fBlocks.len == 0: r.fAtEnd = true   # what comes next is followed again
  r.invalidate()
  r.setHover("")
  r.updateFindStatus()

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

func markdown*(r: RichView): seq[string] = r.fMarkdown
proc `markdown=`*(r: RichView, v: seq[string]) =
  ## The document as lines of Markdown (see `parseMarkdown`). Empty after
  ## `document` was set.
  r.document = parseMarkdown(v.join("\n"))
  r.fMarkdown = v
proc `markdown=`*(r: RichView, v: string) = r.markdown = v.splitLines()

proc moveMarker(r: RichView, to: int) =
  if to == r.fMarker: return
  for i in [r.fMarker, to]:
    if i > 0: r.fRestack = min(r.fRestack, i)
  r.fMarker = to
  r.invalidate()

proc setMarker*(r: RichView) =
  ## Puts the marker line, such as "new messages", below the last block. It
  ## shows once another block follows, and there is only one.
  r.moveMarker(r.fBlocks.len)

proc clearMarker*(r: RichView) = r.moveMarker(0)

func hasMarker*(r: RichView): bool = r.fMarker > 0 and r.fMarker < r.fBlocks.len
  ## True when the marker line shows somewhere in the text.

func markerText*(r: RichView): string = r.fMarkerText
proc `markerText=`*(r: RichView, v: string) =
  ## A label in the middle of the marker line.
  r.fMarkerText = v
  if r.fMarker > 0: r.fRestack = min(r.fRestack, r.fMarker)
  r.invalidate()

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

proc splitWords(text: string): seq[string] =
  ## Splits `text` into words, emoji, whitespace runs, and explicit `\n` breaks.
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
      var start = i
      while i < text.len and text[i] notin {' ', '\t', '\n'}:
        if text[i] >= '\x80' or (i + 1 < text.len and text[i + 1] >= '\x80'):
          let stop = nextCluster(text, i)
          if isEmoji(text[i ..< stop]):      # a word of its own
            if i > start: result.add text[start ..< i]
            result.add text[i ..< stop]
            start = stop
          i = stop
        else: inc i
      if i > start: result.add text[start ..< i]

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
  if rsLink in styles or rsUnderline in styles: result.style.incl fsUnderline
  if rsStrikeOut in styles: result.style.incl fsStrikeOut

proc addLine(lb: var LaidBlock, spans: Slice[int], first: int, y, h: float32) =
  lb.lines.add LaidLine(top: y, bottom: y + h, spans: spans, first: first)

proc layoutRuns(r: RichView, lb: var LaidBlock, baseFont: FontSpec,
                startX, maxW: float32, y: var float32, t: Theme) =
  let defaultLineH = r.textHeight(baseFont)
  let hang = min(max(lb.src.hangIndent, 0'f32), maxW / 2)
  if hang < lb.src.hangIndent: lb.wrapped = true   # it depends on the width
  let rightX = startX + maxW
  let scale = if r.canMeasure: r.renderCtx.scale else: 1'f32
  var lineX = startX                       # where the current line starts
  var x = startX
  var lineH = defaultLineH
  var lineStart = 0
  var pos = 0                              # in the block's plain text
  var lineFirst = 0

  template finishLine() =
    # Vertically align spans on the line to bottom-ish / center of lineH
    for idx in lineStart ..< lb.spans.len:
      let sh = lb.spans[idx].rect.h
      if sh < lineH:
        lb.spans[idx].rect.y += floor((lineH - sh) / 2)
    lb.addLine(lineStart .. lb.spans.high, lineFirst, y, lineH)
    lineFirst = pos
    y += lineH + LineGap
    lineX = startX + hang
    x = lineX
    lineH = defaultLineH
    lineStart = lb.spans.len

  for i, run in lb.src.runs:
    let f = r.spanFont(baseFont, run.styles, t)
    let isChip = rsCode in run.styles
    let first = lb.spans.len
    let th = r.textHeight(f)

    template place(shown: string, img: Image, at: int, itemW, itemH: float32) =
      lb.spans.add LaidSpan(text: shown, image: img, rect: rectF(x, y, itemW, itemH), font: f,
                            run: i, first: at)
      x += itemW
      lb.right = max(lb.right, x)
      if itemH > lineH: lineH = itemH

    if run.image != nil:
      var w = float32(run.image.width)
      var h = float32(run.image.height)
      if run.imageHeight > 0 and h > 0:
        w *= run.imageHeight / h
        h = run.imageHeight
      if x > lineX and x + w > rightX:
        lb.wrapped = true
        finishLine()
      if w > rightX - x and w > 0:
        lb.wrapped = true                  # its size depends on the width
        h *= (rightX - x) / w
        w = rightX - x
      place(run.text, run.image, pos, w, h)
      pos += run.text.len
    for tok in (if run.image == nil: splitWords(run.text) else: @[]):
      let at = pos
      pos += tok.len
      if tok == "\n":
        finishLine()
        continue
      let isSpace = tok[0] in {' ', '\t'}
      let hasTab = isSpace and '\t' in tok
      if hasTab and x < startX + hang:
        x = startX + hang                  # to the column
        lineX = x
        continue
      if isSpace and x == lineX:
        continue
      let shown = if hasTab: tok.replace('\t', ' ') else: tok
      var img: Image = nil
      var itemW, itemH: float32
      if not isChip and tok.len > 2 and isEmoji(tok):
        img = emojiImage(tok, int(round(f.size * EmojiSize * scale)))
      if img != nil:
        itemW = float32(img.width) / scale
        itemH = float32(img.height) / scale
      else:
        let tw = r.textWidth(shown, f)
        itemW = if isChip: tw + 2 * CodeChipPadX else: tw
        itemH = if isChip: th + 2 * CodeChipPadY else: th
      if x > lineX and x + itemW > rightX:
        lb.wrapped = true
        finishLine()
        if isSpace: continue
      place(shown, img, at, itemW, itemH)

    if rsLink in run.styles and run.href.len > 0 and lb.spans.len > first:
      lb.links.add(first .. lb.spans.high)

  if lb.spans.len > lineStart or lb.lines.len == 0:
    finishLine()

proc layoutBlock(r: RichView, lb: var LaidBlock, w: float32, t: Theme) =
  ## Lays out one block for the width `w`.
  lb.spans.setLen 0
  lb.lines.setLen 0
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
    var at = 0                             # in the code
    template addSpan(chunk: string, w: float32) =
      lb.spans.add LaidSpan(text: chunk, rect: rectF(CodeBlockPad, y, w, lineH),
                            font: mf, run: -1, first: at)
      lb.addLine(lb.spans.high .. lb.spans.high, at, y, lineH)
      y += lineH + LineGap
    for ln in lb.src.code.split('\n'):
      let lw = r.textWidth(ln, mf)
      if lw <= innerW:                     # also an empty line
        addSpan(ln, lw)
        lb.right = max(lb.right, CodeBlockPad + lw + CodeBlockPad)
        at += ln.len
      else:
        lb.wrapped = true
        let approxChars = max(int(floor(innerW / max(lw / float32(ln.len), 1'f32))), 1)
        var pos = 0
        while pos < ln.len:
          var endPos = snapIndex(ln, min(pos + approxChars, ln.len))
          if endPos <= pos: endPos = nextBoundary(ln, pos)
          let chunk = ln[pos ..< endPos]
          addSpan(chunk, r.textWidth(chunk, mf))
          at += chunk.len
          pos = endPos
      inc at                               # the line break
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

proc markerHeight(r: RichView): float32 =
  2 * MarkerPad + (if r.fMarkerText.len > 0: r.textHeight(r.font) else: 1'f32)

proc layoutFrom(r: RichView, first: int, w: float32, all, keepUnwrapped: bool) =
  ## Places the blocks from `first` on. Lays out the new ones, or `all`; with
  ## `keepUnwrapped` only the width changed, so a block whose lines still fit
  ## stays as it is.
  let t = r.theme
  let w = max(w, 40'f32)
  let markerH = r.markerHeight
  for i in first ..< r.fBlocks.len:
    if i >= r.fLaid or (all and not (keepUnwrapped and not r.fBlocks[i].wrapped and
                                     r.fBlocks[i].right <= w and
                                     r.fBlocks[i].src.hangIndent * 2 <= w - BulletIndent)):
      r.layoutBlock(r.fBlocks[i], w, t)
    var top = 0.0
    if i > 0:
      top = r.fBlocks[i - 1].top + r.fBlocks[i - 1].height
      if r.fBlocks[i].src.kind == rbHeading: top += HeadingGap
      if i == r.fMarker: top += markerH
    r.fBlocks[i].top = top
  r.fLaid = r.fBlocks.len
  r.fRestack = r.fLaid

proc fullHeight(r: RichView): float64 =
  if r.fLaid == 0: 0.0 else: r.yOf(r.fLaid - 1) + r.fBlocks[r.fLaid - 1].height

proc place(r: RichView, h, y: float64) =
  ## New content height and position. Scrolling up comes first, so the old
  ## position is not clamped to the new height on the way.
  let was = r.fPlacing
  r.fPlacing = true
  defer: r.fPlacing = was                  # an `onScroll` handler may raise
  if y < r.scrollPosY: r.scrollTo(0, y)
  r.setContentSize(0, h)
  r.scrollTo(0, y)

proc layoutKey(r: RichView): LayoutKey =
  (r.viewport.w, r.font, r.theme.monoFont,
   (if r.canMeasure: r.renderCtx.scale else: 0'f32))

proc ensureLayout*(r: RichView) =
  ## Lays out what needs it: new blocks, or all when the viewport width, the
  ## font, the theme's code font or the display scale changed. The first visible
  ## block then keeps its place.
  if r.fPlacing: return                    # called from an `onScroll` handler
  let follow = r.fFollowEnd and r.fAtEnd
  # Showing or hiding the scroll bar changes the width, so more than once.
  for pass in 1 .. 3:
    let now = r.layoutKey
    let was = r.fLayoutKey
    let first = if now == was: min(r.fLaid, r.fRestack) else: 0
    if now == was and first == r.fBlocks.len and r.fTrimmed == 0 and
        r.contentH == r.fullHeight: break
    var y = max(r.scrollPosY - r.fTrimmed, 0.0)
    r.fTrimmed = 0
    let anchor = if y > 0: r.blockAtY(y) else: -1
    # A share of the height, as the block may get more or fewer lines.
    let into = if anchor < 0: 0.0
               else: (y - r.yOf(anchor)) / max(r.fBlocks[anchor].height, 1)
    r.layoutFrom(first, now.width, now != was, now.font == was.font and
                 now.mono == was.mono and now.scale == was.scale)
    if anchor >= first:                    # else nothing above it changed
      y = round(r.yOf(anchor) + into * r.fBlocks[anchor].height)
    r.fLayoutKey = now
    r.place(r.fullHeight, y)
    if pass > 1 and r.viewport.w > now.width:
      # A wide image: the text only fits without the bar at the width with the
      # bar. That layout stays, or the bar would come and go in every paint.
      r.fLayoutKey.width = r.viewport.w
      break
  if follow and r.scrollPosY < r.maxScrollY: r.place(r.contentH, r.maxScrollY)
  if r.maxScrollY <= 0: r.fAtEnd = true

method contentScrolled*(r: RichView) =
  if not r.fPlacing: r.fAtEnd = r.scrollPosY >= r.maxScrollY - 1
  procCall contentScrolled(TextView(r))

# ------------------------------------------------------------------- links

func linkHref(r: RichView, p: LinkPos): string =
  if p.blk < 0: ""
  else: r.fBlocks[p.blk].src.runs[r.fBlocks[p.blk].spans[r.fBlocks[p.blk].links[p.link].a].run].href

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

proc linkBounds(r: RichView, p: LinkPos): Slice[float64] =
  ## Top and bottom of a link in the content.
  let link = r.fBlocks[p.blk].links[p.link]
  let y = r.yOf(p.blk)
  result = y + float64(r.fBlocks[p.blk].spans[link.a].rect.y) ..
           y + float64(r.fBlocks[p.blk].spans[link.b].rect.bottom)

proc inView(r: RichView, p: LinkPos): bool =
  let b = r.linkBounds(p)
  b.b > r.scrollPosY and b.a < r.scrollPosY + float64(r.viewport.h)

proc isLink(r: RichView, p: LinkPos): bool =
  p.blk >= 0 and p.blk < r.fLaid and p.link < r.fBlocks[p.blk].links.len

proc viewLink(r: RichView, step: int): LinkPos =
  ## The first (`step` 1) or last (-1) link in view; `blk` is -1 without one.
  result = (-1, 0)
  let first = r.blockAtY(r.scrollPosY)
  if first < 0: return
  for b in first .. r.blockAtY(r.scrollPosY + float64(r.viewport.h)):
    for i in 0 ..< r.fBlocks[b].links.len:
      if r.inView((b, i)):
        result = (b, i)
        if step > 0: return

proc currentLink(r: RichView): LinkPos =
  ## The link Enter opens and the focus ring marks: `fLink` while it is in view,
  ## else the first one that is. `blk` is -1 without one.
  if r.isLink(r.fLink) and r.inView(r.fLink): r.fLink else: r.viewLink(1)

proc selectedLinkBounds*(r: RichView): Option[Slice[float64]] =
  ## Top and bottom of the link Enter would open, in content coordinates.
  ## Includes all wrapped lines. Returns none when no link is in the viewport.
  ## Subtract scrollPosY to get offsets from the top of the viewport.
  r.ensureLayout()
  let p = r.currentLink()
  if p.blk < 0: return none(Slice[float64])
  result = some(r.linkBounds(p))

proc revealLink(r: RichView, p: LinkPos) =
  let b = r.linkBounds(p)
  r.scrollIntoView(0, b.a, 1, b.b - b.a)
  r.invalidate()

proc stepLink(r: RichView, step: int, reach: float64): bool =
  ## Moves to the next link; false when there is none in that direction within
  ## `reach` px of the view.
  var p: LinkPos
  if r.isLink(r.fLink) and r.inView(r.fLink):
    p = r.nextLink(r.fLink, step)
    if p == r.fLink: return false
  else:
    p = r.viewLink(step)
    if p.blk < 0:                          # the nearest one outside the view
      let y = r.scrollPosY
      let b = r.blockAtY(y)
      if b < 0: return false
      p = (b, (if step > 0: -1 else: r.fBlocks[b].links.len))
      while true:
        let next = r.nextLink(p, step)
        if next == p: return false
        p = next
        if (r.linkBounds(p).a > y) == (step > 0): break
  let b = r.linkBounds(p)
  if b.a - (r.scrollPosY + float64(r.viewport.h)) > reach or r.scrollPosY - b.b > reach:
    return false
  r.fLink = p
  r.revealLink(p)
  result = true

# ------------------------------------------------------------------ hit test

proc linkPosAt(r: RichView, x, y: float32): LinkPos =
  result = (-1, 0)
  r.ensureLayout()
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

# ---------------------------------------------------------------- selection

proc pad(lb: LaidBlock, sp: LaidSpan): float32 =
  ## From the left edge of a span to its text.
  if sp.run >= 0 and rsCode in lb.src.runs[sp.run].styles: CodeChipPadX else: 0

proc xOfCol(r: RichView, lb: LaidBlock, ln: LaidLine, col: int): float32 =
  ## Where byte `col` of the block's text is on a line that holds it.
  result = 0
  for i in ln.spans:
    template sp: untyped = lb.spans[i]
    # A tab has no span; its left edge is the end of the text before it.
    if col < sp.first and i > ln.spans.a: return
    if col <= sp.first: return sp.rect.x
    if col < sp.first + sp.text.len and sp.image == nil:
      return sp.rect.x + lb.pad(sp) + r.textWidth(sp.text[0 ..< col - sp.first], sp.font)
    result = sp.rect.right

func startOf(lb: LaidBlock, ln: LaidLine): int =
  if ln.spans.len > 0: lb.spans[ln.spans.a].first else: ln.first

func lineOfCol(lb: LaidBlock, col: int): int =
  result = lb.lines.high
  while result > 0 and lb.startOf(lb.lines[result]) > col: dec result

method lineTotal*(r: RichView): int = r.fBlocks.len
method lineText*(r: RichView, line: int): string = r.fBlocks[line].src.plainText

method textPosAt*(r: RichView, x, y: float32): TextPos =
  r.ensureLayout()
  let vp = r.viewport
  let cy = float64(y - vp.y) + r.scrollPosY
  let b = r.blockAtY(cy)
  if b < 0: return (0, 0)
  template lb: untyped = r.fBlocks[b]
  let py = float32(cy - r.yOf(b))
  let px = x - vp.x
  if b == 0 and py < 0: return (0, 0)
  var k = lb.lines.high
  while k > 0 and lb.lines[k].top > py: dec k
  let ln = lb.lines[k]
  result = (b, lb.startOf(ln))
  for i in ln.spans:
    template sp: untyped = lb.spans[i]
    if px < sp.rect.x: return
    if px < sp.rect.right:
      if sp.image != nil:                   # selected as a whole
        result.col = sp.first + (if px < sp.rect.x + sp.rect.w / 2: 0 else: sp.text.len)
        return
      result.col = sp.first + r.indexAtX(sp.text, sp.font, px - sp.rect.x - lb.pad(sp))
      return
    result.col = sp.first + sp.text.len

method rectOfPos*(r: RichView, p: TextPos): RectF =
  r.ensureLayout()
  if p.line >= r.fLaid: return RectF()
  template lb: untyped = r.fBlocks[p.line]
  let ln = lb.lines[lb.lineOfCol(p.col)]
  let vp = r.viewport
  rectF(vp.x + r.xOfCol(lb, ln, p.col),
        vp.y + float32(r.yOf(p.line) - r.scrollPosY) + ln.top, 1, ln.bottom - ln.top)

# -------------------------------------------------------------------- events

method canFocus*(r: RichView): bool =
  r.isVisible and r.isEnabled and r.fBlocks.len > 0

method doExit*(r: RichView) =
  r.fLink = (0, 0)
  procCall doExit(TextView(r))

method doKeyDown*(r: RichView, key: var Key, shift: ShiftState) =
  procCall doKeyDown(TextView(r), key, shift)
  if not r.focused or not r.isEnabled or shift * {ssCtrl, ssAlt, ssShift} != {}: return
  r.ensureLayout()
  let line = float64(r.scrollLineSize.h)
  let page = max(float64(r.viewport.h) - line, line)
  let pressed = key
  case key
  of keyLeft, keyRight, keyUp, keyDown:
    # Left and Right go to the next link anywhere. Up and Down only to a near
    # one, so they do not skip text, and scroll otherwise.
    let step = if key in [keyLeft, keyUp]: -1 else: 1
    let sideways = key in [keyLeft, keyRight]
    if not r.stepLink(step, if sideways: Inf else: line):
      if sideways: return
      r.scrollBy(0, float64(step) * line)
  of keyEnter, keySpace:
    let p = r.currentLink
    if p.blk < 0: return
    r.fLink = p
  of keyPageUp: r.scrollBy(0, -page)
  of keyPageDown: r.scrollBy(0, page)
  of keyHome: r.scrollTo(0, 0)
  of keyEnd: r.scrollTo(0, r.maxScrollY)
  else: return
  key = Key(0)
  if pressed in [keyEnter, keySpace] and r.onLinkClick != nil:
    r.onLinkClick(r, r.linkHref(r.fLink))

method scrollLineSize*(r: RichView): SizeF =
  let lh = r.textHeight(r.font) + LineGap
  sizeF(lh, lh)

method beforeLayout*(r: RichView) =
  procCall beforeLayout(TextView(r))
  r.ensureLayout()

proc setHover(r: RichView, href: string) =
  r.cursor = if href.len > 0: crHand else: crDefault
  if href == r.fHoverHref: return
  r.fHoverHref = href
  r.invalidate()
  if r.onLinkHover != nil: r.onLinkHover(r, href)

method doMouseMove*(r: RichView, shift: ShiftState, x, y: float32) =
  r.ensureLayout()
  r.setHover(r.linkAt(x, y))
  procCall doMouseMove(TextView(r), shift, x, y)

method doMouseLeave*(r: RichView) =
  r.setHover("")
  procCall doMouseLeave(TextView(r))

method doMouseDown*(r: RichView, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  r.fPressedHref = ""
  if button == mbLeft and r.isEnabled:
    r.ensureLayout()
    let p = r.linkPosAt(x, y)
    r.fPressedHref = r.linkHref(p)
    if p.blk >= 0: r.fLink = p
  procCall doMouseDown(TextView(r), button, shift, x, y)

method doMouseUp*(r: RichView, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft and r.isEnabled and not r.hasSelection:
    let href = r.linkAt(x, y)
    let pressed = r.fPressedHref
    r.fPressedHref = ""
    if href.len > 0 and href == pressed:
      let h = r.onLinkClick
      if h != nil: h(r, href)
  else:
    r.fPressedHref = ""
  procCall doMouseUp(TextView(r), button, shift, x, y)

method captureLost*(r: RichView) =
  r.fPressedHref = ""
  procCall captureLost(TextView(r))

# --------------------------------------------------------------------- paint

proc paintSpan(r: RichView, c: Canvas, lb: LaidBlock, sp: LaidSpan, t: Theme,
               textCol: Color, flat = false) =
  ## `flat`: only the text, in `textCol`.
  if sp.image != nil:
    c.drawImage(sp.image, sp.rect)
    if flat: c.fillRect(sp.rect, t.selection.withAlpha(110))
    return
  var col = textCol
  let x = sp.rect.x + lb.pad(sp)
  var y = sp.rect.y
  if sp.run >= 0:                          # not in a code block
    template run: untyped = lb.src.runs[sp.run]
    let chip = rsCode in run.styles
    if chip: y += CodeChipPadY
    if not flat:
      if chip:
        let back = if run.background.a > 0: run.background else: t.surfaceAlt
        c.fillRoundRect(sp.rect, CodeChipRadius, back)
        c.strokeRoundRect(sp.rect, CodeChipRadius, t.border, 1'f32)
        col = r.ink(t, back, r.isEnabled)
      elif run.background.a > 0:
        c.fillRect(sp.rect, run.background)
      if r.isEnabled:
        if run.color.a > 0: col = run.color
        elif rsLink in run.styles:
          col = if run.href.len > 0 and run.href == r.fHoverHref:
                  mix(t.accent, t.accentText, 0.18)
                else: t.accent
      elif rsLink in run.styles: col = t.textDisabled
  c.drawText(sp.text, sp.font, x, y, col)

proc paintRange(r: RichView, c: Canvas, lb: LaidBlock, cols: Slice[int],
                visTop, visBot: float32, t: Theme, back, textCol: Color) =
  ## Paints a part of the block's text again, on `back`.
  for k, ln in lb.lines:
    if ln.bottom + LineGap < visTop or ln.top > visBot: continue
    let first = lb.startOf(ln)
    var stop = first
    if ln.spans.len > 0: stop = lb.spans[ln.spans.b].first + lb.spans[ln.spans.b].text.len
    # The text between two lines, a space or a break, counts as selected too.
    if cols.a > stop or cols.b < first: continue
    let x1 = r.xOfCol(lb, ln, max(cols.a, first))
    var x2 = r.xOfCol(lb, ln, min(cols.b, stop - 1) + 1)
    if cols.b >= stop: x2 += 5             # shows that the break is included
    if x2 <= x1: continue
    let box = rectF(x1, ln.top, x2 - x1, ln.bottom - ln.top +
                    (if k < lb.lines.high: LineGap else: 0))
    c.pushClip(box)
    c.fillRect(box, back)
    for i in ln.spans:
      if lb.spans[i].rect.right > x1 and lb.spans[i].rect.x < x2:
        r.paintSpan(c, lb, lb.spans[i], t, textCol, flat = true)
    c.popClip()

proc markMatch(r: RichView, c: Canvas, lb: LaidBlock, cols: Slice[int]) =
  for ln in lb.lines:
    if ln.spans.len == 0: continue
    let first = lb.startOf(ln)
    let stop = lb.spans[ln.spans.b].first + lb.spans[ln.spans.b].text.len
    if cols.a >= stop or cols.b < first: continue
    let x1 = r.xOfCol(lb, ln, max(cols.a, first))
    let x2 = r.xOfCol(lb, ln, min(cols.b + 1, stop))
    if x2 > x1: c.paintMatch(rectF(x1, ln.top, x2 - x1, ln.bottom - ln.top))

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
    r.paintSpan(c, lb, sp, t, textCol)
  if r.hasMatches:
    for m in r.matchesOf(i): r.markMatch(c, lb, m)
  if r.hasSelection:
    let cols = r.selectedCols(i)
    if cols.b >= cols.a:
      r.paintRange(c, lb, cols, visTop, visBot, t,
                   (if r.focused: t.selection else: t.selectionInactive),
                   (if r.focused: t.selectionText else: textCol))

proc paintMarker(r: RichView, c: Canvas, w: float32, t: Theme) =
  ## Above the block at the canvas origin.
  let mid = -r.markerHeight / 2
  let col = if r.isEnabled: t.danger else: t.textDisabled
  if r.fMarkerText.len == 0:
    c.fillRect(rectF(0, mid, w, 1), col)      # snaps to a pixel, a line does not
    return
  let tw = r.textWidth(r.fMarkerText, r.font)
  let x = max((w - tw) / 2, 0)
  if x > 8:
    c.fillRect(rectF(0, mid, x - 8, 1), col)
    c.fillRect(rectF(x + tw + 8, mid, w - (x + tw + 8), 1), col)
  c.drawText(r.fMarkerText, r.font, x, mid - r.textHeight(r.font) / 2, col)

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
    # A focus ring reaches a little past its block, and the marker is above one.
    let markerH = r.markerHeight
    for i in max(first - 1, 0) ..< r.fLaid:
      # float64 until here: a long log is taller than float32 can place exactly
      let y = float32(r.yOf(i) - r.scrollPosY)
      if y > vp.h + max(markerH, 4'f32) + HeadingGap: break
      c.pushTranslate(vp.x, vp.y + y)
      r.paintBlock(c, i, vp.w, -y, vp.h - y, t, textCol)
      if i == r.fMarker and i > 0:
        r.paintMarker(c, vp.w, t)
      if focused.blk == i: r.paintLinkFocus(c, focused, t)
      c.popTranslate()
  c.popClip()
  procCall paint(Control(r), c)

# -------------------------------------------------------------- construction

proc initRichView*(r: RichView, owner: Component = nil) =
  r.initTextView(owner)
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
