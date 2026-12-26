# DataSource and DataList

Connects controls to a list of ordinary Nim objects (`nimvcl/controls/datasource`
and `nimvcl/controls/datarows`). A `DataSource` is a non-visual component that
holds the rows and the current row; a `DataList[T]` holds the objects.

```nim
type Person = object
  name: string
  age: int
  active: bool

let people = newDataList(@[
  Person(name: "Ada", age: 36, active: true),
  Person(name: "Grace", age: 42, active: false)
])
let source = newDataSource(form)
let nameEdit = newEdit(form, "", 16, 16, 200)
let grid = newStringGrid(form, 16, 56, 360, 180)

nameEdit.dataSource = source
nameEdit.dataField = "name"
grid.dataSource = source            # shows every row

source.data = people
source.next()
```

In a form file, set `dataSource` and `dataField` of the controls and assign
`data` in code, for example in `onCreate`. Nothing is shown in the designer.

## How it behaves

- **Storing:** a value is stored when the user leaves an edit or picks something,
  not for each key. `source.commit()` stores what is being typed, for a Save button.
  Setting a bound control's value in code stores it too.
- **Refused values:** one that does not fit the field, or that `onValidate` refuses,
  is not stored. The control keeps it and shows the reason like a
  [Validator](validator.md) does, and the current row cannot be left. A validator on
  the same control is asked first.
- **No current row:** the controls are empty and disabled. Their own `enabled` stays
  as it is.
- **Cancel:** there is no edit mode. For a dialog with Cancel, bind a copy of the
  object and store it on OK.
- **Wrong field names** are written to the error output once, with the names that
  exist.
- `onChange` of a control also runs when another row is shown.

## Fields

The strings, integers, floats, `bool` and enums of an `object` or `ref object`.
Other types, `distinct` ones included, are left out, and objects with variants
(`case`) do not work. Values cross as text: numbers with a point, `true` and
`false`, enum values by name, dates as `YYYY-MM-DD`. An integer range is checked.

## DataSource

| Property | Type | Description |
|---|---|---|
| `data` | `DataRows` | The rows, set in code; the first row becomes current |
| `index` | `int` | The current row, -1 without one |
| `count`, `isEmpty` | `int`, `bool` | |
| `errorMessage` | `string` | Why the last `commit`, `append` or `delete` failed |

| Method | Description |
|---|---|
| `first`, `prior`, `next`, `last`, `moveTo(i)` | Another row, after `commit`. False when the row could not be left |
| `append` | Adds an empty row at the end and makes it current |
| `delete` | Deletes the current row |
| `commit` | Stores what is being typed and saves the row. False when something was refused |
| `fieldText(name)` | A field of the current row as text |

| Event | Description |
|---|---|
| `onIndexChange` | Another row is current, or it has another index |
| `onDataChange` | Values or rows changed |
| `onValidate(sender, field, value, message)` | Change `value`, or refuse it with a text in `message` |
| `onError(sender, message)` | A row could not be saved, added or deleted |

## DataList

| Method | Description |
|---|---|
| `newDataList(items)` | From a `seq` of objects or ref objects |
| `len`, `list[i]`, `objects` | Reading |
| `list[i] = x`, `add`, `insert(x, at)`, `delete(i)`, `objects = ...` | Changing; the controls follow |
| `changeRow(i, proc(x: var T) = ...)` | Changes an object in place |
| `rowChanged(i)` | Call it after changing a `ref object` directly |
| `beginUpdate`, `endUpdate` | One refresh for many changes |

## Controls

| Control | Properties |
|---|---|
| Every control with a value | `dataSource`, `dataField` |
| `Label` | The same, showing only |
| `StringGrid` | `dataSource`, `dataFields` (empty: all). Rows are read when painted, the selected row and `index` follow each other, a `bool` has check boxes, and titles you set in the header stay. Rows come from the data: `rowCount`, `insertRow` and sorting are off |
| `ListView` | `dataSource`, `dataFields`, showing only. Without columns it gets one per field |

For a lookup give a `ComboBox` or `ListBox` `itemValues` beside `items`: it shows
the name and stores the value.

A control that cannot be empty, such as `SpinEdit`, shows its nearest value for an
empty field; nothing is stored until the user changes it.

## Other storage

`DataRows` is what a source needs: `rowCount`, `fieldNames`, `getField`,
`setField`, `insertRow`, `deleteRow` and `saveRow`. Derive from it for a database
table and call `notifyRows` after each change. `saveRow` is called once when a
changed row is left, so the whole row can be written then; returning false with a
message keeps the row current. `DataValue.isNull` tells a `NULL` from an empty text.

[Back to the index](../README.md)
