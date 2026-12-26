# FileNameEdit, DirectoryEdit and FloatSpinEdit

Compound input controls (`nimvcl/controls/pathedit`) pairing an `Edit` with
browse or numeric step buttons.

In the NimRAD Tool Palette, all three live under **Additional**.

## Quick example

```nim
let fe = newFileNameEdit(form, "", 12, 12, 240, 28)
fe.placeholder = "Choose a Nim file"
fe.dialogTitle = "Open source"
fe.filter = "Nim files|nim\nAll files|*"
fe.onChange = proc(s: Control) =
  echo "file: ", FileNameEdit(s).fileName
# Override the native dialog in tests or custom UIs:
fe.onBrowse = proc(sender: FileNameEdit, chosen: var string): bool =
  chosen = "main.nim"
  true

let de = newDirectoryEdit(form, "", 12, 48, 240, 28)
de.placeholder = "Output folder"
de.onChange = proc(s: Control) =
  echo "dir: ", DirectoryEdit(s).directory

let fs = newFloatSpinEdit(form, 1.5, 12, 84, 140, 28)
fs.minValue = 0.0
fs.maxValue = 10.0
fs.increment = 0.25
fs.decimals = 2
fs.onChange = proc(s: Control) =
  echo "scale: ", FloatSpinEdit(s).value
```

## FileNameEdit

Inherits `EditBase`. Contains public `edit: Edit` and `button: Button` (`...`).

| Persisted property | Type | Description |
|---|---|---|
| `fileName` | `string` | Path in the text field |
| `placeholder` | `string` | Hint text when empty |
| `dialogTitle` | `string` | Title passed to the file dialog |
| `filter` | `string` | One file type per line, `Label\|ext;ext` (`Images\|png;jpg`, `All files\|*`) |
| `saveMode` | `bool` | Use `SaveDialog` instead of `OpenDialog` |
| `onChange` | `NotifyEvent` | Fired when the text changes |

Other members: `browse(): bool`, `onBrowse: proc(sender: FileNameEdit, chosen: var string): bool`.

## DirectoryEdit

Inherits `EditBase`. Contains public `edit: Edit` and `button: Button` (`...`).

| Persisted property | Type | Description |
|---|---|---|
| `directory` | `string` | Folder path in the text field |
| `placeholder` | `string` | Hint text when empty |
| `dialogTitle` | `string` | Title passed to `SelectFolderDialog` |
| `onChange` | `NotifyEvent` | Fired when the text changes |

Other members: `browse(): bool`, `onBrowse: proc(sender: DirectoryEdit, chosen: var string): bool`.

## FloatSpinEdit

Inherits `EditBase`. Contains public `edit: Edit`, `upButton: Button` (`+`),
and `downButton: Button` (`-`). `Up`/`Down` and the mouse wheel
(while it has the focus) step, `PageUp`/`PageDown` take 10 steps, and `Enter` or
leaving the field commits typed input.

| Persisted property | Type | Description |
|---|---|---|
| `value` | `float64` | Current value, clamped to `minValue .. maxValue` and rounded to `decimals` |
| `minValue` | `float64` | Lower bound (default `0`) |
| `maxValue` | `float64` | Upper bound (default `100`) |
| `increment` | `float64` | Step size (default `0.1`; must be `> 0`) |
| `decimals` | `int` | Displayed decimal places (`0..6`, default `2`) |
| `onChange` | `NotifyEvent` | Fired when `value` changes |

Methods: `commitText()`, `step(delta: int)`.

## Tips

* See [SpinEdit](spinedit.md) for integer input and [Dialogs](dialogs.md) for
  standalone file and folder dialogs.

[Back to the index](../README.md)
