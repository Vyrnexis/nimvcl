## Word wrap without a control: break positions, and rows against a plain model.
import std/[unittest, random, monotimes, times]
import nimvcl/controls/wrapmap

proc rule(cells: int, tab = 4): WrapRule =
  WrapRule(width: float32(cells) * 10, advance: 10, tabWidth: tab,
           measure: proc(text: string, a, b: int): float32 = (if b - a >= 3: 20 else: 10))

proc rowsOf(text: string, cells: int): seq[string] =
  var starts: seq[int] = @[]
  var indent = 0'f32
  wrapLine(text, rule(cells), starts, indent)
  result = @[]
  var a = 0
  for s in starts:
    result.add text[a ..< s]
    a = s
  result.add text[a .. ^1]

suite "wrapLine":
  test "breaks after blanks, and one blank may stick out":
    check rowsOf("", 4) == @[""]
    check rowsOf("abcd", 4) == @["abcd"]
    check rowsOf("ab cd ef", 5) == @["ab cd ", "ef"]
    check rowsOf("ab cd ", 5) == @["ab cd "]
    check rowsOf("aaa bbb ccc", 6) == @["aaa ", "bbb ", "ccc"]
  test "a word longer than a row is cut":
    check rowsOf("abcdefghij", 4) == @["abcd", "efgh", "ij"]
  test "many blanks go on in the next row":
    check rowsOf("ab       c", 4) == @["ab   ", "    ", "c"]
  test "wrapped rows keep the indentation, at most half a row":
    check rowsOf("  aaaa bbbb cc", 8) == @["  aaaa ", "bbbb ", "cc"]
    check rowsOf("        abcdefgh", 8) == @["        ", "abcd", "efgh"]
  test "tabs and wide characters":
    check rowsOf("\tabcd ef", 8) == @["\tabcd ", "ef"]
    check rowsOf("世界世界", 4) == @["世界", "世界"]
    check rowsOf("ab世界", 4) == @["ab世", "界"]
    check rowsOf("é", 1) == @["é"]
  test "no width: no wrapping":
    var starts = @[1]
    var indent = 1'f32
    wrapLine("a long line of text", rule(0), starts, indent)
    check starts.len == 0
  test "every row makes progress, and together they are the text":
    var rng = initRand(7)
    const parts = ["a", " ", "\t", "bc", "世", "é", "👩‍💻", "x\u0301", "  "]
    for _ in 0 ..< 400:
      var s = ""
      for _ in 0 ..< rng.rand(40): s.add parts[rng.rand(parts.high)]
      for cells in [1, 3, 8]:
        var joined = ""
        for i, r in rowsOf(s, cells):
          check r.len > 0 or (i == 0 and s.len == 0)
          joined.add r
        check joined == s

suite "WrapMap":
  test "against a plain model, with edits and folds":
    var rng = initRand(11)
    var rows: seq[int] = @[]
    for _ in 0 ..< 50: rows.add 1
    let m = newWrapMap(50)
    var hidden: seq[tuple[a, b: int]] = @[]
    for step in 0 ..< 600:
      case rng.rand(3)
      of 0, 1:
        let l = rng.rand(rows.high)
        rows[l] = 1 + rng.rand(4)
        m.setRows(l, rows[l])
      of 2:
        let first = rng.rand(rows.high)
        let oldN = 1 + rng.rand(min(3, rows.high - first))
        let newN = 1 + rng.rand(3)
        m.splice(first, oldN, newN)
        var fresh: seq[int] = @[]
        for _ in 0 ..< newN: fresh.add 1 + rng.rand(2)
        rows = rows[0 ..< first] & fresh & rows[first + oldN .. ^1]
        for i in 0 ..< newN: m.setRows(first + i, fresh[i])
        hidden = @[]
        m.setHidden(hidden)
      else:
        hidden = @[]
        var l = 1 + rng.rand(5)
        while l < rows.len:
          let b = min(l + rng.rand(4), rows.high)
          hidden.add (l, b)
          l = b + 2 + rng.rand(9)
        m.setHidden(hidden)
      var want: seq[(int, int)] = @[]
      for l, n in rows:
        var folded = false
        for h in hidden: folded = folded or (l >= h.a and l <= h.b)
        if folded: check m.lineToRow(l) == want.len - 1
        else:
          check m.lineToRow(l) == want.len
          for k in 0 ..< n: want.add (l, k)
      check m.rowCount == want.len
      for r, w in want: check m.rowToLine(r) == w

  test "a million lines":
    let m = newWrapMap(1_000_000)
    discard m.rowCount
    let t0 = getMonoTime()
    for i in 0 ..< 100_000:
      m.setRows(i * 7, 3)
      discard m.rowToLine(m.lineToRow(i * 9))
    let each = float((getMonoTime() - t0).inNanoseconds) / 1e5
    echo "  one edit and two lookups: ", each, " ns"
    when defined(release): check each < 5_000
