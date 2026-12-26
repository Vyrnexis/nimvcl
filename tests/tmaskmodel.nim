## Pure unit tests for `maskmodel.nim`.

import std/unittest
import nimvcl/controls/maskmodel

suite "MaskModel parsing":
  test "valid date, time, phone and case masks":
    let d = parseMask("0000-00-00;1;_")
    check d.valid
    check d.saveLiterals
    check d.blankChar == Rune('_')
    check d.displayText == "____-__-__"
    check d.isEmpty
    check not d.isComplete

    let t = parseMask("00:00:00;1;_")
    check t.valid
    check t.displayText == "__:__:__"

    let p = parseMask("(999) 000-0000;0;*")
    check p.valid
    check not p.saveLiterals
    check p.blankChar == Rune('*')
    check p.displayText == "(***) ***-****"

    let esc = parseMask("\\L\\0>LL<>ll")
    check esc.valid
    check esc.slots[0].kind == mskLiteral
    check esc.slots[0].literal == Rune('L')
    check esc.slots[1].kind == mskLiteral
    check esc.slots[1].literal == Rune('0')
    check esc.slots[2].caseMode == mcUpper
    check esc.slots[4].caseMode == mcNone

  test "invalid masks never raise and set error":
    let e1 = parseMask("00\\")
    check not e1.valid
    check e1.error.len > 0

    let e2 = parseMask("00;2;_")
    check not e2.valid
    check e2.error.len > 0

    let e3 = parseMask("00;1;ab")
    check not e3.valid
    check e3.error.len > 0

suite "MaskModel editing":
  test "Unicode letters, case conversion, literal jumping and storage":
    var m = parseMask(">LL-<ll;1;_")
    check m.valid
    let r1 = m.insertAt(0, "äö")
    check r1.changed
    check m.displayText == "ÄÖ-__"
    check m.isComplete           # ll are optional letters
    let r2 = m.insertAt(r1.newSlot, "-Üß")
    check r2.changed
    check m.displayText == "ÄÖ-üß"
    check m.isComplete
    check m.storedText == "ÄÖ-üß"

  test "saveLiterals = 0 stores only entered chars":
    var m = parseMask("00/00/0000;0;_")
    m.setText("12/34/2026")
    check m.isComplete
    check m.displayText == "12/34/2026"
    check m.storedText == "12342026"

  test "invalid assigned text keeps fitting characters":
    var m = parseMask("00-00;1;_")
    m.setText("1a2-3b4")
    check m.displayText == "12-34"
    check m.isComplete

  test "backspace, delete and blankRange":
    var m = parseMask("00:00;1;_")
    m.setText("12:34")
    let (ch, pos) = m.deleteBack(3) # jumps over ':' to index 1 ('2')
    check ch
    check pos == 1
    check m.displayText == "1_:34"
    check m.deleteFwd(3)
    check m.displayText == "1_:_4"
    check m.blankRange(0, m.slots.len)
    check m.isEmpty
    check m.storedText == ""
