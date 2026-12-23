# BusyIndicator and Toast

Lightweight activity and status notification controls
(`nimvcl/controls/feedback`).

In the NimRAD Tool Palette, both live under **Additional**.

## Quick example

```nim
let busy = newBusyIndicator(form, "Loading...", active = true, 12, 12, 160, 28)
let tick = newTimer(form, 100)
tick.onTimer = proc(s: Timer) =
  busy.step()
tick.enabled = true

let toast = newToast(form, "", tkInfo, 12, 52, 280, 36)
toast.onDismiss = proc(s: Control) =
  echo "toast closed"
toast.show("Saved project", tkSuccess)
```

## BusyIndicator

Inherits `Control`. Draws an 8-dot spinner ring and optional caption.

`BusyIndicator` does not create its own timer. Setting `active = true` marks
it active, and you must call `step()` periodically (for example from a `Timer`)
to advance `phase` (`0..7`) and animate the active dot.

| Persisted property | Type | Description |
|---|---|---|
| `caption` | `string` | Optional label next to the spinner |
| `active` | `bool` | Enables active dot highlighting and `step()` (default `false`) |

Other members: `phase: int`, `step()`.

## Toast

Inherits `Control`. Draws a rounded status banner with a colored left stripe
and optional close (`x`) button.

| Persisted property | Type | Description |
|---|---|---|
| `kind` | `ToastKind` | `tkInfo`, `tkSuccess`, `tkWarning`, `tkError` |
| `message` | `string` | Banner text |
| `dismissible` | `bool` | Show and handle the `x` dismiss button (default `true`) |
| `onDismiss` | `NotifyEvent` | Fired when `dismiss()` hides a visible toast |

Methods: `show(msg, kind = tkInfo)`, `dismiss()`.

## Tips

* See [ProgressBar](progressbar.md) for determinate progress and
  [Timer](timer.md) for driving `BusyIndicator.step()`.

[Back to the index](../README.md)
