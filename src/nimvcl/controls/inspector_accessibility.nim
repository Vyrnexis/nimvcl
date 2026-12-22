# Included by inspector.nim so importing the core snapshot API does not
# pull in the optional property registry and form designer.
import ../core/accessibility

proc isInspectorSecretRow(ins: ObjectInspector, key: string): bool =
  if key != "text": return false
  for target in ins.targets:
    if target of Edit and Edit(target).password: return true
  result = false

proc inspectorRowAction(ins: ObjectInspector, rowIdx: int, key: string,
                        expandable: bool): proc() {.closure.} =
  result = proc() =
    if ins.isVisible and ins.isEnabled and rowIdx < ins.rowCount and
       ins.rowName(rowIdx) == key:
      ins.fHeaderFocus = hpNone
      ins.selectRow(rowIdx)
      if expandable:
        ins.setExpanded(key, not ins.isExpanded(key))

proc inspectorProvider(c: Control, node: var A11yNode,
                           items: var seq[A11yVirtualItem]): bool =
  ## Keep in-place editor buffers private even when inspecting a password field.
  if c.parent != nil and c.parent of ObjectInspector:
    let ins = ObjectInspector(c.parent)
    if c == ins.editText or c == ins.editCombo:
      node.role = if c == ins.editText: arTextField else: arComboBox
      node.value = ""
      if ins.editing and ins.editRow in 0 ..< ins.rowCount and
         isInspectorSecretRow(ins, ins.rowName(ins.editRow)):
        node.states.incl asPassword
      return true
  if c.parent != nil and c.parent.parent != nil and c.parent.parent of ObjectInspector:
    let ins = ObjectInspector(c.parent.parent)
    if c.parent == ins.editCombo:
      node.role = arTextField
      node.value = ""
      if ins.editing and ins.editRow in 0 ..< ins.rowCount and
         isInspectorSecretRow(ins, ins.rowName(ins.editRow)):
        node.states.incl asPassword
      return true
  if not (c of ObjectInspector): return false
  let ins = ObjectInspector(c)
  node.role = arTree
  node.name = if c.name.len > 0: c.name else: "Object Inspector"
  node.activatable = false

  var propTab = A11yVirtualItem(
    keyName: "header:properties", role: arTab, name: "Properties",
    bounds: ins.tabRect(itProperties), positionInSet: 1, setSize: 2)
  if ins.tab == itProperties: propTab.states.incl asSelected
  if ins.isEnabled: propTab.states.incl asFocusable
  propTab.action = proc() =
    if ins.isVisible and ins.isEnabled: ins.tab = itProperties
  if ins.focused and ins.fHeaderFocus == hpProperties: propTab.states.incl asFocused
  items.add propTab

  var evTab = A11yVirtualItem(
    keyName: "header:events", role: arTab, name: "Events",
    bounds: ins.tabRect(itEvents), positionInSet: 2, setSize: 2)
  if ins.tab == itEvents: evTab.states.incl asSelected
  if ins.isEnabled: evTab.states.incl asFocusable
  evTab.action = proc() =
    if ins.isVisible and ins.isEnabled: ins.tab = itEvents
  if ins.focused and ins.fHeaderFocus == hpEvents: evTab.states.incl asFocused
  items.add evTab

  var sortBtn = A11yVirtualItem(
    keyName: "header:toggle", role: arButton,
    name: if ins.sortedFlat: "A-Z" else: "Groups",
    bounds: ins.toggleRect())
  if ins.sortedFlat: sortBtn.states.incl asPressed
  if ins.isEnabled: sortBtn.states.incl asFocusable
  sortBtn.action = proc() =
    if ins.isVisible and ins.isEnabled: ins.sortedFlat = not ins.sortedFlat
  if ins.focused and ins.fHeaderFocus == hpToggle: sortBtn.states.incl asFocused
  items.add sortBtn

  let vp = ins.viewport
  let total = ins.rowCount
  let insFocused = ins.focused and not ins.editing and ins.fHeaderFocus == hpNone
  for i in 0 ..< total:
    let vis = ins.rowRect(i).intersect(vp)
    if vis.isEmpty: continue
    let row = ins.fRows[i]
    let key = row.key
    let isCat = row.kind == rkCategory
    let isSecret = ins.isInspectorSecretRow(key)
    let expandable = isCat or row.expandable
    var it = A11yVirtualItem(
      keyName: key, role: arTreeItem,
      name: if isCat: categoryName(row.cat) else: key,
      value: if isCat or isSecret: "" else: ins.valueTextOf(key),
      bounds: vis, positionInSet: i + 1, setSize: total)
    if ins.isEnabled: it.states.incl asFocusable
    if i == ins.selectedRow:
      it.states.incl asSelected
      if insFocused: it.states.incl asFocused
    if expandable and row.expanded:
      it.states.incl asExpanded
    if isSecret:
      it.states.incl asPassword
    it.action = inspectorRowAction(ins, i, key, expandable)
    items.add it
  true

registerA11yProvider(inspectorProvider)
