## Tests for `textencoding.nim`, `CodeModel` and `CodeEdit` text encodings (C2).

import std/[unittest, os, strutils]
import nimvcl
import nimvcl/controls/textutil

proc tempDir(name: string): string =
  result = getTempDir() / ("nimvcl_enc_" & name & "_" & $getCurrentProcessId())
  createDir(result)

suite "textencoding module":
  test "encoding names and BOM bytes":
    check encodingName(teUtf8) == "UTF-8"
    check encodingName(teUtf16LE) == "UTF-16 LE"
    check encodingName(teUtf16BE) == "UTF-16 BE"
    check encodingName(teWindows1252) == "Windows-1252"
    check encodingName(teLatin1) == "ISO-8859-1"
    check encodingName(teLatin9) == "ISO-8859-15"
    check bomBytes(teUtf8) == "\xEF\xBB\xBF"
    check bomBytes(teUtf16LE) == "\xFF\xFE"
    check bomBytes(teUtf16BE) == "\xFE\xFF"
    check bomBytes(teWindows1252) == ""
    check bomBytes(teLatin1) == ""
    check bomBytes(teLatin9) == ""

  test "detectEncoding checks BOM first, then clear UTF-16, never guesses 8-bit":
    check detectEncoding("\xEF\xBB\xBFhello") == teUtf8
    check detectEncoding("\xFF\xFEh\0i\0") == teUtf16LE
    check detectEncoding("\xFE\xFF\0h\0i") == teUtf16BE
    check detectEncoding("h\0e\0l\0l\0o\0") == teUtf16LE
    check detectEncoding("\0h\0e\0l\0l\0o") == teUtf16BE
    check detectEncoding("a\0") == teUtf16LE
    check detectEncoding("\0a") == teUtf16BE
    check detectEncoding("hello world") == teUtf8
    check detectEncoding("\xE9\xE0\xFC\x80") == teUtf8   # invalid UTF-8 stays teUtf8

  test "round trips for every encoding":
    let samples = [
      (teUtf8, "Hello, \xC3\xA9 \xE2\x82\xAC \xF0\x9F\x98\x80\nline 2", false),
      (teUtf8, "Hello, UTF-8 with BOM", true),
      (teUtf16LE, "Hello \xC3\xA9 \xE2\x82\xAC \xF0\x9F\x98\x80", false),
      (teUtf16LE, "Hello \xC3\xA9 \xE2\x82\xAC \xF0\x9F\x98\x80", true),
      (teUtf16BE, "Hello \xC3\xA9 \xE2\x82\xAC \xF0\x9F\x98\x80", false),
      (teUtf16BE, "Hello \xC3\xA9 \xE2\x82\xAC \xF0\x9F\x98\x80", true),
      (teWindows1252, "caf\xC3\xA9 10\xE2\x82\xAC \xE2\x80\x9Cquoted\xE2\x80\x9D \xE2\x80\x94 \xC5\xA0\xC5\x93\xC5\xB8", false),
      (teLatin1, "caf\xC3\xA9 \xC2\xA4 \xC2\xBC \xC2\xBE \xC3\xBF", false),
      (teLatin9, "caf\xC3\xA9 \xE2\x82\xAC \xC5\xA0 \xC5\xA1 \xC5\xBD \xC5\xBE \xC5\x92 \xC5\x93 \xC5\xB8", false),
    ]
    for (enc, text, bom) in samples:
      check firstUnencodable(text, enc) == -1
      let encoded = encodeText(text, enc, bom)
      var invalid = 0
      var gotBom = false
      let decoded = decodeText(encoded, enc, invalid, gotBom)
      check decoded == text
      check invalid == 0
      check gotBom == bom

  test "invalid bytes and unpaired surrogates become U+FFFD and are counted":
    var invalid = 0
    var bom = false
    let w1252 = decodeText("\x81\x8D\x8F\x90\x9DA", teWindows1252, invalid, bom)
    check invalid == 5
    check w1252 == Replacement & Replacement & Replacement & Replacement & Replacement & "A"

    invalid = 0
    # Unpaired high surrogate (0xD800) followed by 'A' (0x0041)
    let u16leHigh = decodeText("\x00\xD8\x41\x00", teUtf16LE, invalid, bom)
    check invalid == 1
    check u16leHigh == Replacement & "A"

    invalid = 0
    # Lone low surrogate (0xDC00) in BE
    let u16beLow = decodeText("\xDC\x00\x00\x42", teUtf16BE, invalid, bom)
    check invalid == 1
    check u16beLow == Replacement & "B"

    invalid = 0
    # Trailing odd byte in UTF-16LE
    let u16Odd = decodeText("A\x00B", teUtf16LE, invalid, bom)
    check invalid == 1
    check u16Odd == "A" & Replacement

  test "firstUnencodable reports exact byte index":
    check firstUnencodable("abc", teLatin1) == -1
    check firstUnencodable("ab\xE2\x82\xACc", teLatin1) == 2
    check firstUnencodable("ab\xC2\xA4c", teLatin9) == 2    # currency sign replaced in Latin-9
    check firstUnencodable("ab\xE2\x82\xACc", teLatin9) == -1
    check firstUnencodable("ab\xE2\x82\xACc", teWindows1252) == -1
    check firstUnencodable("ab\xE6\x97\xA5c", teWindows1252) == 2

suite "CodeEdit text encodings":
  test "loadFromFile detects UTF-16 BOM and preserves hasBom on save":
    let dir = tempDir("utf16")
    defer: removeDir(dir)
    let p = dir / "sample.txt"
    let origText = "hello\nworld \xE2\x82\xAC \xF0\x9F\x98\x80"
    writeFile(p, encodeText(origText, teUtf16LE, bom = true))

    let e = newCodeEdit()
    let rep = e.loadFromFile(p)
    check rep.encoding == teUtf16LE
    check rep.bom == true
    check e.encoding == teUtf16LE
    check e.hasBom == true
    check e.text == origText
    check not e.modified

    e.saveToFile()
    check not e.modified
    check readFile(p) == encodeText(origText, teUtf16LE, bom = true)

  test "reopen with encoding and setting encoding marks modified without changing text":
    let dir = tempDir("reopen")
    defer: removeDir(dir)
    let p = dir / "win.txt"
    let txt = "caf\xC3\xA9 \xE2\x82\xAC"
    writeFile(p, encodeText(txt, teWindows1252, false))

    let e = newCodeEdit()
    let r1 = e.loadFromFile(p)
    check r1.encoding == teUtf8           # never guesses 8-bit
    check r1.invalidBytes > 0

    let r2 = e.loadFromFile(p, teWindows1252)
    check r2.encoding == teWindows1252
    check r2.invalidBytes == 0
    check e.encoding == teWindows1252
    check e.text == txt
    check not e.modified

    e.encoding = teLatin9
    check e.encoding == teLatin9
    check e.text == txt                   # text unchanged
    check e.modified                      # marked modified

    let copyPath = dir / "copy.txt"
    e.saveCopyTo(copyPath)
    check e.modified                      # saveCopyTo keeps modified
    check e.fileName == p
    check readFile(copyPath) == encodeText(txt, teLatin9, false)

  test "saveToFile raises IOError on unencodable char before writing or marking saved":
    let dir = tempDir("unenc")
    defer: removeDir(dir)
    let p = dir / "latin.txt"
    writeFile(p, "original")

    let e = newCodeEdit()
    e.loadFromFile(p)
    e.text = "line one\nabc\xE2\x82\xACdef"   # euro sign on line 2, column 4
    e.encoding = teLatin1
    check e.modified
    let savedName = e.fileName

    var msg = ""
    try:
      e.saveToFile(p)
      fail()
    except IOError as ex:
      msg = ex.msg
    check "line 2" in msg
    check "column 4" in msg
    check readFile(p) == "original"       # file untouched
    check e.modified                      # still modified
    check e.fileName == savedName         # fileName unchanged

  test "saveToFile raises IOError on unwritable path leaving state intact":
    let dir = tempDir("unwrit")
    defer: removeDir(dir)
    let p = dir / "ok.txt"
    writeFile(p, "keep me")

    let e = newCodeEdit()
    e.loadFromFile(p)
    discard e.replaceRange((0, 0), (0, 7), "changed")
    check e.modified
    let savedName = e.fileName
    let badPath = dir / "no_such_subdir" / "out.txt"

    var raised = false
    try:
      e.saveToFile(badPath)
    except IOError:
      raised = true
    check raised
    check readFile(p) == "keep me"
    check e.modified
    check e.fileName == savedName

  test "text= is always UTF-8, and UTF-16 gets its mark":
    let dir = tempDir("mark")
    defer: removeDir(dir)
    let e = newCodeEdit()
    e.text = "a\0b\0"
    check e.text == "a\0b\0"
    check e.encoding == teUtf8
    e.text = "é"
    e.encoding = teUtf16LE
    check e.hasBom
    e.saveToFile(dir / "u.txt")
    check readFile(dir / "u.txt") == "\xFF\xFE\xE9\0"
    let e2 = newCodeEdit()
    e2.loadFromFile(dir / "u.txt")
    check e2.encoding == teUtf16LE
    check e2.text == "é"
    e2.encoding = teUtf8
    check not e2.hasBom

  test "UTF-16 that would not be recognized without its mark is saved with one":
    let dir = tempDir("nomark")
    defer: removeDir(dir)
    let p = dir / "t.txt"
    writeFile(p, "a\0b\0")
    let e = newCodeEdit()
    e.loadFromFile(p)
    check e.encoding == teUtf16LE
    e.saveToFile(p)
    check readFile(p) == "a\0b\0"        # recognized: as it was
    e.replaceRange((0, 0), (0, 2), "你好")
    e.saveToFile(p)
    let e2 = newCodeEdit()
    e2.loadFromFile(p)
    check e2.encoding == teUtf16LE
    check e2.text == "你好"
