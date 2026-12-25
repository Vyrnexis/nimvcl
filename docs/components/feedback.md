# BusyIndicator and Toast

Lightweight activity and status notification controls
(`nimvcl/controls/feedback`).

In the NimRAD Tool Palette, both live under **Additional**.

## Quick example

```nim
let busy = newBusyIndicator(form, "Loading...", active = true, 12, 12, 160, 28)

let toast = newToast(form, "", tkInfo, 12, 52, 280, 36)
toast.onDismiss = proc(s: Control) =
  echo "toast closed"
toast.show("Saved project", tkSuccess)
```

## BusyIndicator

Inherits `Control`. Draws an 8-dot spinner ring and optional caption.

When `active` is `true` and the control is showing on screen (visible, all
parents visible, form shown), a built-in timer advances `phase` (`0..7`) and
repaints the indicator. The timer stops when the control is deactivated,
hidden, freed, or placed in design mode with `prepareForDesign()`. You can
still call `step()` directly.

| Persisted property | Type | Description |
|---|---|---|
| `caption` | `string` | Optional label next to the spinner |
| `active` | `bool` | Runs the spinner timer and highlights the active dot (default `false`) |

Other members: `phase: int`, `isAnimating: bool`, `step()`, `prepareForDesign()`.

## Toast

Inherits `Control`. Draws a rounded status banner with a colored left stripe
and optional close (`x`) button.

| Persisted property | Type | Description |
|---|---|---|
| `kind` | `ToastKind` | `tkInfo`, `tkSuccess`, `tkWarning`, `tkError` |
| `message` | `string` | Banner text |
| `dismissible` | `bool` | Show and handle the `x` dismiss button (default `true`) |
| `duration` | `int` | Auto-dismiss delay in milliseconds; `0` stays until dismissed (default `0`) |
| `onDismiss` | `NotifyEvent` | Fired when `dismiss()` or the countdown hides a visible toast |

When `duration > 0`, the countdown starts when the toast is shown and restarts
if `show()`, `message`, or `duration` changes while it is showing. Hovering
over the toast pauses the countdown until the mouse leaves. Design mode
(`prepareForDesign()`) disables auto-dismiss.

Methods: `show(msg, kind = tkInfo)`, `dismiss()`, `prepareForDesign()`.

## Tips

* See [ProgressBar](progressbar.md) for determinate progress and
  [Timer](timer.md) for driving `BusyIndicator.step()`.

[Back to the index](../README.md)
