## `ValueListEditor` (VCL TValueListEditor): a two-column key/value editor
## built on `StringGrid` with an optional title row, per-key editor kinds and
## pick lists, and configurable key editing rules (`keyOptions`).
##
## Rows are exposed as `key=value` lines in `strings` (the property saved in
## form files) and by key in `values[key]`. Writing an unknown key appends a
## row; writing `""` keeps the row. `itemEditors[key]` and
## `itemPickLists[key]` attach editor kinds and drop-down lists to keys, so
## they survive row insertions, deletions and reordering.
##
## `keyOptions`:
## * `koEdit`:   allow editing the key column (column 0)
## * `koAdd`:    Down on the last row or Insert appends an empty row
## * `koDelete`: Ctrl+Delete deletes the current row
## * `koUnique`: refuse empty or duplicate keys through `validateCell`
##
## `stretchValue` (default) makes the value column fill the width, until the
## user drags its border.

import std/[tables, strutils]
import ./common, ./grids

type
  KeyOption* = enum
    koEdit, koAdd, koDelete, koUnique
  KeyOptions* = set[KeyOption]

  ValueListEditor* = ref object of StringGrid
    fKeyOptions: KeyOptions
    fShowTitles: bool
    fTitleCaptions: seq[string]
    fItemEditors: Table[string, GridEditorKind]
    fItemPickLists: Table[string, seq[string]]
    fStretch: bool
    fAutoSizing: bool
    fStringsQuiet: int
    onStringsChange*: NotifyEvent

  ValueListValuesProxy* = object
    v: ValueListEditor

  ValueListKeysProxy* = object
    v: ValueListEditor

  ValueListEditorsProxy* = object
    v: ValueListEditor

  ValueListPickListsProxy* = object
    v: ValueListEditor

func firstDataRow(v: ValueListEditor): int =
  if v.fShowTitles: 1 else: 0

proc fitValueColumn(v: ValueListEditor)

proc stringsChanged(v: ValueListEditor) =
  v.fitValueColumn()                    # a scroll bar may have come or gone
  let h = v.onStringsChange
  if h != nil: h(v)

proc applyTitles(v: ValueListEditor) =
  if not v.fShowTitles or v.rowCount == 0: return
  let c0 = if v.fTitleCaptions.len > 0: v.fTitleCaptions[0] else: "Key"
  let c1 = if v.fTitleCaptions.len > 1: v.fTitleCaptions[1] else: "Value"
  v.cells[0, 0] = c0
  v.cells[1, 0] = c1

proc fitValueColumn(v: ValueListEditor) =
  if not v.fStretch or v.fAutoSizing or v.colCount < 2: return
  let avail = v.viewport.w
  # Even a fully obscured viewport must drop the previous stretched width.
  let vw = max(avail - v.colWidth(0), v.minColWidth)
  v.fAutoSizing = true
  try:
    v.setColWidth(1, vw)
  finally:
    v.fAutoSizing = false

func stretchValue*(v: ValueListEditor): bool = v.fStretch
proc `stretchValue=`*(v: ValueListEditor, on: bool) =
  ## The value column fills the width (default). Dragging its border turns it off.
  v.fStretch = on
  v.fitValueColumn()

proc findKey*(v: ValueListEditor, key: string): int =
  ## Row index of the first entry with `key`, or -1 if absent.
  for r in v.firstDataRow ..< v.rowCount:
    if v.cells[0, r] == key: return r
  -1

func splitKeyValue(line: string): (string, string) =
  let eq = line.find('=')
  if eq >= 0: (line[0 ..< eq], line[eq + 1 .. ^1])
  else: (line, "")

proc strings*(v: ValueListEditor): seq[string] =
  ## The key/value pairs as `"key=value"` lines.
  result = @[]
  for r in v.firstDataRow ..< v.rowCount:
    result.add v.cells[0, r] & "=" & v.cells[1, r]

proc `strings=`*(v: ValueListEditor, lines: seq[string]) =
  ## Replaces all data rows from `"key=value"` lines.
  v.endEdit(false)
  let first = v.firstDataRow
  inc v.fStringsQuiet
  try:
    v.rowCount = first + lines.len
    v.applyTitles()
    for i, line in lines:
      let (k, val) = splitKeyValue(line)
      v.cells[0, first + i] = k
      v.cells[1, first + i] = val
  finally:
    dec v.fStringsQuiet
  v.invalidate()
  v.stringsChanged()

func keyOptions*(v: ValueListEditor): KeyOptions = v.fKeyOptions
proc `keyOptions=`*(v: ValueListEditor, opts: KeyOptions) =
  v.fKeyOptions = opts
  if koEdit notin opts and v.editing and v.editCell.col == 0:
    v.endEdit(false)
  v.invalidate()

func showTitles*(v: ValueListEditor): bool = v.fShowTitles
proc `showTitles=`*(v: ValueListEditor, show: bool) =
  if show == v.fShowTitles: return
  let saved = v.strings
  v.fShowTitles = show
  v.fixedRows = if show: 1 else: 0
  inc v.fStringsQuiet
  try:
    let first = v.firstDataRow
    v.rowCount = first + saved.len
    v.applyTitles()
    for i, line in saved:
      let (k, val) = splitKeyValue(line)
      v.cells[0, first + i] = k
      v.cells[1, first + i] = val
  finally:
    dec v.fStringsQuiet
  v.invalidate()

func titleCaptions*(v: ValueListEditor): seq[string] = v.fTitleCaptions
proc `titleCaptions=`*(v: ValueListEditor, captions: seq[string]) =
  v.fTitleCaptions = @[]
  v.fTitleCaptions.add(if captions.len > 0: captions[0] else: "Key")
  v.fTitleCaptions.add(if captions.len > 1: captions[1] else: "Value")
  v.applyTitles()
  v.invalidate()

func values*(v: ValueListEditor): ValueListValuesProxy = ValueListValuesProxy(v: v)
proc `[]`*(p: ValueListValuesProxy, key: string): string =
  let r = p.v.findKey(key)
  if r >= 0: p.v.cells[1, r] else: ""
proc `[]=`*(p: ValueListValuesProxy, key, val: string) =
  let r = p.v.findKey(key)
  if r >= 0:
    if p.v.cells[1, r] == val: return
    p.v.cells[1, r] = val
  else:
    let nr = p.v.rowCount
    inc p.v.fStringsQuiet
    try:
      p.v.rowCount = nr + 1
      p.v.cells[0, nr] = key
      p.v.cells[1, nr] = val
    finally:
      dec p.v.fStringsQuiet
  p.v.stringsChanged()

func keys*(v: ValueListEditor): ValueListKeysProxy = ValueListKeysProxy(v: v)
proc `[]`*(p: ValueListKeysProxy, row: int): string =
  if row >= p.v.firstDataRow and row < p.v.rowCount: p.v.cells[0, row]
  else: ""
proc `[]=`*(p: ValueListKeysProxy, row: int, key: string) =
  if row < p.v.firstDataRow or row >= p.v.rowCount: return
  if p.v.cells[0, row] == key: return
  p.v.cells[0, row] = key
  p.v.stringsChanged()

func itemEditors*(v: ValueListEditor): ValueListEditorsProxy =
  ValueListEditorsProxy(v: v)
proc `[]`*(p: ValueListEditorsProxy, key: string): GridEditorKind =
  p.v.fItemEditors.getOrDefault(key, gekText)
proc `[]=`*(p: ValueListEditorsProxy, key: string, kind: GridEditorKind) =
  if kind == gekText: p.v.fItemEditors.del(key)
  else: p.v.fItemEditors[key] = kind
  p.v.invalidate()

func itemPickLists*(v: ValueListEditor): ValueListPickListsProxy =
  ValueListPickListsProxy(v: v)
proc `[]`*(p: ValueListPickListsProxy, key: string): seq[string] =
  p.v.fItemPickLists.getOrDefault(key, @[])
proc `[]=`*(p: ValueListPickListsProxy, key: string, items: openArray[string]) =
  if items.len == 0: p.v.fItemPickLists.del(key)
  else: p.v.fItemPickLists[key] = @items

# ---------------------------------------------------------------- overrides

method canEditCell*(v: ValueListEditor, col, row: int): bool =
  if col == 0 and koEdit notin v.fKeyOptions: return false
  procCall canEditCell(DrawGrid(v), col, row)

method getEditorKind*(v: ValueListEditor, col, row: int): GridEditorKind =
  if col == 1 and row >= v.firstDataRow:
    let k = v.cells[0, row]
    result = v.fItemEditors.getOrDefault(k, gekText)
    let h = v.onGetEditorKind
    if h != nil: h(v, col, row, result)
  else:
    result = procCall getEditorKind(DrawGrid(v), col, row)

method getPickList*(v: ValueListEditor, col, row: int): seq[string] =
  if col == 1 and row >= v.firstDataRow:
    let k = v.cells[0, row]
    result = v.fItemPickLists.getOrDefault(k, @[])
    let h = v.onGetPickList
    if h != nil: h(v, col, row, result)
  else:
    result = procCall getPickList(DrawGrid(v), col, row)

method validateCell*(v: ValueListEditor, col, row: int, value: var string): bool =
  if col == 0 and koUnique in v.fKeyOptions and row >= v.firstDataRow:
    if value.len == 0: return false
    for r in v.firstDataRow ..< v.rowCount:
      if r != row and v.cells[0, r] == value: return false
  result = procCall validateCell(DrawGrid(v), col, row, value)

method setCellText*(v: ValueListEditor, col, row: int, text: string) =
  procCall setCellText(StringGrid(v), col, row, text)
  if v.fStringsQuiet == 0 and row >= v.firstDataRow:
    v.stringsChanged()

method colWidthChanged*(v: ValueListEditor, col: int) =
  if col == 1 and v.isSizing: v.fStretch = false
  v.fitValueColumn()
  procCall colWidthChanged(DrawGrid(v), col)

method doResize*(v: ValueListEditor) =
  procCall doResize(DrawGrid(v))
  v.fitValueColumn()

method doKeyDown*(v: ValueListEditor, key: var Key, shift: ShiftState) =
  if v.isEnabled and not v.editing:
    if koAdd in v.fKeyOptions:
      let onLast = v.rowCount <= v.firstDataRow or v.row == v.rowCount - 1
      if (key == keyDown and shift == {} and onLast) or
         (key == keyInsert and shift * {ssCtrl, ssAlt} == {}):
        # an empty row is filled in before another one is added
        if v.rowCount > v.firstDataRow and koEdit in v.fKeyOptions and
           v.cells[0, v.rowCount - 1].len == 0:
          procCall doKeyDown(DrawGrid(v), key, shift)
          return
        let nr = v.rowCount
        v.rowCount = nr + 1
        v.selectCell(if koEdit in v.fKeyOptions: 0 else: 1, nr)
        v.stringsChanged()
        key = Key(0)
        return
    if koDelete in v.fKeyOptions and key == keyDelete and shift == {ssCtrl}:
      if v.row >= v.firstDataRow and v.row < v.rowCount:
        v.deleteRow(v.row)
        v.stringsChanged()
        key = Key(0)
        return
  procCall doKeyDown(DrawGrid(v), key, shift)

# ------------------------------------------------------------ construction

proc initValueListEditor*(v: ValueListEditor, owner: Component = nil) =
  v.initStringGrid(owner)
  v.ownRows()
  v.fShowTitles = true
  v.fTitleCaptions = @["Key", "Value"]
  v.fKeyOptions = {}
  v.fStretch = true
  v.fItemEditors = initTable[string, GridEditorKind]()
  v.fItemPickLists = initTable[string, seq[string]]()
  v.fAutoSizing = true
  try:
    v.colCount = 2
    v.fixedCols = 0
    v.fixedRows = 1
    v.rowCount = 1
    v.options = {goThumbTracking, goColSizing, goEditing, goTabs}
    v.setColWidth(0, 120)
    v.applyTitles()
  finally:
    v.fAutoSizing = false
  v.fitValueColumn()

proc newValueListEditor*(parent: Container = nil, left = 0'f32, top = 0'f32,
                         width = -1'f32, height = -1'f32): ValueListEditor {.discardable.} =
  new result
  result.initValueListEditor(parent)
  result.placeControl(parent, left, top, width, height)
