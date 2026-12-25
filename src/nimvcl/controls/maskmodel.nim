## Pure, SDL-free VCL input mask model for `MaskEdit`.
##
## Supported mask tokens:
## * `L` / `l` — required / optional Unicode letter
## * `A` / `a` — required / optional alphanumeric (Unicode letter or ASCII digit)
## * `C` / `c` — required / optional any character (single rune)
## * `0` / `9` — required / optional ASCII digit
## * `#`       — optional ASCII digit, space, `+` or `-`
## * `>` / `<` — uppercase / lowercase following input (`<>` resets case)
## * `\`       — escapes the next rune as a literal
## * `!`       — accepted VCL alignment flag
## * `;1;_`    — optional suffix: save literals (`1` or `0`) and blank character
##
## `:` and `/` are plain literals. Every character counts as one Unicode rune.
## Invalid masks never raise: `valid` is `false` and `error` explains why.

import std/[unicode, strutils]
export unicode.Rune, unicode.`==`, unicode.`$`

type
  MaskCase* = enum
    mcNone, mcUpper, mcLower

  MaskSlotKind* = enum
    mskLiteral, mskLetter, mskAlnum, mskAny, mskDigit, mskSignedDigit

  MaskSlot* = object
    kind*: MaskSlotKind
    required*: bool
    caseMode*: MaskCase
    literal*: Rune
    value*: Rune       ## Rune(0) when unfilled (editable slots only)

  MaskModel* = object
    spec*: string
    valid*: bool
    error*: string
    saveLiterals*: bool
    blankChar*: Rune
    alignRight*: bool
    slots*: seq[MaskSlot]

const DefaultBlankChar* = Rune('_')

func isFilled*(s: MaskSlot): bool =
  s.kind != mskLiteral and s.value != Rune(0)

func isEditable*(s: MaskSlot): bool =
  s.kind != mskLiteral

func accepts*(s: MaskSlot, r: Rune): bool =
  if s.kind == mskLiteral: return false
  let v = int(r)
  case s.kind
  of mskLiteral: false
  of mskLetter: isAlpha(r)
  of mskAlnum: isAlpha(r) or (v >= ord('0') and v <= ord('9'))
  of mskAny: v >= 0x20 and not (v >= 0x7F and v < 0xA0)
  of mskDigit: v >= ord('0') and v <= ord('9')
  of mskSignedDigit: (v >= ord('0') and v <= ord('9')) or r in [Rune(' '), Rune('+'), Rune('-')]

func applyCase(r: Rune, cm: MaskCase): Rune =
  case cm
  of mcNone: r
  of mcUpper: toUpper(r)
  of mcLower: toLower(r)

func splitMaskSuffix(spec: string): tuple[body, saveStr, blankStr: string, hasSave, hasBlank: bool] =
  ## Splits `body;save;blank` while ignoring escaped `;`.
  var parts: seq[string] = @[]
  var cur = ""
  result = ("", "", "", false, false)
  var i = 0
  while i < spec.len:
    let ch = spec[i]
    if ch == '\\' and i + 1 < spec.len:
      cur.add ch
      cur.add spec[i + 1]
      inc i, 2
      continue
    if ch == ';':
      parts.add cur
      cur = ""
      inc i
      continue
    cur.add ch
    inc i
  parts.add cur
  result.body = parts[0]
  if parts.len >= 2:
    result.hasSave = true
    result.saveStr = parts[1]
  if parts.len >= 3:
    result.hasBlank = true
    result.blankStr = parts[2]

func parseMask*(spec: string): MaskModel =
  ## Parses a VCL mask specification. Never raises; check `result.valid` and
  ## `result.error`.
  result = MaskModel(
    spec: spec,
    valid: true,
    error: "",
    saveLiterals: true,
    blankChar: DefaultBlankChar
  )
  if spec.len == 0:
    return

  let parts = splitMaskSuffix(spec)
  if parts.hasSave and parts.saveStr.len > 0:
    case parts.saveStr
    of "0": result.saveLiterals = false
    of "1": result.saveLiterals = true
    else:
      result.valid = false
      result.error = "Invalid save-literals flag '" & parts.saveStr & "' (expected 0 or 1)"
      return

  if parts.hasBlank and parts.blankStr.len > 0:
    var runes: seq[Rune] = @[]
    for r in parts.blankStr.runes: runes.add r
    if runes.len != 1:
      result.valid = false
      result.error = "Blank character must be a single character"
      return
    result.blankChar = runes[0]

  var bodyRunes: seq[Rune] = @[]
  for r in parts.body.runes: bodyRunes.add r

  var cm = mcNone
  var i = 0
  while i < bodyRunes.len:
    let r = bodyRunes[i]
    case int(r)
    of ord('\\'):
      if i + 1 >= bodyRunes.len:
        result.valid = false
        result.error = "Trailing escape '\\' in mask"
        result.slots.setLen(0)
        return
      result.slots.add MaskSlot(kind: mskLiteral, literal: bodyRunes[i + 1])
      inc i, 2
    of ord('!'):
      result.alignRight = true
      inc i
    of ord('>'):
      if i + 1 < bodyRunes.len and bodyRunes[i + 1] == Rune('<'):
        cm = mcNone
        inc i, 2
      else:
        cm = mcUpper
        inc i
    of ord('<'):
      if i + 1 < bodyRunes.len and bodyRunes[i + 1] == Rune('>'):
        cm = mcNone
        inc i, 2
      else:
        cm = mcLower
        inc i
    of ord('L'):
      result.slots.add MaskSlot(kind: mskLetter, required: true, caseMode: cm)
      inc i
    of ord('l'):
      result.slots.add MaskSlot(kind: mskLetter, required: false, caseMode: cm)
      inc i
    of ord('A'):
      result.slots.add MaskSlot(kind: mskAlnum, required: true, caseMode: cm)
      inc i
    of ord('a'):
      result.slots.add MaskSlot(kind: mskAlnum, required: false, caseMode: cm)
      inc i
    of ord('C'):
      result.slots.add MaskSlot(kind: mskAny, required: true, caseMode: cm)
      inc i
    of ord('c'):
      result.slots.add MaskSlot(kind: mskAny, required: false, caseMode: cm)
      inc i
    of ord('0'):
      result.slots.add MaskSlot(kind: mskDigit, required: true, caseMode: mcNone)
      inc i
    of ord('9'):
      result.slots.add MaskSlot(kind: mskDigit, required: false, caseMode: mcNone)
      inc i
    of ord('#'):
      result.slots.add MaskSlot(kind: mskSignedDigit, required: false, caseMode: mcNone)
      inc i
    else:
      # `:` and `/` and all other characters are plain literals.
      result.slots.add MaskSlot(kind: mskLiteral, literal: r)
      inc i

func isEmpty*(m: MaskModel): bool =
  ## True when no editable slot has been filled.
  for s in m.slots:
    if s.isFilled: return false
  true

func isComplete*(m: MaskModel): bool =
  ## True when every required slot is filled.
  for s in m.slots:
    if s.kind != mskLiteral and s.required and s.value == Rune(0):
      return false
  true

func displayText*(m: MaskModel): string =
  ## Full masked text with literals and `blankChar` for empty slots.
  result = ""
  for s in m.slots:
    if s.kind == mskLiteral:
      result.add s.literal.toUTF8
    elif s.value != Rune(0):
      result.add s.value.toUTF8
    else:
      result.add m.blankChar.toUTF8

func storedText*(m: MaskModel): string =
  ## Value text according to `saveLiterals`. Empty when no editable slot is
  ## filled (so `Validator.required` treats an untouched mask as empty).
  result = ""
  if m.isEmpty: return
  for s in m.slots:
    if s.kind == mskLiteral:
      if m.saveLiterals:
        result.add s.literal.toUTF8
    elif s.value != Rune(0):
      result.add s.value.toUTF8
    elif m.saveLiterals:
      result.add m.blankChar.toUTF8

proc clearValues*(m: var MaskModel) =
  for s in m.slots.mitems:
    if s.kind != mskLiteral:
      s.value = Rune(0)

func nextEditable*(m: MaskModel, fromSlot: int): int =
  ## First editable slot index `>= fromSlot`, or `m.slots.len` if none.
  var i = max(fromSlot, 0)
  while i < m.slots.len:
    if m.slots[i].isEditable: return i
    inc i
  m.slots.len

func prevEditable*(m: MaskModel, fromSlot: int): int =
  ## Last editable slot index `< fromSlot`, or `-1` if none.
  var i = min(fromSlot - 1, m.slots.high)
  while i >= 0:
    if m.slots[i].isEditable: return i
    dec i
  -1

func firstEditable*(m: MaskModel): int =
  m.nextEditable(0)

func lastEditable*(m: MaskModel): int =
  m.prevEditable(m.slots.len)

func byteIndexOfSlot*(m: MaskModel, slot: int): int =
  ## Byte offset in `displayText` corresponding to `slot` (`0 .. m.slots.len`).
  result = 0
  let stop = clamp(slot, 0, m.slots.len)
  for i in 0 ..< stop:
    let s = m.slots[i]
    let r =
      if s.kind == mskLiteral: s.literal
      elif s.value != Rune(0): s.value
      else: m.blankChar
    result += r.toUTF8.len

func slotOfByteIndex*(m: MaskModel, byteIdx: int): int =
  ## Slot index matching `byteIdx` in `displayText`.
  if byteIdx <= 0: return 0
  var off = 0
  for i, s in m.slots:
    let r =
      if s.kind == mskLiteral: s.literal
      elif s.value != Rune(0): s.value
      else: m.blankChar
    let nextOff = off + r.toUTF8.len
    if byteIdx < nextOff: return i
    off = nextOff
  m.slots.len

func literalAfter(m: MaskModel, slot: int, r: Rune): int =
  ## The next group of literals holds `r`: its slot, else -1.
  result = -1
  var i = slot
  while i < m.slots.len and m.slots[i].isEditable: inc i
  while i < m.slots.len and not m.slots[i].isEditable:
    if m.slots[i].literal == r: return i
    inc i

proc setText*(m: var MaskModel, s: string) =
  ## Fills the places from `s`. A literal ends its group, so "1/2" leaves places
  ## blank; characters that do not fit are skipped.
  m.clearValues()
  var places = 0
  for slot in m.slots:
    if slot.isEditable: inc places
  # A text stored without literals has none, also when a digit looks like one.
  let literals = m.saveLiterals or s.runeLen > places
  var slot = 0
  for raw in s.runes:
    if slot < m.slots.len and not m.slots[slot].isEditable:
      if literals and raw == m.slots[slot].literal:
        inc slot
        continue
      slot = m.nextEditable(slot)
    if slot >= m.slots.len: break
    let r = applyCase(raw, m.slots[slot].caseMode)
    if raw == m.blankChar: inc slot
    elif m.slots[slot].accepts(r):
      m.slots[slot].value = r
      inc slot
    elif literals:
      let lit = m.literalAfter(slot, raw)
      if lit >= 0: slot = lit + 1

proc insertAt*(m: var MaskModel, startSlot: int, text: string): tuple[changed: bool, newSlot: int] =
  ## Writes runes from `startSlot` on over what is there. Literals are jumped
  ## over; typing the next one moves behind it.
  var slot = max(startSlot, 0)
  result = (false, slot)
  for raw in text.runes:
    if slot >= m.slots.len: break
    if not m.slots[slot].isEditable:
      if raw == m.slots[slot].literal:
        inc slot
        continue
      slot = m.nextEditable(slot)
      if slot >= m.slots.len: break
    let r = applyCase(raw, m.slots[slot].caseMode)
    if raw == m.blankChar or m.slots[slot].accepts(r):
      let v = if raw == m.blankChar: Rune(0) else: r
      if m.slots[slot].value != v:
        m.slots[slot].value = v
        result.changed = true
      inc slot
    else:
      let lit = m.literalAfter(slot, raw)
      if lit >= 0: slot = lit + 1
  result.newSlot = m.nextEditable(slot)

proc blankRange*(m: var MaskModel, startSlot, endSlot: int): bool =
  ## Clears editable slots in `startSlot ..< endSlot`.
  result = false
  let a = clamp(startSlot, 0, m.slots.len)
  let b = clamp(endSlot, 0, m.slots.len)
  for i in a ..< b:
    if m.slots[i].isEditable and m.slots[i].value != Rune(0):
      m.slots[i].value = Rune(0)
      result = true

proc deleteBack*(m: var MaskModel, slot: int): tuple[changed: bool, newSlot: int] =
  let prev = m.prevEditable(slot)
  if prev < 0:
    return (false, m.firstEditable)
  result = (false, prev)
  if m.slots[prev].value != Rune(0):
    m.slots[prev].value = Rune(0)
    result.changed = true

proc deleteFwd*(m: var MaskModel, slot: int): bool =
  result = false
  let at = m.nextEditable(slot)
  if at >= m.slots.len: return false
  if m.slots[at].value != Rune(0):
    m.slots[at].value = Rune(0)
    result = true

func snapshot*(m: MaskModel): string =
  m.displayText

proc restore*(m: var MaskModel, disp: string) =
  m.clearValues()
  var slot = 0
  for r in disp.runes:
    if slot >= m.slots.len: break
    if m.slots[slot].isEditable:
      if r != m.blankChar and m.slots[slot].accepts(r):
        m.slots[slot].value = r
    inc slot
