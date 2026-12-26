# StatusBar

A bar of text panels at the bottom of a window (Delphi `TStatusBar`).

## Quick example

```nim
let status = newStatusBar(form)           # alBottom by default
let msg = status.addPanel("Ready", 220)
let pos = status.addPanel("Ln 1, Col 1", 120, taRight)
status.sizeGrip = true

msg.text = "Saved"                        # panels repaint themselves
pos.text = "Ln 4, Col 12"
```

For a single line:

```nim
let simple = newStatusBar(form, "Ready")  # simpleText
simple.simpleText = "Done"
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `panels` | `seq[StatusPanel]` | The panels. Each has `text`, `width`, `alignment`, `imageIndex` |
| `images` | `ImageList` | Icons for `StatusPanel.imageIndex` (not shown in `simplePanel` mode) |
| `simplePanel` | bool | Show `simpleText` instead of the panels |
| `simpleText` | string | The one-line text |
| `autoHint` | bool | Display the hovered control's `hint` or highlighted `MenuItem.hint` temporarily without overwriting panel text or `simpleText` (`currentHint` reads it) |
| `sizeGrip` | bool | The resize grip bottom-right. Dragging it resizes the form, when that has a sizeable border and the bar is in its corner |
| `color` | Color | Own background: the bar fill; default `theme.surfaceAlt`. Set it and `parentColor` turns off |
| `font.color` | Color | Text color (VCL `Font.Color`); alpha 0 (the default) uses the theme's text color. `fontColor` is a shortcut |

## Events

| Event | Description |
|---|---|
| `onPanelClick(sender, panel)` | A panel was clicked (ignored when `simplePanel` is on) |
| `onPanelDblClick(sender, panel)` | A panel was double-clicked (ignored when `simplePanel` is on) |

## Methods

| Method | Description |
|---|---|
| `addPanel(text = "", width = 100, alignment = taLeft)` | Append and return a `StatusPanel` |
| `clearPanels()` | Remove all panels |
| `panelRect(i)` | Panel rectangle in client coordinates |

## Tips

* The last panel takes all the space that is left. Its `width` is ignored.
* Keep the `StatusPanel` returned by `addPanel`; setting its `text` is enough to update.
* Setting `simpleText` (or passing it to `newStatusBar`) on a bar without panels shows it as one line; with panels, set `simplePanel = true` to show it instead of them.

## At design time

`panels` opens the collection editor (text, width, alignment, `imageIndex`). In code
`deletePanel(i)` and `movePanel(from, to)` change the panel list.

[Back to the index](../README.md)
