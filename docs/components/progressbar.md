# ProgressBar

Shows how far a task has come (Delphi `TProgressBar`), or that something is
happening when you do not know how long it takes.

## Quick example

```nim
let bar = newProgressBar(form, 16, 16, 260, 18)
bar.max = 100
bar.step = 10

let timer = newTimer(form, 300)
timer.onTimer = proc(sender: Timer) =
  bar.stepIt()                            # position += step
  if bar.position >= bar.max: timer.enabled = false
timer.enabled = true

let busy = newProgressBar(form, 16, 48, 260, 18)
busy.style = pbsMarquee                   # indeterminate
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `position` | int | Current value |
| `min`, `max` | int | Range (default 0..100) |
| `step` | int | Amount added by `stepIt` (default 10) |
| `style` | `ProgressStyle` | `pbsNormal` or `pbsMarquee` (sliding block) |
| `orientation` | `Orientation` | `orHorizontal` or `orVertical` |
| `showInTaskbar` | bool | The form's taskbar button shows the progress too, while the bar is visible and between `min` and `max` |
| `fraction` | float32 | `position` as 0..1 (read-only) |
| `color` | Color | Own background: the track; the bar stays `theme.accent`. Set it and `parentColor` turns off |
| `font.color` | Color | Text color (VCL `Font.Color`); alpha 0 (the default) uses the theme's text color. `fontColor` is a shortcut |

## Events

| Event | Description |
|---|---|
| `onChange` | `position` changed |

## Methods

| Method | Description |
|---|---|
| `stepIt()` | Advance by `step` |
| `stepBy(delta)` | Advance by any amount |

## Tips

* Set `position` only from the UI thread. From a worker, use
  [`runOnUi`](../guide/threads-and-timers.md).
* The marquee runs only while the bar is visible and costs nothing otherwise.
* `showInTaskbar` needs SDL 3.4. It works on Windows, macOS (the Dock) and Linux
  desktops such as KDE Plasma; on Linux the program must have a `.desktop` file
  named after `Application.appId`. For a paused or failed task, or without a bar, call
  `form.setTaskbarProgress(tsError, 0.4)` and `form.setTaskbarProgress(tsNone)`.
* `position` is clamped to `min .. max`.

[Back to the index](../README.md)
