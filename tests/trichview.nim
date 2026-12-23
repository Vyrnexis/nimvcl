## RichView unit tests.

import std/unittest
import nimvcl
import nimvcl/controls/richview

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          clicks = 1, shift: ShiftState = {}, dy = 0'f32) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift,
                                     dy: dy))
proc moveTo(f: Form, x, y: float32) = f.feed(ekMouseMove, x, y)
proc click(f: Form, x, y: float32) =
  f.feed(ekMouseDown, x, y)
  f.feed(ekMouseUp, x, y)

proc press(f: Form, key: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: key, shift: shift))

proc newShown(w = 400'f32, h = 300'f32): Form =
  result = newForm(nil, w, h)
  result.show()

form RichDemoForm:
  width = 360
  height = 240
  RichView viewer:
    align = alClient

proc sampleDoc(): RichDocument =
  RichDocument(blocks: @[
    RichBlock(kind: rbHeading, level: 1, runs: @[
      RichRun(text: "Release Notes")
    ]),
    RichBlock(kind: rbParagraph, runs: @[
      RichRun(text: "Visit "),
      RichRun(text: "NimVCL", styles: {rsLink}, href: "https://example.org/nimvcl"),
      RichRun(text: " for "),
      RichRun(text: "bold", styles: {rsBold}),
      RichRun(text: ", "),
      RichRun(text: "italic", styles: {rsItalic}),
      RichRun(text: ", and "),
      RichRun(text: "inline_code", styles: {rsCode}),
      RichRun(text: " examples.")
    ]),
    RichBlock(kind: rbListItem, runs: @[
      RichRun(text: "First bullet item with enough text to wrap across multiple lines in a narrow view.")
    ]),
    RichBlock(kind: rbListItem, runs: @[
      RichRun(text: "Second bullet item.")
    ]),
    RichBlock(kind: rbCodeBlock, code: "proc hello() =\n  echo \"hi\"")
  ])

suite "RichView":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "renders document, hovers and clicks links":
    let f = newShown(360, 260)
    let rv = newRichView(f, 0, 0, 360, 260)
    rv.document = sampleDoc()
    rv.ensureLayout()
    check f.paintIfDirty()

    # Find link coordinates by scanning the paragraph line
    var linkX, linkY = -1'f32
    block findLink:
      for y in countup(12, 120, 4):
        for x in countup(12, 200, 4):
          if rv.linkAt(float32(x), float32(y)) == "https://example.org/nimvcl":
            linkX = float32(x)
            linkY = float32(y)
            break findLink
    check linkX >= 0 and linkY >= 0

    f.moveTo(linkX, linkY)
    check rv.cursor == crHand
    f.moveTo(5, 5)
    check rv.cursor == crDefault

    var clickedHref = ""
    rv.onLinkClick = proc(s: Control, href: string) = clickedHref = href
    f.click(linkX, linkY)
    check clickedHref == "https://example.org/nimvcl"

  test "vertical scrolling via wheel and scrollY":
    let f = newShown(300, 140)
    let rv = newRichView(f, 0, 0, 300, 140)
    var doc = sampleDoc()
    for i in 0 ..< 12:
      doc.blocks.add RichBlock(kind: rbParagraph, runs: @[
        RichRun(text: "Paragraph " & $i & " with some extra words to make the document tall enough to scroll.")
      ])
    rv.document = doc
    layoutIfNeeded(f)
    rv.ensureLayout()
    check rv.maxScrollY > 0
    check rv.vScrollBar.visible
    check rv.scrollY == 0

    f.feed(ekMouseWheel, 50, 50, dy = -1'f32)
    check rv.scrollY > 0

    rv.scrollY = 0
    check rv.scrollY == 0

  test "paints in both themes and works with form macro":
    let f = newRichDemoForm()
    f.viewer.document = sampleDoc()
    f.show()
    for t in [themeLight(), themeDark()]:
      f.theme = t
      check f.paintIfDirty()

  test "Tab visits linked documents once and arrows navigate whole link runs":
    let f = newShown()
    let rv = newRichView(f, 0, 0, 180, 100)
    let other = newButton(f, "Other", 0, 120)
    check not rv.canFocus()
    rv.document = RichDocument(blocks: @[
      RichBlock(runs: @[
        RichRun(text: "First link\ncontinued", styles: {rsLink}, href: "one"),
        RichRun(text: " ignored", styles: {rsLink})]),
      RichBlock(kind: rbCodeBlock, code: "a\nb\nc\nd\ne"),
      RichBlock(runs: @[RichRun(text: "Last", styles: {rsLink}, href: "two")])
    ])
    var hits: seq[string]
    rv.onLinkClick = proc(s: Control, href: string) = hits.add href
    other.setFocus()
    f.press(keyTab)
    check rv.focusVisible
    check f.paintIfDirty()
    f.press(keyLeft)
    f.press(keyEnter)
    f.press(keyRight)
    check rv.scrollY > 0
    f.press(keyDown)
    f.press(keySpace)
    check hits == @["one", "two"]
    f.press(keyUp)
    check rv.scrollY == 0
    f.press(keyDown)
    f.press(keyTab)
    check other.focused
    f.press(keyTab, {ssShift})
    check rv.focused
    check rv.scrollY == 0
    f.press(keyEnter)
    check hits == @["one", "two", "one"]
    f.press(keyTab, {ssShift})
    check other.focused

  test "reloading a focused document resets link selection":
    let f = newShown()
    let rv = newRichView(f)
    rv.document = RichDocument(blocks: @[RichBlock(runs: @[
      RichRun(text: "A", styles: {rsLink}, href: "same"),
      RichRun(text: "B", styles: {rsLink}, href: "same"),
      RichRun(text: "C", styles: {rsLink}, href: "last")])])
    var hits: seq[string]
    rv.onLinkClick = proc(s: Control, href: string) = hits.add href
    rv.setFocus()
    f.press(keyDown)
    f.press(keySpace)
    f.press(keyDown)
    f.press(keyEnter)
    check hits == @["same", "last"]
    rv.document = sampleDoc()
    f.press(keyEnter)
    check hits == @["same", "last", "https://example.org/nimvcl"]
    rv.document = RichDocument(blocks: @[RichBlock(runs: @[
      RichRun(text: "Plain"), RichRun(text: "", styles: {rsLink}, href: "empty")])])
    check not rv.canFocus()
    f.press(keySpace)
    check hits.len == 3

  test "a new font or theme lays the text out again":
    let f = newForm(nil, 300, 200)
    let rv = newRichView(f, 0, 0, 280, 180)
    rv.document = RichDocument(blocks: @[
      RichBlock(runs: @[RichRun(text: "one two three four five six seven eight nine ten")]),
      RichBlock(kind: rbCodeBlock, code: "let x = 1")])
    f.show()
    Application.processMessages()
    rv.ensureLayout()
    let small = rv.contentSize.h
    rv.font = rv.font.withSize(28)
    rv.ensureLayout()
    let big = rv.contentSize.h
    check big > small * 1.5
    var t = f.theme
    t.monoFont.family = "another family"
    t.font.size = 40
    rv.parentFont = true
    f.theme = t
    rv.ensureLayout()
    check rv.contentSize.h > small
    f.freeWindow()
