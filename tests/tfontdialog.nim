## FontDialog headless tests (offscreen SDL3).

import std/[unittest, strutils]
import nimvcl

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id,
                                     key: k, shift: shift))

template whileModal(body: untyped) =
  Application.queue(proc() {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let dlg {.inject.} = modalForm()
      body)

var savedReraise: bool

suite "FontDialog":
  setup:
    Application.init()
    Application.forceScale = 0
    setTheme(themeLight())
    savedReraise = Application.reraiseDefects
    Application.reraiseDefects = true     # a failed assertion in a dialog handler must fail the test
  teardown:
    Application.reraiseDefects = savedReraise
    for f in openForms(): f.freeWindow()

  test "explicit sizes override fractional defaults, including custom runners":
    var spec = font(size = 13.5)
    whileModal:
      let d = FontDialogForm(dlg)
      d.sizeSpin.edit.setFocus()
      d.sizeSpin.edit.selectAll()
      for ch in "14":
        Application.dispatch(PlatformEvent(kind: ekTextInput, windowId: dlg.win.id, text: $ch))
      dlg.key(keyEnter)
    check pickFont(spec)
    check spec.size == 14
    let dialog = newFontDialog(nil, spec)
    dialog.runModal = proc(f: Form): ModalResult =
      FontDialogForm(f).sizeSpin.edit.text = "22"
      mrOk
    check dialog.execute()
    check dialog.font.size == 22

  test "custom size limits: the initial size is clamped and presets stay inside":
    let d = newFontDlg(font("sans", 36), useRegistered = false, minSize = 12, maxSize = 20)
    check d.sizeSpin.value == 20
    check d.selectedFont.size == 20            # what OK returns matches the spin box
    var shown: seq[string]
    for i in 0 ..< d.sizeList.items.len: shown.add d.sizeList.items[i]
    check shown == @["12", "14", "16", "18", "20"]
    d.sizeList.itemIndex = 0
    d.sizeList.onChange(d.sizeList)
    check d.selectedFont.size == 12 and d.sizeSpin.value == 12
    # an in-range fractional size is kept
    let e = newFontDlg(font("sans", 13.5), useRegistered = false, minSize = 12, maxSize = 20)
    check e.selectedFont.size == 13.5
    let g = newFontDlg(font("sans", 4), useRegistered = false, minSize = 12, maxSize = 20)
    check g.selectedFont.size == 12

  test "shared discovery lists bundled, project, and system families without duplicates":
    let items = collectFontFamilies(["Brand Sans", "sans", "Code Pro", "brand sans"])
    check items[0] == FontGroupBundled
    check "sans" in items and "mono" in items
    check FontGroupProject in items
    check "Brand Sans" in items and "Code Pro" in items
    # Duplicate case-insensitive project entries are omitted
    var brandCount = 0
    for s in items:
      if cmpIgnoreCase(s, "Brand Sans") == 0: inc brandCount
    check brandCount == 1
    if systemFontFamilies().len > 0:
      check FontGroupSystem in items

  test "initialises family, size, styles, preserves color, and updates live preview":
    let initSpec = FontSpec(
      family: "mono",
      size: 18,
      style: {fsBold, fsUnderline},
      color: rgba(0x25, 0x63, 0xeb, 0xcc)
    )
    let d = newFontDlg(initSpec, projectFamilies = ["ProjectMono"], useRegistered = false)
    d.show()
    discard d.paintIfDirty()

    check d.selectedFont == initSpec
    check d.sizeSpin.value == 18
    check d.boldCheck.checked
    check not d.italicCheck.checked
    check d.underlineCheck.checked
    check not d.strikeOutCheck.checked
    check "mono" in d.summaryLbl.caption
    check "18 px" in d.summaryLbl.caption
    check "Bold" in d.summaryLbl.caption
    check "Underline" in d.summaryLbl.caption

    # Selecting family, size, and styles updates selectedFont & preview
    check d.selectFamily("ProjectMono")
    d.sizeSpin.value = 24
    d.italicCheck.checked = true
    d.strikeOutCheck.checked = true
    check d.selectedFont.family == "ProjectMono"
    check d.selectedFont.size == 24'f32
    check d.selectedFont.style == {fsBold, fsItalic, fsUnderline, fsStrikeOut}
    check d.selectedFont.color == initSpec.color # color preserved
    check "ProjectMono" in d.summaryLbl.caption
    check "24 px" in d.summaryLbl.caption
    check "Strikeout" in d.summaryLbl.caption

    # Preset size list synchronises with sizeSpin
    d.sizeList.itemIndex = 0 # 8
    check d.sizeSpin.value == DefaultFontSizes[0]
    check d.selectedFont.size == float32(DefaultFontSizes[0])

    # Light & dark theme painting works cleanly
    setTheme(themeDark())
    d.invalidate()
    check d.paintIfDirty()
    setTheme(themeLight())
    d.invalidate()
    check d.paintIfDirty()

  test "group headers are never selectable via code, mouse, or keyboard":
    let d = newFontDlg(font("sans", 14), projectFamilies = ["AcmeFont"], useRegistered = false)
    d.show()
    discard d.paintIfDirty()

    check not d.selectFamily(FontGroupBundled)
    check not d.selectFamily(FontGroupProject)
    check d.selectedFont.family == "sans"

    # Trying to select header index reverts back to previous family
    d.familyList.itemIndex = 0
    if d.familyList.onChange != nil: d.familyList.onChange(d.familyList)
    check d.selectedFont.family == "sans"
    check not isFontGroupHeader(d.familyList.items[d.familyList.itemIndex])

    # Keyboard navigation skips group headers
    d.familyList.setFocus()
    d.key(keyHome)
    check d.familyList.items[d.familyList.itemIndex] == "sans"
    d.key(keyDown)
    check d.familyList.items[d.familyList.itemIndex] == "mono"
    d.key(keyDown) # skips FontGroupProject header directly to AcmeFont
    check d.familyList.items[d.familyList.itemIndex] == "AcmeFont"
    d.key(keyUp)   # skips FontGroupProject header back to mono
    check d.familyList.items[d.familyList.itemIndex] == "mono"

  test "family filter narrows visible items and keeps matching group headers":
    let d = newFontDlg(font("sans", 14), projectFamilies = ["AcmeDisplay"], useRegistered = false)
    d.setFilter("acme")
    check FontGroupProject in d.visibleFamilies
    check "AcmeDisplay" in d.visibleFamilies
    check FontGroupBundled notin d.visibleFamilies
    check "sans" notin d.visibleFamilies
    d.setFilter("")
    check FontGroupBundled in d.visibleFamilies
    check "sans" in d.visibleFamilies

  test "pickFont commits once on OK and preserves initial value on Esc, Cancel, and close":
    let orig = FontSpec(family: "sans", size: 14, style: {}, color: hex"#112233")
    var f = orig

    # OK via Enter commits once (including pending spin digits)
    whileModal:
      let d = FontDialogForm(dlg)
      check d.activeControl == Control(d.familyList)
      check d.selectFamily("mono")
      d.sizeSpin.edit.text = "22"
      d.boldCheck.checked = true
      dlg.key(keyEnter)
    check pickFont(f)
    check f.family == "mono"
    check f.size == 22'f32
    check f.style == {fsBold}
    check f.color == hex"#112233"

    let saved = f
    # Esc preserves initial
    whileModal:
      let d = FontDialogForm(dlg)
      check d.selectFamily("sans")
      d.sizeSpin.value = 36
      d.italicCheck.checked = true
      dlg.key(keyEscape)
    check not pickFont(f)
    check f == saved

    # Cancel button preserves initial
    whileModal:
      let d = FontDialogForm(dlg)
      d.underlineCheck.checked = true
      d.cancelBtn.click()
    check not pickFont(f)
    check f == saved

    # Window close preserves initial
    whileModal:
      let d = FontDialogForm(dlg)
      d.strikeOutCheck.checked = true
      dlg.close()
    check not pickFont(f)
    check f == saved

  test "FontDialog component works with runModal hook and empty initial family":
    let dlg = newFontDialog(nil, FontSpec(family: "", size: 13.5, style: {}))
    dlg.projectFamilies = @["StudioSans"]
    dlg.useRegisteredFamilies = false
    # Immediate OK without changing family/size keeps empty family and fractional size
    dlg.runModal = proc(f: Form): ModalResult =
      f.freeWindow()
      mrOk
    check dlg.execute()
    check dlg.font.family == ""
    check dlg.font.size == 13.5'f32

    # Selecting a new family + style updates once
    dlg.runModal = proc(f: Form): ModalResult =
      let fd = FontDialogForm(f)
      check fd.selectFamily("StudioSans")
      fd.boldCheck.checked = true
      fd.italicCheck.checked = true
      f.freeWindow()
      mrOk
    check dlg.executeModal()
    check dlg.font.family == "StudioSans"
    check dlg.font.style == {fsBold, fsItalic}

    # Cancel leaves dlg.font untouched
    let kept = dlg.font
    dlg.runModal = proc(f: Form): ModalResult =
      let fd = FontDialogForm(f)
      fd.sizeSpin.value = 40
      f.freeWindow()
      mrCancel
    check not dlg.execute()
    check dlg.font == kept

  test "keyboard Tab order visits all interactive controls":
    var f = font("sans", 14)
    var visited: seq[Control]
    whileModal:
      let d = FontDialogForm(dlg)
      visited.add d.activeControl
      for _ in 0 ..< 9:
        dlg.key(keyTab)
        visited.add d.activeControl
      check Control(d.familyFilter) in visited
      check Control(d.familyList) in visited
      check Control(d.sizeSpin.edit) in visited
      check Control(d.sizeList) in visited
      check Control(d.boldCheck) in visited
      check Control(d.italicCheck) in visited
      check Control(d.underlineCheck) in visited
      check Control(d.strikeOutCheck) in visited
      check Control(d.okBtn) in visited
      check Control(d.cancelBtn) in visited
      dlg.key(keyEscape)
    check not pickFont(f)
