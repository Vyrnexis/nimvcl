## Every public property and event of a component is in the property registry,
## or in `Exceptions` with the reason why a designer does not offer it.
##
## The sources are scanned as text: a property is an exported setter
## (``proc `x=`*(c: Class, v: T)``) or an exported field of a class.

import std/[unittest, os, strutils, tables, sets, algorithm]
import nimvcl
import nimvcl/dsl/[props_std, nfm]

const
  Src = currentSourcePath.parentDir.parentDir / "src" / "nimvcl"

  Exceptions: seq[tuple[reason: string, names: seq[string]]] = @[
    ("what the user is doing now, not a setting", @[
      "Edit.caretPos", "Edit.selStart", "Edit.selLength", "Edit.modified",
      "Memo.caretPos", "Memo.selStart", "Memo.selLength", "Memo.selText",
      "Memo.modified", "PopupMenu.popupComponent",
      "CodeEdit.caretPos", "CodeEdit.selection", "CodeEdit.modified",
      "CodeEdit.overwrite", "CodeEdit.hasBom",
      "ListBox.topIndex", "ListBox.selectedValue", "ComboBox.selectedValue", "ListView.itemIndex", "TreeView.selected", "TreeView.dropTarget",
      "DrawGrid.col", "DrawGrid.row", "DrawGrid.leftCol", "DrawGrid.topRow",
      "RichView.scrollY", "ColorSwatchGrid.focusedIndex", "Form.modalResult",
      "Control.errorText", "Control.inputBlocked", "DataSource.index"]),
    ("set through another registered property", @[
      "Edit.textHint", "Memo.textHint",             # placeholder
      "Label.textColor", "Panel.textColor", "Control.fontColor",   # font
      "Memo.text",                                  # lines
      "ListView.itemLines", "TreeView.nodeLines",   # items
      "StringGrid.cellLines", "StringGrid.colAlignmentsText",
      "DrawGrid.colWidthsText", "DrawGrid.rowHeightsText",
      "DrawGrid.colEditorsText", "DrawGrid.colPickListsLines",
      "ListBox.checks",                             # CheckListBox.checkedIndexLines
      "PageControl.activePageIndex",                # tabIndex
      "SimpleChart.values", "SimpleChart.pointColors",     # valueLines, pointColorLines
      "ColorDialog.presets", "ColorPicker.presets", "ColorSwatchGrid.presets",
      "FileDialogBase.multiSelect", "FileDialogBase.filters",   # by the descendants
      "Control.popupMenuRef",                       # popupMenu
      "ScrollBox.contentSize"]),                    # autoContentSize
    ("every control has it; the classes that show it register it", @[
      "Control.caption", "Control.text", "Control.dataSource",
      "Control.dataField", "ShortcutEdit.text"]),
    ("follows the language until code sets it", @[
      "CodeEdit.highlighter", "CodeEdit.lineComment", "CodeEdit.indentAfter",
      "CodeEdit.foldKinds"]),
    ("a value only code can make", @[
      "CodeEdit.markerPainter", "CodeEdit.gotoLineDialog", "ToolButton.glyph",
      "RichView.document", "Form.theme", "ColorDialog.runModal",
      "FontDialog.runModal", "PrintDialog.listPrinters", "DataSource.data"]),
    ("inherited from the menu's own images", @["MenuItem.images"]),
    ("the result of running the dialog", @["FileDialogBase.files"]),
    ("the place in the form, which the form file's nesting gives", @[
      "Control.parent", "Control.host", "Component.owner", "Component.components",
      "Form.menuBar", "Form.popupMenus", "DockPanel.content"]),
    ("bookkeeping of the form file and the designer", @[
      "Component.handlerNames", "Component.handlerOverrides", "Component.inherited",
      "Component.ancestorFile", "Component.ancestorPath", "Component.actionLink",
      "Component.designLeft", "Component.designTop", "Component.designClass",
      "Control.designRect", "Control.designBase", "Control.designBaseSet",
      "Container.designSet", "Container.designSize",
      "Frame.sourceNif", "Frame.sourceChildren", "Frame.sourceDefaults"]),
    ("the state of the layout", @[
      "Container.needsLayout", "Container.childNeedsLayout", "Container.layouting",
      "Container.lastLayoutSize", "Container.layoutInitialized",
      "Container.scrollOffset"]),
    ("a part of a composite control", @[
      "EditBase.edit", "SpinEdit.buttons",
      "FloatSpinEdit.upButton", "FloatSpinEdit.downButton",
      "FileNameEdit.button",
      "DirectoryEdit.button",
      "DateEdit.button", "TimeEdit.buttons",
      "ColorPicker.preview", "ColorPicker.swatches", "ColorPicker.presetsLbl",
      "ColorPicker.hexLbl", "ColorPicker.hexEdit", "ColorPicker.errorLbl",
      "ColorPicker.rLbl", "ColorPicker.rSpin", "ColorPicker.gLbl",
      "ColorPicker.gSpin", "ColorPicker.bLbl", "ColorPicker.bSpin",
      "ColorPicker.aLbl", "ColorPicker.aSpin",
      "FindBar.findEdit", "FindBar.replaceEdit", "FindBar.caseBtn",
      "FindBar.wordBtn", "FindBar.regexBtn", "FindBar.prevBtn", "FindBar.nextBtn",
      "FindBar.closeBtn", "FindBar.expandBtn", "FindBar.replaceBtn",
      "FindBar.replaceAllBtn", "FindBar.targetLink"]),
    ("wired in code by a program that contains a designer", @[
      "ObjectInspector.designer", "ObjectInspector.isOverridden",
      "ObjectInspector.knownHandlers", "ObjectInspector.onContextMenu",
      "ObjectInspector.onCreateHandler", "ObjectInspector.onEditColor",
      "ObjectInspector.onEditExtra", "ObjectInspector.onEditFont",
      "ObjectInspector.onGetChoices", "ObjectInspector.onGetFontFamilies",
      "ObjectInspector.onGetHandlers", "ObjectInspector.onPropertyChanged",
      "ObjectInspector.onPropertyChangedEx", "ObjectInspector.onPropertyChanging",
      "ObjectInspector.onSelectionChanged", "ObjectInspector.showClippedHints",
      "ObjectInspector.tab"])]

  UnregisteredClasses: seq[tuple[reason: string, names: seq[string]]] = @[
    ("a base class without properties of its own", @["ClickableControl"]),
    ("a part of a composite control", @[
      "BarButton", "BarEdit", "SpinButtons", "EditBase", "EditBaseField",
      "DockSplit", "DockTabs"]),
    ("made by the library", @["HintPanel", "NonVisualTile", "SuggestList", "CompletionList"])]

loadForm Registered, "nfm/registration.nif"

proc filesDropped(self: Registered, sender: Form, files: seq[string]) = discard
proc rowText(self: Registered, sender: Control, index: int): string = "row " & $index
proc drawRow(self: Registered, sender: Control, canvas: Canvas, index: int,
             rect: RectF, state: ItemStates) = discard
proc fillItem(self: Registered, sender: Control, item: ListItem) =
  item.caption = "item " & $item.index
proc hovered(self: Registered, e: CodeEdit, pos: CodePos, area: HoverArea, pt: PointF) = discard

type
  Found = object
    props: OrderedTable[string, string]      ## "Class.prop" -> file:line
    parents: Table[string, string]           ## every `X* = ref object of Y`

func ident(s: string, start: int): string =
  var i = start
  while i < s.len and s[i] in IdentChars: inc i
  s[start ..< i]

proc scan(path: string, found: var Found) =
  let rel = path.extractFilename
  var cls = ""                               # the class whose fields we are in
  var lineNo = 0
  for line in lines(path):
    inc lineNo
    let place = rel & ":" & $lineNo
    let code = line.strip
    let indent = line.len - line.strip(trailing = false).len
    if cls.len > 0 and code.len > 0 and indent <= 2 and not code.startsWith("#"):
      cls = ""
    let refAt = code.find("ref object of ")
    if refAt > 0 and code[0] in IdentStartChars and '=' in code[0 ..< refAt]:
      let name = ident(code, 0)
      if name.len < code.len and code[name.len] == '*':
        cls = name
        found.parents[name] = ident(code, refAt + "ref object of ".len)
      continue
    if cls.len > 0 and indent > 2 and code[0] in IdentStartChars:
      let colon = code.find(':')
      if colon > 0:
        for part in code[0 ..< colon].split(','):
          let field = part.strip
          if field.endsWith("*"):
            found.props[cls & "." & field[0 .. ^2]] = place
      continue
    if (line.startsWith("proc `") or line.startsWith("method `")) and "=`*" in line:
      let tick = line.find('`') + 1
      let prop = ident(line, tick)
      if not line.continuesWith("=`*", tick + prop.len): continue   # `[]=`, `==`
      let open = line.find('(', tick)
      let typeAt = line.find(": ", open) + 2
      var owners = @[ident(line, typeAt)]
      # `d: OpenDialog | SaveDialog`
      let bar = line.find(" | ", typeAt)
      if bar > 0 and bar < line.find(',', typeAt): owners.add ident(line, bar + 3)
      for owner in owners: found.props[owner & "." & prop] = place

proc isComponent(found: Found, cls: string): bool =
  var c = cls
  while c.len > 0:
    if c == "Component": return true
    c = found.parents.getOrDefault(c)
  false

suite "designer registration":
  var found = Found()
  for dir in ["core", "controls"]:
    for f in walkFiles(Src / dir / "*.nim"): scan(f, found)

  var byType: Table[string, ClassInfo]
  for ci in allClasses(): byType[ci.nimType] = ci

  test "the scan sees setters, fields and classes":
    for p in ["Control.left", "Button.isDefault", "ListBox.itemIndex", "Edit.onChange",
              "OpenDialog.filterItems", "SaveDialog.filterItems"]:
      check p in found.props
    check found.isComponent("Button") and not found.isComponent("ListColumn")

  test "every public property is registered or a listed exception":
    var excepted = initHashSet[string]()
    for (reason, names) in Exceptions:
      check reason.len > 0
      for n in names:
        checkpoint n
        check n in found.props                 # gone or renamed: remove it here
        check not excepted.containsOrIncl(n)
    var missing: seq[string]
    for name, place in found.props:
      let dot = name.find('.')
      let ci = byType.getOrDefault(name[0 ..< dot])
      if ci == nil: continue
      let registered = ci.findProp(name[dot + 1 .. ^1]) != nil
      if name in excepted:
        checkpoint name & " is registered, so it is no exception"
        check not registered
      elif not registered: missing.add name & "  (" & place & ")"
    missing.sort()
    if missing.len > 0: checkpoint "not registered:\n  " & missing.join("\n  ")
    check missing.len == 0

  test "every public component class is registered or a listed exception":
    var excepted = initHashSet[string]()
    for (reason, names) in UnregisteredClasses:
      check reason.len > 0
      for n in names:
        checkpoint n
        check n in found.parents and n notin byType
        excepted.incl n
    var missing: seq[string]
    for cls in found.parents.keys:
      if found.isComponent(cls) and cls notin byType and cls notin excepted:
        missing.add cls
    missing.sort()
    if missing.len > 0: checkpoint "not registered: " & missing.join(", ")
    check missing.len == 0

  test "the registered properties load from a form file":
    let f = newRegistered()
    check f.keyPreview and f.onDropFiles != nil
    check f.lb.count == 5 and f.lb.itemText(4) == "row 4" and f.lb.onDrawItem != nil
    check f.lv.ownerData and f.lv.itemsCount == 7       # the mode is set first
    check f.cb.placeholder == "Search" and f.cb.edit.maxLength == 3
    check f.sg.colAlignments[1] == taRight and f.sg.colAlignments[2] == taLeft and
          f.sg.colAlignments[3] == taCenter
    check f.sg.colAlignmentsText == "taLeft, taRight, taLeft, taCenter"
    check f.values.colWidth(0) == 120 and f.values.colWidth(1) == 80
    check f.ce.language == "json"
    check f.ce.text == "a\nb" and f.ce.lineEnding == leCRLF
    check f.ce.encoding == teUtf16LE and not f.ce.modified
    check f.ce.stickyScroll and f.ce.showMinimap and f.ce.onHover != nil

  test "the run-time loader sets the same, and the writer keeps it":
    let text = readFile(currentSourcePath.parentDir / "nfm" / "registration.nif")
    let f = loadNfm(text, nil, nil, "registration.nif")
    let g = loadNfm(formToNfm(f))
    for form in [f, g]:
      let values = ValueListEditor(form.findComponent("values"))
      check values.colWidth(0) == 120 and values.colWidth(1) == 80
      let ce = CodeEdit(form.findComponent("ce"))
      check ce.language == "json"
      check ce.text == "a\nb" and ce.lineEnding == leCRLF
      check ce.encoding == teUtf16LE and not ce.modified
      let lb = ListBox(form.findComponent("lb"))
      check form.keyPreview and lb.virtualCount == 5      # no handler: not virtual yet
      check handlerNameOf(lb, "onData") == "rowText"
      let lv = ListView(form.findComponent("lv"))
      check lv.ownerData and lv.itemsCount == 7
      check ComboBox(form.findComponent("cb")).maxLength == 3
      let sg = StringGrid(form.findComponent("sg"))
      check sg.colAlignmentsText == "taLeft, taRight, taLeft, taCenter"

  test "column alignments as text":
    let g = newStringGrid(nil)
    check g.colAlignmentsText == ""
    g.colAlignments[1] = taRight
    check g.colAlignmentsText == "taLeft, taRight"
    g.colAlignmentsText = "TACENTER, bogus"
    check g.colAlignments[0] == taCenter and g.colAlignments[1] == taLeft
    g.colAlignmentsText = ""
    check g.colAlignments[0] == taLeft

  test "a chosen language survives the file name's guess":
    for language in ["text", "json"]:
      let f = newForm(nil)
      let e = newCodeEdit(f)
      e.name = "e"
      e.fileName = "a.nim"
      e.language = language
      let g = loadNfm(formToNfm(f))
      check CodeEdit(g.findComponent("e")).language == language
