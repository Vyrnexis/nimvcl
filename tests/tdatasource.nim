import std/[strutils, unittest]
import nimvcl
import nimvcl/dsl/nfm

type
  Mood = enum moodCalm = "calm", moodBusy = "busy"
  Small = range[0 .. 200]
  Person = object
    name: string
    age: Small
    height: float
    active: bool
    mood: Mood
    tags: seq[string]                  # not a field
    born: string
  Node = ref object
    title: string
    size: uint8

proc people(): DataList[Person] =
  newDataList(@[Person(name: "Ada", age: 36, height: 1.7, active: true, born: "1815-12-10"),
                Person(name: "Alan", age: 41, mood: moodBusy, born: "1912-06-23"),
                Person(name: "Grace", age: 85, active: true)])

suite "datarows":
  test "fields are read and written as text":
    let p = people()
    check p.fieldNames() == @["name", "age", "height", "active", "mood", "born"]
    check p.fieldKind(1) == dkInteger and p.fieldKind(3) == dkBool and p.fieldKind(4) == dkText
    check p.getField(0, 2).text == "1.7" and p.getField(1, 4).text == "busy"
    var msg = ""
    check p.setField(0, 1, DataValue(text: "37"), msg) and p[0].age == 37
    check not p.setField(0, 1, DataValue(text: "abc"), msg) and msg.len > 0
    check not p.setField(0, 1, DataValue(text: "201"), msg) and p[0].age == 37
    check not p.setField(0, 1, DataValue(text: "99999999999999999999"), msg)
    check not p.setField(0, 2, DataValue(text: "nan"), msg)
    check not p.setField(0, 4, DataValue(text: "angry"), msg)
    check p.setField(0, 4, DataValue(text: "busy"), msg) and p[0].mood == moodBusy
    check not p.setField(9, 0, DataValue(text: "x"), msg)
    check p.getField(9, 0).isNull

  test "ref objects":
    let l = newDataList(@[Node(title: "a", size: 1)])
    var msg = ""
    check not l.setField(0, 1, DataValue(text: "256"), msg)
    check not l.setField(0, 1, DataValue(text: "-1"), msg)
    check l.setField(0, 1, DataValue(text: "255"), msg) and l[0].size == 255
    check l.insertRow(1, msg) and l[1] != nil and l.getField(1, 0).text == ""

  test "numbers at the limits of their type":
    type Wide = object
      u: uint64
      i: int64
      f: float32
    let l = newDataList(@[Wide()])
    var m = ""
    check l.setField(0, 0, DataValue(text: $high(uint64)), m) and l[0].u == high(uint64)
    check l.setField(0, 1, DataValue(text: $low(int64)), m) and l[0].i == low(int64)
    for (field, text) in [(0, "18446744073709551616"), (0, "-1"), (0, ""), (0, "1x"),
                          (1, "9223372036854775808"), (2, "1e100")]:
      m = ""
      check not l.setField(0, field, DataValue(text: text), m) and m.len > 0
    check l[0].f == 0

suite "datasource":
  setup:
    let f = newForm(width = 640, height = 480)
    f.show()
    let list = people()
    let s = newDataSource(f)
    let name = newEdit(f, "design", 10, 10, 120, 28)
    let age = newSpinEdit(f, 0, 10, 50, 80, 28)
    let active = newCheckBox(f, "Active", false, 10, 90)
    let lab = newLabel(f, "", 10, 130)
    let other = newButton(f, "Other", 200, 10)
    age.maxValue = 500
    name.dataField = "name"
    name.dataSource = s
    age.dataSource = s
    age.dataField = "age"
    active.dataSource = s
    active.dataField = "active"
    lab.dataSource = s
    lab.dataField = "name"
  teardown:
    f.freeWindow()

  test "controls follow the current row":
    check s.index == -1 and name.text == "" and not name.isEnabled and name.enabled
    s.data = list
    check s.index == 0 and name.text == "Ada" and age.value == 36 and active.checked
    check name.isEnabled and lab.caption == "Ada" and lab.isEnabled
    var moves = 0
    s.onIndexChange = proc(x: DataSource) = inc moves
    check s.next() and name.text == "Alan" and not active.checked and moves == 1
    s.last()
    check s.next() and s.index == 2 and moves == 2      # stays at the end
    s.first()
    check s.index == 0
    s.data = nil
    check s.index == -1 and name.text == "" and not name.isEnabled

  test "an edit is stored when it is left, a pick at once":
    s.data = list
    var changes = 0
    s.onDataChange = proc(x: DataSource) = inc changes
    name.setFocus()
    name.selectAll()
    var t = "Ada L."
    name.doKeyPress(t)
    check list[0].name == "Ada" and lab.caption == "Ada"
    other.setFocus()
    check list[0].name == "Ada L." and lab.caption == "Ada L." and changes == 1
    active.toggle()
    check not list[0].active
    # nothing typed: nothing written
    changes = 0
    name.setFocus()
    other.setFocus()
    check changes == 0

  test "commit stores what is being typed, for the next row too":
    s.data = list
    name.setFocus()
    name.selectAll()
    var t = "Eve"
    name.doKeyPress(t)
    check s.next()
    check list[0].name == "Eve" and list[1].name == "Alan" and name.text == "Alan"
    age.edit.setFocus()
    age.edit.selectAll()
    t = "42"
    age.edit.doKeyPress(t)
    check s.commit() and list[1].age == 42

  test "a value that does not fit stays in the control and holds the row":
    s.data = list
    age.value = 300                        # the field takes 0 .. 200
    check list[0].age == 36 and age.errorText.len > 0 and age.value == 300
    check not s.next() and s.index == 0
    age.value = 50
    check list[0].age == 50 and age.errorText == ""
    check s.next()

  test "onValidate changes or refuses":
    s.data = list
    s.onValidate = proc(x: DataSource, field: string, value: var string, message: var string) =
      if field == "name":
        if value == "": message = "A name is needed"
        else: value = value & "!"
    name.setFocus()
    name.text = ""
    other.setFocus()
    check list[0].name == "Ada" and name.errorText == "A name is needed"
    name.setFocus()
    name.selectAll()
    var t = "Bo"
    name.doKeyPress(t)
    check name.errorText == ""
    other.setFocus()
    check list[0].name == "Bo!" and name.text == "Bo!"

  test "a validator is asked first":
    let v = newValidator(f, name)          # added after the data link
    v.required = true
    s.data = list
    name.setFocus()
    name.selectAll()
    var k = keyDelete
    name.doKeyDown(k, {})
    check not s.next()
    check list[0].name == "Ada" and s.index == 0 and name.errorText == v.errorMessage
    name.text = "Zoe"
    check list[0].name == "Zoe" and name.errorText == "" and s.next()

  test "append, delete and changes of the list":
    s.data = list
    s.next()
    list.insert(Person(name: "New"), 0)
    check s.index == 2 and name.text == "Alan"          # the same record
    check s.append() and s.index == 4 and name.text == "" and list.len == 5
    check s.delete() and s.index == 3 and list.len == 4
    list.changeRow(3, proc(p: var Person) = p.name = "Hop")
    check name.text == "Hop"
    # what the user is typing survives a change of the row from elsewhere
    name.setFocus()
    var t = "x"
    name.doKeyPress(t)
    let typed = name.text
    list.changeRow(3, proc(p: var Person) = p.age = 7)
    check name.text == typed and age.value == 7
    list.objects = @[]
    check s.index == -1 and not name.isEnabled
    list.beginUpdate()
    for i in 0 .. 5: list.add Person(name: $i)
    check s.index == -1
    list.endUpdate()
    check s.index == 0 and name.text == "0"

  test "an empty date does not show the one of the row before":
    let d = newDateEdit(f, "2026-01-01", 10, 200)
    d.dataSource = s
    d.dataField = "born"
    s.data = list
    check d.dateIso == "1815-12-10"
    s.index = 2
    check d.isEmpty and d.edit.text == ""
    d.edit.setFocus()
    other.setFocus()
    check list[2].born == "" and d.isEmpty

  test "handlers that move, free or raise":
    s.data = list
    s.onValidate = proc(x: DataSource, field: string, value: var string, message: var string) =
      s.data = nil
    name.text = "Q"
    check s.index == -1 and name.text == "" and list[0].name == "Ada"
    s.onValidate = proc(x: DataSource, field: string, value: var string, message: var string) =
      raise newException(ValueError, "no")
    s.data = list
    expect ValueError: name.text = "R"
    s.onValidate = nil
    name.text = "S"
    check list[0].name == "S"
    name.free()
    check s.next()
    f.removeComponent(s)
    s.releaseResources()
    check age.isEnabled and age.dataSource == nil
    age.value = 3
    check list[1].age == 41

  test "what is being typed stays when another field changes":
    let born = newDateEdit(f, "", 10, 200)
    born.dataSource = s
    born.dataField = "born"
    s.data = list
    born.edit.setFocus()
    born.edit.selectAll()
    var t = "1999"
    born.edit.doKeyPress(t)
    list.changeRow(0, proc(p: var Person) = p.age = 37)
    check born.edit.text == "1999" and age.value == 37

  test "other objects in the same list are another row":
    s.data = list
    var moves = 0
    s.onIndexChange = proc(x: DataSource) = inc moves
    list.objects = @[Person(name: "Eve")]
    check moves == 1 and name.text == "Eve"

  test "a wrong field name leaves the control empty":
    name.dataField = "nmae"
    s.data = list
    check name.text == "" and not name.isEnabled and age.value == 36
    name.dataField = "name"
    check name.text == "Ada" and name.isEnabled

  test "two sources on one list":
    let s2 = newDataSource(f, list)
    s.data = list
    s2.last()
    name.text = "Both"
    check s2.fieldText("name") == "Grace"
    s2.first()
    check s2.fieldText("name") == "Both"

type Table = ref object of DataRows      # stands for a database
  saved: seq[string]
  rows: seq[string]
  refuse, broken: bool

method rowCount(t: Table): int = t.rows.len
method fieldNames(t: Table): seq[string] = @["v"]
method getField(t: Table, row, field: int): DataValue =
  DataValue(text: t.rows[row], isNull: t.rows[row].len == 0)
method setField(t: Table, row, field: int, value: DataValue, message: var string): bool =
  t.rows[row] = value.text
  t.notifyRows(dcRow, row)
  true
method saveRow(t: Table, row: int, message: var string): bool =
  if t.broken: raise newException(IOError, "no connection")
  if t.refuse:
    message = "locked"
    return false
  t.saved.add t.rows[row]
  true

suite "other rows":
  test "a changed row is saved once when it is left":
    let f = newForm(width = 300, height = 200)
    let t = Table(rows: @["a", "b"])
    let s = newDataSource(f, t)
    let e = newEdit(f, "", 10, 10)
    e.dataSource = s
    e.dataField = "v"
    s.next()
    check t.saved.len == 0
    e.text = "x"
    e.text = "y"
    check t.saved.len == 0
    var errors = 0
    s.onError = proc(x: DataSource, message: string) = inc errors
    t.refuse = true
    check not s.first() and s.index == 1 and s.errorMessage == "locked" and errors == 1
    t.refuse = false
    check s.first() and t.saved == @["y"]
    f.free()

  test "a row whose saving raised is saved again":
    let f = newForm(width = 300, height = 200)
    let t = Table(rows: @["a", "b"])
    let s = newDataSource(f, t)
    var value = "x"
    var m = ""
    check s.storeField(0, 0, value, m)
    t.broken = true
    expect IOError: discard s.commit()
    t.broken = false
    check s.next() and t.saved == @["x"]
    f.free()

  test "a row deleted by a handler is not saved":
    let f = newForm(width = 300, height = 200)
    let t = Table(rows: @["a"])
    let s = newDataSource(f, t)
    s.onDataChange = proc(x: DataSource) =
      if t.rows.len > 0:
        t.rows.setLen(0)
        t.notifyRows(dcDeleted, 0)
    var value = "x"
    var m = ""
    discard s.storeField(0, 0, value, m)
    check t.saved.len == 0 and s.index == -1
    f.free()

suite "grid and list view":
  setup:
    let f = newForm(width = 640, height = 480)
    f.show()
    let list = people()
    let s = newDataSource(f, list)
  teardown:
    f.freeWindow()

  test "a grid shows and edits the rows":
    let g = newStringGrid(f, 0, 0, 500, 300)
    g.fixedCols = 0
    g.dataSource = s
    check g.colCount == 6 and g.rowCount == 4
    check g.cells[0, 0] == "name" and g.cells[1, 2] == "41"
    g.dataFields = @["age", "name", "active"]
    check g.colCount == 3 and g.cells[1, 0] == "name" and g.cells[1, 1] == "Ada"
    check g.getEditorKind(2, 1) == gekCheckBox
    check g.selectCell(1, 3) and s.index == 2
    s.prior()
    check g.row == 2
    g.startEdit("Turing", true)
    check g.endEdit(true) and list[1].name == "Turing"
    g.selectCell(0, 2)
    g.startEdit("abc", true)
    check not g.endEdit(true) and g.errorText.len > 0 and list[1].age == 41
    check not s.next() and s.index == 1
    g.cancelEdit()
    check g.errorText == "" and s.next() and g.row == 3
    s.append()
    check g.rowCount == 5 and g.row == 4
    s.delete()
    check g.rowCount == 4 and g.row == 3
    g.moveColumn(0, 1)
    check g.cells[0, 0] == "name" and g.cells[1, 1] == "36"
    list.objects = @[]
    check g.rowCount == 1 and s.index == -1
    list.add Person(name: "One")
    check g.rowCount == 2 and g.cells[0, 1] == "One" and g.row == 1
    # titles of the application win, and the size belongs to the data
    g.cells[0, 0] = "Name"
    g.rowCount = 50
    check g.rowCount == 2 and g.cells[0, 0] == "Name"
    s.releaseResources()
    check g.dataSource == nil and g.rowCount == 1

  test "a refused row keeps the grid where it is":
    let g = newStringGrid(f, 0, 0, 500, 300)
    g.dataSource = s
    let e = newSpinEdit(f, 0, 510, 10)
    e.maxValue = 999
    e.dataSource = s
    e.dataField = "age"
    e.value = 500
    check not g.selectCell(1, 3) and g.row == 1 and s.index == 0

  test "a large list is not copied":
    var many = newSeq[Person](100_000)
    list.objects = many
    let g = newStringGrid(f, 0, 0, 500, 300)
    g.dataSource = s
    check g.rowCount == 100_001 and g.cellLines.len <= 1
    s.last()
    check g.row == 100_000

  test "a list view shows the rows":
    let lv = newListView(f, 0, 0, 400, 300)
    lv.dataFields = @["name", "age"]
    lv.dataSource = s
    check lv.columns.len == 2 and lv.count == 3
    check lv.getItem(1).caption == "Alan" and lv.getItem(1).subItems == @["41"]
    lv.itemIndex = 2
    check s.index == 2
    s.first()
    check lv.itemIndex == 0
    list.delete(0)
    check lv.count == 2 and lv.itemIndex == 0 and lv.getItem(0).caption == "Alan"
    s.data = nil
    check lv.count == 0

  test "without a source the rows are gone":
    let g = newStringGrid(f, 0, 0, 500, 300)
    let lv = newListView(f, 0, 310, 500, 100)
    let none = newDataSource(f)
    for other in [DataSource(nil), none]:
      g.dataSource = s
      lv.dataSource = s
      check g.rowCount == 4 and lv.count == 3
      g.dataSource = other
      lv.dataSource = other
      check g.rowCount == g.fixedRows and lv.count == 0
    # rows of its own are not the source's
    let own = newStringGrid(f, 0, 0, 500, 300)
    own.rowCount = 7
    own.dataSource = none
    own.dataSource = nil
    check own.rowCount == 7

suite "form files":
  test "the properties load, and the designer only keeps them":
    let src = newForm(nil, 300, 200)
    let ds = newDataSource(src)
    ds.name = "people"
    let e0 = newEdit(src, "sample", 0, 0, 100, 28)
    e0.name = "nameEdit"
    e0.dataSource = ds
    e0.dataField = "name"
    let g0 = newStringGrid(src, 0, 40, 200, 100)
    g0.colCount = 3
    g0.name = "grid"
    g0.dataSource = ds
    g0.dataFields = @["name", "age"]
    let text = formToNfm(src)
    let f = loadNfm(text)
    let e = Edit(f.findComponent("nameEdit"))
    let s = DataSource(f.findComponent("people"))
    let g = StringGrid(f.findComponent("grid"))
    check e.dataSource == s and e.dataField == "name"
    check g.dataSource == s and g.dataFields == @["name", "age"]
    s.data = people()
    check e.text == "Ada" and g.cells[1, 1] == "Ada"
    f.free()
    let opt = newNfmOptions()
    opt.designMode = true
    let d = loadNfm(text, options = opt)
    let e2 = Edit(d.findComponent("nameEdit"))
    check e2.isEnabled and e2.dataField == "name"
    e2.text = "sample"
    check StringGrid(d.findComponent("grid")).colCount == 3
    let saved = formToNfm(d)
    check "sample" in saved
    let d2 = loadNfm(saved, options = opt)
    check Edit(d2.findComponent("nameEdit")).text == "sample"
    check formToNfm(d2) == saved
    d2.free()
    d.free()
    src.free()

suite "bound ListView with a multiple selection":
  test "other selected rows and checks stay with their data":
    let p = people()
    let f = newForm(nil, 300, 200)
    let ds = newDataSource(f, p)
    let lv = newListView(f)
    lv.multiSelect = true
    lv.checkboxes = true
    lv.dataSource = ds
    lv.setSelection([1, 2], 1)
    lv.setChecked(2, true)
    p.insert(Person(name: "Zero"), 0)
    check lv.selectedIndices == @[2, 3] and lv.itemIndex == 2 and ds.index == 2
    check lv.itemChecked(3) and not lv.itemChecked(2)
    p.delete(0)
    check lv.selectedIndices == @[1, 2] and lv.itemIndex == 1
    check lv.itemChecked(2)
    p.delete(1)                             # the current one
    check lv.count == 2 and lv.itemIndex == ds.index
    f.free()

  test "a row that cannot be left changes nothing":
    let p = people()
    let f = newForm(nil, 300, 200)
    let ds = newDataSource(f, p)
    let lv = newListView(f)
    lv.dataSource = ds
    let e = newEdit(f)
    e.dataSource = ds
    e.dataField = "age"
    var changes, selections = 0
    lv.onChange = proc(s: Control) = inc changes
    lv.onSelectionChanged = proc(s: Control, came, gone: openArray[int]) = inc selections
    e.text = "abc"
    lv.itemIndex = 2
    check lv.itemIndex == 0 and ds.index == 0 and lv.selectedIndices == @[0]
    check changes == 0 and selections == 0
    e.text = "50"
    lv.itemIndex = 2
    check lv.itemIndex == 2 and changes == 1 and selections == 1
    f.free()

  test "deleting selected rows is told, and the others stay selected":
    let p = people()
    let f = newForm(nil, 300, 200)
    let ds = newDataSource(f, p)
    let lv = newListView(f)
    lv.multiSelect = true
    lv.dataSource = ds
    var changes = 0
    var lost, gained: seq[int]
    lv.onChange = proc(s: Control) = inc changes
    lv.onSelectionChanged = proc(s: Control, came, gone: openArray[int]) =
      gained.add came
      lost.add gone
    lv.setSelection([0, 2], 0)
    changes = 0
    lost.setLen 0
    gained.setLen 0
    p.delete(0)                             # the focused one
    check lv.selectedIndices == @[1] and lv.itemIndex == ds.index
    check changes == 1 and lost == @[0] and gained.len == 0
    lv.onSelectionChanged = nil
    lv.setSelection([0, 1], 0)
    changes = 0
    p.delete(1)
    check lv.selectedIndices == @[0] and lv.itemIndex == 0 and changes == 1
    f.free()

  test "a refused row is told when the list had no row before":
    let p = people()
    let f = newForm(nil, 300, 200)
    let ds = newDataSource(f, p)
    let lv = newListView(f)
    lv.dataSource = ds
    let e = newEdit(f)
    e.dataSource = ds
    e.dataField = "age"
    lv.itemIndex = -1
    var changes = 0
    lv.onChange = proc(s: Control) = inc changes
    e.text = "abc"
    lv.itemIndex = 2
    check lv.itemIndex == 0 and ds.index == 0 and changes == 1
    f.free()
