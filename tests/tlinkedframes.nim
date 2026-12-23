import std/[assertions, os, strutils, tempfiles]
import nimvcl
import nimvcl/dsl/nfm
import nimvcl/core/timer {.all.}

loadForm Card, "nfm/frames/card.nif"
proc applyClick(self: Card, sender: Control) =
  self.TitleLabel.caption = "Clicked"

loadForm CardHost, "nfm/frames/host.nif"
loadForm ScopedCard, "nfm/frames/scoped_card.nif"
loadForm ScopedHost, "nfm/frames/scoped_host.nif"
loadForm BaseFrameHost, "nfm/frames/base_host.nif"
loadForm DerivedUnchangedHost, "nfm/frames/derived_unchanged.nif"
loadForm DerivedOverrideHost, "nfm/frames/derived_override.nif"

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

block v18AndV6bCompiledAndRegistry:
  # V18 + V6b compile-time loadForm: internal, host, colliding, root, and instance-name recovery
  let compiled = newScopedHost()
  defer: compiled.free()
  doAssert compiled.FirstCard.TitleLabel.anchorRightControl == Control(compiled.FirstCard)
  doAssert compiled.FirstCard.TitleLabel.anchorLeftControl == Control(compiled.FirstCard.ApplyButton)
  doAssert compiled.FirstCard.TitleLabel.anchorLeftControl != Control(compiled.ApplyButton)
  doAssert compiled.FirstCard.TitleLabel.popupMenu == compiled.FirstCard.SharedMenu
  doAssert compiled.FirstCard.TitleLabel.popupMenu != compiled.SharedMenu
  doAssert compiled.FirstCard.ApplyButton.popupMenu == compiled.HostMenu
  doAssert compiled.SecondCard.TitleLabel.anchorRightControl == Control(compiled.SecondCard)
  doAssert compiled.SecondCard.TitleLabel.popupMenu == compiled.HostMenu

  # V18 + V6b run-time loadNfm: no-edit save/reload with two instances, source-local root serialization,
  # recovery of legacy instance-name overrides, and colliding/host references
  let dir = createTempDir("linked-v18-v6b-", "")
  defer: removeDir(dir)
  writeFile(dir / "scoped_card.nif", readFile(folder / "scoped_card.nif"))
  let hostPath = dir / "scoped_host.nif"
  let hostSrc = readFile(folder / "scoped_host.nif")
  let host = loadNfm(hostSrc, fileName = hostPath)
  defer: host.free()
  let first = Frame(host.findComponent("FirstCard"))
  let second = Frame(host.findComponent("SecondCard"))
  let hostApply = Button(host.findComponent("ApplyButton"))
  let hostShared = PopupMenu(host.findComponent("SharedMenu"))
  let hostMenu = PopupMenu(host.findComponent("HostMenu"))
  let firstTitle = Label(first.findComponent("TitleLabel"))
  let firstApply = Button(first.findComponent("ApplyButton"))
  let firstShared = PopupMenu(first.findComponent("SharedMenu"))
  let secondTitle = Label(second.findComponent("TitleLabel"))
  doAssert firstTitle.anchorRightControl == Control(first)
  doAssert firstTitle.anchorLeftControl == Control(firstApply)
  doAssert firstTitle.anchorLeftControl != Control(hostApply)
  doAssert firstTitle.popupMenu == firstShared
  doAssert firstTitle.popupMenu != hostShared
  doAssert firstApply.popupMenu == hostMenu
  doAssert secondTitle.anchorRightControl == Control(second)
  doAssert secondTitle.popupMenu == hostMenu

  # Saving heals the legacy SecondCard instance-name override and emits no spurious anchorRightControl
  let saved = formToNfm(host)
  doAssert "anchorRightControl FirstCard" notin saved
  doAssert "anchorRightControl SecondCard" notin saved
  doAssert "(anchorLeftControl ApplyButton)" in saved
  doAssert "(popupMenu SharedMenu)" in saved
  doAssert "(popupMenu HostMenu)" in saved

  # Reloading the saved host preserves all bindings across both instances
  let reloaded = loadNfm(saved, fileName = hostPath)
  defer: reloaded.free()
  let rFirst = Frame(reloaded.findComponent("FirstCard"))
  let rSecond = Frame(reloaded.findComponent("SecondCard"))
  doAssert Label(rFirst.findComponent("TitleLabel")).anchorRightControl == Control(rFirst)
  doAssert Label(rFirst.findComponent("TitleLabel")).anchorLeftControl ==
    Control(rFirst.findComponent("ApplyButton"))
  doAssert Label(rFirst.findComponent("TitleLabel")).popupMenu ==
    PopupMenu(rFirst.findComponent("SharedMenu"))
  doAssert Button(rFirst.findComponent("ApplyButton")).popupMenu ==
    PopupMenu(reloaded.findComponent("HostMenu"))
  doAssert Label(rSecond.findComponent("TitleLabel")).anchorRightControl == Control(rSecond)
  doAssert Label(rSecond.findComponent("TitleLabel")).popupMenu ==
    PopupMenu(reloaded.findComponent("HostMenu"))

  # Explicitly adding a new root anchor override serializes the source-local root name
  Button(rFirst.findComponent("ApplyButton")).anchorLeftControl = Control(rFirst)
  let withRootOverride = formToNfm(reloaded)
  doAssert "(anchorLeftControl ScopedCard)" in withRootOverride
  doAssert "anchorLeftControl FirstCard" notin withRootOverride
  let reloaded2 = loadNfm(withRootOverride, fileName = hostPath)
  defer: reloaded2.free()
  let r2First = Frame(reloaded2.findComponent("FirstCard"))
  doAssert Button(r2First.findComponent("ApplyButton")).anchorLeftControl == Control(r2First)

block v19InheritedLinkedFrames:
  # Compile-time loadForm for unchanged and overridden descendants
  let uComp = newDerivedUnchangedHost()
  defer: uComp.free()
  doAssert uComp.FirstCard.left == 12'f32
  doAssert uComp.FirstCard.TitleLabel.caption == "BaseFirst"
  doAssert uComp.FirstCard.TitleLabel.anchorRightControl == Control(uComp.FirstCard)
  doAssert uComp.SecondCard.TitleLabel.caption == "Source"

  let oComp = newDerivedOverrideHost()
  defer: oComp.free()
  doAssert oComp.FirstCard.left == 40'f32
  doAssert oComp.FirstCard.TitleLabel.caption == "DerivedFirst"
  doAssert oComp.FirstCard.TitleLabel.anchorLeftControl == Control(oComp.FirstCard.ApplyButton)
  doAssert oComp.FirstCard.TitleLabel.popupMenu == oComp.HostMenu
  doAssert oComp.SecondCard.left == 270'f32
  doAssert oComp.SecondCard.TitleLabel.caption == "Source"

  # Run-time loadNfm -> formToNfm -> loadNfm for unchanged and overridden descendants
  let dir = createTempDir("linked-v19-", "")
  defer: removeDir(dir)
  for name in ["scoped_card.nif", "base_host.nif", "derived_unchanged.nif", "derived_override.nif"]:
    writeFile(dir / name, readFile(folder / name))

  let unchPath = dir / "derived_unchanged.nif"
  let unchSrc = readFile(unchPath)
  let unch = loadNfmFile(unchPath)
  defer: unch.free()
  let unchSaved = formToNfm(unch)
  doAssert unchSaved == unchSrc
  doAssert "frameSource" notin unchSaved
  doAssert "FirstCard" notin unchSaved
  doAssert "SecondCard" notin unchSaved
  let unchAgain = loadNfm(unchSaved, fileName = unchPath)
  defer: unchAgain.free()
  doAssert Label(Frame(unchAgain.findComponent("FirstCard")).findComponent("TitleLabel")).caption == "BaseFirst"

  let overPath = dir / "derived_override.nif"
  let overSrc = readFile(overPath)
  let over = loadNfmFile(overPath)
  defer: over.free()
  let oFirst = Frame(over.findComponent("FirstCard"))
  let oSecond = Frame(over.findComponent("SecondCard"))
  doAssert oFirst.left == 40'f32
  doAssert Label(oFirst.findComponent("TitleLabel")).caption == "DerivedFirst"
  doAssert Label(oFirst.findComponent("TitleLabel")).anchorLeftControl ==
    Control(oFirst.findComponent("ApplyButton"))
  doAssert Label(oFirst.findComponent("TitleLabel")).popupMenu ==
    PopupMenu(over.findComponent("HostMenu"))
  doAssert oSecond.left == 270'f32
  let overSaved = formToNfm(over)
  doAssert overSaved == overSrc
  doAssert "frameSource" notin overSaved
  doAssert "SecondCard" notin overSaved
  let overAgain = loadNfm(overSaved, fileName = overPath)
  defer: overAgain.free()
  let o2First = Frame(overAgain.findComponent("FirstCard"))
  doAssert o2First.left == 40'f32
  doAssert Label(o2First.findComponent("TitleLabel")).caption == "DerivedFirst"
  doAssert Label(o2First.findComponent("TitleLabel")).anchorLeftControl ==
    Control(o2First.findComponent("ApplyButton"))
  doAssert Label(o2First.findComponent("TitleLabel")).popupMenu ==
    PopupMenu(overAgain.findComponent("HostMenu"))

  # Override-only descendant delta (own props of FirstCard match ancestor)
  o2First.left = 12'f32
  let overrideOnly = formToNfm(overAgain)
  doAssert "(inherited :FirstCard Frame" in overrideOnly
  doAssert "(left" notin overrideOnly
  doAssert "(override :TitleLabel Label" in overrideOnly
  let overOnlyReload = loadNfm(overrideOnly, fileName = overPath)
  defer: overOnlyReload.free()
  doAssert Frame(overOnlyReload.findComponent("FirstCard")).left == 12'f32
  doAssert Label(Frame(overOnlyReload.findComponent("FirstCard")).findComponent("TitleLabel")).caption == "DerivedFirst"

block v22TolerantFrameLoading:
  let dir = createTempDir("linked-v22-", "")
  defer: removeDir(dir)
  let cardPath = dir / "bad_card.nif"
  let hostPath = dir / "host.nif"
  writeFile(cardPath, """(.nif27)
(form :BadCard Frame
  (width 200)
  (height 100)
  (unknownCardProp 123)
  (object :TitleLabel Label
    (caption "Tolerant"))
  (object :CardTimer Timer
    (interval 500)
    (enabled (true))))
""")
  let hostText = """(.nif27)
(form :TolerantHost Form
  (object :Card1 Frame
    (frameSource "bad_card.nif")
    (left 10)))
"""
  let timersBefore = timer.registry.len
  # Strict mode rejects unknown property and leaves no leaked timer
  doAssertRaises NfmError:
    discard loadNfm(hostText, options = newNfmOptions(strict = true), fileName = hostPath)
  doAssert timer.registry.len == timersBefore

  # Non-strict mode warns once, builds inert snapshot, and keeps only the live timer registered
  let tolerant = newNfmOptions(strict = false)
  let host = loadNfm(hostText, options = tolerant, fileName = hostPath)
  defer: host.free()
  doAssert tolerant.warnings.len == 1
  doAssert "unknownCardProp" in tolerant.warnings[0]
  let card1 = Frame(host.findComponent("Card1"))
  doAssert card1.sourceDefaults != nil
  doAssert Label(card1.findComponent("TitleLabel")).caption == "Tolerant"
  doAssert timer.registry.len == timersBefore + 1
  let saved = formToNfm(host)
  doAssert "(frameSource \"bad_card.nif\")" in saved
  doAssert "(override" notin saved

block failedInsertion:
  # A linked frame can fail before its construction finishes. The caller
  # retains its existing parent and must not inherit a half-built child.
  let dir = createTempDir("frame-insertion-", "")
  defer: removeDir(dir)
  writeFile(dir / "broken.nif", """(.nif27)
(form :Broken Frame
  (object :Actions1 ActionList)
  (object :Unknown1 UnknownWidget))
""")
  let parent = newPanel()
  defer: parent.free()
  let previous = newButton(parent)
  let ownedBefore = parent.components.len
  doAssertRaises NfmError:
    discard loadLinkedFrame("broken.nif", dir / "host.nif", "Attempt", parent)
  doAssert parent.controlCount == 1 and parent[0] == previous
  doAssert parent.components.len == ownedBefore
