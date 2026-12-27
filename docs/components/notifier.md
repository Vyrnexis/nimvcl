# Notifier

Non-visual desktop notification component. Where notifications are not
available, `notify` returns `0` and nothing raises.

| | Linux | Windows 10 and 11 | macOS |
|---|---|---|---|
| Uses | D-Bus (`org.freedesktop.Notifications`) | toast notifications | `osascript` |
| Buttons, `onAction` | yes | yes, up to five | no |
| `onClosed` | yes | yes | after `timeoutMs`, or 5 seconds: a guess |
| `replacesId` | yes | yes | keeps the id, but shows a second banner |
| `appIcon` | theme name or file | file (`.png`) | no |

* **Linux:** `libdbus-1` is loaded at run time, so there is no link dependency.
* **Windows:** toasts need an entry with the program's name in the registry of
  the user (`HKCU\Software\Classes\AppUserModelId`), under
  `Application.appId` or else the name of the program. The first `notify` writes
  it. An installer may remove it. Once `onClosed` has reported a toast as expired
  it can still be in the notification centre; a click there does nothing.
* **macOS:** banners appear as those of Script Editor. This part was written
  without a Mac and has not been tried on one.

`Notifier` connects lazily on the first `notify` call (never in design mode)
and handles its events by itself, so no manual poll timer is needed. On Linux
the connection wakes the loop when it has data. Elsewhere an internal `Timer`
asks for events while at least one notification is open. When the last open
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
| `Notifier.appName` | string | Application name shown with the notification (`""` uses the main form title, `Application.appId`, or the program name) |
| `Notifier.appIcon` | string | Theme icon name (Linux) or file path |

## Events

| Event | Signature | Description |
|---|---|---|
| `onAction` | `proc(notificationId: uint32, actionKey: string)` | User clicked an action button, or the notification itself: that is the action with the id `default` |
| `onClosed` | `proc(notificationId: uint32, reason: uint32)` | Notification was closed: `nrExpired` (1), `nrDismissed` (2, by the user), `nrClosed` (3, by the program) or `nrUndefined` (4) |

## Functions and methods

| Call | Description |
|---|---|
| `dbusAvailable()` | Returns `true` when `libdbus-1` loads and a session bus connection can be opened |
| `newNotifier(owner: Component)` | Creates a `Notifier` component owned by `owner` (lazy connect) |
| `newNotifier(appName, appIcon = "")` | Creates a standalone `Notifier` component (lazy connect; never raises if unavailable) |
| `n.available()` | Returns `true` when desktop notifications can be sent |
| `n.notify(summary, body, actions = @[], timeoutMs = -1, replacesId = 0)` | Sends a notification and returns its `uint32` id, or `0` on failure / unavailability |
| `n.poll()` | Calls `onAction` and `onClosed` for what has happened (normally called automatically) |
| `n.close()` | Closes the backend connection and stops polling (idempotent) |

## Tips

* Pass a previous notification's id as `replacesId` to update it in place instead of stacking a new popup.
* `timeoutMs = -1` uses the notification daemon's default expiry; `0` requests a persistent notification (on Windows only with a button; without one it stays 25 seconds).

[Back to the index](../README.md)
