## Stand-in classes (`registerStandIn`): a form with classes only the user's
## program has loads in a designer and saves without losing anything.

import std/[unittest, os, strutils]
import nimvcl
import nimvcl/dsl/[nfm, props_std]

proc panelClass(): ClassInfo = classByName("Panel")

proc register() =
  discard registerStandIn("Badge", panelClass())
  discard registerStandIn("Spinner", classByName("Button"))

const formText = """(.nif27)
(form :MainForm Form
  (width 400)
  (height 300)
  (object :badge1 Badge
    (left 10)
    (top 20)
    (width 120)
    (height 90)
    (color (rgb 0x336699))
    (visible (true))
    (gaugeStyle gsRound)
    (limits (list "1" "2" "3"))
    (onSpin badge1Spin)
    (object :inner Button
      (left 5)
      (top 5)
      (caption "In")))
  (object :spin1 Spinner
    (left 150)
    (top 20)
    (width 80)
    (height 24)
    (onClick spinClick)
    (speed 7)
    (target badge1))
  (object :label1 Label
    (left 10)
    (top 150)
    (focusControl spin1)))
"""

proc load(text: string, strict = true): Form =
  let o = newNfmOptions(strict = strict)
  o.designMode = true
  loadNfm(text, nil, o)

proc roundTrip(text: string): string =
  let f = load(text)
  result = formToNfm(f)
  f.free()

suite "stand-ins":
  setup:
    Application.init()
    register()

  test "classOf answers the stand-in only for its own objects":
    let real = newPanel(nil, "", 0, 0, 10, 10)
    check classOf(real).name == "Panel"
    let badge = classByName("Badge")
    check badge.isStandIn and badge.isA(panelClass())
    check not badge.matches(real)
    let b = badge.createObject(nil, nil)
    check classOf(b) == badge and badge.matches(b)
    check Panel(b) != nil
    check classOf(real) == panelClass()
    check badge.findProp("color") != nil
    check registerStandIn("Badge", panelClass()) == badge
    check registerStandIn("Badge", classByName("Button")) != badge
    check classOf(b) == badge       # the object keeps its own

  test "what cannot be a stand-in raises":
    expect PropError: discard registerStandIn("Panel", panelClass())
    expect PropError: discard registerStandIn("Image", panelClass())     # an alias
    expect PropError: discard registerStandIn("Col", classByName("ListColumn"))
    expect PropError: discard registerStandIn("Nothing", nil)

  test "a form round-trips: base defaults, unknown entries, children, references":
    # the writer's own form of the text is the reference, and it has it all
    let saved = roundTrip(formText)
    for part in ["(visible (true))", "(gaugeStyle gsRound)", "(limits (list",
                 "(onSpin badge1Spin)", "(onClick spinClick)", "(speed 7)",
                 "(target badge1)", "(focusControl spin1)", ":inner Button"]:
      checkpoint part
      check part in saved
    check saved == formText
    check roundTrip(saved) == saved

  test "unknown properties are listed":
    let f = load(formText)
    let b = f.findComponent("badge1")
    check unknownProps(Obj(b)) == @[("gaugeStyle", "gsRound"), ("limits", "1, 2, 3"),
                                     ("onSpin", "badge1Spin")]
    f.free()

  test "a value the base cannot take is kept until the property is changed":
    let text = formText.replace("(color (rgb 0x336699))", "(color clGauge)")
    check roundTrip(text) == text
    let f = load(text)
    let b = f.findComponent("badge1")
    setProp(Obj(b), "color", pvColor(hex"#010203"))
    let saved = formToNfm(f)
    check "clGauge" notin saved
    check "(color (rgb 0x010203))" in saved
    f.free()

  test "a value the base limits is saved as it was read":
    discard registerStandIn("Gauge", classByName("ProgressBar"))
    let text = """(.nif27)
(form :F Form
  (width 400)
  (height 300)
  (object :g Gauge
    (left 10)
    (top 10)
    (width 120)
    (height 20)
    (position 500)))
"""
    check roundTrip(text) == text
    let f = load(text)
    let g = ProgressBar(f.findComponent("g"))
    check g.position == 100
    g.position = 40
    check "(position 40)" in formToNfm(f)
    f.free()

  test "a property once written stays written at the base default":
    let f = load(formText)
    let b = Panel(f.findComponent("badge1"))
    let spin = f.findComponent("spin1")
    check "(tag 0)" notin formToNfm(f)
    b.tag = 4
    check "(tag 4)" in formToNfm(f)
    b.tag = 0
    check "(tag 0)" in formToNfm(f)
    forgetStored(Obj(b), "tag")
    check "(tag 0)" notin formToNfm(f)
    check spin != nil
    f.free()

  test "removing the stand-ins leaves an open form whole":
    let f = load(formText)
    removeStandIns()
    check classByName("Badge") == nil
    check formToNfm(f) == formText
    f.free()
    expect NfmError: discard load(formText)

  test "children of a stand-in that is no container fail as for its base":
    let bad = """(.nif27)
(form :F Form
  (object :s Spinner
    (object :b Button)))
"""
    expect NfmError: discard load(bad)

  test "inherited form":
    let dir = getTempDir() / "nimvcl_standin"
    createDir(dir)
    writeFile(dir / "base.nif", formText)
    let child = """(.nif27)
(form :ChildForm ChildForm
  (ancestor "base.nif")
  (inherited :badge1 Badge
    (gaugeStyle gsFlat)
    (onSpin badge1Spin)
    (extra 3)))
"""
    writeFile(dir / "child.nif", child)
    let o = newNfmOptions()
    o.designMode = true
    let f = loadNfm(readFile(dir / "child.nif"), nil, o, dir / "child.nif")
    check formToNfm(f) == child
    removeStandIns()
    check formToNfm(f) == child
    f.free()
    removeDir(dir)

  test "copy, delete, undo and redo keep everything":
    let f = load(formText)
    f.show()
    let d = newFormDesigner(f)
    let badge = Control(f.findComponent("badge1"))
    check d.uniqueName(classOf(badge).name) == "Badge2"   # badge1 is taken
    let copied = objectToNfm(badge)
    check "(gaugeStyle gsRound)" in copied
    let opt = newNfmOptions()
    opt.designMode = true
    let pasted = buildNfm(parseNifForm(copied), nil, opt)
    check objectToNfm(pasted) == copied
    Control(pasted).free()
    for withSnapshot in [false, true]:
      if withSnapshot:
        d.snapshot = proc(c: Control): string = objectToNfm(c)
        d.restore = proc(s: string, parent: Container, index: int): Control =
          let o = newNfmOptions()
          o.designMode = true
          result = Control(buildNfm(parseNifForm(s), nil, o))
          parent.insertControl(result, index)
          parent.owner.insertComponent(result)
        d.restore = proc(s: string, parent: Container, index: int): Control =
          let o = newNfmOptions()
          o.designMode = true
          result = Control(buildNfm(parseNifForm(s), nil, o))
          parent.insertControl(result, index)
      d.select(Control(f.children[0]))
      check d.deleteSelection()
      check "Badge" notin formToNfm(f)
      check d.undo()
      let back = formToNfm(f)
      for part in ["(visible (true))", "(gaugeStyle gsRound)", "(onSpin badge1Spin)"]:
        check part in back
      check d.redo()
      check d.undo()
    d.detach()
    f.freeWindow()

  test "a property set in the designer is stored, and undo takes that back":
    let f = load(formText)
    f.show()
    let d = newFormDesigner(f)
    let spin = Obj(f.findComponent("spin1"))
    let before = formToNfm(f)
    d.setProp(spin, "tag", pvInt(2))
    d.setProp(spin, "tag", pvInt(0))
    check "(tag 0)" in formToNfm(f)
    check d.undo()
    check d.undo()
    check formToNfm(f) == before
    check d.redo()
    check "(tag 2)" in formToNfm(f)
    d.detach()
    f.freeWindow()
