# Notifier

Non-visual desktop notification component over D-Bus
(`org.freedesktop.Notifications`).

`libdbus-1` is loaded dynamically at run time (`libdbus-1.so.3` / `libdbus-1.so`)
so applications have no hard link dependency on D-Bus. When D-Bus is absent, in
a headless session, or on non-Linux platforms, every call degrades gracefully
without raising.

`Notifier` connects lazily on the first `notify` call (never in design mode)
and polls automatically with an internal `Timer` only while at least one
notification is open. No manual poll timer is needed. When the last open
notification closes (or reaches the upper-bound timeout for daemons that never
send `NotificationClosed`), the timer stops so idle cost is zero.

## Quick example

```nim
let notifier = newNotifier(form)
notifier.appIcon = "dialog-information"
notifier.onAction = proc(id: uint32, actionKey: string) =
  if actionKey == "open":
    form.bringToFront()

let id = notifier.notify(
  "Download complete",
  "archive.tar.gz is ready.",
  actions = [NotifyAction(id: "open", label: "Open")],
  timeoutMs = 5000)
```

The standalone constructor `newNotifier(appName, appIcon = "")` also remains
available.

## Types and properties

| Name | Fields / Type | Description |
|---|---|---|
| `NotifyAction` | `id: string`, `label: string` | Action button shown on the notification |
| `Notifier.appName` | string | Application name sent in `Notify` (`""` uses the main form title, `Application.appId`, or the program name) |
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
| `newNotifier(owner: Component)` | Creates a `Notifier` component owned by `owner` (lazy connect) |
| `newNotifier(appName, appIcon = "")` | Creates a standalone `Notifier` component (lazy connect; never raises if unavailable) |
| `n.available()` | Returns `true` when desktop notifications can be sent |
| `n.notify(summary, body, actions = @[], timeoutMs = -1, replacesId = 0)` | Sends a notification and returns its `uint32` id, or `0` on failure / unavailability |
| `n.poll()` | Dispatches pending `ActionInvoked` and `NotificationClosed` signals (normally called automatically by the internal timer) |
| `n.close()` | Closes the backend connection and stops polling (idempotent) |

## Tips

* Pass a previous notification's id as `replacesId` to update it in place instead of stacking a new popup.
* `timeoutMs = -1` uses the notification daemon's default expiry; `0` requests a persistent notification.

[Back to the index](../README.md)
