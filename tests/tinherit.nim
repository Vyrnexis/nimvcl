## Visual form inheritance: `inherited` blocks in form files, `loadForm` of a
## descendant form, run-time `loadNfm` of one, and `formToNfm` writing only the
## differences from the ancestor.

import std/[unittest, strutils, tables, os, tempfiles, times]
import nimvcl
import nimvcl/dsl/nfm {.all.}
import nimvcl/controls/inspector

const dir = currentSourcePath().parentDir / "nfm" / "inherit"

# ------------------------------------------------------------ loadForm

loadForm Base, "nfm/inherit/base.nif"
loadForm Derived, "nfm/inherit/derived.nif"
loadForm Grand, "nfm/inherit/grand.nif"
loadForm Over, "nfm/inherit/over.nif"

var log: seq[string]
proc okClick(self: Base, sender: Control) = log.add "base.ok"
proc okClick(self: Derived, sender: Control) = log.add "derived.ok"
proc extraClick(self: Derived, sender: Control) = log.add "extra"
# the descendant's own okClick; over.nif does not mention it
proc okClick(self: Over, sender: Control) =
  log.add "over.ok"
  okClick(Base(self), sender)             # the ancestor's version

proc named(c: Component, name: string): Component =
  ## A component of the form tree by name (anywhere below `c`).
  if c.name == name: return c
  for x in c.components:
    let r = named(x, name)
    if r != nil: return r
  if c of Container:
    for k in Container(c).children:
      let r = named(k, name)
      if r != nil: return r

# ---------------------------------------------------------------- syntax

const sample = """(.nif27)
(form :F2 F2
  (ancestor "f1.nif")
  (caption "x")
  (inherited :b Button
    (left 3))
  (object :c Label))
"""

suite "inherited syntax":
  test "parse and write round trip":
    let n = parseNifForm(sample, "f2.nif")
    check n.inherited
    check n.ancestor == "f1.nif"
    check n.props.len == 1
    check n.children[0].inherited
    check not n.children[1].inherited
    check writeNifForm(n) == sample

  test "errors":
    expect NfmError: discard parseNifForm("(form :F Form (inherited :b Button))")   # no ancestor
    expect NfmError: discard parseNifForm("(form :F Form (object :p Panel (inherited :b Button)))")
    expect NfmError: discard parseNifForm("(form :F F (ancestor \"a.nif\") (inherited . Button))")
    expect NfmError: discard parseNifForm("(form :F F (ancestor 3))")

suite "loadForm with an inherited form":
  test "type and fields come from the ancestor":
    let f = newDerived()
    check f of Base
    check f.name == "Derived"
    check f.okButton.caption == "Fine"          # overridden
    check f.panel1.width == 300                 # overridden
    check f.panel1.height == 100                # from the ancestor
    check f.nameEdit.text == "base"
    check f.caption == "Derived form"
    check f.width == 400                        # ancestor's
    check f.extraButton.caption == "Extra"      # added
    check f.extraButton.parent == Container(f.panel1)
    check f.extraLabel.caption == "Added"

  test "handlers: overridden and new":
    let f = newDerived()
    log.setLen 0
    f.okButton.onClick(f.okButton)
    f.extraButton.onClick(f.extraButton)
    check log == @["derived.ok", "extra"]
    let b = newBase()
    b.okButton.onClick(b.okButton)
    check log[^1] == "base.ok"

  test "a descendant's proc of the same name replaces the ancestor's binding":
    let f = newOver()
    log.setLen 0
    f.okButton.onClick(f.okButton)
    check log == @["over.ok", "base.ok"]
    check f.okButton.handlerNames == @[("onClick", "okClick")]
    # the ancestor itself is not affected, nor a grandchild that defines nothing
    log.setLen 0
    newBase().okButton.onClick(newBase().okButton)
    check log == @["base.ok"]
    log.setLen 0
    let g = newGrand()
    g.okButton.onClick(g.okButton)
    check log == @["derived.ok"]

  test "three levels":
    let g = newGrand()
    check g of Derived
    check g of Base
    check g.nameEdit.text == "grand"
    check g.height == 350
    check g.extraLabel.caption == "Added"
    check g.okButton.caption == "Fine"

suite "run-time loadNfm of an inherited form":
  proc rtOk(s: Control) = log.add "rt.ok"
  proc rtExtra(s: Control) = log.add "rt.extra"
  let handlers = {"okClick": NotifyEvent(rtOk), "extraClick": NotifyEvent(rtExtra)}.toTable
  test "ancestor first, then the differences":
    let f = loadNfmFile(dir / "derived.nif", nil,
                        newNfmOptions(true, notifyHandlers(handlers)))
    check f.name == "Derived"
    check f.caption == "Derived form"
    check f.width == 400
    let ok = Button(f.named("okButton"))
    check ok.caption == "Fine"
    check ok.inherited
    check f.inherited                                  # the form comes from the ancestor
    check f.ancestorFile == "base.nif"
    let extra = Button(f.named("extraButton"))
    check extra != nil and not extra.inherited
    check Label(f.named("extraLabel")) != nil
    check not Label(f.named("extraLabel")).inherited
    log.setLen 0
    ok.onClick(ok)
    check log == @["rt.ok"]

  test "overrideHandlers: the descendant's version of a handler of the same name":
    let o = newNfmOptions(true, notifyHandlers(handlers))
    o.overrideHandlers = notifyHandlers({"okClick": NotifyEvent(rtExtra)}.toTable)
    let f = loadNfmFile(dir / "over.nif", nil, o)
    let ok = Button(f.named("okButton"))
    log.setLen 0
    ok.onClick(ok)
    check log == @["rt.extra"]
    check ok.handlerNames == @[("onClick", "okClick")]

  test "a descendant of a descendant":
    let f = loadNfmFile(dir / "grand.nif")
    check Edit(f.named("nameEdit")).text == "grand"
    check f.height == 350
    check f.ancestorFile == "derived.nif"

  test "errors name the file and position":
    expect NfmError:
      discard loadNfm("(form :F F (ancestor \"nothere.nif\"))", nil, nil, dir / "x.nif")
    expect NfmError:
      discard loadNfm("(form :F F\n  (ancestor \"base.nif\")\n  (inherited :ghost Button))",
                      nil, nil, dir / "x.nif")

suite "formToNfm of an inherited form":
  test "writes only the differences, byte-identical":
    for name in ["derived.nif", "grand.nif"]:
      let text = readFile(dir / name)
      let f = loadNfmFile(dir / name)
      check formToNfm(f) == text

  test "edits show up as inherited blocks":
    let f = loadNfmFile(dir / "derived.nif")
    Edit(f.named("nameEdit")).text = "changed"
    Button(f.named("okButton")).caption = "OK"      # back to the ancestor's value
    f.height = 123
    let out1 = formToNfm(f)
    check "  (inherited :nameEdit Edit\n    (text \"changed\"))" in out1
    check "(height 123)" in out1
    check "(caption \"OK\")" notin out1       # back to the ancestor's value: nothing to write
    check "(inherited :okButton Button\n      (onClick okClick))" in out1   # the re-bound handler stays
    # unchanged inherited objects are not written
    let f2 = loadNfmFile(dir / "base.nif")
    check formToNfm(f2).startsWith("(.nif27)\n(form :Base Form")
    let g = loadNfm(out1, nil, nil, dir / "derived.nif")
    check g.height == 123
    check Edit(g.named("nameEdit")).text == "changed"
    check Button(g.named("okButton")).caption == "OK"
    check formToNfm(g) == out1
    # a value the ancestor sets and the descendant clears is written explicitly
    Edit(f.named("nameEdit")).text = ""
    check "(text \"\")" in formToNfm(f)

  test "an unchanged descendant lists only its new objects":
    let f = loadNfm("(form :D D (ancestor \"base.nif\"))", nil, nil, dir / "d.nif")
    check formToNfm(f) == "(.nif27)\n(form :D D\n  (ancestor \"base.nif\"))\n"

suite "the parsed ancestor is cached (Q9)":
  test "a same-size change with unchanged mtime is seen by the next save":
    let tmp = createTempDir("nimvcl_q9_", "")
    defer: removeDir tmp
    let basePath = tmp / "base.nif"
    let base = "(.nif27)\n(form :Base Form\n  (width 300)\n  (height 200))\n"
    writeFile(basePath, base)
    setLastModificationTime(basePath, fromUnix(1_700_000_000))
    let before = getFileInfo(basePath)
    let desc = "(.nif27)\n(form :D D\n  (ancestor \"base.nif\"))\n"
    let f = loadNfm(desc, nil, nil, tmp / "d.nif")
    check f.width == 300
    check formToNfm(f) == desc                     # parsed once, cached
    check formToNfm(f) == desc
    writeFile(basePath, base.replace("300", "640"))
    setLastModificationTime(basePath, before.lastWriteTime)
    let after = getFileInfo(basePath)
    check after.lastWriteTime == before.lastWriteTime
    check after.size == before.size
    check "(width 300)" in formToNfm(f)            # the form is 300 now, the ancestor says 640
    check loadNfm(desc, nil, nil, tmp / "d.nif").width == 640

  test "inserting at capacity evicts the oldest cached ancestor":
    let tmp = createTempDir("nimvcl_cache_", "")
    defer: removeDir tmp
    for i in 0 ..< ancestorCacheLimit:
      let path = tmp / ($i & ".nif")
      writeFile(path, "(.nif27)\n(form :Base Form)\n")
      discard parseCached(path)
    let oldest = tmp / "0.nif"
    let newest = tmp / "new.nif"
    check ancestorCache.len == ancestorCacheLimit
    check ancestorCache.hasKey(oldest)
    writeFile(newest, "(.nif27)\n(form :Base Form)\n")
    discard parseCached(newest)
    check ancestorCache.len == ancestorCacheLimit
    check not ancestorCache.hasKey(oldest)
    check ancestorCache.hasKey(newest)

suite "designer and inspector with inherited components":
  test "inherited components cannot be deleted or renamed; new ones can":
    Application.init()
    let f = loadNfmFile(dir / "derived.nif")
    f.show()
    discard f.paintIfDirty()
    let d = newFormDesigner(f)
    let ok = Button(f.named("okButton"))
    let extra = Button(f.named("extraButton"))
    d.select(ok)
    check not d.deleteSelection()
    check f.named("okButton") != nil and ok.parent != nil
    d.select([Control(ok), Control(extra)])        # one inherited in the selection: all stay
    check not d.deleteSelection()
    # inherited ones can still be moved/resized and edited
    ok.setBounds(7, 8, 90, 30)
    check ok.left == 7
    d.select(extra)
    check d.deleteSelection()
    check f.named("extraButton") == nil or extra.parent == nil

    let ins = newObjectInspector(f, 10, 10, 340, 600)
    ins.inspect(ok)
    ins.setValue("name", pvString("renamed"))
    check ok.name == "okButton"
    check "ancestor" in ins.lastError
    ins.setValue("caption", pvString("Changed"))
    check ok.caption == "Changed"
    f.freeWindow()

suite "inherited objects keep their place":
  test "an inherited block under a new container is an error; the class must match":
    expect NfmError:
      discard loadNfm("(form :F F\n  (ancestor \"base.nif\")\n  (object :box Panel\n" &
                      "    (inherited :okButton Button)))", nil, nil, dir / "x.nif")
    expect NfmError:
      discard loadNfm("(form :F F\n  (ancestor \"base.nif\")\n  (inherited :panel1 Control))",
                      nil, nil, dir / "x.nif")
    check loadNfm("(form :F F\n  (ancestor \"base.nif\")\n  (inherited :panel1 Panel))",
                  nil, nil, dir / "x.nif") != nil

  test "the designer does not move an inherited control into another container":
    Application.init()
    let f = loadNfmFile(dir / "derived.nif")
    f.show()
    discard f.paintIfDirty()
    let d = newFormDesigner(f)
    d.grid = 0
    let ok = Button(f.named("okButton"))
    let panel = Panel(f.named("panel1"))
    let o = ok.formOrigin
    let x0 = o.x + ok.width / 2
    let y0 = o.y + ok.height / 2
    proc feed(kind: EventKind, x, y: float32, shift: ShiftState = {}) =
      Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                         button: mbLeft, clicks: 1, shift: shift))
    feed(ekMouseDown, x0, y0)
    feed(ekMouseMove, x0 + 30, y0 + 100, {ssLeft})
    feed(ekMouseMove, x0 + 60, y0 + 200, {ssLeft})
    feed(ekMouseUp, x0 + 60, y0 + 200)
    check ok.parent == Container(panel)
    f.freeWindow()

suite "designer rootAlias and inherited parent anchors (R16)":
  test "rootAlias maps designer body references to the logical root without conflicts":
    let tmp = createTempDir("nimvcl_r16_", "")
    defer: removeDir tmp
    let basePath = tmp / "f1.nif"
    let descPath = tmp / "f2.nif"
    let baseText = """(.nif27)
(form :Form1 Form
  (width 320)
  (height 200)
  (object :Button1 Button
    (left 16)
    (top 16)
    (anchorRightControl Form1)
    (anchorRightSide asrBottom)
    (anchorRightSpace 12)))
"""
    let descText = """(.nif27)
(form :Form2 Form2
  (ancestor "f1.nif"))
"""
    writeFile(basePath, baseText)
    writeFile(descPath, descText)

    # Non-designer inherited round-trip keeps unchanged parent anchor omitted
    let plainDesc = loadNfmFile(descPath)
    defer: plainDesc.free()
    check formToNfm(plainDesc) == descText

    # Designer reparents children into a body Panel and rewrites parent anchors to body
    let f1 = loadNfmFile(basePath)
    defer: f1.free()
    let body1 = newPanel(nil, "", 0, 0, 320, 200)
    defer: body1.free()
    let b1 = Button(f1.findComponent("Button1"))
    f1.removeControl(b1)
    body1.insertControl(b1)
    discard b1.setAnchorSide(akRight, Control(body1), asrBottom, 12)
    let f1Out = writeNifForm(formToNfmNode(f1, @[Obj(b1)], rootAlias = Obj(body1)))
    check f1Out.count("(anchorRightControl Form1)") == 1
    check "(anchorRightControl nil)" notin f1Out

    # Inherited form in designer: unchanged parent anchor emits nothing
    let f2 = loadNfmFile(descPath)
    defer: f2.free()
    let body2 = newPanel(nil, "", 0, 0, 320, 200)
    defer: body2.free()
    let b2 = Button(f2.findComponent("Button1"))
    f2.removeControl(b2)
    body2.insertControl(b2)
    discard b2.setAnchorSide(akRight, Control(body2), asrBottom, 12)
    let unchOut = writeNifForm(formToNfmNode(f2, @[Obj(b2)], rootAlias = Obj(body2)))
    check unchOut == descText
    check "anchorRightControl" notin unchOut

    # Inherited form in designer: newly added parent anchor emits one Form2 assignment
    discard b2.setAnchorSide(akLeft, Control(body2), asrTop, 8)
    let addedOut = writeNifForm(formToNfmNode(f2, @[Obj(b2)], rootAlias = Obj(body2)))
    check addedOut.count("(anchorLeftControl Form2)") == 1
    check "(anchorRightControl" notin addedOut

    # Inherited form in designer: cleared parent anchor emits only nil
    b2.clearAnchorSide(akLeft)
    b2.clearAnchorSide(akRight)
    let clearedOut = writeNifForm(formToNfmNode(f2, @[Obj(b2)], rootAlias = Obj(body2)))
    check clearedOut.count("(anchorRightControl nil)") == 1
    check "(anchorRightControl Form2)" notin clearedOut
