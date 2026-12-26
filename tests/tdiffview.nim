import std/[assertions, monotimes, strutils, times]
from sdl3 import renderReadPixels, convertSurface, destroySurface, PIXELFORMAT_RGBA32
import nimvcl
import nimvcl/graphics/context
import nimvcl/controls/highlight

let f = newForm(nil, 720, 320)
f.show()
let v = newDiffView(f, 0, 0, 720, 320)
v.setFocus()

proc key(k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))
proc click(x: float32) =
  for kind in [ekMouseDown, ekMouseUp]:
    Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id,
      x: x, y: 18, button: mbLeft, clicks: 1))

block identical:
  v.setTexts("same", "same")
  key(keyF7)
  doAssert v.changeCount == 0 and v.currentChange == 0
  discard f.paintIfDirty()

block navigate:
  let common = repeat("  echo 1\n", 80)
  let a = "proc old() =\n" & common & "  discard"
  let b = "proc new() =\n\t# " & repeat("é", 200) & "\n" & common & "  echo 2"
  v.setTexts(a, b, "HEAD", "Editor", newNimHighlighter())
  discard f.paintIfDirty()
  doAssert v.leftCaption == "HEAD" and v.rightCaption == "Editor"
  doAssert v.changeCount == 2 and v.currentChange == 1
  doAssert v.comparison.rows[1].left == -1
  doAssert v.maxScrollX > 0 and v.maxScrollY > 0
  key(keyF7)
  doAssert v.currentChange == 2 and v.scrollPosY == v.maxScrollY
  key(keyF7, {ssShift})
  doAssert v.currentChange == 1 and v.scrollPosY == 0
  click(50)
  doAssert v.currentChange == 2
  key(keyF7)
  doAssert v.currentChange == 1
  click(210)
  doAssert v.currentChange == 2
  click(50)
  for x in [100'f32, 500'f32]:
    v.scrollTo(0, 0)
    Application.dispatch(PlatformEvent(kind: ekMouseWheel, windowId: f.win.id,
      x: x, y: 140, dy: -1, dx: -2))
    doAssert v.scrollPosX > 0 and v.scrollPosY > 0
  v.scrollTo(v.maxScrollX, 0)
  setTheme(themeDark())
  v.invalidate()
  discard f.paintIfDirty()
  v.setFocus()
  Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: "x"))
  doAssert v.comparison.right[0] == "proc new() ="
  v.setTexts("", "")
  doAssert v.scrollPosX == 0 and v.scrollPosY == 0 and v.currentChange == 0

block selection:
  proc mouse(kind: EventKind, x, y: float32, shift: ShiftState = {}) =
    Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                       button: mbLeft, clicks: 1, shift: shift))
  proc drag(x1, y1, x2, y2: float32) =
    mouse(ekMouseDown, x1, y1)
    mouse(ekMouseMove, x2, y2, {ssLeft})
    mouse(ekMouseUp, x2, y2)
  var clip = ""
  editClipboardSet = proc(s: string) = clip = s
  v.setTexts("one\ntwo\nfour\nfive", "one\ntwo\nthree\n\tfour\nfive")
  discard f.paintIfDirty()
  # the row of "three" is filler at the left: the copy has no hole in it
  drag(v.textArea.x + 1, 70, 350, 315)
  doAssert v.selText == "one\ntwo\nfour\nfive", v.selText
  key('c'.key, {ssCtrl})
  doAssert clip == v.selText
  discard f.paintIfDirty()
  # the other half has its own text; a tab counts as its cells
  mouse(ekMouseDown, 700, 70)
  mouse(ekMouseUp, 700, 70)
  doAssert not v.hasSelection
  let a = v.rectOfPos((2, 0))
  let b = v.rectOfPos((3, 3))
  doAssert a.x > 360 and b.x > a.x + 40
  drag(a.x, a.y + 4, b.x, b.y + 4)
  doAssert v.selText == "three\n\tfo", v.selText
  key(keyRight, {ssShift})
  doAssert v.selText == "three\n\tfou"
  doAssert v.scrollPosX == 0
  key('a'.key, {ssCtrl})
  doAssert v.selText == "one\ntwo\nthree\n\tfour\nfive"
  for line in 0 ..< v.lineTotal:
    for col in 0 .. v.lineText(line).len:
      let r = v.rectOfPos((line, col))
      doAssert v.textPosAt(r.x + 0.5, r.y + 2) == (line, col)
  doAssert v.find("FOUR") and v.selText == "four"
  discard f.paintIfDirty()
  v.find("")
  # a long line, scrolled
  v.setTexts("", "é\t".repeat(4000))
  doAssert not v.hasSelection
  mouse(ekMouseDown, 700, 70)
  mouse(ekMouseUp, 700, 70)
  key(keyEnd, {ssShift})
  doAssert v.scrollPosX > 1000
  discard f.paintIfDirty()
  let last = v.rectOfPos((0, v.lineText(0).len))
  doAssert last.x <= 720 and last.x > 600, $last
  v.setTexts("", "")
  key('a'.key, {ssCtrl})
  discard f.paintIfDirty()
  doAssert v.selText == ""

block initialLayout:
  let window = newForm(nil, 800, 480)
  let view = newDiffView(window)
  view.setTexts(repeat("x\n", 17) & "abc\0old", repeat("x\n", 17) & "abc\0new")
  window.show()
  window.syncMetrics()
  discard window.paintIfDirty()
  if view.vScrollBar.visible:
    doAssert view.vScrollBar.boundsRect.x > 0
  let ctx = view.renderCtx
  let advance = ctx.measureWidthDevice(repeat("M", 64), view.theme.monoFont) / 64 / ctx.scale
  doAssert abs(view.scrollLineSize.w / 2 - advance) < 0.001
  view.setTexts(repeat("x\n", 100), "")
  doAssert view.vScrollBar.largeChange <= view.viewport.h - 66
  window.close()

block longLine:
  let prefix = repeat("ééé\t", 300_000)
  let tail = "# " & repeat("ééé\t", 32)
  proc endPixels(prefix: string, limit: int): seq[byte] =
    let base = prefix & tail
    var data = lineDiff(base & "old", base & "new")
    # Automatic word diffs skip huge lines. Supply identical end spans.
    data.rows[0].leftSpans = @[(base.len, base.len + 3)]
    data.rows[0].rightSpans = data.rows[0].leftSpans
    let lexer = newNimHighlighter()
    lexer.maxLineBytes = limit
    v.setComparison(move(data), lexer = lexer)
    discard f.paintIfDirty()
    let start = getMonoTime()
    for fraction in [0.5, 1.0]:
      v.scrollTo(v.maxScrollX * fraction, 0)
      doAssert f.paintIfDirty()
    doAssert (getMonoTime() - start).inMilliseconds < 200
    doAssert v.scrollPosX == v.maxScrollX and v.maxScrollX > 0
    # Compare the painted row in both panes, excluding the scroll bars.
    f.ui.invalidateAll()
    f.ui.paintFrame(clear = true, present = false)
    let raw = renderReadPixels(f.win.renderer, nil)
    doAssert raw != nil
    defer: destroySurface(raw)
    let surf = convertSurface(raw, PIXELFORMAT_RGBA32)
    doAssert surf != nil
    defer: destroySurface(surf)
    let scale = v.renderCtx.scale
    let width = int(v.viewport.w * scale) * 4
    for y in int(66 * scale) ..< int((66 + v.scrollLineSize.h) * scale):
      let pos = result.len
      result.setLen(pos + width)
      copyMem(addr result[pos], addr surf.pixels[y * surf.pitch], width)
  # Compare like styling. The short reference must also use plain text
  # when the guard skips syntax highlighting on the long line.
  doAssert endPixels(prefix, DefaultMaxLexLineBytes) == endPixels("", 1)
  doAssert endPixels(prefix, 0) == endPixels("", 0)

block selectAcrossFiller:
  # twelve filler rows on the left; Shift with an arrow key gets past them
  let f = newForm(width = 500, height = 400)
  defer: f.free()
  f.show()
  let v = newDiffView(f, 0, 0, 500, 400)
  var added = "first line\n"
  for i in 1 .. 12: added.add "added " & $i & "\n"
  v.setTexts("first line\nsecond line", added & "second line")
  let bar = newFindBar(f)
  bar.textView = v
  bar.findEdit.text = "first"
  v.find("first")
  doAssert v.selStartPos == (0, 0) and v.selEndPos == (0, 5)
  v.setFocus()
  var key = keyDown
  v.doKeyDown(key, {ssShift})
  doAssert v.selEndPos == (1, 5), $v.selEndPos
  key = keyUp
  v.doKeyDown(key, {ssShift})
  doAssert v.selEndPos == (0, 5), $v.selEndPos
  # the counter is about the half that is in use
  v.setTexts("abc abc", "xyz")
  v.find("abc")
  doAssert bar.status == "1 of 2", bar.status
  let p = v.rectOfPos((0, 1))
  v.doMouseDown(mbLeft, {ssLeft}, 400, p.y + 3)
  v.doMouseUp(mbLeft, {}, 400, p.y + 3)
  doAssert bar.status == "No results", bar.status
