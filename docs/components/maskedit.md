# MaskEdit

`MaskEdit` (VCL `TMaskEdit`) extends `Edit` with a VCL-style input mask (`editMask`). When `editMask` is empty, it behaves as a plain `Edit`.

## Quick example

```nim
let phone = newMaskEdit(form, "(999) 000-0000;1;_", 16, 16, 180)
phone.text = "5551234567"
phone.onChange = proc(sender: Control) =
  let m = MaskEdit(sender)
  echo m.text, " complete=", m.isComplete
```

## Mask syntax

| Token | Meaning |
| --- | --- |
| `L` / `l` | Required / optional Unicode letter |
| `A` / `a` | Required / optional alphanumeric (letter or digit) |
| `C` / `c` | Required / optional any character (one rune) |
| `0` / `9` | Required / optional ASCII digit |
| `#` | Optional digit, space, `+` or `-` |
| `>` / `<` | Uppercase / lowercase following input (`<>` stops conversion) |
| `\` | Escapes the next character as a literal |
| `!` | Accepted VCL alignment flag |
| `;1;_` | Suffix: `1`/`0` whether literals are stored in `text`, then blank character |

`:` and `/` are plain literals. Invalid masks never raise; they are ignored and `maskError` explains why.

## Presets

| Use | Mask |
| --- | --- |
| Date (ISO) | `"0000-00-00;1;_"` |
| Time (24h) | `"00:00:00;1;_"` |
| Phone | `"(999) 000-0000;1;_"` |
| IP-like | `"990.990.990.990;1;_"` |

## Properties

| Property | Type | Default | Description |
| --- | --- | --- | --- |
| `editMask` | `string` | `""` | Mask specification. |
| `text` | `string` | `""` | Stored value (with or without literals per mask); `""` when no editable place is filled. |
| `editText` | `string` | `""` | Exact text shown in the field. |
| `isComplete` | `bool` | `true` | True when every required place is filled. |
| `blankChar` | `Rune` | `'_'` | Placeholder character for empty editable places. |
| `maskError` | `string` | `""` | Error message when the last assigned mask was invalid. |

Use `Validator` with `required = true` to check unfilled masks on exit (`valueText` is `""` when empty). `MaskEdit` inherits `Edit` (`readOnly`, `onChange`, `onPaste`, `clear()`, undo/redo); via `setValueText` (used by `DataSource`), assigning a value that does not fit the mask returns `false` and keeps the previous value.

[Back to the index](../README.md)
