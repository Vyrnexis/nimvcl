# LinkLabel

Static text with clickable inline links (Delphi `TLinkLabel`).

## Quick example

```nim
let ll = newLinkLabel(form,
  "Read the <a href=\"https://nim-lang.org\">Nim site</a> or <a>docs</a>.",
  16, 20)
ll.onLinkClick = proc(sender: Control, href: string) =
  discard Application.openUrl(href)
```

## Link markup

* `<a href="address">text</a>` creates a link whose `href` is `address`.
* `<a>text</a>` creates a link whose `href` is `text`.
* `&lt;`, `&gt;` and `&amp;` are decoded.
* Any malformed tag is shown as plain text.

## Common properties

| Name | Type | Description |
|---|---|---|
| `caption` (`text`) | string | Text containing optional `<a>` links |
| `alignment` | `HAlign` | `taLeft`, `taCenter`, `taRight` |
| `wordWrap` | bool | Wrap at the label width; the height follows the text |
| `autoSize` | bool | Size to the text. True by default, off when you pass a width or height |
| `linkColor` | Color | Fixed link colour. Alpha 0 (default) follows the theme accent |

## Events

| Event | Description |
|---|---|
| `onLinkClick` | A link was clicked or activated with Enter/Space. Receives `(sender, href)` |

## Keyboard and focus

* Tab focuses the control only when it has at least one link.
* Left and Right move between links.
* Enter and Space activate the focused link.

[Back to the index](../README.md)
