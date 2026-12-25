# ToolBar

A row of tool buttons (Delphi `TToolBar` and `TToolButton`). The bar is `alTop`
and sizes its own height.

## Quick example

```nim
let bar = newToolBar(form)

let open = newToolButton(bar, "Open")
open.hint = "Open a file"
open.onClick = proc(sender: Control) = echo "open"

newToolButton(bar, kind = tbsSeparator)   # a gap
let bold = newToolButton(bar, "Bold", tbsCheck)   # toggles `down`
bold.onClick = proc(sender: Control) =
  echo "bold is ", ToolButton(sender).down
```

With icons from an [ImageList](imagelist.md):

```nim
let icons = newImageList(16, 16)
let openIcon = icons.add(loadImage("open.png"))
bar.images = icons
open.imageIndex = openIcon
open.showCaption = false
```

## Common properties

ToolBar:

| Name | Type | Description |
|---|---|---|
| `images` | `ImageList` | Icons for `imageIndex` |
| `flat` | bool | Buttons have no face until hovered (default true) |
| `overflowMenu` | bool | Move children that do not fit into a chevron (`>>`) overflow menu instead of clipping (default true) |
| `onBuildOverflowMenu` | `OverflowMenuBuilder` | Opt-in callback `(bar, child, menu): bool` for non-`ToolButton` children that overflow; return `true` when items were added, or `false` to suppress `child`. When nil, `SegmentedControl` emits radio-checked items via `addSegmentedOverflowItems` and other non-button controls are suppressed |
| `color` | Color | Own background: the bar fill, with tool buttons shading it for hover and pressed; default `theme.surface`. Set it and `parentColor` turns off |
| `font.color` | Color | Text color (VCL `Font.Color`); alpha 0 (the default) uses the theme's text color. `fontColor` is a shortcut |

ToolButton:

| Name | Type | Description |
|---|---|---|
| `kind` | `ToolButtonKind` | `tbsButton`, `tbsCheck`, `tbsSeparator`, `tbsDivider`, `tbsDropDown` |
| `dropDownMenu` | `PopupMenu` | Menu opened from the arrow part of a `tbsDropDown` button (or main part if no `onClick`/`action`) |
| `caption` | string | Text |
| `showCaption` | bool | Hide the text when false |
| `down` | bool | Pressed state of a check button |
| `groupIndex` | int | `> 0`: radio group of check buttons |
| `allowAllUp` | bool | A grouped button can be released again |
| `imageIndex` / `image` / `glyph` | int / Image / `GlyphProc` | Icon: glyph wins over image over imageIndex |
| `hint` | string | Tooltip |
| `action` | Action | Link to an [Action](../guide/actions.md) |

## Events

| Event | Description |
|---|---|
| `onClick` | After the state change |

## Methods

`newToolButton(parent, caption, kind, glyph)`; `parent` is the bar.

`addSegmentedOverflowItems(menu, seg, groupIndex = 1)` appends radio-checked
menu items for each segment of a `SegmentedControl` (selecting one updates
`itemIndex` and fires `onChange` once when changed).

`showOverflowMenu(selectFirst = false)` opens the chevron overflow menu when
children overflow (returning `nil` if nothing overflows or all overflowed entries
were suppressed).

## Overflow example

Non-`ToolButton` controls placed on the bar with `align = alCustom` overflow
behind the `>>` chevron when the bar narrows. `SegmentedControl` automatically
produces radio-checked items via `addSegmentedOverflowItems`; other non-button
controls are suppressed unless you provide `onBuildOverflowMenu`:

```nim
let bar = newToolBar(form)
discard newToolButton(bar, "Open")

let viewSwitch = newSegmentedControl(bar, @["Design", "Split", "Code"], itemIndex = 0)
viewSwitch.align = alCustom
let ps = viewSwitch.preferredSize
viewSwitch.setBounds(0, 0, ps.w, ps.h)

let status = newLabel(bar, "Ready")
status.align = alCustom
status.setBounds(0, 0, 80, 24)

# Optional: handle non-ToolButton children explicitly.
bar.onBuildOverflowMenu = proc(b: ToolBar, child: Control, menu: PopupMenu): bool =
  if child == Control(viewSwitch):
    return addSegmentedOverflowItems(menu, viewSwitch, groupIndex = 1)
  if child == Control(status):
    menu.addItem("Print status", proc(s: MenuItem) = echo status.caption)
    return true
  false   # suppress any other non-button child

# Query or open the overflow menu programmatically after layout:
if bar.overflowCount > 0:
  discard bar.showOverflowMenu(selectFirst = true)
```

## Tips

* Tool buttons never take keyboard focus. When overflow is active, the `>>`
  chevron becomes a tab stop and opens the menu with `Enter`, `Space`, or `Down`.
* Overflowed children leave tab focus traversal while hidden; if one held focus,
  focus moves away and is restored when the bar widens enough to show it again
  (unless focus moved elsewhere in the meantime). Resizing while the overflow
  menu is open closes the stale popup.
* Buttons are `alCustom` children that the bar places in order. Any control can
  sit on the bar if you set `align = alCustom`.
* `glyph` is `proc(c: Canvas, r: RectF, color: Color)`: draw a vector icon in the
  given color so it follows the theme.

## At design time

`buttons` opens the collection editor for the `ToolButton`s (kind, caption,
`imageIndex`, `image`). `images` is a drop-down of the ImageLists of the form.

[Back to the index](../README.md)
