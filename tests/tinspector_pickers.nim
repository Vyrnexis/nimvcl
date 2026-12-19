## ObjectInspector colour and font picker integration tests (headless SDL3).

import std/unittest
import nimvcl
import nimvcl/controls/[inspector, propeditors]

proc feed(f: Form, kind: EventKind, x = 0'f32, y = 0'f32, button = mbLeft,
          clicks = 1, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: x, y: y,
                                     button: button, clicks: clicks, shift: shift))

proc click(f: Form, p: PointF, clicks = 1) =
  f.feed(ekMouseDown, p.x, p.y, clicks = clicks,
         shift = (if clicks > 1: {ssDouble} else: {}))
  f.feed(ekMouseUp, p.x, p.y)

proc tap(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id,
                                     key: k, shift: shift))

template whileModal(body: untyped) =
  Application.queue(proc() {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let dlg {.inject.} = modalForm()
      body)

type Rig = ref object
  f: Form
  ins: ObjectInspector
  changes: seq[string]

proc makeRig(): Rig =
  new result
  result.f = newForm(nil, 420, 640)
  result.f.show()
  result.ins = newObjectInspector(result.f, 10, 10, 340, 600)
  let r = result
  result.ins.onPropertyChanged = proc(s: Control, t: Obj, prop: string) =
    r.changes.add objectName(t) & "." & prop
  discard result.f.paintIfDirty()
  result.f.layoutIfNeeded()

proc extraPoint(r: Rig, prop: string): PointF =
  check r.ins.selectProp(prop)
  let i = r.ins.indexOfProp(prop)
  let br = r.ins.extraButtonRect(i)
  doAssert not br.isEmpty, "expected '...' button on " & prop
  r.ins.clientToForm(pointF(br.x + br.w / 2, br.y + br.h / 2))

proc valueLeftPoint(r: Rig, prop: string): PointF =
  check r.ins.selectProp(prop)
  let i = r.ins.indexOfProp(prop)
  let vr = r.ins.valueRect(i)
  r.ins.clientToForm(pointF(vr.x + 24, vr.y + vr.h / 2))

var savedReraise: bool

suite "ObjectInspector color and font pickers":
  setup:
    Application.init()
    Application.forceScale = 0
    setTheme(themeLight())
    savedReraise = Application.reraiseDefects
    Application.reraiseDefects = true     # a failed assertion in a dialog handler must fail the test
  teardown:
    Application.reraiseDefects = savedReraise
    for f in openForms(): f.freeWindow()

  test "color, font, and font.color expose discoverable '...' buttons while preserving inline editing and expansion":
    let r = makeRig()
    let b = newButton(r.f, "OK", 20, 420)
    b.name = "okBtn"
    r.ins.inspect(b)

    let colorIdx = r.ins.indexOfProp("color")
    let fontIdx = r.ins.indexOfProp("font")
    let capIdx = r.ins.indexOfProp("caption")
    check not r.ins.extraButtonRect(colorIdx).isEmpty
    check not r.ins.extraButtonRect(fontIdx).isEmpty
    check r.ins.extraButtonRect(capIdx).isEmpty

    # Inline hex/palette editing on color still works when clicking left of '...'
    r.f.click(r.valueLeftPoint("color"))
    check r.ins.editing
    check r.ins.editCombo.visible
    r.ins.editCombo.text = "#14b8a6"
    check r.ins.commitEdit()
    check b.color == hex"#14b8a6"

    # Clicking left of '...' on font still expands/collapses it
    check not r.ins.isExpanded("font")
    r.f.click(r.valueLeftPoint("font"))
    check r.ins.isExpanded("font")
    let fcIdx = r.ins.indexOfProp("font.color")
    check fcIdx >= 0
    check not r.ins.extraButtonRect(fcIdx).isEmpty

    # Hovering '...' and rendering in light & dark themes works cleanly
    let ep = r.extraPoint("color")
    r.f.feed(ekMouseMove, ep.x, ep.y)
    setTheme(themeDark())
    r.f.invalidate()
    check r.f.paintIfDirty()
    setTheme(themeLight())
    r.f.invalidate()
    check r.f.paintIfDirty()

  test "propeditors attachEditors wires ColorDialog and FontDialog with OK and Cancel":
    let r = makeRig()
    let b = newButton(r.f, "Hello", 20, 420)
    b.name = "btn1"
    b.color = rgba(0x10, 0x20, 0x30, 0x80)
    b.font = FontSpec(family: "sans", size: 14, style: {}, color: hex"#2563eb")
    r.ins.inspect(b)
    r.ins.onGetFontFamilies = proc(s: Control, t: Obj): seq[string] =
      @["ProjectDisplay"]

    let host = newPropEditorHost()
    attachEditors(r.ins, host)

    # 1. Color '...' -> OK preserves alpha and updates once
    var seenColorDlg = false
    host.runModal = proc(d: Form): ModalResult =
      let cd = ColorDialogForm(d)
      seenColorDlg = true
      check cd.chosenColor == rgba(0x10, 0x20, 0x30, 0x80)
      cd.picker.rSpin.value = 0xee
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("color"))
    check seenColorDlg
    check b.color == rgba(0xee, 0x20, 0x30, 0x80)
    check r.changes == @["btn1.color"]

    # 2. Color '...' -> Cancel preserves current value and emits no change
    let keptColor = b.color
    host.runModal = proc(d: Form): ModalResult =
      let cd = ColorDialogForm(d)
      cd.picker.hexEdit.text = "#ff0000"
      d.freeWindow()
      mrCancel
    r.f.click(r.extraPoint("color"))
    check b.color == keptColor
    check r.changes.len == 1

    # 3. Font '...' -> OK uses project families from onGetFontFamilies and preserves font.color
    var seenProjectFamily = false
    host.runModal = proc(d: Form): ModalResult =
      let fd = FontDialogForm(d)
      seenProjectFamily = "ProjectDisplay" in fd.visibleFamilies
      check fd.selectFamily("ProjectDisplay")
      fd.sizeSpin.value = 20
      fd.boldCheck.checked = true
      fd.underlineCheck.checked = true
      d.freeWindow()
      mrOk
    let wasExpanded = r.ins.isExpanded("font")
    r.f.click(r.extraPoint("font"))
    check seenProjectFamily
    check r.ins.isExpanded("font") == wasExpanded # clicking '...' does not toggle expand
    check b.font.family == "ProjectDisplay"
    check b.font.size == 20'f32
    check b.font.style == {fsBold, fsUnderline}
    check b.font.color == hex"#2563eb"
    check r.changes == @["btn1.color", "btn1.font"]

    # 4. Font '...' -> Cancel preserves font
    let keptFont = b.font
    host.runModal = proc(d: Form): ModalResult =
      let fd = FontDialogForm(d)
      check fd.selectFamily("mono")
      fd.sizeSpin.value = 32
      d.freeWindow()
      mrCancel
    r.f.click(r.extraPoint("font"))
    check b.font == keptFont
    check r.changes.len == 2

    # 5. Expanded font.color '...' -> OK updates font.color via sub-property
    r.ins.setExpanded("font", true)
    host.runModal = proc(d: Form): ModalResult =
      let cd = ColorDialogForm(d)
      cd.picker.hexEdit.text = "#ef4444"
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("font.color"))
    check b.font.color == hex"#ef4444"
    check r.changes == @["btn1.color", "btn1.font", "btn1.font.color"]

  test "Ctrl+Enter opens color and font pickers from row selection and from inline color editor":
    let r = makeRig()
    let b = newButton(r.f, "Key", 20, 420)
    b.name = "keyBtn"
    r.ins.inspect(b)
    r.ins.setFocus()

    var colorCalls = 0
    var fontCalls = 0
    r.ins.onEditColor = proc(s: Control, t: Obj, prop: string, c: var Color): bool =
      inc colorCalls
      c = hex"#3b82f6"
      true
    r.ins.onEditFont = proc(s: Control, t: Obj, prop: string, sp: var FontSpec): bool =
      inc fontCalls
      sp.family = "mono"
      sp.size = 16
      true

    # Ctrl+Enter on font row opens picker without expanding
    check r.ins.selectProp("font")
    check not r.ins.isExpanded("font")
    r.f.tap(keyEnter, {ssCtrl})
    check fontCalls == 1
    check not r.ins.isExpanded("font")
    check b.font.family == "mono" and b.font.size == 16'f32

    # Plain Enter on font still expands
    r.f.tap(keyEnter)
    check r.ins.isExpanded("font")
    check fontCalls == 1

    # Ctrl+Enter on color row opens picker
    check r.ins.selectProp("color")
    r.f.tap(keyEnter, {ssCtrl})
    check colorCalls == 1
    check b.color == hex"#3b82f6"

    # Plain Enter on color opens inline combo; Ctrl+Enter inside combo opens picker
    r.f.tap(keyEnter)
    check r.ins.editing
    r.ins.onEditColor = proc(s: Control, t: Obj, prop: string, c: var Color): bool =
      inc colorCalls
      c = hex"#22c55e"
      true
    r.f.tap(keyEnter, {ssCtrl})
    check colorCalls == 2
    check not r.ins.editing
    check b.color == hex"#22c55e"

  test "validation veto, multi-selection, and FormDesigner single-step undo":
    let r = makeRig()
    let hostForm = newForm(nil, 300, 200)
    let a = newButton(hostForm, "A", 10, 10, 80, 24)
    a.name = "a"
    a.color = hex"#111111"
    a.font = font("sans", 12)
    let b = newButton(hostForm, "B", 10, 50, 80, 24)
    b.name = "b"
    b.color = hex"#222222"
    b.font = font("mono", 16)
    let designer = newFormDesigner(hostForm, attachNow = false)
    var modCount = 0
    designer.onModified = proc(d: FormDesigner) = inc modCount
    r.ins.designer = designer
    r.ins.inspect([Obj(a), Obj(b)])

    let peHost = newPropEditorHost()
    attachEditors(r.ins, peHost)

    # Multi-selection color OK applies to all targets in ONE undo step
    peHost.runModal = proc(d: Form): ModalResult =
      ColorDialogForm(d).picker.hexEdit.text = "#f97316"
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("color"))
    check a.color == hex"#f97316" and b.color == hex"#f97316"
    check modCount == 1
    check r.changes == @["a.color", "b.color"]

    # Single undo restores BOTH distinct original colors
    check designer.undo()
    check a.color == hex"#111111" and b.color == hex"#222222"
    check not designer.undo()

    # Multi-selection font Cancel leaves both untouched and records zero undo steps
    peHost.runModal = proc(d: Form): ModalResult =
      let fd = FontDialogForm(d)
      fd.sizeSpin.value = 30
      d.freeWindow()
      mrCancel
    r.f.click(r.extraPoint("font"))
    check a.font == font("sans", 12) and b.font == font("mono", 16)
    check not designer.canUndo

    # Multi-selection font OK applies to both in ONE undo step
    peHost.runModal = proc(d: Form): ModalResult =
      let fd = FontDialogForm(d)
      check fd.selectFamily("mono")
      fd.sizeSpin.value = 22
      fd.italicCheck.checked = true
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("font"))
    check a.font.family == "mono" and a.font.size == 22'f32 and fsItalic in a.font.style
    check b.font.family == "mono" and b.font.size == 22'f32 and fsItalic in b.font.style
    check designer.undo()
    check a.font == font("sans", 12) and b.font == font("mono", 16)

    # onPropertyChanging veto blocks commit and shows lastError
    r.ins.onPropertyChanging = proc(s: Control, t: Obj, prop: string, nv: PropValue,
                                    accept: var bool, msg: var string) =
      if prop == "color" and nv.kind == pkColor and nv.color == hex"#ef4444":
        accept = false
        msg = "red is forbidden"
    peHost.runModal = proc(d: Form): ModalResult =
      ColorDialogForm(d).picker.hexEdit.text = "#ef4444"
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("color"))
    check a.color == hex"#111111" and b.color == hex"#222222"
    check r.ins.lastError == "red is forbidden"
    hostForm.freeWindow()

  test "standalone inspector without attachEditors opens built-in modal pickers":
    let r = makeRig()
    let b = newButton(r.f, "Solo", 20, 420)
    b.name = "solo"
    b.color = hex"#112233"
    b.font = font("sans", 14)
    r.ins.inspect(b)

    # Built-in color picker OK
    whileModal:
      let d = ColorDialogForm(dlg)
      d.picker.hexEdit.text = "#a855f7"
      dlg.tap(keyEnter)
    r.f.click(r.extraPoint("color"))
    check b.color == hex"#a855f7"

    # Built-in font picker Esc cancels cleanly
    whileModal:
      let d = FontDialogForm(dlg)
      d.sizeSpin.value = 28
      dlg.tap(keyEscape)
    r.f.click(r.extraPoint("font"))
    check b.font == font("sans", 14)

    # Built-in font picker OK commits once
    whileModal:
      let d = FontDialogForm(dlg)
      check d.selectFamily("mono")
      d.sizeSpin.value = 18
      d.boldCheck.checked = true
      dlg.tap(keyEnter)
    r.f.click(r.extraPoint("font"))
    check b.font.family == "mono"
    check b.font.size == 18'f32
    check b.font.style == {fsBold}

  test "accepting unchanged inherited color, font, and font.color preserves parentColor/parentFont and records no undo":
    let r = makeRig()
    let hostForm = newForm(nil, 300, 200)
    hostForm.color = hex"#e2e8f0"
    hostForm.font = FontSpec(family: "sans", size: 15, style: {}, color: hex"#334155")
    let lbl = newLabel(hostForm, "Inherited", 10, 10, 120, 24)
    lbl.name = "lbl"
    check lbl.parentColor and lbl.parentFont

    let designer = newFormDesigner(hostForm, attachNow = false)
    var modCount = 0
    designer.onModified = proc(d: FormDesigner) = inc modCount
    r.ins.designer = designer
    r.ins.inspect(lbl)

    let peHost = newPropEditorHost()
    attachEditors(r.ins, peHost)

    # 1. ColorDialog OK without change
    peHost.runModal = proc(d: Form): ModalResult =
      check ColorDialogForm(d).chosenColor == hex"#e2e8f0"
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("color"))
    check lbl.parentColor
    check not designer.canUndo
    check modCount == 0
    check r.changes.len == 0

    # 2. FontDialog OK without change
    peHost.runModal = proc(d: Form): ModalResult =
      check FontDialogForm(d).selectedFont == hostForm.font
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("font"))
    check lbl.parentFont
    check not designer.canUndo
    check modCount == 0
    check r.changes.len == 0

    # 3. font.color ColorDialog OK without change
    r.ins.setExpanded("font", true)
    peHost.runModal = proc(d: Form): ModalResult =
      check ColorDialogForm(d).chosenColor == hex"#334155"
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("font.color"))
    check lbl.parentFont
    check not designer.canUndo
    check modCount == 0
    check r.changes.len == 0

    # 4. Callbacks accepting unchanged values also preserve inheritance flags
    r.ins.onEditColor = proc(s: Control, t: Obj, prop: string, c: var Color): bool = true
    r.ins.onEditFont = proc(s: Control, t: Obj, prop: string, sp: var FontSpec): bool = true
    r.f.click(r.extraPoint("color"))
    r.f.click(r.extraPoint("font"))
    r.f.click(r.extraPoint("font.color"))
    check lbl.parentColor and lbl.parentFont
    check not designer.canUndo
    check modCount == 0
    check r.changes.len == 0

    # 5. Standalone inspector without designer also skips unchanged assignments
    r.ins.designer = nil
    check r.ins.setValue("color", pvColor(hostForm.color))
    check r.ins.setValue("font", pvFont(hostForm.font))
    check r.ins.setValue("font.color", pvColor(hostForm.font.color))
    check lbl.parentColor and lbl.parentFont
    check r.changes.len == 0
    hostForm.freeWindow()

  test "undo and redo preserve parentColor and parentFont flags including font.color":
    let r = makeRig()
    let hostForm = newForm(nil, 300, 200)
    hostForm.color = hex"#f1f5f9"
    hostForm.font = FontSpec(family: "sans", size: 14, style: {}, color: hex"#1e293b")
    let lbl = newLabel(hostForm, "Child", 10, 10, 120, 24)
    lbl.name = "child"
    check lbl.parentColor and lbl.parentFont

    let designer = newFormDesigner(hostForm, attachNow = false)
    r.ins.designer = designer
    r.ins.inspect(lbl)

    # color: inherited -> own -> undo (inherited again!) -> redo (own)
    check r.ins.setValue("color", pvColor(hex"#ef4444"))
    check not lbl.parentColor and lbl.color == hex"#ef4444"
    check designer.undo()
    check lbl.parentColor and lbl.color == hex"#f1f5f9"
    check designer.redo()
    check not lbl.parentColor and lbl.color == hex"#ef4444"
    check designer.undo()
    check lbl.parentColor

    # font: inherited -> own -> undo (inherited again!) -> redo (own)
    check r.ins.setFontValue("font", FontSpec(family: "mono", size: 18, style: {fsBold}))
    check not lbl.parentFont and lbl.font.family == "mono" and lbl.font.size == 18'f32
    check lbl.font.color == hex"#1e293b"
    check designer.undo()
    check lbl.parentFont and lbl.font == hostForm.font
    check designer.redo()
    check not lbl.parentFont and lbl.font.family == "mono" and lbl.font.style == {fsBold}
    check designer.undo()
    check lbl.parentFont

    # font.color: inherited -> red -> green -> undo (stays own red!) -> undo (parentFont true!) -> redo x2
    r.ins.setExpanded("font", true)
    check r.ins.setValue("font.color", pvColor(hex"#ef4444"))
    check not lbl.parentFont and lbl.font.color == hex"#ef4444"
    check r.ins.setValue("font.color", pvColor(hex"#22c55e"))
    check not lbl.parentFont and lbl.font.color == hex"#22c55e"
    check designer.undo()
    check not lbl.parentFont and lbl.font.color == hex"#ef4444"
    check designer.undo()
    check lbl.parentFont and lbl.font.color == hex"#1e293b"
    # Verify inheritance is genuinely live: changing parent font propagates to child
    hostForm.font = FontSpec(family: "sans", size: 16, style: {}, color: hex"#0f172a")
    check lbl.font.size == 16'f32 and lbl.font.color == hex"#0f172a"
    check designer.redo()
    check not lbl.parentFont and lbl.font.color == hex"#ef4444"
    check designer.redo()
    check not lbl.parentFont and lbl.font.color == hex"#22c55e"

    # Re-enabling parentFont explicitly can also be undone back to the own font
    check r.ins.setValue("parentFont", pvBool(true))
    check lbl.parentFont and lbl.font.color == hex"#0f172a"
    check designer.undo()
    check not lbl.parentFont and lbl.font.color == hex"#22c55e"
    check designer.redo()
    check lbl.parentFont
    hostForm.freeWindow()

  test "multi-selection font edit preserves each target's font.color across attachEditors, onEditFont, and pickFont":
    let r = makeRig()
    let hostForm = newForm(nil, 300, 200)
    let redLbl = newLabel(hostForm, "Red", 10, 10, 80, 24)
    redLbl.name = "redLbl"
    redLbl.font = FontSpec(family: "sans", size: 14, style: {}, color: hex"#ef4444")
    let blueLbl = newLabel(hostForm, "Blue", 10, 44, 80, 24)
    blueLbl.name = "blueLbl"
    blueLbl.font = FontSpec(family: "sans", size: 14, style: {}, color: hex"#2563eb")

    let designer = newFormDesigner(hostForm, attachNow = false)
    var modCount = 0
    designer.onModified = proc(d: FormDesigner) = inc modCount
    r.ins.designer = designer
    var exLog: seq[string]
    r.ins.onPropertyChangedEx = proc(s: Control, t: Obj, prop: string, o, n: PropValue) =
      exLog.add objectName(t) & ":" & o.font.color.toHex & "->" & n.font.color.toHex
    r.ins.inspect([Obj(redLbl), Obj(blueLbl)])

    # 1. attachEditors: enable Bold -> red stays red, blue stays blue, ONE undo step
    let peHost = newPropEditorHost()
    attachEditors(r.ins, peHost)
    peHost.runModal = proc(d: Form): ModalResult =
      let fd = FontDialogForm(d)
      fd.boldCheck.checked = true
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("font"))
    check redLbl.font.style == {fsBold} and redLbl.font.color == hex"#ef4444"
    check blueLbl.font.style == {fsBold} and blueLbl.font.color == hex"#2563eb"
    check modCount == 1
    check r.changes == @["redLbl.font", "blueLbl.font"]
    check exLog == @["redLbl:#ef4444->#ef4444", "blueLbl:#2563eb->#2563eb"]

    check designer.undo()
    check redLbl.font.style == {} and redLbl.font.color == hex"#ef4444"
    check blueLbl.font.style == {} and blueLbl.font.color == hex"#2563eb"
    check not designer.undo()
    check designer.redo()
    check redLbl.font.style == {fsBold} and redLbl.font.color == hex"#ef4444"
    check blueLbl.font.style == {fsBold} and blueLbl.font.color == hex"#2563eb"
    check designer.undo()

    # 2. Validation sees each target's preserved font.color and vetoes atomically
    var sawBlueColor = false
    r.ins.onPropertyChanging = proc(s: Control, t: Obj, prop: string, nv: PropValue,
                                    accept: var bool, msg: var string) =
      if t == Obj(blueLbl) and prop == "font" and nv.kind == pkFont:
        sawBlueColor = nv.font.color == hex"#2563eb"
        accept = false
        msg = "blue label locked"
    let modsBeforeVeto = modCount
    r.f.click(r.extraPoint("font"))
    check sawBlueColor
    check r.ins.lastError == "blue label locked"
    check redLbl.font.style == {} and blueLbl.font.style == {}
    check modCount == modsBeforeVeto
    r.ins.onPropertyChanging = nil

    # 3. onEditFont callback preserves each target's colour when sp.color is untouched
    r.ins.onEditFont = proc(s: Control, t: Obj, prop: string, sp: var FontSpec): bool =
      sp.style.incl fsItalic
      true
    let modsBeforeCb = modCount
    r.f.click(r.extraPoint("font"))
    check redLbl.font.style == {fsItalic} and redLbl.font.color == hex"#ef4444"
    check blueLbl.font.style == {fsItalic} and blueLbl.font.color == hex"#2563eb"
    check modCount == modsBeforeCb + 1
    check designer.undo()
    check redLbl.font.style == {} and blueLbl.font.style == {}
    r.ins.onEditFont = nil

    # 4. Standalone built-in pickFont preserves each target's colour in one undo step
    r.ins.onEditExtra = nil
    let modsBeforeBuiltIn = modCount
    whileModal:
      let d = FontDialogForm(dlg)
      d.underlineCheck.checked = true
      dlg.tap(keyEnter)
    r.f.click(r.extraPoint("font"))
    check redLbl.font.style == {fsUnderline} and redLbl.font.color == hex"#ef4444"
    check blueLbl.font.style == {fsUnderline} and blueLbl.font.color == hex"#2563eb"
    check modCount == modsBeforeBuiltIn + 1
    check designer.undo()
    check redLbl.font.style == {} and redLbl.font.color == hex"#ef4444"
    check blueLbl.font.style == {} and blueLbl.font.color == hex"#2563eb"

    # 5. Mixed inherited + coloured target preserves inheritance on undo
    let inhLbl = newLabel(hostForm, "Inh", 10, 78, 80, 24)
    inhLbl.name = "inhLbl"
    check inhLbl.parentFont
    r.ins.inspect([Obj(inhLbl), Obj(blueLbl)])
    attachEditors(r.ins, peHost)
    r.f.click(r.extraPoint("font"))
    check not inhLbl.parentFont and inhLbl.font.style == {fsBold}
    check blueLbl.font.style == {fsBold} and blueLbl.font.color == hex"#2563eb"
    check designer.undo()
    check inhLbl.parentFont
    check blueLbl.font.style == {} and blueLbl.font.color == hex"#2563eb"
    hostForm.freeWindow()

  test "Ctrl+Enter from inline color editor seeds picker with valid pending color and preserves pending text on cancel":
    let r = makeRig()
    let b = newButton(r.f, "Col", 20, 420)
    b.name = "colBtn"
    b.color = hex"#334455"
    b.font = FontSpec(family: "sans", size: 14, style: {}, color: hex"#112233")
    r.ins.inspect(b)

    let host = newPropEditorHost()
    attachEditors(r.ins, host)

    # 1. attachEditors: valid pending #abcdef seeds picker; Cancel preserves text & allows Enter commit
    check r.ins.beginEdit("color", openList = false)
    r.ins.editCombo.text = "#abcdef"
    var seenSeed = clBlack
    host.runModal = proc(d: Form): ModalResult =
      seenSeed = ColorDialogForm(d).chosenColor
      d.freeWindow()
      mrCancel
    r.f.tap(keyEnter, {ssCtrl})
    check seenSeed == hex"#abcdef"
    check b.color == hex"#334455"
    check r.ins.editing
    check r.ins.editCombo.visible
    check r.ins.editCombo.text == "#abcdef"
    # Pressing Enter now commits the preserved pending text
    r.f.tap(keyEnter)
    check not r.ins.editing
    check b.color == hex"#abcdef"

    # 2. attachEditors: accepting seeded pending color on OK applies it and closes inline editor
    b.color = hex"#334455"
    r.ins.refresh()
    check r.ins.beginEdit("color", openList = false)
    r.ins.editCombo.text = "#abcdef"
    host.runModal = proc(d: Form): ModalResult =
      check ColorDialogForm(d).chosenColor == hex"#abcdef"
      d.freeWindow()
      mrOk
    r.f.tap(keyEnter, {ssCtrl})
    check not r.ins.editing
    check b.color == hex"#abcdef"

    # 3. Invalid pending text falls back to current color for seeding and is preserved on cancel
    b.color = hex"#334455"
    r.ins.refresh()
    check r.ins.beginEdit("color", openList = false)
    r.ins.editCombo.text = "#abcde"
    seenSeed = clBlack
    host.runModal = proc(d: Form): ModalResult =
      seenSeed = ColorDialogForm(d).chosenColor
      d.freeWindow()
      mrCancel
    r.f.tap(keyEnter, {ssCtrl})
    check seenSeed == hex"#334455"
    check r.ins.editing
    check r.ins.editCombo.text == "#abcde"
    r.ins.cancelEdit()

    # 4. onEditColor callback also gets seeded pending color and preserves text on cancel
    check r.ins.beginEdit("color", openList = false)
    r.ins.editCombo.text = "#abcdef"
    seenSeed = clBlack
    r.ins.onEditColor = proc(s: Control, t: Obj, prop: string, c: var Color): bool =
      seenSeed = c
      false
    r.f.tap(keyEnter, {ssCtrl})
    check seenSeed == hex"#abcdef"
    check r.ins.editing
    check r.ins.editCombo.text == "#abcdef"
    check b.color == hex"#334455"
    r.ins.onEditColor = nil
    r.ins.cancelEdit()

    # 5. Built-in pickColor (without attachEditors) seeds pending color and preserves text on Esc
    r.ins.onEditExtra = nil
    check r.ins.beginEdit("color", openList = false)
    r.ins.editCombo.text = "#abcdef"
    seenSeed = clBlack
    whileModal:
      let d = ColorDialogForm(dlg)
      seenSeed = d.chosenColor
      dlg.tap(keyEscape)
    r.f.tap(keyEnter, {ssCtrl})
    check seenSeed == hex"#abcdef"
    check r.ins.editing
    check r.ins.editCombo.text == "#abcdef"
    check b.color == hex"#334455"
    r.ins.cancelEdit()

    # 6. Palette name pending on font.color seeds picker and preserves text on cancel
    attachEditors(r.ins, host)
    r.ins.setExpanded("font", true)
    check r.ins.beginEdit("font.color", openList = false)
    r.ins.editCombo.text = "teal"
    seenSeed = clBlack
    host.runModal = proc(d: Form): ModalResult =
      seenSeed = ColorDialogForm(d).chosenColor
      d.freeWindow()
      mrCancel
    r.f.tap(keyEnter, {ssCtrl})
    check seenSeed == rgb(13, 148, 136)
    check r.ins.editing
    check r.ins.editCombo.text == "teal"
    r.ins.cancelEdit()

  test "propeditors cleans up openForms on modal exception and commits typed font size on mrOk":
    let r = makeRig()
    let b = newButton(r.f, "Modal", 20, 420)
    b.name = "modalBtn"
    b.font = FontSpec(family: "sans", size: 13.5'f32, style: {}, color: hex"#112233")
    r.ins.inspect(b)

    let host = newPropEditorHost()
    attachEditors(r.ins, host)

    # 1. Default showAndFree (executeModalForm) frees the modal window when a handler raises
    let formsBefore = openForms().len
    whileModal:
      raise newException(ValueError, "boom during modal")
    expect ValueError:
      r.f.click(r.extraPoint("color"))
    check openForms().len == formsBefore
    check modalForm() == nil

    # 2. Custom modal hook returning mrOk without clicking okBtn preserves unedited fractional size
    host.runModal = proc(d: Form): ModalResult =
      let fd = FontDialogForm(d)
      fd.boldCheck.checked = true
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("font"))
    check b.font.size == 13.5'f32
    check b.font.style == {fsBold}

    # 3. Custom modal hook returning mrOk with uncommitted typed digits commits via d.commitSize()
    host.runModal = proc(d: Form): ModalResult =
      let fd = FontDialogForm(d)
      fd.sizeSpin.edit.text = "26"
      d.freeWindow()
      mrOk
    r.f.click(r.extraPoint("font"))
    check b.font.size == 26'f32
