## EditModel tests: pure Nim, no SDL.
import std/[unittest, unicode]
import nimvcl/controls/[editmodel, textutil]

proc mk(s: string, caret = -1): EditModel =
  result = newEditModel(s)
  if caret >= 0: result.setCaret(caret)

func isBoundary(s: string, i: int): bool =
  i == 0 or i == s.len or (ord(s[i]) and 0xC0) != 0x80

suite "editmodel: basics":
  test "oversized selection extends to the end":
    let m = mk("héllo")
    m.select(1, high(int))
    check m.selectedText == "éllo"

  test "insert and caret":
    let m = newEditModel()
    check m.insert("abc")
    check m.text == "abc" and m.caret == 3 and not m.hasSelection
    m.setCaret(1)
    check m.insert("X")
    check m.text == "aXbc" and m.caret == 2

  test "insert strips newlines and control chars":
    let m = newEditModel()
    check m.insert("a\nb\r\tc\x01d\x7f")
    check m.text == "abcd"
    check not m.insert("\n\r")
    check m.text == "abcd"

  test "invalid utf-8 is dropped":
    let m = newEditModel()
    check m.insert("a\xFFb\xC3")
    check m.text == "ab"

  test "onChange fires once per change":
    let m = newEditModel()
    var n = 0
    m.onChange = proc() = inc n
    discard m.insert("hello")
    check n == 1
    m.selectAll()
    discard m.insert("x")          # replacing a selection: one change
    check n == 2
    discard m.deleteBackward()
    check n == 3
    discard m.deleteBackward()     # nothing to delete
    check n == 3
    discard m.undo()
    check n == 4
    m.setText("same")
    check n == 5
    m.setText("same")
    check n == 5

  test "selStart / selLength":
    let m = mk("hello world")
    m.selStart = 2
    m.selLength = 3
    check m.selStart == 2 and m.selLength == 3 and m.selectedText == "llo"
    check m.anchor == 2 and m.caret == 5
    m.select(6, 100)
    check m.selectedText == "world"

  test "clear":
    let m = mk("abc")
    m.clear()
    check m.text == "" and m.caret == 0
    check m.undo()
    check m.text == "abc"

suite "editmodel: multibyte":
  const s = "aé漢\u{1F600}z"        # a é 漢 😀 z (1+2+3+4+1 bytes)

  test "caret moves never split runes":
    let m = newEditModel(s)
    m.moveHome()
    var seen = @[0]
    while m.caret < m.len:
      m.moveRight()
      check isBoundary(s, m.caret)
      seen.add m.caret
    check seen == @[0, 1, 3, 6, 10, 11]
    while m.caret > 0:
      m.moveLeft()
      check isBoundary(s, m.caret)
    check m.caret == 0

  test "setCaret / select snap to boundaries":
    let m = newEditModel(s)
    m.setCaret(2)                 # inside é
    check m.caret == 1
    m.setCaret(8)                 # inside the emoji
    check m.caret == 6
    m.select(4, 3)                # inside 漢 .. inside emoji
    check isBoundary(s, m.selStart) and isBoundary(s, m.selEnd)

  test "delete removes whole runes":
    let m = newEditModel(s)
    check m.deleteBackward() and m.text == "aé漢\u{1F600}"
    check m.deleteBackward() and m.text == "aé漢"
    check m.deleteBackward() and m.text == "aé"
    m.moveHome()
    check m.deleteForward() and m.text == "é"
    check m.deleteForward() and m.text == ""
    check not m.deleteForward()

  test "maxLength counts runes":
    let m = newEditModel()
    m.maxLength = 3
    check m.insert("漢\u{1F600}éx")
    check m.text == "漢\u{1F600}é" and m.runeLen == 3
    check not m.insert("z")
    check m.len == 9

suite "editmodel: selection":
  test "extend and collapse":
    let m = mk("hello", 2)
    m.moveRight(extend = true)
    m.moveRight(extend = true)
    check m.selStart == 2 and m.selLength == 2 and m.caret == 4
    m.moveLeft(extend = true)
    check m.selLength == 1
    m.moveLeft()                  # collapse to the start, no extra step
    check not m.hasSelection and m.caret == 2
    m.moveRight(extend = true)
    m.moveRight(extend = true)
    m.moveRight()                 # collapse to the end
    check not m.hasSelection and m.caret == 4

  test "home / end extend":
    let m = mk("hello", 2)
    m.moveHome(extend = true)
    check m.selectedText == "he" and m.caret == 0 and m.anchor == 2
    m.moveEnd(extend = true)
    check m.selectedText == "llo"
    m.moveHome()
    check m.caret == 0 and not m.hasSelection

  test "select all and replace":
    let m = mk("hello")
    m.selectAll()
    check m.selectedText == "hello"
    check m.insert("x")
    check m.text == "x" and m.caret == 1

  test "insert replaces the selection":
    let m = mk("hello world")
    m.select(0, 5)
    check m.insert("bye")
    check m.text == "bye world" and m.caret == 3

  test "delete with selection removes it":
    let m = mk("hello world")
    m.select(5, 6)
    check m.deleteForward()
    check m.text == "hello" and m.caret == 5
    m.select(0, 2)
    check m.deleteBackward()
    check m.text == "llo"

  test "reversed selection":
    let m = mk("hello", 4)
    m.moveLeft(extend = true)
    m.moveLeft(extend = true)
    check m.selStart == 2 and m.selEnd == 4 and m.anchor == 4 and m.caret == 2

suite "editmodel: words":
  test "word left/right":
    let m = mk("foo bar  baz")
    m.moveHome()
    m.moveWordRight(); check m.caret == 4
    m.moveWordRight(); check m.caret == 9
    m.moveWordRight(); check m.caret == 12
    m.moveWordRight(); check m.caret == 12
    m.moveWordLeft(); check m.caret == 9
    m.moveWordLeft(); check m.caret == 4
    m.moveWordLeft(); check m.caret == 0

  test "punctuation is its own word":
    let m = mk("foo.bar, baz")
    m.moveHome()
    m.moveWordRight(); check m.caret == 3      # "foo"
    m.moveWordRight(); check m.caret == 4      # "."
    m.moveWordRight(); check m.caret == 7      # "bar"
    m.moveWordRight(); check m.caret == 9      # ", "
    m.moveWordRight(); check m.caret == 12

  test "unicode letters and digits are word characters":
    let m = mk("café 漢字 x1_y")
    m.moveHome()
    m.moveWordRight(); check m.caret == 6      # after "café "
    m.moveWordRight(); check m.caret == 13     # after "漢字 "
    m.moveWordRight(); check m.caret == m.len

  test "word movement extends selection":
    let m = mk("foo bar baz", 0)
    m.moveWordRight(extend = true)
    check m.selectedText == "foo "
    m.moveWordRight(extend = true)
    check m.selectedText == "foo bar "
    m.moveWordLeft(extend = true)
    check m.selectedText == "foo "

  test "ctrl delete":
    let m = mk("foo bar baz")
    check m.deleteBackward(word = true)
    check m.text == "foo bar "
    check m.deleteBackward(word = true)
    check m.text == "foo "
    m.moveHome()
    check m.deleteForward(word = true)
    check m.text == ""
    check not m.deleteForward(word = true)

  test "selectWord":
    let m = mk("foo bar  baz")
    m.selectWord(5)
    check m.selectedText == "bar"
    m.selectWord(8)                 # inside the double space
    check m.selectedText == "  "
    m.selectWord(m.len)             # end: the last word
    check m.selectedText == "baz"
    m.selectWord(0)
    check m.selectedText == "foo"
    check newEditModel("").selStart == 0
    let e = newEditModel("")
    e.selectWord(0)
    check not e.hasSelection

  test "selectWord multibyte":
    let m = mk("a 漢字 b")
    m.selectWord(3)
    check m.selectedText == "漢字"

suite "editmodel: filters":
  test "numbersOnly":
    let m = newEditModel()
    m.numbersOnly = true
    check m.insert("a1b2-3.")
    check m.text == "123"
    check not m.insert("abc")
    check m.text == "123"

  test "charCase":
    let m = newEditModel()
    m.charCase = ecUpperCase
    discard m.insert("abc é")
    check m.text == "ABC É"
    let l = newEditModel()
    l.charCase = ecLowerCase
    discard l.insert("ABC")
    check l.text == "abc"

  test "maxLength with selection":
    let m = mk("abcde")
    m.maxLength = 5
    check not m.insert("x") or m.text.len == 5
    m.select(1, 2)
    check m.insert("XYZ")           # 2 removed, 2 allowed
    check m.text == "aXYde"

  test "maxLength truncates paste":
    let m = newEditModel()
    m.maxLength = 4
    check m.insert("abcdefgh")
    check m.text == "abcd"

  test "setText applies maxLength, sanitises, moves caret to end":
    let m = newEditModel()
    m.maxLength = 3
    m.setText("ab\ncdef")
    check m.text == "abc" and m.caret == 3

  test "readOnly blocks edits but not selection":
    let m = mk("hello")
    m.readOnly = true
    check not m.insert("x")
    check not m.deleteBackward()
    check not m.deleteForward()
    check not m.undo()
    m.selectAll()
    check m.selectedText == "hello"
    m.moveHome()
    check m.caret == 0
    m.setText("abc")                # programmatic works
    check m.text == "abc"

suite "editmodel: undo":
  test "typing in a word coalesces":
    let m = newEditModel()
    for ch in "hello": discard m.insert($ch)
    check m.undo()
    check m.text == ""
    check not m.canUndo
    check m.redo()
    check m.text == "hello" and m.caret == 5

  test "a new word starts a new step":
    let m = newEditModel()
    for ch in "hello world": discard m.insert($ch)
    check m.undo(); check m.text == "hello "
    check m.undo(); check m.text == ""
    check m.redo(); check m.text == "hello "
    check m.redo(); check m.text == "hello world"
    check not m.redo()

  test "caret move breaks coalescing":
    let m = newEditModel()
    discard m.insert("ab")
    m.moveLeft()
    m.moveRight()
    discard m.insert("cd")
    check m.undo(); check m.text == "ab"
    check m.undo(); check m.text == ""

  test "backspace run coalesces":
    let m = newEditModel("hello")
    for _ in 1 .. 3: discard m.deleteBackward()
    check m.text == "he"
    check m.undo()
    check m.text == "hello" and m.caret == 5

  test "delete run coalesces, differs from backspace":
    let m = mk("abcdef", 0)
    discard m.deleteForward(); discard m.deleteForward()
    discard m.deleteBackward()           # no-op at 0, must not corrupt
    check m.text == "cdef"
    m.setCaret(2)
    discard m.deleteBackward()           # new run
    check m.text == "cef"
    check m.undo(); check m.text == "cdef"
    check m.undo(); check m.text == "abcdef"

  test "paste is its own step and ends the typing run":
    let m = newEditModel()
    discard m.insert("a"); discard m.insert("b")
    discard m.insert("PASTE")
    discard m.insert("c")
    check m.undo(); check m.text == "abPASTE"
    check m.undo(); check m.text == "ab"
    check m.undo(); check m.text == ""

  test "undo restores the selection":
    let m = mk("hello")
    m.select(1, 3)
    discard m.insert("X")
    check m.text == "hXo"
    check m.undo()
    check m.text == "hello" and m.selStart == 1 and m.selLength == 3

  test "a new edit clears redo":
    let m = newEditModel()
    discard m.insert("a")
    discard m.undo()
    check m.canRedo
    discard m.insert("b")
    check not m.canRedo

  test "word delete is a step of its own":
    let m = newEditModel("foo bar baz")
    discard m.deleteBackward(word = true)
    discard m.deleteBackward(word = true)
    check m.text == "foo "
    check m.undo(); check m.text == "foo bar "
    check m.undo(); check m.text == "foo bar baz"

  test "undo of typing over selection then typing more is one step":
    let m = mk("hello")
    m.selectAll()
    discard m.insert("a"); discard m.insert("b")
    check m.text == "ab"
    check m.undo()
    check m.text == "hello"

  test "history is bounded":
    let m = newEditModel()
    for i in 0 ..< 700:
      discard m.insert("word ")        # each pair of inserts is a new step
      m.moveEnd()
    var n = 0
    while m.undo(): inc n
    check n <= 500

suite "editmodel: password":
  test "displayText":
    let bullet = Rune(0x2022)
    let m = newEditModel("aé漢\u{1F600}")
    check m.displayText(bullet) == "••••"
    check m.displayText(Rune('*')) == "****"

  test "index mapping":
    let bullet = Rune(0x2022)           # 3 bytes
    let m = newEditModel("aé漢")     # boundaries 0 1 3 6
    check m.toDisplayIndex(0, bullet) == 0
    check m.toDisplayIndex(1, bullet) == 3
    check m.toDisplayIndex(3, bullet) == 6
    check m.toDisplayIndex(6, bullet) == 9
    check m.toModelIndex(0, bullet) == 0
    check m.toModelIndex(3, bullet) == 1
    check m.toModelIndex(6, bullet) == 3
    check m.toModelIndex(9, bullet) == 6
    check m.toModelIndex(100, bullet) == 6
    check m.toModelIndex(4, bullet) == 1     # inside a mask char: rounds down
    let a = Rune('*')
    for i in [0, 1, 3, 6]:
      check m.toModelIndex(m.toDisplayIndex(i, a), a) == i

suite "textutil":
  test "invalid UTF-8 is dropped or replaced":
    check cleanUtf8("a\xFFb\xC3\xA9\xE2\x82") == "ab\xC3\xA9"
    var n = 0
    check repairUtf8("a\xFFb", n) == "a\xEF\xBF\xBDb" and n == 1
    check cleanUtf8("fine é") == "fine é"
    check firstInvalidUtf8("ok\xC0\x80") == 2

  test "spliceSeq moves the tail once and keeps or resets the entries":
    var a = @[1, 2, 3, 4, 5]
    a.spliceSeq(1, 2, 4)                       # 2, 3 -> four entries
    check a == @[1, 2, 3, 0, 0, 4, 5]
    a.spliceSeq(1, 4, 1)
    check a == @[1, 2, 4, 5]
    a.respliceSeq(1, 1, 2)
    check a == @[1, 0, 0, 4, 5]
    var l = @["a", "b", "c"]
    l.replaceRange(1, 1, ["x", "y", "z"])
    check l == @["a", "x", "y", "z", "c"]

  test "word movement is shared by every model":
    check wordLeftIn("foo  bar", 8) == 5
    check wordRightIn("foo  bar", 0) == 5
    check wordRangeIn("foo  bar", 4) == (3, 5)
    check identRangeIn("a.foo_1", 4) == (2, 7)

  test "firstInvalidUtf8 clamps its range to the string":
    check firstInvalidUtf8("a", 0, 8) == -1
    check firstInvalidUtf8("abcdefghij", 0, 100) == -1
    check firstInvalidUtf8("abc\xFFdefghijkl", -5, 1000) == 3
    check firstInvalidUtf8("", 0, 8) == -1
    check firstInvalidUtf8("abc", 5, 8) == -1
    check firstInvalidUtf8("ab\xFF", 1) == 2

suite "editmodel: grapheme clusters":
  test "a joiner between letters does not make them one":
    let s = "\u0645\u200D\u0646"          # Persian letters
    check nextCluster(s, 0) == 5
    check prevCluster(s, s.len) == 5
    check nextCluster(s, 5) == s.len

  test "prevCluster / nextCluster / snapCluster basics":
    # combining acute: e + U+0301
    let comb = "a" & "e\u{0301}" & "b"
    check nextCluster(comb, 0) == 1
    check nextCluster(comb, 1) == 4
    check nextCluster(comb, 4) == 5
    check prevCluster(comb, 5) == 4
    check prevCluster(comb, 4) == 1
    check prevCluster(comb, 1) == 0
    check snapCluster(comb, 2) == 1

    # variation selector: heart + U+FE0F
    let vs = "\u{2764}\u{FE0F}x"
    check nextCluster(vs, 0) == vs.len - 1
    check prevCluster(vs, vs.len - 1) == 0

    # skin tone modifier: waving hand + medium-dark
    let skin = "\u{1F44B}\u{1F3FE}!"
    check nextCluster(skin, 0) == skin.len - 1
    check prevCluster(skin, skin.len - 1) == 0

    # ZWJ family sequence
    let fam = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
    check nextCluster(fam, 0) == fam.len
    check prevCluster(fam, fam.len) == 0
    check snapCluster(fam, 4) == 0

    # regional indicator pairs (US, GB, then lone U)
    let flags = "\u{1F1FA}\u{1F1F8}\u{1F1EC}\u{1F1E7}\u{1F1FA}"
    check nextCluster(flags, 0) == 8
    check nextCluster(flags, 8) == 16
    check nextCluster(flags, 16) == 20
    check prevCluster(flags, 20) == 16
    check prevCluster(flags, 16) == 8
    check prevCluster(flags, 8) == 0

    # keycap: 1 + FE0F + 20E3
    let kc = "1\u{FE0F}\u{20E3}z"
    check nextCluster(kc, 0) == kc.len - 1
    check prevCluster(kc, kc.len - 1) == 0

    # tag sequence (Scotland flag)
    let tag = "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}!"
    check nextCluster(tag, 0) == tag.len - 1
    check prevCluster(tag, tag.len - 1) == 0

    # invalid UTF-8 stays safe
    let bad = "\xFF\xFEa\x80b"
    var i = 0
    while i < bad.len:
      let n = nextCluster(bad, i)
      check n > i
      i = n
    i = bad.len
    while i > 0:
      let p = prevCluster(bad, i)
      check p < i
      i = p

  test "moveLeft, moveRight, deleteBackward, deleteForward treat clusters as one":
    let fam = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
    let m = newEditModel("a" & fam & "b")
    m.moveLeft()
    check m.caret == 1 + fam.len
    m.moveLeft()
    check m.caret == 1
    m.moveRight()
    check m.caret == 1 + fam.len
    m.moveRight(extend = true)
    check m.selectedText == "b"
    m.setCaret(1 + fam.len)
    check m.deleteBackward()
    check m.text == "ab"
    m.setText("a" & fam & "b")
    m.setCaret(1)
    check m.deleteForward()
    check m.text == "ab"

  test "clusters are the same in both directions":
    const parts = ["a", " ", "é", "e\u0301", "\u{1F1FA}", "\u{1F1F8}", "\uFE0F", "\u0301",
                   "\u200D", "\u{1F468}", "\u{1F3FD}", "1\uFE0F\u20E3", "漢"]
    var n = 7
    for round in 1 .. 4000:
      var s = ""
      for i in 1 .. 5:
        n = (n * 1103515245 + 12345) and 0x7fffffff
        s.add parts[(n shr 8) mod parts.len]
      var fwd, back = @[0]
      while fwd[^1] < s.len: fwd.add nextCluster(s, fwd[^1])
      back = @[s.len]
      while back[0] > 0: back.insert(prevCluster(s, back[0]), 0)
      if fwd != back:
        checkpoint $cast[seq[byte]](s) & " " & $fwd & " " & $back
        check false
        break
