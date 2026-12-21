## Action link sync (Button images/imageIndex, RadioButton/ToggleSwitch checked,
## preserving user overrides across partial updates & reload), plus ImageControl
## images + imageIndex with fallback to picture. Headless (offscreen SDL).

import std/[unittest, os]
import sdl3 except Color, Cursor
import nimvcl

proc ev(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, k = Key(0),
        shift: ShiftState = {}): PlatformEvent =
  PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y, key: k, shift: shift,
                button: mbLeft, clicks: 1)

proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(f.ev(ekKeyDown, k = k, shift = shift))
  Application.dispatch(f.ev(ekKeyUp, k = k, shift = shift))

proc clickAt(f: Form, p: PointF) =
  let s = f.win.scale
  for k in [ekMouseMove, ekMouseDown, ekMouseUp]:
    Application.dispatch(f.ev(k, p.x * s, p.y * s))

proc click(f: Form, c: Control) =
  discard f.paintIfDirty()
  f.clickAt(c.clientToForm(pointF(c.width / 2, c.height / 2)))

proc shot(f: Form): tuple[w, h: int, px: seq[byte]] =
  let path = getTempDir() / "nimvcl_tactionlinks.bmp"
  doAssert f.screenshot(path)
  let raw = sdl3.loadBMP(path.cstring)
  doAssert raw != nil
  let s = convertSurface(raw, PIXELFORMAT_RGBA32)
  destroySurface raw
  result.w = s.w
  result.h = s.h
  result.px = newSeq[byte](s.pitch * s.h)
  copyMem(addr result.px[0], s.pixels, result.px.len)
  destroySurface s
  removeFile path

proc rgbAt(img: tuple[w, h: int, px: seq[byte]], x, y: int): tuple[r, g, b: byte] =
  let o = (y * img.w + x) * 4
  (img.px[o], img.px[o + 1], img.px[o + 2])

proc isRed(img: tuple[w, h: int, px: seq[byte]], x, y: int): bool =
  let c = img.rgbAt(x, y)
  c.r > 200 and c.g < 60 and c.b < 60

proc isGreen(img: tuple[w, h: int, px: seq[byte]], x, y: int): bool =
  let c = img.rgbAt(x, y)
  c.r < 60 and c.g > 180 and c.b < 60

proc isBlue(img: tuple[w, h: int, px: seq[byte]], x, y: int): bool =
  let c = img.rgbAt(x, y)
  c.r < 60 and c.g < 60 and c.b > 200

proc solid(w, h: int, col: Color): Image = newImage(w, h, col)

suite "action links: Button images and imageIndex":
  setup:
    Application.init()
    Application.forceScale = 0
    Application.theme = themeLight()
  teardown:
    for f in openForms(): f.freeWindow()

  test "Button adopts ActionList.images, mirrors imageIndex, and clears adopted list on unlink":
    let f = newForm(nil, 400, 240)
    f.show()
    let il1 = newImageList(16, 16)
    il1.add solid(16, 16, rgb(0, 0, 0))
    il1.add solid(16, 16, rgb(255, 0, 0))
    let il2 = newImageList(16, 16)
    il2.add solid(16, 16, rgb(0, 0, 255))
    let acts = newActionList(f)
    let a = newAction(acts, "&Save")
    a.imageIndex = 1
    let btn = newButton(f, "", 20, 20, 80, 32)
    btn.action = a
    check btn.images == nil and btn.imageIndex == 1
    check not btn.hasAdoptedImages

    acts.images = il1
    check btn.images == il1 and btn.imageIndex == 1
    check btn.hasAdoptedImages
    check il1.listenerCount == 1

    acts.images = il2
    check btn.images == il2 and btn.hasAdoptedImages
    check il1.listenerCount == 0 and il2.listenerCount == 1

    a.imageIndex = 0
    check btn.imageIndex == 0
    a.imageIndex = -1
    check btn.imageIndex == -1

    acts.images = nil
    check btn.images == nil and not btn.hasAdoptedImages
    check il2.listenerCount == 0

    acts.images = il1
    check btn.images == il1 and btn.hasAdoptedImages

    # unlinking drops the adopted list and its listener
    btn.action = nil
    check btn.images == nil and not btn.hasAdoptedImages
    check il1.listenerCount == 0

  test "Button renders adopted ActionList icon and fades it when action is disabled":
    let f = newForm(nil, 320, 200)
    f.show()
    let il = newImageList(16, 16)
    il.add solid(16, 16, rgb(255, 0, 0))
    let acts = newActionList(f)
    acts.images = il
    let a = newAction(acts, "")
    a.imageIndex = 0
    let btn = newButton(f, "", 20, 20, 48, 32)
    btn.action = a
    discard f.paintIfDirty()
    let c = btn.clientToForm(pointF(btn.width / 2, btn.height / 2))
    let s = f.win.scale
    check f.shot().isRed(int(c.x * s), int(c.y * s))
    a.enabled = false
    discard f.paintIfDirty()
    check not f.shot().isRed(int(c.x * s), int(c.y * s))

  test "standalone Action added to or moved between ActionLists updates Button.images":
    let f = newForm(nil, 320, 200)
    let il1 = newImageList(16, 16)
    let il2 = newImageList(16, 16)
    let a = newAction(f, "Go")
    a.imageIndex = 2
    let btn = newButton(f, "x")
    btn.action = a
    check btn.images == nil and btn.imageIndex == 2

    let acts1 = newActionList(f)
    acts1.images = il1
    acts1.add a
    check btn.images == il1 and btn.hasAdoptedImages

    let acts2 = newActionList(f)
    acts2.images = il2
    acts2.add a
    check btn.images == il2 and btn.hasAdoptedImages
    check il1.listenerCount == 0 and il2.listenerCount == 1

    # re-linking button to another action resets adopted images and imageIndex
    let a2 = newAction(acts1, "Other")
    btn.action = a2
    check btn.images == il1 and btn.imageIndex == -1
    check il2.listenerCount == 0 and il1.listenerCount == 1

  test "user-assigned Button.images and custom icon on text-only action are preserved":
    let f = newForm(nil, 320, 200)
    let ilMain = newImageList(16, 16)
    let ilOther = newImageList(16, 16)
    let ilCustom = newImageList(24, 24)
    let acts = newActionList(f)
    acts.images = ilMain

    # custom images set BEFORE link
    let a = newAction(acts, "&Save")
    a.imageIndex = 1
    let btn1 = newButton(f, "")
    btn1.images = ilCustom
    btn1.action = a
    check btn1.images == ilCustom and not btn1.hasAdoptedImages
    check btn1.imageIndex == 1
    acts.images = ilOther
    check btn1.images == ilCustom
    btn1.action = nil
    check btn1.images == ilCustom

    # custom images set AFTER link
    let btn2 = newButton(f, "")
    btn2.action = a
    check btn2.images == ilOther and btn2.hasAdoptedImages
    btn2.images = ilCustom
    check not btn2.hasAdoptedImages
    acts.images = ilMain
    check btn2.images == ilCustom
    btn2.action = nil
    check btn2.images == ilCustom

    # explicitly clearing images to nil after adopting is also preserved
    let btn3 = newButton(f, "")
    btn3.action = a
    check btn3.images == ilMain
    btn3.images = nil
    check not btn3.hasAdoptedImages
    acts.images = ilOther
    check btn3.images == nil
    acts.images = ilMain
    check btn3.images == nil

    # text-only standalone action does not wipe a button's custom icon
    let textOnly = newAction(f, "Run")
    let btn4 = newButton(f, "")
    btn4.images = ilCustom
    btn4.imageIndex = 4
    btn4.action = textOnly
    check btn4.images == ilCustom and btn4.imageIndex == 4

suite "action links: RadioButton and ToggleSwitch":
  setup:
    Application.init()
    Application.forceScale = 0
    Application.theme = themeLight()
  teardown:
    for f in openForms(): f.freeWindow()

  test "RadioButton syncs checked both ways with grouped actions, menus and tool buttons":
    let f = newForm(nil, 420, 260)
    f.show()
    let acts = newActionList(f)
    let bar = newToolBar(f)
    let mm = newMainMenu(f)
    let view = mm.addItem("&View")

    var log: seq[string]
    let aLeft = newAction(acts, "&Left", proc(s: Action) = log.add "L:" & $s.checked)
    let aRight = newAction(acts, "&Right", proc(s: Action) = log.add "R:" & $s.checked)
    aLeft.groupIndex = 1
    aRight.groupIndex = 1
    aLeft.checked = true

    let rbLeft = newRadioButton(f, "x", false, 16, 60, 120, 24)
    let rbRight = newRadioButton(f, "x", false, 16, 92, 120, 24)
    let tbLeft = newToolButton(bar, "x")
    let tbRight = newToolButton(bar, "x")
    let miLeft = view.addItem("x")
    let miRight = view.addItem("x")

    rbLeft.action = aLeft; rbRight.action = aRight
    tbLeft.action = aLeft; tbRight.action = aRight
    miLeft.action = aLeft; miRight.action = aRight

    check rbLeft.caption == "&Left" and rbRight.caption == "&Right"
    check rbLeft.checked and not rbRight.checked
    check tbLeft.down and not tbRight.down
    check miLeft.checked and not miRight.checked

    # clicking rbRight switches the group across every client
    f.click(rbRight)
    check aRight.checked and not aLeft.checked
    check rbRight.checked and not rbLeft.checked
    check tbRight.down and not tbLeft.down
    check miRight.checked and not miLeft.checked
    check log == @["R:true"]

    # keyboard arrow navigation on focused RadioButton also runs the linked action
    rbRight.setFocus()
    f.tap(keyUp)
    check aLeft.checked and not aRight.checked
    check rbLeft.checked and not rbRight.checked
    check tbLeft.down and not tbRight.down
    check log == @["R:true", "L:true"]

    # changing action programmatically updates RadioButtons
    aRight.checked = true
    check rbRight.checked and not rbLeft.checked

  test "RadioButtons in separate containers stay mutually exclusive via grouped actions":
    let f = newForm(nil, 400, 240)
    f.show()
    let acts = newActionList(f)
    let a1 = newAction(acts, "One"); a1.groupIndex = 2; a1.checked = true
    let a2 = newAction(acts, "Two"); a2.groupIndex = 2
    let p1 = newPanel(f, "", 10, 10, 160, 60)
    let p2 = newPanel(f, "", 10, 80, 160, 60)
    let r1 = newRadioButton(p1, "", false, 8, 8, 100, 24)
    let r2 = newRadioButton(p2, "", false, 8, 8, 100, 24)
    r1.action = a1
    r2.action = a2
    check r1.checked and not r2.checked
    f.click(r2)
    check a2.checked and not a1.checked
    check r2.checked and not r1.checked

  test "RadioButton with standalone action syncs checked and reverts when unhandled":
    let f = newForm(nil, 360, 200)
    f.show()
    let a = newAction(f, "Standalone")
    let rb = newRadioButton(f, "", false, 16, 16, 140, 24)
    rb.action = a
    # unhandled ungrouped action reverts the check
    f.click(rb)
    check not a.checked and not rb.checked

    var ran = 0
    a.onExecute = proc(s: Action) = inc ran
    f.click(rb)
    check ran == 1 and a.checked and rb.checked
    a.checked = false
    check not rb.checked

  test "ToggleSwitch syncs checked both ways with CheckBox, ToolButton and MenuItem":
    let f = newForm(nil, 420, 260)
    f.show()
    let acts = newActionList(f)
    let bar = newToolBar(f)
    let mm = newMainMenu(f)
    let opts = mm.addItem("&Options")

    let a = newAction(acts, "&Word wrap")
    a.autoCheck = true
    a.hint = "Wrap long lines"
    var seen: seq[bool]
    a.onExecute = proc(s: Action) = seen.add s.checked

    let ts = newToggleSwitch(f, "x", false, 16, 60, 160, 28)
    let cb = newCheckBox(f, "x", false, 16, 100, 160, 24)
    let tb = newToolButton(bar, "x")
    let mi = opts.addItem("x")
    ts.action = a; cb.action = a; tb.action = a; mi.action = a

    check ts.caption == "&Word wrap" and ts.hint == "Wrap long lines"
    check not ts.checked

    f.click(ts)
    check a.checked and ts.checked and cb.checked and tb.down and mi.checked
    check seen == @[true]

    f.click(ts)
    check not a.checked and not ts.checked and not cb.checked and not tb.down and not mi.checked
    check seen == @[true, false]

    a.checked = true
    check ts.checked and cb.checked and tb.down and mi.checked

    a.enabled = false
    check not ts.enabled
    f.click(ts)
    check a.checked and ts.checked and seen == @[true, false]

  test "ToggleSwitch reverts when unhandled, stays checked in a group, and handles unlink mid-click":
    let f = newForm(nil, 360, 240)
    f.show()
    let acts = newActionList(f)

    # unhandled standalone action reverts ToggleSwitch
    let standalone = newAction(f, "Unwired")
    standalone.autoCheck = true
    let ts1 = newToggleSwitch(f, "", false, 16, 16, 140, 28)
    ts1.action = standalone
    f.click(ts1)
    check not standalone.checked and not ts1.checked

    # grouped action never unchecks itself on second click
    let g1 = newAction(acts, "G1"); g1.groupIndex = 3
    let g2 = newAction(acts, "G2"); g2.groupIndex = 3
    let ts2 = newToggleSwitch(f, "", false, 16, 60, 140, 28)
    ts2.action = g1
    f.click(ts2)
    check g1.checked and ts2.checked
    f.click(ts2)
    check g1.checked and ts2.checked
    g2.checked = true
    check not g1.checked and not ts2.checked

    # unlinking during onExecute does not crash
    let a = newAction(acts, "SelfUnlink")
    a.autoCheck = true
    let ts3 = newToggleSwitch(f, "", false, 16, 104, 140, 28)
    ts3.action = a
    acts.onExecute = proc(act: Action, handled: var bool) =
      ts3.action = nil
      handled = false
    f.click(ts3)
    check ts3.action == nil and not a.checked

suite "action links: preserve user overrides on reload and partial updates":
  setup:
    Application.init()
    Application.forceScale = 0
    Application.theme = themeLight()
  teardown:
    for f in openForms(): f.freeWindow()

  test "unrelated action changes and check clicks preserve client overrides":
    let f = newForm(nil, 440, 280)
    f.show()
    let ilMain = newImageList(16, 16)
    let ilNext = newImageList(16, 16)
    let ilCustom = newImageList(24, 24)
    let acts = newActionList(f)
    acts.images = ilMain
    let a = newAction(acts, "&Save", proc(s: Action) = discard)
    a.hint = "Save document"
    a.imageIndex = 1
    a.autoCheck = true
    a.checked = true

    # Simulated reload sequence: action populated -> client linked -> user overrides applied
    let btn = newButton(f, "", 16, 16, 140, 32)
    btn.action = a
    btn.caption = "Save Now"
    btn.hint = "Custom hint"
    btn.enabled = false
    btn.images = ilCustom
    btn.imageIndex = 5

    let ts = newToggleSwitch(f, "", false, 16, 60, 160, 28)
    ts.action = a
    ts.caption = "Custom Toggle"
    ts.hint = "Toggle hint"

    let rb = newRadioButton(f, "", false, 16, 100, 160, 24)
    rb.action = a
    rb.caption = "Custom Radio"
    rb.checked = false

    let bar = newToolBar(f)
    let tb = newToolButton(bar, "")
    tb.action = a
    tb.caption = "Custom TB"
    tb.imageIndex = 7

    let mm = newMainMenu(f)
    let mi = mm.addItem("File").addItem("")
    mi.action = a
    mi.caption = "Custom Menu"

    # Re-assigning the same action is a no-op and preserves overrides
    btn.action = a
    mi.action = a
    check btn.caption == "Save Now" and mi.caption == "Custom Menu"

    # Changing unrelated action properties preserves overrides
    a.visible = false
    check not btn.visible and not ts.visible and not rb.visible and not tb.visible and not mi.visible
    check btn.caption == "Save Now" and btn.hint == "Custom hint" and not btn.enabled
    check btn.images == ilCustom and btn.imageIndex == 5
    check ts.caption == "Custom Toggle" and ts.hint == "Toggle hint" and ts.checked
    check rb.caption == "Custom Radio" and not rb.checked
    check tb.caption == "Custom TB" and tb.imageIndex == 7
    check mi.caption == "Custom Menu"

    a.visible = true
    acts.images = ilNext
    check btn.images == ilCustom and btn.imageIndex == 5 and btn.caption == "Save Now"

    a.secondaryShortcuts = @[shortcut("F9")]
    check btn.caption == "Save Now" and btn.imageIndex == 5 and mi.caption == "Custom Menu"

    # Clicking ToggleSwitch resyncs checked only, not overridden caption/hint
    f.click(ts)
    check not a.checked and not ts.checked
    check ts.caption == "Custom Toggle" and ts.hint == "Toggle hint"
    check btn.caption == "Save Now" and btn.hint == "Custom hint" and btn.imageIndex == 5

    # Changing the overridden property itself on the action still updates clients
    a.caption = "Action Wins"
    check btn.caption == "Action Wins" and ts.caption == "Action Wins"
    check btn.hint == "Custom hint" and btn.imageIndex == 5

  test "reverse load order (Button linked before ActionList.images) preserves Button.images override":
    let f = newForm(nil, 360, 200)
    let ilMain = newImageList(16, 16)
    let ilCustom = newImageList(24, 24)
    let acts = newActionList(f)
    let a = newAction(acts, "&Open")

    let btnCustom = newButton(f, "")
    let btnSynced = newButton(f, "")
    btnCustom.action = a
    btnCustom.images = ilCustom
    btnSynced.action = a

    acts.images = ilMain
    check btnCustom.images == ilCustom and not btnCustom.hasAdoptedImages
    check btnSynced.images == ilMain and btnSynced.hasAdoptedImages

suite "ImageControl images and imageIndex fallback to picture":
  setup:
    Application.init()
    Application.forceScale = 0
    Application.theme = themeLight()
  teardown:
    for f in openForms(): f.freeWindow()

  test "defaults and imageIndex clamping":
    let ic = newImageControl(nil)
    check ic.images == nil and ic.imageIndex == -1 and ic.picture == nil
    check ic.drawRect == rectF(0, 0, 0, 0)
    ic.imageIndex = -5
    check ic.imageIndex == -1

  test "images + imageIndex renders over picture, and falls back to picture when unset or out of range":
    let f = newForm(nil, 300, 200)
    f.show()
    let red = solid(24, 24, rgb(255, 0, 0))
    let blue = solid(24, 24, rgb(0, 0, 255))
    let green = solid(24, 24, rgb(0, 220, 0))
    let il = newImageList(24, 24)
    il.add red
    il.add green

    let ic = newImageControl(f, blue, 10, 10, 40, 40)
    ic.stretch = true
    let pt = ic.clientToForm(pointF(20, 20))
    let s = f.win.scale
    let px = int(pt.x * s)
    let py = int(pt.y * s)

    # picture only
    discard f.paintIfDirty()
    check f.shot().isBlue(px, py)

    # images assigned with imageIndex == -1: still falls back to picture
    ic.images = il
    discard f.paintIfDirty()
    check f.shot().isBlue(px, py)

    # valid imageIndex wins over picture
    ic.imageIndex = 0
    discard f.paintIfDirty()
    check f.shot().isRed(px, py)

    # changing imageIndex switches icon
    ic.imageIndex = 1
    discard f.paintIfDirty()
    check f.shot().isGreen(px, py)

    # out-of-range imageIndex falls back to picture
    ic.imageIndex = 5
    discard f.paintIfDirty()
    check f.shot().isBlue(px, py)

    # mutating the ImageList repaints automatically
    ic.imageIndex = 0
    il[0] = green
    discard f.paintIfDirty()
    check f.shot().isGreen(px, py)

    # clearing ImageList falls back to picture
    il.clear()
    discard f.paintIfDirty()
    check f.shot().isBlue(px, py)

    # adding back to ImageList switches from fallback picture to the new icon
    il.add red
    discard f.paintIfDirty()
    check f.shot().isRed(px, py)

    # clearing images falls back to picture
    ic.images = nil
    discard f.paintIfDirty()
    check f.shot().isBlue(px, py)
    check il.listenerCount == 0

  test "drawRect, preferredSize and autoSize use ImageList logical size and fall back to picture size":
    let f = newForm(nil, 300, 200)
    let pic = solid(50, 30, rgb(0, 0, 255))
    let il = newImageList(20, 16)
    il.add solid(40, 32, rgb(255, 0, 0))   # 2x HiDPI pixel image in a 20x16 logical list

    let ic = newImageControl(f, pic, 0, 0, 100, 80)
    check ic.preferredSize == sizeF(50, 30)
    check ic.drawRect == rectF(0, 0, 50, 30)

    ic.images = il
    ic.imageIndex = 0
    check ic.preferredSize == sizeF(20, 16)
    check ic.drawRect == rectF(0, 0, 20, 16)

    ic.center = true
    check ic.drawRect == rectF(40, 32, 20, 16)

    # changing ImageList dimensions updates preferredSize and autoSize
    ic.autoSize = true
    il.width = 32
    il.height = 24
    check ic.preferredSize == sizeF(32, 24)

    # fallback to picture restores picture dimensions
    ic.imageIndex = -1
    check ic.preferredSize == sizeF(50, 30)

    # Control.free detaches ImageList listener
    check il.listenerCount == 1
    ic.free()
    check il.listenerCount == 0
