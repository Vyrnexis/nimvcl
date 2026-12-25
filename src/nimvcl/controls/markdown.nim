## Dependency-free Markdown syntax highlighting for `CodeEdit` and Markdown-to-
## `RichDocument` parsing for `RichView`.
##
## * `MarkdownHighlighter` classifies headings, fenced code blocks (tracked
##   across lines via `LexState`), blockquotes, lists, horizontal rules, inline
##   code, links, bold and italic spans.
## * `parseMarkdown` turns a Markdown document into a `RichDocument` suitable
##   for `RichView` (headings, paragraphs, bullet/ordered lists, fenced code
##   blocks, inline code chips, bold, italic and clickable links).

import std/strutils
import ./[codemodel, highlight, richdoc]
export richdoc

type
  MarkdownHighlighter* = ref object of Highlighter
    ## Markdown headings, emphasis, links, lists, quotes and fenced code blocks.

proc newMarkdownHighlighter*(m: CodeModel = nil): MarkdownHighlighter =
  ## Create a Markdown lexer, optionally attached to an existing document.
  result = MarkdownHighlighter()
  if m != nil: result.attach(m)

method languageName*(h: MarkdownHighlighter): string = "markdown"

func skipSpaces(s: string, start: int): int =
  result = start
  while result < s.len and s[result] in {' ', '\t'}:
    inc result

func fenceKind(line: string): int =
  ## Keep the run length and marker in LexState, including longer outer fences.
  let start = skipSpaces(line, 0)
  if start >= line.len or line[start] notin {'`', '~'}: return 0
  var stop = start
  while stop < line.len and line[stop] == line[start]: inc stop
  let count = stop - start
  # "```a``` b" is a line with inline code, not the start of a block
  if line[start] == '`' and line.find('`', stop) >= 0: return 0
  result = if count < 3: 0 else: count * 2 + ord(line[start] == '~')

func closesFence(line: string, opening, candidate: int): bool =
  if candidate < opening or (candidate and 1) != (opening and 1): return false
  result = skipSpaces(line, skipSpaces(line, 0) + candidate div 2) == line.len

func isHorizontalRule(line: string): bool =
  let i = skipSpaces(line, 0)
  if i >= line.len: return false
  let ch = line[i]
  if ch notin {'-', '*', '_'}: return false
  var count = 0
  for j in i ..< line.len:
    if line[j] == ch: inc count
    elif line[j] notin {' ', '\t'}: return false
  count >= 3

func headingPrefixLen(line: string): int =
  ## Returns the byte offset after `#`..`######` + space (or end of line),
  ## or 0 if `line` is not an ATX heading.
  let i = skipSpaces(line, 0)
  if i >= line.len or line[i] != '#': return 0
  var j = i
  while j < line.len and line[j] == '#' and j - i < 6:
    inc j
  if j == line.len: return j
  if line[j] in {' ', '\t'}: return j + 1
  0

func listPrefixLen(line: string): int =
  ## Returns the byte offset after an unordered (`- `, `* `, `+ `) or ordered
  ## (`1. `, `1) `) list marker, or 0 if not a list item.
  let i = skipSpaces(line, 0)
  if i >= line.len: return 0
  if line[i] in {'-', '*', '+'} and i + 1 < line.len and line[i + 1] in {' ', '\t'}:
    return i + 2
  if line[i] in Digits:
    var j = i
    while j < line.len and line[j] in Digits: inc j
    if j < line.len and line[j] in {'.', ')'} and j + 1 < line.len and line[j + 1] in {' ', '\t'}:
      return j + 2
  0

type InlineScan = object
  ## What the scans of one text have found, so that malformed input is not
  ## searched again from every delimiter.
  bracket: int
  stars, underscores: array[1..3, int]
  noTicks: seq[bool]           # [n]: no run of n backticks follows any more
  parens: seq[int]             # "(" index -> index of its ")" or -1

func isWordByte(s: string, i: int): bool =
  i >= 0 and i < s.len and (s[i] in Letters + Digits or s[i] >= '\x80')

func isEscape(s: string, i: int): bool =
  ## A backslash escapes ASCII punctuation only.
  s[i] == '\\' and i + 1 < s.len and s[i + 1] in PunctuationChars

func runEnd(s: string, start: int): int =
  ## The index behind the run of equal characters at `start`.
  result = start + 1
  while result < s.len and s[result] == s[start]: inc result

proc findClosing(s: string, start: int, delim: string, cached: var int): int =
  ## Finds `delim` starting at `start`, skipping backslash-escaped characters.
  ## A "_" inside a word closes nothing. Returns -1 when not found.
  # Starts for each delimiter only advance within one inline scan. Reuse
  # both the next match and an exhausted search on malformed input.
  if cached == -1 or cached >= start: return cached
  result = -1
  defer: cached = result
  var i = start
  while i + delim.len <= s.len:
    if s.isEscape(i):
      i += 2
      continue
    if s.continuesWith(delim, i) and
       (delim[0] != '_' or not s.isWordByte(i + delim.len)):
      return i
    inc i

proc emphasisEnd(scan: var InlineScan, s: string, start: int, delim: string): int =
  if delim[0] == '*':
    result = findClosing(s, start, delim, scan.stars[delim.len])
  else:
    result = findClosing(s, start, delim, scan.underscores[delim.len])

proc codeSpanEnd(scan: var InlineScan, s: string, start: int): int =
  ## The first backtick of the run that closes the code span whose text begins
  ## at `start`: a run exactly as long as the opening one; -1 without one.
  var n = 0
  while start - n > 0 and s[start - n - 1] == '`': inc n
  if n < scan.noTicks.len and scan.noTicks[n]: return -1
  var i = s.find('`', start)
  while i >= 0:
    let stop = s.runEnd(i)
    if stop - i == n: return i
    i = s.find('`', stop)
  if scan.noTicks.len <= n: scan.noTicks.setLen(n + 1)
  scan.noTicks[n] = true
  -1

proc linkEnd(scan: var InlineScan, s: string, open: int): int =
  ## The ")" that balances the "(" at `open`, or -1.
  if scan.parens.len == 0:
    scan.parens = newSeq[int](s.len)
    var pending: seq[int] = @[]
    var i = 0
    while i < s.len:
      if s.isEscape(i): inc i
      elif s[i] == '(':
        scan.parens[i] = -1
        pending.add i
      elif s[i] == ')' and pending.len > 0:
        scan.parens[pending.pop] = i
      inc i
  scan.parens[open]

func opensInWord(s: string, i: int): bool =
  ## The "_" at `i` is part of a word (`snake_case`), not emphasis.
  s[i] == '_' and s.isWordByte(i - 1)

proc lexInline(h: MarkdownHighlighter, line: string, startPos: int,
               tokens: var seq[Token], baseKind: TokenKind) =
  var scan = InlineScan()
  var i = startPos
  while i < line.len:
    let c = line[i]
    if line.isEscape(i):
      h.emit(tokens, i, i + 2, baseKind)
      i += 2
      continue
    if c == '`':
      let start = line.runEnd(i)
      let close = scan.codeSpanEnd(line, start)
      let stop = if close < 0: start else: close + (start - i)
      h.emit(tokens, i, stop, if close < 0: baseKind else: tkString)
      i = stop
      continue
    if line.opensInWord(i):
      let stop = line.runEnd(i)
      h.emit(tokens, i, stop, baseKind)
      i = stop
      continue
    if c == '[':
      let rb = findClosing(line, i + 1, "]", scan.bracket)
      if rb > i and rb + 1 < line.len and line[rb + 1] == '(':
        let rp = scan.linkEnd(line, rb + 1)
        if rp > rb + 1:
          h.emit(tokens, i, i + 1, tkPunct)
          if rb > i + 1:
            h.emit(tokens, i + 1, rb, tkIdent)
          h.emit(tokens, rb, rb + 2, tkPunct)
          if rp > rb + 2:
            h.emit(tokens, rb + 2, rp, tkType)
          h.emit(tokens, rp, rp + 1, tkPunct)
          i = rp + 1
          continue
    if (c == '*' or c == '_') and i + 1 < line.len and line[i + 1] == c:
      let delim = $c & $c
      let close = emphasisEnd(scan, line, i + 2, delim)
      if close > i + 2:
        h.emit(tokens, i, close + 2, tkKeyword)
        i = close + 2
        continue
    if c == '*' or c == '_':
      let close = emphasisEnd(scan, line, i + 1, $c)
      if close > i + 1 and line[i + 1] != ' ':
        h.emit(tokens, i, close + 1, tkDocComment)
        i = close + 1
        continue
    h.emit(tokens, i, i + 1, baseKind)
    inc i

method lexLine*(h: MarkdownHighlighter, line: string, state: LexState,
                tokens: var seq[Token]): LexState =
  if h.exceedsMaxLineBytes(line.len):
    return h.fallbackLongLine(line, state, tokens)
  if line.len == 0:
    return state
  let fk = fenceKind(line)
  if state != 0:
    if closesFence(line, state, fk):
      h.emit(tokens, 0, line.len, tkPreproc)
      return 0
    h.emit(tokens, 0, line.len, tkString)
    return state
  if fk != 0:
    h.emit(tokens, 0, line.len, tkPreproc)
    return fk
  result = 0
  if isHorizontalRule(line):
    h.emit(tokens, 0, line.len, tkPunct)
    return 0
  let hp = headingPrefixLen(line)
  if hp > 0:
    h.emit(tokens, 0, line.len, tkKeyword)
    return 0
  let i = skipSpaces(line, 0)
  if i < line.len and line[i] == '>':
    if i > 0: h.emit(tokens, 0, i, tkText)
    h.emit(tokens, i, line.len, tkComment)
    return 0
  let lp = listPrefixLen(line)
  if lp > 0:
    h.emit(tokens, 0, lp, tkOperator)
    h.lexInline(line, lp, tokens, tkText)
    return 0
  h.lexInline(line, 0, tokens, tkText)

# --------------------------------------------------------- Markdown -> RichDocument

proc addRun(runs: var seq[RichRun], text: string, styles: set[RichRunStyle], href = "") =
  if text.len == 0: return
  if runs.len > 0 and runs[^1].styles == styles and runs[^1].href == href:
    runs[^1].text.add text
  else:
    runs.add RichRun(text: text, styles: styles, href: href)

proc parseInlineRuns*(text: string, baseStyles: set[RichRunStyle] = {}): seq[RichRun] =
  ## Parses inline Markdown (`code`, **bold**, *italic*, ***both***,
  ## [label](href), and backslash escapes) into `RichRun` spans.
  result = @[]
  var i = 0
  var scan = InlineScan()
  var plain = ""
  template flushPlain() =
    if plain.len > 0:
      addRun(result, plain, baseStyles)
      plain.setLen 0
  while i < text.len:
    let c = text[i]
    if text.isEscape(i):
      plain.add text[i + 1]
      i += 2
      continue
    if c == '`':
      let start = text.runEnd(i)
      let close = scan.codeSpanEnd(text, start)
      if close < 0:
        plain.add text[i ..< start]
        i = start
      else:
        flushPlain()
        var code = text[start ..< close]
        # one space next to each delimiter is padding: "`` `x` ``"
        if code.len > 2 and code[0] == ' ' and code[^1] == ' ' and
           not code.allCharsInSet({' '}):
          code = code[1 ..< ^1]
        addRun(result, code, baseStyles + {rsCode})
        i = close + (start - i)
      continue
    if text.opensInWord(i):
      let stop = text.runEnd(i)
      plain.add text[i ..< stop]
      i = stop
      continue
    let image = c == '!' and i + 1 < text.len and text[i + 1] == '['
    if c == '[' or image:
      let labelStart = i + 1 + ord(image)
      let rb = findClosing(text, labelStart, "]", scan.bracket)
      if rb > i and rb + 1 < text.len and text[rb + 1] == '(':
        let rp = scan.linkEnd(text, rb + 1)
        if rp > rb + 1:
          flushPlain()
          let label = text[labelStart ..< rb]
          let href = text[rb + 2 ..< rp].strip()
          if image:
            addRun(result, label, baseStyles)
          else:
            addRun(result, if label.len > 0: label else: href, baseStyles + {rsLink}, href)
          i = rp + 1
          continue
    if (c == '*' or c == '_') and i + 2 < text.len and text[i + 1] == c and text[i + 2] == c:
      let delim = $c & $c & $c
      let close = emphasisEnd(scan, text, i + 3, delim)
      if close > i + 3:
        flushPlain()
        for r in parseInlineRuns(text[i + 3 ..< close], baseStyles + {rsBold, rsItalic}):
          addRun(result, r.text, r.styles, r.href)
        i = close + 3
        continue
    if (c == '*' or c == '_') and i + 1 < text.len and text[i + 1] == c:
      let delim = $c & $c
      let close = emphasisEnd(scan, text, i + 2, delim)
      if close > i + 2:
        flushPlain()
        for r in parseInlineRuns(text[i + 2 ..< close], baseStyles + {rsBold}):
          addRun(result, r.text, r.styles, r.href)
        i = close + 2
        continue
    if c == '*' or c == '_':
      let close = emphasisEnd(scan, text, i + 1, $c)
      if close > i + 1 and text[i + 1] != ' ':
        flushPlain()
        for r in parseInlineRuns(text[i + 1 ..< close], baseStyles + {rsItalic}):
          addRun(result, r.text, r.styles, r.href)
        i = close + 1
        continue
    plain.add c
    inc i
  flushPlain()

func stripTrailingHashes(s: string): string =
  result = s.strip()
  var n = result.len
  while n > 0 and result[n - 1] == '#':
    dec n
  if n < result.len and (n == 0 or result[n - 1] in {' ', '\t'}):
    result = result[0 ..< n].strip()

proc parseMarkdown*(src: string): RichDocument =
  ## Parses a Markdown string into a `RichDocument` for `RichView`.
  result = RichDocument(blocks: @[])
  let normalized = src.replace("\r\n", "\n").replace("\r", "\n")
  let lines = normalized.split('\n')
  var para = ""
  var inFence = 0
  var codeLines: seq[string] = @[]

  template flushPara() =
    if para.len > 0:
      result.blocks.add RichBlock(kind: rbParagraph, runs: parseInlineRuns(para))
      para.setLen 0

  for line in lines:
    let fk = fenceKind(line)
    if inFence != 0:
      if closesFence(line, inFence, fk):
        result.blocks.add RichBlock(kind: rbCodeBlock, code: codeLines.join("\n"))
        codeLines.setLen 0
        inFence = 0
      else:
        codeLines.add line
      continue
    if fk != 0:
      flushPara()
      inFence = fk
      codeLines.setLen 0
      continue
    let trimmed = line.strip()
    if trimmed.len == 0:
      flushPara()
      continue
    if isHorizontalRule(line):
      flushPara()
      continue
    let hp = headingPrefixLen(line)
    if hp > 0:
      flushPara()
      let startHash = skipSpaces(line, 0)
      var level = 0
      while startHash + level < line.len and line[startHash + level] == '#' and level < 6:
        inc level
      let headingText = if hp < line.len: stripTrailingHashes(line[hp .. ^1]) else: ""
      result.blocks.add RichBlock(
        kind: rbHeading,
        level: max(1, level),
        runs: parseInlineRuns(headingText))
      continue
    let lead = skipSpaces(line, 0)
    if lead < line.len and line[lead] == '>':
      flushPara()
      var qStart = lead + 1
      if qStart < line.len and line[qStart] == ' ': inc qStart
      let quoteText = if qStart < line.len: line[qStart .. ^1].strip() else: ""
      if quoteText.len > 0:
        result.blocks.add RichBlock(
          kind: rbParagraph,
          runs: parseInlineRuns(quoteText, {rsItalic}))
      continue
    let lp = listPrefixLen(line)
    if lp > 0:
      flushPara()
      let body = if lp < line.len: line[lp .. ^1].strip() else: ""
      # Keep ordered list numbers visible while rendering as a list item.
      let prefix =
        if line[lead] in Digits: line[lead ..< lp]
        else: ""
      result.blocks.add RichBlock(
        kind: rbListItem,
        runs: parseInlineRuns(prefix & body))
      continue
    if para.len > 0: para.add ' '
    para.add trimmed

  if inFence != 0:
    result.blocks.add RichBlock(kind: rbCodeBlock, code: codeLines.join("\n"))
  else:
    flushPara()
