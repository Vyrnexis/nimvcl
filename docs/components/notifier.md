# Notifier

Linux desktop notifications over D-Bus (`org.freedesktop.Notifications`).

`libdbus-1` is loaded dynamically at run time (`libdbus-1.so.3` / `libdbus-1.so`)
so applications have no hard link dependency on D-Bus. When D-Bus is absent, in
a headless session, or on non-Linux platforms, every call degrades gracefully
without raising.

## Quick example

```nim
let notifier = newNotifier("My App", appIcon = "dialog-information")
notifier.onAction = proc(id: uint32, actionKey: string) =
  if actionKey == "open":
    form.bringToFront()

let id = notifier.notify(
  "Download complete",
  "archive.tar.gz is ready.",
  actions = [NotifyAction(id: "open", label: "Open")],
  timeoutMs = 5000)

# Pump ActionInvoked and NotificationClosed signals on the UI thread
let tick = newTimer(form, 200)
tick.onTimer = proc(s: Timer) = notifier.poll()
tick.enabled = true
```

## Types and properties

| Name | Fields / Type | Description |
|---|---|---|
| `NotifyAction` | `id: string`, `label: string` | Action button shown on the notification |
| `Notifier.appName` | string | Application name sent in `Notify` |
| `Notifier.appIcon` | string | Theme icon name or file path |

## Events

| Event | Signature | Description |
|---|---|---|
| `onAction` | `proc(notificationId: uint32, actionKey: string)` | User clicked an action button (`ActionInvoked` signal) |
| `onClosed` | `proc(notificationId: uint32, reason: uint32)` | Notification was closed (`NotificationClosed` signal) |

## Functions and methods

| Call | Description |
|---|---|
| `dbusAvailable()` | Returns `true` when `libdbus-1` loads and a session bus connection can be opened |
| `newNotifier(appName, appIcon = "")` | Creates a `Notifier` connected to the session bus (never raises if unavailable) |
| `n.notify(summary, body, actions = @[], timeoutMs = -1, replacesId = 0)` | Sends a notification and returns its `uint32` id, or `0` on failure / unavailability |
| `n.poll()` | Non-blocking dispatch of pending `ActionInvoked` and `NotificationClosed` signals |
| `n.close()` | Closes the D-Bus connection (idempotent; also runs on destruction) |

## Tips

* Hook `notifier.poll()` into a `Timer` (e.g. every 100–250 ms) or `Application.onIdle` to receive `onAction` and `onClosed` callbacks on the UI thread.
* Pass a previous notification's id as `replacesId` to update it in place instead of stacking a new popup.
* `timeoutMs = -1` uses the notification daemon's default expiry; `0` requests a persistent notification.

[Back to the index](../README.md)
