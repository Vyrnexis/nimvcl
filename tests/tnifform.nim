## NIF form files (`.nif`): the reader (also at compile time), the writer,
## `loadForm` and run-time loading, and the importer for legacy `.nfm` files
## (`parseNfm`, `nfmToNif`): `.nfm` is never read as a form file.

import std/[unittest, strutils, os]
import nimvcl
import nimvcl/dsl/[nfm, nifform]

const
  here = currentSourcePath().parentDir
  root = here.parentDir

# ------------------------------------------------------------ loadForm

loadForm Base, "nfm/inherit/base.nif"
loadForm Derived, "nfm/inherit/derived.nif"
loadForm Sample, "nfm/sample.nif"
loadForm Lists, "nfm/listdata.nif"

var log: seq[string]
proc okClick(self: Base, sender: Control) = log.add "base.ok"
proc okClick(self: Derived, sender: Control) = log.add "derived.ok"
proc extraClick(self: Derived, sender: Control) = log.add "extra"
proc okClick(self: Sample, sender: Control) = log.add "sample.ok"
proc exitClick(self: Sample, sender: MenuItem) = log.add "sample.exit"

# -------------------------------------------------------------- compile time

const nifSource = staticRead("nfm/sample.nif")
const nfmSource = staticRead("nfm_legacy/sample.nfm")
const viaVm = writeNifForm(parseNifForm(nifSource, "sample.nif"))
const viaVmNfm = writeNifForm(parseNfm(nfmSource, "sample.nfm"))
const vmUnicode = block:
  # the reader runs in the VM inside `loadForm`: non-ASCII and keyword-like names
  let n = parseNifForm("(form :café Form (object :inherited Panel (tag naïve\\2Ex)))", "u.nif")
  n.name & "/" & n.children[0].name & "/" & n.children[0].props[0].value.text
const vmError = block:
  var msg = ""
  try: discard parseNifForm("(form :A Form\n  (width 1\n", "bad.nif")
  except NfmError as e: msg = e.msg
  msg

# ------------------------------------------------------------------ helpers

proc sameValue(a, b: NfmValue): bool =
  a.kind == b.kind and a.text == b.text and a.items == b.items

proc sameNode(a, b: NfmNode): bool =
  if a.name != b.name or a.className != b.className or a.inherited != b.inherited or
     a.ancestor != b.ancestor or a.props.len != b.props.len or
     a.children.len != b.children.len: return false
  for i in 0 ..< a.props.len:
    if a.props[i].name != b.props[i].name or
       not sameValue(a.props[i].value, b.props[i].value): return false
  for i in 0 ..< a.children.len:
    if not sameNode(a.children[i], b.children[i]): return false
  true

proc roundTrips(nfmText: string, fileName = ""): bool =
  ## The guarantee of the format: a tree (here read from legacy `.nfm` text) ->
  ## NIF -> tree gives the same tree, and writing it again gives the same text.
  let n = parseNfm(nfmText, fileName)
  let nif = writeNifForm(n)
  let back = parseNifForm(nif, "x.nif")
  result = sameNode(n, back) and writeNifForm(back) == nif

proc errorOf(text: string): string =
  try:
    discard parseNifForm(text, "t.nif")
  except NfmError as e:
    return e.msg
  "no error"

# -------------------------------------------------------------------- tests

suite "NIF reader":
  test "the compile-time reader takes unicode and keyword-like identifiers":
    check vmUnicode == "café/inherited/naïve.x"

  const hand = """(.nif27)
(form :LoginForm Form
  (caption "Sign in")
  (width 400)
  (font (size 22) (style (set fsBold)))
  (color (rgb 0x33_66_99))
  (visible (false))
  (items (list "one" "two"))
  (onClick okClick)
  (object :okButton Button
    (anchors (set akRight akBottom))
    (isDefault (true)))
  (object . MenuItem (caption "-")))
"""
  test "the documented example":
    let n = parseNifForm(hand, "login.nif")
    check n.name == "LoginForm"
    check n.className == "Form"
    check not n.inherited
    check n.props.len == 8
    check n.props[2].name == "font.size"
    check n.props[2].value.kind == nvInt
    check n.props[3].name == "font.style"
    check n.props[3].value.items == @["fsBold"]
    check n.props[4].value.kind == nvColor
    check n.props[4].value.text == "#336699"
    check n.props[5].value.kind == nvBool
    check n.props[5].value.text == "false"
    check n.props[6].value.kind == nvList
    check n.props[7].value.kind == nvIdent
    check n.children.len == 2
    check n.children[0].name == "okButton"
    check n.children[0].props[0].value.items == @["akRight", "akBottom"]
    check n.children[1].name == ""
    check n.children[1].className == "MenuItem"
    check n.children[1].props[0].value.text == "-"

  test "without the header, and with comments":
    let a = parseNifForm(hand, "a.nif")
    let b = parseNifForm(hand.replace("(.nif27)\n", ""), "b.nif")
    check sameNode(a, b)
    let c = parseNifForm("""(form#the form# :F#name# Form
  (caption#why# "Sign#in"#c2#)
  (width 5#px#)
  (font#group# (size#sz# 22)))""", "c.nif")
    check c.name == "F"
    check c.props[0].value.text == "Sign#in"
    check c.props[1].value.text == "5"
    check c.props[2].name == "font.size"

  test "a BOM and CRLF line ends":
    let n = parseNifForm("\xEF\xBB\xBF" & hand.replace("\n", "\r\n"), "bom.nif")
    check n.children.len == 2

  test "compile time (inside loadForm)":
    check viaVm == viaVmNfm            # the importer runs in the VM too
    check "unexpected" notin viaVm
    check "t.nif" notin vmError
    check "bad.nif:3:1" in vmError or "bad.nif:2:" in vmError

  test "errors point at file:line:col":
    check errorOf("(form :A Form\n  (caption \"x\")\n  (width ))") ==
          "t.nif:3:3: the property `width` has no value"
    check errorOf("(form :A Form\n  (width (rgb 0x12)))").startsWith("t.nif:2:15: bad colour `0x12`")
    check errorOf("(form :A Form\n  (width (rgba 0x336699)))").startsWith("t.nif:2:16: bad colour `0x336699`: expected `(rgba 0xRRGGBBAA)`")
    check errorOf("(form :A Form\n  (caption \"x\"))\n(form)") ==
          "t.nif:3:1: unexpected `(form` after the end of the root object"
    check errorOf("  (object :A Form)") ==
          "t.nif:1:3: a form file starts with `(form :Name Class` (the root object), got `(object`"

  test "malformed input":
    for bad in ["", "   \n", "(form", "(form :A Form", "(form :A)", "(form A Form)",
                "(form :A Form (width))", "(form :A Form (width 1 2))",
                "(form :A Form (width x.y))", "(form :A Form (width (rgb 0x12)))", "(form :A Form (width (rgb \"#336699\")))",
                "(form :A Form (width (rgb 3368601)))",
                "(form :A Form (width 5u))", "(form :A Form (width 'c'))",
                "(form :A Form (width (list 1)))", "(form :A Form (x (set \"a\")))",
                "(form :A Form (width 1)))", "(form :A Form (inherited :b Button))",
                "(form :A Form (ancestor \"a.nif\") (inherited . Button))",
                "(form :A Form (ancestor 3))", "(form :A Form ())",
                "(form :a.b Form)", "(form :A For.m)", "(form :A Form \"x\")",
                "(form :A Form (object Button))", "(form :A Form (caption \"x)",
                "(form :A Form (width .))", "(form :A Form (width :x))",
                "(form :A Form (a (float \"x\")))", "42", "form"]:
      let e = errorOf(bad)
      checkpoint bad
      check e != "no error"
      check e.startsWith("t.nif:")

  test "a name that ends in a dot is an error, not a crash":
    check errorOf("(form :F Form\n  (caption foo.))") ==
          "t.nif:2:12: a name cannot end in `.` (got `foo.`)"
    check errorOf("(form :F. Form)").startsWith("t.nif:1:7: a name cannot end in `.`")

  test "escapes must be upper-case hex or a shortcut":
    check errorOf("(form :F Form\n  (caption \"a\\2eb\"))") ==
          "t.nif:2:12: bad escape `\\2e`: NIF escapes are `\\` and two upper-case " &
          "hex digits (`\\2E`), or one of `\\n \\t \\r \\| \\^`"
    check errorOf("(form :F Form\n  (cap\\2etion \"x\"))").startsWith("t.nif:2:3: bad escape `\\2e`")
    check errorOf("(form :F Form (a \\2e))").startsWith("t.nif:1:18: bad escape `\\2e`")
    check errorOf("(form :F Form (caption \"x\\\"))") != "no error"
    # valid escapes still read
    let n = parseNifForm("(form :F Form (caption \"a\\2Eb\\n\\^\\|\") (cap\\2Etion 1))")
    check n.props[0].value.text == "a.b\n\"\\"
    check n.props[1].name == "cap.tion"

  test "a comment on its own is explained":
    check errorOf("(form :F Form\n  # note #\n  (caption \"a\"))") ==
          "t.nif:2:3: a `#...#` comment must directly follow a tag or value, as in " &
          "`(caption#note# \"x\")`; a comment on its own is not allowed"
    check errorOf("#c#\n(form :F Form)").startsWith("t.nif:1:1: a `#...#` comment must directly follow")

  test "ancestor must be one non-empty path":
    check errorOf("(form :F Form\n  (ancestor (x 1)))") ==
          "t.nif:2:13: `ancestor` expects the path of the ancestor form file, like \"unit1.nif\""
    check errorOf("(form :F Form (ancestor))").startsWith("t.nif:1:15: `ancestor` expects")
    check errorOf("(form :F Form (ancestor \"\"))").startsWith("t.nif:1:25: `ancestor` expects")
    check errorOf("(form :F Form\n  (ancestor \"a.nif\")\n  (ancestor \"b.nif\"))") ==
          "t.nif:3:3: duplicate `ancestor`: a form has one ancestor"
    check parseNifForm("(form :F Form (ancestor \"a.nif\"))").ancestor == "a.nif"

suite "NIF writer":
  test "canonical layout":
    let n = parseNfm("""object F: Form
  caption = 'Hi'
  font.size = 12
  font.style = [fsBold]
  object a: Button
    onClick = go
  end
  object: Label
  end
end
""")
    check writeNifForm(n) == """(.nif27)
(form :F Form
  (caption "Hi")
  (font (size 12) (style (set fsBold)))
  (object :a Button
    (onClick go))
  (object . Label))
"""

  test "strings escape only what a string needs":
    let n = newNfmNode("F", "Form")
    n.add "caption", nfmString("a\"b\\c\n\t(x)[y]{z}~@'#:;é\x01\x7f")
    n.add "other", nfmString("Don't (beta) [x] {y} ~ @ # : é")
    let s = writeNifForm(n)
    check "(caption \"a\\22b\\5Cc\\0A\\09(x)[y]{z}~@'#:;é\\01\\7F\")" in s
    check "(other \"Don't (beta) [x] {y} ~ @ # : é\")" in s
    check sameNode(parseNifForm(s), n)
    # every byte but NUL round-trips, in a string and in a list
    var all = ""
    for i in 1 .. 255: all.add char(i)
    let m = newNfmNode("F", "Form")
    m.add "s", nfmString(all)
    m.add "l", NfmValue(kind: nvList, items: @[all, "(", "a\"b"])
    check sameNode(parseNifForm(writeNifForm(m)), m)

  test "numbers keep their text":
    for lit in ["0", "-5", "007", "12345678901234567890", "1.5", "-0.25", "2.5E+3", "1E5",
                "1e5", "1.5e-05", "3e+2", "0.0"]:
      check roundTrips("object F: Form\n  x = " & lit & "\nend\n")
    check "(x 1.5)" in writeNifForm(parseNfm("object F: Form\n  x = 1.5\nend\n"))
    check "(x (float \"1.5e-05\"))" in writeNifForm(parseNfm("object F: Form\n  x = 1.5e-05\nend\n"))

  test "root ancestor sub-properties stay distinct from inheritance":
    for base in ["", "(ancestor \"base.nif\")"]:
      let n = parseNifForm("(form :F Form " & base & " (ancestor\\2Ex 1))")
      check sameNode(parseNifForm(writeNifForm(n)), n)

  test "dotted paths remain readable beyond the tag nesting limit":
    let n = newNfmNode("F", "Form")
    n.add repeat("a.", 4096) & "x", nfmInt(1)
    n.add repeat("b.", 254) & "x", nfmBool(true)
    check sameNode(parseNifForm(writeNifForm(n)), n)
    let deep = parseNifForm("(form :F Form " & repeat("(object . Panel ", 255) & repeat(")", 256))
    var leaf = deep
    while leaf.children.len > 0: leaf = leaf.children[0]
    leaf.add "x", nfmInt(1)
    expect NfmError: discard writeNifForm(deep)
    leaf.props.setLen(0)
    leaf.children.add newNfmNode("", "Panel")
    expect NfmError: discard writeNifForm(deep)

  test "scalar values must write as one atom of the expected kind":
    for (kind, text) in [(nvInt, ""), (nvInt, "1.5"), (nvInt, "0b102"),
                         (nvInt, "1) (extra 2"), (nvBool, "list"),
                         (nvFloat, "1__2"), (nvColor, "#ok")]:
      let n = newNfmNode("F", "Form")
      n.add "x", NfmValue(kind: kind, text: text)
      expect NfmError: discard writeNifForm(n)
    for text in ["-0xFF", "0b101", "0o12", "1_000", "999999999999999999999"]:
      let n = parseNifForm("(form :F Form (x " & text & "))")
      check sameNode(parseNifForm(writeNifForm(n)), n)

  test "inheritance must survive writing":
    let n = newNfmNode("F", "Form")
    n.inherited = true
    expect NfmError: discard writeNifForm(n)
    n.inherited = false
    let child = newNfmNode("button", "Button")
    n.children.add child
    child.inherited = true
    expect NfmError: discard writeNifForm(n)
    n.inherited = true
    n.ancestor = "base.nif"
    check sameNode(parseNifForm(writeNifForm(n)), n)
    child.name = ""
    expect NfmError: discard writeNifForm(n)
    child.inherited = false
    child.ancestor = "other.nif"
    expect NfmError: discard writeNifForm(n)
    n.children[0] = nil
    expect NfmError: discard writeNifForm(n)

  test "linked frames must be readable after saving":
    let n = newNfmNode("F", "Form")
    let frame = newNfmNode("pane", "Frame")
    n.children.add frame
    let item = newNfmNode("button", "Button")
    item.inherited = true
    frame.overrides.add item
    expect NfmError: discard writeNifForm(n)
    frame.frameSource = "pane.nfm"
    expect NfmError: discard writeNifForm(n)
    frame.frameSource = "pane.nif"
    check parseNifForm(writeNifForm(n)).children[0].overrides[0].name == "button"
    frame.children.add item
    expect NfmError: discard writeNifForm(n)
    frame.children.setLen(0)
    frame.overrides.add item
    expect NfmError: discard writeNifForm(n)
    frame.overrides.setLen(1)
    item.name = ""
    expect NfmError: discard writeNifForm(n)

  test "a missing directive argument is reported before the form":
    for tag in [".indexat", ".unusedname"]:
      try:
        discard parseNifForm("(.nif27)\n(" & tag & " ) (form :F Form)", "sample.nif")
        fail()
      except NfmError as e:
        check "sample.nif:2:1" in e.msg and tag in e.msg

  test "a float keeps its kind and text":
    for t in ["1", "-3", "0", "1.5", "-0.25", "1E5", "2.5E+3", "1.5e-05", "1e5",
              "1_000.2_5E1_0", "-1_2.3", "1_0e-2"]:
      let n = newNfmNode("F", "Form")
      n.add "x", NfmValue(kind: nvFloat, text: t)
      let s = writeNifForm(n)
      checkpoint t & " -> " & s
      let back = parseNifForm(s)
      check back.props[0].value.kind == nvFloat
      check back.props[0].value.text == t
      check writeNifForm(back) == s
    let n = newNfmNode("F", "Form")
    n.add "a", NfmValue(kind: nvFloat, text: "1")
    n.add "b", NfmValue(kind: nvFloat, text: "1.5")
    n.add "c", NfmValue(kind: nvInt, text: "1")
    let s = writeNifForm(n)
    check "(a (float \"1\"))" in s
    check "(b 1.5)" in s
    check "(c 1)" in s

  test "identifier values, names and classes round-trip, including unicode and keyword-like ones":
    # what older releases wrote and what Nim accepts as identifiers
    let n = newNfmNode("café", "Form")
    n.add "x", nfmIdent("a.b")
    n.add "y", nfmIdent("naïve")
    n.add "z", NfmValue(kind: nvSet, items: @["p.q", "r", "ünï", "_x1"])
    let kid = newNfmNode("inherited", "Pänel")
    kid.add "font.síze", nfmInt(1)
    n.children.add kid
    n.children.add newNfmNode("end", "Panel")
    n.children.add newNfmNode("object", "Panel")
    let s = writeNifForm(n)
    check "(x a\\2Eb)" in s
    check sameNode(parseNifForm(s), n)

  test "keyword-like identifier values and class names round-trip":
    for kw in ["end", "object", "inherited"]:
      let n = newNfmNode("F", "Form")
      n.add "x", nfmIdent(kw)
      n.add "z", NfmValue(kind: nvSet, items: @[kw, "r"])
      n.children.add newNfmNode("k", kw)
      let s = writeNifForm(n)
      check sameNode(parseNifForm(s), n)
      check writeNifForm(parseNifForm(s)) == s

  test "identifiers that are not identifiers are refused by the writer":
    for bad in ["9lives", "a b", "x)", "a..b", ".a", "a.", "a.9b", "a\xFFb", "a\"b"]:
      let n = newNfmNode("F", "Form")
      n.add "x", nfmIdent(bad)
      expect NfmError: discard writeNifForm(n)
      let m = newNfmNode("F", "Form")
      m.add "z", NfmValue(kind: nvSet, items: @["r", bad])
      expect NfmError: discard writeNifForm(m)

  test "dotted properties nest by prefix, order is kept":
    check roundTrips("""object F: Form
  font.size = 1
  width = 2
  font.style = [fsBold]
  font.color = #ffffff
  a.b.c = 1
  a.b.d = 2
  a.e = 3
  font = x
  font.size = 9
end
""")
    let s = writeNifForm(parseNfm("object F: Form\n  a.b.c = 1\n  a.b.d = 2\n  a.e = 3\nend\n"))
    check "(a (b (c 1) (d 2)) (e 3))" in s

  test "a property that would read back as a value is written flat":
    # `(font (rgb 1))` would be a colour value of `font`
    let src = """object F: Form
  font.rgb = 1
  a.b.list = 'y'
  a.b.set = z
  q.list = 'k'
  q.size = 1
  w.true = 1
end
"""
    check roundTrips(src)
    let s = writeNifForm(parseNfm(src))
    check "(font\\2Ergb 1)" in s
    check "(q (list \"k\") (size 1))" in s

  test "colours are hex literals, short forms expanded":
    let s = writeNifForm(parseNfm("object F: Form\n  a = #fff\n  b = #3369\n  c = #AbCdEf\n  d = #11223344\nend\n"))
    check "(a (rgb 0xffffff))" in s
    check "(b (rgba 0x33336699))" in s
    check "(c (rgb 0xAbCdEf))" in s
    check "(d (rgba 0x11223344))" in s
    let n = parseNifForm(s)
    check n.props[0].value.kind == nvColor
    check n.props[0].value.text == "#ffffff"
    check n.props[1].value.text == "#33336699"

  test "the empty cases":
    check roundTrips("object F: Form\nend\n")
    check roundTrips("object F: Form\n  a = []\n  b = ()\n  c = ''\nend\n")
    check roundTrips("object: Form\nend\n")

  test "an inherited form":
    let n = parseNfm(readFile(here / "nfm_legacy" / "inherit" / "derived.nfm"))
    let s = writeNifForm(n)
    check "(ancestor \"base.nfm\")" in s
    let back = parseNifForm(s)
    check back.inherited and back.ancestor == "base.nfm"
    check back.children[0].inherited
    check sameNode(n, back)

  test "a root property called ancestor has no NIF form":
    let n = parseNfm("object F: Form\n  ancestor = 'x'\nend\n")
    expect NfmError: discard writeNifForm(n)

suite "round trip of every form file in the repository":
  test "legacy fixtures go through the importer":
    var files: seq[string]
    for f in walkDirRec(here / "nfm_legacy"):
      if f.endsWith(".nfm"): files.add f
    check files.len >= 5
    for f in files:
      checkpoint f
      check roundTrips(readFile(f), f)

  test "fixtures, examples and lightapp read back to the same tree":
    var files: seq[string]
    for dir in [here / "nfm", here / "nfm" / "inherit", here / "lightapp",
                root / "examples", here / "macro_fail"]:
      for f in walkFiles(dir / "*.nif"): files.add f
    check files.len >= 15
    var n = 0
    for f in files:
      let text = readFile(f)
      var tree: NfmNode
      try: tree = parseNifForm(text, f)
      except NfmError: continue                # an error fixture
      inc n
      checkpoint f
      let again = writeNifForm(tree)
      check sameNode(tree, parseNifForm(again, f))
      check writeNifForm(parseNifForm(again, f)) == again
    check n >= 15

suite "converter":
  test "nfmToNif matches the written fixtures":
    for name in ["sample", "listdata", "compat", "inherit" / "base", "inherit" / "derived"]:
      let f = here / "nfm_legacy" / (name & ".nfm")
      check nfmToNif(readFile(f), f, true) == readFile(here / "nfm" / (name & ".nif"))
  test "ancestor rewriting is optional":
    let f = here / "nfm_legacy" / "inherit" / "derived.nfm"
    check "(ancestor \"base.nfm\")" in nfmToNif(readFile(f), f)
    check "(ancestor \"base.nif\")" in nfmToNif(readFile(f), f, true)
  test "an invalid .nfm is an NfmError":
    expect NfmError: discard nfmToNif("object A: Form\n", "bad.nfm")

suite "convertNfmFiles":
  let legacy = here / "nfm_legacy" / "inherit"

  proc tempDir(tag: string): string =
    result = getTempDir() / ("nifform_" & tag & "_" & $getCurrentProcessId())
    removeDir result
    createDir result

  test "an ancestor in the set is rewritten to .nif":
    let dir = tempDir("conv1")
    defer: removeDir dir
    copyFile legacy / "base.nfm", dir / "base.nfm"
    copyFile legacy / "derived.nfm", dir / "derived.nfm"
    # the order does not matter, and `./` and `..` in the paths are normalized
    let r = convertNfmFiles([dir / "derived.nfm", dir / "x" / ".." / "base.nfm"])
    check r.len == 2
    check r[0].path == dir / "derived.nfm"
    check r[0].outPath == dir / "derived.nif"
    check r[0].error == ""
    check r[0].note == "ancestor base.nfm -> base.nif"
    check r[0].nif == readFile(here / "nfm" / "inherit" / "derived.nif")
    check r[1].error == "" and r[1].note == ""
    check r[1].nif == readFile(here / "nfm" / "inherit" / "base.nif")
    check parseNifForm(r[0].nif).ancestor == "base.nif"
    # nothing is written
    check not fileExists(dir / "derived.nif") and not fileExists(dir / "base.nif")

  test "an ancestor outside the set stays .nfm":
    let dir = tempDir("conv2")
    defer: removeDir dir
    copyFile legacy / "base.nfm", dir / "base.nfm"
    copyFile legacy / "derived.nfm", dir / "derived.nfm"
    let r = convertNfmFiles([dir / "derived.nfm"])
    check r[0].error == ""
    check r[0].note == "ancestor base.nfm is not converted in this run; unchanged"
    check parseNifForm(r[0].nif).ancestor == "base.nfm"

  test "a descendant of an ancestor that fails fails too":
    let dir = tempDir("conv3")
    defer: removeDir dir
    writeFile(dir / "base.nfm", "object Base: Form\n  caption = \n")
    copyFile legacy / "derived.nfm", dir / "derived.nfm"
    writeFile(dir / "third.nfm", "inherited Third: Third\n  ancestor = 'derived.nfm'\nend\n")
    let r = convertNfmFiles([dir / "third.nfm", dir / "derived.nfm", dir / "base.nfm"])
    check r[2].error != "" and r[2].nif == ""
    check r[1].error == "its ancestor base.nfm did not convert" and r[1].nif == ""
    check r[0].error == "its ancestor derived.nfm did not convert" and r[0].nif == ""

  when defined(linux):
    test "conflicting output names fail both inputs and their descendants":
      let dir = tempDir("collision")
      defer: removeDir dir
      for name in ["base.nfm", "base.NFM", "derived.nfm"]:
        copyFile legacy / name.toLowerAscii, dir / name
      let r = convertNfmFiles([dir / "derived.nfm", dir / "base.nfm", dir / "base.NFM"])
      check "ancestor" in r[0].error
      for i in 1 .. 2:
        check "conflicting output" in r[i].error and r[i].nif.len == 0

    test "directory aliases cannot hide a conflicting output":
      let dir = tempDir("alias")
      defer: removeDir dir
      createDir(dir / "forms")
      createSymlink(dir / "forms", dir / "alias")
      for name in ["base.nfm", "base.NFM"]:
        copyFile legacy / "base.nfm", dir / "forms" / name
      let results = convertNfmFiles([dir / "forms/base.nfm", dir / "alias/base.NFM"])
      for r in results: check "conflicting output" in r.error

  test "bad paths and a file listed twice":
    let dir = tempDir("conv4")
    defer: removeDir dir
    writeFile(dir / "a.nfm", "object A: Form\nend\n")
    writeFile(dir / "b.txt", "x")
    let r = convertNfmFiles([dir / "a.nfm", dir / "b.txt", dir / "a.nfm", dir / "missing.nfm"])
    check r[0].error == "" and r[0].nif.len > 0
    check r[1].error == "not a .nfm file"
    check r[2].error == "listed more than once"
    check r[3].error != ""
    check convertNfmFiles([]).len == 0

  test "every result reads back as the converted tree":
    for name in ["sample", "listdata", "compat"]:
      let f = here / "nfm_legacy" / (name & ".nfm")
      let r = convertNfmFiles([f])
      check r[0].error == ""
      check writeNifForm(parseNifForm(r[0].nif)) == r[0].nif
      check r[0].nif == nfmToNif(readFile(f), f)

suite "form text is NIF":
  const retired = ".nfm form files are no longer supported; convert it to NIF " &
    "with tools/nfm2nif.nim from the nimvcl repository " &
    "(or NimRAD's Project > Convert Forms to NIF...)"

  test "by file name":
    check parseFormText("(form :A Form)", "a.nif").name == "A"
    check parseFormText("(form :B Form)").name == "B"        # no file name: NIF
    check parseFormText("(form :C Form)", "c.txt").name == "C"
    expect NfmError: discard parseFormText("object B: Form\nend\n", "b.nif")
    expect NfmError: discard parseFormText("object B: Form\nend\n")
    check parseFormFile(here / "nfm" / "sample.nif").name == "Sample"

  test "a .nfm file name is refused, whatever the text":
    for (text, name) in [("object B: Form\nend\n", "b.nfm"), ("(form :A Form)", "dir/A.NFM")]:
      try:
        discard parseFormText(text, name)
        check false
      except NfmError as e:
        check e.msg == name & ": " & retired
        check e.fileName == name
    check isNfmFile("x.nfm") and isNfmFile("X.Nfm") and not isNfmFile("x.nif") and not isNfmFile("nfm")
    expect NfmError: discard parseFormFile(here / "nfm_legacy" / "sample.nfm")

suite "loadForm of .nif files":
  test "the typed form equals the one the run-time loader builds":
    check formToNfm(newLists()) ==
          formToNfm(loadNfmFile(here / "nfm" / "listdata.nif"))
    let f = newSample()
    check f.caption == "Sign in"
    check f.userLabel.caption == "It's a name"
    check f.userEdit.placeholder == "you@example.com"
    check f.okButton.isDefault
    log.setLen 0
    f.okButton.onClick(f.okButton)
    check log == @["sample.ok"]

  test "inherited forms":
    let f = newDerived()
    check f of Base
    check f.okButton.caption == "Fine"
    check f.panel1.width == 300
    check f.panel1.height == 100
    check f.extraButton.parent == Container(f.panel1)
    check f.extraLabel.caption == "Added"
    log.setLen 0
    f.okButton.onClick(f.okButton)
    f.extraButton.onClick(f.extraButton)
    check log == @["derived.ok", "extra"]
    check newBase().nameEdit.text == "base"

suite "run-time loading of .nif files":
  test "loadNfm by file name, loadNfmFile":
    let f = loadNfmFile(here / "nfm" / "listdata.nif")
    check f.name == "Lists"
    let g = loadNfm(readFile(here / "nfm" / "listdata.nif"), nil, nil, "listdata.nif")
    check formToNfm(g) == formToNfm(f)

  test "ancestors, saving and errors":
    let dir = getTempDir() / ("nifform_" & $getCurrentProcessId())
    createDir dir
    defer: removeDir dir
    copyFile here / "nfm" / "inherit" / "base.nif", dir / "base.nif"
    writeFile(dir / "desc.nif", "(form :Desc Desc\n  (ancestor \"base.nif\")\n  (caption \"Desc\"))")
    let opt = newNfmOptions(false)
    let a = loadNfmFile(dir / "desc.nif", nil, opt)
    check a.caption == "Desc"
    check a.inherited
    # saving an inherited form writes the differences
    check "(ancestor \"base.nif\")" in formToNfm(a)
    # errors name the file
    writeFile(dir / "broken.nif", "(form :A Form\n  (width ))")
    try:
      discard loadNfmFile(dir / "broken.nif")
      check false
    except NfmError as e:
      check e.msg.endsWith("broken.nif:2:3: the property `width` has no value")
    writeFile(dir / "badanc.nif", "(form :A A (ancestor \"broken.nif\"))")
    try:
      discard loadNfmFile(dir / "badanc.nif", nil, opt)
      check false
    except NfmError as e:
      check "broken.nif:2:3" in e.msg

  test "a .nfm file is refused by the run-time loader":
    let legacy = here / "nfm_legacy" / "sample.nfm"
    for call in [0, 1]:
      try:
        if call == 0: discard loadNfmFile(legacy)
        else: discard loadNfm("object A: Form\nend\n", nil, nil, "a.nfm")
        check false
      except NfmError as e:
        check ".nfm form files are no longer supported; convert it to NIF with tools/nfm2nif.nim from the nimvcl repository" in e.msg
        check "(or NimRAD's Project > Convert Forms to NIF...)" in e.msg

  test "a .nfm ancestor of a .nif form is refused, with the ancestor named":
    let dir = getTempDir() / ("nifform_anc_" & $getCurrentProcessId())
    createDir dir
    defer: removeDir dir
    writeFile(dir / "desc.nif", "(form :Desc Desc\n  (ancestor \"old.nfm\"))")
    for withFile in [false, true]:                     # the ancestor need not exist
      if withFile: copyFile here / "nfm_legacy" / "sample.nfm", dir / "old.nfm"
      try:
        discard loadNfmFile(dir / "desc.nif", nil, newNfmOptions(false))
        check false
      except NfmError as e:
        check "old.nfm: .nfm form files are no longer supported" in e.msg

suite "hostile NIF input":
  proc errOf(text: string): string =
    try:
      discard parseNifForm(text, "h.nif")
      result = ""
    except NfmError as e: result = e.msg

  test "names, classes, idents and set items must be plain identifiers":
    for bad in ["x\\29\\0A\\20\\20echo\\2042", "a\\22b", "a\\20b", "a\\28b"]:
      check "h.nif:1:" in errOf("(form :" & bad & " Form)")
      check "h.nif:1:" in errOf("(form :A " & bad & ")")
      check "h.nif:2:" in errOf("(form :A Form\n  (tag " & bad & "))")
      check "h.nif:2:" in errOf("(form :A Form\n  (anchors (set akLeft " & bad & ")))")
    # plain identifiers (and `nil`) still read
    check errOf("(form :A Form\n  (parent nil) (onClick okClick) (anchors (set akLeft)))") == ""

  test "property names are identifiers, every segment":
    for bad in ["x\\29\\0A\\20echo", "a\\20b", "a\\22b", "9x", "a\\2E\\2Eb", "a\\2E"]:
      check "h.nif:2:" in errOf("(form :A Form\n  (" & bad & " 1))")
      check "h.nif:2:" in errOf("(form :A Form\n  (font (" & bad & " 1)))")
      check "h.nif:3:" in errOf("(form :A Form\n  (object :b Panel\n  (" & bad & " 1)))")
    check errOf("(form :A Form\n  (font\\2Esize 1) (font (size 2)))") == ""
    check "h.nif:2:" in errOf("(form :A Form\n  (font (size\\20x 2)))")

  test "deep nesting fails cleanly":
    let n = 5000
    let deep = "(form :A Form " & "(a ".repeat(n) & "1" & ")".repeat(n) & ")"
    check "nested too deeply" in errOf(deep)
    let deepObj = "(form :A Form " & "(object :b Panel ".repeat(n) & ")".repeat(n) & ")"
    check "nested too deeply" in errOf(deepObj)

  test "exactly 256 levels are allowed, 257 are not":
    # the form is level 1
    for (extra, ok) in [(255, true), (256, false)]:
      let t = "(form :A Form " & "(a ".repeat(extra) & "1" & ")".repeat(extra) & ")"
      check (errOf(t) == "") == ok
      let o = "(form :A Form " & "(object :b Panel ".repeat(extra) & ")".repeat(extra) & ")"
      check (errOf(o) == "") == ok

  test "the writer refuses top-level properties the reader takes for objects":
    for nm in ["object", "inherited", "form", "object.x"]:
      let root = NfmNode(name: "A", className: "Form",
                         props: @[NfmProp(name: nm, value: nfmString("x"))])
      expect NfmError: discard writeNifForm(root)

suite "run-time loader hardening":
  proc loadErr(prop: string): string =
    try:
      discard loadNfm("(form :A Form\n  " & prop & ")", nil, newNfmOptions(true), "r.nif")
      result = ""
    except NfmError as e: result = e.msg

  test "hex integers past 64 bits are refused, not wrapped":
    check loadErr("(width 0x10000000000000001)") != ""
    check loadErr("(width 0x0000000000000000000000000001)") == ""
    check loadErr("(width 0x64)") == ""

  test "octal and binary integers past 64 bits are refused, not wrapped":
    check loadErr("(width 0o2000000000000000000001)") != ""
    check loadErr("(width 0o2000000000000000000000)") != ""
    check loadErr("(width 0b1" & "0".repeat(64) & ")") != ""
    check loadErr("(width 0b" & "0".repeat(70) & "1)") == ""
    check loadErr("(width 0o" & "0".repeat(30) & "17)") == ""
    check loadErr("(width 0o17)") == ""
    check loadErr("(width 0b101)") == ""

  test "handler names are validated before they are stored or bound":
    var bound: seq[string]
    let opt = newNfmOptions(true, proc (name, typeName: string): ref RootObj =
      bound.add name
      nil)
    for bad in ["true", "false", "a\\2Eb"]:
      try:
        discard loadNfm("(form :A Form\n  (object :b Button (onClick " & bad & ")))", nil, opt, "r.nif")
        check false
      except NfmError as e:
        check "expects a handler name" in e.msg
    check bound.len == 0
    # not strict: warned about, not stored
    let lax = newNfmOptions(false)
    let f = loadNfm("(form :A Form\n  (object :b Button (onClick true)))", nil, lax, "r.nif")
    check lax.warnings.len == 1
    check "(onClick" notin formToNfm(f)

  test "a too long ancestor chain is 'too deep', a loop is a loop":
    let dir = getTempDir() / ("nifform_deep_" & $getCurrentProcessId())
    createDir dir
    defer: removeDir dir
    for i in 0 .. 20:
      writeFile(dir / ("f" & $i & ".nif"),
                "(form :F" & $i & " Form\n  (ancestor \"f" & $(i + 1) & ".nif\"))")
    writeFile(dir / "f21.nif", "(form :F21 Form)")
    try:
      discard loadNfmFile(dir / "f0.nif", nil, newNfmOptions(false))
      check false
    except NfmError as e:
      check "too deep" in e.msg
    writeFile(dir / "loop.nif", "(form :L Form\n  (ancestor \"loop.nif\"))")
    try:
      discard loadNfmFile(dir / "loop.nif", nil, newNfmOptions(false))
      check false
    except NfmError as e:
      check "loops back" in e.msg

loadForm GridColumns, "nfm/gridcolumns.nif"

suite "forms: findings of the review":
  test "column editors and pick lists work in loadForm as in loadNfm":
    let f = newGridColumns()
    let g = loadNfmFile(here / "nfm/gridcolumns.nif")
    let gg = StringGrid(g.findComponent("grid"))
    check f.grid.colPickListsLines == @["", "a|b|c"]
    check f.grid.colEditorsText == gg.colEditorsText and gg.colEditorsText.len > 0
    check gg.colPickListsLines == f.grid.colPickListsLines

  test "numbers out of range are errors with a position, not the end of the program":
    for text in ["(.nif27)\n(form :F Form (caption \"x\"@999999999999999))",
                 "(form@1,99999999 :F Form)", "(form~zzzzzz :F Form)",
                 "(.indexat 99999999999999999999999)\n(form :F Form)",
                 "(.indexat 0xFFFF_FFFF_FFFF_FFFF)\n(form :F Form)",
                 "(form@1,99999999,form.nif :F Form)",
                 "(form@1,2,f.nim:F@zzzzzzzzzzzz Form)", "(form@1,2,f.nim~zzzzzzzz :F Form)"]:
      try:
        discard parseNifForm(text, "bad.nif")
        check false
      except NfmError as e: check "out of range" in e.msg and e.line in 1 .. 2
    # what the reader skips in a directive must not hide such a number
    for text in ["(.nif27 ' ) (form@zzzzzzzzzzzz :F Form)", "(.nif27 # ) (form@zzzzzzzzzzzz :F Form#a#)",
                 "(.nif27 ' ) (form@zzzzzzzzzzzz :F Form (caption \"it's\"))",
                 "(.indexat#a# 0xFFFFFFFFFFFFFFFF)\n(form :F Form)",
                 "(.indexat 0@999999999999999)\n(form :F Form)", "(.nif27", "(.nif27 \"x"]:
      expect NfmError: discard parseNifForm(text)
    check parseNifForm("(form@1,2,mainform.nif :Main Form (caption@~3 \"Hi\"@1,~2))").name == "Main"
    let n = parseNifForm("(.indexat 12)\n(form :F Form (caption#a@bcdefghijk# \"@999999999 #\"))")
    check n.props[0].value.text == "@999999999 #"

  test "a float64 property takes what a float32 cannot hold":
    let f = newForm()
    let e = newFloatSpinEdit(f)
    e.name = "num"
    e.maxValue = 1e100
    let g = loadNfm(formToNfm(f))
    check FloatSpinEdit(g.findComponent("num")).maxValue == 1e100
    expect NfmError: discard loadNfm("(form :F Form (width 1.0e100))")

  test "a DockPanel is docked or refused, whatever its name":
    expect NfmError: discard loadNfm("(form :F Form (object . DockPanel))")
    const inSite = "(form :F Form (object :site DockSite (object . DockPanel)))"
    expect NfmError: discard loadNfm(inSite)
    let g = loadNfm(inSite.replace("(object . DockPanel)", "(object :p DockPanel)"))
    check DockSite(g.findComponent("site")).panels[0].state == dpDocked
