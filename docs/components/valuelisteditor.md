# ValueListEditor

A two-column key/value editor built on [`StringGrid`](grids.md) (Delphi
`TValueListEditor`), with an optional header row, per-key editor kinds and pick
lists, and configurable key rules.

## Quick example

```nim
let vle = newValueListEditor(form, 16, 16, 320, 220)
vle.strings = @["Host=localhost", "Port=8080", "TLS=true", "Mode=fast"]
vle.keyOptions = {koEdit, koAdd, koDelete, koUnique}
vle.itemEditors["TLS"] = gekCheckBox
vle.itemEditors["Mode"] = gekList
vle.itemPickLists["Mode"] = @["fast", "safe", "debug"]
vle.onStringsChange = proc(sender: Control) =
  echo vle.values["Host"], ":", vle.values["Port"]
```

## Properties

| Name | Type | Description |
|---|---|---|
| `strings` | `seq[string]` | The data rows as `"key=value"` lines (the property saved in form files) |
| `values[key]` | string | Read/write value by key; writing an unknown key adds a row, writing `""` keeps the row |
| `keys[row]` | string | Read/write key cell of a data row |
| `titleCaptions` | `seq[string]` | Header row captions (default `@["Key", "Value"]`) |
| `showTitles` | bool | Show the fixed header row (default `true`) |
| `stretchValue` | bool | Automatically fill remaining width with the value column (default `true`; turned off when the user drags its border) |
| `keyOptions` | `KeyOptions` | `koEdit` (edit keys), `koAdd` (Down on last row / Insert adds a row), `koDelete` (Ctrl+Delete removes the row), `koUnique` (refuse empty or duplicate keys via `validateCell`) |
| `itemEditors[key]` | `GridEditorKind` | Editor kind for the value cell of `key` (survives row moves) |
| `itemPickLists[key]` | `seq[string]` | Pick list for `gekList` / `gekCombo` value cell of `key` (survives row moves) |

## Events

| Event | Description |
|---|---|
| `onStringsChange` | Fired when rows or values change |
| `onGetEditorKind`, `onGetPickList`, `onEditButtonClick`, `onValidateCell` | Inherited from [`DrawGrid`](grids.md) |

## Methods

| Method | Description |
|---|---|
| `findKey(key)` | Row index of the first entry matching `key`, or `-1` if absent |

## Layout and form files

The value column automatically fills the available width when the control is
resized (`stretchValue`) until the user drags its border. Inherited grid properties that do not
apply (`colCount`, `rowCount`, `fixedCols`, `fixedRows`, `cells`,
`colAlignments`, `colEditors`, `colPickLists`, `sortOnHeaderClick`,
`dataSource`, `dataFields`) are hidden
and not stored in form files; `strings` is stored instead.

[Back to the index](../README.md)
