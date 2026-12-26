## Every registered class, with varied property values, must come back from a
## form file as it was saved, and saving it again must give the same text.

import std/[unittest, random, strutils]
import nimvcl
import nimvcl/dsl/[props, props_std, nfm]

const
  Rounds = 40
  Unsaved = {pkEvent, pkObject, pkImage, pkImages, pkCollection}
  Texts = ["abc", "", "a b", "tab\tx", "new\nline", "quote\"q'", "é漢😀", "-1", "true",
           " lead", "a|b", "back\\slash", "{x}", "(p)", "trail "]
  Floats = [0.0, 1, 2.5, 10, 24, 33.3, 64, 100, 250, 1000, 0.1, -5, -0.5]
  Ints = [0, 1, 2, 3, 5, 10, 29, 31, 50, 150, -1, -7]

var rnd = initRand(7)

proc randomValue(p: PropInfo): PropValue =
  case p.kind
  of pkBool: pvBool(rnd.rand(1) == 1)
  of pkInt: pvInt(rnd.sample(Ints))
  of pkFloat: pvFloat(rnd.sample(Floats))
  of pkString: pvString(rnd.sample(Texts))
  of pkEnum: pvEnum(rnd.rand(max(p.enumNames.high, 0)))
  of pkStrings:
    var l: seq[string]
    for _ in 0 .. rnd.rand(4):
      l.add(if p.name == "presetColors": "#ff00" & align($rnd.rand(99), 2, '0')
            elif p.name != "lines" and ("Lines" in p.name or "Images" in p.name) or
                 p.name == "checkedItems": $rnd.rand(5)
            else: rnd.sample(Texts))
    pvStrings(l)
  of pkColor: pvColor(rgba(rnd.rand(255), rnd.rand(255), rnd.rand(255), rnd.sample([0, 128, 255])))
  of pkFont: pvFont(font("mono", size = float32(rnd.rand(8 .. 30))))
  of pkSpacing: pvSpacing(spacing(float32(rnd.rand(9))))
  of pkConstraints:
    pvConstraints(SizeConstraints(minWidth: 10, maxWidth: float32(rnd.rand(50 .. 400))))
  of pkSet: pvSet(int64(rnd.rand(1 shl p.enumNames.len - 1)))
  else: p.get(nil)

proc same(a, b: PropValue): bool =
  a == b or (a.kind == pkFloat and b.kind == pkFloat and abs(a.f - b.f) < 1e-3)

proc problemOf(ci: ClassInfo): string =
  ## Sets some properties of a new object, saves and loads it. "" when all is
  ## the same afterwards.
  let f = newForm(nil, 500, 400)
  f.name = "F1"
  let o = try: ci.createObject(f, f)
          except PropError: return      # needs another parent (a menu item)
  if not (o of Component): return
  if Component(o).owner == nil: f.insertComponent(Component(o))
  Component(o).name = "c1"
  var log = ""
  for p in ci.propsOf:
    if not p.stored or p.name in ["name", "left", "top", "align"] or p.kind in Unsaved or
       rnd.rand(3) != 0: continue
    let v = randomValue(p)
    try:
      p.set(o, v)
      log.add p.name & " "
    except ValueError: discard         # a value the control refuses
  let text = formToNfm(f)
  let g = loadNfm(text)
  let back = Obj(g.findComponent("c1"))
  if back == nil: return "is not in the loaded form"
  for p in ci.propsOf:
    if p.kind notin Unsaved and not same(p.get(o), p.get(back)):
      return "loses `" & p.name & "` after setting " & log
  if formToNfm(g) != text: return "is not saved the same twice: " & log

suite "form file round trip":
  test "every class keeps its properties":
    for ci in allClasses():
      rnd = initRand(7)       # a new property of one class must not reshuffle the others
      # these cannot stand directly in a form
      if ci.abstract or ci.name in ["Form", "DataModule", "StatusPanel", "ListColumn", "TreeColumn",
                                    "DockPanel"]: continue
      for _ in 0 ..< Rounds:
        let problem = problemOf(ci)
        if problem.len > 0:
          checkpoint ci.name & " " & problem
          fail()
          break

  test "values that the restored ones used to replace":
    let f = newForm(nil, 500, 400)
    f.name = "F1"
    let bar = newFindBar(f)
    bar.name = "bar"
    bar.constraints = SizeConstraints(minWidth: 10, maxWidth: 200)
    bar.left = 60
    bar.replaceMode = true
    let combo = newComboBox(f)
    combo.name = "combo"
    combo.items = @["a", ""]
    combo.itemIndex = -1
    let panel = newCollapsiblePanel(f)
    panel.name = "panel"
    panel.headerHeight = 40
    panel.expanded = false
    let g = loadNfm(formToNfm(f))
    check FindBar(g.findComponent("bar")).left == bar.left
    check ComboBox(g.findComponent("combo")).itemIndex == -1
    check CollapsiblePanel(g.findComponent("panel")).expandedHeight == 140
