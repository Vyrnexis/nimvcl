import std/[assertions, strutils]
import nimvcl
import nimvcl/graphics/context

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
