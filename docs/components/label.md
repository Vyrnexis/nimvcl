# Label

Static text (Delphi `TLabel`). It is not focusable, but it can forward focus to
another control through a mnemonic.

## Quick example

```nim
let nameLbl = newLabel(form, "&Name:", 16, 20)
let nameEdit = newEdit(form, "", 80, 16, 200)
nameLbl.focusControl = nameEdit          # Alt+N focuses the edit

let note = newLabel(form, "Long text that wraps inside the label.", 16, 60, 200, 60)
note.wordWrap = true
note.muted = true                       # follows theme switches
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `caption` (`text`) | string | The text. `&` marks a mnemonic when `showAccelChar` is true |
| `showAccelChar` | bool | Interpret `&` as a mnemonic (default true). When false, `&` is shown literally |
| `alignment` | `HAlign` | `taLeft`, `taCenter`, `taRight` |
| `layout` | `VAlign` | `vaTop`, `vaCenter`, `vaBottom` |
| `wordWrap` | bool | Wrap at the label width; the height follows the text |
| `ellipsisPosition` | `EllipsisPosition` | `epNone` (default), `epEndEllipsis` or `epPathEllipsis` (keeps the file name). Ignored with `wordWrap` |
| `autoSize` | bool | Size to the text. True by default, off when you pass a width or height |
| `transparent` | bool | Do not paint a background. Otherwise the label is filled with `color` |
| `color` | Color | Background when not `transparent` |
| `font.color` | Color | A fixed text color (VCL `Font.Color`; does not follow theme switches). Alpha 0, the default, is the theme's text color. `fontColor` is a shortcut; `resetTextColor()` undoes it. `textColor` is a deprecated alias |
| `muted` | bool | The theme's muted text color, resolved at paint time, so it follows light/dark |
| `textRole` | `ThemeColor` | `tcText`, `tcMuted`, `tcAccent`, `tcDanger`, `tcDisabled`: a theme color by role. Replaces `font.color`. Streamed in form files (a `muted` label is written as `muted`) |
| `focusControl` | Control | Gets the focus on Alt+mnemonic or a click |
| `dataSource`, `dataField` | `DataSource`, string | Read-only binding to a field of the current row (see [DataSource](datasource.md)) |
| `font` | FontSpec | e.g. `font(size = 20, style = {fsBold})` |

## Events

| Event | Description |
|---|---|
| `onClick` | The label was clicked (also `onDblClick`, mouse events) |

## Methods

Only the common `Control` ones (`setBounds`, `invalidate`, ...).

## Tips

* Without `wordWrap`, set `ellipsisPosition` to `epEndEllipsis` or `epPathEllipsis` to shorten text that does not fit.
* `autoSize` needs a shown form to measure text. Before that the label keeps its
  size.
* In a `form` macro: `Label title: caption = "Title"`.

[Back to the index](../README.md)
