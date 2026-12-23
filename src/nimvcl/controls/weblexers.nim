## Dependency-free JSON and CSS highlighting for CodeEdit. These lexers
## classify incomplete source as the user types, without building a syntax tree.
import std/strutils
import ./[codemodel, highlight]

type
  JsonHighlighter* = ref object of Highlighter
    ## JSON strings, keys, literals and numbers.
  CssHighlighter* = ref object of Highlighter
    ## CSS selectors, declarations, comments and quoted values.

proc newJsonHighlighter*(m: CodeModel = nil): JsonHighlighter =
  ## Create a JSON lexer, optionally attached to an existing document.
  result = JsonHighlighter()
  if m != nil: result.attach(m)

proc newCssHighlighter*(m: CodeModel = nil): CssHighlighter =
  ## Create a CSS lexer, optionally attached to an existing document.
  result = CssHighlighter()
  if m != nil: result.attach(m)

method languageName*(h: JsonHighlighter): string = "json"
method languageName*(h: CssHighlighter): string = "css"

proc quoted(s: string, i: var int, quote: char): bool =
  result = false
  while i < s.len:
    let c = s[i]
    inc i
    if c == quote: return true
    if c == '\\' and i < s.len: inc i

proc digitsEnd(s: string, start: int): int =
  result = start
  while result < s.len and s[result] in Digits: inc result

proc number(s: string, i: var int, css: bool): TokenKind =
  result = tkNumber
  if s[i] in {'-', '+'}: inc i
  let start = i
  i = digitsEnd(s, i)
  if not css and (i == start or (i > start + 1 and s[start] == '0')):
    result = tkError
  if i < s.len and s[i] == '.':
    inc i
    let first = i
    i = digitsEnd(s, i)
    if i == first: result = tkError
  if i < s.len and s[i] in {'e', 'E'}:
    var exp = i + 1
    if exp < s.len and s[exp] in {'-', '+'}: inc exp
    if exp < s.len and s[exp] in Digits: i = digitsEnd(s, exp)
    elif not css: result = tkError

method lexLine*(h: JsonHighlighter, line: string, state: LexState,
                tokens: var seq[Token]): LexState =
  if h.exceedsMaxLineBytes(line.len): return h.fallbackLongLine(line, state, tokens)
  result = 0
  var i = 0
  while i < line.len:
    let start = i
    var kind = tkText
    case line[i]
    of '"':
      inc i
      if quoted(line, i, '"'):
        var j = i
        while j < line.len and line[j] in Whitespace: inc j
        kind = if j < line.len and line[j] == ':': tkIdent else: tkString
      else: kind = tkError
    of '-', '0'..'9': kind = number(line, i, false)
    of 'a'..'z', 'A'..'Z':
      while i < line.len and line[i] in IdentChars: inc i
      kind = if line[start..<i] in ["true", "false", "null"]: tkKeyword else: tkError
    of '{', '}', '[', ']', ',', ':':
      kind = tkPunct
      inc i
    else:
      if line[i] notin Whitespace: kind = tkError
      inc i
    h.emit(tokens, start, i, kind)

const
  CssName = IdentChars + {'-', '\x80'..'\xFF'}
  Comment = 1
  SingleQuote = 2
  DoubleQuote = 3

method lexLine*(h: CssHighlighter, line: string, state: LexState,
                tokens: var seq[Token]): LexState =
  if h.exceedsMaxLineBytes(line.len): return h.fallbackLongLine(line, state, tokens)
  var mode = state and 3
  var depth = state shr 2
  var i = 0
  while i < line.len:
    let start = i
    let c = line[i]
    let next = if i + 1 < line.len: line[i + 1] else: '\0'
    var kind = tkText
    if mode == Comment or (mode == 0 and c == '/' and next == '*'):
      if mode == 0: i += 2
      let stop = line.find("*/", i)
      mode = if stop < 0: Comment else: 0
      i = if stop < 0: line.len else: stop + 2
      kind = tkComment
    elif mode != 0 or c in {'"', '\''}:
      if mode == 0:
        mode = if c == '"': DoubleQuote else: SingleQuote
        inc i
      if quoted(line, i, if mode == DoubleQuote: '"' else: '\''): mode = 0
      kind = tkString
    elif c in Digits or (c in {'+', '-', '.'} and next in Digits):
      kind = number(line, i, true)
      while i < line.len and line[i] in Letters + {'%'}: inc i
    elif c in CssName + {'@', '#'} or (c == '.' and next in CssName):
      inc i
      while i < line.len and line[i] in CssName: inc i
      var j = i
      while j < line.len and line[j] in Whitespace: inc j
      if c == '@': kind = tkPreproc
      elif c == '#' and depth > 0 and i - start in [4, 5, 7, 9] and
          line[start + 1..<i].allCharsInSet(HexDigits): kind = tkNumber
      elif depth == 0 or c in {'#', '.'}: kind = tkType
      elif j < line.len and line[j] == ':': kind = tkKeyword
      else: kind = tkIdent
    else:
      if c == '{': inc depth
      elif c == '}': depth = max(0, depth - 1)
      if c notin Whitespace: kind = tkPunct
      inc i
    h.emit(tokens, start, i, kind)
  result = (depth shl 2) or mode
