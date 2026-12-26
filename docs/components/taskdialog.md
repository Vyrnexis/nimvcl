# TaskDialog

A non-visual component (`nimvcl/controls/taskdialog`, re-exported by
`import nimvcl`) for rich modal dialogs with a large main instruction, body
text, optional custom buttons (`&` mnemonics supported), common buttons, an
expandable "Details" section, and a verification checkbox ("Don't ask again").

## Quick example

```nim
let td = newTaskDialog(form)
td.caption = "Save changes"
td.title = "Save changes to untitled.txt?"
td.text = "Your changes will be lost if you close without saving."
td.mainIcon = tdiWarning
td.buttons = @["&Save", "&Don't Save"]
td.commonButtons = {mbCancel}
td.verificationText = "Don't ask again"
if td.execute():
  echo "button index: ", td.buttonIndex, " modalResult: ", td.modalResult
```

For quick calls, `taskDlg` shows a dialog with custom buttons and returns the
clicked button's index, or `-1` when cancelled:

```nim
let choice = taskDlg("Delete file?", "This cannot be undone.",
                     ["&Delete", "&Keep"], mainIcon = tdiConfirmation)
```

## Properties and events

| Property / Event | Type | Description |
|---|---|---|
| `caption` | `string` | Window title |
| `title` | `string` | Large main instruction |
| `text` | `string` | Body text (wraps and scrolls when long) |
| `mainIcon` | `TaskDialogIcon` | `tdiNone`, `tdiInformation`, `tdiWarning`, `tdiError`, `tdiConfirmation` |
| `commonButtons` | `MsgDlgButtons` | Standard buttons (`mbOK`, `mbCancel`, `mbYes`, `mbNo`, etc.) |
| `buttons` | `seq[string]` | Custom button captions (`&` mnemonics work) |
| `defaultButton` | `int` | Index of the default custom button |
| `verificationText` | `string` | Checkbox label; empty hides the checkbox |
| `verificationChecked` | `bool` | State of the verification checkbox |
| `expandedText` | `string` | Text revealed by the "Details" toggle; empty hides the toggle |
| `buttonIndex` | `int` | Index of the clicked custom button after `execute()`, or `-1` |
| `modalResult` | `ModalResult` | Result from the last `execute()` call |
| `onVerificationClick` | `TaskDialogEvent` | Fired when the user toggles the verification checkbox |
