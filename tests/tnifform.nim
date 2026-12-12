## NIF form files (`.nif`): the reader (also at compile time), the writer, the
## round trip with `.nfm`, `loadForm` and run-time loading of `.nif` files.

import std/[unittest, strutils, os]
import nimvcl
import nimvcl/dsl/[nfm, nifform]

const
  here = currentSourcePath().parentDir
  root = here.parentDir

# ------------------------------------------------------------ loadForm

loadForm Base, "nfm/inherit/base.nif"
loadForm Derived, "nfm/inherit/derived.nif"
loadForm MixedA, "nfm/inherit/mixeda.nfm"        # .nfm form, .nif ancestor
loadForm MixedB, "nfm/inherit/mixedb.nif"        # .nif form, .nfm ancestor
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
const nfmSource = staticRead("nfm/sample.nfm")
const viaVm = writeNfm(parseNifForm(nifSource, "sample.nif"))
const viaVmNfm = writeNfm(parseNfm(nfmSource, "sample.nfm"))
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
  ## The guarantee of the format: NFM -> tree -> NIF -> tree gives the same tree.
  let n = parseNfm(nfmText, fileName)
  let nif = writeNifForm(n)
  let back = parseNifForm(nif, "x.nif")
  result = sameNode(n, back) and writeNfm(back) == writeNfm(n) and
           writeNifForm(back) == nif

proc errorOf(text: string): string =
  try:
    discard parseNifForm(text, "t.nif")
  except NfmError as e:
    return e.msg
  "no error"

# -------------------------------------------------------------------- tests

suite "NIF reader":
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
    check viaVm == viaVmNfm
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

  test "strings are escaped as the spec says":
    let n = newNfmNode("F", "Form")
    n.add "caption", nfmString("a\"b\\c\n\t(x)[y]{z}~@'#:;é\x01\x7f")
    let s = writeNifForm(n)
    check "(caption \"a\\22b\\5Cc\\0A\\09\\28x\\29\\5By\\5D\\7Bz\\7D\\7E\\40\\27#:;é\\01\x7f\")" in s
    check sameNode(parseNifForm(s), n)

  test "numbers keep their text":
    for lit in ["0", "-5", "007", "12345678901234567890", "1.5", "-0.25", "2.5E+3", "1E5",
                "1e5", "1.5e-05", "3e+2", "0.0"]:
      check roundTrips("object F: Form\n  x = " & lit & "\nend\n")
    check "(x 1.5)" in writeNifForm(parseNfm("object F: Form\n  x = 1.5\nend\n"))
    check "(x (float \"1.5e-05\"))" in writeNifForm(parseNfm("object F: Form\n  x = 1.5e-05\nend\n"))

  test "idents that are not NIF identifiers":
    let n = newNfmNode("F", "Form")
    n.add "x", nfmIdent("a.b")
    n.add "y", nfmIdent("9lives")
    n.add "z", NfmValue(kind: nvSet, items: @["p.q", "r"])
    let s = writeNifForm(n)
    check "(x a\\2Eb)" in s
    check sameNode(parseNifForm(s), n)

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
    let n = parseNfm(readFile(here / "nfm" / "inherit" / "derived.nfm"))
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
  test "fixtures, examples and lightapp":
    var files: seq[string]
    for dir in [here / "nfm", here / "nfm" / "inherit", here / "lightapp",
                root / "examples", here / "macro_fail"]:
      for f in walkFiles(dir / "*.nfm"): files.add f
    check files.len >= 15
    var n = 0
    for f in files:
      let text = readFile(f)
      try: discard parseNfm(text, f)
      except NfmError: continue                # an error fixture
      inc n
      checkpoint f
      check roundTrips(text, f)
    check n >= 15

suite "converter":
  test "nfmToNif matches the written fixtures":
    for name in ["sample", "listdata", "inherit" / "base", "inherit" / "derived"]:
      let f = here / "nfm" / (name & ".nfm")
      check nfmToNif(readFile(f), f, true) == readFile(here / "nfm" / (name & ".nif"))
  test "ancestor rewriting is optional":
    let f = here / "nfm" / "inherit" / "derived.nfm"
    check "(ancestor \"base.nfm\")" in nfmToNif(readFile(f), f)
    check "(ancestor \"base.nif\")" in nfmToNif(readFile(f), f, true)

suite "format dispatch":
  test "by extension":
    check parseFormText("(form :A Form)", "a.nif").name == "A"
    check parseFormText("object B: Form\nend\n", "b.nfm").name == "B"
    check parseFormText("object B: Form\nend\n").name == "B"
    expect NfmError: discard parseFormText("object B: Form\nend\n", "b.nif")
    expect NfmError: discard parseFormText("(form :A Form)", "a.nfm")
    check parseFormFile(here / "nfm" / "sample.nif").name == "Sample"

suite "loadForm of .nif files":
  test "the typed form equals the one of the .nfm twin":
    check formToNfm(newLists()) ==
          formToNfm(loadNfmFile(here / "nfm" / "listdata.nfm"))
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

  test "an .nfm form with a .nif ancestor, and the other way round":
    let a = newMixedA()
    check a of Base
    check a.caption == "Mixed A"
    check a.okButton.caption == "OK"
    let b = newMixedB()
    check b of Base
    check b.caption == "Mixed B"
    check b.nameEdit.text == "from mixed b"

suite "run-time loading of .nif files":
  test "loadNfm by file name, loadNfmFile":
    let f = loadNfmFile(here / "nfm" / "listdata.nif")
    check f.name == "Lists"
    let g = loadNfm(readFile(here / "nfm" / "listdata.nif"), nil, nil, "listdata.nif")
    check formToNfm(g) == formToNfm(f)

  test "ancestors of either format":
    let dir = getTempDir() / ("nifform_" & $getCurrentProcessId())
    createDir dir
    defer: removeDir dir
    let inh = here / "nfm" / "inherit"
    copyFile inh / "base.nif", dir / "base.nif"
    copyFile inh / "base.nfm", dir / "base.nfm"
    copyFile inh / "mixeda.nfm", dir / "mixeda.nfm"
    copyFile inh / "mixedb.nif", dir / "mixedb.nif"
    let opt = newNfmOptions(false)
    let a = loadNfmFile(dir / "mixeda.nfm", nil, opt)
    check a.caption == "Mixed A"
    check a.inherited
    let b = loadNfmFile(dir / "mixedb.nif", nil, opt)
    check b.caption == "Mixed B"
    # saving an inherited form writes the differences (in .nfm text)
    check "ancestor = 'base.nif'" in formToNfm(a)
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
