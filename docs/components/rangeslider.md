# RangeSlider

A slider with two thumbs for selecting an integer range (`min <= lowValue <= highValue <= max`) with an optional `minGap`. Drag the filled track between the thumbs to move the whole range while keeping its span. Click outside the thumbs to step the nearer thumb by `pageSize`. When both thumbs overlap, the drag direction chooses which thumb moves.

```nim
let price = newRangeSlider(form, 16, 16, 240, 32)
price.min = 0
price.max = 100
price.minGap = 10
price.setRange(20, 80)
price.onChange = proc(sender: Control) =
  let rs = RangeSlider(sender)
  echo rs.lowValue, "..", rs.highValue
```

## Properties

| Property | Type | Default | Description |
|---|---|---|---|
| `min` | `int` | `0` | Lower bound of the slider |
| `max` | `int` | `100` | Upper bound of the slider |
| `lowValue` | `int` | `20` | Lower selected value |
| `highValue` | `int` | `80` | Upper selected value |
| `minGap` | `int` | `0` | Minimum distance kept between `lowValue` and `highValue` (clamped to the available range) |
| `activeThumb` | `ActiveThumb` | `atLow` | Thumb moved by keyboard and wheel (`atLow` or `atHigh`) |
| `frequency` | `int` | `10` | Tick mark spacing (`0` hides ticks; thinned automatically when crowded) |
| `lineSize` | `int` | `1` | Step for arrow keys and mouse wheel |
| `pageSize` | `int` | `10` | Step for `PageUp`/`PageDown` and track clicks |
| `orientation` | `Orientation` | `orHorizontal` | Horizontal or vertical layout (swaps width and height when toggled) |

## Events

| Event | Signature | Description |
|---|---|---|
| `onChange` | `NotifyEvent` | Fired once whenever `lowValue` or `highValue` changes |

## Methods

| Method | Description |
|---|---|
| `newRangeSlider(parent, left, top, width, height)` | Creates a range slider |
| `setRange(lo, hi)` | Updates both bounds at once, firing `onChange` once if either changed |
| `valueText` / `setValueText` | Reads or writes the range as `"low..high"` |
| `lowThumbRect` / `highThumbRect` | Thumb rectangles in client coordinates |
| `posToAxis(pos)` | Thumb centre coordinate along the main axis |
| `isDragging` | True while a thumb or range drag is active |

## Keyboard

| Key | Action |
|---|---|
| `Space` | Switches `activeThumb` between `atLow` and `atHigh` |
| `Left` / `Up` | Moves the active thumb by `-lineSize` |
| `Right` / `Down` | Moves the active thumb by `+lineSize` |
| `PageUp` / `PageDown` | Moves the active thumb by `-/+pageSize` |
| `Home` / `End` | Moves the active thumb to `min` / `max` |
| `Ctrl+Tab` | Left unhandled for form navigation |
