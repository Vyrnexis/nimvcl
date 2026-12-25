## `DataSource`: connects controls to rows of data and holds the current row.
##
## ```nim
## source.data = newDataList(@[Person(name: "Ada", age: 36)])
## nameEdit.dataSource = source
## nameEdit.dataField = "name"
## grid.dataSource = source             # a StringGrid shows every row
## source.next()
## ```
##
## Every control with a value can show a field; a `Label` shows it without
## changing it. A value is stored when the user leaves an edit or picks
## something. One that does not fit, or that `onValidate` refuses, stays in the
## control, which shows the reason, and the current row cannot be left before it
## is corrected. Without a current row the controls are empty and take no input.
##
## There is no edit mode with Post and Cancel: for a dialog with Cancel, bind a
## copy of the object and store it on OK.

import std/strutils
import ../core/[component, control, input]
import ./datarows
export datarows

type
  DataSourceEvent* = proc(sender: DataSource)
  DataValidateEvent* = proc(sender: DataSource, field: string, value: var string,
                            message: var string)
    ## May change `value`; a text in `message` refuses it.
  DataErrorEvent* = proc(sender: DataSource, message: string)

  DataClient* = ref object of RootObj
    ## Something that shows many rows of a source, such as a grid.

  SourceWatcher = ref object of DataWatcher
    source: DataSource

  FieldLink = ref object of ValueLink
    ## Ties one control to one field; it lives in the control's value links.
    control: Control
    source: DataSource
    name: string
    field: int                     # index in the rows, -1: none
    shown: string                  # the control's value after loading
    message: string                # the error this link shows
    pending: bool                  # the control has a value that is not stored
    busy: bool                     # loading or storing: ignore the control

  DataSource* = ref object of Component
    fRows: DataRows
    fWatcher: SourceWatcher
    fLinks: seq[FieldLink]
    fClients: seq[DataClient]
    fIndex: int
    fDirty: bool                   # the current row has values not saved yet
    fStoring, fCommitting, fDesigning: bool
    fGen: int                      # counts loads: a handler may start another
    fReported: seq[string]
    fErrorMessage: string
    onIndexChange*: DataSourceEvent
      ## Another row is current, or the same one has another index.
    onDataChange*: DataSourceEvent
      ## Values or rows changed.
    onValidate*: DataValidateEvent
    onError*: DataErrorEvent
      ## A row could not be saved, added or deleted.

method dataChanged*(c: DataClient, change: DataChange, row: int) {.base.} =
  ## The rows changed; the source's `index` is already right.
  discard
method indexChanged*(c: DataClient) {.base.} = discard
method flush*(c: DataClient): bool {.base.} =
  ## Stores what the user is typing. False when it was refused.
  true
method sourceFreed*(c: DataClient) {.base.} = discard

# ------------------------------------------------------------------- queries

func data*(s: DataSource): DataRows = s.fRows
func index*(s: DataSource): int = s.fIndex
  ## The current row, -1 when there is none.
func errorMessage*(s: DataSource): string = s.fErrorMessage
  ## Why the last `commit`, `append` or `delete` failed.
func isActive*(s: DataSource): bool = s.fRows != nil and not s.fDesigning
  ## Whether controls show its data: it has some, and is not in a form designer.

proc count*(s: DataSource): int =
  if s.fRows == nil: 0 else: s.fRows.rowCount()
proc isEmpty*(s: DataSource): bool = s.count == 0

proc fieldIndex*(s: DataSource, name: string): int =
  ## Index of a field, -1 when there is none; that is reported once per name.
  result = -1
  if s.fRows == nil or name.len == 0: return
  let names = s.fRows.fieldNames()
  result = names.find(name)
  if result < 0 and name notin s.fReported:
    s.fReported.add name
    try:
      stderr.writeLine "nimvcl: " & (if s.name.len > 0: s.name else: "DataSource") &
        " has no field \"" & name & "\", only: " & names.join(", ")
    except IOError: discard              # no console (a Windows GUI program)

proc fieldText*(s: DataSource, name: string): string =
  ## A field of the current row as text, "" without a row.
  let f = s.fieldIndex(name)
  if f < 0 or s.fIndex < 0: "" else: s.fRows.getField(s.fIndex, f).text

# ------------------------------------------------------------------- storing

proc fail(s: DataSource, message: string) =
  s.fErrorMessage = message
  let h = s.onError
  if h != nil: h(s, message)

proc storeField*(s: DataSource, row, field: int, value: var string,
                 message: var string): bool =
  ## Asks `onValidate` and stores a value; `value` is then what was stored.
  let rows = s.fRows
  if rows == nil: return false
  let h = s.onValidate
  if h != nil:
    let names = rows.fieldNames()
    h(s, (if field in 0 ..< names.len: names[field] else: ""), value, message)
    if message.len > 0: return false
    if s.fRows != rows or row >= rows.rowCount():
      message = "The row is gone"
      return false
  let was = s.fStoring
  let current = row == s.fIndex         # a handler of `setField` may move on
  s.fStoring = current
  try: result = rows.setField(row, field, DataValue(text: value), message)
  finally: s.fStoring = was
  if result:
    if row < rows.rowCount(): value = rows.getField(row, field).text
    # a row that is not the current one is never left, so it is saved at once
    if not current and s.fRows == rows and row < rows.rowCount() and
       not rows.saveRow(row, message):
      s.fail(message)
      result = false
  elif message.len == 0: message = "The value does not fit"

proc showError(l: FieldLink, message: string) =
  if l.message.len > 0 and l.control.errorText == l.message:
    l.control.errorText = ""
  l.message = message
  if message.len > 0: l.control.errorText = message

proc hasRow(l: FieldLink): bool =
  l.source != nil and l.source.isActive and l.field >= 0 and l.source.fIndex >= 0

proc load(l: FieldLink) =
  ## Shows the field of the current row.
  let c = l.control
  let s = l.source
  l.pending = false
  l.showError("")
  let was = l.busy
  l.busy = true
  try:
    if s == nil or s.fDesigning:
      c.inputBlocked = false
      return
    c.inputBlocked = c.hasValue and not l.hasRow
    if not l.hasRow:
      c.clearValue()
    else:
      let v = s.fRows.getField(s.fIndex, l.field)
      if v.text.len == 0: c.clearValue()
      elif not c.setValueText(v.text):
        c.clearValue()
        if l.source == s: l.showError("Cannot be shown here: " & v.text)
    l.shown = c.valueText
  finally:
    l.busy = was

proc store(l: FieldLink) =
  ## Stores the control's value when it differs from the one that was loaded.
  if l.busy or not l.hasRow or not l.control.hasValue: return
  let c = l.control
  let s = l.source
  var value = c.valueText
  if value == l.shown:
    l.pending = false
    l.showError("")
    return
  l.pending = true
  # a validator refuses it (value links are kept behind the validators)
  if c.errorText.len > 0 and c.errorText != l.message: return
  let gen = s.fGen
  let typed = value
  var message = ""
  var ok = false
  l.busy = true
  try: ok = s.storeField(s.fIndex, l.field, value, message)
  finally: l.busy = false
  # handlers may have moved to another row, which loaded the control anew
  if l.source != s or s.fGen != gen: return
  if not ok:
    l.showError(message)
  elif value != typed: l.load()
  else:
    l.pending = false
    l.showError("")
    l.shown = typed

method valueChanged(l: FieldLink, c: Control, done: bool) =
  if l.busy or l.source == nil: return
  if done: l.store()
  else:
    l.pending = true
    l.showError("")                    # it is checked again when it is stored

method valueLeft(l: FieldLink, c: Control) = l.store()

proc flush(l: FieldLink): bool =
  let c = l.control
  let target = c.focusTarget
  let focused = target != nil and target.focused
  if not l.pending and not focused: return true
  c.commitValue()
  c.notifyLeft()                       # so validators look at it too
  not l.pending

proc commit*(s: DataSource): bool {.discardable.} =
  ## Stores what the user is typing and saves the current row. False when a value
  ## or the row was refused. A Save button calls it.
  if s.fRows == nil: return true
  if s.fCommitting: return false       # called by a handler of this very commit
  s.fCommitting = true
  result = true
  try:
    let links = s.fLinks
    for l in links:
      if l.source == s and not l.flush(): result = false
    let clients = s.fClients
    for c in clients:
      if c in s.fClients and not c.flush(): result = false
    if result and s.fDirty and s.fIndex >= 0 and s.fRows != nil:
      var message = ""
      var saved = false
      s.fDirty = false
      try: saved = s.fRows.saveRow(s.fIndex, message)
      finally:
        if not saved: s.fDirty = true    # also when it raised
      result = saved
      if not saved: s.fail(message)
  finally:
    s.fCommitting = false

# --------------------------------------------------------------- current row

proc loadLinks(s: DataSource, keepPending = false) =
  if not keepPending: inc s.fGen       # storing a value is no new load
  let gen = s.fGen
  let links = s.fLinks
  for l in links:
    if s.fGen != gen: return           # a handler moved on: all is loaded again
    if l.source != s or (keepPending and (l.pending or l.busy)): continue
    l.load()

proc fireIndex(s: DataSource) =
  let clients = s.fClients
  for c in clients:
    if c in s.fClients: c.indexChanged()
  let h = s.onIndexChange
  if h != nil: h(s)

proc setRow(s: DataSource, i: int) =
  s.fIndex = i
  s.fDirty = false
  s.loadLinks()
  if s.fIndex == i: s.fireIndex()

proc moveTo*(s: DataSource, i: int): bool {.discardable.} =
  ## Makes row `i` current, or the nearest there is, after `commit`. False when
  ## the current row could not be left.
  if s.count == 0: return true
  if clamp(i, 0, s.count - 1) == s.fIndex: return true
  if not s.commit(): return false
  if s.count == 0: return false        # a handler of `commit` emptied the list
  let target = clamp(i, 0, s.count - 1)
  if target != s.fIndex: s.setRow(target)
  s.fIndex == target

proc `index=`*(s: DataSource, i: int) = s.moveTo(i)
proc first*(s: DataSource): bool {.discardable.} = s.moveTo(0)
proc prior*(s: DataSource): bool {.discardable.} = s.moveTo(s.fIndex - 1)
proc next*(s: DataSource): bool {.discardable.} = s.moveTo(s.fIndex + 1)
proc last*(s: DataSource): bool {.discardable.} = s.moveTo(s.count - 1)

proc append*(s: DataSource): bool {.discardable.} =
  ## Adds an empty row at the end and makes it current.
  if s.fRows == nil or not s.commit() or s.fRows == nil: return false
  let at = s.count
  var message = ""
  if not s.fRows.insertRow(at, message):
    s.fail(message)
    return false
  if at < s.count:
    if s.fIndex != at: s.setRow(at)
    s.fDirty = s.fIndex == at
  true

proc delete*(s: DataSource): bool {.discardable.} =
  ## Deletes the current row; the next one becomes current.
  if s.fRows == nil or s.fIndex < 0: return false
  var message = ""
  result = s.fRows.deleteRow(s.fIndex, message)
  if not result: s.fail(message)

method rowsChanged(w: SourceWatcher, change: DataChange, row: int) =
  let s = w.source
  if s == nil or s.fDesigning: return
  let was = s.fIndex
  let n = s.count
  var reload = false                   # another record is current
  case change
  of dcRow:
    if row == was:
      if s.fStoring: s.fDirty = true
      s.loadLinks(keepPending = true)  # what the user is typing stays
  of dcInserted:
    if was < 0:
      s.fIndex = min(0, n - 1)
      reload = true
    elif row <= was: inc s.fIndex
  of dcDeleted:
    if row < was: dec s.fIndex
    elif row == was:
      s.fIndex = min(was, n - 1)
      reload = true
  of dcReset:
    s.fIndex = if was < 0: min(0, n - 1) else: min(was, n - 1)
    reload = true
  let now = s.fIndex
  if reload: s.fDirty = false
  let clients = s.fClients
  for c in clients:
    if c in s.fClients: c.dataChanged(change, row)
  if reload and s.fIndex == now: s.loadLinks()
  if s.fIndex == now and (now != was or (reload and now >= 0)): s.fireIndex()
  let h = s.onDataChange
  if h != nil: h(s)

proc `data=`*(s: DataSource, rows: DataRows) =
  ## The rows to show; the first one becomes current. What the user is typing is
  ## not stored: call `commit` first.
  if rows == s.fRows: return
  if s.fRows != nil: s.fRows.removeWatcher(s.fWatcher)
  s.fRows = rows
  if rows != nil: rows.addWatcher(s.fWatcher)
  s.fReported.setLen(0)
  s.fDirty = false
  if s.fDesigning: return
  s.fIndex = if s.count > 0: 0 else: -1
  for l in s.fLinks: l.field = s.fieldIndex(l.name)
  let clients = s.fClients
  for c in clients:
    if c in s.fClients: c.dataChanged(dcReset, -1)
  s.loadLinks()
  s.fireIndex()
  let h = s.onDataChange
  if h != nil: h(s)

# ------------------------------------------------------------------- clients

proc addClient*(s: DataSource, c: DataClient) =
  if c != nil and c notin s.fClients: s.fClients.add c

proc removeClient*(s: DataSource, c: DataClient) =
  let i = s.fClients.find(c)
  if i >= 0: s.fClients.delete(i)

# ------------------------------------------- `dataSource` and `dataField`

func linkOf(c: Control): FieldLink =
  result = nil
  for l in c.valueLinks:
    if l of FieldLink: return FieldLink(l)

proc unlink(l: FieldLink) =
  if l.source != nil:
    let i = l.source.fLinks.find(l)
    if i >= 0: l.source.fLinks.delete(i)
  l.source = nil

proc bindControl(c: Control, s: DataSource, name: string) =
  var l = c.linkOf()
  if l == nil:
    l = FieldLink(control: c, field: -1, last: true)
    c.addValueLink(l)
  if l.source != s:
    l.unlink()
    l.source = s
    if s != nil: s.fLinks.add l
  l.name = name
  l.field = if s == nil: -1 else: s.fieldIndex(name)
  l.load()
  if s == nil and name.len == 0: c.removeValueLink(l)

func dataSource*(c: Control): DataSource =
  ## Where the value comes from. Works for every control with a value.
  let l = c.linkOf()
  if l == nil: nil else: l.source
func dataField*(c: Control): string =
  let l = c.linkOf()
  if l == nil: "" else: l.name

proc `dataSource=`*(c: Control, s: DataSource) =
  if s != c.dataSource: c.bindControl(s, c.dataField)
proc `dataField=`*(c: Control, name: string) =
  if name != c.dataField: c.bindControl(c.dataSource, name)

method controlFreed(l: FieldLink, c: Control) = l.unlink()

# ----------------------------------------------------------------- lifecycle

method releaseResources*(s: DataSource) =
  if s.fRows != nil: s.fRows.removeWatcher(s.fWatcher)
  s.fRows = nil
  s.fWatcher.source = nil
  s.fIndex = -1
  let links = move s.fLinks
  for l in links:
    l.source = nil
    l.field = -1
    l.load()                           # the control works by itself again
  let clients = move s.fClients
  for c in clients: c.sourceFreed()
  procCall releaseResources(Component(s))

method prepareForDesign*(s: DataSource) =
  s.fDesigning = true
  s.loadLinks()
  procCall prepareForDesign(Component(s))

proc initDataSource*(s: DataSource, owner: Component = nil) =
  s.initComponent(owner)
  s.fIndex = -1
  s.fWatcher = SourceWatcher(source: s)

proc newDataSource*(owner: Component = nil, data: DataRows = nil): DataSource {.discardable.} =
  new result
  result.initDataSource(owner)
  if data != nil: result.data = data
