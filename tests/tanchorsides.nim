import std/[assertions, strutils]
import nimvcl
import nimvcl/dsl/[nfm, nifform]

Application.init()

block siblingAndParentAnchoring:
  let f = newForm(width = 400, height = 300)
  defer: f.free()
  f.name = "AnchorForm"

  let lbl = newLabel(f, "Name:", 16, 20, 60, 24)
  lbl.name = "NameLabel"
  let ed = newEdit(f, "", 0, 0, 100, 24)
  ed.name = "NameEdit"
  let okBtn = newButton(f, "OK", 0, 0, 80, 28)
  okBtn.name = "OkButton"
  let cancelBtn = newButton(f, "Cancel", 0, 0, 80, 28)
  cancelBtn.name = "CancelButton"

  # Edit sits 8px right of NameLabel, stretched to 16px from Form right, vertically centered on NameLabel
  ed.anchors = {akLeft, akTop, akRight}
  doAssert ed.setAnchorSide(akLeft, lbl, asrBottom, 8)
  doAssert ed.setAnchorSide(akRight, f, asrBottom, 16)
  doAssert ed.setAnchorSide(akTop, lbl, asrCenter, 0)

  # CancelButton anchored to bottom-right of Form (16px inset)
  cancelBtn.anchors = {akRight, akBottom}
  doAssert cancelBtn.setAnchorSide(akRight, f, asrBottom, 16)
  doAssert cancelBtn.setAnchorSide(akBottom, f, asrBottom, 16)

  # OkButton anchored 8px to the left of CancelButton, aligned to CancelButton top
  # (declared BEFORE CancelButton in children -> tests topological resolution!)
  okBtn.anchors = {akRight, akTop}
  doAssert okBtn.setAnchorSide(akRight, cancelBtn, asrTop, 8)
  doAssert okBtn.setAnchorSide(akTop, cancelBtn, asrTop, 0)

  f.layout()
  doAssert ed.left == 84'f32      # 16 + 60 + 8
  doAssert ed.width == 300'f32    # (400 - 16) - 84
  doAssert ed.top == 20'f32       # centered on 20..44 with height 24
  doAssert cancelBtn.left == 304'f32  # 400 - 16 - 80
  doAssert cancelBtn.top == 256'f32   # 300 - 16 - 28
  doAssert okBtn.left == 216'f32      # 304 - 8 - 80
  doAssert okBtn.top == 256'f32

  # Resize parent -> anchored controls follow automatically
  f.setBounds(0, 0, 600, 400)
  f.layout()
  doAssert ed.width == 500'f32
  doAssert cancelBtn.left == 504'f32
  doAssert cancelBtn.top == 356'f32
  doAssert okBtn.left == 416'f32
  doAssert okBtn.top == 356'f32

  # NIF persistence round-trip
  let saved = formToNfm(f)
  doAssert "(anchorLeftControl NameLabel)" in saved
  doAssert "(anchorLeftSide asrBottom)" in saved
  doAssert "(anchorLeftSpace 8" in saved
  doAssert "(anchorRightControl AnchorForm)" in saved
  doAssert "(anchorRightControl CancelButton)" in saved

  let loaded = loadNfm(saved)
  defer: loaded.free()
  loaded.setBounds(0, 0, 500, 350)
  loaded.layout()
  let ed2 = loaded.findComponent("NameEdit")
  doAssert ed2 != nil and Control(ed2).width == 400'f32
  let ok2 = loaded.findComponent("OkButton")
  doAssert ok2 != nil and Control(ok2).left == 316'f32

block cycleDetectionAndFreeCleanup:
  let f = newForm(width = 300, height = 200)
  defer: f.free()
  let a = newButton(f, "A", 10, 10, 50, 24)
  let b = newButton(f, "B", 80, 10, 50, 24)
  let c = newButton(f, "C", 150, 10, 50, 24)

  # Self-anchor rejected
  doAssert a.wouldCreateAnchorCycle(akLeft, a)
  doAssert not a.setAnchorSide(akLeft, a)

  # Direct 2-node cycle rejected
  doAssert b.setAnchorSide(akLeft, a, asrBottom, 4)
  doAssert a.wouldCreateAnchorCycle(akLeft, b)
  doAssert not a.setAnchorSide(akRight, b)

  # Indirect 3-node cycle rejected
  doAssert c.setAnchorSide(akLeft, b, asrBottom, 4)
  doAssert a.wouldCreateAnchorCycle(akRight, c)
  doAssert not a.setAnchorSide(akRight, c)

  # Orthogonal axis is NOT a cycle
  doAssert not a.wouldCreateAnchorCycle(akTop, c)
  doAssert a.setAnchorSide(akTop, c, asrBottom, 4)

  # Unrelated control (different parent) rejected
  let other = newForm(width = 100, height = 100)
  defer: other.free()
  let stranger = newButton(other, "X")
  doAssert a.wouldCreateAnchorCycle(akLeft, stranger)
  doAssert not a.setAnchorSide(akLeft, stranger)

  # Freeing a target clears references on siblings
  b.free()
  doAssert c.anchorLeftControl == nil

block crossAxisIndependentResolution:
  # V4: A before B in child order; A anchored horizontally to B and vertically to
  # parent +60, B anchored below A by 4.
  for aFirst in [true, false]:
    let f = newForm(width = 400, height = 300)
    defer: f.free()
    var a, b: Button
    if aFirst:
      a = newButton(f, "A", 10, 10, 80, 24)
      b = newButton(f, "B", 200, 10, 60, 24)
    else:
      b = newButton(f, "B", 200, 10, 60, 24)
      a = newButton(f, "A", 10, 10, 80, 24)

    a.anchors = {akLeft, akTop}
    doAssert a.setAnchorSide(akLeft, b, asrTop, -100)
    doAssert a.setAnchorSide(akTop, f, asrTop, 60)

    b.anchors = {akLeft, akTop}
    doAssert b.setAnchorSide(akTop, a, asrBottom, 4)

    f.layout()
    doAssert a.left == 100'f32
    doAssert a.top == 60'f32
    doAssert b.top == 88'f32

  # V4: ordinary resize anchoring on an unconstrained axis is preserved when
  # only the orthogonal axis has an explicit AnchorSide.
  let f = newForm(width = 400, height = 300)
  defer: f.free()
  let lbl = newLabel(f, "L", 20, 20, 60, 24)
  let c = newButton(f, "C", 100, 240, 80, 24)
  c.anchors = {akLeft, akBottom}
  doAssert c.setAnchorSide(akLeft, lbl, asrBottom, 12)
  f.layout()
  doAssert c.left == 92'f32
  doAssert c.top == 240'f32

  f.setBounds(0, 0, 500, 420)
  f.layout()
  doAssert c.left == 92'f32
  doAssert c.top == 360'f32    # 240 + (420 - 300)

block reparentAndDetachAnchorCleanup:
  # V7: moving target B to another panel clears A's incoming ref and B's outgoing ref.
  let f = newForm(width = 400, height = 300)
  defer: f.free()
  let p1 = newPanel(f, "", 0, 0, 200, 200)
  let p2 = newPanel(f, "", 200, 0, 200, 200)
  let a = newButton(p1, "A", 10, 10, 60, 24)
  let b = newButton(p1, "B", 80, 10, 60, 24)
  doAssert a.setAnchorSide(akLeft, b, asrBottom, 4)
  doAssert b.setAnchorSide(akTop, p1, asrTop, 10)
  let bOut = newButton(p1, "BOut", 150, 10, 40, 24)
  doAssert b.setAnchorSide(akRight, bOut, asrTop, 4)

  b.parent = p2
  doAssert a.anchorLeftControl == nil
  doAssert b.anchorTopControl == nil
  doAssert b.anchorRightControl == nil
  b.free()
  doAssert a.anchorLeftControl == nil

  # Moving dependent A to another panel clears A's outgoing ref and target's incoming ref.
  let c = newButton(p1, "C", 10, 50, 60, 24)
  let d = newButton(p1, "D", 80, 50, 60, 24)
  doAssert c.setAnchorSide(akLeft, d, asrBottom, 4)
  doAssert d.setAnchorSide(akTop, c, asrBottom, 4)
  c.parent = p2
  doAssert c.anchorLeftControl == nil
  doAssert d.anchorTopControl == nil

  # Explicit detach clears both incoming and outgoing refs.
  let e = newButton(p1, "E", 10, 90, 60, 24)
  let g = newButton(p1, "G", 80, 90, 60, 24)
  doAssert e.setAnchorSide(akLeft, g, asrBottom, 4)
  doAssert g.setAnchorSide(akTop, e, asrBottom, 4)
  p1.removeControl(e)
  doAssert e.anchorLeftControl == nil
  doAssert g.anchorTopControl == nil

  # Same-parent reorder preserves anchors.
  let h = newButton(p1, "H", 10, 130, 60, 24)
  doAssert g.setAnchorSide(akLeft, h, asrBottom, 4)
  doAssert h.setAnchorSide(akRight, p1, asrBottom, 8)
  p1.insertControl(h, 0)
  doAssert g.anchorLeftControl == h
  doAssert h.anchorRightControl == Control(p1)

  # Opt-in preserveAnchors keeps sibling refs while transiently migrating
  # children together into another container (designer form->body move).
  let src = newPanel(f, "", 0, 200, 200, 100)
  let dst = newPanel(f, "", 200, 200, 200, 100)
  let x = newButton(src, "X", 10, 10, 60, 24)
  let y = newButton(src, "Y", 80, 10, 60, 24)
  doAssert x.setAnchorSide(akLeft, y, asrBottom, 6)
  doAssert x.setAnchorSide(akRight, src, asrBottom, 10)
  let kids = src.children
  for k in kids:
    src.removeControl(k, preserveAnchors = true)
    dst.insertControl(k)
    for edge in Anchor:
      let s = k.anchorSide(edge)
      if s.control == Control(src):
        doAssert k.setAnchorSide(edge, Control(dst), s.side, s.space)
  doAssert x.anchorLeftControl == y
  doAssert x.anchorRightControl == Control(dst)
