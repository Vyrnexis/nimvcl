import std/[assertions, strutils, sequtils, random]
import nimvcl/controls/linediff

block emptyAndNewlines:
  doAssert lineDiff("", "").rows.len == 0
  doAssert lineDiff("a\r\nb\r\n", "a\nb\n").changes.len == 0
  let d = lineDiff("x", "x\n")
  doAssert d.changes == @[1]
  doAssert d.rows[1].left == -1 and d.rows[1].right == 1
  doAssert lineDiff("", "a").rows[0].left == -1
  doAssert lineDiff("a", "").rows[0].right == -1

block replacements:
  let d = lineDiff("let café = 1\nold", "let caféine = 2\nnew\nmore")
  doAssert d.changes == @[0] and d.rows.len == 3
  doAssert d.rows[2].left == -1
  doAssert d.rows[0].leftSpans == @[(4, 9), (12, 13)]
  doAssert d.rows[0].rightSpans == @[(4, 12), (15, 16)]

block large:
  let s = repeat("same\n", 12000)
  let sparse = lineDiff(s & "x\n" & s, s & "y\n" & s)
  doAssert sparse.changes == @[12000]
  let dense = lineDiff(repeat("a\n", 12000), repeat("b\n", 12000))
  doAssert dense.changes == @[0] and dense.rows.len == 12001
  doAssert dense.rows[11999].changed and not dense.rows[12000].changed

block alignment:
  # Compare the matched rows with a small independent LCS oracle.
  var rng = initRand(42)
  for trial in 0 ..< 400:
    let a = newSeqWith(rng.rand(14), $rng.rand(3))
    let b = newSeqWith(rng.rand(14), $rng.rand(3))
    var lengths: array[15, array[15, int]]
    for i, x in a:
      for j, y in b:
        lengths[i+1][j+1] = if x == y: lengths[i][j]+1
                            else: max(lengths[i+1][j], lengths[i][j+1])
    let d = lineDiff(a.join("\n"), b.join("\n"))
    var i, j, count: int
    for row in d.rows:
      if not row.changed:
        doAssert a[i] == b[j]
        inc count
      if row.left >= 0:
        doAssert row.left == i
        inc i
      if row.right >= 0:
        doAssert row.right == j
        inc j
    doAssert (i, j, count) == (a.len, b.len, lengths[a.len][b.len])
