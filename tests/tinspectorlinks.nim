## ObjectInspector link choosers, collection editor context propagation,
## thumbnail imageIndex chooser, and ObjectInspector.target tests (headless SDL3).

import std/[unittest, strutils, sequtils]
import nimvcl
import nimvcl/controls/[inspector, propeditors, designsurface, docking, trayicon]
import nimvcl/dsl/nfm

proc makeIcon(col: Color, source = ""): Image =
  result = newImage(16, 16, col)
  result.source = source

proc choiceNames(ins: ObjectInspector, prop: string): seq[string] =
  ins.objectChoices(prop).mapIt(objectName(it))

proc comboItems(cb: ComboBox): seq[string] =
  for s in cb.items: result.add s

proc ensureTestLinkProps() =
  ## Registers `Form.activeControl` and `PageControl.activePage` if not yet
  ## registered by `props_std` so this test works both before and after they
  ## are added to the standard property registry.
  let formCi = classByName("Form")
  if formCi.findProp("activeControl") == nil:
    formCi.addProp propInfo("activeControl", pcBehaviour, "Control",
      proc(f: Form): Control = f.activeControl,
      proc(f: Form, v: Control) = f.activeControl = v)
  let pcCi = classByName("PageControl")
  if pcCi.findProp("activePage") == nil:
    pcCi.addProp propInfo("activePage", pcBehaviour, "TabSheet",
      proc(p: PageControl): TabSheet = p.activePage,
      proc(p: PageControl, v: TabSheet) = p.activePage = v)

proc settle(f: Form) =
  discard f.paintIfDirty()
  f.layoutIfNeeded()

var savedReraise: bool

suite "ObjectInspector links, imageIndex thumbnails, target, and collection context":
  setup:
    Application.init()
    Application.forceScale = 0
    setTheme(themeLight())
    savedReraise = Application.reraiseDefects
    Application.reraiseDefects = true
    ensureTestLinkProps()
  teardown:
    Application.reraiseDefects = savedReraise
    for f in openForms(): f.freeWindow()

  test "collection editor propagates choices, handlers, name checks, pickers without attaching designer":
    let hostForm = newForm(nil, 460, 520)
    hostForm.show()
    let designForm = newForm(nil, 400, 300)
    designForm.name = "DesignForm"

    let al = newActionList(designForm)
    al.name = "acts"
    let saveAct = newAction(al, "Save")
    saveAct.name = "actSave"
    let openAct = newAction(al, "Open")
    openAct.name = "actOpen"
    let mm = newMainMenu(designForm)
    mm.name = "mainMenu"
    let existingBtn = newButton(designForm, "Existing", 10, 40)
    existingBtn.name = "existingBtn"

    # Unrelated action on the IDE/host form: must NOT leak into choices
    let ideActs = newActionList(hostForm)
    ideActs.name = "ideActs"
    let ideAct = newAction(ideActs, "IDE Only")
    ideAct.name = "ideOnlyAct"

    let designer = newFormDesigner(designForm, attachNow = false)
    let ins = newObjectInspector(hostForm, 10, 10, 320, 480)
    ins.designer = designer
    ins.knownHandlers = @["existingClick"]
    ins.onGetChoices = proc(s: Control, t: Obj, prop: string): seq[Obj] =
      @[Obj(al), Obj(saveAct), Obj(openAct), Obj(mm), Obj(existingBtn)]
    ins.onGetHandlers = proc(s: Control, t: Obj, event: string): seq[string] =
      @["formOpenClick", "formSaveClick"]
    var createdHandlers: seq[string]
    ins.onCreateHandler = proc(s: Control, t: Obj, event: string): string =
      result = objectName(t) & event[2 .. ^1]
      createdHandlers.add result
    ins.onPropertyChanging = proc(s: Control, t: Obj, prop: string, nv: PropValue,
                                  accept: var bool, msg: var string) =
      if prop == "name" and nv.kind == pkString and nv.s == "existingBtn":
        accept = false
        msg = "duplicate name `existingBtn`"
    ins.onGetFontFamilies = proc(s: Control, t: Obj): seq[string] =
      @["DesignProjFont"]
    var colorHookCalls = 0
    ins.onEditColor = proc(s: Control, t: Obj, prop: string, c: var Color): bool =
      inc colorHookCalls
      false
    var fontHookCalls = 0
    ins.onEditFont = proc(s: Control, t: Obj, prop: string, sp: var FontSpec): bool =
      inc fontHookCalls
      false

    var hostChanges: seq[string]
    let peHost = newPropEditorHost()
    peHost.onChanged = proc(t: Obj, prop: string) =
      hostChanges.add prop
    peHost.onItemAdded = proc(parent, item: Obj) =
      if item of Component and Component(item).name.len == 0:
        Component(item).name = "miAdded" & $mm.items.count
    attachEditors(ins, peHost)

    ins.inspect(mm)
    check not designer.canUndo

    var ranOuter = false
    var ranNested = false
    peHost.runModal = proc(d: Form): ModalResult =
      let cd = CollectionDlgForm(d)
      if not ranOuter:
        ranOuter = true
        check cd.insp.designer == nil
        let added = MenuItem(cd.addItem())
        check added.name.len > 0

        # Designed form choices propagated (not IDE host choices)
        check cd.insp.choiceNames("action") == @["actSave", "actOpen"]
        check cd.insp.beginEdit("action", openList = false)
        check cd.insp.editCombo.comboItems == @["(none)", "actSave", "actOpen"]
        cd.insp.editCombo.itemIndex = 1
        check cd.insp.commitEdit()
        check added.action == saveAct

        # Name uniqueness check propagated via onPropertyChanging
        check not cd.insp.setValue("name", pvString("existingBtn"))
        check "duplicate name" in cd.insp.lastError
        check added.name != "existingBtn"
        check cd.insp.setValue("name", pvString("miFile"))
        check added.name == "miFile"

        # Handlers (knownHandlers + onGetHandlers) and onCreateHandler propagated
        cd.insp.tab = itEvents
        check cd.insp.beginEdit("onClick", openList = false)
        check "existingClick" in cd.insp.editCombo.comboItems
        check "formOpenClick" in cd.insp.editCombo.comboItems
        check "formSaveClick" in cd.insp.editCombo.comboItems
        cd.insp.cancelEdit()
        cd.insp.dispatchDouble(cd.insp.indexOfProp("onClick"))
        check handlerNameOf(added, "onClick") == "miFileClick"
        check createdHandlers == @["miFileClick"]

        # Font families and picker hooks propagated
        check "DesignProjFont" in cd.insp.fontFamilyItems
        check cd.insp.onEditColor != nil
        check cd.insp.onEditFont != nil

        # Nested collection editor (MenuItem.items) inherits context recursively
        cd.insp.tab = itProperties
        discard cd.insp.openExtra("items")

        # Deleting a transient item leaves designer undo untouched
        let transient = MenuItem(cd.addItem())
        check cd.insp.setValue("caption", pvString("Temp"))
        check transient.caption == "Temp"
        cd.deleteItem()

        d.freeWindow()
        mrOk
      else:
        ranNested = true
        check cd.insp.designer == nil
        let sub = MenuItem(cd.addItem())
        check cd.insp.choiceNames("action") == @["actSave", "actOpen"]
        check not cd.insp.setValue("name", pvString("existingBtn"))
        check "duplicate name" in cd.insp.lastError
        check cd.insp.setValue("name", pvString("miSubOpen"))
        check sub.name == "miSubOpen"
        cd.insp.tab = itEvents
        cd.insp.dispatchDouble(cd.insp.indexOfProp("onClick"))
        check handlerNameOf(sub, "onClick") == "miSubOpenClick"
        d.freeWindow()
        mrOk

    discard ins.openExtra("items")
    check ranOuter and ranNested
    check not designer.canUndo
    check mm.items.count == 1
    check mm.items[0].name == "miFile"
    check mm.items[0].count == 1
    check mm.items[0][0].name == "miSubOpen"
    check "action" in hostChanges and "name" in hostChanges and "onClick" in hostChanges

    designForm.freeWindow()

  test "focusControl and activeControl filter self and non-focusable controls":
    let f = newForm(nil, 460, 520)
    f.name = "MainForm"
    f.show()

    let lbl = newLabel(f, "&User", 10, 10)
    lbl.name = "lblUser"
    let otherLbl = newLabel(f, "Other", 10, 40)
    otherLbl.name = "lblOther"
    let pnl = newPanel(f, "", 10, 70, 120, 40)
    pnl.name = "pnlBox"
    let edit1 = newEdit(f, "", 10, 120, 120, 24)
    edit1.name = "edtUser"
    let btn1 = newButton(f, "OK", 10, 150, 80, 26)
    btn1.name = "btnOk"
    let disBtn = newButton(f, "Disabled", 100, 150, 80, 26)
    disBtn.name = "btnDisabled"
    disBtn.enabled = false
    let hidEdit = newEdit(f, "", 10, 185, 120, 24)
    hidEdit.name = "edtHidden"
    hidEdit.visible = false
    let cbDrop = newComboBox(f, csDropDown, 10, 215, 120, 26)
    cbDrop.name = "cbEditable"
    let cbList = newComboBox(f, csDropDownList, 10, 248, 120, 26)
    cbList.name = "cbList"
    let spin = newSpinEdit(f, 5, 10, 280, 80, 26)
    spin.name = "spCount"
    let bar = newToolBar(f)
    bar.name = "tbMain"
    let tbtn = newToolButton(bar, "Cut")
    tbtn.name = "tbCut"
    let pcHidden = newPageControl(f, 10, 320, 120, 60)
    pcHidden.name = "pcNoTabs"
    pcHidden.showTabs = false

    let insHost = newForm(nil, 360, 520)
    insHost.show()
    let ins = newObjectInspector(insHost, 10, 10, 340, 500)

    # 1. Label.focusControl via default walk
    ins.inspect(lbl)
    let fcDefault = ins.choiceNames("focusControl")
    check "edtUser" in fcDefault
    check "btnOk" in fcDefault
    check "cbEditable" in fcDefault
    check "cbList" in fcDefault
    check "spCount" in fcDefault
    check "lblUser" notin fcDefault
    check "lblOther" notin fcDefault
    check "pnlBox" notin fcDefault
    check "btnDisabled" notin fcDefault
    check "edtHidden" notin fcDefault
    check "tbMain" notin fcDefault
    check "tbCut" notin fcDefault
    check "pcNoTabs" notin fcDefault
    check "MainForm" notin fcDefault

    # 2. Label.focusControl via custom onGetChoices (still filtered)
    let allObjs = @[Obj(f), Obj(lbl), Obj(otherLbl), Obj(pnl), Obj(edit1), Obj(btn1),
                    Obj(disBtn), Obj(hidEdit), Obj(cbDrop), Obj(cbList), Obj(spin),
                    Obj(bar), Obj(tbtn), Obj(pcHidden)]
    ins.onGetChoices = proc(s: Control, t: Obj, prop: string): seq[Obj] = allObjs
    check ins.choiceNames("focusControl") == @["edtUser", "btnOk", "cbEditable", "cbList", "spCount"]
    check ins.beginEdit("focusControl", openList = false)
    check ins.editCombo.comboItems == @["(none)", "edtUser", "btnOk", "cbEditable", "cbList", "spCount"]
    ins.editCombo.itemIndex = 3
    check ins.commitEdit()
    check lbl.focusControl == Control(cbDrop)

    # 3. Form.activeControl filters Form itself and non-focusable controls
    ins.inspect(f)
    check ins.choiceNames("activeControl") == @["edtUser", "btnOk", "cbEditable", "cbList", "spCount"]
    ins.onGetChoices = nil
    let acDefault = ins.choiceNames("activeControl")
    check "edtUser" in acDefault and "cbEditable" in acDefault and "spCount" in acDefault
    check "MainForm" notin acDefault and "lblUser" notin acDefault and "pnlBox" notin acDefault
    check "btnDisabled" notin acDefault and "edtHidden" notin acDefault and "tbCut" notin acDefault
    check ins.beginEdit("activeControl", openList = false)
    var editIdx = -1
    for i in 0 ..< ins.editCombo.items.len:
      if ins.editCombo.items[i] == "edtUser": editIdx = i
    check editIdx > 0
    ins.editCombo.itemIndex = editIdx
    check ins.commitEdit()
    check f.activeControl == Control(edit1)

  test "PageControl.activePage choices are scoped to the target PageControl's own TabSheets":
    let f = newForm(nil, 460, 420)
    f.name = "PagesForm"
    f.show()

    let pc1 = newPageControl(f, 10, 10, 200, 180)
    pc1.name = "pc1"
    let s1a = newTabSheet(pc1, "One")
    s1a.name = "sheet1A"
    let s1b = newTabSheet(pc1, "Two")
    s1b.name = "sheet1B"

    let innerPc = newPageControl(s1a, 4, 4, 140, 100)
    innerPc.name = "innerPc"
    let innerSheet = newTabSheet(innerPc, "Inner")
    innerSheet.name = "sheetInner"

    let pc2 = newPageControl(f, 220, 10, 200, 180)
    pc2.name = "pc2"
    let s2a = newTabSheet(pc2, "Alpha")
    s2a.name = "sheet2A"
    let s2b = newTabSheet(pc2, "Beta")
    s2b.name = "sheet2B"

    let insHost = newForm(nil, 360, 480)
    insHost.show()
    let ins = newObjectInspector(insHost, 10, 10, 340, 460)

    # Default walk scoping
    ins.inspect(pc1)
    check ins.choiceNames("activePage") == @["sheet1A", "sheet1B"]
    ins.inspect(pc2)
    check ins.choiceNames("activePage") == @["sheet2A", "sheet2B"]
    ins.inspect(innerPc)
    check ins.choiceNames("activePage") == @["sheetInner"]

    # Custom onGetChoices returning ALL sheets on the form is still scoped
    ins.onGetChoices = proc(s: Control, t: Obj, prop: string): seq[Obj] =
      @[Obj(pc1), Obj(s1a), Obj(s1b), Obj(innerPc), Obj(innerSheet), Obj(pc2), Obj(s2a), Obj(s2b)]
    ins.inspect(pc1)
    check ins.choiceNames("activePage") == @["sheet1A", "sheet1B"]
    check ins.beginEdit("activePage", openList = false)
    check ins.editCombo.comboItems == @["(none)", "sheet1A", "sheet1B"]
    ins.editCombo.itemIndex = 2
    check ins.commitEdit()
    check pc1.activePage == s1b

    # Multi-selection of two distinct PageControls offers no shared page
    ins.inspect([Obj(pc1), Obj(pc2)])
    check ins.choiceNames("activePage").len == 0

  test "thumbnail imageIndex chooser resolves direct and parent ImageLists and falls back when unlinked":
    let f = newForm(nil, 520, 520)
    f.name = "IconsForm"
    f.show()

    let il1 = newImageList(16, 16, f)
    il1.name = "ilMain"
    il1.add makeIcon(hex"#ef4444", "icons/red.png")
    il1.add makeIcon(hex"#22c55e")
    il1.add makeIcon(hex"#3b82f6", "icons/blue.png")

    let il2 = newImageList(16, 16, f)
    il2.name = "ilOther"
    il2.add makeIcon(hex"#eab308", "icons/yellow.png")

    let ins = newObjectInspector(f, 10, 10, 340, 480)

    # 1. Button with direct images property
    let btn = newButton(f, "Save", 360, 10, 100, 28)
    btn.name = "btnSave"
    ins.inspect(btn)
    check linkedImageList(btn) == nil
    check ins.linkedImageList() == nil
    # Unlinked -> plain integer Edit
    check ins.beginEdit("imageIndex", openList = false)
    check ins.editText.visible
    check not ins.editCombo.visible
    ins.cancelEdit()

    # Link ImageList -> owner-drawn thumbnail ComboBox
    btn.images = il1
    check linkedImageList(btn) == il1
    check ins.linkedImageList() == il1
    check ins.beginEdit("imageIndex", openList = true)
    check ins.editCombo.visible
    check ins.editCombo.dropStyle == lbOwnerDraw
    check ins.editCombo.comboItems == @["-1 (none)", "0: icons/red.png", "1", "2: icons/blue.png"]
    check ins.editCombo.itemIndex == 0
    check ins.editCombo.droppedDown
    # Paint with dropdown open and in both themes
    f.settle()
    ins.editCombo.itemIndex = 2
    check ins.commitEdit()
    check btn.imageIndex == 1
    check ins.valueTextOf("imageIndex") == "1"
    f.settle()
    setTheme(themeDark())
    f.invalidate()
    f.settle()
    setTheme(themeLight())

    # Manual numeric typing works and invalid text is rejected
    check ins.beginEdit("imageIndex", openList = false)
    ins.editCombo.text = "2"
    check ins.commitEdit()
    check btn.imageIndex == 2
    check ins.beginEdit("imageIndex", openList = false)
    ins.editCombo.text = "bad"
    check not ins.commitEdit()
    check "not a whole number" in ins.lastError
    check btn.imageIndex == 2
    ins.cancelEdit()

    # Selecting -1 (none) resets imageIndex to -1
    check ins.beginEdit("imageIndex", openList = false)
    ins.editCombo.itemIndex = 0
    check ins.commitEdit()
    check btn.imageIndex == -1

    # 2. DockPanel direct images
    let dp = newDockPanel(f)
    dp.caption = "Output"
    dp.name = "dpOut"
    dp.images = il1
    check linkedImageList(dp) == il1
    ins.inspect(dp)
    check ins.beginEdit("imageIndex", openList = false)
    check ins.editCombo.visible and ins.editCombo.dropStyle == lbOwnerDraw
    ins.editCombo.itemIndex = 1
    check ins.commitEdit()
    check dp.imageIndex == 0

    # 3. Parent ToolBar.images -> ToolButton.imageIndex (direct + collection editor)
    let tb = newToolBar(f)
    tb.name = "toolBar"
    tb.images = il1
    let tbtn1 = newToolButton(tb, "New")
    tbtn1.name = "tbNew"
    let tbtn2 = newToolButton(tb, "Open")
    tbtn2.name = "tbOpen"
    check linkedImageList(tbtn1) == il1
    ins.inspect([Obj(tbtn1), Obj(tbtn2)])
    check ins.linkedImageList() == il1
    check ins.beginEdit("imageIndex", openList = false)
    check ins.editCombo.visible and ins.editCombo.dropStyle == lbOwnerDraw
    ins.editCombo.itemIndex = 3
    check ins.commitEdit()
    check tbtn1.imageIndex == 2 and tbtn2.imageIndex == 2

    # Different ImageLists in multi-selection fall back to plain Edit
    let btn2 = newButton(f, "Other", 360, 50, 100, 28)
    btn2.name = "btnOther"
    btn2.images = il2
    ins.inspect([Obj(btn), Obj(btn2)])
    check ins.linkedImageList() == nil
    check ins.beginEdit("imageIndex", openList = false)
    check ins.editText.visible and not ins.editCombo.visible
    ins.cancelEdit()

    # 4. Parent MainMenu & PopupMenu (including nested submenu) -> MenuItem.imageIndex
    let mm = newMainMenu(f)
    mm.name = "mm"
    mm.images = il1
    let topItem = mm.addItem("File")
    topItem.name = "miFile"
    let subItem = topItem.addItem("Export")
    subItem.name = "miExport"
    check linkedImageList(topItem) == il1
    check linkedImageList(subItem) == il1

    let pm = newPopupMenu(f)
    pm.name = "pm"
    pm.images = il2
    let popItem = pm.addItem("Copy")
    popItem.name = "miCopy"
    check linkedImageList(popItem) == il2

    # Verify inside CollectionDlgForm's embedded inspector
    let peHost = newPropEditorHost()
    let menuDlg = newCollectionDlg(peHost, mm, classByName("MainMenu").findProp("items"), source = ins)
    check menuDlg.insp.linkedImageList() == il1
    check menuDlg.insp.beginEdit("imageIndex", openList = false)
    check menuDlg.insp.editCombo.visible and menuDlg.insp.editCombo.dropStyle == lbOwnerDraw
    menuDlg.insp.editCombo.itemIndex = 1
    check menuDlg.insp.commitEdit()
    check topItem.imageIndex == 0
    menuDlg.freeWindow()

    # 5. Parent ActionList.images -> Action.imageIndex
    let al = newActionList(f)
    al.name = "al"
    al.images = il1
    let act = newAction(al, "Build")
    act.name = "actBuild"
    check linkedImageList(act) == il1
    ins.inspect(act)
    check ins.beginEdit("imageIndex", openList = false)
    check ins.editCombo.visible and ins.editCombo.dropStyle == lbOwnerDraw
    ins.editCombo.itemIndex = 2
    check ins.commitEdit()
    check act.imageIndex == 1

    # 6. TrayIcon direct images -> TrayIcon.imageIndex
    let ti = newTrayIcon(f)
    ti.name = "tray"
    ti.images = il1
    check linkedImageList(ti) == il1
    ins.inspect(ti)
    check ins.beginEdit("imageIndex", openList = false)
    check ins.editCombo.visible and ins.editCombo.dropStyle == lbOwnerDraw
    ins.editCombo.itemIndex = 1
    check ins.commitEdit()
    check ti.imageIndex == 0

  test "ObjectInspector.target is registered safely via inspect and round-trips in NFM":
    let ci = classByName("ObjectInspector")
    check ci != nil
    let tp = ci.findProp("target")
    check tp != nil
    check tp.kind == pkObject
    check tp.typeName == "Component"

    let f = newForm(nil, 520, 480)
    f.name = "HostForm"
    f.show()

    let btn = newButton(f, "InspectMe", 10, 10, 100, 28)
    btn.name = "targetBtn"
    let tmr = newTimer(f, 500)
    tmr.name = "targetTimer"

    # Declare insTarget BEFORE forwardBtn to also test forward references in NFM
    let insTarget = newObjectInspector(f, 10, 50, 220, 380)
    insTarget.name = "insTarget"
    let forwardBtn = newButton(f, "Forward", 120, 10, 100, 28)
    forwardBtn.name = "forwardBtn"

    # Default is nil
    check insTarget.target == nil
    check isDefault(insTarget, tp)

    # Setting target delegates to inspect
    insTarget.target = btn
    check insTarget.target == Component(btn)
    check insTarget.targets == @[Obj(btn)]
    check insTarget.valueTextOf("caption") == "InspectMe"
    check not isDefault(insTarget, tp)

    # Self-inspection and internal descendant inspection are safely ignored
    insTarget.target = Component(insTarget)
    check insTarget.target == Component(btn)
    insTarget.target = Component(insTarget.editText)
    check insTarget.target == Component(btn)

    # Inspecting insTarget from an outer inspector excludes insTarget itself
    let outer = newObjectInspector(f, 250, 50, 250, 380)
    outer.name = "outerIns"
    let designer = newFormDesigner(f, attachNow = false)
    outer.designer = designer
    outer.inspect(insTarget)
    let choices = outer.choiceNames("target")
    check "targetBtn" in choices
    check "targetTimer" in choices
    check "forwardBtn" in choices
    check "insTarget" notin choices

    check outer.beginEdit("target", openList = false)
    var fwdIdx = -1
    for i in 0 ..< outer.editCombo.items.len:
      if outer.editCombo.items[i] == "forwardBtn": fwdIdx = i
    check fwdIdx > 0
    outer.editCombo.itemIndex = fwdIdx
    check outer.commitEdit()
    check insTarget.target == Component(forwardBtn)
    check insTarget.valueTextOf("caption") == "Forward"

    # Undo/redo through FormDesigner restores target cleanly
    check designer.undo()
    check insTarget.target == Component(btn)
    check designer.redo()
    check insTarget.target == Component(forwardBtn)

    # NFM round-trip with forward reference (insTarget declared before forwardBtn)
    let saved = formToNfm(f)
    check "(target forwardBtn)" in saved
    let loaded = loadNfm(saved)
    let loadedIns = ObjectInspector(loaded.findComponent("insTarget"))
    let loadedFwd = Button(loaded.findComponent("forwardBtn"))
    check loadedIns != nil and loadedFwd != nil
    check loadedIns.target == Component(loadedFwd)
    check loadedIns.valueTextOf("caption") == "Forward"

    # Clearing target sets empty selection and restores default
    insTarget.target = nil
    check insTarget.target == nil
    check insTarget.targets.len == 0
    check isDefault(insTarget, tp)
    loaded.free()

  test "grid properties apply only to children of grids":
    let f = newForm()
    defer: f.free()
    let a = newButton(newGridPanel(f))
    let b = newButton(f)
    let ins = newObjectInspector(f)
    ins.inspect(a)
    check ins.indexOfProp("gridRow") >= 0
    ins.inspect([Obj(a), Obj(b)])
    check ins.indexOfProp("gridRow") == -1
    ins.inspect(b)
    check ins.indexOfProp("gridColumn") == -1
