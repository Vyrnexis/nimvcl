## `CodeModel`: the text buffer behind `CodeEdit`. Pure Nim, no SDL, no
## drawing.
##
## Why not `MemoModel`? Memo normalises its input (control characters and
## invalid bytes are dropped, every line ending becomes "\n"), couples undo to
## one caret and walks the whole text on load. A code buffer must round-trip a
## file byte for byte where it can (line endings, trailing newline, tabs,
## control characters) and report what it had to repair. So `CodeModel` is its
## own type, built on the same proven representation: a `seq[string]` of lines.
## Measured against a lazily split buffer or a piece table, the eager line
## array loads 100 MB / 2M lines well inside one second in release mode (see
## `tests/tcodeperf.nim`), keeps `line(i)` a zero-copy `lent string` for the
## lexers and the painter, and keeps every edit O(size of the edit) plus a
## memmove of the line table when the line count changes.
##
## * Lines are UTF-8 without terminators; there is always at least one line.
##   Only "\n" separates lines. A "\r" directly before a "\n" is the CRLF
##   terminator and is stripped; a lone "\r" is a line break as well (see
##   `LoadReport.loneCr`).
##   `lineEnding` (dominant style: LF or CRLF), `mixedEndings` and
##   `trailingNewline` are detected on load and used by `toText` / `saveFile`,
##   so an untouched file is written back identically (a file with mixed
##   endings is normalised to the dominant one). A text that ends with a
##   newline simply has an empty last line, which is also what an editor
##   shows.
## * Encoding is UTF-8. Invalid bytes are replaced by U+FFFD on load (and on
##   every insert) and counted in `LoadReport.invalidBytes`; the model never
##   holds an invalid sequence, so a caret can always snap to a boundary.
## * A position is `CodePos = (line, col)`; `col` is a BYTE index, always
##   snapped to a codepoint boundary by every public operation. Tabs are
##   stored as-is; `tabWidth` plus `visualCol` / `colAtVisual` convert between
##   byte columns and screen columns (every codepoint is one cell; wide CJK
##   and combining marks are not special-cased yet).
## * The selection state is a `seq[Selection]` (at least one, the first is
##   the primary). Edits take explicit ranges, so several carets can be
##   edited inside one `beginGroup` .. `endGroup` (one undo step); the
##   convenience editors (`typeText`, `deleteBackward`, ...) work on the
##   primary selection.
## * Undo/redo is operation based (position + removed/inserted text), so its
##   cost does not depend on the document size. Steps restore the selections
##   from before / after. Typing coalesces while the typed character class
##   stays the same (a word, a run of spaces, a run of punctuation), runs of
##   Backspace and of Delete coalesce, everything else (paste, newline,
##   replace) is one step. `beginGroup` / `endGroup` merge any number of edits
##   into one step. Setting the selection or `breakGroup` ends coalescing.
## * Change notification: listeners get `(firstLine, oldCount, newCount)`:
##   the lines `firstLine ..< firstLine + oldCount` were replaced by
##   `newCount` lines. The highlighter cache and the fold map subscribe to it.

import std/syncio
import std/[strutils, os]
import ./[textutil, textencoding]
export textutil.snapIndex, textutil.prevBoundary, textutil.nextBoundary,
       textutil.snapCluster, textutil.prevCluster, textutil.nextCluster,
       textutil.runeCount, textutil.runeColOf, textutil.byteOfRuneCol,
       textutil.wordLeftIn, textutil.wordRightIn, textutil.wordRangeIn,
       textutil.identRangeIn, textutil.CharClass, textutil.charClass,
       textutil.isIdentRune, textutil.endOfInsert
export textencoding.TextEncoding, textencoding.encodingName

type
  CodePos* = tuple[line, col: int]

  Selection* = object
    ## `anchor` is the fixed end, `caret` the moving one.
    anchor*, caret*: CodePos

  LineEnding* = enum leLF, leCRLF

  LoadReport* = object
    bytes*, lines*: int
    invalidBytes*: int        ## bytes replaced by U+FFFD
    lineEnding*: LineEnding   ## the dominant style
    mixedEndings*: bool       ## both LF and CRLF terminators were present
    trailingNewline*: bool
    bom*: bool                ## the data started with a BOM (kept on save)
    encoding*: TextEncoding   ## detected or forced encoding of the file
    loneCr*: int              ## lone "\r" characters that were made line breaks

  EditKind* = enum
    ekOther       ## its own undo step
    ekTyping      ## coalesces with an adjacent run of the same character class
    ekDelBack     ## coalesces with Backspace runs
    ekDelFwd      ## coalesces with Delete runs

  SpliceKind* = enum
    skEdit        ## a new edit being recorded
    skUndo        ## an operation of a step being reverted
    skRedo        ## an operation of a step being reapplied

  ChangeHandler* = proc(firstLine, oldCount, newCount: int) {.closure.}

  Op = object
    pos: CodePos
    removed, inserted: string

  UndoStep = object
    id: int
    ops: seq[Op]
    selBefore, selAfter: seq[Selection]

  CodeModel* = ref object
    lines: seq[string]
    sels: seq[Selection]
    fTabWidth: int
    fLineEnding: LineEnding
    fEncoding: TextEncoding
    fMixed: bool
    fReadOnly: bool
    fBom: bool
    fVersion: int
    listeners: seq[tuple[id: int, cb: ChangeHandler]]
    nextListenerId: int
    undoStack, redoStack: seq[UndoStep]
    undoStart: int            ## steps before this index were dropped (trimmed lazily)
    undoBytes: int            ## stored text of the live undo steps
    nextStepId: int           ## monotonic id assigned to each new UndoStep
    groupDepth: int
    newStepPending: bool
    lastKind: EditKind
    lastClass: CharClass
    lastPos: CodePos
    pend: tuple[first, oldN, newN: int]   # changes recorded by spliceRaw
    hasPend: bool
    savedStep: int            ## undoStack.len at the last save (counted from the seq start); -1 = unreachable
    fModified: bool
    maxUndo: int
    maxUndoBytes: int
    onSelection*: proc()
    onSplice*: proc(a, b: CodePos, repl: string)
      ## Called before every raw replacement of [a, b) by `repl` (edits, undo
      ## and redo), so a view can move what is attached to lines (markers).
      ## While it runs, `spliceKind`, `spliceStepId` and `spliceOpIndex` say
      ## which history operation causes the replacement.
    spKind: SpliceKind
    spStep, spOp: int

const
  DefaultMaxUndo* = 10_000    ## undo steps a new model keeps (see `maxUndoSteps`)

# ------------------------------------------------------------------ helpers

func `<`*(a, b: CodePos): bool = a.line < b.line or (a.line == b.line and a.col < b.col)
func `<=`*(a, b: CodePos): bool = not (b < a)

func sel*(anchor, caret: CodePos): Selection = Selection(anchor: anchor, caret: caret)
func sel*(p: CodePos): Selection = Selection(anchor: p, caret: p)
func isEmpty*(s: Selection): bool = s.anchor == s.caret
func startPos*(s: Selection): CodePos = (if s.anchor < s.caret: s.anchor else: s.caret)
func endPos*(s: Selection): CodePos = (if s.anchor < s.caret: s.caret else: s.anchor)

proc normalizeInput(s: string): string =
  ## "\r\n" and lone "\r" become "\n"; invalid UTF-8 becomes U+FFFD.
  var bad = 0
  let t = repairUtf8(s, bad)
  if t.find('\r') < 0: return t
  result = newStringOfCap(t.len)
  var i = 0
  while i < t.len:
    if t[i] == '\r':
      if i + 1 < t.len and t[i + 1] == '\n': inc i
      result.add '\n'
    else: result.add t[i]
    inc i

# ----------------------------------------------------- columns, tabs, words

func visualCol*(line: string, col, tabWidth: int): int =
  ## Screen column of byte index `col` (tabs advance to the next multiple of
  ## `tabWidth`, every other codepoint is one cell).
  let tw = max(tabWidth, 1)
  var i = 0
  let stop = min(col, line.len)
  while i < stop:
    if line[i] == '\t': result = (result div tw + 1) * tw
    else: inc result
    i = nextBoundary(line, i)

func colAtVisual*(line: string, vcol, tabWidth: int, roundNearest = false): int =
  ## Byte index of the character at screen column `vcol`; past the end it is
  ## `line.len`. With `roundNearest` a column in the second half of a cell
  ## (a wide tab) selects the character after it.
  let tw = max(tabWidth, 1)
  var v = 0
  var i = 0
  while i < line.len:
    let w = if line[i] == '\t': (v div tw + 1) * tw - v else: 1
    if vcol < v + w:
      if roundNearest and vcol - v >= (w + 1) div 2: return nextBoundary(line, i)
      return i
    v += w
    i = nextBoundary(line, i)
  line.len

func visualWidth*(line: string, tabWidth: int): int = visualCol(line, line.len, tabWidth)

func indentWidth*(line: string, tabWidth: int): int =
  ## Screen width of the leading whitespace; -1 if the line is blank.
  let tw = max(tabWidth, 1)
  var v = 0
  for c in line:
    case c
    of ' ': inc v
    of '\t': v = (v div tw + 1) * tw
    of '\r', '\v', '\f': discard
    else: return v
  -1

# ------------------------------------------------------------------ queries

func lineCount*(m: CodeModel): int = m.lines.len
func line*(m: CodeModel, i: int): lent string = m.lines[i]
func lineLen*(m: CodeModel, i: int): int = m.lines[i].len
func docEnd*(m: CodeModel): CodePos = (m.lines.high, m.lines[m.lines.high].len)
func tabWidth*(m: CodeModel): int = m.fTabWidth
func lineEnding*(m: CodeModel): LineEnding = m.fLineEnding
func encoding*(m: CodeModel): TextEncoding = m.fEncoding
func mixedEndings*(m: CodeModel): bool = m.fMixed
func readOnly*(m: CodeModel): bool = m.fReadOnly
func hasBom*(m: CodeModel): bool = m.fBom
  ## A UTF-8 BOM was read with the text; `saveFile` / `saveCopy` write it again.
proc `hasBom=`*(m: CodeModel, v: bool) = m.fBom = v
func version*(m: CodeModel): int = m.fVersion
  ## Bumped by every change of the text.
func modified*(m: CodeModel): bool = m.fModified
func spliceKind*(m: CodeModel): SpliceKind = m.spKind
  ## Inside `onSplice`: whether the replacement is a new edit or the undo /
  ## redo of a recorded operation.
func spliceStepId*(m: CodeModel): int = m.spStep
  ## Inside `onSplice`: the unique id (see `undoTopId`) of the history step the
  ## replacement belongs to. For a new edit that is the step it is recorded in
  ## (a coalesced edit joins the previous step).
func spliceOpIndex*(m: CodeModel): int = m.spOp
  ## Inside `onSplice`: the index of the operation inside that step.
func canUndo*(m: CodeModel): bool = m.undoStack.len > m.undoStart
func canRedo*(m: CodeModel): bool = m.redoStack.len > 0
func undoTopId*(m: CodeModel): int =
  ## Unique id of the next step `undo` will revert, or 0 when `undo` cannot run.
  if m.undoStack.len > m.undoStart: m.undoStack[^1].id else: 0
func redoTopId*(m: CodeModel): int =
  ## Unique id of the next step `redo` will reapply, or 0 when `redo` cannot run.
  if m.redoStack.len > 0: m.redoStack[^1].id else: 0
func isLiveStep*(m: CodeModel, id: int): bool =
  ## Whether the step with this id is still in the undo or redo history (it is
  ## not once it was trimmed, discarded by a new edit or dropped). A view that
  ## keeps data per history step uses it to forget the data of dead steps.
  if id <= 0: return false
  # ids grow with the stack index on the undo stack and shrink on the redo stack
  var lo = m.undoStart
  var hi = m.undoStack.high
  while lo <= hi:
    let mid = (lo + hi) div 2
    let v = m.undoStack[mid].id
    if v == id: return true
    if v < id: lo = mid + 1 else: hi = mid - 1
  lo = 0
  hi = m.redoStack.high
  while lo <= hi:
    let mid = (lo + hi) div 2
    let v = m.redoStack[mid].id
    if v == id: return true
    if v > id: lo = mid + 1 else: hi = mid - 1
  false
func selections*(m: CodeModel): seq[Selection] = m.sels
func selection*(m: CodeModel): Selection = m.sels[0]
func caret*(m: CodeModel): CodePos = m.sels[0].caret
func anchor*(m: CodeModel): CodePos = m.sels[0].anchor
func hasSelection*(m: CodeModel): bool = not m.sels[0].isEmpty
func trailingNewline*(m: CodeModel): bool = m.lines.len > 1 and m.lines[m.lines.high].len == 0
proc `readOnly=`*(m: CodeModel, v: bool) = m.fReadOnly = v
func maxUndoSteps*(m: CodeModel): int = m.maxUndo
  ## The current cap on the undo steps kept (default `DefaultMaxUndo`).
proc `maxUndoSteps=`*(m: CodeModel, v: int) = m.maxUndo = max(v, 1)
proc `maxUndoBytes=`*(m: CodeModel, v: int) =
  ## Cap on the text kept in the undo history (default 64 MB); the oldest steps go first.
  m.maxUndoBytes = max(v, 1)
proc `tabWidth=`*(m: CodeModel, v: int) = m.fTabWidth = clamp(v, 1, 32)

func eolString*(e: LineEnding): string = (if e == leCRLF: "\r\n" else: "\n")

func snapPos*(m: CodeModel, p: CodePos): CodePos =
  ## Clamps to the document and snaps to a codepoint boundary.
  let l = clamp(p.line, 0, m.lines.high)
  if p.line < 0: return (0, 0)
  if p.line > m.lines.high: return m.docEnd
  (l, snapIndex(m.lines[l], p.col))

func textBetween*(m: CodeModel, a, b: CodePos): string =
  ## The text of [a, b) with "\n" separators.
  let a = m.snapPos(a)
  let b = m.snapPos(b)
  if b <= a: return ""
  if a.line == b.line: return m.lines[a.line][a.col ..< b.col]
  result = m.lines[a.line][a.col .. ^1]
  for i in a.line + 1 ..< b.line:
    result.add '\n'
    result.add m.lines[i]
  result.add '\n'
  result.add m.lines[b.line][0 ..< b.col]

func selectedText*(m: CodeModel): string =
  m.textBetween(m.sels[0].startPos, m.sels[0].endPos)

func text*(m: CodeModel): string = m.textBetween((0, 0), m.docEnd)
  ## The whole text with "\n" separators (see `toText` for the file form).

func offsetOf*(m: CodeModel, p: CodePos): int =
  ## Byte offset of `p` in `text` (newline = 1 byte). O(lines).
  let p = m.snapPos(p)
  for i in 0 ..< p.line: result += m.lines[i].len + 1
  result += p.col

func posAtOffset*(m: CodeModel, off: int): CodePos =
  var rest = max(off, 0)
  for i in 0 ..< m.lines.len:
    if rest <= m.lines[i].len: return (i, snapIndex(m.lines[i], rest))
    rest -= m.lines[i].len + 1
  m.docEnd

func charCount*(m: CodeModel): int =
  ## Bytes in `text`.
  for l in m.lines: result += l.len + 1
  result -= 1

proc toText*(m: CodeModel, lineEnding: LineEnding, ensureTrailingNewline = false): string =
  ## The document as file text with the given line ending.
  let eol = eolString(lineEnding)
  var total = 0
  for l in m.lines: total += l.len + eol.len
  result = newStringOfCap(total)
  for i, l in m.lines:
    if i > 0: result.add eol
    result.add l
  if ensureTrailingNewline and not m.trailingNewline and result.len > 0:
    result.add eol

proc toText*(m: CodeModel, ensureTrailingNewline = false): string =
  m.toText(m.fLineEnding, ensureTrailingNewline)

# ------------------------------------------------------------- notification

proc addChangeListener*(m: CodeModel, cb: ChangeHandler): int =
  ## Returns an id for `removeChangeListener`.
  inc m.nextListenerId
  m.listeners.add (m.nextListenerId, cb)
  m.nextListenerId

proc removeChangeListener*(m: CodeModel, id: int) =
  for i in 0 ..< m.listeners.len:
    if m.listeners[i].id == id:
      m.listeners.delete i
      return

proc fireChanged(m: CodeModel, first, oldN, newN: int) =
  inc m.fVersion
  let ls = m.listeners          # a listener may (un)subscribe while running
  for l in ls: l.cb(first, oldN, newN)

proc noteChange(m: CodeModel, first, oldN, newN: int) =
  ## Records a change of the lines. Several changes (the ops of one undo step)
  ## merge into the one range that covers them all; `flushChanged` notifies.
  if not m.hasPend:
    m.pend = (first, oldN, newN)
    m.hasPend = true
    return
  let (f1, o1, n1) = m.pend
  let lower = min(f1, first)
  let upper = max(f1 + n1, first + oldN)       # in the lines after the first change
  m.pend = (lower, upper - lower - (n1 - o1), upper + (newN - oldN) - lower)

proc flushChanged(m: CodeModel) =
  ## Notifies the listeners of the recorded changes. Called once the selection
  ## is final, so a listener sees a consistent model.
  if m.hasPend:
    m.hasPend = false
    m.fireChanged(m.pend.first, m.pend.oldN, m.pend.newN)

proc fireSel(m: CodeModel) =
  if m.onSelection != nil: m.onSelection()

# ---------------------------------------------------------------- selection

proc breakGroup*(m: CodeModel) {.inline.} =
  ## Ends typing/deleting coalescing: the next edit starts a new undo step.
  m.lastKind = ekOther

proc snapSel(m: CodeModel, s: Selection): Selection =
  Selection(anchor: m.snapPos(s.anchor), caret: m.snapPos(s.caret))

proc setSelections*(m: CodeModel, s: openArray[Selection]) =
  ## Replaces all selections (at least one; the first is the primary).
  if s.len == 0: return
  var v = newSeq[Selection](s.len)
  for i in 0 ..< s.len: v[i] = m.snapSel(s[i])
  m.breakGroup()
  if v != m.sels:
    m.sels = v
    if m.groupDepth > 0 and m.undoStack.len > m.undoStart and not m.newStepPending:
      m.undoStack[^1].selAfter = v      # the group's final selection is what redo restores
    m.fireSel()

proc setSelection*(m: CodeModel, s: Selection) = m.setSelections([s])

proc setCaret*(m: CodeModel, pos: CodePos, extend = false) =
  let p = m.snapPos(pos)
  m.setSelection(Selection(anchor: (if extend: m.sels[0].anchor else: p), caret: p))

proc selectAll*(m: CodeModel) = m.setSelection(sel((0, 0), m.docEnd))

# -------------------------------------------------------------- raw editing

proc spliceRaw(m: CodeModel, a, b: CodePos, repl: string): CodePos =
  ## Replaces [a, b) by `repl` ("\n" separated, valid UTF-8), records the
  ## change (see `flushChanged`) and returns the end of the inserted text. No
  ## history, no selection.
  if m.onSplice != nil: m.onSplice(a, b, repl)
  let oldN = b.line - a.line + 1
  let head = m.lines[a.line][0 ..< a.col]
  let tail = m.lines[b.line][b.col .. ^1]
  if oldN == 1 and repl.find('\n') < 0:           # the common keystroke
    m.lines[a.line] = head & repl & tail
    m.noteChange(a.line, 1, 1)
    return (a.line, a.col + repl.len)
  var parts = splitAtNewlines(repl)
  parts[0] = head & parts[0]
  result = (a.line + parts.high, parts[^1].len)
  parts[^1].add tail
  m.lines.replaceRange(a.line, oldN, parts)
  m.noteChange(a.line, oldN, parts.len)

# ------------------------------------------------------------------ history

proc beginGroup*(m: CodeModel) =
  ## Starts (or nests into) a group: every edit until the matching `endGroup`
  ## is one undo step.
  if m.groupDepth == 0:
    m.newStepPending = true
    m.breakGroup()
  inc m.groupDepth

proc endGroup*(m: CodeModel) =
  if m.groupDepth > 0:
    dec m.groupDepth
    if m.groupDepth == 0:
      m.newStepPending = false
      m.breakGroup()

func inGroup*(m: CodeModel): bool = m.groupDepth > 0

template withGroup*(m: CodeModel, body: untyped) =
  ## Runs `body` as one undo step; the group is closed even if `body` raises.
  m.beginGroup()
  try: body
  finally: m.endGroup()

proc discardRedo(m: CodeModel) =
  ## A new edit ends the redo branch; a save point inside it becomes unreachable.
  if m.redoStack.len == 0: return
  if m.savedStep > m.undoStack.len: m.savedStep = -1
  m.redoStack.setLen 0

func opBytes(op: Op): int = op.removed.len + op.inserted.len

func stepBytes(st: UndoStep): int =
  for op in st.ops: result += opBytes(op)

proc trimUndo(m: CodeModel) =
  ## Drops the oldest steps beyond `maxUndo` steps or `maxUndoBytes`. They
  ## are only skipped (`undoStart`); the seq is compacted once half of it is
  ## dead, so a step costs O(1) and not a move of the whole history.
  while m.undoStack.len - m.undoStart > 1 and
        (m.undoStack.len - m.undoStart > m.maxUndo or m.undoBytes > m.maxUndoBytes):
    m.undoBytes -= stepBytes(m.undoStack[m.undoStart])
    m.undoStack[m.undoStart] = UndoStep()
    inc m.undoStart
  if m.savedStep >= 0 and m.savedStep < m.undoStart: m.savedStep = -1
  if m.undoStart >= 256 and m.undoStart * 2 > m.undoStack.len:
    let live = m.undoStack.len - m.undoStart
    for i in 0 ..< live: m.undoStack[i] = move m.undoStack[m.undoStart + i]
    m.undoStack.setLen live
    if m.savedStep >= 0: m.savedStep -= m.undoStart
    m.undoStart = 0

proc resetUndo(m: CodeModel) =
  m.undoStack.setLen 0
  m.redoStack.setLen 0
  m.undoStart = 0
  m.undoBytes = 0

proc pushStep(m: CodeModel, op: Op) =
  m.discardRedo()
  inc m.nextStepId
  m.undoStack.add UndoStep(id: m.nextStepId, ops: @[op], selBefore: m.sels)
  m.undoBytes += opBytes(op)
  m.trimUndo()

proc charClassOfText(s: string, last: bool): CharClass =
  if s.len == 0: ccOther
  elif last: charClass(runeBefore(s, s.len))
  else: charClass(runeAt(s, 0))

proc recordOp(m: CodeModel, op: Op, kind: EditKind, a: CodePos, cls: CharClass) =
  ## Adds `op` to the history, coalescing with the previous step when allowed.
  var merged = false
  if m.groupDepth > 0:
    if m.newStepPending or m.undoStack.len <= m.undoStart:
      m.pushStep op
      m.newStepPending = false
    else:
      m.discardRedo()
      m.undoStack[^1].ops.add op
      m.undoBytes += opBytes(op)
      m.trimUndo()
    merged = true
  elif kind != ekOther and m.lastKind == kind and m.undoStack.len > m.undoStart and
       m.redoStack.len == 0:
    let ok = case kind
      of ekTyping: op.removed.find('\n') < 0 and a == m.lastPos and cls == m.lastClass
      of ekDelBack: op.inserted.len == 0 and op.removed.find('\n') < 0 and
                    endOfInsert(a, op.removed) == m.lastPos
      of ekDelFwd: op.inserted.len == 0 and op.removed.find('\n') < 0 and a == m.lastPos
      of ekOther: false
    if ok:
      m.undoStack[^1].ops.add op
      m.undoBytes += opBytes(op)
      m.trimUndo()
      merged = true
  if not merged: m.pushStep op
  if kind != ekOther and m.groupDepth == 0:
    m.lastKind = kind
    m.lastClass = cls
    m.lastPos = (if kind == ekTyping: endOfInsert(a, op.inserted) else: a)
  else:
    m.lastKind = ekOther
  m.fModified = true

proc edit*(m: CodeModel, a, b: CodePos, s: string, kind: EditKind,
           selAfter: Selection): bool =
  ## Replaces [a, b) by `s` as one history entry of `kind` and sets the
  ## selection to `selAfter` (clamped to the new document). Returns false
  ## (and changes nothing) when read-only or when nothing would change.
  if m.fReadOnly: return false
  var a = m.snapPos(a)
  var b = m.snapPos(b)
  if b < a: swap a, b
  let ins = normalizeInput(s)
  let removed = m.textBetween(a, b)
  if removed == ins: return false
  let cls = charClassOfText(ins, true)
  m.recordOp(Op(pos: a, removed: removed, inserted: ins), kind, a, cls)
  m.spKind = skEdit
  m.spStep = m.undoStack[^1].id
  m.spOp = m.undoStack[^1].ops.high
  try: discard m.spliceRaw(a, b, ins)
  finally: m.spStep = 0
  m.sels = @[m.snapSel(selAfter)]
  m.undoStack[^1].selAfter = m.sels
  m.flushChanged()
  m.fireSel()
  true

proc insertionEnd*(start: CodePos, s: string): CodePos =
  ## Where the end of `s` lies after `edit` inserted it at `start` (line
  ## endings normalised and invalid UTF-8 repaired the way `edit` does).
  endOfInsert(start, normalizeInput(s))

proc replace*(m: CodeModel, a, b: CodePos, s: string, kind = ekOther): bool =
  ## `edit` with the caret placed after the inserted text, also when `s` equals
  ## the text it replaces (the result is false then: nothing changed).
  var a = m.snapPos(a)
  var b = m.snapPos(b)
  if b < a: swap a, b
  result = m.edit(a, b, s, kind, sel(insertionEnd(a, s)))
  if not result and s.len > 0 and not m.fReadOnly: m.setCaret(b)

proc insert*(m: CodeModel, p: CodePos, s: string): bool = m.replace(p, p, s)
proc delete*(m: CodeModel, a, b: CodePos): bool = m.replace(a, b, "")

proc replaceInGroup*(m: CodeModel, a, b: CodePos, s: string): bool =
  ## An edit that leaves the selection alone (for tools that make many edits
  ## inside `beginGroup`; the caller sets the final selection).
  let keep = m.sels
  result = m.edit(a, b, s, ekOther, keep[0])
  if result:
    m.sels = keep
    for i in 0 ..< m.sels.len: m.sels[i] = m.snapSel(m.sels[i])
    m.undoStack[^1].selAfter = m.sels

proc typeText*(m: CodeModel, s: string): bool =
  ## Types `s` over the primary selection. A single typed character
  ## coalesces with the previous typing; a longer text (paste) is a step.
  if s.len == 0: return false
  let sl = m.sels[0]
  let single = runeCount(s) == 1 and s.find({'\n', '\r'}) < 0 and sl.isEmpty
  m.replace(sl.startPos, sl.endPos, s, if single: ekTyping else: ekOther)

proc deleteSelection*(m: CodeModel): bool =
  let sl = m.sels[0]
  if sl.isEmpty: return false
  m.replace(sl.startPos, sl.endPos, "")

proc deleteBackward*(m: CodeModel, word = false): bool =
  if m.hasSelection: return m.deleteSelection()
  let c = m.caret
  var a: CodePos
  if c.col > 0:
    a = (c.line, if word: wordLeftIn(m.lines[c.line], c.col)
                 else: prevCluster(m.lines[c.line], c.col))
  elif c.line > 0: a = (c.line - 1, m.lines[c.line - 1].len)
  else: return false
  m.replace(a, c, "", if word: ekOther else: ekDelBack)

proc deleteForward*(m: CodeModel, word = false): bool =
  if m.hasSelection: return m.deleteSelection()
  let c = m.caret
  var b: CodePos
  if c.col < m.lines[c.line].len:
    b = (c.line, if word: wordRightIn(m.lines[c.line], c.col)
                 else: nextCluster(m.lines[c.line], c.col))
  elif c.line < m.lines.high: b = (c.line + 1, 0)
  else: return false
  m.replace(c, b, "", if word: ekOther else: ekDelFwd)

proc applyStep(m: CodeModel, st: UndoStep, undo: bool) =
  m.spKind = if undo: skUndo else: skRedo
  m.spStep = st.id
  try:
    if undo:
      for i in countdown(st.ops.high, 0):
        let op = st.ops[i]
        m.spOp = i
        discard m.spliceRaw(op.pos, endOfInsert(op.pos, op.inserted), op.removed)
    else:
      for i, op in st.ops:
        m.spOp = i
        discard m.spliceRaw(op.pos, endOfInsert(op.pos, op.removed), op.inserted)
  finally:
    m.spStep = 0
    m.spKind = skEdit

proc undo*(m: CodeModel): bool =
  if m.fReadOnly or m.undoStack.len <= m.undoStart: return false
  let st = m.undoStack.pop
  m.undoBytes -= stepBytes(st)
  m.breakGroup()
  m.applyStep(st, true)
  m.sels = st.selBefore
  for i in 0 ..< m.sels.len: m.sels[i] = m.snapSel(m.sels[i])
  m.redoStack.add st
  m.fModified = m.savedStep != m.undoStack.len
  m.flushChanged()
  m.fireSel()
  true

proc redo*(m: CodeModel): bool =
  if m.fReadOnly or m.redoStack.len == 0: return false
  let st = m.redoStack.pop
  m.breakGroup()
  m.applyStep(st, false)
  m.sels = st.selAfter
  for i in 0 ..< m.sels.len: m.sels[i] = m.snapSel(m.sels[i])
  m.undoStack.add st
  m.undoBytes += stepBytes(st)
  m.trimUndo()
  m.fModified = m.savedStep != m.undoStack.len
  m.flushChanged()
  m.fireSel()
  true

proc clearHistory*(m: CodeModel) =
  m.resetUndo()
  m.breakGroup()
  if not m.fModified: m.savedStep = 0 else: m.savedStep = -1

proc dropRedoTop*(m: CodeModel): bool {.discardable.} =
  ## Discards the redo history without changing text (for rolling back an
  ## aborted multi-file transaction: undo the transaction's step, then drop
  ## it). Redo steps below the top were recorded on top of it and cannot run
  ## without it, so the whole redo stack goes, not just its top. A save point
  ## inside the dropped steps becomes unreachable. Returns false when there
  ## was nothing to drop.
  if m.redoStack.len == 0: return false
  m.redoStack.setLen 0
  if m.savedStep > m.undoStack.len: m.savedStep = -1
  true

proc markSaved*(m: CodeModel) =
  ## Call after writing the file: `modified` becomes false, and returns to
  ## true as soon as the history moves away from this point.
  m.breakGroup()
  m.savedStep = m.undoStack.len
  m.fModified = false

proc `modified=`*(m: CodeModel, v: bool) =
  ## `false` is `markSaved`. `true` flags the text as changed without a change
  ## (it stays modified, also after undoing back to a saved state, until it is
  ## saved again).
  if not v:
    m.markSaved()
    return
  m.breakGroup()
  m.fModified = true
  m.savedStep = -1

# --------------------------------------------------------------- load / save

proc newCodeModel*(): CodeModel =
  CodeModel(lines: @[""], sels: @[sel((0, 0))], fTabWidth: 4, maxUndo: DefaultMaxUndo, maxUndoBytes: UndoByteCap,
            savedStep: 0)

proc memchrNl(p: pointer, n: int): int =
  proc memchr(s: pointer, c: cint, n: csize_t): pointer {.importc, header: "<string.h>".}
  let r = memchr(p, 10, csize_t(n))
  if r == nil: -1 else: cast[int](r) - cast[int](p)

proc loadLines(m: CodeModel, data: string, off, bytes, loneCr: int, bom: bool,
               enc = teUtf8, preInvalid = 0): LoadReport =
  let oldN = m.lines.len
  var invalid = preInvalid
  let bad = firstInvalidUtf8(data)
  var fixLines = bad >= 0           # repair line by line below
  var crlf = 0
  var lf = 0  # lone CRs have already been normalized to LF
  var newLines = newSeqOfCap[string](max(16, data.len div 40))
  var start = off
  let n = data.len
  while true:
    let rel = if start < n: memchrNl(unsafeAddr data[start], n - start) else: -1
    if rel < 0:
      newLines.add data[start ..< n]
      break
    let e = start + rel
    var stop = e
    if e > start and data[e - 1] == '\r':
      dec stop
      inc crlf
    else: inc lf
    newLines.add data[start ..< stop]
    start = e + 1
  if fixLines:
    for i in 0 ..< newLines.len:
      newLines[i] = repairUtf8(newLines[i], invalid)
  m.lines = move newLines
  m.fBom = bom
  m.fEncoding = enc
  m.fLineEnding = if crlf > lf: leCRLF else: leLF
  m.fMixed = crlf > 0 and lf > 0
  m.sels = @[sel((0, 0))]
  m.resetUndo()
  m.groupDepth = 0
  m.newStepPending = false
  m.breakGroup()
  m.savedStep = 0
  m.fModified = false
  result = LoadReport(bytes: bytes, bom: bom, encoding: enc, loneCr: loneCr, lines: m.lines.len,
                      invalidBytes: invalid, lineEnding: m.fLineEnding, mixedEndings: m.fMixed,
                      trailingNewline: m.trailingNewline)
  m.fireChanged(0, oldN, m.lines.len)
  m.fireSel()

proc loadText*(m: CodeModel, data: string, encoding: TextEncoding): LoadReport =
  ## Replaces the whole document with `data` decoded using `encoding`:
  ## remembers and strips a matching BOM (`hasBom`), detects the line ending
  ## style (a lone "\r" is a line break like "\n"), replaces invalid bytes and
  ## unpaired surrogates with U+FFFD, and clears the history.
  if encoding == teUtf8:
    let bom = data.len >= 3 and data[0] == '\xEF' and data[1] == '\xBB' and data[2] == '\xBF'
    let off = if bom: 3 else: 0
    var lone = 0
    var cr = data.find('\r', off)
    while cr >= 0:
      if cr + 1 >= data.len or data[cr + 1] != '\n': inc lone
      cr = data.find('\r', cr + 1)
    if lone == 0: return m.loadLines(data, off, data.len, 0, bom, teUtf8, 0)
    var fixed = newStringOfCap(data.len)
    var i = off
    while i < data.len:
      if data[i] == '\r':
        if i + 1 < data.len and data[i + 1] == '\n': fixed.add '\r'
        else: fixed.add '\n'
      else: fixed.add data[i]
      inc i
    return m.loadLines(fixed, 0, data.len, lone, bom, teUtf8, 0)
  var preInvalid = 0
  var bom = false
  let decoded = decodeText(data, encoding, preInvalid, bom)
  var lone = 0
  var cr = decoded.find('\r')
  while cr >= 0:
    if cr + 1 >= decoded.len or decoded[cr + 1] != '\n': inc lone
    cr = decoded.find('\r', cr + 1)
  if lone == 0: return m.loadLines(decoded, 0, data.len, 0, bom, encoding, preInvalid)
  var fixed = newStringOfCap(decoded.len)
  var i = 0
  while i < decoded.len:
    if decoded[i] == '\r':
      if i + 1 < decoded.len and decoded[i + 1] == '\n': fixed.add '\r'
      else: fixed.add '\n'
    else: fixed.add decoded[i]
    inc i
  m.loadLines(fixed, 0, data.len, lone, bom, encoding, preInvalid)

proc loadText*(m: CodeModel, data: string): LoadReport =
  ## Replaces the whole document with `data` (raw file bytes): detects the
  ## encoding (BOM first, then clear UTF-16 pattern, else UTF-8), remembers and
  ## strips a matching BOM (`hasBom`), detects the line ending style (a lone
  ## "\r" is a line break like "\n"), repairs invalid sequences (U+FFFD) and
  ## clears the history.
  m.loadText(data, detectEncoding(data))

proc setEncoding*(m: CodeModel, e: TextEncoding) =
  ## Changes the encoding `saveFile` / `saveCopy` write. The text is not
  ## changed and the document counts as modified until it is saved again.
  ## UTF-16 is written with a BOM (`hasBom`), the others without one.
  if e == m.fEncoding: return
  m.fEncoding = e
  m.fBom = e in {teUtf16LE, teUtf16BE}
  m.fModified = true
  m.savedStep = -1

proc setLineEnding*(m: CodeModel, e: LineEnding) =
  ## Changes the terminator `toText` / `saveFile` write. The document counts as
  ## modified until it is saved again.
  if e == m.fLineEnding and not m.fMixed: return
  m.fLineEnding = e
  m.fMixed = false
  m.fModified = true
  m.savedStep = -1

proc readTextFile*(path: string): string =
  ## Reads `path` (raises IOError if it cannot be read) and strips a UTF-8 BOM.
  result = readFile(path)
  if result.len >= 3 and result[0] == '\xEF' and result[1] == '\xBB' and result[2] == '\xBF':
    result = result[3 .. ^1]

proc loadFile*(m: CodeModel, path: string): LoadReport =
  ## Reads `path` (raises IOError if it cannot be read), detects the encoding
  ## and strips/remembers any matching BOM (`hasBom`).
  m.loadText(readFile(path))

proc loadFile*(m: CodeModel, path: string, encoding: TextEncoding): LoadReport =
  ## Reads `path` (raises IOError if it cannot be read) and decodes it with
  ## `encoding`.
  m.loadText(readFile(path), encoding)

proc setText*(m: CodeModel, s: string) =
  ## Programmatic replacement by the UTF-8 text `s` (line endings detected like
  ## `loadText`); the encoding becomes UTF-8.
  discard m.loadText(s, teUtf8)

proc c_fflush(f: File): cint {.importc: "fflush", header: "<stdio.h>".}
proc c_ferror(f: File): cint {.importc: "ferror", header: "<stdio.h>".}
proc c_fclose(f: File): cint {.importc: "fclose", header: "<stdio.h>".}
when defined(posix):
  import std/posix
  proc c_fsync(fd: cint): cint {.importc: "fsync", header: "<unistd.h>".}
  proc c_rename(a, b: cstring): cint {.importc: "rename", header: "<stdio.h>".}

  proc newFileMode(probe: string): Mode =
    ## The permissions a new file made now at `probe` gets (0666 less the
    ## umask, or what the folder's default ACL makes of it): a file is made
    ## there to see, and removed. The umask cannot be read without setting
    ## it, which other threads would see. 0600 when the probe fails.
    let fd = posix.open(probe.cstring, O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC, Mode(0o666))
    if fd < 0: return Mode(0o600)
    var st: Stat
    result = if fstat(fd, st) == 0: Mode(st.st_mode.int and 0o777) else: Mode(0o600)
    discard posix.close(fd)
    discard posix.unlink(probe.cstring)
elif defined(windows):
  import std/winlean
  proc c_open_osfhandle(h: int, flags: cint): cint {.importc: "_open_osfhandle", header: "<io.h>".}
  proc c_close(fd: cint): cint {.importc: "_close", header: "<io.h>".}
  proc c_commit(fd: cint): cint {.importc: "_commit", header: "<io.h>".}
  const O_BINARY_WRONLY = 0x8001.cint     # _O_BINARY | _O_WRONLY

var tmpSerial = 0

proc createTemp(path: string, tmp: var string): File =
  ## A new, empty temporary file in the folder of `path`, created here (never
  ## an existing file or link: a name that is taken is skipped, not
  ## removed), readable by its owner only until it replaces `path`.
  # the folder as written, up to the last separator: no lexical clean-up,
  # which would take "link/.." for another folder than the system does
  var cut = -1
  for i in countdown(path.high, 0):
    if path[i] in {'/', DirSep, AltSep}:
      cut = i
      break
  let dir = path[0 .. cut]                  # "" or ending in the separator
  for attempt in 0 ..< 100:
    inc tmpSerial
    # a name of its own and of bounded length: the target's name may already
    # use the whole file name limit of the file system
    tmp = dir & ".nimvcl-" & $getCurrentProcessId() & "-" & $tmpSerial & ".tmp"
    when defined(posix):
      let fd = posix.open(tmp.cstring, O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC,
                          Mode(0o600))
      if fd >= 0:
        if open(result, FileHandle(fd), fmWrite): return
        discard posix.close(fd)
        discard tryRemoveFile(tmp)
        raise newException(IOError, "cannot open " & tmp)
      if errno != EEXIST: raise newException(IOError, "cannot create " & tmp & ": " & osErrorMsg(osLastError()))
    elif defined(windows):
      # wide-char name (any characters), CREATE_NEW: fails when the name is taken
      let h = createFileW(newWideCString(tmp), GENERIC_WRITE, 0, nil, CREATE_NEW,
                          FILE_ATTRIBUTE_NORMAL, 0)
      if h != INVALID_HANDLE_VALUE:
        let fd = c_open_osfhandle(h.int, O_BINARY_WRONLY)
        if fd < 0:
          discard closeHandle(h)           # no descriptor took the handle over
        else:
          if open(result, FileHandle(fd), fmWrite): return
          discard c_close(fd)              # the descriptor owns the handle: closes both
        discard tryRemoveFile(tmp)
        raise newException(IOError, "cannot open " & tmp)
      if getLastError() notin [ERROR_FILE_EXISTS.int32, 183'i32]:   # 183: ERROR_ALREADY_EXISTS
        raise newException(IOError, "cannot create " & tmp & ": " & osErrorMsg(osLastError()))
    else:
      {.error: "saveCopy needs exclusive file creation on this system".}
  raise newException(IOError, "cannot create a temporary file next to " & path)

proc replaceFile(tmp, path: string) =
  ## Renames `tmp` over `path` in one step; raises when the system cannot
  ## (another file system, a folder in the way): never a copy and delete,
  ## which a full disk could leave half done.
  when defined(posix):
    if c_rename(tmp.cstring, path.cstring) != 0:
      raise newException(IOError, "cannot replace " & path & ": " & osErrorMsg(osLastError()))
  elif defined(windows):
    if moveFileExW(newWideCString(tmp), newWideCString(path),
                   MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) == 0:
      raise newException(IOError, "cannot replace " & path & ": " & osErrorMsg(osLastError()))

proc saveCopy*(m: CodeModel, path: string, ensureTrailingNewline = false) =
  ## Writes the document with its detected line ending, in chunks (no copy of
  ## the whole text), without touching the saved state. The text goes to a
  ## temporary file next to `path` that replaces it only when every write, the
  ## flush, the sync to disk and the close worked and the file has the size
  ## written, so a full disk or a file size limit leaves the old file intact.
  ## The temporary file has a name of its own and is created by this call
  ## (a file or link already there is never written through or removed).
  ## Raises IOError on failure.
  let enc = m.fEncoding
  if enc != teUtf8:
    for i, l in m.lines:
      let bad = firstUnencodable(l, enc)
      if bad >= 0:
        let col = runeColOf(l, bad) + 1
        raise newException(IOError,
          "cannot encode as " & encodingName(enc) &
          ": unencodable character at line " & $(i + 1) & ", column " & $col)
  let eol = eolString(m.fLineEnding)
  var tmp: string
  var written = 0
  let f = createTemp(path, tmp)
  var isOpen = true
  try:
    proc put(f: File, chunk: var string) =
      if chunk.len > 0:
        if f.writeBuffer(addr chunk[0], chunk.len) != chunk.len:
          raise newException(IOError, "cannot write " & tmp)
        written += chunk.len
        chunk.setLen 0
    var chunk = newStringOfCap(1 shl 20)
    if enc == teUtf8:
      if m.fBom: chunk.add Utf8Bom
      for i, l in m.lines:
        if i > 0: chunk.add eol
        chunk.add l
        if chunk.len >= (1 shl 20) - 256: f.put chunk
      if ensureTrailingNewline and not m.trailingNewline and m.docEnd != (0, 0):
        chunk.add eol
    else:
      var head = ""                   # what `detectEncoding` will look at
      for i, l in m.lines:
        if i > 0: head.appendEncoded(eol, enc)
        head.appendEncoded(l, enc)
        if head.len >= 4096: break
      # UTF-16 that would not be recognized without its mark gets one
      if m.fBom or (enc in {teUtf16LE, teUtf16BE} and detectEncoding(head) != enc):
        chunk.add bomBytes(enc)
      let eolEnc = encodeText(eol, enc, false)
      for i, l in m.lines:
        if i > 0: chunk.add eolEnc
        chunk.appendEncoded(l, enc)
        if chunk.len >= (1 shl 20) - 256: f.put chunk
      if ensureTrailingNewline and not m.trailingNewline and m.docEnd != (0, 0):
        chunk.add eolEnc
    f.put chunk
    # buffered data is only written here: errors of the flush and the close
    # (a full disk, a size limit) must fail the save, not be dropped
    if c_fflush(f) != 0 or c_ferror(f) != 0:
      raise newException(IOError, "cannot write " & tmp & ": " & osErrorMsg(osLastError()))
    when defined(posix):
      # the owner group and the permissions of the file it replaces (or a new
      # file's), set on the open file before it gets the name: never wider in
      # between. The set-user-ID / set-group-ID bits are not carried over; the
      # owner cannot be (and ACLs are not) preserved.
      var st: Stat
      var mode: Mode
      var haveOld = false
      if posix.stat(path.cstring, st) == 0:
        haveOld = true
        mode = Mode(st.st_mode.int and 0o1777)
      elif errno == ENOENT:
        mode = newFileMode(tmp & ".mode")
      else:
        raise newException(IOError, "cannot stat " & path & ": " & osErrorMsg(osLastError()))
      let fd = getFileHandle(f)
      if haveOld:                                # best effort (EPERM: not in that group)
        discard fchown(fd, Uid(high(uint32)), st.st_gid)
      if fchmod(fd, mode) != 0 and errno notin [ENOTSUP, EOPNOTSUPP]:
        raise newException(IOError, "cannot set the permissions of " & tmp & ": " &
                                    osErrorMsg(osLastError()))
      if c_fsync(fd) != 0:
        raise newException(IOError, "cannot sync " & tmp & ": " & osErrorMsg(osLastError()))
    elif defined(windows):
      if c_commit(cint(getFileHandle(f))) != 0:
        raise newException(IOError, "cannot sync " & tmp & ": " & osErrorMsg(osLastError()))
    isOpen = false
    if c_fclose(f) != 0:
      raise newException(IOError, "cannot close " & tmp & ": " & osErrorMsg(osLastError()))
    if getFileSize(tmp) != written:
      raise newException(IOError, "cannot write " & tmp & ": the file is incomplete")
  except CatchableError:
    if isOpen: discard c_fclose(f)
    discard tryRemoveFile(tmp)
    raise
  try:
    replaceFile(tmp, path)
  except CatchableError:
    discard tryRemoveFile(tmp)
    raise

proc saveFile*(m: CodeModel, path: string, ensureTrailingNewline = false) =
  ## `saveCopy`, then `markSaved` (only when the write succeeded).
  m.saveCopy(path, ensureTrailingNewline)
  m.markSaved()

proc newCodeModel*(text: string): CodeModel =
  result = newCodeModel()
  discard result.loadText(text)

# ---------------------------------------------------- cursor movement helpers

func wordLeftPos*(m: CodeModel, p: CodePos): CodePos =
  let p = m.snapPos(p)
  if p.col == 0: (if p.line > 0: (p.line - 1, m.lines[p.line - 1].len) else: p)
  else: (p.line, wordLeftIn(m.lines[p.line], p.col))

func wordRightPos*(m: CodeModel, p: CodePos): CodePos =
  let p = m.snapPos(p)
  if p.col >= m.lines[p.line].len: (if p.line < m.lines.high: (p.line + 1, 0) else: p)
  else: (p.line, wordRightIn(m.lines[p.line], p.col))

func prevPos*(m: CodeModel, p: CodePos): CodePos =
  ## One grapheme cluster left; crosses to the end of the previous line.
  if p.col > 0: (p.line, prevCluster(m.lines[p.line], p.col))
  elif p.line > 0: (p.line - 1, m.lines[p.line - 1].len)
  else: p

func nextPos*(m: CodeModel, p: CodePos): CodePos =
  ## One grapheme cluster right; crosses to the start of the next line.
  if p.col < m.lines[p.line].len: (p.line, nextCluster(m.lines[p.line], p.col))
  elif p.line < m.lines.high: (p.line + 1, 0)
  else: p
