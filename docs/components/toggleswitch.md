# ToggleSwitch

A pill-shaped on/off switch with an optional caption.

## Quick example

```nim
let dark = newToggleSwitch(form, "&Dark mode", checked = false, left = 16, top = 16)
dark.onChange = proc(sender: Control) =
  echo "dark mode: ", ToggleSwitch(sender).checked

let compact = newToggleSwitch(form, checked = true, left = 16, top = 52)
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `checked` | bool | Current on/off state; setting it fires `onChange` |
| `caption` | string | Optional label drawn to the right of the track; `&` marks a mnemonic |
| `autoSize` | bool | Size to track and caption (default; turned off when an explicit width or height is given) |
| `color` | Color | Own background behind the switch; none by default (follows the parent) |
| `font.color` | Color | Caption color; alpha 0 (default) uses the theme's text color |

## Events

| Event | Description |
|---|---|
| `onChange` | `checked` changed, by the user or by code |
| `onClick` | Clicked by mouse, Space, Enter or mnemonic (not fired by code changes) |

## Methods

| Method | Description |
|---|---|
| `toggle()` | Flips `checked` (fires `onChange`, not `onClick`) |
| `trackRect()` | Bounding `RectF` of the 40×22 pill track in client coordinates |

## Tips

* Clicking either the pill track or the caption toggles the switch.
* Pressing Space or Enter while focused toggles it; the focus ring is drawn around the track when focused via keyboard (`focusVisible`).
* Leave `caption` empty for a standalone switch.

[Back to the index](../README.md)
