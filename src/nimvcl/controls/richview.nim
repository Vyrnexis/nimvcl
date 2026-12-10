## `RichView`: read-only rich document viewer with vertical scrolling.
##
## Displays a `RichDocument` composed of headings, paragraphs, bulleted list
## items, and fenced code blocks. Inline runs support bold, italic, inline code
## chips, and clickable underlined links (`onLinkClick`).

import std/strutils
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

  RichView* = ref object of ScrollingControl
    fDoc: RichDocument
    fSpans: seq[LaidSpan]
    fBoxes: seq[LaidBox]
    fLayoutDirty: bool
    fLastLayoutW: float32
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

# ---------------------------------------------------------------- properties

func document*(r: RichView): RichDocument = r.fDoc
proc `document=`*(r: RichView, doc: RichDocument) =
  r.fDoc = doc
  r.fLayoutDirty = true
  r.fHoverHref = ""
  r.fPressedHref = ""
  r.scrollTo(0, 0)
  r.invalidate()

func scrollY*(r: RichView): float32 = float32(r.scrollPosY)
proc `scrollY=`*(r: RichView, v: float32) = r.scrollTo(0, float64(v))

proc `padding=`*(r: RichView, v: float32) =
  ## Convenience setter for uniform padding in logical px.
  Container(r).padding = spacing(v)
  r.fLayoutDirty = true

# ------------------------------------------------------------------- layout

proc tokenize(text: string): seq[string] =
  ## Splits `text` into words, whitespace runs, and explicit `\n` breaks.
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

proc layoutRuns(r: RichView, runs: seq[RichRun], baseFont: FontSpec,
                startX, maxW: float32, y: var float32, t: Theme) =
  let defaultLineH = r.textHeight(baseFont)
  var x = startX
  var lineH = defaultLineH
  var lineStart = r.fSpans.len

  template finishLine() =
    # Vertically align spans on the line to bottom-ish / center of lineH
    for idx in lineStart ..< r.fSpans.len:
      let sh = r.fSpans[idx].rect.h
      if sh < lineH:
        r.fSpans[idx].rect.y += floor((lineH - sh) / 2)
    y += lineH + LineGap
    x = startX
    lineH = defaultLineH
    lineStart = r.fSpans.len

  for run in runs:
    let f = r.spanFont(baseFont, run.styles, t)
    let isChip = rsCode in run.styles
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
        finishLine()
        if isSpace: continue
      r.fSpans.add LaidSpan(
        text: tok,
        rect: rectF(x, y, itemW, itemH),
        font: f,
        styles: run.styles,
        href: run.href,
        isCodeChip: isChip
      )
      x += itemW
      if itemH > lineH: lineH = itemH

  if r.fSpans.len > lineStart or runs.len == 0:
    finishLine()

proc rebuildLayout(r: RichView, availW: float32) =
  r.fSpans.setLen 0
  r.fBoxes.setLen 0
  let t = r.theme
  let baseFont = r.font
  let w = max(availW, 40'f32)
  var y = 0'f32

  for i, blk in r.fDoc.blocks:
    case blk.kind
    of rbHeading:
      if i > 0: y += 10'f32
      let hf = baseFont.withSize(headingSize(baseFont.size, blk.level)).bold
      r.layoutRuns(blk.runs, hf, 0, w, y, t)
      y += 4'f32
    of rbParagraph:
      r.layoutRuns(blk.runs, baseFont, 0, w, y, t)
      y += 6'f32
    of rbListItem:
      let firstLineY = y
      let lineH = r.textHeight(baseFont)
      r.fBoxes.add LaidBox(
        kind: lbBullet,
        rect: rectF(6'f32, firstLineY + floor((lineH - BulletSize) / 2),
                    BulletSize, BulletSize)
      )
      r.layoutRuns(blk.runs, baseFont, BulletIndent, max(w - BulletIndent, 20'f32), y, t)
      y += 2'f32
    of rbCodeBlock:
      var mf = t.monoFont
      mf.size = max(baseFont.size - 1'f32, 10'f32)
      let lineH = r.textHeight(mf)
      let boxTop = y
      y += CodeBlockPad
      let innerW = max(w - 2 * CodeBlockPad, 20'f32)
      let lines = blk.code.split('\n')
      for ln in lines:
        if ln.len == 0:
          y += lineH + LineGap
        else:
          # Soft-wrap very long code lines if they exceed innerW
          let lw = r.textWidth(ln, mf)
          if lw <= innerW:
            r.fSpans.add LaidSpan(
              text: ln,
              rect: rectF(CodeBlockPad, y, lw, lineH),
              font: mf,
              styles: {rsCode}
            )
            y += lineH + LineGap
          else:
            let approxChars = max(int(floor(innerW / max(lw / float32(ln.len), 1'f32))), 1)
            var pos = 0
            while pos < ln.len:
              var endPos = snapIndex(ln, min(pos + approxChars, ln.len))
              if endPos <= pos: endPos = nextBoundary(ln, pos)
              let chunk = ln[pos ..< endPos]
              r.fSpans.add LaidSpan(
                text: chunk,
                rect: rectF(CodeBlockPad, y, r.textWidth(chunk, mf), lineH),
                font: mf,
                styles: {rsCode}
              )
              y += lineH + LineGap
              pos = endPos
      y += CodeBlockPad - LineGap
      r.fBoxes.add LaidBox(
        kind: lbCodeBg,
        rect: rectF(0, boxTop, w, max(y - boxTop, lineH + 2 * CodeBlockPad))
      )
      y += 8'f32

  r.fLastLayoutW = availW
  r.fLayoutDirty = false
  r.setContentSize(0, float64(max(y, 0'f32)))

proc ensureLayout*(r: RichView) =
  ## Recomputes word-wrapped layout if document or viewport width changed.
  let vw = r.viewport.w
  if not r.fLayoutDirty and vw == r.fLastLayoutW: return
  r.rebuildLayout(vw)
  # If showing/hiding the scrollbar changed viewport width, re-wrap once.
  let vw2 = r.viewport.w
  if vw2 != r.fLastLayoutW:
    r.rebuildLayout(vw2)

# ------------------------------------------------------------------ hit test

func linkAt*(r: RichView, x, y: float32): string =
  ## Returns the `href` of the link at client coordinates `(x, y)`, or "".
  let vp = r.viewport
  if not vp.contains(pointF(x, y)): return ""
  let pt = pointF(x - vp.x, y - vp.y + float32(r.scrollPosY))
  for sp in r.fSpans:
    if rsLink in sp.styles and sp.href.len > 0 and sp.rect.contains(pt):
      return sp.href
  ""

# -------------------------------------------------------------------- events

method scrollLineSize*(r: RichView): SizeF =
  let lh = r.textHeight(r.font) + LineGap
  sizeF(lh, lh)

method beforeLayout*(r: RichView) =
  procCall beforeLayout(ScrollingControl(r))
  r.ensureLayout()

method doResize*(r: RichView) =
  r.fLayoutDirty = true
  procCall doResize(ScrollingControl(r))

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
    r.fPressedHref = r.linkAt(x, y)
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

method paint*(r: RichView, c: Canvas) =
  r.ensureLayout()
  let t = r.theme
  let bg = if r.ownColor: r.color else: t.surface
  c.fillRect(r.clientRect, bg)

  let vp = r.viewport
  let sy = float32(r.scrollPosY)
  let visTop = sy
  let visBot = sy + vp.h

  c.pushClip(vp)
  c.pushTranslate(vp.x, vp.y - sy)

  for b in r.fBoxes:
    if b.rect.bottom < visTop or b.rect.y > visBot: continue
    case b.kind
    of lbCodeBg:
      c.fillRoundRect(b.rect, CodeBlockRadius, t.surfaceAlt)
      c.strokeRoundRect(b.rect, CodeBlockRadius, t.border, t.borderWidth)
    of lbBullet:
      c.fillEllipse(b.rect, t.textMuted)

  let textCol = r.ink(t, bg, r.isEnabled)
  for sp in r.fSpans:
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

  c.popTranslate()
  c.popClip()
  procCall paint(Control(r), c)

# -------------------------------------------------------------- construction

proc initRichView*(r: RichView, owner: Component = nil) =
  r.initScrollingControl(owner, scrollsChildren = false)
  r.hScrollMode = sbmNever
  r.vScrollMode = sbmAuto
  Container(r).padding = spacing(12)
  r.fLayoutDirty = true
  r.setBounds(0, 0, 320, 240)

proc newRichView*(parent: Container = nil, left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): RichView {.discardable.} =
  new result
  result.initRichView(parent)
  result.placeControl(parent, left, top, width, height)
