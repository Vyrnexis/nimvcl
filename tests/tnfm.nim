## Form files (NIF): run-time loader, `loadForm`, `formToNfm`, converters, and
## the importer for legacy `.nfm` files.

import std/[unittest, strutils, tables, os, osproc, tempfiles]
import nimvcl
import nimvcl/dsl/[nfm, props_std]
import nimvcl/core/timer {.all.}
import nimvcl/controls/actions {.all.}

const
  here = currentSourcePath().parentDir
  root = here.parentDir

# --------------------------------------------------------------- loadForm

loadForm Sample, "nfm/sample.nif"
loadForm NonVis, "nfm/nonvisual.nif"
loadForm EnumName, "nfm/enumname.nif"
loadForm TextRole, "nfm/textrole.nif"
loadForm AliasAnchorForm, "nfm/alias_anchor.nif"

var clicks, exits: int
proc okClick(self: Sample, sender: Control) = inc clicks
proc exitClick(self: Sample, sender: MenuItem) = inc exits

# --------------------------------------------------- the `form` equivalent

form Equiv:
  name = "Equiv"
  width = 300; height = 200
  caption = "Eq"
  Label hello:
    left = 10; top = 5
    caption = "It's"
    focusControl = self.name1
  Edit name1:
    left = 10; top = 30
    anchors = {akLeft, akTop, akRight}
  Button go:
    left = 10; top = 60
    caption = "Go"
    isDefault = true
    onClick: inc clicks

const equivNif = """(.nif27)
(form :Equiv Form
  (width 300)
  (height 200)
  (caption "Eq")
  (object :hello Label
    (left 10)
    (top 5)
    (caption "It's")
    (focusControl name1))
  (object :name1 Edit
    (left 10)
    (top 30)
    (anchors (set akLeft akTop akRight)))
  (object :go Button
    (left 10)
    (top 60)
    (caption "Go")
    (isDefault (true))))
"""

proc fails(src: string, line, col: int, msg: string, fileName = "t.nfm") =
  try:
    discard parseNfm(src, fileName)
    checkpoint "expected an NfmError for: " & src
    fail()
  except NfmError as e:
    check e.line == line
    check e.col == col
    check msg in e.msg
    check e.msg.startsWith(fileName & ":" & $line & ":" & $col & ": ")

suite "importer for legacy .nfm files (parseNfm)":
  test "structure":
    let n = parseNfm(readFile(here / "nfm_legacy" / "sample.nfm"), "sample.nfm")
    check n.name == "Sample"
    check n.className == "Form"
    check n.props.len == 3
    check n.props[2].name == "caption"
    check n.props[2].value.kind == nvString and n.props[2].value.text == "Sign in"
    check n.children.len == 7
    let bar = n.children[0]
    check bar.className == "MainMenu"
    check bar.children[0].children[0].name == ""
    check bar.children[0].children[0].props[1].value.text == "Ctrl+Q"
    let ok = n.children[3]
    check ok.props[0].name == "left" and ok.props[0].line == 29
    check ok.props[1].value.kind == nvInt
    check ok.props[3].name == "font.style" and ok.props[3].value.items == @["fsBold"]
    check ok.props[4].value.kind == nvColor
    check ok.props[7].value.kind == nvBool
    check n.children[4].props[2].value.items == @["Viewer", "Editor"]
    check n.children[0].line == 5 and n.children[0].col == 3

  test "comments and layout freedom":
    let n = parseNfm("// header\nobject A: Form   // root\n  caption='x'  width=3\n  object b:Button end\nend")
    check n.props.len == 2 and n.children.len == 1
    check writeNifForm(n) ==
          "(.nif27)\n(form :A Form\n  (caption \"x\")\n  (width 3)\n  (object :b Button))\n"

  test "nesting is limited":
    proc nested(levels: int): string =
      for i in 1 .. levels: result.add "object: Panel\n"
      for i in 1 .. levels: result.add "end\n"
    discard parseNfm(nested(256))
    fails(nested(257), 257, 1, "nested too deeply")

  test "syntax errors carry line:col":
    fails("", 1, 1, "starts with `object Name: Class`")
    fails("form A: Form end", 1, 1, "starts with `object")
    fails("object A: Form\n  caption = 'x'\n", 3, 1, "missing `end` for the object `A` opened at 1:1")
    fails("object A Form\nend", 1, 10, "expected `:` and a class name")
    fails("object A:\nend", 2, 1, "expected a class name")
    fails("object A: Form\n  caption 'x'\nend", 2, 11, "expected `=` after the property name `caption`")
    fails("object A: Form\n  caption = 'abc\nend", 2, 13, "unterminated string")
    fails("object A: Form\n  caption = 'a\\qb'\nend", 2, 15, "unknown escape \\q")
    fails("object A: Form\n  caption = 'a\\xZZ'\nend", 2, 15, "bad escape \\x")
    fails("object A: Form\n  color = #12\nend", 2, 11, "bad colour `#12`")
    fails("object A: Form\n  color = @\nend", 2, 11, "unexpected character `@`")
    fails("object A: Form\n  width = \nend", 3, 1, "expected a value, got `end`") # `end` is read as an identifier value
    fails("object A: Form\n  anchors = [akLeft akTop]\nend", 2, 21, "expected `,` or `]`")
    fails("object A: Form\n  items = ('a', 'b')\nend", 2, 15, "expected a string or `)`")
    fails("object A: Form\nend\nobject B: Form\nend", 3, 1, "after the end of the root object")
    fails("object A: Form\n  a.b = x.y\nend", 2, 9, "a value cannot contain `.`")
    fails("object a.b: Form\nend", 1, 8, "an object name cannot contain `.`", "x.nfm")

suite "run-time loading":
  test "builds the tree of the form macro equivalent":
    let a = loadNfm(equivNif)
    let b = newEquiv()
    check formToNfm(a) == formToNfm(b)
    check formToNfm(b) == equivNif
    check a.findComponent("go") != nil
    check Button(a.findComponent("go")).isDefault
    check Label(a.findComponent("hello")).focusControl == Control(a.findComponent("name1"))
    check a.name == "Equiv"

  test "textRole of a Label and a Panel streams (loadForm, loadNfm and the writer)":
    let c = newTextRole()
    check c.accent.textRole == tcAccent and c.quiet.muted and c.card.textRole == tcDanger
    let x = readFile(here / "nfm" / "textrole.nif")
    let f = loadNfm(x)
    check Label(f.findComponent("accent")).textRole == tcAccent
    check Panel(f.findComponent("card")).textRole == tcDanger
    check formToNfm(f) == x          # muted is written as `muted`, not twice

  test "formToNfm(loadNfm(x)) == x":
    let x = readFile(here / "nfm" / "sample.nif")
    let f = loadNfm(x)
    check formToNfm(f) == x
    check f.caption == "Sign in"
    let ok = Button(f.findComponent("okButton"))
    check ok.font.size == 18
    check ok.font.style == {fsBold}
    check ok.color == hex"#336699"
    check ok.font.color == hex"#aa0000"
    check ok.isDefault
    check ComboBox(f.findComponent("roleCombo")).itemIndex == 1
    let lv = ListView(f.findComponent("table"))
    check lv.columns.len == 2
    check lv.columns[1].alignment == taRight
    check StatusBar(f.findComponent("status")).panels[0].text == "Ready"
    let m = MainMenu(f.findComponent("mainMenu"))
    check m.items[0].caption == "&File"
    check m.items[0][0].shortcut == shortcut("Ctrl+Q")
    check f.menuBar == Control(m)

  test "onCreate fires once after the whole tree is built":
    var got: seq[string]
    var table: Table[string, NotifyEvent]
    table["made"] = proc(s: Control) = got.add "made " & $Container(s).children.len
    let f = loadNfm("(form :A Form\n  (onCreate made)\n  (object :b Button))", table)
    check got == @["made 1"]
    f.notifyCreated()
    check got.len == 1

  test "handlers are bound by name":
    var got: seq[string]
    var table: Table[string, NotifyEvent]
    table["okClick"] = proc(s: Control) = got.add "ok"
    let src = "(.nif27)\n(form :A Form\n  (object :b Button\n    (onClick okClick)))\n"
    let f = loadNfm(src, table)
    let b = Button(f.findComponent("b"))
    b.onClick(b)
    check got == @["ok"]
    check formToNfm(f) == src                      # the name is remembered
    try:
      discard loadNfm(src.replace("okClick", "nope"), table)
      fail()
    except NfmError as e:
      check "no handler `nope`" in e.msg
      check e.line == 4 and e.col == 14
    # without a resolver the names are only recorded
    let g = loadNfm(src)
    check Button(g.findComponent("b")).onClick == nil
    check formToNfm(g) == src

  test "a handler named with unicode letters is bound like the NIF reader accepts it":
    var got: seq[string]
    var table: Table[string, NotifyEvent]
    table["café"] = proc(s: Control) = got.add "café"
    let src = "(.nif27)\n(form :A Form\n  (object :b Button\n    (onClick café)))\n"
    let f = loadNfm(src, table)
    let b = Button(f.findComponent("b"))
    b.onClick(b)
    check got == @["café"]
    check formToNfm(f) == src
    # handler-specific limits stay: no dotted names, no reserved words
    for bad in ["a.b", "end", "true"]:
      try:
        discard loadNfm("(form :A Form\n  (onCreate " & bad & "))", table)
        fail()
      except NfmError: discard

  test "problems are reported with positions, or collected when not strict":
    template loadFails(src: string, ln, cl: int, expected: string) =
      try:
        discard loadNfm(src, fileName = "t.nif")
        fail()
      except NfmError as e:
        check e.line == ln
        check e.col == cl
        check expected in e.msg
    loadFails("(form :A Form\n  (object :b Buttn))", 2, 3, "unknown class `Buttn`")
    loadFails("(form :A Form\n  (object :b Button\n    (captoin \"x\")))", 3, 5,
              "class `Button` has no property `captoin`")
    loadFails("(form :A Form\n  (object :b Button\n    (align alMiddle)))", 3, 12,
              "`alMiddle` is not a value of Align")
    loadFails("(form :A Form\n  (object :b Button\n    (align alMiddle)))", 3, 12, "alClient")
    loadFails("(form :A Form\n  (object :b Button\n    (width \"wide\")))", 3, 12,
              "`width` expects a number")
    loadFails("(form :A Form\n  (object :b Button\n    (anchors (set akSide))))", 3, 14,
              "`akSide` is not an element of Anchors")
    loadFails("(form :A Form\n  (object :b Label\n    (focusControl ghost)))", 3, 19,
              "`ghost` (value of `focusControl`) is not an object")
    loadFails("(form :A Form\n  (object :b Button)\n  (object :b Button))", 3, 3,
              "duplicate object name `b`")
    loadFails("(form :A Button)", 1, 1, "not a Form")
    loadFails("(form :A Form\n  (object :b Button\n    (font 3)))", 3, 11,
              "is set through its parts")
    let opts = newNfmOptions(strict = false)
    let f = loadNfm("(form :A Form\n  (bogus 1)\n  (object :b Buttn\n    (caption \"x\"))\n  (object :c Button\n    (caption \"y\")))", options = opts)
    check opts.warnings.len == 2
    check "unknown class `Buttn`" in opts.warnings[0]
    check "has no property `bogus`" in opts.warnings[1]
    check f.findComponent("b") == nil
    check Button(f.findComponent("c")).caption == "y"

  test "sub-properties, escapes and all value kinds survive a round trip":
    let src = """(form :A Form
  (object :p Panel
    (margins (left 4) (bottom 2.5))
    (constraints (minWidth 50))
    (font (family "mono"))
    (caption "a\0A\09b 'q' \5C")
    (color (rgba 0x11223344))
    (align alTop)
    (anchors (set))))
"""
    let f = loadNfm(src)
    let p = Panel(f.findComponent("p"))
    check p.margins == spacing(4, 0, 0, 2.5)
    check p.caption == "a\n\tb 'q' \\"
    check p.color == rgba(0x11, 0x22, 0x33, 0x44)
    check p.anchors == {}
    check p.font.family == "mono"
    let again = formToNfm(f)
    check again.contains("(anchors (set))")
    check formToNfm(loadNfm(again)) == again

suite "font.color in form files":
  test "written only when set, restored by the run-time loader":
    let f = newForm(nil, 100, 100)
    f.name = "F"
    let l = newLabel(f, "x")
    l.name = "l"
    let e = newEdit(f)
    e.name = "e"
    check "(font" notin formToNfm(f)
    l.fontColor = hex"#336699"
    e.fontColor = hex"#aa000080"
    let text = formToNfm(f)
    check "(font (color (rgb 0x336699)))" in text
    check "(font (color (rgba 0xaa000080)))" in text
    check text.count("(font") == 2
    check "(family" notin text and "(size" notin text   # only the colour differs
    let g = loadNfm(text)
    check Label(g.findComponent("l")).fontColor == hex"#336699"
    check Edit(g.findComponent("e")).fontColor == hex"#aa000080"
    check formToNfm(g) == text

  test "a font that is inherited writes nothing":
    let f = newForm(nil, 100, 100)
    f.name = "F"
    let p = newPanel(f)
    p.name = "p"
    p.fontColor = hex"#336699"
    let l = newLabel(p, "x")
    l.name = "l"
    check l.fontColor == hex"#336699"               # follows the panel (parentFont)
    let text = formToNfm(f)
    check text.count("(font") == 1

  test "an own font or colour equal to the class default under another parent value is saved (N24)":
    let f = newForm(nil, 100, 100)
    f.name = "F"
    let p = newPanel(f)
    p.name = "p"
    p.fontColor = hex"#336699"
    p.color = hex"#102030"
    let l = newLabel(p, "x")
    l.name = "l"
    l.font = currentTheme().font                    # the class default, the panel's differs
    l.color = hex"#ffffff"
    let want = l.font
    let text = formToNfm(f)
    let g = loadNfm(text)
    let l2 = Label(Panel(g.findComponent("p")).children[0])
    check l2.font == want
    check not l2.parentFont
    check formToNfm(g) == text

  test "the old textColor name still loads, and is written as font.color":
    let f = loadNfm("(form :F Form\n  (object :p Panel\n    (textColor (rgb 0x00ff00))))")
    check Panel(f.findComponent("p")).fontColor == hex"#00ff00"
    check "(font (color (rgb 0x00ff00)))" in formToNfm(f)
    check "textColor" notin formToNfm(f)

suite "loadForm (compile time)":
  test "a typed form with a field per named object":
    let f = newSample()
    check f of Form
    check f.name == "Sample"
    check f.userEdit.placeholder == "you@example.com"
    check f.userEdit.anchors == {akLeft, akTop, akRight}
    check f.okButton.font.size == 18
    check f.okButton.font.style == {fsBold}
    check f.okButton.color == hex"#336699"
    check f.okButton.font.color == hex"#aa0000"
    check f.userEdit.font.color.a == 0              # not written, not set
    check f.userLabel.focusControl == Control(f.userEdit)
    check f.roleCombo.itemIndex == 1
    check f.table.columns.len == 2
    check f.status.panels.len == 1
    check f.fileMenu.count == 1
    check f.fileMenu[0].shortcut == shortcut("Ctrl+Q")
    check f.width == 420 and f.height == 300
    check f.okButton.name == "okButton"
    check f.userEdit.parent == Container(f)

  test "handlers named in the file are bound (event types are respected)":
    let f = newSample()
    clicks = 0
    exits = 0
    f.okButton.onClick(f.okButton)
    f.fileMenu[0].onClick(f.fileMenu[0])
    check clicks == 1
    check exits == 1

  test "the same tree as the run-time loader":
    let x = readFile(here / "nfm" / "sample.nif")
    check formToNfm(newSample()) == x
    check formToNfm(newSample()) == formToNfm(loadNfm(x))

suite "non-visual components":
  const nv = readFile(here / "nfm" / "nonvisual.nif")

  test "the run-time loader creates them, owned by their parent in the file":
    let f = loadNfm(nv)
    let box = Panel(f.findComponent("box"))
    let tick = Timer(box.findComponent("tick"))
    check tick != nil and tick.interval == 250
    check tick.owner == Component(box)
    check tick.designLeft == 12 and tick.designTop == 4
    let pop = PopupMenu(f.findComponent("pop"))
    check pop != nil and pop.owner == Component(f)
    check pop.designLeft == 40 and pop.designTop == 150
    check pop.items.count == 1 and pop.items[0].caption == "Cut"
    let imgs = ImageList(f.findComponent("imgs"))
    check imgs.width == 24
    check pop.images == imgs
    let acts = ActionList(f.findComponent("acts"))
    check acts.components.len == 1
    # controls are not duplicated as components of the form
    check f.controlCount == 1

  test "the file is written again as it was":
    check formToNfm(loadNfm(nv)) == nv

  test "saving never renumbers image list entries without a source":
    let f = newForm()
    let icons = newImageList(16, 16, f)
    icons.name = "icons"
    let generated = newImage(16, 16)
    icons.add generated
    let disk = newImage(16, 16)
    disk.source = "images/red.png"
    icons.add disk
    expect PropError: discard formToNfm(f, "F")
    generated.source = "images/blue.png"
    let saved = formToNfm(f, "F")
    check saved.find("blue.png") >= 0 and saved.find("blue.png") < saved.find("red.png")

  test "components built in code are written, once, with their design position":
    let f = newForm(nil, 300, 200)
    f.name = "F"
    let t = newTimer(f, 500)
    t.name = "Timer1"
    t.designLeft = 16
    t.designTop = 24
    let il = newImageList(16, 16, f)
    il.name = "Images"
    let pm = newPopupMenu(f)
    pm.name = "Pop"
    pm.images = il
    # menu items owned by the form (as `newMenuItem(owner = form)` does) are
    # written inside their menu only
    let mi = newMenuItem("Open", owner = f)
    mi.name = "OpenItem"
    pm.add mi
    let al = newActionList(f)
    al.name = "Acts"
    let a = newAction(al, "Run")
    a.name = "RunAct"
    check formToNfm(f) == """(.nif27)
(form :F Form
  (width 300)
  (height 200)
  (object :Timer1 Timer
    (designLeft 16)
    (designTop 24)
    (interval 500))
  (object :Images ImageList)
  (object :Pop PopupMenu
    (images Images)
    (object :OpenItem MenuItem
      (caption "Open")))
  (object :Acts ActionList
    (object :RunAct Action
      (caption "Run"))))
"""
    # and loads back
    let g = loadNfm(formToNfm(f))
    check formToNfm(g) == formToNfm(f)

  test "a design position of (0, 0) is not written; the loader rejects a non-number":
    let f = newForm(nil, 100, 100)
    f.name = "F"
    newTimer(f).designLeft = 0
    check "designLeft" notin formToNfm(f)
    expect NfmError:
      discard loadNfm("(form :F Form\n  (object :t Timer\n    (designLeft \"x\")))")

  test "loadForm creates them too (owner = the form or the panel)":
    let f = newNonVis()
    check f.tick.owner == Component(f.box)
    check f.tick.interval == 250 and f.tick.designLeft == 12
    check f.pop.owner == Component(f) and f.pop.designTop == 150
    check f.pop.images == f.imgs
    check f.acts.components.len == 1
    check formToNfm(f) == nv

  test "loadForm: an enum value named like a component stays the enum value (N26)":
    let f = newEnumName()
    check f.alClient.align == alClient
    check f.alClient.parent == Container(f)

  test "non-strict load skips a value of the wrong type; a BOM is skipped; a non-Form root is detached (N27)":
    let opt = newNfmOptions(strict = false)
    let f = loadNfm("(form :A Form\n  (object :b Button\n    (width \"wide\")\n    (caption \"ok\")))",
                    nil, opt, "t.nif")
    check Button(f.findComponent("b")).caption == "ok"
    check opt.warnings.len == 1 and "`width` expects a number" in opt.warnings[0]
    let g = loadNfm("\xEF\xBB\xBF(form :A Form)")
    check g.name == "A"
    let owner = newForm(nil, 10, 10)
    let before = owner.components.len
    expect NfmError:
      discard loadNfm("(form :P Panel)", owner)
    check owner.components.len == before

  test "a control's own helper timers are not written":
    let f = newForm(nil, 200, 100)
    f.name = "F"
    let s = newSpinEdit(f, 0, 0, 100, 24)
    s.name = "spin"
    check "Timer" notin formToNfm(f)

suite "converters":
  test "an empty picture clears the image without loading an empty path":
    let src = """(form :Demo Form
      (object :cleared ImageControl (picture ""))
      (object :normal ImageControl (picture "test.png")))"""
    let code = nfmToFormMacro(src)
    check "picture = nil" in code
    check "loadImage(\"\")" notin code
    check "picture = loadImage(\"test.png\")" in code

  test "nfmToFormMacro":
    let src = """(form :Login Form
  (caption "Sign in")
  (width 420)
  (object :user Edit
    (anchors (set akLeft akRight))
    (color (rgb 0x336699))
    (font (size 16) (style (set fsBold))))
  (object :ok Button
    (caption "It's")
    (onClick okClick))
  (object :lbl Label
    (focusControl user)))
"""
    let m = nfmToFormMacro(src)
    check m == "form Login:\n  name = \"Login\"\n  caption = \"Sign in\"\n  width = 420\n" &
               "  Edit user:\n    anchors = {akLeft, akRight}\n    color = hex(\"#336699\")\n" &
               "    font.size = 16\n    font.style = {fsBold}\n" &
               "  Button ok:\n    caption = \"It's\"\n    onClick: okClick(self, sender)\n" &
               "  Label lbl:\n    focusControl = self.user\n" &
               "  proc okClick(self: Login, sender: Control) = discard\n"

  test "the generated source compiles and builds the same form":
    let src = """(.nif27)
(form :Conv Form
  (width 300)
  (caption "Hi")
  (object :user Edit
    (left 8)
    (anchors (set akLeft akRight))
    (font (size 16)))
  (object :ok Button
    (caption "OK")
    (onClick okClick)))
"""
    let prog = "import std/strutils\nimport nimvcl\nimport nimvcl/dsl/nfm\n\n" & nfmToFormMacro(src) &
               "\nconst src = " & escape(src) & "\n" &
               "let f = newConv()\n" &
               "doAssert f.user.font.size == 16\n" &
               "doAssert f.ok.onClick != nil\n" &
               "doAssert formToNfm(f).replace(\"\\n    (onClick okClick)\", \"\") == src.replace(\"\\n    (onClick okClick)\", \"\")\n"
    let dir = root / "build" / ("nfmconv_" & $getCurrentProcessId())
    createDir dir
    writeFile(dir / "conv.nim", prog)
    let (output, code) = execCmdEx("nim c --hints:off --warnings:off --path:" & quoteShell(root / "src") &
      " --nimcache:" & quoteShell(dir / "cache") & " -o:" & quoteShell(dir / "conv") &
      " -r " & quoteShell(dir / "conv.nim"))
    if code != 0: echo output
    check code == 0
    removeDir dir

suite "property order and robustness":
  test "properties that depend on others are written, and so applied, after them":
    Application.init()
    let f = newForm(nil, 300, 200)
    let tc = newTabControl(f)
    tc.name = "tc"
    setProp(Obj(tc), "tabs", pvStrings(@["a", "b", "c"]))
    tc.tabIndex = 2
    let ci = classByName("TabControl")
    var names: seq[string]
    for p in ci.propsOf: names.add p.name
    check names.find("tabs") in 0 ..< names.find("tabIndex")
    let text = formToNfm(f)
    check text.find("(tabs ") in 0 ..< text.find("(tabIndex ")
    let g = loadNfm(text)
    check TabControl(g.findComponent("tc")).tabIndex == 2
    check TabControl(g.findComponent("tc")).tabCount == 3
    check formToNfm(g) == text
    # the same for the other index/range properties
    let lb = newListBox(f)
    lb.name = "lb"
    lb.items = ["x", "y", "z"]
    lb.itemIndex = 1
    let tr = newTrackBar(f)
    tr.name = "tr"
    tr.min = -20
    tr.max = -10
    tr.position = -15
    let h = loadNfm(formToNfm(f))
    check ListBox(h.findComponent("lb")).itemIndex == 1
    check TrackBar(h.findComponent("tr")).position == -15

  test "a file with the properties in the old order loads the same at run time":
    Application.init()
    let g = loadNfm("""(form :F Form
  (width 300)
  (height 200)
  (object :tc TabControl
    (tabIndex 2)
    (tabs (list "a" "b" "c")))
  (object :lb ListBox
    (itemIndex 1)
    (items (list "x" "y" "z")))
  (object :tr TrackBar
    (position -15)
    (max -10)
    (min -20)))
""")
    check TabControl(g.findComponent("tc")).tabIndex == 2
    check ListBox(g.findComponent("lb")).itemIndex == 1
    check TrackBar(g.findComponent("tr")).position == -15

  test "a dependency on a missing property is ignored":
    check classByName("PageControl").propsOf.len > 0
    var seen = false
    for p in classByName("PageControl").propsOf:
      if p.name == "tabIndex": seen = true
    check seen

  test "numbers that are not finite have no text form":
    Application.init()
    let f = newForm(nil, 300, 200)
    f.width = Inf
    expect PropError:
      discard formToNfm(f)

  test "a whole number beyond int raises NfmError":
    expect NfmError:
      discard loadNfm("(form :F Form\n  (object :e Edit\n    (maxLength 99999999999999999999)))")
    expect NfmError:
      discard loadNfm("(form :F Form\n  (object :t Timer\n    (designLeft 99999999999999999999)))")

  test "an explicit font.color wins over the legacy textColor":
    Application.init()
    let f = loadNfm("(form :F Form\n  (object :l Label\n    (textColor (rgb 0xff0000))\n" &
                    "    (font (color (rgb 0x00ff00)))))")
    check Label(f.findComponent("l")).font.color == hex"#00ff00"

  test "a failed load leaves nothing in the owner":
    Application.init()
    let owner = newComponent()
    expect NfmError:
      discard loadNfm("(form :F Form\n  (object :a Button)\n  (object :a Button))",
                      owner)
    check owner.components.len == 0
    let ok = loadNfm("(form :F Form)", owner)
    check owner.components.len == 1 and owner.components[0] == Component(ok)

suite "item data properties":
  test "cells, colWidths and per-item lists load, round-trip and report bad values":
    Application.init()
    let src = """(form :F Form
  (object :g StringGrid
    (colCount 3)
    (rowCount 3)
    (colWidths "10, 20, 30")
    (cells (list "a\09b" "" "c")))
  (object :lv ListView
    (items (list "x" "y"))
    (itemImages (list "" "2"))
    (checkedItems (list "1"))))
"""
    let f = loadNfm(src)
    let g = StringGrid(f.findComponent("g"))
    check g.cells[1, 0] == "b" and g.cells[0, 2] == "c" and g.colWidths[2] == 30
    let lv = ListView(f.findComponent("lv"))
    check lv.items[1].imageIndex == 2 and lv.itemChecked(1) and not lv.itemChecked(0)
    let text = formToNfm(f)
    check formToNfm(loadNfm(text)) == text
    # a width list is text, a cell list is a list
    expect NfmError: discard loadNfm("(form :F Form\n  (object :g StringGrid\n    (cells \"a\")))")
    expect NfmError: discard loadNfm("(form :F Form\n  (object :g StringGrid\n    (colWidths (list \"1\"))))")

suite "references to objects outside the saved tree (N2)":
  test "a reference to a component that was deleted is not written":
    let f = loadNfm("(form :F Form\n  (object :lbl Label\n    (focusControl ed))\n" &
                    "  (object :ed Edit))")
    let lbl = Label(f.findComponent("lbl"))
    check lbl.focusControl != nil
    let ed = Edit(f.findComponent("ed"))
    f.removeControl ed
    check lbl.focusControl != nil               # still pointing at the removed edit
    let text = formToNfm(f)
    check "focusControl" notin text
    discard loadNfm(text)                        # loads
    check "focusControl" in formToNfm(loadNfm("(form :F Form\n  (object :lbl Label\n" &
                                              "    (focusControl ed))\n  (object :ed Edit))"))

suite "tools/nfm2nif":
  test "converts a folder, keeps an existing .nif unless --force, deletes only without errors":
    let dir = root / "build" / ("nfm2nif_" & $getCurrentProcessId())
    removeDir dir
    createDir dir
    defer: removeDir dir
    let tool = dir / "nfm2nif"
    let (cout, ccode) = execCmdEx("nim c --hints:off --warnings:off --path:" & quoteShell(root / "src") &
      " --nimcache:" & quoteShell(dir / "cache") & " -o:" & quoteShell(tool) &
      " " & quoteShell(root / "tools" / "nfm2nif.nim"))
    if ccode != 0: echo cout
    require ccode == 0
    let forms = dir / "forms"
    createDir forms
    copyFile here / "nfm_legacy" / "inherit" / "base.nfm", forms / "base.nfm"
    copyFile here / "nfm_legacy" / "inherit" / "derived.nfm", forms / "derived.nfm"
    # a first run converts both, with the ancestor note
    var (o, code) = execCmdEx(quoteShell(tool) & " " & quoteShell(forms))
    check code == 0
    check "(ancestor base.nfm -> base.nif)" in o
    check "2 file(s) converted" in o
    check readFile(forms / "derived.nif") == readFile(here / "nfm" / "inherit" / "derived.nif")
    # a second run refuses to overwrite, and --delete then deletes nothing
    writeFile(forms / "base.nif", "mine")
    (o, code) = execCmdEx(quoteShell(tool) & " " & quoteShell(forms) & " --delete 2>&1")
    check code == 1
    check "exists (use --force" in o
    check "nothing deleted" in o
    check fileExists(forms / "base.nfm") and fileExists(forms / "derived.nfm")
    check readFile(forms / "base.nif") == "mine"
    when defined(linux):
      let other = forms / "base.NFM"
      copyFile forms / "base.nfm", other
      let cmd = quoteShell(tool) & " " & quoteShell(forms) & " --force --delete 2>&1"
      (o, code) = execCmdEx(cmd)
      check code == 1 and "conflicting output" in o and "nothing deleted" in o
      check fileExists(forms / "base.nfm") and fileExists(other)
      check readFile(forms / "base.nif") == "mine"
      removeFile other
      # The child's file size limit makes buffered writes fail on flush.
      (o, code) = execCmdEx("trap '' XFSZ; ulimit -f 0; " & cmd)
      check code == 1 and "nothing deleted" in o
      check fileExists(forms / "base.nfm") and fileExists(forms / "derived.nfm")
      check readFile(forms / "base.nif") == "mine"
    # --force overwrites; --delete removes the .nfm files
    (o, code) = execCmdEx(quoteShell(tool) & " " & quoteShell(forms) & " --force --delete")
    check code == 0
    check readFile(forms / "base.nif") == readFile(here / "nfm" / "inherit" / "base.nif")
    check not fileExists(forms / "base.nfm") and not fileExists(forms / "derived.nfm")
    # a broken file is an error, and nothing is deleted
    writeFile(forms / "bad.nfm", "object A: Form\n")
    copyFile here / "nfm_legacy" / "sample.nfm", forms / "sample.nfm"
    (o, code) = execCmdEx(quoteShell(tool) & " " & quoteShell(forms) & " --force --delete 2>&1")
    check code == 1
    check "nothing deleted" in o
    check fileExists(forms / "bad.nfm") and fileExists(forms / "sample.nfm")

suite "NIF numeric edge cases":
  test "base-prefixed NIF integers load for int, float and design coords":
    let src = """(.nif27)
(form :F Form
  (width 0x100)
  (height 0o200)
  (tag -0x10)
  (object :t Timer
    (designLeft 0x20)
    (designTop 0b1010)))"""
    let f = loadNfm(src)
    check f.width == 256'f32
    check f.height == 128'f32
    check f.tag == -16
    let t = f.findComponent("t")
    check t != nil
    check t.designLeft == 32
    check t.designTop == 10

  test "non-finite and float32-overflowing floats raise NfmError (or warn when non-strict)":
    for badVal in ["1E400", "1E40", "(float \"1e400\")"]:
      let src = "(.nif27)\n(form :F Form (width " & badVal & "))"
      expect(NfmError):
        discard loadNfm(src)
      let opt = NfmOptions(strict: false)
      let f = loadNfm(src, options = opt)
      check opt.warnings.len == 1
      check f.width > 0 and f.width < 1e30'f32

suite "aliased loadForm root references (V20)":
  test "root anchor compiles as self when Nim type name differs from NIF root":
    let f = newAliasAnchorForm()
    defer: f.free()
    check f.name == "OriginalAnchorForm"
    check f.NameEdit.anchorRightControl == Control(f)
    f.layout()
    check f.NameEdit.left == 284'f32    # 400 - 100 - 16
    let macroSrc = nfmToFormMacro(readFile(here / "nfm" / "alias_anchor.nif"))
    check "anchorRightControl = self\n" in macroSrc
    check "self.OriginalAnchorForm" notin macroSrc

suite "failed builds and wrong root types release services (V21)":
  test "ownerless failed builds and wrong roots leave timer and action registrations unchanged":
    Application.init()
    let timersBefore = timer.registry.len
    let listsBefore = actions.gLists.len

    # 1. Later property failure after enabled timer and action list with owner = nil
    let nextTimerId = timer.nextId
    var fired = false
    let failPropSrc = """(.nif27)
(form :BadPropForm Form
  (object :T Timer
    (interval 50)
    (enabled (true)))
  (object :Acts ActionList
    (object :Act1 Action
      (caption "Run")))
  (object :B Button
    (bogusProp 1)))
"""
    expect NfmError:
      discard loadNfm(failPropSrc)
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore
    for id in nextTimerId ..< timer.nextId:
      check not dispatchTimer(id)
    check not fired

    # 2. Mid-buildTree failure (duplicate name) after ActionList with owner = nil
    let dupSrc = """(.nif27)
(form :DupForm Form
  (object :Acts ActionList
    (object :Act1 Action))
  (object :B Button)
  (object :B Button))
"""
    expect NfmError:
      discard loadNfm(dupSrc)
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    # 3. Failed loadDataModule (invalid property and disallowed visual Control)
    let badDmProp = """(.nif27)
(form :BadDm DataModule
  (object :T Timer (enabled (true)))
  (object :Acts ActionList (object :Act1 Action))
  (bogusProp 1))
"""
    expect NfmError:
      discard loadDataModule(badDmProp)
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    let badDmControl = """(.nif27)
(form :BadDm2 DataModule
  (object :Acts ActionList (object :Act1 Action))
  (object :Btn Button))
"""
    expect NfmError:
      discard loadDataModule(badDmControl)
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    # 4. Wrong root type: DataModule passed to loadNfm (must release services and skip onDestroy)
    var dmDestroyed = false
    let dmResolver = proc(handler, eventType: string): RootRef =
      if handler == "onDmDestroy" and eventType == "DataModuleEvent":
        HandlerBox[DataModuleEvent](fn: proc(s: DataModule) = dmDestroyed = true)
      else: nil
    let dmSrc = """(.nif27)
(form :SharedDm DataModule
  (onDestroy onDmDestroy)
  (object :T Timer (enabled (true)))
  (object :Acts ActionList (object :Act1 Action)))
"""
    expect NfmError:
      discard loadNfm(dmSrc, options = newNfmOptions(true, dmResolver))
    check not dmDestroyed
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    # 5. Wrong root type: Form passed to loadDataModule, DataModule to loadNfmRoot,
    #    Timer and ActionList to loadNfmDesignRoot
    let formSrc = """(.nif27)
(form :LiveForm Form
  (object :T Timer (enabled (true)))
  (object :Acts ActionList (object :Act1 Action)))
"""
    expect NfmError:
      discard loadDataModule(formSrc)
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    expect NfmError:
      discard loadNfmRoot(dmSrc)
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    expect NfmError:
      discard loadNfmDesignRoot("(.nif27)\n(form :T Timer (enabled (true)))\n")
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    expect NfmError:
      discard loadNfmDesignRoot("(.nif27)\n(form :Acts ActionList (object :Act1 Action))\n")
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    # 6. Supplied owner also cleans up services on wrong root type
    let owner = newComponent()
    expect NfmError:
      discard loadNfm(dmSrc, owner = owner)
    check owner.components.len == 0
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore

    # 7. Linked frame with Timer + ActionList cleans up live + snapshot services on host failure
    let dir = createTempDir("nimvcl_v21_frame_", "")
    defer: removeDir dir
    writeFile(dir / "svc_card.nif", """(.nif27)
(form :SvcCard Frame
  (object :T Timer (enabled (true)))
  (object :Acts ActionList (object :Act1 Action)))
""")
    let badHost = """(.nif27)
(form :BadHost Form
  (object :C1 Frame (frameSource "svc_card.nif"))
  (object :B Button (bogusProp 1)))
"""
    expect NfmError:
      discard loadNfm(badHost, fileName = dir / "host.nif")
    check timer.registry.len == timersBefore
    check actions.gLists.len == listsBefore
