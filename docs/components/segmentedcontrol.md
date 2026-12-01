# SegmentedControl

A horizontal mutually-exclusive selector divided into equal-width segments.

## Quick example

```nim
let view = newSegmentedControl(form, @["Day", "Week", "Month"], itemIndex = 1,
                               left = 16, top = 16, width = 240)
view.onChange = proc(sender: Control) =
  let s = SegmentedControl(sender)
  echo "selected: ", s.items[s.itemIndex]
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `items` | `seq[string]` | Segment labels; setting it clamps `itemIndex` (or sets `-1` when empty) |
| `itemIndex` | int | Index of the selected segment (`-1` for none); setting it fires `onChange` |
| `autoSize` | bool | Size to the widest segment label times the segment count |
| `font` | `FontSpec` | Font for segment labels (the active segment is drawn bold) |

## Events

| Event | Description |
|---|---|
| `onChange` | `itemIndex` changed, by the user or by code |

## Methods

| Method | Description |
|---|---|
| `segmentRect(index)` | Bounding `RectF` of segment `index` in client coordinates |
| `segmentAt(x, y)` | Segment index under client coordinates `(x, y)`, or `-1` |

## Tips

* Left and Right arrows move the selection one segment; Home and End jump to the first and last segment.
* The focus ring is shown on keyboard focus (`focusVisible`), not on mouse clicks.

[Back to the index](../README.md)
