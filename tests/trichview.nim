## RichView unit tests.

import std/[monotimes, options, os, strutils, times, unittest]
import nimvcl
import nimvcl/dsl/[props_std, nfm]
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
    f.press(keyLeft)
    check rv.scrollY == 0
    f.press(keyRight)
    f.press(keyTab)
    check other.focused
    f.press(keyTab, {ssShift})
    check rv.focused
    check rv.scrollY > 0                   # coming back does not move the text
    f.press(keyEnter)
    check hits == @["one", "two", "two"]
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
    var t = themeLight()                   # a theme is a ref: not the shared one
    t.monoFont.family = "another family"
    t.font.size = 40
    rv.parentFont = true
    f.theme = t
    rv.ensureLayout()
    check rv.contentSize.h > small
    f.freeWindow()

func para(text: string): RichBlock = RichBlock(runs: @[RichRun(text: text)])

func numbered(first, last: int): seq[RichBlock] =
  result = @[]
  for i in first .. last:
    result.add para($i & " has enough words to wrap in a view that is as narrow as this one")

proc shot(f: Form): Image =
  let path = getTempDir() / "trichview.png"
  doAssert f.screenshot(path)
  result = loadImage(path)
  removeFile path

func count(img: Image, col: Color, ys: Slice[int]): int =
  result = 0
  for y in ys:
    for x in 0 ..< img.width:
      if img.getPixel(x, y) == col: inc result

suite "RichView runs and keyboard":
  setup:
    Application.init()
    Application.forceScale = 0
    let f = newShown(300, 200)
    let rv = newRichView(f, 0, 0, 300, 200)
    let red = hex"#ff0000"
    let blue = hex"#0000ff"
  teardown:
    for f in openForms(): f.freeWindow()

  test "text and background colour, underline and strikeout":
    rv.document = RichDocument(blocks: @[RichBlock(runs: @[
      RichRun(text: "HHHH", color: red, background: blue)])])
    var img = f.shot()
    check img.count(blue, 0 .. 40) > 100
    check img.count(red, 0 .. 40) > 10
    rv.enabled = false                     # a disabled view greys the text
    check f.shot().count(red, 0 .. 40) == 0
    rv.enabled = true
    proc redOf(styles: set[RichRunStyle]): int =
      rv.document = RichDocument(blocks: @[RichBlock(runs: @[
        RichRun(text: "HHHH HHHH", color: red, styles: styles)])])
      result = f.shot().count(red, 0 .. 40)
    let plain = redOf({})
    check redOf({rsUnderline}) > plain + 20
    check redOf({rsStrikeOut}) > plain + 5
    check redOf({rsLink}) > plain     # the run's colour wins over the link's

  test "a hanging indent makes a column":
    proc linkX(row: int): float32 =
      result = -1
      for x in 0 ..< 300:
        if rv.linkAt(float32(x), float32(row)) == "x": return float32(x)
    let long = "word ".repeat(30)
    rv.document = RichDocument(blocks: @[RichBlock(hangIndent: 80, runs: @[
      RichRun(text: "12:01\t"),
      RichRun(text: long, styles: {rsLink}, href: "x")])])
    rv.ensureLayout()
    check linkX(16) == 92                  # padding 12 + 80
    check linkX(40) == 92
    # a wide first column pushes the text on, the next lines stay
    rv.document = RichDocument(blocks: @[RichBlock(hangIndent: 80, runs: @[
      RichRun(text: "a rather long name\t"),
      RichRun(text: long, styles: {rsLink}, href: "x")])])
    rv.ensureLayout()
    check linkX(16) > 100
    check linkX(40) == 92

  test "the marker line":
    rv.appendBlocks numbered(1, 3)
    rv.ensureLayout()
    let h = rv.contentH
    rv.setMarker()
    check not rv.hasMarker                 # nothing below it yet
    rv.appendBlock para("new")
    check rv.hasMarker
    let marked = rv.contentH
    let col = f.theme.danger
    check f.shot().count(col, 0 .. 199) > 200
    rv.markerText = "New"
    rv.ensureLayout()
    check rv.contentH > marked
    check f.shot().count(col, 0 .. 199) > 100
    rv.clearMarker()
    rv.ensureLayout()
    check rv.contentH < marked
    check rv.contentH > h
    check f.shot().count(col, 0 .. 199) == 0
    # it goes with the blocks above it, and moving it keeps the text in place
    rv.clear()
    rv.appendBlocks numbered(1, 50)
    rv.setMarker()
    rv.appendBlocks numbered(51, 100)
    rv.scrollToEnd()
    let below = rv.contentH - rv.scrollPosY
    rv.setMarker()
    rv.ensureLayout()
    check abs(rv.contentH - rv.scrollPosY - below) < 2
    rv.maxBlocks = 20
    rv.appendBlock para("new")
    check rv.hasMarker
    rv.appendBlocks numbered(1, 20)
    check not rv.hasMarker
    check f.paintIfDirty()

  test "selected link bounds follow Enter across wrapping, scrolling and replacement":
    check rv.selectedLinkBounds().isNone()
    rv.markdown = "[First](one)"
    let first = rv.selectedLinkBounds().get()
    check first.b > first.a
    rv.appendBlock RichBlock(runs: @[RichRun(text: "wrapped ".repeat(10),
      styles: {rsLink}, href: "two")])
    rv.setFocus()
    f.press(keyRight)
    let wrapped = rv.selectedLinkBounds().get()
    check wrapped.a >= first.b
    check wrapped.b - wrapped.a > first.b - first.a
    rv.appendBlocks numbered(1, 50)
    rv.appendBlock RichBlock(runs: @[RichRun(text: "Last", styles: {rsLink}, href: "last")])
    f.press(keyRight)
    let last = rv.selectedLinkBounds().get()
    check last.a > wrapped.b
    check last.a >= rv.scrollPosY
    check last.b <= rv.scrollPosY + float64(rv.viewport.h) + 1
    # Home leaves the remembered link offscreen. Enter now opens the first one.
    f.press(keyHome)
    check rv.selectedLinkBounds().get() == first
    var hit = ""
    rv.onLinkClick = proc(s: Control, href: string) = hit = href
    f.press(keyEnter)
    check hit == "one"
    rv.markdown = "Plain text"
    check rv.selectedLinkBounds().isNone()

  test "keys scroll without links and stop at near ones":
    rv.appendBlocks numbered(1, 100)
    check rv.canFocus()
    rv.setFocus()
    f.press(keyPageDown)
    let page = rv.scrollY
    check page > 100
    f.press(keyDown)
    check rv.scrollY > page
    f.press(keyPageUp)
    f.press(keyUp)
    check rv.scrollY == 0
    f.press(keyEnd)
    check rv.scrollPosY == rv.maxScrollY
    f.press(keyHome)
    check rv.scrollY == 0
    # a link far below: Down reads on, Right goes there
    rv.appendBlock RichBlock(runs: @[RichRun(text: "far", styles: {rsLink}, href: "far")])
    var hits: seq[string]
    rv.onLinkClick = proc(s: Control, href: string) = hits.add href
    check rv.selectedLinkBounds().isNone()
    f.press(keyEnter)                      # none in view
    check hits.len == 0
    f.press(keyDown)
    check rv.scrollY in 1'f32 .. 60'f32
    f.press(keyRight)
    check rv.scrollPosY > rv.maxScrollY - 30
    f.press(keyEnter)
    check hits == @["far"]
    f.press(keyHome)
    f.press(keyEnter)                      # the marked link is out of view again
    check hits.len == 1

  test "onLinkHover tells the address":
    rv.document = sampleDoc()
    rv.ensureLayout()
    var log: seq[string]
    rv.onLinkHover = proc(s: Control, href: string) = log.add href
    for y in countup(12, 120, 4): f.moveTo(60, float32(y))
    f.moveTo(250, 190)
    check log == @["https://example.org/nimvcl", ""]

  test "markdown holds the text and survives a form file":
    rv.name = "view"
    rv.markdown = "# Title\n\nSome *text*"
    check rv.blockCount == 2
    check rv.markdown == @["# Title", "", "Some *text*"]
    let g = loadNfm(formToNfm(f))
    let found = RichView(g.findComponent("view"))
    check found != nil
    if found != nil:
      check found.markdown == rv.markdown
      check found.blockCount == 2
    rv.document = sampleDoc()
    check rv.markdown.len == 0

suite "RichView as a log":
  setup:
    Application.init()
    Application.forceScale = 0
    let f = newShown(300, 200)
    let rv = newRichView(f, 0, 0, 300, 200)
  teardown:
    for f in openForms(): f.freeWindow()

  test "blocks added one by one give the same layout as a whole document":
    let doc = sampleDoc()
    for b in doc.blocks & doc.blocks: rv.appendBlock b
    check rv.blockCount == 10
    let h = rv.contentH
    rv.document = RichDocument(blocks: doc.blocks & doc.blocks)
    rv.ensureLayout()
    check rv.contentH == h
    check rv.document.blocks.len == 10
    rv.clear()
    rv.ensureLayout()
    check rv.blockCount == 0
    check rv.contentH == 0
    check f.paintIfDirty()

  test "appending keeps the position, followEnd keeps the end":
    rv.appendBlocks numbered(1, 50)
    check rv.scrollY == 0
    rv.scrollY = 100
    rv.appendBlock para("more")
    check rv.scrollY == 100
    rv.followEnd = true
    rv.appendBlock para("more")            # not at the end
    check rv.scrollY == 100
    rv.scrollToEnd()
    rv.appendBlocks numbered(51, 60)
    check rv.scrollPosY == rv.maxScrollY
    rv.height = 120                        # and when the view shrinks
    layoutIfNeeded(f)
    rv.ensureLayout()
    check rv.scrollPosY == rv.maxScrollY
    f.feed(ekMouseWheel, 50, 50, dy = 1'f32)
    let y = rv.scrollY
    rv.appendBlock para("more")
    check rv.scrollY == y

  test "followEnd set before the first paint":
    let g = newForm(nil, 300, 200)
    let v = newRichView(g, 0, 0, 300, 200)
    v.followEnd = true
    v.appendBlocks numbered(1, 50)
    g.show()
    check g.paintIfDirty()
    check v.maxScrollY > 0
    check v.scrollPosY == v.maxScrollY

  test "maxBlocks drops the oldest and the visible text stays":
    proc linkRow(): float32 =
      result = -1
      for y in 0 ..< 200:
        if rv.linkAt(16, float32(y)) == "here": return float32(y)
    rv.appendBlocks numbered(1, 50)
    rv.appendBlock RichBlock(runs: @[RichRun(text: "here", styles: {rsLink}, href: "here")])
    rv.appendBlocks numbered(52, 100)
    rv.maxBlocks = 100
    rv.ensureLayout()
    rv.scrollY = float32(rv.contentH / 2) - 100
    let row = linkRow()
    check row >= 0
    for b in numbered(101, 130):
      rv.appendBlock b
      check rv.blockCount == 100
      check abs(linkRow() - row) <= 1
    let h = rv.contentH
    rv.document = rv.document
    rv.ensureLayout()
    check rv.contentH == h
    check rv.document.blocks[0].runs[0].text[0 .. 2] == "31 "
    # a heading that becomes the first block loses the gap above it
    rv.document = RichDocument(blocks: @[para("a"), sampleDoc().blocks[0], para("b")])
    rv.maxBlocks = 2
    rv.ensureLayout()
    let trimmed = rv.contentH
    rv.document = rv.document
    rv.ensureLayout()
    check rv.contentH == trimmed
    rv.maxBlocks = -1
    check rv.maxBlocks == 0

  test "everything dropped at once":
    rv.appendBlocks numbered(1, 50)
    rv.scrollToEnd()
    rv.maxBlocks = 3
    rv.appendBlocks numbered(51, 80)
    check rv.blockCount == 3
    check rv.scrollPosY <= rv.maxScrollY
    check f.paintIfDirty()

  test "a new width keeps the first visible block in place":
    var blocks = numbered(1, 100)
    blocks[60] = RichBlock(runs: @[RichRun(text: "here", styles: {rsLink}, href: "here")])
    rv.appendBlocks blocks
    while rv.linkAt(16, 16) != "here": rv.scrollY = rv.scrollY + 5
    rv.width = 200
    layoutIfNeeded(f)
    rv.ensureLayout()
    check rv.linkAt(16, 16) == "here"
    let h = rv.contentH                    # the shortcut for unwrapped lines
    rv.document = rv.document
    rv.ensureLayout()
    check rv.contentH == h

  test "the keyboard's link survives a trim":
    var hits: seq[string]
    rv.onLinkClick = proc(s: Control, href: string) = hits.add href
    for i in 1 .. 5:
      rv.appendBlock RichBlock(runs: @[RichRun(text: "l", styles: {rsLink}, href: $i)])
    rv.setFocus()
    f.press(keyDown)
    f.press(keyDown)
    rv.maxBlocks = 4
    f.press(keyEnter)
    rv.maxBlocks = 1
    f.press(keyEnter)
    check hits == @["3", "5"]

  test "an onScroll handler may add blocks":
    rv.appendBlocks numbered(1, 50)
    var n = 0
    rv.onScroll = proc(s: Control) =
      if n < 3:
        inc n
        rv.appendBlock para("from the handler")
    rv.followEnd = true
    rv.scrollToEnd()
    while f.paintIfDirty(): discard
    check n == 3
    check rv.blockCount == 53
    check rv.scrollPosY == rv.maxScrollY

  test "adding to 10,000 blocks costs what one block costs":
    rv.followEnd = true
    rv.maxBlocks = 10_000
    rv.appendBlocks numbered(1, 10_000)
    let t0 = getMonoTime()
    for b in numbered(10_001, 10_200): rv.appendBlock b
    let per = float((getMonoTime() - t0).inMicroseconds) / 200 / 1000
    checkpoint "ms per block: " & $per
    echo "  append at 10,000 blocks: ", per, " ms"
    check per < 5                          # about 0.1; a full layout takes 90

suite "RichView selection":
  setup:
    Application.init()
    Application.forceScale = 0
    let f = newShown(300, 200)
    let rv = newRichView(f, 0, 0, 300, 200)
    var clip = "untouched"
    let red = hex"#ff0000"
    let oldSet = editClipboardSet
    editClipboardSet = proc(s: string) = clip = s
    var primary = ""
    let oldPrimary = editPrimarySet
    editPrimarySet = proc(s: string) = primary = s
    proc down(x, y: float32, shift: ShiftState = {}, clicks = 1) =
      f.feed(ekMouseDown, x, y, clicks = clicks, shift = shift)
    proc drag(x, y: float32) = f.feed(ekMouseMove, x, y, shift = {ssLeft})
    proc up(x, y: float32) = f.feed(ekMouseUp, x, y)
    proc at(p: TextPos): PointF =
      let r = rv.rectOfPos(p)
      pointF(r.x, r.y + r.h / 2)
  teardown:
    editClipboardSet = oldSet
    editPrimarySet = oldPrimary
    for f in openForms(): f.freeWindow()

  test "every position is where the mouse finds it":
    rv.width = 220
    layoutIfNeeded(f)
    rv.document = RichDocument(blocks: sampleDoc().blocks & @[
      RichBlock(hangIndent: 60, runs: @[RichRun(text: "a\tb c\n\nd  e é漢😀")]),
      RichBlock(), RichBlock(kind: rbCodeBlock, code: "x\n\n" & "long ".repeat(20))])
    for line in 0 ..< rv.lineTotal:
      let s = rv.lineText(line)
      var col = 0
      while col < s.len:
        # spaces dropped at a wrap have no place of their own
        if s[col] notin {' ', '\n', '\t'}:
          let r = rv.rectOfPos((line, col))
          check rv.textPosAt(r.x + 0.5, r.y + r.h / 2) == (line, col)
        col = nextBoundary(s, col)

  test "drag selects across blocks and copies plain text":
    rv.document = sampleDoc()
    var changes = 0
    rv.onSelectionChange = proc(s: Control) = inc changes
    let a = at((0, 8))
    let b = at((1, 12))
    down(a.x, a.y)
    check not rv.hasSelection
    drag(a.x + 2, a.y)                     # not a drag yet
    check not rv.hasSelection
    drag(b.x, b.y)
    up(b.x, b.y)
    check rv.selText == "Notes\nVisit NimVCL"
    check changes == 1
    check primary == rv.selText
    check clip == "untouched"
    let plain = f.shot().count(f.theme.selection, 0 .. 199)
    check plain > 200
    f.press('c'.key, {ssCtrl})
    check clip == rv.selText
    # backwards
    down(b.x, b.y)
    drag(a.x, a.y)
    up(a.x, a.y)
    check rv.selText == "Notes\nVisit NimVCL"
    down(a.x, a.y)                         # a click ends it
    up(a.x, a.y)
    check not rv.hasSelection
    check rv.selText == ""
    check f.shot().count(f.theme.selection, 0 .. 199) == 0

  test "dragging over a link does not open it, a click does":
    rv.document = sampleDoc()
    var hits = 0
    rv.onLinkClick = proc(s: Control, href: string) = inc hits
    let a = at((1, 7))
    let b = at((1, 11))
    down(a.x + 1, a.y)
    drag(b.x, b.y)
    up(b.x, b.y)
    check hits == 0
    check rv.hasSelection
    down(a.x + 1, a.y)
    up(a.x + 1, a.y)
    check hits == 1

  test "words, lines and Shift+click":
    rv.document = sampleDoc()
    var p = at((1, 18))
    down(p.x, p.y, {ssDouble}, 2)
    check rv.selText == "bold"
    p = at((1, 25))
    drag(p.x, p.y)                         # goes on by whole words
    up(p.x, p.y)
    check rv.selText == "bold, italic"
    p = at((0, 3))
    down(p.x, p.y, {ssDouble}, 2)
    up(p.x, p.y)
    down(p.x, p.y)
    up(p.x, p.y)
    check rv.selText == "Release Notes"
    f.moveTo(150, 190)
    p = at((0, 0))
    down(p.x + 20, p.y)
    up(p.x + 20, p.y)
    let e = at((0, 13))
    down(e.x, e.y, {ssShift})
    up(e.x, e.y)
    check rv.selEndPos == (0, 13)
    check rv.selStartPos.col > 0

  test "keyboard":
    rv.document = sampleDoc()
    rv.setFocus()
    f.press(keyRight, {ssShift})
    f.press(keyRight, {ssShift})
    check rv.selText == "Re"
    f.press(keyRight, {ssShift, ssCtrl})
    check rv.selText == "Release "
    f.press(keyLeft, {ssShift})
    check rv.selText == "Release"
    f.press(keyEnd, {ssShift})
    check rv.selText == "Release Notes"
    f.press(keyRight, {ssShift})
    f.press(keyRight, {ssShift})
    check rv.selText == "Release Notes\nV"
    f.press(keyUp, {ssShift})
    check rv.selEndPos.line == 0
    f.press(keyDown, {ssShift})
    check rv.selEndPos.line == 1
    f.press(keyEnd, {ssShift, ssCtrl})
    check rv.scrollPosY > rv.maxScrollY - 20   # up to the padding of the code box
    f.press('a'.key, {ssCtrl})
    check rv.selText.startsWith("Release Notes\nVisit NimVCL for bold")
    check rv.selText.endsWith("echo \"hi\"")
    check rv.editCommands() == {cmdCopy, cmdSelectAll}
    rv.runEditCommand(cmdCopy)
    check clip == rv.selText
    rv.clearSelection()
    clip = "untouched"
    f.press('c'.key, {ssCtrl})
    check clip == "untouched"

  test "dragging past the edge scrolls":
    rv.appendBlocks numbered(1, 60)
    let p = at((0, 0))
    down(p.x, p.y)
    drag(100, 260)
    let t0 = getMonoTime()
    while rv.scrollY < 60 and (getMonoTime() - t0).inMilliseconds < 3000:
      Application.processMessages(10)
    check rv.scrollY >= 60
    check rv.selEndPos.line > 3
    up(100, 260)
    let y = rv.scrollY
    Application.processMessages()
    check rv.scrollY == y

  test "the selection stays on its text when old blocks go":
    rv.appendBlocks numbered(1, 10)
    rv.select((4, 0), (5, 2))
    let s = rv.selText
    rv.maxBlocks = 8
    check rv.selStartPos == (2, 0)
    check rv.selText == s
    rv.maxBlocks = 5                       # half of it
    check rv.selText.startsWith("6 ") or rv.selStartPos == (0, 0)
    rv.appendBlocks numbered(1, 20)
    check not rv.hasSelection
    rv.select((0, 0), (99, 0))
    rv.document = sampleDoc()
    check not rv.hasSelection

  test "find marks and steps through the matches":
    rv.appendBlocks numbered(1, 40)
    rv.appendBlock para("a Needle and a needle")
    check rv.find("needle")
    check rv.selStartPos == (40, 2)
    check rv.scrollY > 0
    check rv.findNext()
    check rv.selStartPos == (40, 15)
    check rv.findNext()                    # round to the first
    check rv.selStartPos == (40, 2)
    f.press(keyF3)                         # not focused
    check rv.selStartPos == (40, 2)
    rv.setFocus()
    f.press(keyF3, {ssShift})
    check rv.selStartPos == (40, 15)
    check rv.find("NEEDLE", SearchOptions()) == false
    check not rv.hasSelection
    check rv.find("(", SearchOptions(regex: true)) == false
    check rv.find("^1\\d has", SearchOptions(regex: true))
    check rv.selText == "10 has"
    check rv.findNext(false)
    check rv.selText == "19 has"
    # the marks: a match apart from the selected one
    rv.document = RichDocument(blocks: @[para("aa bb aa")])
    let plain = f.shot().count(f.theme.surface, 0 .. 40)
    rv.find("aa")
    rv.clearSelection()
    check f.shot().count(f.theme.surface, 0 .. 40) < plain - 300
    rv.find("")
    check f.shot().count(f.theme.surface, 0 .. 40) == plain

  test "a FindBar drives the view":
    let bar = newFindBar(f)
    bar.textView = rv
    check bar.textView == rv
    rv.appendBlocks [para("one two"), para("two"), para("three")]
    bar.setFindText("two", report = true)
    check bar.status == "1 of 2"
    bar.findEdit.setFocus()
    f.press(keyEnter)
    check bar.status == "2 of 2"
    check rv.selStartPos == (1, 0)
    bar.setFindText("nothing", report = true)
    check bar.statusBad
    bar.setFindText("two", report = true)
    f.press(keyEscape)
    check not bar.visible
    check not rv.hasMatches
    check rv.focused
    bar.visible = true
    check bar.status == "2 of 2"           # goes on where the selection is
    let ed = newCodeEdit(f)                # another target takes the bar over
    bar.editor = ed
    check bar.textView == nil
    check not rv.hasMatches
    bar.textView = rv
    check bar.editor == nil
    rv.free()
    check bar.textView == nil
    bar.setFindText("x", report = true)

  test "inline images":
    let img = newImage(40, 20, red)
    rv.document = RichDocument(blocks: @[RichBlock(runs: @[
      RichRun(text: "before "), RichRun(text: ":smile:", image: img, imageHeight: 10),
      RichRun(text: " after")])])
    check f.shot().count(red, 0 .. 60) == 20 * 10
    rv.selectAll()
    check rv.selText == "before :smile: after"
    let r = rv.rectOfPos((0, 7))
    check rv.textPosAt(r.x + 2, r.y + 5) == (0, 7)
    check rv.textPosAt(r.x + 18, r.y + 5) == (0, 14)
    # its own size, and shrunk to the view
    rv.document = RichDocument(blocks: @[RichBlock(runs: @[RichRun(image: img)])])
    check f.shot().count(red, 0 .. 60) == 800
    let wide = newImage(1000, 100, red)
    var hits = 0
    rv.onLinkClick = proc(s: Control, href: string) = inc hits
    rv.document = RichDocument(blocks: @[RichBlock(runs: @[
      RichRun(image: wide, styles: {rsLink}, href: "x")])])
    rv.ensureLayout()
    check rv.contentH < 60
    f.click(250, 20)
    check hits == 1

  test "colour emoji":
    for s in ["😀", "👍🏽", "👨‍👩‍👧", "🇩🇪", "❤️", "1️⃣", "✨"]: check isEmoji(s)
    for s in ["a", "é", "漢", "❤", "😀\uFE0E", "→", "", "\xF0\x9F", "a\uFE0F", "xy\uFE0F"]: check not isEmoji(s)
    let text = "hi😀 there 👍🏽👍🏽 ❤️"
    rv.document = RichDocument(blocks: @[para(text)])
    var x = -1'f32                         # whole characters in order, one place each
    var i = 0
    while i < text.len:
      let r = rv.rectOfPos((0, i))
      check r.x > x
      check rv.textPosAt(r.x + 1, r.y + 5) == (0, i)
      x = r.x
      i = nextCluster(text, i)
    rv.selectAll()
    check rv.selText == text
    echo "  emoji font: ", emojiFont()
    if emojiFont().len > 0:                # not on every test machine
      let img = emojiImage("😀", 18)
      check img.height == 18
      check emojiImage("😀", 18) == img
      rv.clearSelection()
      proc yellow(): int =
        let shot = f.shot()
        result = 0
        for y in 0 .. 40:
          for x in 0 ..< 60:
            let p = shot.getPixel(x, y)
            if p.r > 200 and p.g > 150 and p.b < 120: inc result
      check yellow() > 40
      let font = emojiFont()
      setEmojiFont("")
      rv.document = rv.document
      check yellow() == 0
      setEmojiFont(font)

  test "handlers may use the view while blocks go":
    rv.setBounds(0, 0, 200, 100)
    for i in 1 .. 20: rv.appendBlock(para("line " & $i))
    rv.scrollToEnd()
    var calls = 0
    rv.onSelectionChange = proc(s: Control) =
      inc calls
      discard rv.textPosAt(20, 50)
      discard rv.rectOfPos(rv.selEndPos)
      discard rv.linkAt(20, 50)
      rv.scrollToEnd()
    rv.select((2, 0), (19, 3))
    rv.maxBlocks = 5
    var more: seq[RichBlock]
    for i in 1 .. 8: more.add para("new " & $i)
    rv.appendBlocks(more)
    check calls >= 3
    check rv.blockCount == 5
    # an error in `onScroll` does not stop the layout
    var fail = false
    rv.onScroll = proc(s: Control) =
      if fail: raise newException(ValueError, "in a handler")
    rv.maxBlocks = 0
    rv.followEnd = true
    rv.scrollToEnd()
    fail = true
    expect ValueError: rv.appendBlock(para("follows"))
    fail = false
    let was = rv.contentH
    for i in 1 .. 10: rv.appendBlock(para("after " & $i))
    check rv.contentH > was

  test "an image that only fits without the scroll bar settles":
    rv.setBounds(0, 0, 200, 200)
    var px = newSeq[uint8](4 * 40 * 40)
    for v in px.mitems: v = 255
    let img = imageFromRgba(40, 40, px)
    for h in 170 .. 200:
      let doc = RichDocument(blocks: @[RichBlock(kind: rbParagraph, runs: @[
        RichRun(image: scaledImage(img, 40), imageHeight: float32(h))])])
      rv.document = doc
      for i in 1 .. 4: discard f.paintIfDirty()
      checkpoint $h
      check not f.paintIfDirty()

  test "tabs and the hanging indent follow the width":
    rv.setBounds(0, 0, 400, 100)
    var b = para("12:00\tHi")
    b.hangIndent = 100
    rv.document = RichDocument(blocks: @[b])
    let left = rv.rectOfPos((0, 0)).x
    let tab = rv.rectOfPos((0, 5)).x
    let word = rv.rectOfPos((0, 6)).x
    check tab < word - 20 and tab > left
    check word - left == 100
    rv.width = 150
    let narrow = rv.rectOfPos((0, 6)).x - left
    check narrow < 100
    rv.width = 400
    check rv.rectOfPos((0, 6)).x - left == 100
    rv.width = 150
    check rv.rectOfPos((0, 6)).x - left == narrow

  test "a trimmed log keeps its place for the keyboard":
    rv.setBounds(0, 0, 200, 100)
    rv.maxBlocks = 20
    rv.followEnd = true
    for i in 1 .. 40: rv.appendBlock(para("line " & $i))
    rv.setFocus()
    let y = rv.scrollY
    check y > 0
    f.press(keyDown, {ssShift})
    check rv.scrollY >= y - 1
    # emptied while scrolled up, it follows again
    rv.scrollY = 0
    rv.clear()
    for i in 1 .. 20: rv.appendBlock(para("line " & $i))
    check rv.scrollY > 0
    check rv.scrollPosY >= rv.maxScrollY - 1

  test "links after a change, before the next paint":
    rv.setBounds(0, 0, 300, 100)
    let link = RichBlock(kind: rbParagraph, runs: @[
      RichRun(text: "a long link", styles: {rsLink}, href: "u")])
    rv.document = RichDocument(blocks: @[link])
    check rv.linkAt(20, 20) == "u"
    var hovers: seq[string]
    rv.onLinkHover = proc(s: Control, href: string) = hovers.add href
    f.moveTo(20, 20)
    check rv.cursor == crHand
    rv.clear()
    check rv.cursor == crDefault
    check hovers == @["u", ""]

  test "dropped lines take a lone caret with them":
    var doc = RichDocument()
    for i in 1 .. 5:
      doc.blocks.add RichBlock(kind: rbParagraph, runs: @[RichRun(text: "a match " & $i)])
    rv.document = doc
    down(30, 45)
    f.feed(ekMouseUp, 30, 45)
    check rv.selStartPos.line in 1 .. 3
    rv.maxBlocks = 1                       # drops the four first blocks
    check rv.selStartPos == (0, 0)
