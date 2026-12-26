# Dialogs

Ready-made modal dialogs: message boxes, a text prompt, colour and font
pickers, and native file and folder dialogs (Delphi `ShowMessage`, `MessageDlg`,
`InputQuery`, `TColorDialog`, `TFontDialog`, `TOpenDialog`, `TSaveDialog`,
`TSelectDirectoryDialog`).

## Quick example

```nim
let ask = newButton(form, "Delete...", 16, 16, 110, 30)
ask.onClick = proc(sender: Control) =
  let r = messageDlg("Delete this file?", mtConfirmation,
                     {mbYes, mbNo}, defaultButton = mbNo)
  if r == mrYes: echo "deleted"

var name = "untitled"
if inputQuery("Rename", "New name:", name):    # true when OK was pressed
  echo "renamed to ", name

showMessage("All done")                        # OK only, no icon
```

These calls block (a nested loop runs) until the user answers, so call them
from event handlers, not before `Application.run`.

## Message dialogs

| Call | Description |
|---|---|
| `showMessage(text)` | OK-only message |
| `messageDlg(text, dlgType, buttons, defaultButton, title)` | Returns the `ModalResult` of the pressed button |
| `inputQuery(caption, prompt, value: var string): bool` | Text prompt; `value` is updated on OK |
| `inputQuery(caption, fields: var seq[InputField], validate): bool` | Multi-field prompt with optional password fields and validation callback |
| `inputPassword(caption, prompt, value: var string): bool` | Masked password prompt; `value` is updated on OK |
| `inputBox(caption, prompt, default): string` | Returns the text, or `default` when cancelled |

Types:

* `MsgDlgType`: `mtInformation`, `mtWarning`, `mtError`, `mtConfirmation`
* `MsgDlgBtn`: `mbYes`, `mbNo`, `mbOK`, `mbCancel`, `mbAbort`, `mbRetry`, `mbIgnore`
  (use as a set: `{mbYes, mbNo, mbCancel}`)
* Results: `mrYes`, `mrNo`, `mrOk`, `mrCancel`, `mrAbort`, `mrRetry`, `mrIgnore`

Esc or the close button gives Cancel, else No, else the only button.

For multi-field prompts, each `InputField` has `prompt`, `value` and `password`
(`bool`). The optional `validate` callback (`proc(fields: seq[InputField]): string`)
returns `""` to accept or an error message shown inline to keep the dialog open:

```nim
var fields = @[
  InputField(prompt: "Host:", value: "localhost"),
  InputField(prompt: "Password:", password: true)
]
if inputQuery("Connect", fields, proc(f: seq[InputField]): string =
  if f[0].value.len == 0: "Host is required" else: ""
):
  echo "host: ", fields[0].value
```

## Colour picker and dialog

`ColorPicker` (`nimvcl/controls/colordialog`, re-exported by `import nimvcl`)
is an embeddable picker control with a live preview (including a transparency
checkerboard and clickable original-colour comparison strip), validated hex
input (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`), RGBA channel spin edits
(`0..255`), and a keyboard-accessible preset swatch grid (arrows, Home/End,
Space). Alpha is preserved across channel and preset edits; invalid hex input
shows an inline error and blocks OK until fixed or cancelled.

```nim
let swatch = newPanel(form, "", 16, 60, 120, 40)
var accent = hex"#3b82f6"
if pickColor(accent, "Choose Accent"):
  swatch.color = accent

let colorDlg = newColorDialog(form, accent, title = "Pick Colour", showAlpha = true)
if colorDlg.execute():
  swatch.color = colorDlg.color
```

| Call / Type | Description |
|---|---|
| `pickColor(color: var Color, title, showAlpha, presets): bool` | Modal colour dialog; updates `color` once on OK; Esc / Cancel / close preserves initial value |
| `ColorDialog` (`newColorDialog`, `execute`, `executeModal`) | Reusable component with `title`, `color`, `showAlpha`, `presets`, `presetColors`, and `runModal` hook |
| `ColorPicker` (`newColorPicker`) | Embeddable control with `selectedColor`, `initialColor`, `showAlpha`, `showComparison`, `presets`, `presetColors`, `valid`, `validationError`, `validate()`, `resetColor()`, `onChange` |
| `ColorSwatchGrid` (`newColorSwatchGrid`) | Standalone keyboard-accessible grid of preset colour swatches (`presets`, `presetColors`, `columns`, `focusedIndex`, `setCurrentColor`, `swatchRect`, `swatchAt`, `pickIndex`, `onPick`) |
| `newColorDlg(initial, title, showAlpha, presets)` | Builds `ColorDialogForm` without showing it (for headless tests) |

## Font dialog

`FontDialog` (`nimvcl/controls/fontdialog`, re-exported by `import nimvcl`)
selects a `FontSpec` (family, logical size, and `fsBold` / `fsItalic` /
`fsUnderline` / `fsStrikeOut`) with a live preview. It shares grouped font
family discovery (`collectFontFamilies`, `FontGroupBundled`,
`FontGroupProject`, `FontGroupSystem`) with `ObjectInspector`, supports quick
filtering, skips non-selectable group headers during keyboard navigation, and
preserves `FontSpec.color`.

```nim
let sample = newLabel(form, "Sample", 16, 110)
var f = sample.font
if pickFont(f, "Choose Font"):
  sample.font = f

let fontDlg = newFontDialog(form, sample.font)
fontDlg.projectFamilies = @["MyBrandSans"]
fontDlg.useRegisteredFamilies = false
if fontDlg.execute():
  sample.font = fontDlg.font
```

| Call / Type | Description |
|---|---|
| `pickFont(spec: var FontSpec, title, projectFamilies, useRegistered): bool` | Modal font dialog; updates `spec` once on OK; Esc / Cancel / close preserves initial value |
| `FontDialog` (`newFontDialog`, `execute`, `executeModal`) | Reusable component with `title`, `font`, `projectFamilies`, `useRegisteredFamilies`, `previewText`, `minSize`, `maxSize`, and `runModal` hook |
| `newFontDlg(initial, title, projectFamilies, useRegistered, ...)` | Builds `FontDialogForm` without showing it (for headless tests) |
| `collectFontFamilies(projectFamilies)` / `defaultFontFamilies()` | Grouped family discovery (Bundled, Project, System) shared with `ObjectInspector` |

## File dialogs

`OpenDialog`, `SaveDialog` and `SelectFolderDialog` are components that use the
system's native dialogs.

```nim
let dlg = newOpenDialog(form)
dlg.title = "Open an image"
dlg.initialDir = "/home"
dlg.filters = @[("Images", "png;jpg"), ("All files", "*")]
dlg.multiSelect = false

# 1. async: returns at once, the callback runs later on the UI thread
dlg.execute(proc(ok: bool, files: seq[string]) =
  if ok: echo "chose ", files[0])

# 2. blocking: a nested loop runs until the dialog closes
if dlg.executeModal():
  echo "chose ", dlg.fileName
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `title` | string | Dialog title |
| `initialDir` | string | Where to start |
| `filters` | `seq[(string, string)]` | `(label, "ext;ext")` pairs, `"*"` for all |
| `filterItems` | `seq[string]` | Editable `"Label|ext;ext"` string list for form files and `ObjectInspector` (`OpenDialog`, `SaveDialog`) |
| `multiSelect` | bool | Allow several files (`OpenDialog`, `SelectFolderDialog`) |
| `files`, `fileName` | `seq[string]`, string | Result of the last successful run |
| `filterIndex` | int | Which of `filters` the user had selected in the last successful run, from 0; -1 when the system does not tell |
| `defaultExt` | string | `SaveDialog`: added to a name typed without an extension, unless the selected file type has its own. If that file exists the user is asked again |
| `isRunning` | bool | A dialog is open |

## Events

`execute(onDone)` takes the callback `proc(ok: bool, files: seq[string])`.

## Methods

| Method | Description |
|---|---|
| `execute(onDone)` | Start without blocking |
| `executeModal(): bool` | Block until done; true on OK |

## Tips

* Message, colour, and font dialogs are drawn by nimvcl, so they match light
  and dark themes. File dialogs are native.
* `execute` is ignored while the dialog is already open.
* The dialogs are centered on the active form.
* Custom dialogs: build a `Form` and call `showModal`, see
  [Application and forms](../guide/application-and-forms.md).

[Back to the index](../README.md)
