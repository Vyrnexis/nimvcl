# CheckListBox, RadioGroup and CheckGroup

Selection controls (`nimvcl/controls/checklistbox`) for multi-check lists and
grouped radio or check choices.

In the NimRAD Tool Palette, all three live under **Standard**.

## Quick example

```nim
let clb = newCheckListBox(form, 12, 12, 180, 140)
clb.items = @["Alpha", "Beta", "Gamma"]
clb.setChecked(1, true)
clb.onCheckChange = proc(s: Control) =
  echo "checked: ", CheckListBox(s).checkedItems

let rg = newRadioGroup(form, "Mode", 204, 12, 180, 110)
rg.items = @["Fast", "Balanced", "Thorough"]
rg.columns = 2
rg.itemIndex = 1
rg.onChange = proc(s: Control) =
  echo "mode index: ", RadioGroup(s).itemIndex

let cg = newCheckGroup(form, "Flags", 204, 132, 180, 110)
cg.items = @["Verbose", "Color", "Strict"]
cg.setChecked(0, true)
cg.onChange = proc(s: Control) =
  echo "flags: ", CheckGroup(s).checkedIndices
```

## CheckListBox

Inherits [`ListBox`](listbox.md): scrolling, keyboard navigation, type-ahead,
`insert`, `delete` and `sorted` work the same, and checks stay with their items.
A click or `Space` toggles the row.

| Persisted property | Type | Description |
|---|---|---|
| `items` | `seq[string]` | Item captions; assigning keeps the checks of the texts that stay |
| `itemIndex` | `int` | Selected row index (`-1` for none) |
| `checkedIndexLines` | `seq[string]` | Checked row indices persisted as strings |
| `onChange` | `NotifyEvent` | Fired when `itemIndex` changes |
| `onCheckChange` | `NotifyEvent` | Fired when a check state changes |

Methods: `itemCount`, `add(text, checked = false)`, `clear()`,
`isChecked(idx)`, `setChecked(idx, val)`, `toggle(idx)`, `checkAll(val = true)`,
`checkedIndices`, `checkedItems`.

## RadioGroup

Inherits `GroupBox`. Arranges child `RadioButton` items in `columns` columns.

| Persisted property | Type | Description |
|---|---|---|
| `caption` | `string` | GroupBox caption (inherited) |
| `items` | `seq[string]` | Choice captions |
| `itemIndex` | `int` | Selected choice (`-1` for none) |
| `columns` | `int` | Column count (minimum `1`) |
| `onChange` | `NotifyEvent` | Fired when the selection changes |

## CheckGroup

Inherits `GroupBox`. Arranges child `CheckBox` items in `columns` columns.

| Persisted property | Type | Description |
|---|---|---|
| `caption` | `string` | GroupBox caption (inherited) |
| `items` | `seq[string]` | Choice captions; assigning keeps the checks of the texts that stay |
| `checkedIndexLines` | `seq[string]` | Checked box indices persisted as strings |
| `columns` | `int` | Column count (minimum `1`) |
| `onChange` | `NotifyEvent` | Fired when a check state changes |

Methods: `isChecked(idx)`, `setChecked(idx, val)`, `checkedIndices`.

## Tips

* `CheckListBox` and `CheckGroup` persist checked state through
  `checkedIndexLines` (serialized after `items`), and also provide
  `checkedIndices` / `checkedItems` helpers at run time.
* See [ListBox](listbox.md), [CheckBox](checkbox.md) and
  [RadioButton](radiobutton.md) for the single controls.

[Back to the index](../README.md)
