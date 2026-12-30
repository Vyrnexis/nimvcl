## NIF form files (`.nif`), the form file format: reader and writer for the
## `NfmNode` tree. The reader works in the Nim VM (it runs inside `loadForm`),
## the writer is for run time. The legacy `.nfm` format is only imported
## (`nfmToNif`). See docs/guide/form-files.md ("NIF form files")
## for the format; in short:
##
## ```
## (.nif27)
## (form :LoginForm Form
##   (caption "Sign in")
##   (font (size 22) (style (set fsBold)))
##   (color (rgb 0x336699))
##   (visible (false))
##   (object :okButton Button
##     (anchors (set akRight akBottom))))
## ```
##
## The NIF syntax itself is read by Nimony's `nifreader` (vendored in
## `private/nif`), and the writer escapes strings and identifiers with
## `nifbuilder`.

when (NimMajor, NimMinor) < (2, 4):
  # `loadForm` runs the NIF reader in the compile-time VM, which needs Nim 2.4's
  # pointer support (Nim 2.2's VM cannot compare or dereference pointers)
  {.error: "nimvcl needs Nim 2.4 or newer (NIF form files are read at compile time)".}

import std/[strutils, os, tables]
import ./nfmsyntax
import ../private/nif/[nifreader, nifbuilder, stringviews]

const
  reservedValueTags = ["set", "list", "rgb", "rgba", "true", "false", "float"]
    ## Tags that make a property's content a value; any other tag starts a group
    ## of sub-properties (`(font (size 22))`).

# ------------------------------------------------------------------ reading

type
  SxKind = enum
    sxTag, sxIdent, sxSymDef, sxSym, sxInt, sxFloat, sxStr, sxEmpty, sxOther

  Sx = ref object
    ## One NIF node: a tag with children, or an atom.
    kind: SxKind
    text: string        ## tag name / identifier / decoded string / number text
    kids: seq[Sx]
    pos: int            ## byte offset of the node's first character
    isGroup: bool       ## (writer) a group of sub-properties, not a value

  PosMap = object
    ## Byte offsets to 1-based line/col (columns count bytes).
    text: string
    off, line, col: int

proc nifFail(fileName: string, line, col: int, msg: string) {.noreturn.} =
  let e = newException(NfmError,
    (if fileName.len > 0: fileName & ":" else: "") &
    (if line > 0: $line & ":" & $col & ": " else: "") & msg)
  e.fileName = fileName
  e.line = line
  e.col = col
  raise e

proc lineCol(m: var PosMap, off: int): tuple[line, col: int] =
  ## Offsets are asked for in (mostly) increasing order; a smaller one restarts.
  if off < m.off:
    m.off = 0
    m.line = 1
    m.col = 1
  while m.off < off and m.off < m.text.len:
    if m.text[m.off] == '\n':
      inc m.line
      m.col = 1
    else:
      inc m.col
    inc m.off
  (m.line, m.col)

type
  NifCtx = object
    fileName: string
    pm: PosMap

proc fail(c: var NifCtx, off: int, msg: string) {.noreturn.} =
  let (l, k) = c.pm.lineCol(off)
  nifFail(c.fileName, l, k, msg)

proc describe(s: Sx): string =
  case s.kind
  of sxTag: "`(" & s.text & "`"
  of sxIdent: "the identifier `" & s.text & "`"
  of sxSymDef: "the name `:" & s.text & "`"
  of sxSym: "the symbol `" & s.text & "`"
  of sxInt, sxFloat: "the number `" & s.text & "`"
  of sxStr: "a string"
  of sxEmpty: "`.`"
  of sxOther: "an unsupported token"

proc unescape(s: string): string =
  ## The `\xx` / `\n`... escapes of a tag name (the reader leaves those raw).
  if '\\' notin s: return s
  proc hexv(c: char): int =
    case c
    of '0'..'9': ord(c) - ord('0')
    of 'A'..'F': ord(c) - ord('A') + 10
    else: -1
  var i = 0
  while i < s.len:
    if s[i] != '\\' or i + 1 >= s.len:
      result.add s[i]
      inc i
    else:
      case s[i + 1]
      of 'n': result.add '\n'; i += 2
      of 't': result.add '\t'; i += 2
      of 'r': result.add '\r'; i += 2
      of '|': result.add '\\'; i += 2
      of '^': result.add '"'; i += 2
      else:
        if i + 2 < s.len and hexv(s[i + 1]) >= 0 and hexv(s[i + 2]) >= 0:
          result.add char(hexv(s[i + 1]) * 16 + hexv(s[i + 2]))
          i += 3
        else:
          result.add s[i]
          inc i

proc checkEscapes(c: var NifCtx, raw: string, start: int) =
  ## NIF escapes are `\n \t \r \| \^` and `\` plus two upper-case hex digits.
  ## The reader would turn anything else into some other byte without a word.
  var i = 0
  while i < raw.len:
    if raw[i] != '\\':
      inc i
      continue
    let body = raw.substr(i + 1, min(i + 2, raw.len - 1))
    if body.len >= 1 and body[0] in {'n', 't', 'r', '|', '^'}:
      i += 2
    elif body.len == 2 and body[0] in {'0'..'9', 'A'..'F'} and body[1] in {'0'..'9', 'A'..'F'}:
      i += 3
    else:
      c.fail(start, "bad escape `\\" & body & "`: NIF escapes are `\\` and two upper-case " &
             "hex digits (`\\2E`), or one of `\\n \\t \\r \\| \\^`")

proc checkName(c: var NifCtx, tok: ExpandedToken, start: int) =
  ## Validates an identifier, symbol or name token: its escapes
  ## must be valid. A symbol that ends in `.` would get the module name
  ## appended by the reader (there is none), so it is refused.
  let raw = $tok.data
  if tok.tk in {Symbol, SymbolDef} and raw.len > 0 and raw[^1] == '.':
    c.fail(start, "a name cannot end in `.` (got `" & raw & "`)")
  c.checkEscapes(raw, start)

const maxNifDepth = 256
  ## Deepest nesting of tags the reader accepts (readProp/readObject recurse
  ## once per level, so a hostile file must not make them overflow the stack).

proc isDottedIdent(s: string): bool =
  ## `isNimIdent` segments joined by single dots (`Module.name`), which is what
  ## an identifier value of an older form file can look like.
  var start = 0
  while true:
    var stop = start
    while stop < s.len and s[stop] != '.': inc stop
    if not isNimIdent(s.substr(start, stop - 1)): return false
    if stop >= s.len: return true
    start = stop + 1

proc readTree(c: var NifCtx, r: var Reader): Sx =
  ## Reads the whole file into one tree under a nameless top node.
  result = Sx(kind: sxTag)
  var stack = @[result]
  var prevEnd = r.offset
  var tok: ExpandedToken
  let text = c.pm.text
  while true:
    r.next(tok)
    # the token starts at the first non-blank byte after the previous token
    var start = prevEnd
    while start < text.len and text[start] in {' ', '\t', '\r', '\n'}: inc start
    prevEnd = r.offset
    template add(n: Sx) =
      stack[^1].kids.add n
    case tok.tk
    of EofToken:
      if stack.len > 1:
        c.fail(stack[^1].pos, "missing `)` for the `(" & stack[^1].text & "` opened here")
      break
    of ParLe:
      c.checkEscapes($tok.data, start)
      let n = Sx(kind: sxTag, text: unescape($tok.data), pos: start)
      add n
      stack.add n
      if stack.len - 1 > maxNifDepth:    # `stack[0]` is the synthetic top node
        c.fail(start, "the form is nested too deeply (more than " & $maxNifDepth & " levels)")
    of ParRi:
      if stack.len <= 1: c.fail(start, "unexpected `)`")
      discard stack.pop()
    of DotToken: add Sx(kind: sxEmpty, text: ".", pos: start)
    of Ident:
      c.checkName(tok, start)
      add Sx(kind: sxIdent, text: r.decodeStr(tok), pos: start)
    of Symbol:
      c.checkName(tok, start)
      add Sx(kind: sxSym, text: r.decodeStr(tok), pos: start)
    of SymbolDef:
      c.checkName(tok, start)
      add Sx(kind: sxSymDef, text: r.decodeStr(tok), pos: start)
    of StringLit:
      c.checkEscapes($tok.data, start)
      add Sx(kind: sxStr, text: r.decodeStr(tok), pos: start)
    of IntLit: add Sx(kind: sxInt, text: $tok.data, pos: start)
    of FloatLit: add Sx(kind: sxFloat, text: $tok.data, pos: start)
    of UIntLit:
      c.fail(start, "unsigned number `" & $tok.data & "` is not supported (use a plain integer)")
    of CharLit:
      c.fail(start, "a character literal is not supported here (use a string)")
    else:
      if start < text.len and text[start] == '#':
        c.fail(start, "a `#...#` comment must directly follow a tag or value, as in " &
               "`(caption#note# \"x\")`; a comment on its own is not allowed")
      c.fail(start, "unexpected input here (malformed NIF)")

proc hexColorDigits(lit: string, n: int): string =
  ## The `n` hex digits of a `0x...` literal (`_` separators dropped), or "".
  if lit.len < 3 or lit[0] != '0' or lit[1] notin {'x', 'X'}: return ""
  for i in 2 ..< lit.len:
    if lit[i] in {'0'..'9', 'a'..'f', 'A'..'F'}: result.add lit[i]
    elif lit[i] != '_': return ""
  if result.len != n: result = ""

proc colorDigits(c: string): string =
  ## `#rgb`/`#rgba` expanded to `rrggbb`/`rrggbbaa`; "" if `c` is no colour.
  if c.len notin [4, 5, 7, 9] or c[0] != '#': return ""
  for i in 1 ..< c.len:
    if c[i] notin {'0'..'9', 'a'..'f', 'A'..'F'}: return ""
  if c.len <= 5:
    for i in 1 ..< c.len: result.add c[i] & c[i]
  else:
    result = c[1 .. ^1]

proc isFloatText(s: string): bool =
  ## Decimal digits may be separated by one underscore, as in NIF atoms.
  if '_' in s:
    for i, ch in s:
      if ch == '_' and (i == 0 or i == s.high or
          s[i - 1] notin Digits or s[i + 1] notin Digits): return false
    return isFloatText(s.replace("_", ""))
  var i = 0
  if i < s.len and s[i] == '-': inc i
  var n = 0
  while i < s.len and s[i] in {'0'..'9'}: inc i; inc n
  if n == 0: return false
  if i < s.len and s[i] == '.':
    inc i
    n = 0
    while i < s.len and s[i] in {'0'..'9'}: inc i; inc n
    if n == 0: return false
  if i < s.len and s[i] in {'e', 'E'}:
    inc i
    if i < s.len and s[i] in {'+', '-'}: inc i
    n = 0
    while i < s.len and s[i] in {'0'..'9'}: inc i; inc n
    if n == 0: return false
  i == s.len

proc isBareFloat(s: string): bool =
  ## Whether a float's text can be written as a bare NIF number that reads back
  ## as a float: it needs a `.` or an upper-case exponent mark (`1` would be an
  ## integer, `1e5` is not a NIF number).
  s.isFloatText and 'e' notin s and ('.' in s or 'E' in s)

proc shapeIsValue(s: Sx): bool =
  ## Whether the compound `s` has the shape of a reserved value tag.
  if s.kind != sxTag: return false
  case s.text
  of "true", "false": s.kids.len == 0
  of "float": s.kids.len == 1 and s.kids[0].kind == sxStr
  of "rgb", "rgba": s.kids.len == 1 and s.kids[0].kind == sxInt
  of "set":
    for k in s.kids:
      if k.kind != sxIdent: return false
    true
  of "list":
    for k in s.kids:
      if k.kind != sxStr: return false
    true
  else: false

proc looksLikeValue(s: Sx): bool =
  ## A compound with a reserved value tag whose children are all atoms: a value,
  ## or a malformed one (never a group of sub-properties, which nest compounds).
  if s.kind != sxTag or s.text notin reservedValueTags: return false
  for k in s.kids:
    if k.kind == sxTag: return false
  true

proc toValue(c: var NifCtx, s: Sx): NfmValue =
  ## `s` is an atom, or a compound for which `shapeIsValue` holds.
  let (l, k) = c.pm.lineCol(s.pos)
  result.line = l
  result.col = k
  case s.kind
  of sxInt:
    result.kind = nvInt
    result.text = s.text
  of sxFloat:
    result.kind = nvFloat
    result.text = s.text
  of sxStr:
    result.kind = nvString
    result.text = s.text
  of sxIdent:
    # a `.` in an identifier is only possible escaped (`a\2Eb`); a bare one
    # makes a symbol (below)
    if not isDottedIdent(s.text):
      c.fail(s.pos, "expected an identifier (letters, digits and `_`, not starting with " &
             "a digit), got `" & s.text.escape & "`")
    result.kind = nvIdent
    result.text = s.text
  of sxSym:
    c.fail(s.pos, "a value cannot contain `.` (got `" & s.text & "`)")
  of sxSymDef:
    c.fail(s.pos, "expected a value, got the name `:" & s.text & "`")
  of sxEmpty:
    c.fail(s.pos, "expected a value, got `.`")
  of sxOther:
    c.fail(s.pos, "expected a value")
  of sxTag:
    case s.text
    of "true", "false":
      result.kind = nvBool
      result.text = s.text
    of "rgb", "rgba":
      let t = s.kids[0].text
      let n = if s.text == "rgb": 6 else: 8
      let d = hexColorDigits(t, n)
      if d.len == 0:
        c.fail(s.kids[0].pos, "bad colour `" & t & "`: expected `(" & s.text & " 0x" &
               (if n == 6: "RRGGBB" else: "RRGGBBAA") & ")`")
      result.kind = nvColor
      result.text = "#" & d
    of "float":
      let t = s.kids[0].text
      if not isFloatText(t):
        c.fail(s.kids[0].pos, "bad float `" & t & "`")
      result.kind = nvFloat
      result.text = t
    of "set":
      result.kind = nvSet
      for e in s.kids:
        if not isDottedIdent(e.text):
          c.fail(e.pos, "expected an identifier (letters, digits and `_`) in the set, " &
                 "got `" & e.text.escape & "`")
        result.items.add e.text
    of "list":
      result.kind = nvList
      for e in s.kids: result.items.add e.text
    else:
      c.fail(s.pos, "expected a value")

proc readProp(c: var NifCtx, s: Sx, prefix: string, props: var seq[NfmProp]) =
  ## `s` is `(name value)` or a group `(name (sub value) ...)`.
  let name = prefix & s.text
  # a flat property written for an ambiguous group is `(font\2Ecolor ...)`: the
  # name is a path of identifiers, every segment is pasted into generated code
  if not isDottedIdent(s.text):
    c.fail(s.pos, "`" & s.text.escape & "` is not a valid property name (use letters, " &
           "digits and `_`, not starting with a digit)")
  if s.kids.len == 0:
    c.fail(s.pos, "the property `" & name & "` has no value")
  if s.kids.len == 1:
    let v = s.kids[0]
    if v.kind == sxTag and v.looksLikeValue and not shapeIsValue(v):
      c.fail(v.pos, "invalid `(" & v.text & "` value for the property `" & name & "`" &
             (case v.text
              of "true", "false": " (it takes no arguments)"
              of "float": " (expected one string)"
              of "rgb": " (expected one hex number like 0x336699)"
              of "rgba": " (expected one hex number like 0x336699CC)"
              of "set": " (expected identifiers)"
              else: " (expected strings)"))
    if v.kind != sxTag or shapeIsValue(v):
      let (l, k) = c.pm.lineCol(s.pos)
      props.add NfmProp(name: name, value: c.toValue(v), line: l, col: k)
      return
  # a group of sub-properties
  for sub in s.kids:
    if sub.kind != sxTag:
      c.fail(sub.pos, "the property `" & name & "` takes one value, got " & describe(sub))
    c.readProp(sub, name & ".", props)

proc frameError(n: NfmNode, isRoot: bool): string =
  if (n.frameSource.len > 0 or n.overrides.len > 0) and n.children.len > 0:
    return "a linked Frame accepts overrides, not local children"
  if n.overrides.len > 0 and n.frameSource.len == 0 and
     (isRoot or not n.inherited or n.className != "Frame"):
    return "override requires a frameSource"
  result = ""

proc readObject(c: var NifCtx, s: Sx, isRoot, inheritedTree: bool): NfmNode =
  ## `s` is `(form|object|inherited name Class props... children...)`.
  let (l, k) = c.pm.lineCol(s.pos)
  result = NfmNode(line: l, col: k, inherited: s.text == "inherited")
  if s.kids.len < 2:
    c.fail(s.pos, "`(" & s.text & "` needs a name (`:name`, or `.`) and a class name")
  let nm = s.kids[0]
  case nm.kind
  of sxSymDef:
    if '.' in nm.text: c.fail(nm.pos, "an object name cannot contain `.`")
    if not isNimIdent(nm.text):
      c.fail(nm.pos, "`" & nm.text.escape & "` is not a valid object name (use letters, " &
             "digits and `_`, not starting with a digit)")
    result.name = nm.text
  of sxEmpty: discard
  else:
    c.fail(nm.pos, "expected `:name` (or `.` for an unnamed object) after `(" & s.text &
           "`, got " & describe(nm))
  if result.inherited and result.name.len == 0:
    c.fail(s.pos, "an `inherited` object needs a name (`(inherited :name Class`)")
  let cl = s.kids[1]
  if cl.kind != sxIdent:
    c.fail(cl.pos, "expected a class name, got " & describe(cl))
  if '.' in cl.text: c.fail(cl.pos, "a class name cannot contain `.`")
  if not isNimIdent(cl.text):
    c.fail(cl.pos, "`" & cl.text.escape & "` is not a valid class name (use letters, " &
           "digits and `_`, not starting with a digit)")
  result.className = cl.text
  for i in 2 ..< s.kids.len:
    let e = s.kids[i]
    if e.kind != sxTag:
      c.fail(e.pos, "expected a property `(name value)` or an `(object ...)`, got " & describe(e))
    case e.text
    of "frameSource":
      if isRoot or result.inherited or result.className != "Frame" or result.name.len == 0 or
         result.frameSource.len > 0 or e.kids.len != 1 or e.kids[0].kind != sxStr:
        c.fail(e.pos, "frameSource requires a named Frame instance and one NIF path")
      result.frameSource = e.kids[0].text.replace('\\', '/')
      if result.frameSource.isAbsolute or not result.frameSource.toLowerAscii().endsWith(".nif"):
        c.fail(e.pos, "frameSource expects a relative .nif path")
    of "override":
      let item = c.readObject(e, false, false)
      if item.name.len == 0 or item.children.len > 0 or item.overrides.len > 0 or
         item.frameSource.len > 0:
        c.fail(e.pos, "override requires a named child and properties only")
      for prev in result.overrides:
        if prev.name == item.name: c.fail(e.pos, "duplicate override for " & item.name)
      item.inherited = true
      result.overrides.add(item)
    of "object":
      result.children.add c.readObject(e, false, inheritedTree)
    of "inherited":
      if not inheritedTree:
        c.fail(e.pos, "`(inherited` is only allowed in a form that has an `(ancestor \"file.nif\")` " &
               "(an inherited form)")
      result.children.add c.readObject(e, false, inheritedTree)
    of "form":
      c.fail(e.pos, "`(form` is only allowed as the root object")
    else:
      c.readProp(e, "", result.props)
  let problem = frameError(result, isRoot)
  if problem.len > 0: c.fail(s.pos, problem)

proc stripBom(text: string): string =
  if text.len >= 3 and text[0] == '\xEF' and text[1] == '\xBB' and text[2] == '\xBF':
    text.substr(3)
  else: text

proc checkDirectives(c: var NifCtx): int =
  ## The reader skips what it does not know in the `(.nif27)` lines at the top, and
  ## so may take the text after them for something else than `checkNumbers` does.
  ## Only plain words, numbers and strings pass. Returns where the form starts.
  let s = c.pm.text
  result = 0
  while true:
    while result < s.len and s[result] in Whitespace: inc result
    if not s.continuesWith("(.", result): return
    let start = result
    let isIndex = s.continuesWith("(.indexat", result)
    inc result
    while result < s.len and s[result] != ')':
      let first = result
      case s[result]
      of '"':
        result = s.find('"', result + 1)
        if result < 0: c.fail(first, "the string has no end")
        inc result
      of Whitespace: inc result
      of Letters, Digits, '.', '_', '-', '+':
        while result < s.len and s[result] in Letters + Digits + {'.', '_', '-', '+'}:
          inc result
        if isIndex and first > start + 1 and result - first > 15:
          c.fail(first, "the index position is out of range")
      else: c.fail(result, "unexpected `" & s[result] & "` in a directive")
    if result >= s.len: c.fail(start, "the directive has no end")
    # The vendor reader consumes the closing parenthesis as the missing
    # argument and then skips the whole form looking for another one.
    if isIndex or s.continuesWith("(.unusedname", start):
      let directive = s[start + 1 ..< result].strip()
      if directive in [".indexat", ".unusedname"]:
        c.fail(start, directive & " needs an argument")
    inc result

proc checkNumbers(c: var NifCtx) =
  ## The reader ends the program, or raises a Defect, for a number that is out of
  ## range in a line info suffix (`@col,line,file`) or an `(.indexat` directive.
  ## Neither says anything in a form file, so look before it reads them.
  let s = c.pm.text
  var i = c.checkDirectives()
  while i < s.len:
    case s[i]
    of '"', '#':                            # a string or comment
      let stop = s.find(s[i], i + 1)
      if stop < 0: return                  # the reader reports it
      i = stop + 1
    of '@', '~':
      let at = i
      if s[i] == '@': inc i
      for part in 0 .. 1:                  # column, line
        if i < s.len and s[i] == '~': inc i
        let first = i
        while i < s.len and s[i] in Letters + Digits: inc i
        if i - first > 5: c.fail(at, "the line information is out of range")
        if i >= s.len or s[i] != ',': break
        inc i
        if part == 1:                      # the file name, up to where the reader ends it
          while i < s.len and s[i] notin Whitespace + {'(', ')', '[', ']', '{', '}', '~',
                                                       '#', '\'', '"', ':', '@'}: inc i
      if i == at: inc i
    else: inc i

proc parseNifForm*(text: string, fileName = ""): NfmNode =
  ## Parses a `.nif` form file into its root object. Raises `NfmError` with the
  ## position of the problem (`file:line:col: message`, 1-based). A leading
  ## `(.nif27)` directive is optional. A `#...#` comment is allowed only
  ## directly after a tag or value (`(caption#note# "x")`) and is ignored; one
  ## on its own is an error.
  var c = NifCtx(fileName: fileName,
                 pm: PosMap(text: stripBom(text), line: 1, col: 1))
  c.checkNumbers()
  var r = openFromBuffer(c.pm.text, "")
  let top = c.readTree(r)
  if top.kids.len == 0:
    nifFail(fileName, 1, 1, "a form file starts with `(form :Name Class`, got end of file")
  let rootSx = top.kids[0]
  if rootSx.kind != sxTag or rootSx.text != "form":
    c.fail(rootSx.pos, "a form file starts with `(form :Name Class` (the root object), got " &
           describe(rootSx))
  if top.kids.len > 1:
    c.fail(top.kids[1].pos, "unexpected " & describe(top.kids[1]) &
           " after the end of the root object")
  # an inherited form names its ancestor: `(ancestor "unit1.nif")`
  var hasAncestor = false
  for e in rootSx.kids:
    if e.kind == sxTag and e.text == "ancestor":
      if hasAncestor:
        c.fail(e.pos, "duplicate `ancestor`: a form has one ancestor")
      hasAncestor = true
      if e.kids.len != 1 or e.kids[0].kind != sxStr or e.kids[0].text.len == 0:
        c.fail(if e.kids.len > 0: e.kids[0].pos else: e.pos,
               "`ancestor` expects the path of the ancestor form file, like \"unit1.nif\"")
  result = c.readObject(rootSx, true, hasAncestor)
  if hasAncestor:
    for i, p in result.props:
      if p.name == "ancestor":
        if p.value.kind != nvString or p.value.text.len == 0:
          nifFail(fileName, p.value.line, p.value.col,
                  "`ancestor` expects the path of the ancestor form file, like \"unit1.nif\"")
        result.ancestor = p.value.text.replace('\\', '/')
        result.props.delete(i)
        break
    result.inherited = true

# ------------------------------------------------------------------ writing

proc strLit(s: string): string =
  ## `s` as a NIF string literal. Only what a string needs is escaped (`\xx`,
  ## upper-case hex): `"`, `\`, the control bytes below 0x20 and 0x7F. Parentheses,
  ## quotes, `#`, `:` and UTF-8 are no problem inside a string and stay readable.
  const hex = "0123456789ABCDEF"
  result = "\""
  for c in s:
    if c < ' ' or c in {'"', '\\', '\x7F'}:
      result.add '\\'
      result.add hex[ord(c) shr 4 and 0xF]
      result.add hex[ord(c) and 0xF]
    else:
      result.add c
  result.add '"'

proc identText(s: string): string =
  if s.len == 0:
    raise newException(NfmError, "cannot write an empty identifier")
  var b = open(s.len + 8)
  b.addIdent s
  b.extract

proc valueIdentText(s: string): string =
  ## An identifier *value* (enum, handler, object reference, set item): the
  ## reader only accepts (dotted) identifiers there, so the writer refuses the rest.
  if not isDottedIdent(s):
    raise newException(NfmError, "`" & s & "` cannot be written as an identifier value " &
                       "(use letters, digits and `_`, not starting with a digit)")
  identText(s)

proc nameText(s: string): string =
  ## `:name`; the reader only accepts an identifier there, so the writer
  ## refuses anything else.
  if not isNimIdent(s):
    raise newException(NfmError, "`" & s & "` cannot be written as an object name " &
                       "(use letters, digits and `_`, not starting with a digit)")
  ":" & identText(s)

proc classText(s: string): string =
  if not isNimIdent(s):
    raise newException(NfmError, "`" & s & "` cannot be written as a class name " &
                       "(use letters, digits and `_`, not starting with a digit)")
  identText(s)

proc isIntegerText(s: string): bool =
  # Check a single signed atom without converting it to a machine-sized int.
  if s.len == 0 or s[0] notin Digits + {'-'} or
      not s.allCharsInSet(HexDigits + {'-', 'x', 'o', '_'}): return false
  var r = openFromBuffer(s, "")
  var tok = default(ExpandedToken)
  r.next(tok)
  result = tok.tk == IntLit and tok.data.len == s.len

proc valueText(v: NfmValue): string =
  case v.kind
  of nvInt:
    if not isIntegerText(v.text): raise newException(NfmError, "invalid integer: " & v.text)
    result = v.text
  of nvFloat:
    if not isFloatText(v.text): raise newException(NfmError, "invalid float: " & v.text)
    # NIF floats have a `.` or an upper-case `E`: the text of anything else (a
    # lower-case `e`, no `.` as in `1`) stays exact as `(float "1.5e-05")`
    if isBareFloat(v.text): result = v.text
    else: result = "(float " & strLit(v.text) & ")"
  of nvBool:
    if v.text notin ["true", "false"]: raise newException(NfmError, "invalid boolean: " & v.text)
    result = "(" & v.text & ")"
  of nvString: result = strLit(v.text)
  of nvIdent: result = valueIdentText(v.text)
  of nvColor:
    let d = colorDigits(v.text)
    if d.len == 6: result = "(rgb 0x" & d & ")"
    elif d.len == 8: result = "(rgba 0x" & d & ")"
    else: raise newException(NfmError, "not a colour: " & v.text)
  of nvSet:
    result = "(set"
    for e in v.items: result.add " " & valueIdentText(e)
    result.add ")"
  of nvList:
    result = "(list"
    for e in v.items: result.add " " & strLit(e)
    result.add ")"

proc leafSx(tag: string, v: NfmValue): Sx =
  ## Only the shape matters for the ambiguity check, `text` carries the source.
  let kid =
    case v.kind
    of nvBool: Sx(kind: sxTag, text: v.text)
    of nvColor:
      Sx(kind: sxTag, text: (if colorDigits(v.text).len == 8: "rgba" else: "rgb"),
         kids: @[Sx(kind: sxInt)])
    of nvSet:
      var k = Sx(kind: sxTag, text: "set")
      for _ in v.items: k.kids.add Sx(kind: sxIdent)
      k
    of nvList:
      var k = Sx(kind: sxTag, text: "list")
      for _ in v.items: k.kids.add Sx(kind: sxStr)
      k
    of nvFloat:
      if v.text.isBareFloat: Sx(kind: sxFloat)
      else: Sx(kind: sxTag, text: "float", kids: @[Sx(kind: sxStr)])
    of nvInt: Sx(kind: sxInt)
    of nvString: Sx(kind: sxStr)
    of nvIdent: Sx(kind: sxIdent)
  Sx(kind: sxTag, text: tag, kids: @[kid])

type Segs = tuple[segs: seq[string], value: NfmValue]

proc buildLevel(ps: seq[Segs], lo, hi, depth: int): seq[Sx] =
  ## The children at nesting `depth` of the props `lo ..< hi`, which all share
  ## their first `depth` path segments. Order is kept: only neighbours merge.
  var i = lo
  while i < hi:
    let seg = ps[i].segs[depth]
    if ps[i].segs.len == depth + 1:
      var l = leafSx(seg, ps[i].value)
      l.pos = i                       # index of the prop (text is rebuilt from it)
      result.add l
      inc i
    else:
      var j = i
      while j < hi and ps[j].segs.len > depth + 1 and ps[j].segs[depth] == seg: inc j
      result.add Sx(kind: sxTag, text: seg, isGroup: true,
                    kids: buildLevel(ps, i, j, depth + 1))
      i = j

proc ambiguous(s: Sx): bool =
  ## A group the reader would take for a value: `(a (list "x"))`.
  if not s.isGroup: return false
  if s.kids.len == 1 and s.kids[0].looksLikeValue: return true
  for k in s.kids:
    if ambiguous(k): return true

proc propText(ps: seq[Segs], s: Sx): string =
  ## Source text of a built node. Leaves look their value up by prop index.
  if not s.isGroup:
    return "(" & identText(s.text) & " " & valueText(ps[s.pos].value) & ")"
  result = "(" & identText(s.text)
  for k in s.kids: result.add " " & propText(ps, k)
  result.add ")"

proc writeProps(o: var string, props: seq[NfmProp], ancestor: string, depth: int) =
  let indent = repeat("  ", depth)
  var ps: seq[Segs]
  if ancestor.len > 0:
    ps.add (@["ancestor"], nfmString(ancestor))
  for p in props:
    ps.add (p.name.split('.'), p.value)
  var i = 0
  while i < ps.len:
    var j = i + 1
    if ps[i].segs.len > 1:
      while j < ps.len and ps[j].segs.len > 1 and ps[j].segs[0] == ps[i].segs[0]: inc j
    # A root group called ancestor is metadata, even when all its leaves
    # are ordinary properties. Keep these names flat.
    var flat = depth == 1 and ps[i].segs[0] == "ancestor" and ps[i].segs.len > 1
    for k in i ..< j:
      let v = ps[k].value
      let compound = v.kind in {nvBool, nvColor, nvSet, nvList} or
                     (v.kind == nvFloat and not isBareFloat(v.text))
      let available = maxNifDepth - depth - ord(compound)
      if available < 1:
        raise newException(NfmError, "the property exceeds the NIF nesting limit")
      if ps[k].segs.len > available: flat = true
    var tops: seq[Sx] = @[]
    if not flat:
      tops = buildLevel(ps, i, j, 0)
      for t in tops:
        if ambiguous(t): flat = true
    if flat:
      # nesting would read back as a value: write each prop flat, with the
      # dots of its name escaped (`(font\2Ecolor "x")`)
      for k in i ..< j:
        o.add "\n" & indent & "(" & identText(ps[k].segs.join(".")) & " " &
              valueText(ps[k].value) & ")"
    else:
      for t in tops: o.add "\n" & indent & propText(ps, t)
    i = j

proc writeObject(o: var string, n: NfmNode, tag: string, depth: int) =
  let indent = repeat("  ", depth - 1)
  o.add indent & "(" & tag & " " & (if n.name.len > 0: nameText(n.name) else: ".") &
        " " & classText(n.className)
  if n.frameSource.len > 0:
    o.add "\n" & indent & "  (frameSource " & valueText(nfmString(n.frameSource)) & ")"
  writeProps(o, n.props, n.ancestor, depth)
  for item in n.overrides:
    o.add "\n"
    writeObject(o, item, "override", depth + 1)
  for ch in n.children:
    o.add "\n"
    writeObject(o, ch, (if ch.inherited: "inherited" else: "object"), depth + 1)
  o.add ")"

proc writeNifForm*(root: NfmNode): string =
  ## Canonical NIF text of a form tree: a `(.nif27)` header, then one node per
  ## line with two spaces per level, properties before child objects. Raises
  ## `NfmError` for a tree that has no NIF form (see the format notes in
  ## docs/guide/form-files.md).
  proc checkNode(n: NfmNode, depth: int, isOverride = false) =
    if n == nil: raise newException(NfmError, "cannot write a missing object")
    if depth == 1:
      if n.inherited != (n.ancestor.len > 0):
        raise newException(NfmError, "an inherited root must name its ancestor")
    elif n.ancestor.len > 0:
      raise newException(NfmError, "only a root object can name an ancestor")
    elif not isOverride and n.inherited and (not root.inherited or n.name.len == 0):
      raise newException(NfmError, "an inherited child needs a name and an inherited form")
    if depth > maxNifDepth or (depth == maxNifDepth and n.frameSource.len > 0):
      raise newException(NfmError, "the form is nested too deeply")
    for p in n.props:
      if not isDottedIdent(p.name):
        raise newException(NfmError, "`" & p.name & "` cannot be written as a property " &
                           "name (use letters, digits and `_`, not starting with a digit)")
      let top = p.name.split('.')[0]
      if top in ["object", "inherited", "form", "override", "frameSource"]:
        raise newException(NfmError, "a property called `" & top & "` cannot be written " &
                           "as NIF (the reader would take it for an object)")
    if n.frameSource.len > 0:
      if depth == 1 or n.inherited or n.className != "Frame" or n.name.len == 0:
        raise newException(NfmError, "frameSource requires a named Frame instance")
      let path = n.frameSource.replace('\\', '/')
      if path.isAbsolute or not path.toLowerAscii().endsWith(".nif"):
        raise newException(NfmError, "frameSource expects a relative .nif path")
    let problem = frameError(n, depth == 1)
    if problem.len > 0: raise newException(NfmError, problem)
    if isOverride and (n.name.len == 0 or n.children.len > 0 or
                       n.overrides.len > 0 or n.frameSource.len > 0):
      raise newException(NfmError, "override requires a named child and properties only")
    for i, item in n.overrides:
      checkNode(item, depth + 1, true)
      for j in 0 ..< i:
        if n.overrides[j].name == item.name:
          raise newException(NfmError, "duplicate override for " & item.name)
    for ch in n.children: checkNode(ch, depth + 1)
  checkNode(root, 1)
  for p in root.props:
    if p.name == "ancestor":
      raise newException(NfmError, "a property called `ancestor` on the root object " &
                         "cannot be written as NIF (it names the ancestor form there)")
  result = "(.nif27)\n"
  writeObject(result, root, "form", 1)
  result.add "\n"

# ---------------------------------------------------------------- dispatch

proc isNfmFile*(fileName: string): bool =
  ## Whether `fileName` names a legacy `.nfm` form file (by extension).
  fileName.len > 4 and fileName.toLowerAscii.endsWith(".nfm")

const nfmRetiredMsg* = ".nfm form files are no longer supported; convert it to NIF " &
  "with tools/nfm2nif.nim from the nimvcl repository " &
  "(or NimRAD's Project > Convert Forms to NIF...)"

proc nfmRetired(fileName: string) {.noreturn.} =
  let e = newException(NfmError, fileName & ": " & nfmRetiredMsg)
  e.fileName = fileName
  raise e

proc parseFormText*(text: string, fileName = ""): NfmNode =
  ## Parses NIF form text. `fileName` only names the text in error messages;
  ## text with no file name is NIF too. A `.nfm` file name raises `NfmError`
  ## (`<file>: .nfm form files are no longer supported; ...`): convert such
  ## files with `nfmToNif`.
  if isNfmFile(fileName):
    nfmRetired(fileName)
  parseNifForm(text, fileName)

proc parseFormFile*(path: string): NfmNode =
  ## Reads and parses a NIF form file (a `.nfm` one raises `NfmError`).
  if isNfmFile(path): nfmRetired(path)
  parseFormText(readFile(path), path)

proc frameDefinition*(instance: NfmNode, hostPath: string,
                      strict = true): tuple[path: string, root: NfmNode] =
  ## Resolve one instance relative to its containing NIF and validate its
  ## override targets before either loader starts assigning properties.
  let path = normalizedPath(hostPath.parentDir() / instance.frameSource)
  template reject(reason: string) =
    nifFail(hostPath, instance.line, instance.col, instance.frameSource & ": " & reason)
  if not fileExists(path): reject("frame source not found")
  let root = parseFormFile(path)
  if root.className != "Frame" or root.name.len == 0 or root.inherited:
    reject("expected a named Frame root")
  if strict:
    for item in instance.overrides:
      var found = false
      for child in walk(root):
        if child != root and child.name == item.name:
          if child.className != item.className: reject("wrong class for " & item.name)
          found = true
          break
      if not found: reject("unknown frame child " & item.name)
  result = (path, root)

# --------------------------------------------------------------- converting

proc nfmToNif*(text: string, fileName = "", rewriteAncestor = false): string =
  ## Converts legacy `.nfm` text to `.nif` text (the importer: `parseNfm`, then
  ## `writeNifForm`). With `rewriteAncestor`, an ancestor
  ## path ending in `.nfm` is changed to `.nif` (for when its file is converted
  ## too). Raises `NfmError` for text that is not a valid form.
  let root = parseNfm(text, fileName)
  if rewriteAncestor and root.ancestor.toLowerAscii.endsWith(".nfm"):
    root.ancestor = root.ancestor[0 ..< root.ancestor.len - 4] & ".nif"
  writeNifForm(root)

type
  NfmConversion* = object
    ## The result of converting one `.nfm` file with `convertNfmFiles`.
    path*: string      ## the `.nfm` file
    outPath*: string   ## the `.nif` file to write, next to it
    nif*: string       ## the converted text ("" on error)
    error*: string     ## "" when the file converted
    note*: string      ## about the ancestor, e.g. `ancestor x.nfm -> x.nif`

proc nfmKey(path: string): string =
  result = absolutePath(path).normalizedPath
  when defined(windows): result = result.toLowerAscii

proc convertNfmFiles*(paths: openArray[string]): seq[NfmConversion] =
  ## Converts a set of legacy `.nfm` files to `.nif` text, one result per path
  ## and in the same order; it writes nothing. Each file is read and parsed
  ## once. An inherited form whose `.nfm` ancestor (resolved against the
  ## descendant's folder) is in `paths` gets `(ancestor "x.nif")`, and fails
  ## with "its ancestor x.nfm did not convert" when that ancestor fails; an
  ## ancestor that is not in `paths` stays as it is (a note says so) and is
  ## refused when the form is loaded. Every result is checked to read back as
  ## the same tree. The caller decides what to write: all results without an
  ## error, or nothing when there is one. Distinct inputs targeting the same
  ## output are all errors, even if the caller permits overwriting files.
  result = @[]
  var trees = newSeq[NfmNode](paths.len)
  var outputs = initTable[string, int]()
  var keyIndex = initTable[string, int]()
  var ancestorOf = newSeq[int](paths.len)     # index in `paths` of the ancestor, or -1
  var ancestorName = newSeq[string](paths.len)  # the ancestor as the .nfm names it
  for i, path in paths:
    var r = NfmConversion(path: path)
    ancestorOf[i] = -1
    if not isNfmFile(path):
      r.error = "not a .nfm file"
    else:
      r.outPath = path[0 ..< path.len - 4] & ".nif"
      let k = nfmKey(path)
      if k in keyIndex:
        r.error = "listed more than once"
      else:
        keyIndex[k] = i
        # The output itself may not exist yet. Resolve its directory so two
        # paths through different directory links cannot overwrite each other.
        let (folder, file) = splitPath(r.outPath)
        let dest = try: nfmKey(expandFilename(if folder.len == 0: "." else: folder) / file)
                   except OSError: nfmKey(r.outPath)
        if dest in outputs:
          let first = outputs[dest]
          r.error = "conflicting output " & r.outPath & " with " & paths[first]
          result[first].error = "conflicting output " & r.outPath & " with " & path
          result.add r
          continue
        outputs[dest] = i
        try:
          trees[i] = parseNfm(readFile(path), path)
        except CatchableError as e:
          r.error = e.msg
    result.add r
  # link each inherited form to its ancestor in the set
  for i, path in paths:
    let t = trees[i]
    if result[i].error.len > 0 or t.ancestor.len == 0 or not isNfmFile(t.ancestor):
      continue
    let anc = t.ancestor.replace('\\', '/')
    let k = nfmKey(if anc.isAbsolute: anc else: absolutePath(path).parentDir / anc)
    if k in keyIndex:
      ancestorOf[i] = keyIndex[k]
      ancestorName[i] = t.ancestor
    else:
      result[i].note = "ancestor " & t.ancestor & " is not converted in this run; unchanged"
  for i in 0 ..< paths.len:
    if result[i].error.len > 0: continue
    let t = trees[i]
    try:
      if ancestorOf[i] >= 0:
        let was = t.ancestor
        t.ancestor = was[0 ..< was.len - 4] & ".nif"
        result[i].note = "ancestor " & was & " -> " & t.ancestor
      let nif = writeNifForm(t)
      if writeNifForm(parseNifForm(nif, result[i].outPath)) != writeNifForm(t):
        raise newException(NfmError, "internal error: the converted file does not read back the same")
      result[i].nif = nif
    except CatchableError as e:
      result[i].error = e.msg
  # a failed ancestor fails its descendants (to a fixed point)
  var changed = true
  while changed:
    changed = false
    for i in 0 ..< paths.len:
      let j = ancestorOf[i]
      if result[i].error.len == 0 and j >= 0 and result[j].error.len > 0:
        result[i].error = "its ancestor " & ancestorName[i] & " did not convert"
        result[i].nif = ""
        changed = true
