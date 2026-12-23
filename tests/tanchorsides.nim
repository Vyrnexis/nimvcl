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
