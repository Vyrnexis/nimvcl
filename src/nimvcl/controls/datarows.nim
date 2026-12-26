## Rows of data for bound controls: `DataRows`, the small interface that a
## `DataSource` uses, and `DataList[T]`, which holds ordinary Nim objects.
##
## ```nim
## type Person = object
##   name: string
##   age: int
##   active: bool
##
## let people = newDataList(@[Person(name: "Ada", age: 36, active: true)])
## people.add Person(name: "Alan", age: 41)
## people.changeRow(0, proc(p: var Person) = p.age = 37)
## ```
##
## Fields cross as text: numbers with a point, "true" and "false", enum values by
## name, dates as `YYYY-MM-DD`. Strings, integers, floats, `bool` and enums of an
## object or `ref object` are fields; others, `distinct` ones included, are left
## out. An object with variants (`case`) does not work.
##
## Another kind of storage, such as a database table, derives from `DataRows`
## and overrides its methods. It reports every change with `notifyRows`, also
## the ones made through it, so that all sources on it stay equal.

import std/[parseutils, strutils]

type
  DataValue* = object
    text*: string
    isNull*: bool                 ## a database NULL; `text` is "" then

  DataKind* = enum dkText, dkInteger, dkFloat, dkBool

  DataChange* = enum
    dcReset      ## everything may be different
    dcRow        ## one row has other values
    dcInserted   ## a row was inserted at the index
    dcDeleted    ## the row at the index is gone

  DataWatcher* = ref object of RootObj
    ## Hears about the changes of a `DataRows`.

  DataRows* = ref object of RootObj
    fWatchers: seq[DataWatcher]
    fUpdating: int
    fChanged: bool

method rowsChanged*(w: DataWatcher, change: DataChange, row: int) {.base.} =
  discard

# ------------------------------------------------- what a kind of rows overrides

method rowCount*(d: DataRows): int {.base.} = 0

method fieldNames*(d: DataRows): seq[string] {.base.} =
  ## The fields; the other methods take their index in this list.
  result = @[]

method fieldKind*(d: DataRows, field: int): DataKind {.base.} = dkText

method getField*(d: DataRows, row, field: int): DataValue {.base.} =
  ## Called for every cell that is painted: read ahead or cache what is slow.
  DataValue()

method setField*(d: DataRows, row, field: int, value: DataValue,
                 message: var string): bool {.base.} =
  ## Stores a value. False, with the reason in `message`, when it does not fit.
  message = "The data cannot be changed"
  false

method insertRow*(d: DataRows, row: int, message: var string): bool {.base.} =
  ## Inserts an empty row at `row`, which may be `rowCount`.
  message = "Rows cannot be added"
  false

method deleteRow*(d: DataRows, row: int, message: var string): bool {.base.} =
  message = "The row cannot be deleted"
  false

method saveRow*(d: DataRows, row: int, message: var string): bool {.base.} =
  ## A changed row is left, or the application called `commit`: the moment for a
  ## database to write the whole row. False, with the reason in `message`, keeps
  ## the row current. Base: nothing to do.
  true

# ------------------------------------------------------------------- changes

proc addWatcher*(d: DataRows, w: DataWatcher) =
  if w != nil and w notin d.fWatchers: d.fWatchers.add w

proc removeWatcher*(d: DataRows, w: DataWatcher) =
  let i = d.fWatchers.find(w)
  if i >= 0: d.fWatchers.delete(i)

proc notifyRows*(d: DataRows, change: DataChange, row = -1) =
  ## Tells the watchers that the data changed (after the change).
  if d.fUpdating > 0:
    d.fChanged = true
    return
  let all = d.fWatchers                 # copy: a watcher may remove itself
  for w in all:
    if w in d.fWatchers: w.rowsChanged(change, row)

proc beginUpdate*(d: DataRows) =
  ## Until the matching `endUpdate` changes are not told; then all at once.
  inc d.fUpdating

proc endUpdate*(d: DataRows) =
  if d.fUpdating == 0: return
  dec d.fUpdating
  if d.fUpdating == 0 and d.fChanged:
    d.fChanged = false
    d.notifyRows(dcReset)

# ------------------------------------------------------------------ DataList

type
  ListRows = ref object of DataRows
    # Nim has no generic methods, so the methods below call these, which
    # `newDataList` instantiates for its type.
    fNames: seq[string]
    fKinds: seq[DataKind]
    fCountOf: proc(d: ListRows): int {.nimcall.}
    fRead: proc(d: ListRows, row, field: int): string {.nimcall.}
    fWrite: proc(d: ListRows, row, field: int, s: string,
                 message: var string): bool {.nimcall.}
    fInsertNew: proc(d: ListRows, row: int) {.nimcall.}
    fRemove: proc(d: ListRows, row: int) {.nimcall.}

  DataList*[T] = ref object of ListRows
    fItems: seq[T]

template isField(F: typedesc): bool =
  F is string or F is bool or F is SomeInteger or F is SomeFloat or F is enum

template objOf(x: untyped): untyped =
  when x is ref: x[]
  else: x

proc readText[F](v: F): string =
  when F is string: v
  else: $v

proc writeText[F](v: var F, s: string, message: var string): bool =
  result = true
  when F is string:
    v = s
  elif F is bool:
    if s == "true" or s == "1": v = true
    elif s == "false" or s == "0": v = false
    else:
      message = "Must be true or false"
      result = false
  elif F is SomeInteger:
    let t = s.strip()
    when F is SomeUnsignedInt:
      var n = 0'u64
    else:
      var n = 0'i64
    var used = 0
    try:                                 # raises when it is too large
      when F is SomeUnsignedInt: used = parseBiggestUInt(t, n)
      else: used = parseBiggestInt(t, n)
      result = n >= typeof(n)(low(F)) and n <= typeof(n)(high(F))
    except ValueError:
      used = t.len
      result = false
    if t.len == 0 or used != t.len:
      message = "Must be a whole number"
      return false
    if result: v = F(n)
    else: message = "Must be from " & $low(F) & " to " & $high(F)
  elif F is SomeFloat:
    let t = s.strip()
    var x = 0.0
    if t.len == 0 or parseFloat(t, x) != t.len or x != x or x - x != 0:
      message = "Must be a number"
      return false
    let n = F(x)
    if n - n != 0:                       # too large for a float32
      message = "Must be a smaller number"
      return false
    v = n
  else:
    try:
      v = parseEnum[F](s)
    except ValueError:
      message = "\"" & s & "\" is not one of the choices"
      result = false

proc countOf[T](d: ListRows): int {.nimcall.} = DataList[T](d).fItems.len

proc readOf[T](d: ListRows, row, field: int): string {.nimcall.} =
  let l = DataList[T](d)
  result = ""
  when T is ref:
    if l.fItems[row] == nil: return
  var i = 0
  for name, v in fieldPairs(objOf(l.fItems[row])):
    when isField(typeof(v)):
      if i == field: return readText(v)
      inc i

proc writeOf[T](d: ListRows, row, field: int, s: string,
                message: var string): bool {.nimcall.} =
  let l = DataList[T](d)
  result = false
  when T is ref:
    if l.fItems[row] == nil: return
  var i = 0
  for name, v in fieldPairs(objOf(l.fItems[row])):
    when isField(typeof(v)):
      if i == field: return writeText(v, s, message)
      inc i

proc insertNew[T](d: ListRows, row: int) {.nimcall.} =
  when T is ref: DataList[T](d).fItems.insert(T(), row)
  else: DataList[T](d).fItems.insert(default(T), row)

proc removeOf[T](d: ListRows, row: int) {.nimcall.} =
  DataList[T](d).fItems.delete(row)

method rowCount*(d: ListRows): int = d.fCountOf(d)
method fieldNames*(d: ListRows): seq[string] = d.fNames
method fieldKind*(d: ListRows, field: int): DataKind =
  if field in 0 ..< d.fKinds.len: d.fKinds[field] else: dkText

method getField*(d: ListRows, row, field: int): DataValue =
  if row notin 0 ..< d.fCountOf(d): return DataValue(isNull: true)
  DataValue(text: d.fRead(d, row, field))

method setField*(d: ListRows, row, field: int, value: DataValue,
                 message: var string): bool =
  if row notin 0 ..< d.fCountOf(d) or field notin 0 ..< d.fNames.len:
    message = "The row is gone"
    return false
  result = d.fWrite(d, row, field, value.text, message)
  if result: d.notifyRows(dcRow, row)

method insertRow*(d: ListRows, row: int, message: var string): bool =
  let at = clamp(row, 0, d.fCountOf(d))
  d.fInsertNew(d, at)
  d.notifyRows(dcInserted, at)
  true

method deleteRow*(d: ListRows, row: int, message: var string): bool =
  if row notin 0 ..< d.fCountOf(d):
    message = "The row is gone"
    return false
  d.fRemove(d, row)
  d.notifyRows(dcDeleted, row)
  true

proc newDataList*[T](items: sink seq[T] = @[]): DataList[T] =
  ## A list of objects or ref objects for a `DataSource`.
  result = DataList[T](fItems: items, fCountOf: countOf[T], fRead: readOf[T],
                       fWrite: writeOf[T], fInsertNew: insertNew[T],
                       fRemove: removeOf[T])
  when T is ref:
    let sample = T()
  else:
    let sample = default(T)
  for name, v in fieldPairs(objOf(sample)):
    when isField(typeof(v)):
      result.fNames.add name
      result.fKinds.add(
        when typeof(v) is bool: dkBool
        elif typeof(v) is SomeInteger: dkInteger
        elif typeof(v) is SomeFloat: dkFloat
        else: dkText)

func len*[T](l: DataList[T]): int = l.fItems.len
func objects*[T](l: DataList[T]): lent seq[T] = l.fItems
  ## All objects. Change them through the list, or call `rowChanged` afterwards.
func `[]`*[T](l: DataList[T], i: int): lent T = l.fItems[i]

proc `objects=`*[T](l: DataList[T], v: sink seq[T]) =
  l.fItems = v
  l.notifyRows(dcReset)

proc `[]=`*[T](l: DataList[T], i: int, x: sink T) =
  l.fItems[i] = x
  l.notifyRows(dcRow, i)

proc insert*[T](l: DataList[T], x: sink T, at: int) =
  l.fItems.insert(x, at)
  l.notifyRows(dcInserted, at)

proc add*[T](l: DataList[T], x: sink T) =
  l.fItems.add x
  l.notifyRows(dcInserted, l.fItems.high)

proc delete*[T](l: DataList[T], i: int) =
  l.fItems.delete(i)
  l.notifyRows(dcDeleted, i)

proc changeRow*[T](l: DataList[T], i: int, change: proc(x: var T)) =
  ## Changes the object at `i` in place.
  try: change(l.fItems[i])
  finally: l.notifyRows(dcRow, i)

proc rowChanged*[T](l: DataList[T], i: int) =
  ## Call it after changing a ref object of the list directly.
  l.notifyRows(dcRow, i)
