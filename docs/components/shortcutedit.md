# ShortcutEdit

`ShortcutEdit` (VCL `THotKey`) captures a keyboard shortcut when focused. It overrides `Control.wantsKey` so combinations such as `Ctrl+S`, `Alt+F4` and `F1` are recorded instead of running menu items, actions, mnemonics or default buttons.

## Quick example

```nim
let keyBox = newShortcutEdit(form, shortcut("Ctrl+S"), 16, 16, 180)
keyBox.onValidateShortcut = proc(sender: ShortcutEdit, sc: Shortcut, accept: var bool) =
  if sc == shortcut("Alt+F4"): accept = false
keyBox.onChange = proc(sender: Control) =
  echo "shortcut: ", ShortcutEdit(sender).text
```

## Properties

| Property | Type | Default | Description |
| --- | --- | --- | --- |
| `shortcut` | `Shortcut` | `noShortcut` | Recorded key combination (saved as text like `MenuItem.shortcut`). |
| `text` | `string` | `""` | Formatted shortcut (`"Ctrl+Shift+S"`). |
| `placeholder` | `string` | `"Press a shortcut"` | Hint shown when unset. |
| `requireModifier` | `bool` | `true` | Require Ctrl/Alt/Shift; function keys (`F1`–`F12`) are always allowed. |
| `readOnly` | `bool` | `false` | Ignore key presses and prevent clearing. |

## Events

- `onChange: NotifyEvent` — fires when `shortcut` changes.
- `onValidateShortcut(sender: ShortcutEdit, shortcut: Shortcut, accept: var bool)` — set `accept = false` to reject a shortcut.

## Keys

- **Modifiers held** — shows a live preview (e.g. `"Ctrl+Shift+"`), dropped on release if no key is pressed.
- **Backspace / Delete** (without modifiers) — clears the shortcut.
- **Tab / Shift+Tab / Escape / Enter** (without modifiers) — keep their normal form meaning.

## Methods

- `clear()` — clears the recorded shortcut (unless `readOnly`).

[Back to the index](../README.md)
