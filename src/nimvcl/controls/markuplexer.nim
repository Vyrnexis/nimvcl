## XML and HTML highlighter for `CodeEdit`: a line lexer with per-line state
## (see `highlight`). Pure Nim, no SDL.
##
## Lexer state (the `LexState` carried from line to line) stores the base
## state in the low 4 bits and, in HTML mode while inside an opening `<script`
## or `<style` tag, the pending raw-text tag kind in the upper bits:
## * `stComment`: inside `<!-- ... -->`;
## * `stCdata`: inside `<![CDATA[ ... ]]>`;
## * `stTag` / `stTagAfterEq`: inside a start or end tag;
## * `stDoubleString` / `stSingleString`: inside a quoted tag attribute value;
## * `stDecl` / `stDeclDoubleString` / `stDeclSingleString`: inside a
##   `<!DOCTYPE ...>` or XML declaration;
## * `stProcInst`: inside a `<? ... ?>` processing instruction;
## * `stRawScript` / `stRawStyle`: HTML raw-text element bodies until the
##   matching closing tag.
## Lines exceeding `maxLineBytes` fall back to a single `tkText` token using
## `longLineStatePolicy` (`llspPreserve` by default).

import std/strutils
import ./[codemodel, highlight]
export highlight

const
  stNone = 0
  stComment = 1
  stCdata = 2
  stTag = 3
  stTagAfterEq = 4
  stDoubleString = 5
  stSingleString = 6
  stDecl = 7
  stDeclDoubleString = 8
  stDeclSingleString = 9
  stProcInst = 10
  stRawScript = 11
  stRawStyle = 12

  StateMask = 0x0F
  RawShift = 4
  RawNone = 0
  RawScript = 1
  RawStyle = 2
  WsChars = {' ', '\t', '\r', '\v', '\f'}

type
  MarkupHighlighter* = ref object of Highlighter
    ## Syntax highlighter for XML (`html = false`) and HTML (`html = true`).
    fHtml: bool

func isAsciiAlpha(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z'}

func isDecDigit(c: char): bool {.inline.} =
  c in {'0'..'9'}

func isHexDigit(c: char): bool {.inline.} =
  c in {'0'..'9', 'a'..'f', 'A'..'F'}

func isTagNameStart(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z', '_'} or ord(c) >= 0x80

func isNameStart(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z', '_', ':'} or ord(c) >= 0x80

func isNameChar(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z', '0'..'9', '_', '-', '.', ':'} or ord(c) >= 0x80

func isEntityNameChar(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z', '0'..'9', '_', '-', '.'}

func matchAt(line: string, pos: int, target: string): bool =
  result = false
  if pos < 0 or pos + target.len > line.len:
    return
  for k in 0 ..< target.len:
    if line[pos + k] != target[k]:
      return
  result = true

func matchAsciiInsensitive(line: string, pos: int, target: string): bool =
  result = false
  if pos < 0 or pos + target.len > line.len:
    return
  for k in 0 ..< target.len:
    if toLowerAscii(line[pos + k]) != target[k]:
      return
  result = true

func rawTagKind(line: string, start, stop: int): int =
  let length = stop - start
  if length == 6 and matchAsciiInsensitive(line, start, "script"):
    result = RawScript
  elif length == 5 and matchAsciiInsensitive(line, start, "style"):
    result = RawStyle
  else:
    result = RawNone

func findRawClose(line: string, start: int, tagName: string): int =
  ## Finds the index of `</tagName` (ASCII case-insensitive) at or after
  ## `start` when followed by end-of-line, whitespace, `'/'`, or `'>'`.
  result = -1
  let n = line.len
  let need = 2 + tagName.len
  var p = start
  while p + need <= n:
    if line[p] == '<' and line[p + 1] == '/' and
       matchAsciiInsensitive(line, p + 2, tagName):
      let after = p + need
      if after == n or line[after] in WsChars or line[after] in {'>', '/'}:
        result = p
        return
    inc p

func scanNameEnd(line: string, start: int): int =
  result = start
  let n = line.len
  while result < n and isNameChar(line[result]):
    inc result

func scanEntityEnd(line: string, start: int): int =
  ## If `line[start]` (`'&'`) starts a named or numeric entity reference,
  ## returns the index immediately after `';'`; otherwise returns `-1`.
  result = -1
  let n = line.len
  var j = start + 1
  if j >= n:
    return
  if line[j] == '#':
    inc j
    if j < n and line[j] in {'x', 'X'}:
      inc j
      let digStart = j
      while j < n and isHexDigit(line[j]):
        inc j
      if j > digStart and j < n and line[j] == ';':
        result = j + 1
    else:
      let digStart = j
      while j < n and isDecDigit(line[j]):
        inc j
      if j > digStart and j < n and line[j] == ';':
        result = j + 1
  elif isAsciiAlpha(line[j]):
    inc j
    while j < n and isEntityNameChar(line[j]):
      inc j
    if j < n and line[j] == ';':
      result = j + 1

func scanUnquotedAttrEnd(line: string, start: int): int =
  result = start
  let n = line.len
  while result < n and line[result] notin WsChars and line[result] != '>' and
      not (line[result] == '/' and result + 1 < n and line[result + 1] == '>'):
    inc result

func encodeState(st, pendingRaw: int): LexState {.inline.} =
  if st in {stTag, stTagAfterEq, stDoubleString, stSingleString}:
    result = st or (pendingRaw shl RawShift)
  else:
    result = st

method languageName*(h: MarkupHighlighter): string =
  if h.fHtml: "html" else: "xml"

method lexLine*(h: MarkupHighlighter, line: string, state: LexState,
                tokens: var seq[Token]): LexState =
  if h.exceedsMaxLineBytes(line.len):
    return h.fallbackLongLine(line, state, tokens)

  let n = line.len
  var i = 0
  var st = state and StateMask
  var pendingRaw = state shr RawShift
  if st notin {stTag, stTagAfterEq, stDoubleString, stSingleString}:
    pendingRaw = RawNone

  template put(start, stop: int, kind: TokenKind) =
    h.emit(tokens, start, stop, kind)

  template closeTag() =
    if h.fHtml and pendingRaw == RawScript:
      st = stRawScript
    elif h.fHtml and pendingRaw == RawStyle:
      st = stRawStyle
    else:
      st = stNone
    pendingRaw = RawNone

  template scanQuoted(start: int, quote: char, openState, closedState: int) =
    let p = line.find(quote, start)
    if p < 0:
      put(i, n, tkString)
      i = n
      st = openState
    else:
      put(i, p + 1, tkString)
      i = p + 1
      st = closedState

  while i < n:
    case st
    of stComment:
      let p = line.find("-->", i)
      if p < 0:
        put(i, n, tkComment)
        i = n
      else:
        put(i, p + 3, tkComment)
        i = p + 3
        st = stNone

    of stCdata:
      let p = line.find("]]>", i)
      if p < 0:
        put(i, n, tkPreproc)
        i = n
      else:
        put(i, p + 3, tkPreproc)
        i = p + 3
        st = stNone

    of stRawScript, stRawStyle:
      let tagName = if st == stRawScript: "script" else: "style"
      let p = findRawClose(line, i, tagName)
      if p < 0:
        put(i, n, tkText)
        i = n
      else:
        put(i, p, tkText)
        i = p
        st = stNone

    of stDoubleString, stSingleString:
      let quote = if st == stDoubleString: '"' else: '\''
      scanQuoted(i, quote, st, stTag)

    of stDeclDoubleString, stDeclSingleString:
      let quote = if st == stDeclDoubleString: '"' else: '\''
      scanQuoted(i, quote, st, stDecl)

    of stProcInst:
      let c = line[i]
      if c in WsChars:
        var j = i + 1
        while j < n and line[j] in WsChars:
          inc j
        put(i, j, tkText)
        i = j
      elif c == '?' and i + 1 < n and line[i + 1] == '>':
        put(i, i + 2, tkPreproc)
        i += 2
        st = stNone
      elif c == '"':
        let p = line.find('"', i + 1)
        if p < 0:
          put(i, n, tkString)
          i = n
        else:
          put(i, p + 1, tkString)
          i = p + 1
      elif c == '\'':
        let p = line.find('\'', i + 1)
        if p < 0:
          put(i, n, tkString)
          i = n
        else:
          put(i, p + 1, tkString)
          i = p + 1
      elif c == '=':
        put(i, i + 1, tkOperator)
        inc i
      elif isNameStart(c):
        let j = scanNameEnd(line, i + 1)
        put(i, j, tkType)
        i = j
      else:
        put(i, i + 1, tkPreproc)
        inc i

    of stDecl:
      let c = line[i]
      if c in WsChars:
        var j = i + 1
        while j < n and line[j] in WsChars:
          inc j
        put(i, j, tkText)
        i = j
      elif c == '>':
        put(i, i + 1, tkPreproc)
        inc i
        st = stNone
      elif c == '"':
        scanQuoted(i + 1, '"', stDeclDoubleString, stDecl)
      elif c == '\'':
        scanQuoted(i + 1, '\'', stDeclSingleString, stDecl)
      elif isNameStart(c):
        let j = scanNameEnd(line, i + 1)
        put(i, j, tkType)
        i = j
      else:
        put(i, i + 1, tkPreproc)
        inc i

    of stTagAfterEq:
      let c = line[i]
      if c in WsChars:
        var j = i + 1
        while j < n and line[j] in WsChars:
          inc j
        put(i, j, tkText)
        i = j
      elif c == '"':
        scanQuoted(i + 1, '"', stDoubleString, stTag)
      elif c == '\'':
        scanQuoted(i + 1, '\'', stSingleString, stTag)
      elif c == '>':
        put(i, i + 1, tkPunct)
        inc i
        closeTag()
      elif c == '/' and i + 1 < n and line[i + 1] == '>':
        put(i, i + 2, tkPunct)
        i += 2
        st = stNone
        pendingRaw = RawNone
      else:
        let j = scanUnquotedAttrEnd(line, i)
        put(i, j, if h.fHtml: tkString else: tkError)
        i = j
        st = stTag

    of stTag:
      let c = line[i]
      if c in WsChars:
        var j = i + 1
        while j < n and line[j] in WsChars:
          inc j
        put(i, j, tkText)
        i = j
      elif c == '>':
        put(i, i + 1, tkPunct)
        inc i
        closeTag()
      elif c == '/':
        if i + 1 < n and line[i + 1] == '>':
          put(i, i + 2, tkPunct)
          i += 2
          st = stNone
          pendingRaw = RawNone
        else:
          put(i, i + 1, tkPunct)
          inc i
      elif c == '=':
        put(i, i + 1, tkOperator)
        inc i
        st = stTagAfterEq
      elif c == '"':
        scanQuoted(i + 1, '"', stDoubleString, stTag)
      elif c == '\'':
        scanQuoted(i + 1, '\'', stSingleString, stTag)
      elif isNameStart(c):
        let j = scanNameEnd(line, i + 1)
        put(i, j, tkType)
        i = j
      else:
        put(i, i + 1, tkError)
        inc i

    else:
      let c = line[i]
      if c == '<':
        if matchAt(line, i, "<!--"):
          let p = line.find("-->", i + 4)
          if p < 0:
            put(i, n, tkComment)
            i = n
            st = stComment
          else:
            put(i, p + 3, tkComment)
            i = p + 3
        elif matchAt(line, i, "<![CDATA["):
          let p = line.find("]]>", i + 9)
          if p < 0:
            put(i, n, tkPreproc)
            i = n
            st = stCdata
          else:
            put(i, p + 3, tkPreproc)
            i = p + 3
        elif i + 1 < n and line[i + 1] == '?':
          let j = scanNameEnd(line, i + 2)
          put(i, j, tkPreproc)
          i = j
          st = stProcInst
        elif i + 2 < n and line[i + 1] == '!' and isAsciiAlpha(line[i + 2]):
          let j = scanNameEnd(line, i + 2)
          put(i, j, tkPreproc)
          i = j
          st = stDecl
        elif i + 2 < n and line[i + 1] == '/' and isTagNameStart(line[i + 2]):
          let j = scanNameEnd(line, i + 3)
          put(i, i + 2, tkPunct)
          put(i + 2, j, tkKeyword)
          i = j
          pendingRaw = RawNone
          st = stTag
        elif i + 1 < n and isTagNameStart(line[i + 1]):
          let j = scanNameEnd(line, i + 2)
          put(i, i + 1, tkPunct)
          put(i + 1, j, tkKeyword)
          if h.fHtml:
            pendingRaw = rawTagKind(line, i + 1, j)
          i = j
          st = stTag
        else:
          put(i, i + 1, tkText)
          inc i
      elif c == '&':
        let e = scanEntityEnd(line, i)
        if e > 0:
          put(i, e, tkChar)
          i = e
        else:
          put(i, i + 1, tkText)
          inc i
      else:
        var j = i + 1
        while j < n and line[j] notin {'<', '&'}:
          inc j
        put(i, j, tkText)
        i = j

  result = encodeState(st, pendingRaw)

proc newMarkupHighlighter*(m: CodeModel = nil, html = false): MarkupHighlighter =
  ## Creates an XML highlighter (or HTML highlighter when `html = true`) and
  ## attaches it to `m` when provided.
  result = MarkupHighlighter(fHtml: html)
  if m != nil:
    result.attach(m)
