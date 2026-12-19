## ColorPicker and ColorDialog headless tests (offscreen SDL3).

import std/unittest
import nimvcl

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id,
                                     key: k, shift: shift))

proc click(f: Form, c: Control, rx, ry: float32) =
  let o = c.formOrigin
  for kind in [ekMouseDown, ekMouseUp]:
    Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id,
      x: o.x + rx, y: o.y + ry, button: mbLeft, clicks: 1))

template whileModal(body: untyped) =
  Application.queue(proc() {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let dlg {.inject.} = modalForm()
      body)

var savedReraise: bool

suite "ColorPicker":
  setup:
    Application.init()
    Application.forceScale = 0
    setTheme(themeLight())
    savedReraise = Application.reraiseDefects
    Application.reraiseDefects = true     # a failed assertion in a dialog handler must fail the test
  teardown:
    Application.reraiseDefects = savedReraise
    for f in openForms(): f.freeWindow()

  test "initialises hex, RGBA channels, and preserves alpha":
    let f = newForm(nil, 420, 300)
    let initCol = rgba(0x12, 0x34, 0x56, 0x80)
    let p = newColorPicker(f, initCol, 10, 10)
    check p.selectedColor == initCol
    check p.initialColor == initCol
    check p.valid
    check p.validationError == ""
    check p.hexEdit.text == "#12345680"
    check p.rSpin.value == 0x12
    check p.gSpin.value == 0x34
    check p.bSpin.value == 0x56
    check p.aSpin.value == 0x80

    # Changing R preserves G, B, and alpha
    var changes = 0
    p.onChange = proc(s: Control) = inc changes
    p.rSpin.value = 0xab
    check p.selectedColor == rgba(0xab, 0x34, 0x56, 0x80)
    check p.hexEdit.text == "#ab345680"
    check changes == 1

    # Changing alpha updates hex and color
    p.aSpin.value = 255
    check p.selectedColor == rgb(0xab, 0x34, 0x56)
    check p.hexEdit.text == "#ab3456"
    check changes == 2

  test "hex input parsing, validation, and recovery":
    let f = newForm(nil, 420, 300)
    let p = newColorPicker(f, hex"#112233", 10, 10)

    # Short #rgb
    p.hexEdit.text = "#f0a"
    check p.valid
    check p.selectedColor == rgb(0xff, 0x00, 0xaa)

    # Short #rgba without leading '#'
    p.hexEdit.text = "1238"
    check p.valid
    check p.selectedColor == rgba(0x11, 0x22, 0x33, 0x88)
    check p.aSpin.value == 0x88

    # Invalid input keeps last valid color and reports error
    p.hexEdit.text = "#zzzzzz"
    check not p.valid
    check p.validationError.len > 0
    check p.errorLbl.caption == p.validationError
    check p.selectedColor == rgba(0x11, 0x22, 0x33, 0x88)
    check not p.validate()

    # Typing valid #rrggbbaa clears error
    p.hexEdit.text = "#336699cc"
    check p.valid
    check p.validationError == ""
    check p.errorLbl.caption == ""
    check p.selectedColor == rgba(0x33, 0x66, 0x99, 0xcc)

  test "typing RGB keeps hidden alpha and rejects a duplicate prefix":
    let f = newForm(nil, 420, 300)
    let p = newColorPicker(f, rgba(10, 20, 30, 127), 10, 10)
    p.showAlpha = false
    f.show()
    p.hexEdit.setFocus()
    p.hexEdit.selectAll()
    for ch in "#123456":
      Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: f.win.id, text: $ch))
    check p.validate()
    check p.selectedColor == rgba(0x12, 0x34, 0x56, 127)
    p.hexEdit.text = "##abc"
    check not p.validate()
    check p.selectedColor == rgba(0x12, 0x34, 0x56, 127)

  test "presets preserve translucency and lift transparent alpha":
    let f = newForm(nil, 420, 300)
    let p = newColorPicker(f, rgba(10, 20, 30, 128), 10, 10)
    f.show()
    discard f.paintIfDirty()

    # Click preset 0 (#ef4444): keeps alpha 128
    let sr0 = p.swatches.swatchRect(0)
    f.click(p.swatches, sr0.x + sr0.w / 2, sr0.y + sr0.h / 2)
    check p.selectedColor == rgba(0xef, 0x44, 0x44, 128)

    # Starting from transparent: picking preset produces visible opaque color
    p.selectedColor = clTransparent
    let sr6 = p.swatches.swatchRect(6) # #3b82f6
    f.click(p.swatches, sr6.x + sr6.w / 2, sr6.y + sr6.h / 2)
    check p.selectedColor == hex"#3b82f6"
    check p.selectedColor.a == 255

  test "showAlpha false hides alpha channel while preserving existing alpha":
    let f = newForm(nil, 420, 300)
    let initCol = rgba(0x10, 0x20, 0x30, 0x77)
    let p = newColorPicker(f, initCol, 10, 10)
    p.showAlpha = false
    check not p.aSpin.visible
    check not p.aLbl.visible
    check p.hexEdit.text == "#102030"
    check p.selectedColor.a == 0x77

    p.rSpin.value = 0x90
    check p.selectedColor == rgba(0x90, 0x20, 0x30, 0x77)

    p.hexEdit.text = "#445566"
    check p.valid
    check p.selectedColor == rgba(0x44, 0x55, 0x66, 0x77)

    p.swatches.pickIndex(0)
    check p.selectedColor == rgba(0xef, 0x44, 0x44, 0x77)

  test "keyboard navigation on preset swatches and preview reset":
    let f = newForm(nil, 420, 300)
    let orig = hex"#123456"
    let p = newColorPicker(f, orig, 10, 10)
    f.show()
    discard f.paintIfDirty()

    p.swatches.setFocus()
    check p.swatches.focused
    check p.swatches.focusedIndex == 0
    f.key(keyRight)
    check p.swatches.focusedIndex == 1
    f.key(keyDown)
    check p.swatches.focusedIndex == 9 # 8 columns: 1 + 8
    f.key(keySpace)
    check p.selectedColor == DefaultColorPresets[9]
    f.key(keyHome)
    check p.swatches.focusedIndex == 0
    f.key(keyEnd)
    check p.swatches.focusedIndex == DefaultColorPresets.high

    # Clicking the "Original" comparison strip resets to initialColor
    f.click(p.preview, p.preview.width / 2, p.preview.height - 6)
    check p.selectedColor == orig

  test "many presets: the grid grows to a limit, then scrolls and reveals the focus":
    let f = newForm(nil, 420, 400)
    let p = newColorPicker(f, clBlack, 10, 10)
    var many: seq[Color]
    for i in 0 ..< 48: many.add rgb(i * 5, 255 - i * 5, 40)
    p.presets = many
    f.show()
    discard f.paintIfDirty()
    check p.swatches.rowCount == 6
    check p.swatches.visibleRows == 4           # grown to the limit, not beyond
    check p.height > 220
    p.swatches.setFocus()
    f.key(keyEnd)                               # preset 47, on the 6th row
    check p.swatches.focusedIndex == 47
    check p.swatches.firstRow == 2
    check p.swatches.swatchRect(47).w > 0       # on screen
    f.click(p.swatches, p.swatches.swatchRect(47).x + 2, p.swatches.swatchRect(47).y + 2)
    check p.selectedColor == many[47]
    f.key(keyHome)
    check p.swatches.firstRow == 0

  test "fewer presets after scrolling keep the scroll in range and the focus visible":
    let f = newForm(nil, 420, 400)
    let p = newColorPicker(f, clBlack, 10, 10)
    var many: seq[Color]
    for i in 0 ..< 48: many.add rgb(i * 5, 255 - i * 5, 40)
    p.presets = many
    f.show()
    discard f.paintIfDirty()
    p.swatches.setFocus()
    f.key(keyEnd)
    check p.swatches.firstRow == 2
    p.presets = many[0 ..< 5]                   # one row: nothing to scroll
    check p.swatches.firstRow == 0
    check p.swatches.focusedIndex == 4
    check p.swatches.swatchRect(4).w > 0
    p.presets = many[0 ..< 30]                  # shrinks the grid again, then regrows
    check p.swatches.firstRow + p.swatches.visibleRows <= max(p.swatches.rowCount, p.swatches.visibleRows)
    check p.swatches.swatchRect(p.swatches.focusedIndex).w > 0

  test "a 2-row grid reaches preset 17 by keyboard and mouse wheel":
    let f = newForm(nil, 420, 300)
    let g = newColorSwatchGrid(f, 10, 10, 360, 66)
    var many: seq[Color]
    for i in 0 ..< 24: many.add rgb(i * 9, 0, 0)
    g.presets = many
    f.show()
    discard f.paintIfDirty()
    check g.visibleRows == 2
    check g.swatchRect(16).w == 0               # row 3 starts hidden
    var picked = -1
    g.onPick = proc(s: Control, c: Color) = picked = int(c.r) div 9
    g.setFocus()
    for _ in 0 ..< 16: f.key(keyRight)
    check g.focusedIndex == 16
    check g.swatchRect(16).w > 0
    f.key(keySpace)
    check picked == 16
    f.key(keyHome)
    check g.firstRow == 0
    Application.dispatch(PlatformEvent(kind: ekMouseWheel, windowId: f.win.id,
                                       x: 100, y: 40, dx: 0, dy: -1))
    check g.firstRow == 1

  test "paints cleanly in light and dark themes":
    let f = newForm(nil, 420, 300)
    let p = newColorPicker(f, rgba(0x3b, 0x82, 0xf6, 0x80), 10, 10)
    f.show()
    setTheme(themeLight())
    f.invalidate()
    check f.paintIfDirty()
    setTheme(themeDark())
    f.invalidate()
    check f.paintIfDirty()
    check p.valid

suite "ColorDialog modal API":
  setup:
    Application.init()
    Application.forceScale = 0
    setTheme(themeLight())
    savedReraise = Application.reraiseDefects
    Application.reraiseDefects = true
  teardown:
    Application.reraiseDefects = savedReraise
    for f in openForms(): f.freeWindow()

  test "pickColor commits once on OK and preserves alpha":
    var c = rgba(0x10, 0x20, 0x30, 0x90)
    whileModal:
      let d = ColorDialogForm(dlg)
      check d.activeControl == Control(d.picker.hexEdit)
      check d.picker.hexEdit.selLength == d.picker.hexEdit.text.len
      d.picker.rSpin.value = 0xfe
      dlg.key(keyEnter)
    check pickColor(c, "Accent")
    check c == rgba(0xfe, 0x20, 0x30, 0x90)

  test "Esc, Cancel button, and window close preserve initial value":
    let orig = rgba(0x22, 0x44, 0x66, 0xaa)
    var c = orig
    # Esc
    whileModal:
      let d = ColorDialogForm(dlg)
      d.picker.hexEdit.text = "#ff0000"
      dlg.key(keyEscape)
    check not pickColor(c)
    check c == orig

    # Cancel button click
    whileModal:
      let d = ColorDialogForm(dlg)
      d.picker.swatches.pickIndex(0)
      d.cancelBtn.click()
    check not pickColor(c)
    check c == orig

    # Window close
    whileModal:
      let d = ColorDialogForm(dlg)
      d.picker.gSpin.value = 250
      dlg.close()
    check not pickColor(c)
    check c == orig

  test "invalid hex blocks OK until fixed or cancelled":
    let orig = hex"#2563eb"
    var c = orig
    var stayedOpen = false
    whileModal:
      let d = ColorDialogForm(dlg)
      d.picker.hexEdit.text = "not-a-color"
      dlg.key(keyEnter)
      stayedOpen = d.modalResult == mrNone and not d.picker.valid and
                   d.picker.errorLbl.caption.len > 0
      dlg.key(keyEscape)
    check not pickColor(c)
    check stayedOpen
    check c == orig

  test "ColorDialog component works with runModal hook and modal loop":
    let dlg = newColorDialog(nil, hex"#14b8a6", "Theme Accent")
    dlg.runModal = proc(f: Form): ModalResult =
      let cf = ColorDialogForm(f)
      cf.picker.hexEdit.text = "#f9731680"
      f.freeWindow()
      mrOk
    check dlg.execute()
    check dlg.color == rgba(0xf9, 0x73, 0x16, 0x80)

    # Cancelled via hook preserves value
    dlg.runModal = proc(f: Form): ModalResult =
      let cf = ColorDialogForm(f)
      cf.picker.hexEdit.text = "#000000"
      f.freeWindow()
      mrCancel
    check not dlg.executeModal()
    check dlg.color == rgba(0xf9, 0x73, 0x16, 0x80)

  test "keyboard Tab order visits all interactive controls and commits pending spin text":
    var c = rgb(10, 20, 30)
    var visited: seq[Control]
    whileModal:
      let d = ColorDialogForm(dlg)
      visited.add d.activeControl
      for _ in 0 ..< 7:
        dlg.key(keyTab)
        visited.add d.activeControl
      check Control(d.picker.hexEdit) in visited
      check Control(d.picker.rSpin.edit) in visited
      check Control(d.picker.gSpin.edit) in visited
      check Control(d.picker.bSpin.edit) in visited
      check Control(d.picker.aSpin.edit) in visited
      check Control(d.picker.swatches) in visited
      check Control(d.okBtn) in visited
      check Control(d.cancelBtn) in visited
      # Pending digits in R spin edit commit on OK
      d.picker.rSpin.edit.text = "222"
      d.okBtn.click()
    check pickColor(c)
    check c == rgb(222, 20, 30)
