# Shape and SimpleChart

Geometric primitives and lightweight bar, line and pie charts
(`nimvcl/controls/shapes`).

In the NimRAD Tool Palette, both live under **Additional**.

## Quick example

```nim
let badge = newShape(form, skRoundRect, 12, 12, 80, 48)
badge.fillColor = rgb(59, 130, 246)
badge.strokeColor = rgb(29, 78, 216)
badge.strokeWidth = 2
badge.cornerRadius = 10

let chart = newSimpleChart(form, "Builds", ckBar, 12, 72, 280, 180)
chart.addPoint("Mon", 12)
chart.addPoint("Tue", 18)
chart.addPoint("Wed", 9)

let toggle = newButton(form, "Switch chart", 304, 72, 110, 28)
toggle.onClick = proc(s: Control) =
  chart.chartKind = if chart.chartKind == ckBar: ckLine else: ckBar
```

## Shape

Inherits `Control`. Draws a rectangle, rounded rectangle, ellipse, or circle
using theme colors whenever `fillColor` / `strokeColor` have alpha `0`.

| Persisted property | Type | Description |
|---|---|---|
| `shape` | `ShapeKind` | `skRectangle`, `skRoundRect`, `skEllipse`, `skCircle` |
| `fillColor` | `Color` | Fill color (alpha `0` uses `theme.surfaceAlt`) |
| `strokeColor` | `Color` | Border color (alpha `0` uses `theme.borderStrong`) |
| `strokeWidth` | `float32` | Border width (minimum `0`, default `1`) |
| `cornerRadius` | `float32` | Corner radius for `skRoundRect` (default `6`) |

## SimpleChart

Inherits `Control`. Shows values as bars (`ckBar`), a line (`ckLine`) or a pie
(`ckPie`, with a legend at its right when there is room), with an optional title
and labels.

| Persisted property | Type | Description |
|---|---|---|
| `chartKind` | `ChartKind` | `ckBar`, `ckLine` or `ckPie` |
| `title` | `string` | Header text |
| `barColor` | `Color` | Series color (alpha `0` uses `theme.accent`) |
| `labels` | `seq[string]` | Axis labels |
| `valueLines` | `seq[string]` | Point values persisted as strings |
| `pointColorLines` | `seq[string]` | A color for each value, such as `#3b82f6`; an empty line leaves it to the chart |

Other members: `values: seq[float32]`, `pointColors: seq[Color]`, `colorOf(i)`,
`pieAngles(i)`, `addPoint(label, val)`, `clear()`.

## Tips

* `SimpleChart` persists `chartKind`, `title`, `barColor`, `labels`,
  `valueLines` and `pointColorLines`. At run time, use `addPoint` / `values` / `clear`;
  a NaN or infinity raises `ValueError`. Negative values are drawn below a base
  line; a pie leaves them out.
* See [PaintBox](paintbox.md) for custom drawing.

[Back to the index](../README.md)
