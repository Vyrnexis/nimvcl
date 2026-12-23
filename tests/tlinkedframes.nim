import std/[assertions, os, strutils, tempfiles]
import nimvcl
import nimvcl/dsl/nfm

loadForm Card, "nfm/frames/card.nif"
proc applyClick(self: Card, sender: Control) =
  self.TitleLabel.caption = "Clicked"

loadForm CardHost, "nfm/frames/host.nif"

const folder = currentSourcePath().parentDir() / "nfm" / "frames"
Application.init()
block compiled:
  let host = newCardHost()
  defer: host.free()
  doAssert host.FirstCard.TitleLabel.caption == "First"
  doAssert host.SecondCard.TitleLabel.caption == "Source"
  host.SecondCard.ApplyButton.click()
  doAssert host.SecondCard.TitleLabel.caption == "Clicked"
  doAssert host.FirstCard.TitleLabel.caption == "First"

block registry:
  let dir = createTempDir("linked-", "")
  defer: removeDir(dir)
  let path = dir / "host.nif"
  let src = readFile(folder / "card.nif")
  writeFile(dir / "card.nif", src)
  let host = loadNfm(readFile(folder / "host.nif"), fileName = path)
  defer: host.free()
  let first = Frame(host.children[0])
  doAssert Label(first.children[0]).caption == "First"
  doAssert first.children[0].inherited
  writeFile(dir / "card.nif", src.replace("Source", "Changed"))
  let saved = formToNfm(host)
  doAssert saved.count("(frameSource") == 2
  doAssert saved.count("(override") == 1
  doAssert "(caption \"Source\")" notin saved
  let again = loadNfm(saved, fileName = path)
  defer: again.free()
  doAssert Label(Frame(again.children[1]).children[0]).caption == "Changed"
  doAssert Label(Frame(again.children[0]).children[0]).caption == "First"
  for bad in [saved.replace("TitleLabel", "MissingLabel"), saved.replace("card.nif", "missing.nif")]:
    doAssertRaises NfmError:
      discard loadNfm(bad, fileName = path)

block frameRootAndDesigner:
  let dir = createTempDir("linked-root-", "")
  defer: removeDir(dir)
  let cardPath = dir / "card.nif"
  let hostPath = dir / "host.nif"
  writeFile(cardPath, readFile(folder / "card.nif"))

  # loadNfmRoot loads a Frame root and formToNfmNode serializes it back as Frame
  let rootObj = loadNfmRoot(readFile(cardPath), nil, newNfmOptions(strict = true), cardPath)
  defer: rootObj.free()
  doAssert rootObj of Frame
  doAssert not Frame(rootObj).isLinked
  let body = newPanel(nil, "", 0, 0, 400, 300)
  defer: body.free()
  var kids: seq[Obj] = @[]
  for ch in rootObj.children: kids.add Obj(ch)
  let node = formToNfmNode(rootObj, kids)
  doAssert node.className == "Frame"
  doAssert node.name == "Card"
  doAssert node.children.len == 2

  # loadLinkedFrame creates a live-linked Frame with defaults snapshot
  let inst = loadLinkedFrame("card.nif", hostPath, "Card1", nil, nil,
                             newNfmOptions(strict = true))
  doAssert inst.isLinked
  doAssert enclosingLinkedFrame(inst) == inst
  doAssert enclosingLinkedFrame(inst.children[0]) == inst
  doAssert inst.sourceDefaults != nil
  doAssert inst.sourceChildren.len == 2

  # FormDesigner blocks inserting into a linked Frame, allows into normal Frame
  let fd = newFormDesigner(body)
  defer: fd.detach()
  doAssert fd.insertNew(body, inst, "Frame")
  let btn = newButton()
  defer:
    if btn.parent == nil: btn.free()
  doAssert not fd.canAccept(inst, btn)
  doAssert not fd.canAcceptClass(inst, "Button")
  doAssert not fd.insertNew(inst, btn, "Button")
  let plainFrame = newFrame()
  doAssert fd.insertNew(body, plainFrame, "Frame")
  doAssert fd.canAccept(plainFrame, btn)
  doAssert fd.canAcceptClass(plainFrame, "Button")

  # Mutating a child of the linked Frame produces an override when serialized
  Label(inst.children[0]).caption = "Overridden"
  let form = newForm()
  defer: form.free()
  form.name = "Host1"
  let hostNode = formToNfmNode(form, @[Obj(inst)])
  doAssert hostNode.children.len == 1
  doAssert hostNode.children[0].frameSource == "card.nif"
  doAssert hostNode.children[0].overrides.len == 1
  doAssert hostNode.children[0].overrides[0].name == "TitleLabel"

  # Recursive frames are rejected
  writeFile(dir / "loopA.nif",
            "(.nif27)\n(form :LoopA Frame\n  (object :B Frame (frameSource \"loopB.nif\")))\n")
  writeFile(dir / "loopB.nif",
            "(.nif27)\n(form :LoopB Frame\n  (object :A Frame (frameSource \"loopA.nif\")))\n")
  doAssertRaises NfmError:
    discard loadLinkedFrame("loopA.nif", hostPath, "Loop1")
