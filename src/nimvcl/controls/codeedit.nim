## `CodeEdit`: a source code editor (Delphi's SynEdit) on top of
## `ScrollingControl`.
##
## The buffer is a `CodeModel` (lines, selection, undo, line endings), colours
## come from a `Highlighter`, regions from a `FoldMap`, search from a
## `Searcher`; this file adds the gutter, layout, drawing, mouse and keyboard
## handling, the caret, IME composition, the clipboard and the find bar.
##
## Positions are always `(line, col)`, both ZERO based; `col` is a BYTE index
## in the UTF-8 line. (The status bar of an editor shows `line + 1`.)
##
## Layout
## ------
## The default font is the theme's monospace font (bundled Noto Sans Mono).
## Because every ASCII character has the same advance, x positions are
## computed (`advance * visual column`, tabs jump to the next multiple of
## `tabWidth` cells); only non-ASCII runs are measured. Only the rows in view
## are laid out and painted, so the cost of a paint does not depend on the
## size of the file, and positions are float64, so millions of lines scroll to
## the exact pixel. Long lines scroll horizontally, or, with `wordWrap`, go on
## in further rows.
##
## Rows and lines: a row is what is drawn at one height. Without `wordWrap` every
## line that is not folded away is one row. With it a `WrapMap` counts the rows of
## each line. The code below asks `rowSpan(row)` or `posRow(pos)` and never
## assumes one row per line.
##
## Gutter
## ------
## From the left: the marker column (shown when `markerColumn` is set or any
## marker exists), line numbers (`showLineNumbers`; the current line is
## emphasised; the width follows the number of lines), and the fold column
## (chevrons; click to fold or unfold). A click on the marker column or on a
## number raises `onGutterClick` and, when not handled, selects the line
## (drag to select several lines).
##
## Markers: `addMarker(line, kind)` puts an icon in the marker column (bookmark,
## breakpoint, error, warning, info, current execution line, four user kinds;
## `markerPainter` draws custom icons). Markers follow their line when lines
## above are inserted or removed.
##
## Highlighting
## ------------
## `highlighter` is the language (`newNimHighlighter()`, or any
## `Highlighter` subclass); `loadFromFile` / `fileName=` select Nim, JSON,
## XML, HTML, CSS or plain text by extension (`autoHighlighter`). Styles
## follow the theme (`syntaxStylesFor`), so switching light and dark repaints
## in the matching palette. The tokens of the lines in view are exact as long
## as the view is within 5000 lines of the exact-lexed frontier; a huge file
## whose view jumps further ahead is painted from an approximate lex of the
## visible lines (started 120 lines above them) until a background pass
## (documents up to 150k lines) reaches the view.
##
## Folding
## -------
## `foldKinds` chooses the sources (indentation, brackets, `#region`
## markers). Hidden lines never hold the caret: navigating into them, a
## search hit or `gotoLine` expands the folds first; folding with the caret
## inside moves it to the header. A collapsed header shows a "..." pill
## (click it to expand). Documents over 500,000 lines get no folding (the
## region scan is a full pass per edit). Ctrl+Shift+[ folds, Ctrl+Shift+]
## unfolds, Ctrl+K Ctrl+0 folds all, Ctrl+K Ctrl+J unfolds all.
##
## Sticky scroll
## -------------
## With `stickyScroll` the header lines of the blocks around the top of the
## view (the fold regions, so it needs `folding`) stay pinned at the top,
## outermost first, at most `stickyMaxLines`; clicking one goes to it. The
## view scrolls far enough that a followed caret is never under them.
##
## Keys
## ----
## Arrows, Ctrl+Left/Right (word), Home (first non-blank, then column 0), End,
## PgUp/PgDn, Ctrl+Home/End, Ctrl+Up/Down (scroll); Shift extends. Ctrl+A,
## Ctrl+Z, Ctrl+Y / Ctrl+Shift+Z, Ctrl+X/C/V (without a selection copy and cut
## the line), Ctrl+Insert, Shift+Insert, Shift+Delete, Ctrl+Shift+D (duplicate
## line), Ctrl+Shift+K (delete line), Alt+Up/Down (move lines), Tab and
## Shift+Tab (indent and outdent; spaces by default, `insertSpaces = false`
## for TABs), Backspace in the indentation removes back to the previous tab
## stop, Enter (auto-indent: keeps the indentation, one more level after a
## line ending in `:`, `=` or an open bracket, and a bracket pair is split
## over three lines), Ctrl+/ (toggle line comment), Ctrl+F / Ctrl+H (find /
## replace bar), F3 / Shift+F3, Ctrl+G (go to line, `gotoLineDialog`), Insert
## (overwrite mode with a block caret), Esc (collapses several carets, else
## closes the find bar).
##
## Multi-cursor: Ctrl+D selects the word under the caret, then adds the next
## occurrence of the selected text as a secondary caret (`selectNextOccurrence`);
## Alt+click adds a caret (or removes the extra caret clicked); Ctrl+Shift+L
## splits a multi-line selection into one caret per line
## (`splitSelectionIntoLines`). With several carets (`hasMultipleCarets`,
## `extraCarets`, `addCaret`, `clearExtraCarets`) typing, Enter, Tab, Backspace,
## Delete, cut, copy, paste and the arrow, Home, End and Page keys act on
## every caret, and one undo reverts the whole edit. Any other edit, a plain
## click or Ctrl+A collapses to the primary caret.
##
## Mouse: click, Shift+click, double click (word), triple click (line; both
## extend by words or lines while dragging), drag with auto-scroll, wheel
## (Shift = horizontal). Attach a `PopupMenu` with `attachPopupMenu`; a
## right click first moves the caret unless it lands in the selection.
##
## Events: `onChange` (text), `onCaretMove(line, col)`, `onModifiedChanged`,
## `onOverwriteChange`, `onGutterClick`, `onLinesMove` (Alt+Up/Down, just
## before the lines swap: lets a holder of line numbers, such as numbered
## bookmarks, move them with the lines).
##
## Decorations: `setDecorations(layer, items)` draws ranges with an error,
## warning or info squiggle, an underline or a background (diagnostics,
## references); each layer is replaced or cleared on its own, the ranges follow
## the edits and `decorationsAt(pos)` returns those under a position (with
## their `tag` and `tip`). Hover: `onHover(e, pos, area, pt)` fires when the
## mouse rests `hoverDelay` seconds on a character or a gutter row, and
## `onHoverEnd` when it moves on, leaves, scrolls, or a key or button is pressed.
##
## IME: the composition is drawn inline at the caret and underlined; the commit
## arrives as text input. The clipboard hooks are those of `Edit`.

import std/[unicode, monotimes, times, strutils, algorithm, os, syncio, tables, sets]
import ../graphics/context
import ../platform/window
import ../core/[timer, form, popup]
import ./[common, scrolling, edit, codemodel, highlight, nimlexer, weblexers, markuplexer,
          markdown, folding, brackets, search, codecommands, findbar, dialogs, wrapmap,
          completion]
export scrolling, findbar.FindBar, findbar.FindStepEvent
export completion.CompletionKind, completion.CompletionItem, completion.CompletionList
export codemodel.CodePos, codemodel.Selection, codemodel.LineEnding, codemodel.LoadReport,
       codemodel.CodeModel, codemodel.TextEncoding, codemodel.encodingName
export search.SearchOptions, search.Match, search.RegexError
export highlight.Highlighter, highlight.TokenKind, folding.FoldKind,
       highlight.TokenStyle, highlight.SyntaxStyles, highlight.syntaxStylesFor,
       highlight.DefaultMaxLexLineBytes, highlight.LongLineStatePolicy

type
  MarkerKind* = enum
    mkBookmark, mkInfo, mkWarning, mkBreakpoint, mkError, mkCurrent,
    mkUser0, mkUser1, mkUser2, mkUser3

  Marker* = object
    line*: int
    kind*: MarkerKind

  MarkerStash = object
    ## The markers of the lines one history operation (`step`, `op`: see
    ## `CodeModel.spliceStepId`) touched, lines relative to the first touched
    ## line, to put back when that operation is undone (`undoTo`) or redone
    ## (`redoTo`). It lives as long as its step stays in the undo history.
    step, op: int
    hasUndo, hasRedo: bool
    undoTo, redoTo: seq[Marker]

  MarkerPainter* = proc(c: Canvas, r: RectF, kind: MarkerKind): bool {.closure.}
    ## Draws the icon of `kind` inside `r` (the marker cell of one row) and
    ## returns true, or returns false to get the built-in icon.

  DecorationKind* = enum
    dkSquiggleError, dkSquiggleWarning, dkSquiggleInfo, dkUnderline, dkBackground

  Decoration* = object
    ## A range of the text drawn with a squiggle, an underline or a background
    ## (diagnostics, references, ...). `startPos` is inclusive, `endPos`
    ## exclusive; an empty range covers the character at `startPos` (or one
    ## cell past the end of the line). `color.a == 0` picks the default of
    ## `kind`. `tag` and `tip` are the caller's (an id, a hover text).
    startPos*, endPos*: CodePos
    kind*: DecorationKind
    color*: Color
    tag*: int
    tip*: string

  HoverArea* = enum haText, haGutter

  GutterArea* = enum gaMarkers, gaNumbers

  GutterClickEvent* = proc(sender: Control, line: int, area: GutterArea,
                           button: MouseButton, handled: var bool)
  CaretMoveEvent* = proc(sender: Control, line, col: int)
  LinesMoveEvent* = proc(e: CodeEdit, first, last, nbFirst, nbLast: int, up: bool)
  CodeClickEvent* = proc(e: CodeEdit, line, col: int)
  CodeHoverEvent* = proc(e: CodeEdit, pos: CodePos, area: HoverArea, pt: PointF)
  CodeEditEvent* = proc(e: CodeEdit)
  CompletionEvent* = proc(e: CodeEdit, prefix: string, items: var seq[CompletionItem])
  CompletionAcceptEvent* = proc(e: CodeEdit, item: CompletionItem)

  DragKind = enum dmChar, dmWord, dmLine, dmGutter, dmMinimap

  ExtraCaret* = object
    ## A secondary caret (Sublime-style multi-cursor): `pos` is the caret,
    ## `anchor` the fixed end of its selection (equal to `pos`: no selection).
    pos*, anchor*: CodePos

  RowSpan = object
    ## One row: the bytes `a ..< b` of `line`, its `k`-th row, drawn from `x`
    ## (from the text origin). `last`: the row ends the line.
    line, k, a, b: int
    x: float32
    last: bool

  WrapKey = tuple[width, adv: float32, tabWidth: int, font: string, size: float32,
                  measured: bool]
    ## What the breaks depend on besides the text.

  CodeEdit* = ref object of ScrollingControl
    fBorder: BorderStyle
    fModel: CodeModel
    fHl: Highlighter
    fFold: FoldMap
    fFolding: bool
    fFoldKinds: set[FoldKind]
    fFoldKindsSet: bool
    fInsertSpaces, fShowWs, fShowNums, fShowGuides, fHiLine, fHiBrackets: bool
    fOverwrite, fMarkerCol, fAutoHl: bool
    fShowMinimap: bool               ## the optional minimap strip at the right edge
    fMiniFirst: int                  ## first row the minimap showed when a drag began
    fLineComment, fIndentAfter: string
    fLineCommentSet, fIndentAfterSet: bool
    fFileName: string
    fEnsureNewline: bool
    fMarkers: seq[Marker]
    fCompShown: string               ## the line being composed, as drawn
    fVisKey: tuple[version, first, last, gen: int]   ## `fVisMatches` is for this
    fVisMatches: seq[Match]
    fMarkerStash: seq[MarkerStash]   ## markers an edit dropped, for undo / redo (sorted by step, op)
    fStashPrune: int                 ## stash size that triggers the next pruning
    fSpliced: bool                   ## the markers were moved by `markersSplice`
    fMove: tuple[active: bool, first, last, nbFirst, nbLast: int, up: bool]
    fMarkerPainter: MarkerPainter
    fAdv, fRowH: float32
    fMetFamily: string
    fMetSize, fMetScale: float32
    fMetMeasured: bool
    fMaxLine, fMaxCells: int      ## the widest line and its `lineCells`
    fMaxStale: bool
    fMaxWidth: float32            ## width of the widest line in px ...
    fMaxWidthKey: tuple[line, version, tabWidth: int, adv: float32, measured: bool]
      ## ... measured for this
    fContentRows: int
    fWrap: WrapMap                ## the rows per line; nil: `wordWrap` is off
    fWrapKey: WrapKey             ## `fWrap` is for this
    fWrapFold: tuple[map: FoldMap, rev: int]  ## the folded lines `fWrap` knows
    fWrapTop: tuple[active: bool, line, col: int, dy: float64]
      ## the row to keep at the top once new breaks are laid out
    fWrapRowH: float32            ## the row height `scrollPosY` was laid out for
    fBreaks: array[2, tuple[line: int, starts: seq[int], indent: float32]]
      ## of the last line asked for, and of the last very long one
    fCountStarts: seq[int]        ## scratch
    fGlyphW: Table[Rune, float32] ## widths of non-ASCII characters, for wrapping
    fDesiredX: float32            ## x the caret keeps over a run of Up/Down; < 0: none
    fChanged: bool
    fLastCaret: CodePos
    fLastModified, fLastOverwrite: bool
    fExtraCarets: seq[ExtraCaret]    ## the secondary carets, in document order
    fMultiEdit: bool                 ## a multi-caret edit is running (keeps the extras)
    caretOn: bool
    blink, dragTimer, warmTimer: Timer
    dragging: bool
    dragX, dragY: float32
    dragKind: DragKind
    dragA, dragB: CodePos
    composition: string
    compCursor: int
    compLine, compCol: int
    lastDblAt: MonoTime
    lastDblX, lastDblY: float32
    fStyles: SyntaxStyles
    fFonts: array[TokenKind, FontSpec]
    fStylesKey: tuple[theme: Theme, surface, text, muted, danger: Color, size: float32, family: string]
    fStylesInit: bool
    fCustomStyles: SyntaxStyles
    fHasCustomStyles: bool
    fWinLines: seq[int]
    fWinToks: seq[seq[Token]]
    fApprox: bool
    fBrCache: tuple[version: int, pos: CodePos, bm: BracketMatch, valid: bool]
    fBar: FindBar
    fLinkedBars: seq[FindBar]
    fFindText: string
    fFindOpts: SearchOptions
    fSearcher: Searcher
    fSearcherFor: tuple[text: string, opts: SearchOptions]  ## what `fSearcher` was built from
    fSearcherGen: int             ## changes whenever the searcher is rebuilt
    fSearchError: string
    fEmptyHit: tuple[pos: CodePos, version: int]   ## the empty match the last find selected
    fCountMatches: seq[Match]
    fCountKey: tuple[version, gen: int]
    findTimer: Timer              ## recounts the matches shortly after typing stops
    fChord: bool
    fModelListener: int              ## the id of our change listener on the model
    fGutterHot: bool
    fStickyScroll: bool
    fStickyMax: int
    fStickyMap: FoldMap              ## `fStickyUp` is for this map ...
    fStickyRev: int                  ## ... at this revision
    fStickyUp: seq[int]              ## per fold region: the enclosing one, or -1
    fLineClip: string
    fDecos: seq[tuple[layer: string, items: seq[Decoration]]]
    fHover: tuple[armed, shown: bool, pos: CodePos, area: HoverArea, pt: PointF,
                  at: MonoTime]
    hoverTimer: Timer
    onChange*: NotifyEvent
    onModifiedChanged*: NotifyEvent
    onOverwriteChange*: NotifyEvent
    onCaretMove*: CaretMoveEvent
    onGutterClick*: GutterClickEvent
    onLinesMove*: LinesMoveEvent
      ## The lines `first .. last` swap places with the neighbouring block
      ## `nbFirst .. nbLast` (above them when `up`); called before the text changes.
    onCtrlClick*: CodeClickEvent
      ## Ctrl+left-click on an identifier character in the text area (0-based
      ## `line` and byte `col` of the character). While set, Ctrl+hover over
      ## an identifier shows `crHand`.
    gotoLineDialog*: proc(e: CodeEdit)
      ## Ctrl+G; the default asks with `inputQuery`. Replace it to use your own UI.
    onHover*: CodeHoverEvent
      ## The mouse rested `hoverDelay` seconds on `pos` (the character under
      ## the mouse; in the gutter `(line, 0)`); `pt` is the mouse in client
      ## coordinates. Fires once per position.
    onHoverEnd*: CodeEditEvent
      ## The hover reported by `onHover` is over: the mouse moved to another
      ## position or left, the view scrolled, a key or button was pressed.
    hoverDelay*: float
      ## Seconds the mouse must rest before `onHover` (default 0.4; 0 fires
      ## on the move itself).
    onCompletion*: CompletionEvent
      ## Fills `items` for completion at the caret prefix.
    onCompletionAccept*: CompletionAcceptEvent
      ## Fired after a completion item is inserted.
    fAutoComplete: bool
    fAutoCompleteMin: int
    fCompletionTriggers: string
    fWordCompletion: bool
    fCompPopup: PopupWindow
    fCompList: CompletionList
    fCompLine: int
    fCompWordStart: int
    fCompAnchor: RectF
    fCompGen: int                    ## tells a list or request from a later one

const
  BlinkMs = 530
  DragScrollMs = 45
  PadX = 6'f32
  PadY = 4'f32
  MinimapWidth* = 72'f32         ## width of the optional minimap strip
  MiniRowH = 2'f32               ## height of one text row in the minimap
  MarkerColW = 18'f32
  FoldColW = 16'f32
  NumPadL = 6'f32
  NumPadR = 8'f32
  ExactAhead = 5000
  ApproxLead = 120
  WarmLimit = 150_000
  WarmStep = 4000
  FoldMaxLines* = 500_000
  MaxVisMatches = 4000
  FindCountCap = 10_000
  SyncCountLines = 20_000        ## documents above this are recounted after a pause
  FindCountDelayMs = 150
  ChunkBytes = 256

# ------------------------------------------------------------------ metrics

proc refreshMetrics(e: CodeEdit) =
  let f = e.font
  var sc = 1'f32
  if e.canMeasure: sc = e.renderCtx.scale
  if e.fAdv > 0 and e.fMetFamily == f.family and e.fMetSize == f.size and
     e.fMetScale == sc and e.fMetMeasured == e.canMeasure:
    return
  e.fMetFamily = f.family
  e.fMetSize = f.size
  e.fMetScale = sc
  e.fMetMeasured = e.canMeasure          # before the form is shown: estimates
  e.fGlyphW.clear()
  if e.canMeasure:
    let ctx = e.renderCtx
    const probe = "MMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMM"
    e.fAdv = ctx.measureWidthDevice(probe, f) / float32(probe.len) / sc
    e.fRowH = ceil(ctx.fontMetrics(f).lineHeight * sc) / sc
  else:
    e.fAdv = f.size * 0.6'f32
    e.fRowH = ceil(f.size * 1.4'f32)

proc adv(e: CodeEdit): float32 = (e.refreshMetrics(); e.fAdv)
proc rowH(e: CodeEdit): float32 = (e.refreshMetrics(); max(e.fRowH, 1))

proc measureRun(e: CodeEdit, s: string): float32 =
  ## Width of a tab-free run (any characters).
  if s.len == 0: return 0
  if e.canMeasure:
    let ctx = e.renderCtx
    return ctx.measureWidthDevice(s, e.font) / ctx.scale
  float32(runeCount(s)) * e.fAdv

proc clusterW(e: CodeEdit, text: string, a, b: int): float32 =
  ## Width of the one non-ASCII character `text[a ..< b]`. The width of a single
  ## glyph is rounded, which would add up along a line of them: it is taken from
  ## several.
  const Copies = 16
  let r = text.runeAt(a)
  if a + r.size < b: return e.measureRun(text[a ..< b])      # several code points
  result = e.fGlyphW.getOrDefault(r, -1)
  if result < 0:
    result = e.measureRun(repeat(text[a ..< b], Copies)) / Copies
    e.fGlyphW[r] = result

proc tabPx(e: CodeEdit): float32 = e.adv * float32(e.fModel.tabWidth)

type Walk = object
  i: int
  x: float32

proc walkTo(e: CodeEdit, text: string, w: var Walk, col: int) =
  ## Advances `w` (a byte index and the x of it from the text origin) to `col`.
  let stop = min(col, text.len)
  let tabW = e.tabPx
  let a = e.fAdv
  while w.i < stop:
    let ch = text[w.i]
    if ch == '\t':
      w.x = (floor(w.x / tabW + 0.001'f32) + 1) * tabW
      inc w.i
    elif ch < '\x80':
      var j = w.i + 1
      while j < stop and text[j] < '\x80' and text[j] != '\t': inc j
      w.x += a * float32(j - w.i)
      w.i = j
    else:
      var j = w.i + 1
      while j < stop and text[j] >= '\x80': inc j
      w.x += e.measureRun(text[w.i ..< j])
      w.i = j

proc xOfCol(e: CodeEdit, text: string, col: int): float32 =
  var w = Walk()
  e.walkTo(text, w, col)
  w.x

proc xInRow(e: CodeEdit, text: string, sp: RowSpan, col: int): float32 =
  ## The x of `col` of a line `text` on its row `sp`.
  var w = Walk(i: sp.a, x: sp.x)
  e.walkTo(text, w, min(col, sp.b))
  w.x

proc hitCol(e: CodeEdit, text: string, sp: RowSpan, x: float32, nearest: bool): int =
  ## The byte index of the character of row `sp` under `x` (from the text
  ## origin; `text.len` past the end of the row), or with `nearest` the caret
  ## slot of the row nearest to `x`.
  if x <= sp.x: return sp.a
  let tabW = e.tabPx
  let a = e.adv
  var i = sp.a
  var cx = sp.x
  let stop = min(sp.b, text.len)
  while i < stop:
    let ch = text[i]
    var w: float32
    var j: int
    if ch == '\t':
      w = (floor(cx / tabW + 0.001'f32) + 1) * tabW - cx
      j = i + 1
    elif ch < '\x80' and (i + 1 >= text.len or text[i + 1] < '\x80'):
      w = a
      j = i + 1
    else:
      # Characters that are not ASCII are drawn and measured as one run (`walkTo`),
      # which is not as wide as the sum of them: measure it here too.
      let run = if ch < '\x80': i + 1 else: i        # a letter with a combining mark
      let runX = if ch < '\x80': cx + a else: cx
      var runEnd = run
      while runEnd < stop and text[runEnd] >= '\x80': inc runEnd
      template xAt(at: int): float32 =
        if at <= i: cx else: runX + e.measureRun(text[run ..< at])
      var cuts = @[i]                                # where its characters begin
      var first = 0
      while cuts[^1] < runEnd:
        # some at first, then twice as many: the run can be very long
        let last = first + max(cuts.len, 32)
        while cuts.len <= last and cuts[^1] < runEnd:
          cuts.add min(nextCluster(text, cuts[^1]), runEnd)
        if x < xAt(cuts[^1]):
          var lo = first                             # the character begins at or before x
          var hi = cuts.high                         # and this one after it
          while hi - lo > 1:
            let mid = (lo + hi) div 2
            if x < xAt(cuts[mid]): hi = mid else: lo = mid
          let left = xAt(cuts[lo])
          return if not nearest or x - left < (xAt(cuts[hi]) - left) / 2: cuts[lo] else: cuts[hi]
        first = cuts.high
      cx = xAt(runEnd)
      i = runEnd
      continue
    if x < cx + w:
      return if not nearest or x - cx < w / 2: i else: j
    cx += w
    i = j
  if nearest: stop else: text.len

func caretEnd(sp: RowSpan, text: string): int =
  ## The last caret position shown on the row: `sp.b` belongs to the next one
  ## when the line goes on.
  let b = min(sp.b, text.len)
  if sp.last or b <= sp.a: b else: max(prevCluster(text, b), sp.a)

proc colAtX(e: CodeEdit, text: string, sp: RowSpan, x: float32): int =
  ## The caret slot of the row nearest to `x`.
  min(e.hitCol(text, sp, x, nearest = true), caretEnd(sp, text))

proc charColAtX(e: CodeEdit, text: string, sp: RowSpan, x: float32): int =
  ## The character under `x`.
  e.hitCol(text, sp, x, nearest = false)

# ------------------------------------------------------------- rows and lines

proc gutterW(e: CodeEdit): float32
func minimapWidth*(e: CodeEdit): float32
proc displayText(e: CodeEdit, line: int): lent string

proc foldActive(e: CodeEdit): bool = e.fFold != nil

func scrollRow(e: CodeEdit): int =
  ## The row at the top of the view, for the last measured row height.
  max(int(floor((e.scrollPosY - float64(PadY)) / float64(max(e.fRowH, 1)))), 0)

proc wrapRule(e: CodeEdit): WrapRule =
  WrapRule(width: e.fWrapKey.width, advance: e.fWrapKey.adv, tabWidth: e.fWrapKey.tabWidth,
           measure: proc(text: string, a, b: int): float32 = e.clusterW(text, a, b))

proc forgetBreaks(e: CodeEdit) =
  for b in e.fBreaks.mitems: b.line = -1

proc countRows(e: CodeEdit, first, last: int) =
  ## Counts the rows of the lines `first .. last` again.
  let rule = e.wrapRule
  var indent = 0'f32
  for i in first .. last:
    wrapLine(e.displayText(i), rule, e.fCountStarts, indent)
    e.fWrap.setRows(i, e.fCountStarts.len + 1)
  e.forgetBreaks()

proc breakSlot(e: CodeEdit, line: int): int =
  ## Long lines have their own: a short one on the same page must not make
  ## each repaint wrap megabytes again.
  ord(e.displayText(line).len > 4096)

proc lineSpan(e: CodeEdit, line, k: int): RowSpan =
  ## Row `k` of `line`.
  template text: untyped = e.displayText(line)
  if e.fWrap == nil: return RowSpan(line: line, b: text.len, last: true)
  let slot = e.breakSlot(line)
  template br: untyped = e.fBreaks[slot]
  if br.line != line:
    wrapLine(text, e.wrapRule, br.starts, br.indent)
    br.line = line
  let n = br.starts.len
  let k = clamp(k, 0, n)
  RowSpan(line: line, k: k, last: k == n,
          a: if k == 0: 0 else: br.starts[k - 1],
          b: if k == n: text.len else: br.starts[k],
          x: if k == 0: 0'f32 else: br.indent)

proc wrapKey(e: CodeEdit): WrapKey =
  let adv = e.adv
  let vp = e.viewport
  # one advance stays free for the caret and for a blank that sticks out
  let width = if vp.w <= 0: 0'f32      # not laid out yet
              else: max(vp.w - e.gutterW - e.minimapWidth - 2 * PadX - adv, 8 * adv)
  (width: width, adv: adv, tabWidth: max(e.fModel.tabWidth, 1), font: e.fMetFamily,
   size: e.fMetSize, measured: e.canMeasure)

proc syncWrap(e: CodeEdit) =
  ## Brings `fWrap` up to date with the width, the font and the folds.
  if e.fWrap == nil: return
  let rev = if e.fFold == nil: 0 else: e.fFold.hiddenRevision
  if e.fWrapFold.map != e.fFold or e.fWrapFold.rev != rev:
    e.fWrapFold = (e.fFold, rev)
    if e.fFold == nil: e.fWrap.setHidden([])
    else: e.fWrap.setHidden(e.fFold.hiddenRanges)
  let key = e.wrapKey
  if key == e.fWrapKey: return
  if e.fWrapKey.width > 0 and e.scrollPosY > 0 and not e.fWrapTop.active:
    # other breaks above the view would move the text: keep its top row there
    let rowH = if e.fWrapRowH > 0: e.fWrapRowH else: e.fRowH    # a new font: the old height
    let row = max(int(floor((e.scrollPosY - float64(PadY)) / float64(max(rowH, 1)))), 0)
    let (line, k) = e.fWrap.rowToLine(row)
    e.fWrapTop = (true, line, e.lineSpan(line, k).a,
                  e.scrollPosY - float64(PadY) - float64(row) * float64(rowH))
  e.fWrapKey = key
  e.countRows(0, e.fModel.lineCount - 1)

proc rowCount(e: CodeEdit): int =
  if e.fWrap != nil:
    e.syncWrap()
    e.fWrap.rowCount
  elif e.fFold == nil: e.fModel.lineCount
  else: e.fFold.visibleLineCount

proc lineRow(e: CodeEdit, line: int): int =
  ## The first row of `line` (hidden: the row of its header).
  if e.fWrap != nil:
    e.syncWrap()
    e.fWrap.lineToRow(line)
  elif e.fFold == nil: line
  else: e.fFold.lineToRow(line)

proc rowSpan(e: CodeEdit, row: int): RowSpan =
  ## What is on `row` (clamped to the rows there are).
  if e.fWrap != nil:
    e.syncWrap()
    let (line, k) = e.fWrap.rowToLine(row)
    e.lineSpan(line, k)
  elif e.fFold == nil: e.lineSpan(clamp(row, 0, e.fModel.lineCount - 1), 0)
  else: e.lineSpan(e.fFold.rowToLine(clamp(row, 0, max(e.fFold.visibleLineCount - 1, 0))), 0)

proc rowLine(e: CodeEdit, row: int): int = e.rowSpan(row).line

proc posSpan(e: CodeEdit, p: CodePos): RowSpan =
  ## The row of its line that shows `p`.
  if e.fWrap == nil: return e.lineSpan(p.line, 0)
  e.syncWrap()
  result = e.lineSpan(p.line, 0)                    # fills `fBreaks`
  if not result.last and p.col >= result.b:
    result = e.lineSpan(p.line, e.fBreaks[e.breakSlot(p.line)].starts.upperBound(p.col))

proc isHidden(e: CodeEdit, line: int): bool =
  e.fFold != nil and e.fFold.isHidden(line)

proc posRow(e: CodeEdit, p: CodePos): int =
  ## The row that shows `p` (hidden: the row of its header).
  result = e.lineRow(p.line)
  if e.fWrap != nil and not e.isHidden(p.line): result += e.posSpan(p).k

proc xOfPos(e: CodeEdit, p: CodePos): float32 =
  ## The x of `p` on its row, from the text origin.
  e.xInRow(e.displayText(p.line), e.posSpan(p), p.col)

proc isCollapsed(e: CodeEdit, line: int): bool =
  e.fFold != nil and e.fFold.isCollapsed(line) and e.fFold.canFold(line)

proc hiddenRangeOf(e: CodeEdit, line: int): (int, int) =
  if e.fFold != nil:
    for r in e.fFold.hiddenRanges:
      if r.a <= line and line <= r.b: return (r.a, r.b)
  (-1, -1)

proc fixHidden(e: CodeEdit, p: CodePos, forward: bool): CodePos =
  ## `p` itself, or - when it lies in a folded region - the end of the header
  ## (or, moving forward, the start of the line after the region).
  let (a, b) = e.hiddenRangeOf(p.line)
  if a < 0: return p
  if forward and b + 1 < e.fModel.lineCount: (b + 1, 0)
  else: (a - 1, e.fModel.lineLen(a - 1))

# ------------------------------------------------------------ sticky scroll

proc syncSticky(e: CodeEdit) =
  ## Links every fold region to the one around it; redone only when the region
  ## list changed, so a scrolled frame costs a few binary searches.
  let rev = e.fFold.revision
  if e.fStickyMap == e.fFold and e.fStickyRev == rev: return
  e.fStickyMap = e.fFold
  e.fStickyRev = rev
  let n = e.fFold.regions.len
  e.fStickyUp.setLen n
  var open: seq[int]
  for i in 0 ..< n:
    let start = e.fFold.regions[i].startLine
    while open.len > 0 and e.fFold.regions[open[^1]].endLine < start: discard open.pop
    e.fStickyUp[i] = if open.len > 0: open[^1] else: -1
    open.add i

proc enclosingHeaders(e: CodeEdit, above, below: int): seq[int] =
  ## Visible headers of the regions that start above line `above` and reach
  ## line `below`, outermost first (`above <= below`).
  var lo = 0
  var hi = e.fFold.regions.len
  while lo < hi:                    # the regions that start above `above`
    let mid = (lo + hi) shr 1
    if e.fFold.regions[mid].startLine < above: lo = mid + 1 else: hi = mid
  var i = lo - 1
  while i >= 0:
    let r = e.fFold.regions[i]
    if r.endLine >= below and not e.isHidden(r.startLine): result.add r.startLine
    i = e.fStickyUp[i]
  result.reverse()

proc stickyAt(e: CodeEdit, firstRow: int): seq[int] =
  ## The pinned headers when `firstRow` is the top row. Pinned row k covers
  ## row `firstRow + k`: its header is above that row, and its block goes on to
  ## the row after it, so something of the block shows below the pinned rows.
  result = @[]
  if not e.fStickyScroll or e.fFold == nil or e.fModel.lineCount == 0: return
  let rh = e.rowH
  let limit = min(e.fStickyMax, int(e.viewport.h / rh) - 1)
  if limit <= 0: return
  e.syncSticky()
  let rows = e.rowCount
  while result.len < limit and firstRow + result.len + 1 < rows:
    let row = firstRow + result.len
    let around = e.enclosingHeaders(e.rowLine(row), e.rowLine(row + 1))
    if around.len <= result.len or around[0 ..< result.len] != result: break
    result.add around[result.len]

# ------------------------------------------------------------------ gutter

proc digitsOf(n: int): int =
  result = 1
  var v = n
  while v >= 10:
    v = v div 10
    inc result

proc markerColShown(e: CodeEdit): bool = e.fMarkerCol or e.fMarkers.len > 0

proc markerW(e: CodeEdit): float32 =
  if e.markerColShown: MarkerColW else: 0'f32
proc numbersW(e: CodeEdit): float32 =
  if not e.fShowNums: 0'f32
  else: float32(max(digitsOf(e.fModel.lineCount), 3)) * e.adv + NumPadL + NumPadR
proc foldW(e: CodeEdit): float32 =
  if e.fFold != nil: FoldColW else: 0'f32

proc gutterW(e: CodeEdit): float32 =
  e.markerW + e.numbersW + e.foldW

func minimapWidth*(e: CodeEdit): float32 =
  ## Width the minimap takes at the right edge of the viewport (0: hidden, or
  ## the editor is too narrow for one).
  if e.fShowMinimap and e.viewport.w > MinimapWidth * 2.5'f32: MinimapWidth else: 0'f32

proc textX0(e: CodeEdit): float32 =
  ## Client x of column 0 of every line.
  e.viewport.x + e.gutterW + PadX - float32(e.scrollPosX)

proc rowTop(e: CodeEdit, row: int): float32 =
  e.viewport.y + float32(float64(PadY) + float64(row) * float64(e.rowH) - e.scrollPosY)

proc rowAtY(e: CodeEdit, y: float32): int =
  int(floor((float64(y - e.viewport.y) - float64(PadY) + e.scrollPosY) /
            float64(e.rowH)))

proc stickyFirstRow(e: CodeEdit): int =
  max(int(floor((e.scrollPosY - float64(PadY)) / float64(e.rowH))), 0)

proc stickyHeaders*(e: CodeEdit): seq[int] =
  ## The header lines (0-based, outermost first) pinned at the top of the view
  ## for the current scroll position; empty while `stickyScroll` is off.
  e.stickyAt(e.stickyFirstRow)

proc stickyRowAt(e: CodeEdit, x, y: float32): int =
  ## Index in `stickyHeaders` of the pinned row at client (x, y), or -1.
  if not e.fStickyScroll: return -1
  let vp = e.viewport
  if not vp.contains(pointF(x, y)) or x >= vp.right - e.minimapWidth: return -1
  let k = int((y - vp.y) / e.rowH)
  if k < 0 or k >= e.fStickyMax: return -1    # spare the lookup on mouse moves
  if k < e.stickyHeaders.len: k else: -1

proc stickyClear(e: CodeEdit, row: int) =
  ## Scrolls up until the pinned rows no longer cover `row`.
  while e.fStickyScroll:
    let n = e.stickyAt(e.stickyFirstRow).len
    if n == 0: break
    let top = max(float64(PadY) + float64(row - n) * float64(e.rowH), 0)
    if e.scrollPosY <= top + 0.01: break
    e.scrollTo(e.scrollPosX, top)

# ---------------------------------------------------------------- content

func lineCells(s: string, tabWidth: int): int =
  ## About how many cells wide `s` is drawn: enough to find the widest line
  ## without measuring each one. CJK characters and emoji count as two.
  result = 0
  for ch in s:
    if ch == '\t': result = (result div tabWidth + 1) * tabWidth
    elif ch < '\x80': inc result
    elif ch >= '\xE3': result += 2
    elif ch >= '\xC0': inc result

proc noteWidth(e: CodeEdit, line: int) =
  ## Makes `line` the widest one if it is wider than the widest so far.
  let m = e.fModel
  # no byte takes more than a tab: most lines are out without a look at them
  if m.lineLen(line) * max(m.tabWidth, 1) <= e.fMaxCells: return
  let n = lineCells(m.line(line), max(m.tabWidth, 1))
  if n > e.fMaxCells:
    e.fMaxCells = n
    e.fMaxLine = line

proc rescanMax(e: CodeEdit) =
  e.fMaxLine = 0
  e.fMaxCells = 0
  for i in 0 ..< e.fModel.lineCount: e.noteWidth(i)
  e.fMaxStale = false

proc syncWrapped(e: CodeEdit) =
  ## `syncContent` with `wordWrap`: the rows depend on the width, and the width on
  ## the scroll bar the rows need. A bar only makes more rows, so this settles.
  for _ in 0 ..< 3:
    e.fContentRows = e.rowCount
    let top = e.fWrapTop              # a scroll clears it, but not this one
    e.setContentSize(0, float64(2 * PadY) + float64(e.fContentRows) * float64(e.rowH))
    e.fWrapTop = top
    if e.wrapKey == e.fWrapKey: break
  e.fWrapRowH = e.rowH
  if e.fWrapTop.active:
    let t = e.fWrapTop
    e.fWrapTop.active = false
    let line = min(t.line, e.fModel.lineCount - 1)
    e.scrollTo(0, float64(PadY) + float64(e.posRow((line, t.col))) * float64(e.rowH) + t.dy)

proc syncContent(e: CodeEdit) =
  ## Content size from the rows and the widest line.
  if e.fWrap != nil:
    e.syncWrapped()
    return
  if e.fMaxStale and e.fModel.lineCount <= 200_000: e.rescanMax()
  let m = e.fModel
  if e.fMaxCells > 0 and e.fMaxLine < m.lineCount:
    # measuring a long line is not free: once per version of the text, and a
    # very long one is only estimated
    let adv = e.adv
    let key = (line: e.fMaxLine, version: m.version, tabWidth: m.tabWidth,
               adv: adv, measured: e.canMeasure)
    if key != e.fMaxWidthKey:
      let n = m.lineLen(e.fMaxLine)
      # not less than the estimate: another line may come close to it
      e.fMaxWidth = float32(e.fMaxCells) * adv
      if n <= 50_000: e.fMaxWidth = max(e.fMaxWidth, e.xOfCol(m.line(e.fMaxLine), n))
      e.fMaxWidthKey = key
  else: e.fMaxWidth = 0
  e.fContentRows = e.rowCount
  e.setContentSize(float64(e.gutterW + e.minimapWidth + 2 * PadX) + float64(e.fMaxWidth) + 2 * float64(e.adv),
                   float64(2 * PadY) + float64(e.fContentRows) * float64(e.rowH))

# ----------------------------------------------------------------- styles

proc sameStyle(a, b: TokenStyle): bool =
  a.color == b.color and a.style == b.style

proc refreshStyles(e: CodeEdit) =
  let t = e.theme
  let f = e.font
  let key = (theme: t, surface: t.surface, text: t.text, muted: t.textMuted,
             danger: t.danger, size: f.size, family: f.family)
  if e.fStylesInit and e.fStylesKey == key: return
  e.fStylesKey = key
  e.fStylesInit = true
  e.fStyles = if e.fHasCustomStyles: e.fCustomStyles else: syntaxStylesFor(t)
  for k in TokenKind:
    e.fFonts[k] = f.withStyle(e.fStyles[k].style)

# ------------------------------------------------------------- tokens

let emptyTokens: seq[Token] = @[]

proc winIndex(e: CodeEdit, line: int): int =
  let k = e.fWinLines.lowerBound(line)
  if k < e.fWinLines.len and e.fWinLines[k] == line: k else: -1

proc prepareTokens(e: CodeEdit, lines: openArray[int]) =
  ## Decides between exact and approximate tokens for the visible `lines`.
  e.fApprox = false
  e.fWinLines.setLen 0
  e.fWinToks.setLen 0
  if e.fHl == nil or lines.len == 0: return
  if lines[0] <= e.fHl.cleanCount + ExactAhead: return
  e.fApprox = true
  let m = e.fModel
  var state = LexState(0)
  var scratch: seq[Token]
  for l in max(0, lines[0] - ApproxLead) ..< lines[0]:
    scratch.setLen 0
    state = e.fHl.lexLineGuarded(m.line(l), state, scratch)
  for l in lines:
    var toks: seq[Token]
    state = e.fHl.lexLineGuarded(m.line(l), state, toks)
    e.fWinLines.add l
    e.fWinToks.add toks

# ----------------------------------------------------------- caret / scroll

proc compActive(e: CodeEdit): bool = e.composition.len > 0

proc caretDisplayCol(e: CodeEdit): int =
  let c = e.fModel.caret
  if e.compActive and c.line == e.compLine: e.compCol + e.compCursor else: c.col

proc displayText(e: CodeEdit, line: int): lent string =
  ## The line with the IME composition inserted at its caret (no copy of the
  ## text of a line that is not being composed).
  if e.compActive and line == e.compLine:
    let t = e.fModel.line(line)
    let c = min(e.compCol, t.len)
    e.fCompShown = t[0 ..< c] & e.composition & t[c .. ^1]
    result = e.fCompShown
  else: result = e.fModel.line(line)

proc caretX(e: CodeEdit): float32 =
  ## Client x of the caret.
  let c = e.fModel.caret
  e.textX0 + e.xOfPos((c.line, e.caretDisplayCol))

proc caretRect*(e: CodeEdit): RectF =
  ## The caret in client coordinates (a block `advance` wide when overwriting).
  let c = e.fModel.caret
  let w = if e.fOverwrite: e.adv else: 2'f32
  rectF(e.caretX, e.rowTop(e.posRow((c.line, e.caretDisplayCol))), w, e.rowH)

proc scrollCaretIntoView*(e: CodeEdit) =
  ## Scrolls the minimum distance that shows the caret.
  let c = e.fModel.caret
  let at: CodePos = (c.line, e.caretDisplayCol)
  let row = e.posRow(at)
  let x = e.xOfPos(at)
  let m = min(24'f32, max(e.viewport.w / 4, 1))
  let rh = float64(e.rowH)
  let y0 = if row == 0: 0.0 else: float64(PadY) + float64(row) * rh
  let y1 = float64(PadY) + float64(row + 1) * rh +
           (if row >= e.fContentRows - 1: float64(PadY) else: 0.0)
  let cx = float64(PadX + x)
  # the gutter covers the left part of the viewport, the text area starts after it
  e.scrollIntoView(cx - float64(m), y0, float64(2 * m + 1 + e.gutterW + e.minimapWidth), y1 - y0)
  e.stickyClear(row)

proc setComposition(e: CodeEdit, text: string) =
  ## Shows `text` at the caret (IME), or takes it away with "".
  if text.len == 0 and e.composition.len == 0: return
  let old = if e.compActive: e.compLine else: -1
  e.composition = text
  if text.len > 0:
    e.compLine = e.fModel.caret.line
    e.compCol = e.fModel.caret.col
  if e.fWrap != nil:
    if old >= 0 and old < e.fModel.lineCount: e.countRows(old, old)
    if e.compActive and e.compLine != old: e.countRows(e.compLine, e.compLine)

proc updateIme(e: CodeEdit) =
  if e.focused:
    let h = e.host
    if h of UiRoot: UiRoot(h).updateTextInput()

proc resetBlink(e: CodeEdit) =
  e.caretOn = true
  if e.blink != nil and e.blink.enabled:
    e.blink.enabled = false
    e.blink.enabled = true

# ------------------------------------------------------------- find helpers

proc ensureSearcher(e: CodeEdit): Searcher =
  ## The searcher for the current find text and options (nil: none, or the
  ## pattern is invalid: see `fSearchError`).
  if e.fSearcherFor.text == e.fFindText and e.fSearcherFor.opts == e.fFindOpts:
    return e.fSearcher
  e.fSearcherFor = (e.fFindText, e.fFindOpts)
  inc e.fSearcherGen
  e.fSearcher = nil
  e.fSearchError = ""
  if e.fFindText.len > 0:
    try: e.fSearcher = newSearcher(e.fFindText, e.fFindOpts)
    except RegexError as ex: e.fSearchError = ex.msg
  e.fSearcher

proc findBarVisible*(e: CodeEdit): bool = e.fBar != nil and e.fBar.visible

proc hasVisibleFindBar(e: CodeEdit): bool =
  if e.fBar != nil and e.fBar.visible: return true
  for b in e.fLinkedBars:
    if b.visible: return true

proc findBarFocused(e: CodeEdit): bool =
  if e.fBar != nil and e.fBar.visible and
     (e.fBar.findEdit.focused or e.fBar.replaceEdit.focused):
    return true
  for b in e.fLinkedBars:
    if b.visible and (b.findEdit.focused or b.replaceEdit.focused):
      return true

proc setFindStatus(e: CodeEdit, text: string, bad = false) =
  if e.fBar != nil and e.fBar.visible:
    e.fBar.setStatus(text, bad)
  for b in e.fLinkedBars:
    if b.visible:
      b.setStatus(text, bad)

proc searchAborted*(e: CodeEdit): bool =
  ## The last search, count or replace on this editor met a line where the
  ## regex gave up (step budget), so its result may be incomplete; see
  ## `Searcher.aborted`.
  e.fSearcher != nil and e.fSearcher.aborted

proc updateFindStatus(e: CodeEdit, force = false) =
  ## `force`: a find action or the debounce timer; otherwise (a model change
  ## while the bar is open) a big document is recounted later, not per keystroke.
  if not e.hasVisibleFindBar: return
  let s = e.ensureSearcher()
  if s == nil:
    if e.fSearchError.len > 0: e.setFindStatus("Invalid pattern", true)
    else: e.setFindStatus("", false)
    return
  let key = (version: e.fModel.version, gen: e.fSearcherGen)
  if key != e.fCountKey:
    if not force and e.fCountKey.gen == key.gen:      # only the text changed
      let n = e.fModel.lineCount
      if n > 200_000: return                          # recounted on find actions only
      if n > SyncCountLines:
        if e.findTimer == nil:
          e.findTimer = newTimer(nil, FindCountDelayMs)
          e.findTimer.onTimer = proc(t: Timer) =
            t.enabled = false
            e.updateFindStatus(true)
        e.findTimer.enabled = false                    # restart the delay
        e.findTimer.enabled = true
        return
    e.fCountKey = key
    e.fCountMatches.setLen 0
    for mt in s.matches(e.fModel):
      e.fCountMatches.add mt
      if e.fCountMatches.len >= FindCountCap: break
  let count = e.fCountMatches.len
  let sl = e.fModel.selection
  # the matches are sorted: the selected one, if it is a match, is found by bisection
  let k = e.fCountMatches.lowerBound(sl.startPos,
            proc(mt: Match, p: CodePos): int = cmp(mt.a, p))
  let idx = if k < count and e.fCountMatches[k].a == sl.startPos and
               e.fCountMatches[k].b == sl.endPos: k + 1 else: 0
  if count == 0: e.setFindStatus("No results", true)
  elif count >= FindCountCap: e.setFindStatus($FindCountCap & "+", false)
  elif idx > 0: e.setFindStatus($idx & " of " & $count, false)
  else: e.setFindStatus($count & " found", false)

proc ensureWarm(e: CodeEdit) =
  ## Keeps the background lexer running while some lines of the document have
  ## no exact lexer state yet (it stops by itself when everything is lexed or
  ## the editor is not showing; edits and `visibilityChanged` start it again).
  if e.fHl == nil or e.fModel.lineCount > WarmLimit or
     e.fHl.cleanCount >= e.fModel.lineCount or not e.isShowing:
    if e.warmTimer != nil: e.warmTimer.enabled = false
    return
  if e.warmTimer == nil:
    e.warmTimer = newTimer(nil, 25)
    e.warmTimer.onTimer = proc(t: Timer) =
      if e.fHl == nil or not e.isShowing:
        t.enabled = false
        return
      let n = e.fModel.lineCount
      discard e.fHl.tokens(min(e.fHl.cleanCount + WarmStep, n - 1))
      if e.fHl.cleanCount >= n: t.enabled = false
      if e.fApprox: e.invalidate()
  if not e.warmTimer.enabled: e.warmTimer.enabled = true

proc stopDrag(e: CodeEdit)
proc hideCompletion*(e: CodeEdit)

method visibilityChanged*(e: CodeEdit) =
  procCall visibilityChanged(ScrollingControl(e))
  if e.blink != nil and e.focused:
    e.blink.enabled = e.isShowing
    if e.isShowing: e.caretOn = true
  if not e.isShowing:
    if e.hoverTimer != nil: e.hoverTimer.enabled = false
    if e.findTimer != nil: e.findTimer.enabled = false
    e.hideCompletion()
    e.stopDrag()
  e.ensureWarm()

method enabledChanged*(e: CodeEdit) =
  procCall enabledChanged(Control(e))
  if not e.isEnabled: e.hideCompletion()

# ----------------------------------------------------------------- touched

proc touched*(e: CodeEdit, follow = true) =
  ## Brings the view up to date after `model` was changed directly (text,
  ## selection): resyncs the content, repaints and fires `onChange`,
  ## `onCaretMove` and `onModifiedChanged` as needed. With `follow` the caret
  ## is scrolled into view. The editing methods of `CodeEdit` call it for you.
  e.resetBlink()
  e.syncContent()
  e.ensureWarm()
  if follow: e.scrollCaretIntoView()
  e.updateIme()
  e.invalidate()
  if e.hasVisibleFindBar: e.updateFindStatus()
  if e.fChanged:
    e.fChanged = false
    if e.onChange != nil: e.onChange(e)
  let c = e.fModel.caret
  if c != e.fLastCaret:
    e.fLastCaret = c
    if e.onCaretMove != nil: e.onCaretMove(e, c.line, c.col)
  if e.fModel.modified != e.fLastModified:
    e.fLastModified = e.fModel.modified
    if e.onModifiedChanged != nil: e.onModifiedChanged(e)

proc stopDrag(e: CodeEdit) =
  e.dragging = false
  if e.dragKind == dmMinimap: e.dragKind = dmChar
  if e.dragTimer != nil: e.dragTimer.enabled = false

proc endHover*(e: CodeEdit)

# ------------------------------------------------------------------ markers

func markerLess(a, b: Marker): int =
  if a.line != b.line: cmp(a.line, b.line) else: cmp(ord(a.kind), ord(b.kind))

proc markersChanged(e: CodeEdit, first, oldN, newN: int) =
  ## A change that is not an edit of the text (a load): markers below shift;
  ## those on lines that were merged away move to the last surviving line.
  e.fMarkerStash.setLen 0
  if e.fMarkers.len == 0: return
  var moved: seq[Marker]
  var changed = false
  for m in e.fMarkers:
    var mk = m
    if m.line >= first + oldN: mk.line = m.line + newN - oldN
    elif m.line >= first + newN: mk.line = first + max(newN, 1) - 1
    if mk.line != m.line: changed = true
    moved.add mk
  if not changed: return
  moved.sort(markerLess)
  e.fMarkers.setLen 0
  for mk in moved:
    if e.fMarkers.len == 0 or markerLess(e.fMarkers[^1], mk) != 0: e.fMarkers.add mk

proc spliceMarkerLine(e: CodeEdit, i: int, a, b: CodePos, repl: string, k: int): int =
  ## Where the marker of line `la + i` (of the lines [a, b] being replaced by
  ## `k + 1` lines) goes, relative to `a.line`; -1 = the line is gone.
  let span = b.line - a.line
  if e.fMove.active:
    let mv = e.fMove
    let l = a.line + i
    let blk = mv.last - mv.first + 1
    let nb = mv.nbLast - mv.nbFirst + 1
    result = l
    if l >= mv.first and l <= mv.last: result = l + (if mv.up: -nb else: nb)
    elif l >= mv.nbFirst and l <= mv.nbLast: result = l + (if mv.up: blk else: -blk)
    return result - a.line
  if span == 0:
    # Enter at the start of a line pushes the line (and its markers) down
    if k > 0 and a == b and a.col == 0 and repl.endsWith('\n'): k else: 0
  elif k == 0:
    if a.col == 0 and b.col == 0 and repl.len == 0:   # whole lines deleted
      (if i == span: 0 else: -1)
    else: (if i == 0: 0 else: -1)                     # joined into the first line
  elif i == span: (if k >= span: k else: -1)
  else: (if i <= k: i else: -1)

proc stashIndex(e: CodeEdit, step, op: int): int =
  ## Index of the first stash entry not before (`step`, `op`).
  var lo = 0
  var hi = e.fMarkerStash.len
  while lo < hi:
    let mid = (lo + hi) div 2
    let st = e.fMarkerStash[mid]
    if st.step < step or (st.step == step and st.op < op): lo = mid + 1
    else: hi = mid
  lo

proc pruneStash(e: CodeEdit) =
  ## Forgets the entries of history steps that were trimmed or discarded.
  var j = 0
  for i in 0 ..< e.fMarkerStash.len:
    if e.fModel.isLiveStep(e.fMarkerStash[i].step):
      if j != i: e.fMarkerStash[j] = move e.fMarkerStash[i]
      inc j
  e.fMarkerStash.setLen j

proc setMarkerList(e: CodeEdit, res: var seq[Marker]) =
  res.sort(markerLess)
  e.fMarkers.setLen 0
  for mk in res:
    if e.fMarkers.len == 0 or markerLess(e.fMarkers[^1], mk) != 0: e.fMarkers.add mk

proc markersSplice(e: CodeEdit, a, b: CodePos, repl: string) =
  ## Called before the text between `a` and `b` is replaced by `repl`: moves
  ## the markers with their lines. Markers of lines deleted as a whole are
  ## dropped, a line joined into the previous one loses its markers, and the
  ## markers an edit dropped come back when exactly that history operation is
  ## undone or redone (see `MarkerStash`): a new edit never restores anything,
  ## however much it looks like an earlier one.
  e.fSpliced = true
  if e.fMarkers.len == 0 and e.fMarkerStash.len == 0: return
  let la = a.line
  let lb = b.line
  var k = 0
  for c in repl:
    if c == '\n': inc k
  if la == lb and k == 0: return
  let delta = k - (lb - la)
  let m = e.fModel
  let kind = m.spliceKind
  let step = m.spliceStepId
  let op = m.spliceOpIndex
  var si = -1                         # the stash entry of this operation, if any
  var snap: seq[Marker]               # the snapshot to restore, if there is one
  var restore = false
  if kind != skEdit and step > 0:
    let i = e.stashIndex(step, op)
    if i < e.fMarkerStash.len and e.fMarkerStash[i].step == step and e.fMarkerStash[i].op == op:
      si = i
      if kind == skUndo and e.fMarkerStash[i].hasUndo:
        snap = e.fMarkerStash[i].undoTo
        restore = true
      elif kind == skRedo and e.fMarkerStash[i].hasRedo:
        snap = e.fMarkerStash[i].redoTo
        restore = true
  var res: seq[Marker]
  var before, after: seq[Marker]
  for mk in e.fMarkers:
    if mk.line < la: res.add mk
    elif mk.line > lb: res.add Marker(line: mk.line + delta, kind: mk.kind)
    else:
      before.add Marker(line: mk.line - la, kind: mk.kind)
      if not restore:
        let r = e.spliceMarkerLine(mk.line - la, a, b, repl, k)
        if r >= 0:
          res.add Marker(line: la + r, kind: mk.kind)
          after.add Marker(line: r, kind: mk.kind)
  if restore:
    for mk in snap:
      res.add Marker(line: la + mk.line, kind: mk.kind)
      after.add mk
  res.sort(markerLess)
  after.sort(markerLess)
  # an undo or redo of an operation that has a stash entry records what it
  # replaced even when that is nothing (the user cleared the markers meanwhile):
  # the opposite direction must bring back exactly that, not an older snapshot
  let changed = before.len > 0 and before != after
  if step > 0 and (changed or (kind != skEdit and si >= 0)):
    # remember the other direction: `before` is what it must bring back
    if si < 0:
      si = e.stashIndex(step, op)
      e.fMarkerStash.insert(MarkerStash(step: step, op: op), si)
    case kind
    of skEdit:
      e.fMarkerStash[si].undoTo = before
      e.fMarkerStash[si].hasUndo = true
      e.fMarkerStash[si].redoTo = after
      e.fMarkerStash[si].hasRedo = true
    of skUndo:
      e.fMarkerStash[si].redoTo = before
      e.fMarkerStash[si].hasRedo = true
    of skRedo:
      e.fMarkerStash[si].undoTo = before
      e.fMarkerStash[si].hasUndo = true
    if kind == skEdit and e.fMarkerStash.len >= max(e.fStashPrune, 64):
      e.pruneStash()                  # the new step is on the stack: only dead ones go
      e.fStashPrune = e.fMarkerStash.len * 2
  e.setMarkerList(res)

proc hasMarker*(e: CodeEdit, line: int, kind: MarkerKind): bool =
  for m in e.fMarkers:
    if m.line == line and m.kind == kind: return true
    if m.line > line: break

proc addMarker*(e: CodeEdit, line: int, kind = mkBookmark) =
  ## Puts an icon of `kind` in the marker column of `line` (one per kind and
  ## line).
  if line < 0 or line >= e.fModel.lineCount or e.hasMarker(line, kind): return
  let mk = Marker(line: line, kind: kind)
  let k = e.fMarkers.lowerBound(mk, markerLess)
  e.fMarkers.insert(mk, k)
  e.syncContent()
  e.invalidate()

proc removeMarker*(e: CodeEdit, line: int, kind: MarkerKind) =
  for i in 0 ..< e.fMarkers.len:
    if e.fMarkers[i].line == line and e.fMarkers[i].kind == kind:
      e.fMarkers.delete i
      e.syncContent()
      e.invalidate()
      return

proc toggleMarker*(e: CodeEdit, line: int, kind = mkBookmark): bool {.discardable.} =
  ## Adds the marker or removes it; true when it is there afterwards.
  if e.hasMarker(line, kind):
    e.removeMarker(line, kind)
    false
  else:
    e.addMarker(line, kind)
    true

proc clearMarkers*(e: CodeEdit) =
  e.fMarkers.setLen 0
  e.syncContent()
  e.invalidate()

proc clearMarkers*(e: CodeEdit, kind: MarkerKind) =
  var keep: seq[Marker]
  for m in e.fMarkers:
    if m.kind != kind: keep.add m
  e.fMarkers = keep
  e.syncContent()
  e.invalidate()

proc markerLines*(e: CodeEdit, kind: MarkerKind): seq[int] =
  result = @[]
  for m in e.fMarkers:
    if m.kind == kind: result.add m.line

proc markers*(e: CodeEdit): seq[Marker] = e.fMarkers

proc `markerColumn=`*(e: CodeEdit, v: bool) =
  e.fMarkerCol = v
  e.syncContent()
  e.invalidate()
proc markerColumn*(e: CodeEdit): bool = e.fMarkerCol

proc markerPainter*(e: CodeEdit): MarkerPainter = e.fMarkerPainter
proc `markerPainter=`*(e: CodeEdit, p: MarkerPainter) =
  e.fMarkerPainter = p
  e.invalidate()

proc nextMarker*(e: CodeEdit, kind: MarkerKind, fromLine: int, forward = true): int =
  ## The line of the next marker of `kind` after (before) `fromLine`, wrapping
  ## around; -1 when there is none.
  let ls = e.markerLines(kind)
  if ls.len == 0: return -1
  if forward:
    for l in ls:
      if l > fromLine: return l
    ls[0]
  else:
    for i in countdown(ls.high, 0):
      if ls[i] < fromLine: return ls[i]
    ls[^1]

# -------------------------------------------------------------- decorations

proc decoRange(m: CodeModel, d: Decoration): (CodePos, CodePos) =
  ## The range `d` covers, never empty: an empty one covers the character at
  ## its start (or one cell past the end of the line).
  var a = d.startPos
  var b = d.endPos
  if b < a: swap a, b
  if a == b:
    if a.line >= 0 and a.line < m.lineCount and a.col < m.lineLen(a.line):
      b = (a.line, nextBoundary(m.line(a.line), a.col))
    else: b = (a.line, a.col + 1)
  (a, b)

proc setDecorations*(e: CodeEdit, layer: string, items: seq[Decoration]) =
  ## Replaces the decorations of `layer` (each owner - diagnostics, search
  ## hits, ... - keeps its own layer); an empty `items` removes the layer.
  ## Positions are clamped to the text; decorations then follow the edits
  ## (an edit that deletes the whole range drops it).
  var v = newSeqOfCap[Decoration](items.len)
  for d0 in items:
    var d = d0
    if d.endPos < d.startPos: swap d.startPos, d.endPos
    d.startPos = e.fModel.snapPos(d.startPos)
    d.endPos = e.fModel.snapPos(d.endPos)
    v.add d
  for i in 0 ..< e.fDecos.len:
    if e.fDecos[i].layer == layer:
      if v.len == 0: e.fDecos.delete i
      else: e.fDecos[i].items = v
      e.invalidate()
      return
  if v.len > 0:
    e.fDecos.add (layer, v)
    e.invalidate()

proc clearDecorations*(e: CodeEdit, layer: string) =
  ## Removes the decorations of `layer` (the other layers stay).
  e.setDecorations(layer, @[])

proc decorations*(e: CodeEdit, layer: string): seq[Decoration] =
  ## The decorations of `layer`, where the edits since `setDecorations` moved them.
  result = @[]
  for l in e.fDecos:
    if l.layer == layer: return l.items

proc decorationsAt*(e: CodeEdit, pos: CodePos): seq[Decoration] =
  ## Every decoration, of all layers, whose range contains `pos`.
  result = @[]
  for l in e.fDecos:
    for d in l.items:
      let (a, b) = decoRange(e.fModel, d)
      if a <= pos and pos < b: result.add d

proc decosChanged(e: CodeEdit, first, oldN, newN: int) =
  ## A change that is not an edit (a load): decorations on the replaced lines
  ## are dropped, those below shift.
  if e.fDecos.len == 0: return
  let delta = newN - oldN
  var k = 0
  while k < e.fDecos.len:
    var keep: seq[Decoration]
    for d in e.fDecos[k].items:
      if d.endPos.line < first: keep.add d
      elif d.startPos.line >= first + oldN:
        var n = d
        n.startPos.line += delta
        n.endPos.line += delta
        keep.add n
    if keep.len == 0: e.fDecos.delete k
    else:
      e.fDecos[k].items = keep
      inc k

proc decosSplice(e: CodeEdit, a, b: CodePos, repl: string) =
  ## Called before [a, b) is replaced by `repl`: moves the decorations with
  ## the text. A decoration whose whole range is deleted is dropped; one cut
  ## at an end shrinks. Text inserted at the start of a range goes before it,
  ## at its end after it.
  if e.fDecos.len == 0: return
  let stop = insertionEnd(a, repl)
  proc shift(p: CodePos): CodePos =
    if p.line == b.line: (stop.line, stop.col + p.col - b.col)
    else: (p.line + stop.line - b.line, p.col)
  proc mapStart(p: CodePos): CodePos =
    if p < a: p elif b <= p: shift(p) else: stop
  proc mapEnd(p: CodePos): CodePos =
    if p <= a: p elif b <= p: shift(p) else: stop
  var k = 0
  while k < e.fDecos.len:
    var keep: seq[Decoration]
    for d in e.fDecos[k].items:
      var n = d
      if d.startPos == d.endPos:
        if a < b and a <= d.startPos and d.startPos < b: continue   # its character went
        n.startPos = mapStart(d.startPos)
        n.endPos = n.startPos
      else:
        if a < b and a <= d.startPos and d.endPos <= b: continue    # the whole range went
        n.startPos = mapStart(d.startPos)
        n.endPos = mapEnd(d.endPos)
        if not (n.startPos < n.endPos): continue
      keep.add n
    if keep.len == 0: e.fDecos.delete k
    else:
      e.fDecos[k].items = keep
      inc k

# ---------------------------------------------------------------- fold map

proc rebuildFold(e: CodeEdit) =
  if e.fFold != nil:
    e.fFold.detach()
    e.fFold = nil
  e.fStickyMap = nil                  # don't keep the detached map alive
  e.fStickyUp.setLen 0
  if not e.fFolding or e.fModel.lineCount > FoldMaxLines: return
  var kinds = e.fFoldKinds
  if not e.fFoldKindsSet:
    kinds = if e.fHl != nil and e.fHl.languageName == "nim": {fkIndent, fkMarkers}
            else: {fkBrackets, fkMarkers}
  e.fFold = newFoldMap(e.fModel, e.fHl, kinds)
  e.fFold.onChanged = proc() =
    e.syncContent()
    e.invalidate()

# ------------------------------------------------------------- model hooks

proc modelChanged(e: CodeEdit, first, oldN, newN: int) =
  e.fChanged = true
  if not e.fMultiEdit and e.fExtraCarets.len > 0:
    e.fExtraCarets.setLen 0           # an edit that is not ours: the extras are stale
  if e.fSpliced: e.fSpliced = false
  else:
    e.markersChanged(first, oldN, newN)
    e.decosChanged(first, oldN, newN)
  # widest line bookkeeping: when the widest line itself changed the figure is
  # only an upper bound until `syncContent` rescans (documents up to 200k lines)
  let m = e.fModel
  if e.fMaxLine >= first + oldN:
    e.fMaxLine += newN - oldN
  elif e.fMaxLine >= first:
    e.fMaxStale = true
  if e.fWrap != nil:
    e.fWrap.splice(first, oldN, newN)
    e.countRows(first, first + newN - 1)
  let before = e.fMaxCells
  for i in first ..< min(first + newN, m.lineCount): e.noteWidth(i)
  if e.fMaxCells > before: e.fMaxStale = false     # wider than every line there was
  e.fBrCache.valid = false

proc selectionChanged(e: CodeEdit) =
  e.fEmptyHit = ((-1, -1), -1)
  if e.fFold != nil:
    let c = e.fModel.caret
    if e.fFold.isHidden(c.line): e.fFold.expandTo(c.line)

# -------------------------------------------------------------- properties

proc model*(e: CodeEdit): CodeModel = e.fModel
proc highlighter*(e: CodeEdit): Highlighter = e.fHl

proc setSyntaxStyles*(e: CodeEdit, styles: SyntaxStyles) =
  ## Overrides the theme's token colours/styles until `clearSyntaxStyles`.
  e.fCustomStyles = styles
  e.fHasCustomStyles = true
  e.fStylesInit = false
  e.refreshStyles()
  e.invalidate()

proc clearSyntaxStyles*(e: CodeEdit) =
  ## Back to `syntaxStylesFor(theme)`.
  e.fHasCustomStyles = false
  e.fStylesInit = false
  e.refreshStyles()
  e.invalidate()

proc hasCustomSyntaxStyles*(e: CodeEdit): bool = e.fHasCustomStyles

proc syntaxStyles*(e: CodeEdit): SyntaxStyles =
  e.refreshStyles()
  e.fStyles
proc foldMap*(e: CodeEdit): FoldMap = e.fFold

proc `highlighter=`*(e: CodeEdit, h: Highlighter) =
  ## Sets the language (nil: plain text). The highlighter is attached to the
  ## editor's model; do not share one between editors.
  if h == e.fHl: return
  if e.fHl != nil: e.fHl.detach()
  e.fHl = h
  if h != nil: h.attach(e.fModel)
  e.rebuildFold()
  e.fBrCache.valid = false
  e.ensureWarm()
  e.syncContent()
  e.invalidate()

proc language*(e: CodeEdit): string =
  if e.fHl == nil: "text" else: e.fHl.languageName

proc builtinHighlighter(name: string): Highlighter =
  case name
  of "nim": result = newNimHighlighter()
  of "json": result = newJsonHighlighter()
  of "xml", "html": result = newMarkupHighlighter(html = name == "html")
  of "css": result = newCssHighlighter()
  of "markdown": result = newMarkdownHighlighter()
  else: result = nil

proc `language=`*(e: CodeEdit, name: string) =
  ## Select Nim, JSON, XML, HTML, CSS or Markdown. Unknown names select plain text.
  e.highlighter = builtinHighlighter(name.toLowerAscii())

proc guessHighlighter*(path: string): Highlighter =
  ## Create a lexer for the file extension, or nil for plain text.
  result = builtinHighlighter(languageForFile(path))

proc autoHighlighter*(e: CodeEdit): bool = e.fAutoHl
proc `autoHighlighter=`*(e: CodeEdit, v: bool) = e.fAutoHl = v

proc text*(e: CodeEdit): string = e.fModel.text
proc `text=`*(e: CodeEdit, v: string) =
  ## Replaces everything: clears the undo history, the markers and the
  ## decorations and scrolls to the top. Works when `readOnly`.
  e.endHover()
  e.hideCompletion()
  e.stopDrag()
  e.setComposition("")
  e.fModel.setText(v)
  e.fExtraCarets.setLen 0
  e.fMarkers.setLen 0
  e.fDecos.setLen 0
  e.rebuildFold()
  e.fMaxStale = true
  e.rescanMax()
  e.fDesiredX = -1
  e.fLastCaret = (-1, -1)
  e.scrollTo(0, 0)
  e.ensureWarm()
  e.touched(follow = false)

proc lineCount*(e: CodeEdit): int = e.fModel.lineCount
proc lineAt*(e: CodeEdit, i: int): string = e.fModel.line(i)
proc readOnly*(e: CodeEdit): bool = e.fModel.readOnly
proc `readOnly=`*(e: CodeEdit, v: bool) =
  e.fModel.readOnly = v
  if v: e.hideCompletion()
  e.updateIme()
  e.invalidate()
proc modified*(e: CodeEdit): bool = e.fModel.modified
proc markSaved*(e: CodeEdit) =
  ## Declares the current text saved (`modified` becomes false).
  e.fModel.markSaved()
  e.touched(follow = false)
proc `modified=`*(e: CodeEdit, v: bool) =
  ## `false` declares the text saved (`markSaved`); `true` flags it as modified
  ## (it stays so until saved or marked saved). `onModifiedChanged` fires when
  ## the value changes.
  e.fModel.modified = v
  e.touched(follow = false)
proc canUndo*(e: CodeEdit): bool = e.fModel.canUndo
proc canRedo*(e: CodeEdit): bool = e.fModel.canRedo
proc hasSelection*(e: CodeEdit): bool = e.fModel.hasSelection
proc selectedText*(e: CodeEdit): string = e.fModel.selectedText

proc fileName*(e: CodeEdit): string = e.fFileName
proc `fileName=`*(e: CodeEdit, v: string) =
  ## Remembers the name (the editor does not touch the file); with
  ## `autoHighlighter` the language follows the extension.
  e.fFileName = v
  if e.fAutoHl and v.len > 0:
    let h = guessHighlighter(v)
    if (h == nil) != (e.fHl == nil) or (h != nil and h.languageName != e.language):
      e.highlighter = h

proc encoding*(e: CodeEdit): TextEncoding = e.fModel.encoding
proc `encoding=`*(e: CodeEdit, v: TextEncoding) =
  ## Changes the encoding used by `saveToFile` / `saveCopyTo`. The text is not
  ## changed and `modified` becomes true. `hasBom` is set for UTF-16 (which
  ## needs the mark to be recognized) and cleared otherwise.
  e.fModel.setEncoding(v)
  e.touched(follow = false)
proc lineEnding*(e: CodeEdit): LineEnding = e.fModel.lineEnding
proc `lineEnding=`*(e: CodeEdit, v: LineEnding) =
  e.fModel.setLineEnding(v)
  e.touched(follow = false)
proc ensureTrailingNewline*(e: CodeEdit): bool = e.fEnsureNewline
proc `ensureTrailingNewline=`*(e: CodeEdit, v: bool) = e.fEnsureNewline = v

proc tabWidth*(e: CodeEdit): int = e.fModel.tabWidth
proc `tabWidth=`*(e: CodeEdit, v: int) =
  e.fModel.tabWidth = v
  e.fMaxStale = true
  if e.fFold != nil: e.fFold.invalidateAll()
  e.syncContent()
  e.invalidate()
proc insertSpaces*(e: CodeEdit): bool = e.fInsertSpaces
proc `insertSpaces=`*(e: CodeEdit, v: bool) = e.fInsertSpaces = v
proc showWhitespace*(e: CodeEdit): bool = e.fShowWs
proc `showWhitespace=`*(e: CodeEdit, v: bool) =
  e.fShowWs = v
  e.invalidate()
proc showLineNumbers*(e: CodeEdit): bool = e.fShowNums
proc `showLineNumbers=`*(e: CodeEdit, v: bool) =
  e.fShowNums = v
  e.syncContent()
  e.invalidate()
func wordWrap*(e: CodeEdit): bool = e.fWrap != nil
proc `wordWrap=`*(e: CodeEdit, v: bool) =
  ## Lines too long for the view go on in further rows, indented like the line,
  ## instead of scrolling horizontally. They break after a blank where there
  ## is one. Up, Down, Home and End then go by rows; the text is not changed.
  if v == e.wordWrap: return
  e.refreshMetrics()
  let row = e.scrollRow
  let top = e.rowSpan(row)
  let dy = e.scrollPosY - float64(PadY) - float64(row) * float64(e.fRowH)
  e.fDesiredX = -1
  e.fWrapKey = default(WrapKey)
  e.fWrapFold = (nil, 0)
  e.forgetBreaks()
  if v:
    e.fWrap = newWrapMap(e.fModel.lineCount)
    e.fWrapTop = (e.scrollPosY > 0, top.line, 0, dy)
    e.syncContent()
  else:
    e.fWrap = nil
    e.fWrapTop.active = false
    e.fMaxStale = true
    e.syncContent()
    e.scrollTo(0, float64(PadY) + float64(e.lineRow(top.line)) * float64(e.rowH) + dy)
  e.updateIme()
  e.invalidate()

proc rowsOfLine*(e: CodeEdit, line: int): int =
  ## How many rows `line` takes: 1, or more with `wordWrap`.
  if e.fWrap == nil: return 1
  e.syncWrap()
  e.fWrap.rowsOf(clamp(line, 0, e.fModel.lineCount - 1))

func showMinimap*(e: CodeEdit): bool = e.fShowMinimap
proc `showMinimap=`*(e: CodeEdit, v: bool) =
  ## A compact overview of the whole text at the right edge (a sliding window
  ## on long files) with the visible part marked; click or drag to scroll.
  ## Off by default.
  if v == e.fShowMinimap: return
  e.fShowMinimap = v
  if not v: e.stopDrag()
  e.syncContent()
  e.invalidate()
func stickyScroll*(e: CodeEdit): bool = e.fStickyScroll
proc `stickyScroll=`*(e: CodeEdit, v: bool) =
  ## Keeps the headers of the enclosing blocks pinned at the top of the view
  ## (needs `folding`). Off by default.
  if v == e.fStickyScroll: return
  e.fStickyScroll = v
  e.invalidate()

func stickyMaxLines*(e: CodeEdit): int = e.fStickyMax
proc `stickyMaxLines=`*(e: CodeEdit, v: int) =
  ## The most rows `stickyScroll` pins (default 5); the outermost are kept.
  let n = max(v, 0)
  if n == e.fStickyMax: return
  e.fStickyMax = n
  e.invalidate()

proc showIndentGuides*(e: CodeEdit): bool = e.fShowGuides
proc `showIndentGuides=`*(e: CodeEdit, v: bool) =
  e.fShowGuides = v
  e.invalidate()
proc highlightCurrentLine*(e: CodeEdit): bool = e.fHiLine
proc `highlightCurrentLine=`*(e: CodeEdit, v: bool) =
  e.fHiLine = v
  e.invalidate()
proc highlightBrackets*(e: CodeEdit): bool = e.fHiBrackets
proc `highlightBrackets=`*(e: CodeEdit, v: bool) =
  e.fHiBrackets = v
  e.invalidate()
proc folding*(e: CodeEdit): bool = e.fFolding
proc `folding=`*(e: CodeEdit, v: bool) =
  ## Shows the fold column and allows folding (default true).
  e.fFolding = v
  e.rebuildFold()
  e.syncContent()
  e.invalidate()
proc foldKinds*(e: CodeEdit): set[FoldKind] =
  if e.fFold != nil: e.fFold.kinds else: e.fFoldKinds
proc `foldKinds=`*(e: CodeEdit, k: set[FoldKind]) =
  e.fFoldKinds = k
  e.fFoldKindsSet = true
  e.rebuildFold()
  e.syncContent()
  e.invalidate()
proc overwrite*(e: CodeEdit): bool = e.fOverwrite
proc `overwrite=`*(e: CodeEdit, v: bool) =
  if v == e.fOverwrite: return
  e.fOverwrite = v
  e.resetBlink()
  e.invalidate()
  if e.onOverwriteChange != nil: e.onOverwriteChange(e)

proc lineComment*(e: CodeEdit): string =
  ## The prefix of "toggle comment": `lineComment=` if set, else the
  ## highlighter's `commentToken`.
  if e.fLineCommentSet: e.fLineComment
  elif e.fHl != nil: e.fHl.commentToken
  else: ""
proc `lineComment=`*(e: CodeEdit, v: string) =
  e.fLineComment = v
  e.fLineCommentSet = true

proc indentAfter*(e: CodeEdit): string =
  ## Characters that make Enter indent one more level when they end a line.
  if e.fIndentAfterSet: e.fIndentAfter
  elif e.fHl != nil and e.fHl.languageName == "nim": ":=([{"
  else: "([{"
proc `indentAfter=`*(e: CodeEdit, v: string) =
  e.fIndentAfter = v
  e.fIndentAfterSet = true

proc caretPos*(e: CodeEdit): CodePos = e.fModel.caret
proc caretLine*(e: CodeEdit): int = e.fModel.caret.line
proc caretCol*(e: CodeEdit): int = e.fModel.caret.col
proc selection*(e: CodeEdit): Selection = e.fModel.selection

proc topLine*(e: CodeEdit): int =
  ## The first document line in view.
  e.rowLine(max(int(floor((e.scrollPosY - float64(PadY)) / float64(e.rowH))), 0))
proc visibleRowCount*(e: CodeEdit): int =
  ## Rows (folded lines count once) that fit the viewport, rounded up.
  int(ceil(e.viewport.h / e.rowH))
proc rowHeight*(e: CodeEdit): float32 = e.rowH
proc charWidth*(e: CodeEdit): float32 = e.adv
proc gutterWidth*(e: CodeEdit): float32 = e.gutterW
  ## Width of the gutter: `markerWidth + numbersWidth + foldWidth`.
proc markerWidth*(e: CodeEdit): float32 = e.markerW
proc numbersWidth*(e: CodeEdit): float32 = e.numbersW
proc foldWidth*(e: CodeEdit): float32 = e.foldW
proc caretVisible*(e: CodeEdit): bool =
  let h = e.host
  e.caretOn and e.focused and e.isEnabled and
    not (h of UiRoot and UiRoot(h).windowInactive)
proc isComposing*(e: CodeEdit): bool = e.compActive
proc compositionText*(e: CodeEdit): string = e.composition
proc approximateHighlight*(e: CodeEdit): bool = e.fApprox
  ## True when the last paint used the approximate lexer (huge file, far jump).

proc textPosAt(e: CodeEdit, x, y: float32): CodePos =
  ## The position of the text at client (x, y), pinned rows not considered.
  let sp = e.rowSpan(e.rowAtY(y))
  (sp.line, e.colAtX(e.fModel.line(sp.line), sp, x - e.textX0))

proc posAtPoint*(e: CodeEdit, x, y: float32): CodePos =
  ## The caret position a click at client (x, y) would give (on a pinned
  ## sticky row: in that header line).
  let k = e.stickyRowAt(x, y)
  if k < 0: return e.textPosAt(x, y)
  let line = e.stickyHeaders[k]
  (line, e.colAtX(e.fModel.line(line), e.lineSpan(line, 0), x - e.textX0))

proc pointOfPos*(e: CodeEdit, p: CodePos): PointF =
  ## Client coordinates of the top-left of the character at `p` (hidden
  ## lines map to their header's row).
  let pos = e.fModel.snapPos(p)
  pointF(e.textX0 + e.xOfPos(pos), e.rowTop(e.posRow(pos)))

# ----------------------------------------------------------------- scrolling

proc ensureVisible*(e: CodeEdit, line: int, col = 0, center = false) =
  ## Expands the folds hiding `line` and scrolls so that (line, col) is in
  ## view (`center` puts its row in the middle of the view when it was not
  ## visible).
  let l = clamp(line, 0, e.fModel.lineCount - 1)
  if e.fFold != nil: e.fFold.expandTo(l)
  e.syncContent()
  let at: CodePos = (l, min(col, e.fModel.lineLen(l)))
  let row = e.posRow(at)
  let rh = float64(e.rowH)
  let top = float64(PadY) + float64(row) * rh
  let vp = e.viewport
  let wasVisible = top >= e.scrollPosY and top + rh <= e.scrollPosY + float64(vp.h)
  if center and not wasVisible:
    e.scrollTo(e.scrollPosX, top + rh / 2 - float64(vp.h) / 2)
  else:
    e.scrollIntoView(0, (if row == 0: 0.0 else: top), 1, rh + (if row == 0: top else: 0.0))
  let x = e.xOfPos(at)
  let m = min(24'f32, max(vp.w / 4, 1))
  e.scrollIntoView(float64(PadX + x - m), top, float64(2 * m + 1 + e.gutterW + e.minimapWidth), rh)
  e.stickyClear(row)
  e.invalidate()

# ------------------------------------------------------------- multi-cursor

func extraCaretCount*(e: CodeEdit): int =
  ## The number of secondary carets (0: a single caret).
  e.fExtraCarets.len

func hasMultipleCarets*(e: CodeEdit): bool = e.fExtraCarets.len > 0

func extraCarets*(e: CodeEdit): seq[ExtraCaret] =
  ## The secondary carets in document order (the primary caret is `caretPos`).
  e.fExtraCarets

proc clearExtraCarets*(e: CodeEdit) =
  ## Collapses to the primary caret.
  if e.fExtraCarets.len == 0: return
  e.fExtraCarets.setLen 0
  if e.fModel.selections.len > 1: e.fModel.setSelection(e.fModel.selection)
  e.invalidate()

proc allCarets(e: CodeEdit): seq[Selection] =
  ## The primary selection first, then the extras.
  result = @[e.fModel.selection]
  for x in e.fExtraCarets: result.add sel(x.anchor, x.pos)

proc normalizeCarets(list: seq[Selection], primary: int): (seq[Selection], int) =
  ## `list` in document order, overlapping or coinciding selections merged;
  ## also the index of the one holding `list[primary]`.
  var idx = newSeq[int](list.len)
  for i in 0 ..< idx.len: idx[i] = i
  idx.sort(proc(x, y: int): int =
    result = cmp(list[x].startPos, list[y].startPos)
    if result == 0: result = cmp(list[x].endPos, list[y].endPos))
  var res: seq[Selection]
  var pri = 0
  for k in idx:
    let s = list[k]
    if res.len > 0 and (s.startPos < res[^1].endPos or s.startPos == res[^1].startPos):
      let prev = res[^1]
      let lo = prev.startPos
      let hi = max(prev.endPos, s.endPos)
      let fwd = if k == primary: s.anchor <= s.caret else: prev.anchor <= prev.caret
      res[^1] = if fwd: sel(lo, hi) else: sel(hi, lo)
      if k == primary: pri = res.high
    else:
      res.add s
      if k == primary: pri = res.high
  (res, pri)

proc applyCarets(e: CodeEdit, list: seq[Selection], primary: int) =
  ## Makes `list[primary]` the primary selection and the rest the extras
  ## (merged, in document order).
  if list.len == 0: return
  let (res, pri) = normalizeCarets(list, primary)
  e.fExtraCarets.setLen 0
  for i, s in res:
    if i != pri: e.fExtraCarets.add ExtraCaret(pos: s.caret, anchor: s.anchor)
  e.fModel.setSelection(res[pri])

proc mapCarets(e: CodeEdit, f: proc(s: Selection, primary: bool): Selection {.closure.}) =
  ## Replaces every selection (the primary one first) by `f` of it; carets
  ## that collide merge.
  var l = e.allCarets
  for i in 0 ..< l.len: l[i] = f(l[i], i == 0)
  e.applyCarets(l, 0)

proc addCaret*(e: CodeEdit, pos: CodePos, anchor = pos) =
  ## Adds a secondary caret at `pos` (with the selection `anchor` .. `pos`).
  ## A caret that overlaps an existing one merges with it, so the carets
  ## stay distinct.
  let m = e.fModel
  var l = e.allCarets
  let p = m.snapPos(pos)
  if e.fFold != nil: e.fFold.expandTo(p.line)
  l.add sel(m.snapPos(anchor), p)
  e.fDesiredX = -1
  e.applyCarets(l, 0)
  e.touched(follow = false)

proc setExtraCarets*(e: CodeEdit, carets: openArray[ExtraCaret]) =
  ## Replaces all secondary carets by `carets` (the primary caret stays). The
  ## positions are snapped to the document and the carets that overlap each
  ## other or the primary one merge; this is done once for the whole list and
  ## the selection is announced once, so restoring thousands of selections costs
  ## one pass, not one per caret as with `addCaret`. An empty list is
  ## `clearExtraCarets`.
  if carets.len == 0:
    e.clearExtraCarets()
    return
  let m = e.fModel
  var l = newSeqOfCap[Selection](carets.len + 1)
  l.add m.selection
  var lastExpanded = -1
  for c in carets:
    let p = m.snapPos(c.pos)
    if e.fFold != nil and p.line != lastExpanded:
      e.fFold.expandTo(p.line)
      lastExpanded = p.line
    l.add sel(m.snapPos(c.anchor), p)
  e.fDesiredX = -1
  e.applyCarets(l, 0)
  e.touched(follow = false)

proc selectNextOccurrence*(e: CodeEdit): bool {.discardable.} =
  ## Ctrl+D. Without a selection it selects the word under the caret; with
  ## one it adds the next occurrence of the selected text (searching on
  ## from the primary selection and wrapping around the document) that no
  ## caret covers yet as a secondary selection. False when there is nothing
  ## to select or no further occurrence.
  let m = e.fModel
  let s = m.selection
  if s.isEmpty:
    let c = m.snapPos(s.caret)
    let (a, b) = identRangeIn(m.line(c.line), c.col)
    if a == b: return false
    e.fDesiredX = -1
    m.setSelection(sel((c.line, a), (c.line, b)))
    e.touched()
    return true
  let parts = m.selectedText.split('\n')
  let carets = e.allCarets
  let nl = m.lineCount
  let start = s.endPos
  var hitA, hitB: CodePos
  var found = false
  for step in 0 .. nl:
    let li = (start.line + step) mod nl
    var col = if step == 0: start.col else: 0
    while not found:
      let ln = m.line(li)
      var hit = -1
      var hb: CodePos
      if col > ln.len: break
      if parts.len == 1:
        hit = ln.find(parts[0], col)
        hb = (li, hit + parts[0].len)
      else:
        let at = ln.len - parts[0].len
        if at >= col and ln.endsWith(parts[0]) and li + parts.high < nl:
          var ok = m.line(li + parts.high).startsWith(parts[^1])
          for k in 1 ..< parts.high:
            if m.line(li + k) != parts[k]: ok = false
          if ok:
            hit = at
            hb = (li + parts.high, parts[^1].len)
      if hit < 0: break
      let ha: CodePos = (li, hit)
      var covered = false
      for c in carets:
        if not c.isEmpty and c.startPos < hb and ha < c.endPos:
          covered = true
          break
      if not covered:
        hitA = ha
        hitB = hb
        found = true
      else:
        col = hit + 1
    if found: break
  if not found: return false
  var l = carets
  l.add sel(hitA, hitB)
  e.fDesiredX = -1
  e.applyCarets(l, 0)
  e.ensureVisible(hitB.line, hitB.col)
  e.touched(follow = false)
  true

proc splitSelectionIntoLines*(e: CodeEdit): bool {.discardable.} =
  ## Shift+Ctrl+L. A selection over several lines becomes one caret at the
  ## end of the selected part of each line (the primary one on the last line;
  ## a last line the selection only enters at column 0 gets none). False when
  ## the selection lies within one line.
  let m = e.fModel
  let s = m.selection
  if s.startPos.line == s.endPos.line: return false
  let a = s.startPos
  let b = s.endPos
  let lastLine = if b.col == 0: b.line - 1 else: b.line
  var l: seq[Selection]
  for ln in a.line .. lastLine:
    let col = if ln == b.line: b.col else: m.lineLen(ln)
    l.add sel((ln, col))
  for x in e.fExtraCarets: l.add sel(x.anchor, x.pos)
  e.fDesiredX = -1
  e.applyCarets(l, lastLine - a.line)
  e.touched()
  true

proc gotoLine*(e: CodeEdit, line: int, col = 0) =
  ## Puts the caret at (line, col), both zero based and clamped, expanding
  ## folds and scrolling the line into view.
  let l = clamp(line, 0, e.fModel.lineCount - 1)
  if e.fFold != nil: e.fFold.expandTo(l)
  e.clearExtraCarets()
  e.fModel.setCaret((l, col))
  e.fDesiredX = -1
  e.ensureVisible(l, col, center = true)     # before `touched`, which would scroll minimally
  e.touched(follow = false)

proc `caretPos=`*(e: CodeEdit, p: CodePos) =
  e.fDesiredX = -1
  e.clearExtraCarets()
  if e.fFold != nil: e.fFold.expandTo(clamp(p.line, 0, e.fModel.lineCount - 1))
  e.fModel.setCaret(p)
  e.touched()

proc `selection=`*(e: CodeEdit, s: Selection) =
  e.fDesiredX = -1
  e.clearExtraCarets()
  e.fModel.setSelection(s)
  e.touched()

proc select*(e: CodeEdit, a, b: CodePos) =
  ## Selects from `a` (anchor) to `b` (caret).
  e.selection = sel(a, b)

proc replaceRange*(e: CodeEdit, a, b: CodePos, text: string,
                   keepSelection = false): bool {.discardable.} =
  ## Replaces the text from `a` up to `b` (either order; positions are
  ## clamped) with `text`, the way the user's own edit would: one undo step
  ## (inside `beginUndoGroup` it joins the group), the view repaints and
  ## `onChange` fires. By default the caret ends after the inserted text; with
  ## `keepSelection` the selection stays where it was (adjusted to the new
  ## text). False when read-only or when the text does not change.
  e.fDesiredX = -1
  if not keepSelection:
    result = e.fModel.replace(a, b, text)
  else:
    var a = e.fModel.snapPos(a)
    var b = e.fModel.snapPos(b)
    if b < a: swap a, b
    let before = e.fModel.selection
    # carry the selection along: positions after the edit shift with it,
    # positions inside the replaced range go to the end of the new text
    let stop = insertionEnd(a, text)
    proc carry(p: CodePos): CodePos =
      if p <= a: p
      elif p < b: stop
      elif p.line == b.line: (stop.line, stop.col + p.col - b.col)
      else: (p.line + stop.line - b.line, p.col)
    result = e.fModel.edit(a, b, text, ekOther,
                           sel(carry(before.anchor), carry(before.caret)))
  e.touched(follow = not keepSelection)

proc insertAt*(e: CodeEdit, p: CodePos, text: string,
               keepSelection = false): bool {.discardable.} =
  ## `replaceRange(p, p, text)`.
  e.replaceRange(p, p, text, keepSelection)

proc beginUndoGroup*(e: CodeEdit) =
  ## Every edit until the matching `endUndoGroup` becomes one undo step
  ## (groups nest).
  e.fModel.beginGroup()

proc endUndoGroup*(e: CodeEdit) =
  e.fModel.endGroup()
  e.touched(follow = false)

proc selectAll*(e: CodeEdit) =
  e.clearExtraCarets()
  e.fModel.selectAll()
  e.fDesiredX = -1
  e.touched()

# ------------------------------------------------------------------- commands

proc indentUnit(e: CodeEdit): string = indentUnit(e.fInsertSpaces, e.fModel.tabWidth)

proc restoreCarets(e: CodeEdit) =
  ## After undo / redo: the step's selections are the carets again.
  let l = e.fModel.selections
  e.fExtraCarets.setLen 0
  for i in 1 ..< l.len: e.fExtraCarets.add ExtraCaret(pos: l[i].caret, anchor: l[i].anchor)

proc undo*(e: CodeEdit): bool {.discardable.} =
  e.hideCompletion()
  result = e.fModel.undo()
  if result: e.restoreCarets()
  e.fDesiredX = -1
  e.touched()

proc redo*(e: CodeEdit): bool {.discardable.} =
  e.hideCompletion()
  result = e.fModel.redo()
  if result: e.restoreCarets()
  e.fDesiredX = -1
  e.touched()

func inChord*(e: CodeEdit): bool =
  ## True while waiting for the second key of a Ctrl+K chord.
  e.fChord

proc cancelChord*(e: CodeEdit) =
  ## Forgets a pending Ctrl+K chord. A host that consumes the second key itself
  ## (so `doKeyDown` never sees it) calls this, or the next Ctrl+key would be
  ## taken as the chord's second key.
  e.fChord = false

# ------------------------------------------------------ multi-caret editing

type CaretEdit = tuple[a, b: CodePos, text: string, caret: CodePos]
  ## One caret's edit: [a, b) becomes `text`, the caret then sits at `caret`
  ## (in the text as it is right after this edit).

proc carryPos(p, b, stop: CodePos): CodePos =
  ## Where `p` (at or after `b`) lies once the text up to `b` was replaced by
  ## text ending at `stop`.
  if p.line == b.line: (stop.line, stop.col + p.col - b.col)
  else: (p.line + stop.line - b.line, p.col)

proc multiEdit(e: CodeEdit, plan: proc(s: Selection, rank: int): CaretEdit {.closure.}) =
  ## One edit per caret (primary and extras), `plan` says which; all of them
  ## are one undo step. They are applied from the bottom up so that the
  ## positions of the ones above stay valid; the carets end up collapsed
  ## after their edit (merged if they meet).
  let m = e.fModel
  if m.readOnly: return
  let (cs, pri) = normalizeCarets(e.allCarets, 0)
  let n = cs.len
  var plans = newSeq[CaretEdit](n)
  for i in 0 ..< n: plans[i] = plan(cs[i], i)
  # Prevent overlapping delete ranges (e.g. Ctrl+Backspace or soft-tab Backspace
  # from two close carets) from deleting shifted text below.
  for i in 1 ..< n:
    if plans[i].a < plans[i - 1].b:
      plans[i].a = plans[i - 1].b
      if plans[i].b < plans[i].a: plans[i].b = plans[i].a
      if plans[i].caret < plans[i].a: plans[i].caret = plans[i].a
  var ms = @[cs[pri]]                    # an undo step restores them all
  for i in 0 ..< n:
    if i != pri: ms.add cs[i]
  e.fDesiredX = -1
  m.setSelections(ms)
  e.fMultiEdit = true
  e.beginUndoGroup()
  try:
    var landed = newSeq[CodePos](n)
    for i in countdown(n - 1, 0):
      let p = plans[i]
      landed[i] = p.caret
      if m.replaceInGroup(p.a, p.b, p.text):
        let stop = insertionEnd(p.a, p.text)
        for j in i + 1 ..< n: landed[j] = carryPos(landed[j], p.b, stop)
    var res = newSeq[Selection](n)
    for i in 0 ..< n: res[i] = sel(landed[i])
    let (nr, np) = normalizeCarets(res, pri)
    var fin = @[nr[np]]
    for i in 0 ..< nr.len:
      if i != np: fin.add nr[i]
    m.setSelections(fin)
    e.fExtraCarets.setLen 0
    for i in 1 ..< fin.len:
      e.fExtraCarets.add ExtraCaret(pos: fin[i].caret, anchor: fin[i].anchor)
  finally:
    e.fMultiEdit = false
    e.endUndoGroup()

proc multiType(e: CodeEdit, t: string) =
  e.multiEdit(proc(s: Selection, rank: int): CaretEdit =
    (s.startPos, s.endPos, t, insertionEnd(s.startPos, t)))

proc multiNewline(e: CodeEdit) =
  let m = e.fModel
  e.multiEdit(proc(s: Selection, rank: int): CaretEdit =
    let start = s.startPos
    let ni = newlineInsert(m, e.fHl, start, e.indentUnit, e.indentAfter)
    let caret = if ni.text.len != ni.caretOffset: (start.line + 1, ni.caretOffset - 1)
                else: insertionEnd(start, ni.text)
    (start, s.endPos, ni.text, caret))

proc multiTab(e: CodeEdit) =
  let m = e.fModel
  e.multiEdit(proc(s: Selection, rank: int): CaretEdit =
    let st = s.startPos
    let t = if e.fInsertSpaces:
              let v = visualCol(m.line(st.line), st.col, m.tabWidth)
              ' '.repeat(m.tabWidth - v mod m.tabWidth)
            else: "\t"
    (st, s.endPos, t, insertionEnd(st, t)))

proc backFrom(e: CodeEdit, c: CodePos, word: bool): CodePos =
  ## Where Backspace at `c` (no selection) starts deleting; `c` when it can't.
  let m = e.fModel
  if c.col > 0:
    let ln = m.line(c.line)
    if not word and e.fInsertSpaces:
      var spaces = true
      for i in 0 ..< c.col:
        if ln[i] != ' ':
          spaces = false
          break
      if spaces:
        var n = c.col mod m.tabWidth
        if n == 0: n = m.tabWidth
        return (c.line, c.col - min(n, c.col))
    (c.line, if word: wordLeftIn(ln, c.col) else: prevCluster(ln, c.col))
  elif c.line > 0: (c.line - 1, m.lineLen(c.line - 1))
  else: c

proc forwardFrom(e: CodeEdit, c: CodePos, word: bool): CodePos =
  ## Where Delete at `c` (no selection) stops deleting; `c` when it can't.
  let m = e.fModel
  if c.col < m.lineLen(c.line):
    let ln = m.line(c.line)
    (c.line, if word: wordRightIn(ln, c.col) else: nextCluster(ln, c.col))
  elif c.line < m.lineCount - 1: (c.line + 1, 0)
  else: c

proc multiBackspace(e: CodeEdit, word: bool) =
  e.multiEdit(proc(s: Selection, rank: int): CaretEdit =
    if not s.isEmpty: (s.startPos, s.endPos, "", s.startPos)
    else:
      let a = e.backFrom(s.caret, word)
      (a, s.caret, "", a))

proc multiDelete(e: CodeEdit, word: bool) =
  e.multiEdit(proc(s: Selection, rank: int): CaretEdit =
    if not s.isEmpty: (s.startPos, s.endPos, "", s.startPos)
    else: (s.caret, e.forwardFrom(s.caret, word), "", s.caret))

proc multiTexts(e: CodeEdit): seq[string] =
  ## The selected text of every caret that has a selection, top to bottom.
  result = @[]
  let (cs, _) = normalizeCarets(e.allCarets, 0)
  for s in cs:
    if not s.isEmpty: result.add e.fModel.textBetween(s.startPos, s.endPos)

proc multiCopy(e: CodeEdit): bool =
  ## Copies the selections joined by newlines; false when none has one.
  let t = e.multiTexts
  if t.len == 0: return false
  e.fLineClip = ""
  editClipboardSet(t.join("\n"))
  true

proc multiCut(e: CodeEdit): bool =
  if not e.multiCopy(): return false
  e.multiEdit(proc(s: Selection, rank: int): CaretEdit =
    (s.startPos, s.endPos, "", s.startPos))
  true

proc multiPaste(e: CodeEdit, clip: string) =
  ## A clipboard with as many lines as there are carets gives each caret one
  ## line; otherwise every caret gets the whole text.
  let s = clip.replace("\r\n", "\n")
  let lines = s.split('\n')
  let each = lines.len == e.fExtraCarets.len + 1
  e.multiEdit(proc(sl: Selection, rank: int): CaretEdit =
    let t = if each: lines[rank] else: s
    (sl.startPos, sl.endPos, t, insertionEnd(sl.startPos, t)))


proc blockEnd(e: CodeEdit, first, last: int): int =
  # Whole-line commands must include the same hidden rows as Cut.
  result = last
  for ln in first .. last:
    if e.isCollapsed(ln): result = max(result, e.fFold.foldEnd(ln))

proc copyToClipboard*(e: CodeEdit) =
  ## Copies the selection, or the whole line including collapsed rows. With
  ## several carets: their selections, one per line.
  if e.fExtraCarets.len > 0 and e.multiCopy(): return
  let m = e.fModel
  if m.hasSelection:
    e.fLineClip = ""
    editClipboardSet(m.selectedText)
  else:
    let first = m.caret.line
    let last = e.blockEnd(first, first)
    e.fLineClip = m.textBetween((first, 0), (last, m.lineLen(last))) & "\n"
    editClipboardSet(e.fLineClip)

proc deleteLine*(e: CodeEdit) =
  ## Deletes the selected lines (the caret line without a selection) and the
  ## markers on them.
  let (f, l) = selectedLines(e.fModel)
  let last = e.blockEnd(f, l)
  if deleteLines(e.fModel, f, last):
    e.fDesiredX = -1
    e.touched()

proc cutToClipboard*(e: CodeEdit) =
  if e.readOnly: return
  if e.fExtraCarets.len > 0 and e.multiCut():
    e.touched()
    return
  let m = e.fModel
  if m.hasSelection:
    e.fLineClip = ""
    editClipboardSet(m.selectedText)
    discard m.deleteSelection()
    e.fDesiredX = -1
    e.touched()
  else:
    e.copyToClipboard()
    e.deleteLine()

proc deleteSelection*(e: CodeEdit): bool {.discardable.} =
  ## Deletes the selected text (that of every caret) as one undo step and leaves
  ## the clipboard alone. False when nothing is selected or the text is read-only.
  if e.readOnly: return false
  if e.fExtraCarets.len > 0:
    if e.multiTexts.len == 0: return false
    e.multiEdit(proc(s: Selection, rank: int): CaretEdit =
      (s.startPos, s.endPos, "", s.startPos))
  elif not e.fModel.deleteSelection(): return false
  e.fDesiredX = -1
  e.touched()
  true

proc pasteText*(e: CodeEdit, s: string) =
  ## Inserts `s` the way Paste does, as one undo step, without the clipboard.
  if e.readOnly or s.len == 0: return
  if e.fExtraCarets.len > 0:
    e.multiPaste(s)
    e.touched()
    return
  let m = e.fModel
  e.fDesiredX = -1
  if s == e.fLineClip and not m.hasSelection:
    # a line copied without selection pastes as a whole line above the caret
    let c = m.caret
    m.withGroup:
      discard m.replaceInGroup((c.line, 0), (c.line, 0), s)
      m.setCaret((c.line + s.count('\n'), c.col))
  else:
    discard m.typeText(s)
  e.touched()

proc pasteFromClipboard*(e: CodeEdit) =
  if e.readOnly: return
  e.pasteText(editClipboardGet())

proc indent*(e: CodeEdit) =
  ## Indents the selected lines (the caret line without a selection).
  let (f, l) = selectedLines(e.fModel)
  if indentLines(e.fModel, f, l, e.indentUnit):
    e.touched()

proc outdent*(e: CodeEdit) =
  let (f, l) = selectedLines(e.fModel)
  if outdentLines(e.fModel, f, l, e.fModel.tabWidth):
    e.touched()

proc commentSelection(e: CodeEdit, mode: CommentMode) =
  let (f, l) = selectedLines(e.fModel)
  if commentLines(e.fModel, f, l, e.lineComment, mode):
    e.touched()

proc toggleComment*(e: CodeEdit) =
  ## Comments or uncomments the selected lines with `lineComment`.
  e.commentSelection(cmToggle)

proc duplicateLine*(e: CodeEdit) =
  let (f, l) = selectedLines(e.fModel)
  let last = e.blockEnd(f, l)
  if duplicateLines(e.fModel, f, last):
    e.fDesiredX = -1
    e.touched()

proc moveLines(e: CodeEdit, up: bool) =
  let m = e.fModel
  if m.readOnly: return
  var (f, l) = selectedLines(m)
  let lastReal = if m.trailingNewline: m.lineCount - 2 else: m.lineCount - 1
  l = min(l, lastReal)
  if l < f: return
  l = min(e.blockEnd(f, l), lastReal)
  var nf = -1
  var nl = -1
  if up:
    nf = if e.fFold == nil: f - 1 else: e.fFold.prevVisibleLine(f)
    if nf < 0: return
    nl = f - 1
  else:
    nf = l + 1
    if nf > lastReal: return
    nl = if e.isCollapsed(nf): e.fFold.foldEnd(nf) else: nf
    if nl > lastReal: return
  e.fMove = (true, f, l, nf, nl, up)       # the markers go with their lines
  if e.onLinesMove != nil: e.onLinesMove(e, f, l, nf, nl, up)
  if e.fFold != nil: e.fFold.swapLines(f, l, nf, nl)
  var moved = false
  try: moved = moveLines(m, f, l, up, nf, nl)
  finally:
    e.fMove.active = false
    if not moved and e.fFold != nil:     # the same lines twice, or a handler forbade it
      if up: e.fFold.swapLines(nf, nf + l - f, nf + l - f + 1, l)
      else: e.fFold.swapLines(f + nl - nf + 1, nl, f, f + nl - nf)
  if moved:
    e.touched()

proc moveLineUp*(e: CodeEdit) = e.moveLines(true)
proc moveLineDown*(e: CodeEdit) = e.moveLines(false)

# ------------------------------------------------------------------ folding

proc foldRegionAround(e: CodeEdit, line: int): int =
  ## Header line of the innermost expanded region containing `line` (or
  ## headed by it); -1 when none.
  if e.fFold == nil: return -1
  result = -1
  for r in e.fFold.regions:
    if r.startLine > line: break
    if r.endLine >= line and not e.fFold.isCollapsed(r.startLine): result = r.startLine

proc fixCaretAfterFold(e: CodeEdit) =
  let m = e.fModel
  let s = m.selection
  let c = e.fixHidden(s.caret, false)
  let a = if e.isHidden(s.anchor.line): e.fixHidden(s.anchor, false) else: s.anchor
  if c != s.caret or a != s.anchor: m.setSelection(sel(a, c))

proc toggleFold*(e: CodeEdit, line: int) =
  ## Folds or unfolds the region headed by `line`.
  if e.fFold == nil or not e.fFold.canFold(line): return
  e.fFold.toggle(line)
  e.fixCaretAfterFold()
  e.touched(follow = false)

proc foldCaret*(e: CodeEdit) =
  ## Folds the innermost region around the caret.
  let h = e.foldRegionAround(e.fModel.caret.line)
  if h >= 0:
    discard e.fFold.collapse(h)
    e.fixCaretAfterFold()
    e.touched()

proc unfoldCaret*(e: CodeEdit) =
  ## Unfolds the region headed by the caret line (or the one hiding it).
  if e.fFold == nil: return
  let l = e.fModel.caret.line
  if e.fFold.isCollapsed(l): e.fFold.expand(l)
  else: e.fFold.expandTo(l)
  e.touched()

proc foldAll*(e: CodeEdit) =
  if e.fFold == nil: return
  e.fFold.collapseAll()
  e.fixCaretAfterFold()
  e.touched()

proc unfoldAll*(e: CodeEdit) =
  if e.fFold == nil: return
  e.fFold.expandAll()
  e.touched(follow = false)

proc isFolded*(e: CodeEdit, line: int): bool = e.isCollapsed(line)
proc canFold*(e: CodeEdit, line: int): bool = e.fFold != nil and e.fFold.canFold(line)
proc isLineVisible*(e: CodeEdit, line: int): bool = not e.isHidden(line)

# --------------------------------------------------------------- find/replace

proc findText*(e: CodeEdit): string = e.fFindText
proc searchOptions*(e: CodeEdit): SearchOptions = e.fFindOpts

proc barSearchOptions(b: FindBar): SearchOptions =
  SearchOptions(ignoreCase: not b.matchCase, wholeWord: b.wholeWord, regex: b.useRegex)

proc syncOtherBars(e: CodeEdit, source: FindBar) =
  if e.fBar != nil and e.fBar != source:
    e.fBar.setFindText(e.fFindText)
    e.fBar.setOptions(not e.fFindOpts.ignoreCase, e.fFindOpts.wholeWord, e.fFindOpts.regex)
  for b in e.fLinkedBars:
    if b != source:
      b.setFindText(e.fFindText)
      b.setOptions(not e.fFindOpts.ignoreCase, e.fFindOpts.wholeWord, e.fFindOpts.regex)

proc syncFromLinkedBar(e: CodeEdit, b: FindBar) =
  let pat = b.findText
  let opts = barSearchOptions(b)
  if e.fFindText == pat and e.fFindOpts == opts: return
  e.fFindText = pat
  e.fFindOpts = opts
  e.syncOtherBars(b)

proc setSearch*(e: CodeEdit, pattern: string, opts = SearchOptions()) =
  ## Sets what F3 / `findNext` look for (and the find bar's fields).
  e.fFindText = pattern
  e.fFindOpts = opts
  e.syncOtherBars(nil)
  e.updateFindStatus(true)
  e.invalidate()

proc selectMatch(e: CodeEdit, mt: Match) =
  if e.fFold != nil: e.fFold.expandTo(mt.a.line)
  e.fModel.setSelection(sel(mt.a, mt.b))
  e.fDesiredX = -1
  e.touched(follow = false)
  e.ensureVisible(mt.b.line, mt.b.col, center = true)
  if mt.a == mt.b: e.fEmptyHit = (mt.a, e.fModel.version)

proc findStep*(e: CodeEdit, forward: bool, fromStart = false): bool {.discardable.} =
  ## Selects the next (previous) match of the current search, wrapping around.
  ## `fromStart` searches from the start of the selection (used while typing
  ## a pattern, so the match under the caret stays).
  let s = e.ensureSearcher()
  if s == nil: return false
  let m = e.fModel
  let sl = m.selection
  var found: Match
  var ok: bool
  if forward:
    var from0 = if fromStart: sl.startPos else: sl.endPos
    if not fromStart and e.fEmptyHit == (from0, m.version):
      # the last step selected an empty match here: move on past it
      from0 = m.nextPos(from0)
      if from0 == sl.endPos: from0 = (0, 0)           # at the end of the text
    ok = s.findNext(m, from0, found)
  else:
    ok = s.findPrev(e.fModel, sl.startPos, found)
  if ok: e.selectMatch(found)
  elif e.hasVisibleFindBar: e.updateFindStatus(true)
  ok

proc findNext*(e: CodeEdit): bool {.discardable.} = e.findStep(true)
proc findPrev*(e: CodeEdit): bool {.discardable.} = e.findStep(false)

proc find*(e: CodeEdit, pattern: string, opts = SearchOptions(),
           forward = true): bool {.discardable.} =
  ## Searches from the caret and selects the match; false when there is none
  ## (or the pattern is an invalid regex).
  e.setSearch(pattern, opts)
  e.findStep(forward)

proc replaceCurrent*(e: CodeEdit, replacement: string): bool {.discardable.} =
  ## Replaces the selected match (when the selection is a match of the
  ## current search) and moves on to the next one.
  if e.readOnly: return false
  let s = e.ensureSearcher()
  if s == nil: return false
  let sl = e.fModel.selection
  var mt: Match
  if s.findNext(e.fModel, sl.startPos, mt, wrap = false) and
     mt.a == sl.startPos and mt.b == sl.endPos:
    result = s.replaceMatch(e.fModel, mt, replacement)
    e.touched()
  e.findStep(true)

proc replaceAll*(e: CodeEdit, pattern, replacement: string,
                 opts = SearchOptions()): int {.discardable.} =
  ## Replaces every match as ONE undo step; returns how many. Returns 0 and
  ## changes nothing when the regex gave up on a line (`searchAborted`).
  if e.readOnly: return 0
  e.setSearch(pattern, opts)
  let s = e.ensureSearcher()
  if s == nil: return 0
  result = s.replaceAll(e.fModel, replacement)
  e.fDesiredX = -1
  e.touched(follow = false)

proc positionBar(e: CodeEdit) =
  if e.fBar == nil: return
  let vp = e.viewport
  e.fBar.setBounds(max(vp.right - e.minimapWidth - e.fBar.width + 2, vp.x), vp.y - 2,
                   e.fBar.width, e.fBar.height)

proc hideFindBar*(e: CodeEdit) =
  ## Closes the find bar and gives the focus back to the text.
  if e.fBar == nil or not e.fBar.visible: return
  e.fBar.visible = false
  e.setFocus()
  e.invalidate()

proc setReplaceStatus(e: CodeEdit, replaced: int) =
  ## Tells every find bar of the editor how `replaceAll` went.
  if e.fSearchError.len > 0: e.setFindStatus("Invalid pattern", true)
  elif e.searchAborted: e.setFindStatus("Pattern too complex: nothing replaced", true)
  else: e.setFindStatus($replaced & " replaced", false)

proc ensureBar(e: CodeEdit) =
  if e.fBar != nil: return
  let bar = newFindBar(e)
  e.fBar = bar
  bar.visible = false
  bar.setOptions(not e.fFindOpts.ignoreCase, e.fFindOpts.wholeWord, e.fFindOpts.regex)
  let ed = e
  bar.onClose = proc(s: Control) = ed.hideFindBar()
  bar.onStep = proc(forward: bool) = ed.findStep(forward)
  bar.onFindChange = proc(s: Control) =
    ed.fFindText = ed.fBar.findText
    ed.syncOtherBars(ed.fBar)
    discard ed.ensureSearcher()
    ed.findStep(true, fromStart = true)
    ed.updateFindStatus(true)
    ed.invalidate()
  bar.onOptionsChange = proc(s: Control) =
    ed.fFindOpts = barSearchOptions(ed.fBar)
    ed.syncOtherBars(ed.fBar)
    ed.findStep(true, fromStart = true)
    ed.updateFindStatus(true)
    ed.invalidate()
  bar.onReplace = proc(s: Control) = ed.replaceCurrent(ed.fBar.replaceText)
  bar.onReplaceAll = proc(s: Control) =
    ed.setReplaceStatus(ed.replaceAll(ed.fFindText, ed.fBar.replaceText, ed.fFindOpts))
  if e.fFindText.len > 0: bar.setFindText(e.fFindText)

proc showFindBar*(e: CodeEdit, replace = false) =
  ## Opens the find bar (with the replace row when `replace`), seeds it with a
  ## single-line selection and focuses the find field.
  e.ensureBar()
  let m = e.fModel
  if m.hasSelection and m.selection.anchor.line == m.selection.caret.line:
    let t = m.selectedText
    if t.len > 0 and t.len < 200 and t != e.fFindText:
      e.fFindText = t
      e.syncOtherBars(nil)
  e.fBar.visible = true
  if replace: e.fBar.replaceMode = true
  e.positionBar()
  e.fBar.bringToFront
  e.updateFindStatus(true)
  e.fBar.findEdit.setFocus()
  e.fBar.findEdit.selectAll()
  e.invalidate()

proc findBar*(e: CodeEdit): FindBar = e.fBar

type
  CodeEditFindLink = ref object of FindTargetLink
    bar: FindBar
    editor: CodeEdit

method targetFindChange(l: CodeEditFindLink) =
  let ed = l.editor
  if ed == nil: return
  ed.syncFromLinkedBar(l.bar)
  discard ed.ensureSearcher()
  ed.findStep(true, fromStart = true)
  ed.updateFindStatus(true)
  ed.invalidate()

method targetOptionsChange(l: CodeEditFindLink) =
  let ed = l.editor
  if ed == nil: return
  ed.syncFromLinkedBar(l.bar)
  ed.findStep(true, fromStart = true)
  ed.updateFindStatus(true)
  ed.invalidate()

method targetStep(l: CodeEditFindLink, forward: bool) =
  let ed = l.editor
  if ed == nil: return
  ed.syncFromLinkedBar(l.bar)
  ed.findStep(forward)

method targetReplace(l: CodeEditFindLink) =
  let ed = l.editor
  if ed == nil: return
  ed.syncFromLinkedBar(l.bar)
  ed.replaceCurrent(l.bar.replaceText)

method targetReplaceAll(l: CodeEditFindLink) =
  let ed = l.editor
  if ed == nil: return
  ed.syncFromLinkedBar(l.bar)
  ed.setReplaceStatus(ed.replaceAll(ed.fFindText, l.bar.replaceText, ed.fFindOpts))

method targetClose(l: CodeEditFindLink) =
  let ed = l.editor
  if ed == nil: return
  if l.bar.visible:
    l.bar.visible = false
  ed.setFocus()
  ed.invalidate()

method targetVisibilityChanged(l: CodeEditFindLink) =
  let ed = l.editor
  if ed == nil: return
  if l.bar.visible:
    if l.bar.findText.len > 0 or l.bar.matchCase or l.bar.wholeWord or l.bar.useRegex:
      ed.syncFromLinkedBar(l.bar)
    elif ed.fFindText.len > 0 or not ed.fFindOpts.ignoreCase or
         ed.fFindOpts.wholeWord or ed.fFindOpts.regex:
      l.bar.setFindText(ed.fFindText)
      l.bar.setOptions(not ed.fFindOpts.ignoreCase, ed.fFindOpts.wholeWord, ed.fFindOpts.regex)
    ed.updateFindStatus(true)
  elif not ed.hasVisibleFindBar and ed.findTimer != nil:
    ed.findTimer.enabled = false
  ed.invalidate()

method targetRelease(l: CodeEditFindLink) =
  let ed = l.editor
  let b = l.bar
  l.editor = nil
  l.bar = nil
  if ed == nil: return
  let idx = ed.fLinkedBars.find(b)
  if idx >= 0: ed.fLinkedBars.delete(idx)
  if not ed.hasVisibleFindBar and ed.findTimer != nil:
    ed.findTimer.enabled = false
  ed.invalidate()

proc editor*(b: FindBar): CodeEdit =
  ## The `CodeEdit` this standalone `FindBar` drives, or `nil` when unlinked.
  if b != nil and b.targetLink != nil and b.targetLink of CodeEditFindLink:
    CodeEditFindLink(b.targetLink).editor
  else: nil

proc `editor=`*(b: FindBar, e: CodeEdit) =
  ## Links a standalone `FindBar` to `e` (`nil` unlinks). Search, options,
  ## stepping, replace, replace-all, close, status and match highlights drive
  ## `e` automatically while preserving any manual `on*` handlers on `b` and
  ## `CodeEdit`'s own built-in `findBar`.
  if b == nil: return
  if b.editor == e: return
  if e != nil and e.fBar == b: return
  if b.targetLink != nil:
    let oldLink = b.targetLink
    b.targetLink = nil
    oldLink.targetRelease()
  if e == nil:
    b.setStatus("", false)
    return
  let link = CodeEditFindLink(bar: b, editor: e)
  b.targetLink = link
  e.fLinkedBars.add b
  if b.findText.len > 0 or b.matchCase or b.wholeWord or b.useRegex:
    e.syncFromLinkedBar(b)
  elif e.fFindText.len > 0 or not e.fFindOpts.ignoreCase or
       e.fFindOpts.wholeWord or e.fFindOpts.regex:
    b.setFindText(e.fFindText)
    b.setOptions(not e.fFindOpts.ignoreCase, e.fFindOpts.wholeWord, e.fFindOpts.regex)
  if b.visible:
    e.updateFindStatus(true)
  else:
    b.setStatus("", false)
  e.invalidate()

# ------------------------------------------------------------------- moves

proc pageRows(e: CodeEdit): int = max(int(e.viewport.h / e.rowH) - 1, 1)

proc movedHoriz(e: CodeEdit, s: Selection, forward, word, extend: bool): Selection =
  let m = e.fModel
  var p: CodePos
  if not extend and not word and not s.isEmpty:
    p = if forward: s.endPos else: s.startPos
  else:
    let c = s.caret
    p = if forward: (if word: m.wordRightPos(c) else: m.nextPos(c))
        else: (if word: m.wordLeftPos(c) else: m.prevPos(c))
    p = e.fixHidden(p, forward)
  if extend: sel(s.anchor, p) else: sel(p)

proc movedRows(e: CodeEdit, s: Selection, delta: int, extend: bool,
                 desiredX: float32): Selection =
  let m = e.fModel
  let c = s.caret
  let x = if desiredX >= 0: desiredX else: e.xOfPos(c)
  let target = e.posRow(c) + delta
  var p: CodePos
  if target < 0: p = (0, 0)
  elif target >= e.rowCount: p = m.docEnd
  else:
    let sp = e.rowSpan(target)
    p = (sp.line, e.colAtX(m.line(sp.line), sp, x))
  if extend: sel(s.anchor, p) else: sel(p)

proc homePos(e: CodeEdit, c: CodePos): CodePos =
  ## Home: the start of a wrapped row, then the first non-blank, then column 0.
  let sp = e.posSpan(c)
  if sp.k > 0 and c.col != sp.a: (c.line, sp.a)
  else: (c.line, smartHomeCol(e.fModel.line(c.line), c.col))

proc endPos(e: CodeEdit, c: CodePos): CodePos =
  ## End: the end of a wrapped row, then the end of the line.
  let col = caretEnd(e.posSpan(c), e.fModel.line(c.line))
  (c.line, if col != c.col: col else: e.fModel.lineLen(c.line))

proc moveCarets(e: CodeEdit, key: Key, ctrl, shf: bool): bool =
  ## Arrow, Home, End and Page keys: every caret moves and the ones that meet
  ## merge. False when `key` is not one of those (Ctrl+Up and Ctrl+Down scroll).
  let m = e.fModel
  if key == keyLeft or key == keyRight:
    let fwd = key == keyRight
    e.mapCarets(proc(s: Selection, primary: bool): Selection =
      e.movedHoriz(s, fwd, ctrl, shf))
  elif (key == keyUp or key == keyDown or key == keyPageUp or key == keyPageDown) and
       not (ctrl and not shf and (key == keyUp or key == keyDown)):
    var delta = if key == keyUp or key == keyPageUp: -1 else: 1
    if key == keyPageUp or key == keyPageDown:
      delta *= e.pageRows
      e.scrollBy(0, float64(delta) * float64(e.rowH))
    let c = m.caret
    if e.fDesiredX < 0: e.fDesiredX = e.xOfPos(c)
    let dx = e.fDesiredX
    e.mapCarets(proc(s: Selection, primary: bool): Selection =
      e.movedRows(s, delta, shf, if primary: dx else: -1'f32))
  elif key == keyHome:
    e.mapCarets(proc(s: Selection, primary: bool): Selection =
      let p: CodePos = if ctrl: (0, 0) else: e.homePos(s.caret)
      if shf: sel(s.anchor, p) else: sel(p))
  elif key == keyEnd:
    e.mapCarets(proc(s: Selection, primary: bool): Selection =
      let p: CodePos = if ctrl: m.docEnd else: e.endPos(s.caret)
      if shf: sel(s.anchor, p) else: sel(p))
  else: return false
  true

# --------------------------------------------------------------- typing

proc insertNewline(e: CodeEdit) =
  let m = e.fModel
  if m.readOnly: return
  if e.fExtraCarets.len > 0:
    e.multiNewline()
    return
  let s = m.selection
  let start = s.startPos
  let ni = newlineInsert(m, e.fHl, start, e.indentUnit, e.indentAfter)
  let caret = if ni.text.len != ni.caretOffset: (start.line + 1, ni.caretOffset - 1)
              else: insertionEnd(start, ni.text)
  discard m.edit(start, s.endPos, ni.text, ekOther, sel(caret))

proc insertTab(e: CodeEdit, shift: bool) =
  let m = e.fModel
  if m.readOnly: return
  if e.fExtraCarets.len > 0 and not shift:
    e.multiTab()
    return
  let (f, l) = selectedLines(m)
  if shift:
    discard outdentLines(m, f, l, m.tabWidth)
  elif m.hasSelection and f != l:
    discard indentLines(m, f, l, e.indentUnit)
  elif e.fInsertSpaces:
    let c = m.caret
    let v = visualCol(m.line(c.line), c.col, m.tabWidth)
    discard m.typeText(' '.repeat(m.tabWidth - v mod m.tabWidth))
  else:
    discard m.typeText("\t")

proc backspace(e: CodeEdit, word: bool) =
  if e.fExtraCarets.len > 0:
    e.multiBackspace(word)
    return
  let m = e.fModel
  let c = m.caret
  if not word and not m.hasSelection and e.fInsertSpaces and c.col > 0:
    let ln = m.line(c.line)
    var spaces = true
    for i in 0 ..< c.col:
      if ln[i] != ' ':
        spaces = false
        break
    if spaces:
      var n = c.col mod m.tabWidth
      if n == 0: n = m.tabWidth
      n = min(n, c.col)
      discard m.replace((c.line, c.col - n), c, "", ekDelBack)
      return
  discard m.deleteBackward(word)

proc deleteForward(e: CodeEdit, word: bool) =
  if e.fExtraCarets.len > 0:
    e.multiDelete(word)
    return
  let m = e.fModel
  let c = m.caret
  if not m.hasSelection and c.col >= m.lineLen(c.line) and e.isCollapsed(c.line):
    e.fFold.expand(c.line)
  discard m.deleteForward(word)

proc typeChars(e: CodeEdit, t: string) =
  if e.fExtraCarets.len > 0:
    e.multiType(t)
    return
  let m = e.fModel
  if e.fOverwrite and not m.hasSelection and t.find({'\n', '\r'}) < 0:
    # every typed character replaces the one after the caret (not at the line end)
    for r in t.runes:
      let c = m.caret
      let s = $r
      if c.col < m.lineLen(c.line):
        discard m.replace(c, (c.line, nextCluster(m.line(c.line), c.col)), s, ekTyping)
      else:
        discard m.replace(c, c, s, ekTyping)
    return
  discard m.typeText(t)

# ------------------------------------------------------------------- methods

method canFocus*(e: CodeEdit): bool = e.isVisible and e.isEnabled
method wantsTextInput*(e: CodeEdit): bool = not e.fModel.readOnly
method textInputRect*(e: CodeEdit): RectF = e.caretRect

method hasEditMenu*(e: CodeEdit): bool = true

method editCommands*(e: CodeEdit): set[EditCommand] =
  result = {cmdCopy, cmdSelectAll}      # without a selection the line is copied
  if e.readOnly: return
  result = result + {cmdCut, cmdPaste}
  if e.hasSelection: result.incl cmdDelete
  if e.canUndo: result.incl cmdUndo
  if e.canRedo: result.incl cmdRedo

method runEditCommand*(e: CodeEdit, cmd: EditCommand) =
  case cmd
  of cmdNone: discard
  of cmdUndo: e.undo()
  of cmdRedo: e.redo()
  of cmdCut: e.cutToClipboard()
  of cmdCopy: e.copyToClipboard()
  of cmdPaste: e.pasteFromClipboard()
  of cmdDelete: e.deleteSelection()
  of cmdSelectAll: e.selectAll()
method preferredSize*(e: CodeEdit): SizeF = sizeF(e.width, e.height)

method scrollLineSize*(e: CodeEdit): SizeF = sizeF(e.adv * 4, e.rowH)

method doResize*(e: CodeEdit) =
  procCall doResize(ScrollingControl(e))
  e.hideCompletion()                  # its popup would stay where the caret was
  e.positionBar()
  e.syncContent()

method doEnter*(e: CodeEdit) =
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
      if e.fExtraCarets.len > 0: e.invalidate()
      else: e.invalidate(e.caretRect.inflate(1, 1))   # only the caret area
  e.caretOn = true
  e.blink.enabled = e.isShowing
  e.touched(follow = false)

method doExit*(e: CodeEdit) =
  e.hideCompletion()
  e.setComposition("")
  e.stopDrag()
  e.fChord = false
  if e.blink != nil: e.blink.enabled = false
  e.caretOn = false
  procCall doExit(ScrollingControl(e))
  e.invalidate()

proc gutterAreaAt(e: CodeEdit, x: float32): int =
  ## 0 marker column, 1 numbers, 2 fold column, -1 text.
  let rel = x - e.viewport.x
  if rel >= e.gutterW: return -1
  if rel < e.markerW: 0
  elif rel < e.markerW + e.numbersW: 1
  else: 2

proc pillRect(e: CodeEdit, line: int): RectF =
  let at: CodePos = (line, e.fModel.lineLen(line))
  let y = e.rowTop(e.posRow(at))
  let x = e.textX0 + e.xOfPos(at) + e.adv * 0.8'f32
  rectF(x, y + 3, e.adv * 3.2'f32, e.rowH - 6)

proc selectLineRange(e: CodeEdit, a, b: int, extend: bool) =
  ## Selects whole lines a ..< b+1 (anchor at the start of `a`).
  let m = e.fModel
  let lo = min(a, b)
  let hi = max(a, b)
  let endPos: CodePos = if hi + 1 < m.lineCount: (hi + 1, 0) else: (hi, m.lineLen(hi))
  if extend and m.hasSelection:
    let s = m.selection
    if hi >= s.anchor.line: m.setSelection(sel(s.anchor, endPos))
    else: m.setSelection(sel(s.anchor, (lo, 0)))
  else:
    m.setSelection(sel((lo, 0), endPos))

proc setDragRange(e: CodeEdit, p: CodePos, mode: DragKind) =
  let m = e.fModel
  case mode
  of dmWord:
    let (a, b) = wordRangeIn(m.line(p.line), p.col)
    e.dragA = (p.line, a)
    e.dragB = (p.line, b)
  of dmLine:
    e.dragA = (p.line, 0)
    e.dragB = if p.line + 1 < m.lineCount: (p.line + 1, 0) else: (p.line, m.lineLen(p.line))
  else:
    e.dragA = p
    e.dragB = p
  e.dragKind = mode

# -------------------------------------------------------------------- hover

proc endHover*(e: CodeEdit) =
  ## Cancels a pending hover and, when `onHover` fired for it, fires
  ## `onHoverEnd`. Called on mouse moves to another position, leave, scroll,
  ## keys and clicks; call it yourself to drop the hover.
  if e.hoverTimer != nil: e.hoverTimer.enabled = false
  let shown = e.fHover.shown
  e.fHover.armed = false
  e.fHover.shown = false
  if shown and e.onHoverEnd != nil: e.onHoverEnd(e)

proc fireHover(e: CodeEdit) =
  if e.hoverTimer != nil: e.hoverTimer.enabled = false
  if not e.fHover.armed or e.fHover.shown: return
  e.fHover.shown = true
  if e.onHover != nil:
    let h = e.fHover
    e.onHover(e, h.pos, h.area, h.pt)

proc checkHover*(e: CodeEdit) =
  ## Fires `onHover` when the mouse has rested `hoverDelay` seconds on the
  ## pending position (the hover timer calls it; tests may call it directly).
  if e.fHover.armed and not e.fHover.shown and
     float((getMonoTime() - e.fHover.at).inMicroseconds) / 1e6 >= e.hoverDelay:
    e.fireHover()

proc isHovering*(e: CodeEdit): bool = e.fHover.shown
  ## `onHover` fired and `onHoverEnd` has not yet.

proc hoverPos*(e: CodeEdit): CodePos = e.fHover.pos
  ## The position of the pending or current hover.

proc trackHover(e: CodeEdit, x, y: float32, buttons: bool) =
  if e.onHover == nil or buttons or e.dragging or e.compActive or
     e.fModel.lineCount == 0:
    e.endHover()
    return
  let vp = e.viewport
  let row = e.rowAtY(y)
  if not vp.contains(pointF(x, y)) or row < 0 or row >= e.rowCount or
     e.stickyRowAt(x, y) >= 0:
    e.endHover()
    return
  let sp = e.rowSpan(row)
  let line = sp.line
  let area = if e.gutterAreaAt(x) >= 0: haGutter else: haText
  let pos: CodePos = if area == haGutter: (line, 0)
                     else: (line, e.charColAtX(e.fModel.line(line), sp, x - e.textX0))
  if (e.fHover.armed or e.fHover.shown) and e.fHover.pos == pos and e.fHover.area == area:
    return                                    # resting: keep the pending or shown hover
  e.endHover()
  if e.onHover == nil or e.parent == nil: return    # `onHoverEnd` freed the editor
  e.fHover = (armed: true, shown: false, pos: pos, area: area, pt: pointF(x, y),
              at: getMonoTime())
  if e.hoverDelay <= 0:
    e.fireHover()
    return
  if e.hoverTimer == nil:
    e.hoverTimer = newTimer(nil, 400)
    e.hoverTimer.onTimer = proc(t: Timer) =
      t.enabled = false
      if e.fHover.armed and e.isShowing: e.fireHover()
  e.hoverTimer.enabled = false
  e.hoverTimer.interval = max(int(e.hoverDelay * 1000), 1)
  e.hoverTimer.enabled = true

proc minimapRect(e: CodeEdit): RectF =
  let mw = e.minimapWidth
  let vp = e.viewport
  rectF(vp.right - mw, vp.y, mw, vp.h)

proc inMinimap(e: CodeEdit, x, y: float32): bool =
  e.minimapWidth > 0 and e.minimapRect.contains(pointF(x, y))

proc minimapFirst(e: CodeEdit): int =
  ## The first row the minimap shows: 0 when every row fits, else a window
  ## that slides with the scroll position.
  let fit = max(int(e.viewport.h / MiniRowH), 1)
  let total = max(e.rowCount, 1)
  if total <= fit: return 0
  let ms = e.maxScrollY
  let frac = if ms > 0: e.scrollPosY / ms else: 0.0
  clamp(int(round(frac * float64(total - fit))), 0, total - fit)

proc minimapScrollTo(e: CodeEdit, y: float32, first: int) =
  ## Scrolls so that the row under minimap height `y` is in the middle.
  let row = clamp(first + int(floor((y - e.viewport.y) / MiniRowH)), 0,
                  max(e.rowCount - 1, 0))
  let mid = float64(PadY) + (float64(row) + 0.5) * float64(e.rowH)
  e.scrollTo(e.scrollPosX, mid - float64(e.viewport.h) / 2)
  e.invalidate()

method contentScrolled*(e: CodeEdit) =
  procCall contentScrolled(ScrollingControl(e))
  e.fWrapTop.active = false           # scrolled on purpose since
  e.endHover()
  if e.fCompPopup != nil and e.fCompPopup.isOpen and e.fCompLine >= 0:
    let pt = e.pointOfPos((e.fCompLine, e.fCompWordStart))
    let vp = e.viewport
    let rh = e.rowHeight
    if pt.y + rh < vp.y or pt.y > vp.y + vp.h or pt.x < vp.x or pt.x > vp.x + vp.w:
      e.hideCompletion()

method releaseResources*(e: CodeEdit) =
  ## `free` stops the editor's timers (none of them stays registered).
  e.hideCompletion()
  while e.fLinkedBars.len > 0:
    e.fLinkedBars[^1].editor = nil
  e.stopDrag()
  e.fHover.armed = false
  e.fHover.shown = false
  for t in [e.hoverTimer, e.blink, e.dragTimer, e.warmTimer, e.findTimer]:
    if t != nil: t.free()
  # a client may keep `model` after the editor is freed: it must not keep the
  # editor (or its highlighter and fold map) alive or call into it
  if e.fModelListener != 0:
    e.fModel.removeChangeListener(e.fModelListener)
    e.fModelListener = 0
  e.fModel.onSelection = nil
  e.fModel.onSplice = nil
  if e.fHl != nil: e.fHl.detach()
  if e.fFold != nil: e.fFold.detach()
  procCall releaseResources(ScrollingControl(e))

proc ctrlTarget(e: CodeEdit, shift: ShiftState, x, y: float32,
                pos: var CodePos): bool =
  ## True when Ctrl (alone) at client (x, y) is over an identifier character
  ## of the text area (not the gutter, minimap or scrollbars); `pos` is that
  ## character.
  if e.onCtrlClick == nil or ssCtrl notin shift or ssAlt in shift or
     ssShift in shift or e.fModel.lineCount == 0:
    return false
  if not e.viewport.contains(pointF(x, y)) or e.inMinimap(x, y) or
     e.gutterAreaAt(x) >= 0 or e.stickyRowAt(x, y) >= 0:
    return false
  let row = e.rowAtY(y)
  if row < 0 or row >= e.rowCount: return false
  let sp = e.rowSpan(row)
  let line = sp.line
  let text = e.fModel.line(line)
  let col = e.charColAtX(text, sp, x - e.textX0)
  if col >= text.len or text[col] notin IdentChars: return false
  pos = (line, col)
  true

proc publishPrimary(e: CodeEdit) =
  let m = e.fModel
  if not m.hasSelection: return
  let s = m.selection
  let a = s.startPos
  let b = s.endPos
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

method doMouseDown*(e: CodeEdit, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  procCall doMouseDown(Control(e), button, shift, x, y)
  e.endHover()
  e.hideCompletion()
  if e.composition.len > 0: return
  if button == mbMiddle:
    if e.readOnly or e.inMinimap(x, y) or e.gutterAreaAt(x) >= 0 or
        e.stickyRowAt(x, y) >= 0: return
    let s = editPrimaryGet()
    if s.len == 0: return
    e.clearExtraCarets()
    e.fModel.setCaret(e.posAtPoint(x, y))
    e.fDesiredX = -1
    discard e.fModel.typeText(s)
    e.touched()
    return
  let m = e.fModel
  e.fDesiredX = -1
  let pinned = e.stickyRowAt(x, y)
  if pinned >= 0:
    # a pinned row: go to its header, which lands where the pinned row was
    if button != mbLeft: return
    var target = e.posAtPoint(x, y)
    if e.gutterAreaAt(x) >= 0: target.col = 0
    let row = e.lineRow(target.line)
    e.clearExtraCarets()
    m.setCaret(target, extend = ssShift in shift)
    e.scrollTo(e.scrollPosX, if row == pinned: 0.0
               else: float64(PadY) + float64(row - pinned) * float64(e.rowH))
    e.touched()
    return
  let p = e.posAtPoint(x, y)
  if button == mbRight:
    if e.inMinimap(x, y): return
    let s = m.selection
    if s.isEmpty or p < s.startPos or s.endPos < p:
      e.clearExtraCarets()
      m.setCaret(p)
      e.touched()
    return
  if button != mbLeft: return
  var ctrlPos: CodePos
  if e.ctrlTarget(shift, x, y, ctrlPos):
    e.clearExtraCarets()
    m.setCaret(ctrlPos)
    e.touched()
    e.onCtrlClick(e, ctrlPos.line, ctrlPos.col)
    return
  if e.inMinimap(x, y):
    e.fMiniFirst = e.minimapFirst
    e.dragKind = dmMinimap
    e.dragging = true
    e.dragX = x
    e.dragY = y
    e.minimapScrollTo(y, e.fMiniFirst)
    return
  let area = e.gutterAreaAt(x)
  if ssAlt in shift and area < 0:
    # Alt+click: a caret more, or one less when the click lands on an extra caret
    var at = -1
    for i, xc in e.fExtraCarets:
      if p >= min(xc.pos, xc.anchor) and p <= max(xc.pos, xc.anchor):
        at = i
        break
    if at >= 0:
      e.fExtraCarets.delete at
      var ms = @[m.selection]
      for xc in e.fExtraCarets: ms.add Selection(anchor: xc.anchor, caret: xc.pos)
      m.setSelections(ms)
      e.touched(follow = false)
    else: e.addCaret(p)
    return
  e.clearExtraCarets()
  if area >= 0:
    let row = e.rowAtY(y)
    if row < 0 or row >= e.rowCount: return
    let line = e.rowLine(row)
    if area == 2:
      if e.fFold != nil and e.fFold.canFold(line): e.toggleFold(line)
      return
    var handled = false
    if e.onGutterClick != nil:
      e.onGutterClick(e, line, if area == 0: gaMarkers else: gaNumbers, button, handled)
    # the handler may also have freed the editor or removed the line
    if handled or e.parent == nil or line >= e.fModel.lineCount: return
    e.selectLineRange(line, line, ssShift in shift)
    e.dragKind = dmGutter
    e.dragA = (line, 0)
    e.dragging = true
    e.dragX = x
    e.dragY = y
    e.touched()
    return
  # a click on the "..." pill of a folded header expands it
  let line = p.line
  if e.isCollapsed(line) and pillRect(e, line).contains(pointF(x, y)):
    e.fFold.expand(line)
    e.touched(follow = false)
    return
  let now = getMonoTime()
  if ssDouble in shift:
    e.setDragRange(p, dmWord)
    m.setSelection(sel(e.dragA, e.dragB))
    e.lastDblAt = now
    e.lastDblX = x
    e.lastDblY = y
    e.dragging = true
    e.dragX = x
    e.dragY = y
  elif (now - e.lastDblAt).inMilliseconds < 600 and abs(x - e.lastDblX) <= 4 and
       abs(y - e.lastDblY) <= 4:
    e.setDragRange(p, dmLine)
    m.setSelection(sel(e.dragA, e.dragB))
    e.lastDblAt = MonoTime()
    e.dragging = true
    e.dragX = x
    e.dragY = y
  else:
    m.setCaret(p, extend = ssShift in shift)
    e.dragKind = dmChar
    e.dragging = true
    e.dragX = x
    e.dragY = y
  e.touched()

proc dragTo(e: CodeEdit) =
  let m = e.fModel
  let p = e.textPosAt(e.dragX, e.dragY)
  case e.dragKind
  of dmChar:
    # unlike a caret, a selection may end where the row does
    let sp = e.rowSpan(e.rowAtY(e.dragY))
    m.setCaret((sp.line, e.hitCol(m.line(sp.line), sp, e.dragX - e.textX0, nearest = true)),
               extend = true)
  of dmMinimap: discard
  of dmGutter:
    let row = clamp(e.rowAtY(e.dragY), 0, max(e.rowCount - 1, 0))
    let line = e.rowLine(row)
    let lo = min(line, e.dragA.line)
    let hi = max(line, e.dragA.line)
    let endPos: CodePos = if hi + 1 < m.lineCount: (hi + 1, 0) else: (hi, m.lineLen(hi))
    if line >= e.dragA.line: m.setSelection(sel((lo, 0), endPos))
    else: m.setSelection(sel(endPos, (lo, 0)))
  of dmWord, dmLine:
    var a, b: CodePos
    if e.dragKind == dmWord:
      let (wa, wb) = wordRangeIn(m.line(p.line), p.col)
      a = (p.line, wa)
      b = (p.line, wb)
    else:
      a = (p.line, 0)
      b = if p.line + 1 < m.lineCount: (p.line + 1, 0) else: (p.line, m.lineLen(p.line))
    if p < e.dragA: m.setSelection(sel(e.dragB, a))
    else: m.setSelection(sel(e.dragA, b))

method doMouseMove*(e: CodeEdit, shift: ShiftState, x, y: float32) =
  procCall doMouseMove(Control(e), shift, x, y)
  let inMini = e.inMinimap(x, y)
  var ctrlPos: CodePos
  let onPinned = not e.dragging and e.stickyRowAt(x, y) >= 0
  let want = if onPinned: crHand
             elif not e.dragging and ssLeft notin shift and e.ctrlTarget(shift, x, y, ctrlPos): crHand
             elif e.gutterAreaAt(x) >= 0 or inMini: crArrow
             else: crIBeam
  if e.cursor != want: e.cursor = want
  let hot = e.gutterAreaAt(x) >= 0
  if hot != e.fGutterHot:
    e.fGutterHot = hot
    e.invalidate(rectF(e.viewport.x, e.viewport.y, e.gutterW, e.viewport.h))
  e.trackHover(x, y, shift * {ssLeft, ssRight, ssMiddle} != {} or inMini)
  if not e.dragging: return
  if ssLeft notin shift:
    e.stopDrag()
    return
  e.dragX = x
  e.dragY = y
  if e.dragKind == dmMinimap:
    e.minimapScrollTo(y, e.fMiniFirst)
    return
  let before = e.fModel.selections
  e.dragTo()
  let vp = e.viewport
  let textRight = vp.right - e.minimapWidth
  let outside = y < vp.y + float32(e.stickyHeaders.len) * e.rowH or y > vp.bottom or x < vp.x + e.gutterW or x > textRight
  if outside:
    if e.dragTimer == nil:
      e.dragTimer = newTimer(nil, DragScrollMs)
      e.dragTimer.onTimer = proc(t: Timer) =
        if not e.dragging: return
        let vp = e.viewport
        let rh = e.rowH
        if e.dragY < vp.y + float32(e.stickyHeaders.len) * rh: e.scrollBy(0, -rh)
        elif e.dragY > vp.bottom: e.scrollBy(0, rh)
        if e.dragX < vp.x + e.gutterW: e.scrollBy(-20, 0)
        elif e.dragX > vp.right - e.minimapWidth: e.scrollBy(20, 0)
        let before = e.fModel.selections
        e.dragTo()
        if e.fModel.selections != before: e.touched(follow = false)
    e.dragTimer.enabled = true
  elif e.dragTimer != nil:
    e.dragTimer.enabled = false
  if e.fModel.selections != before: e.touched(follow = false)   # not per event of a still drag

method doMouseLeave*(e: CodeEdit) =
  procCall doMouseLeave(ScrollingControl(e))
  e.endHover()
  if e.fGutterHot:
    e.fGutterHot = false
    e.invalidate(rectF(e.viewport.x, e.viewport.y, e.gutterW, e.viewport.h))

method doMouseUp*(e: CodeEdit, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  procCall doMouseUp(Control(e), button, shift, x, y)
  if button == mbLeft:
    e.stopDrag()
    e.publishPrimary()

method captureLost*(e: CodeEdit) =
  e.stopDrag()
  procCall captureLost(ScrollingControl(e))

proc chordKey(e: CodeEdit, key: var Key, shift: ShiftState): bool =
  ## The key after Ctrl+K. Returns true when it was part of a chord.
  if key in [keyLCtrl, keyRCtrl, keyLShift, keyRShift, keyLAlt, keyRAlt]: return true
  e.fChord = false
  if ssCtrl notin shift: return false
  if key == '0'.key: e.foldAll()
  elif key == 'j'.key: e.unfoldAll()
  elif key == 'c'.key: e.commentSelection(cmAdd)
  elif key == 'u'.key: e.commentSelection(cmRemove)
  else: return false
  key = Key(0)
  true

# --------------------------------------------------------------- completion

func autoComplete*(e: CodeEdit): bool = e.fAutoComplete
proc `autoComplete=`*(e: CodeEdit, v: bool) = e.fAutoComplete = v

func autoCompleteMin*(e: CodeEdit): int = e.fAutoCompleteMin
proc `autoCompleteMin=`*(e: CodeEdit, v: int) = e.fAutoCompleteMin = max(v, 1)

func completionTriggers*(e: CodeEdit): string = e.fCompletionTriggers
proc `completionTriggers=`*(e: CodeEdit, v: string) = e.fCompletionTriggers = v

func wordCompletion*(e: CodeEdit): bool = e.fWordCompletion
proc `wordCompletion=`*(e: CodeEdit, v: bool) = e.fWordCompletion = v

func completionVisible*(e: CodeEdit): bool =
  e.fCompPopup != nil and e.fCompPopup.isOpen

proc compOwnerForm(c: Control): Form =
  let r = c.root
  if r of Form: Form(r) else: nil

proc isIdentText(s: string): bool =
  if s.len == 0: return false
  var i = 0
  while i < s.len:
    var r: Rune
    fastRuneAt(s, i, r, true)
    if not isIdentRune(r): return false
  true

proc compWordBounds(e: CodeEdit, pos: CodePos): tuple[ws, we: int] =
  let m = e.fModel
  let line = m.line(pos.line)
  let (a, b) = identRangeIn(line, pos.col)
  result = (a, b)

proc collectWordCompletions(e: CodeEdit, pos: CodePos,
                            exclude: string,
                            existing: var HashSet[string],
                            outItems: var seq[CompletionItem]) =
  ## Collects identifiers around `pos`, nearest lines first. The work is
  ## bounded (200 lines each way, 32 KB read, 200 words), so typing in a huge
  ## file or a very long line stays fast.
  const
    MaxLinesEachWay = 200
    MaxScanBytes = 32768
    MaxWords = 200
  let m = e.fModel
  var budget = MaxScanBytes
  var added = 0
  for d in 0 .. 2 * MaxLinesEachWay:
    # 0, -1, +1, -2, +2, ...
    let li = if (d and 1) == 1: pos.line - (d + 1) div 2 else: pos.line + d div 2
    if li < 0 or li >= m.lineCount: continue
    let s = m.line(li)
    # in a line longer than the budget, the part around the caret
    var i = if li == pos.line and pos.col > budget div 2: snapIndex(s, pos.col - budget div 2)
            else: 0
    if i > 0:                         # not from the middle of a word
      while i < s.len and isIdentRune(runeAt(s, i)): i += runeLenAt(s, i)
    let stop = min(s.len, i + budget)
    while i < stop:
      var r: Rune
      let st = i
      fastRuneAt(s, i, r, true)
      if not isIdentRune(r): continue
      let digit = s[st] in {'0'..'9'}
      while i < s.len:
        var j = i
        fastRuneAt(s, j, r, true)
        if not isIdentRune(r): break
        i = j
      if digit or i - st < 2: continue
      if li == pos.line and st <= pos.col and pos.col <= i: continue   # the word being typed
      let w = s[st ..< i]
      if w == exclude or existing.containsOrIncl(w): continue
      outItems.add CompletionItem(text: w, kind: ckText)
      inc added
      if added >= MaxWords: return
    budget -= s.len
    if budget <= 0: return

proc hideCompletion*(e: CodeEdit) =
  inc e.fCompGen
  e.fCompLine = -1
  e.fCompWordStart = 0
  let p = e.fCompPopup
  e.fCompPopup = nil
  e.fCompList = nil
  if p != nil:
    p.onClosed = nil
    closePopup(p)

proc acceptCompletion(e: CodeEdit): bool =
  let list = e.fCompList
  if list == nil or not e.completionVisible: return false
  let (ok, item) = list.selectedItem()
  if not ok:
    e.hideCompletion()
    return false
  if e.readOnly or e.hasMultipleCarets:
    e.hideCompletion()
    return false
  let m = e.fModel
  let c = m.caret
  let (ws, we) = e.compWordBounds(c)
  if c.line != e.fCompLine or ws != e.fCompWordStart:
    e.hideCompletion()                # the caret was moved elsewhere by code
    return false
  let ins = if item.insertText.len > 0: item.insertText else: item.text
  e.hideCompletion()
  e.replaceRange((c.line, ws), (c.line, we), ins)
  let cb = e.onCompletionAccept
  if cb != nil and e.parent != nil: cb(e, item)   # onChange may have freed the editor
  true

proc completionAnchor(e: CodeEdit, line, ws: int): RectF =
  let pt = e.pointOfPos((line, ws))
  e.clientToForm(rectF(pt.x, pt.y, max(e.charWidth, 1'f32), e.rowHeight))

proc openCompletionAt(e: CodeEdit, items: seq[CompletionItem],
                      line, ws: int, prefix: string) =
  if items.len == 0 or e.readOnly or e.hasMultipleCarets or
     not e.isEnabled or not e.isShowing or e.composition.len > 0:
    e.hideCompletion()
    return
  let f = e.compOwnerForm
  if f == nil or not f.hasWindow or not f.visible:
    e.hideCompletion()
    return
  let anchor = e.completionAnchor(line, ws)
  var list = newCompletionList()
  list.font = e.font
  list.measureWith = e                # the list has no window of its own yet
  list.setItems(items, prefix)
  if list.matchCount == 0:
    e.hideCompletion()
    return
  let sz = list.desiredSize()
  let panel = newContainer()
  panel.insertControl(list)
  list.align = alClient
  panel.setBounds(0, 0, sz.w, sz.h)
  list.setBounds(0, 0, sz.w, sz.h)
  e.hideCompletion()
  e.fCompLine = line
  e.fCompWordStart = ws
  e.fCompAnchor = anchor
  let gen = e.fCompGen
  let ed = e
  list.onPick = proc(item: CompletionItem) =
    if ed.fCompGen == gen:
      discard ed.acceptCompletion()
  let p = showPopup(f, panel, anchor, plBelow, pkMenu, takesFocus = false)
  p.inputToOwner = true
  e.fCompPopup = p
  e.fCompList = list
  p.onClosed = proc(q: PopupWindow) =
    if ed.fCompPopup == q:
      ed.fCompPopup = nil
      ed.fCompList = nil
      ed.fCompLine = -1

proc refilterCompletion(e: CodeEdit) =
  let list = e.fCompList
  if list == nil or not e.completionVisible: return
  let m = e.fModel
  let c = m.caret
  if c.line != e.fCompLine or c.col < e.fCompWordStart:
    e.hideCompletion()
    return
  let prefix = m.line(c.line)[e.fCompWordStart ..< c.col]
  let count = list.applyFilter(prefix)
  if count == 0:
    e.hideCompletion()
    return
  let sz = list.desiredSize()
  let p = e.fCompPopup
  let old = p.bounds
  let anchor = e.completionAnchor(c.line, e.fCompWordStart)
  if anchor == e.fCompAnchor and sz.w == old.w and sz.h == old.h: return
  if anchor != e.fCompAnchor or sz.h > old.h or old.y < anchor.y:
    # its top stays where it is: a list above the line, one that grows and may
    # no longer fit below, or one whose word went to another row is placed anew
    e.openCompletionAt(list.items, c.line, e.fCompWordStart, prefix)
    return
  p.content.setBounds(0, 0, sz.w, sz.h)
  list.setBounds(0, 0, sz.w, sz.h)
  p.ui.invalidateAll()
  p.ui.win.setLogicalSize(sz.w, sz.h)
  p.bounds.w = sz.w
  p.bounds.h = sz.h

proc showCompletion*(e: CodeEdit, items: openArray[CompletionItem]) =
  ## Shows completion `items` for the word before the caret. With an
  ## `onCompletion` handler this is the late answer to `showCompletion()`: it is
  ## ignored when the caret left that word or the list was dismissed meanwhile.
  ## Of several requests for one word the handler should answer the last.
  ## Also ignored when read-only, hidden, disabled or with several carets.
  if items.len == 0 or e.readOnly or e.hasMultipleCarets or
     not e.isEnabled or not e.isShowing or not e.focused or e.composition.len > 0:
    return
  let m = e.fModel
  let c = m.caret
  let (ws, _) = e.compWordBounds(c)
  if e.onCompletion != nil and (c.line != e.fCompLine or ws != e.fCompWordStart):
    return
  let prefix = m.line(c.line)[ws ..< c.col]
  var copyItems = newSeq[CompletionItem](items.len)
  for i in 0 ..< items.len: copyItems[i] = items[i]
  e.openCompletionAt(copyItems, c.line, ws, prefix)

proc showCompletion*(e: CodeEdit) =
  ## Opens the completion list at the start of the word before the caret using
  ## `onCompletion` and/or `wordCompletion`.
  if e.readOnly or e.hasMultipleCarets or
     not e.isEnabled or not e.isShowing or e.composition.len > 0:
    e.hideCompletion()
    return
  let m = e.fModel
  let c = m.caret
  let (ws, _) = e.compWordBounds(c)
  let prefix = m.line(c.line)[ws ..< c.col]
  e.hideCompletion()                  # an old list must not outlive the handler's edits
  let gen = e.fCompGen
  let ver = m.version
  e.fCompLine = c.line
  e.fCompWordStart = ws
  var items: seq[CompletionItem] = @[]
  var seen: HashSet[string] = initHashSet[string]()
  let cb = e.onCompletion
  if cb != nil:
    cb(e, prefix, items)
    if e.fCompGen != gen or e.fModel.version != ver or
       e.readOnly or e.hasMultipleCarets or not e.isEnabled or not e.isShowing:
      return
    let c2 = e.fModel.caret
    let (ws2, _) = e.compWordBounds(c2)
    if c2.line != c.line or ws2 != ws:
      return
    for it in items:
      seen.incl it.text
  if e.fWordCompletion:
    e.collectWordCompletions(c, prefix, seen, items)
  if items.len == 0:
    # the handler may answer later: the word stays noted for its items
    return
  e.openCompletionAt(items, c.line, ws, prefix)

method doKeyDown*(e: CodeEdit, key: var Key, shift: ShiftState) =
  e.endHover()
  procCall doKeyDown(Control(e), key, shift)
  if key == Key(0): return
  if ssSuper in shift: return
  let m = e.fModel
  let ctrl = ssCtrl in shift
  let shf = ssShift in shift
  let alt = ssAlt in shift
  if e.completionVisible and not alt:
    if ctrl and not shf and key == keySpace:
      e.showCompletion()
      key = Key(0)
      return
    elif not ctrl and not shf:
      let list = e.fCompList
      if key == keyUp and list != nil:
        list.moveSelection(-1)
        key = Key(0)
        return
      elif key == keyDown and list != nil:
        list.moveSelection(1)
        key = Key(0)
        return
      elif key == keyPageUp and list != nil:
        list.moveSelection(-max(list.visibleRows, 1))
        key = Key(0)
        return
      elif key == keyPageDown and list != nil:
        list.moveSelection(max(list.visibleRows, 1))
        key = Key(0)
        return
      elif key == keyEnter or key == keyTab:
        if e.acceptCompletion():
          key = Key(0)
          return
      elif key == keyEscape:
        e.hideCompletion()
        key = Key(0)
        return
      elif key == keyBackspace:
        e.backspace(false)
        e.touched()
        e.refilterCompletion()
        key = Key(0)
        return
    # Keys that type a character arrive as text next and narrow the list there;
    # modifiers alone do nothing. Everything else ends the completion.
    if not (key in [keyLShift, keyRShift, keyLCtrl, keyRCtrl] or
            (not ctrl and uint32(key) > uint32(keySpace) and
             uint32(key) < 0x40000000'u32 and key != keyDelete)):
      e.hideCompletion()
  elif key == keyEscape:
    e.hideCompletion()                # an answer still on its way is not wanted either
  if ctrl and not shf and not alt and key == keySpace:
    if (e.onCompletion != nil or e.fWordCompletion) and
       not e.hasMultipleCarets and not e.readOnly:
      e.showCompletion()
      key = Key(0)
      return
  if e.fChord:
    if e.chordKey(key, shift):
      if key == Key(0) or key in [keyLCtrl, keyRCtrl, keyLShift, keyRShift]:
        key = Key(0)
        return
  if alt:
    if ctrl: return
    if key == keyUp: e.moveLineUp()
    elif key == keyDown: e.moveLineDown()
    elif key == keyBackspace and not shf:
      # Option+Backspace: the word before the caret
      e.fDesiredX = -1
      e.backspace(true)
      e.touched()
    else: return
    key = Key(0)
    return
  let keepV = key in [keyUp, keyDown, keyPageUp, keyPageDown]
  let prevSel = m.selection
  var handled = true
  var follow = true
  var touchedAlready = false
  if not keepV: e.fDesiredX = -1
  if e.moveCarets(key, ctrl, shf): discard
  elif key == keyUp and ctrl:
    e.scrollBy(0, -float64(e.rowH))
    follow = false
  elif key == keyDown and ctrl:
    e.scrollBy(0, float64(e.rowH))
    follow = false
  elif key == keyBackspace and not shf: e.backspace(ctrl)
  elif key == keyBackspace and shf and not ctrl: e.backspace(false)
  elif key == keyDelete:
    if shf and not ctrl: e.cutToClipboard(); touchedAlready = true
    else: e.deleteForward(ctrl)
  elif key == keyEnter and not m.readOnly and not (ctrl and shf):
    if ctrl: # Ctrl+Enter: a new line below, whatever the caret column
      if e.fExtraCarets.len > 0:
        e.mapCarets(proc(s: Selection, primary: bool): Selection =
          sel((s.caret.line, m.lineLen(s.caret.line))))
      else: m.setCaret((m.caret.line, m.lineLen(m.caret.line)))
    e.insertNewline()
  elif key == keyTab and not ctrl:
    if m.readOnly: handled = false
    else: e.insertTab(shf)
  elif key == keyInsert:
    if ctrl and not shf: e.copyToClipboard()
    elif shf and not ctrl: e.pasteFromClipboard(); touchedAlready = true
    elif not ctrl and not shf: e.overwrite = not e.fOverwrite
    else: handled = false
  elif key == keyEscape:
    if e.hasMultipleCarets:
      e.clearExtraCarets()
      follow = false
    elif e.findBarVisible: e.hideFindBar()
    else: handled = false
  elif key == keyF3 and not ctrl and not alt:
    e.findStep(not shf)
    touchedAlready = true
  elif ctrl and shf and (key == '['.key or key == '{'.key): e.foldCaret(); touchedAlready = true
  elif ctrl and shf and (key == ']'.key or key == '}'.key): e.unfoldCaret(); touchedAlready = true
  elif ctrl and shf and key == 'k'.key: e.deleteLine(); touchedAlready = true
  elif ctrl and not shf and key == 'k'.key: e.fChord = true
  elif ctrl and key == 'a'.key:
    e.clearExtraCarets()
    m.selectAll()
  elif ctrl and key == 'c'.key: e.copyToClipboard(); touchedAlready = true
  elif ctrl and key == 'x'.key: e.cutToClipboard(); touchedAlready = true
  elif ctrl and key == 'v'.key: e.pasteFromClipboard(); touchedAlready = true
  elif ctrl and key == 'z'.key:
    if shf: e.redo() else: e.undo()
    touchedAlready = true
  elif ctrl and key == 'y'.key: e.redo(); touchedAlready = true
  elif ctrl and shf and key == 'd'.key: e.duplicateLine(); touchedAlready = true
  elif ctrl and shf and key == 'l'.key: e.splitSelectionIntoLines(); touchedAlready = true
  elif ctrl and key == 'd'.key: e.selectNextOccurrence(); touchedAlready = true
  elif ctrl and (key == '/'.key or key == '?'.key): e.toggleComment(); touchedAlready = true
  elif ctrl and key == 'f'.key: e.showFindBar(false); touchedAlready = true
  elif ctrl and key == 'h'.key: e.showFindBar(true); touchedAlready = true
  elif ctrl and key == 'g'.key:
    touchedAlready = true
    if e.gotoLineDialog != nil: e.gotoLineDialog(e)
  else: handled = false
  if handled:
    if m.selection != prevSel:
      e.publishPrimary()
    key = Key(0)
    if not touchedAlready: e.touched(follow)

method doKeyPress*(e: CodeEdit, text: var string) =
  e.endHover()
  procCall doKeyPress(Control(e), text)
  let had = e.composition.len > 0
  if had: e.setComposition("")
  var t = text
  t = t.replace("\t", "")                     # Tab is a key, handled in doKeyDown
  let wasOpen = e.completionVisible
  let identTyped = t.len > 0 and isIdentText(t)
  if wasOpen and t.len > 0 and not identTyped:
    e.hideCompletion()
  if t.len > 0 and not e.readOnly:
    e.fDesiredX = -1
    e.typeChars(t)
  if had or t.len > 0: e.touched()
  if t.len > 0 and e.completionVisible:
    e.refilterCompletion()
  elif t.len > 0 and e.fAutoComplete and not e.readOnly and not e.hasMultipleCarets and
      (e.onCompletion != nil or e.fWordCompletion):
    block:
      var isTrig = false
      if e.fCompletionTriggers.len > 0 and t.len == 1 and t[0] in e.fCompletionTriggers:
        isTrig = true
      if isTrig:
        e.showCompletion()
      elif identTyped:
        let c = e.fModel.caret
        let (ws, _) = e.compWordBounds(c)
        let prefix = e.fModel.line(c.line)[ws ..< c.col]
        if runeCount(prefix) >= e.fAutoCompleteMin:
          e.showCompletion()

method doTextEditing*(e: CodeEdit, text: string, cursor, selLen: int) =
  if e.readOnly: return
  e.setComposition(text)
  if text.len > 0:
    let n = runeCount(text)
    let c = if cursor < 0: n else: min(cursor, n)
    var b = 0
    for _ in 0 ..< c: b = nextBoundary(text, b)
    e.compCursor = b
  e.touched()

include codeedit_paint

# ------------------------------------------------------------ construction

proc defaultGotoLine(e: CodeEdit) =
  var v = $(e.caretLine + 1)
  if inputQuery("Go to line", "Line number (1 - " & $e.lineCount & "), or line:column:", v):
    let parts = v.strip.split(':')
    try:
      let l = parseInt(parts[0].strip) - 1
      let col = if parts.len > 1: max(parseInt(parts[1].strip) - 1, 0) else: 0
      e.gotoLine(l, col)
    except ValueError: discard

func borderStyle*(x: CodeEdit): BorderStyle = x.fBorder
proc `borderStyle=`*(x: CodeEdit, v: BorderStyle) =
  ## `bsSingle` (default): the usual border and focus ring; `bsNone`: none,
  ## so the control can sit flush in a panel.
  if v == x.fBorder: return
  x.fBorder = v
  x.invalidate()

proc initCodeEdit*(e: CodeEdit, owner: Component = nil) =
  e.initScrollingControl(owner)
  e.fBorder = bsSingle
  e.fModel = newCodeModel()
  e.fFolding = true
  e.fInsertSpaces = true
  e.fShowNums = true
  e.fShowGuides = true
  e.fHiLine = true
  e.fHiBrackets = true
  e.fAutoHl = true
  e.fDesiredX = -1
  e.fFindOpts = SearchOptions(ignoreCase: true)
  e.fLastCaret = (0, 0)
  e.fMaxCells = 0
  e.tabStop = true
  e.cursor = crIBeam
  e.padding = spacing(1)
  e.font = currentTheme().monoFont
  e.hScrollMode = sbmAuto
  e.vScrollMode = sbmAuto
  e.gotoLineDialog = defaultGotoLine
  e.setBounds(0, 0, 480, 320)
  e.rebuildFold()
  let ed = e
  e.fModelListener = e.fModel.addChangeListener(proc(first, oldN, newN: int) =
    ed.modelChanged(first, oldN, newN))
  e.fModel.onSelection = proc() = ed.selectionChanged()
  e.fModel.onSplice = proc(a, b: CodePos, repl: string) =
    ed.markersSplice(a, b, repl)
    ed.decosSplice(a, b, repl)
  e.hoverDelay = 0.4
  e.fStickyMax = 5
  e.fEmptyHit = ((-1, -1), -1)
  e.fAutoCompleteMin = 3
  e.fCompletionTriggers = "."
  e.fCompLine = -1

proc newCodeEdit*(parent: Container = nil, text = "", left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): CodeEdit {.discardable.} =
  new result
  result.initCodeEdit(parent)
  if text.len > 0: result.text = text
  placeControl(result, parent, left, top, width, height)

proc applyLoadedData(e: CodeEdit, path, data: string, forced: bool,
                     enc: TextEncoding): LoadReport =
  e.endHover()
  e.hideCompletion()
  e.stopDrag()
  e.setComposition("")
  e.fFileName = path
  if e.fAutoHl:
    let h = guessHighlighter(path)
    if (h == nil) != (e.fHl == nil) or (h != nil and h.languageName != e.language):
      if e.fHl != nil: e.fHl.detach()
      e.fHl = h
      if h != nil: h.attach(e.fModel)
  result = if forced: e.fModel.loadText(data, enc) else: e.fModel.loadText(data)
  e.fExtraCarets.setLen 0
  e.fMarkers.setLen 0
  e.fDecos.setLen 0
  e.rebuildFold()
  e.fMaxStale = true
  e.rescanMax()
  e.fDesiredX = -1
  e.fLastCaret = (-1, -1)
  e.scrollTo(0, 0)
  e.ensureWarm()
  e.touched(follow = false)

proc loadFromFile*(e: CodeEdit, path: string): LoadReport {.discardable.} =
  ## Reads `path` (IOError if unreadable), detects the encoding, remembers it as
  ## `fileName` and picks the language by extension (`autoHighlighter`). Line
  ## endings, the trailing newline, encoding and invalid bytes are reported in
  ## the result and preserved by `saveToFile` (except that mixed endings become
  ## the dominant one).
  let data = readFile(path)         # first: an unreadable file changes nothing
  e.applyLoadedData(path, data, false, teUtf8)

proc loadFromFile*(e: CodeEdit, path: string, encoding: TextEncoding): LoadReport {.discardable.} =
  ## Reads `path` (IOError if unreadable) and decodes it with `encoding`
  ## ("reopen with encoding"), remembering it as `fileName` and picking the
  ## language by extension (`autoHighlighter`).
  let data = readFile(path)         # first: an unreadable file changes nothing
  e.applyLoadedData(path, data, true, encoding)

proc hasBom*(e: CodeEdit): bool = e.fModel.hasBom
  ## The loaded file started with a BOM; saving writes it again.
proc `hasBom=`*(e: CodeEdit, v: bool) = e.fModel.hasBom = v

proc saveToFile*(e: CodeEdit, path = "") =
  ## Writes the text with its line endings and `encoding` (with a BOM when
  ## `hasBom` is set) to a temporary file that then replaces the target (IOError
  ## on failure or when a character cannot be represented in `encoding`, nothing
  ## written or marked saved), marks it saved and remembers `path` (default:
  ## `fileName`) as the file name (through `fileName=`, so the language follows
  ## the extension).
  let p = if path.len > 0: path else: e.fFileName
  if p.len == 0: raise newException(IOError, "CodeEdit.saveToFile: no file name")
  e.fModel.saveFile(p, e.fEnsureNewline)
  e.fileName = p
  e.touched(follow = false)

proc saveCopyTo*(e: CodeEdit, path: string) =
  ## Writes the text like `saveToFile` but leaves the file name, the language
  ## and the `modified` state alone (Save a Copy As). Raises IOError on failure.
  if path.len == 0: raise newException(IOError, "CodeEdit.saveCopyTo: no file name")
  e.fModel.saveCopy(path, e.fEnsureNewline)
