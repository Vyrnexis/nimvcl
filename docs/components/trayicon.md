# TrayIcon

A system tray icon with a context menu. It is a non-visual `Component`: it has
an owner, not a parent, and is freed automatically when its owner is freed.

On Linux, `TrayIcon` uses a native D-Bus **StatusNotifierItem** (`platform/sni`)
and `com.canonical.dbusmenu` backend whenever a tray host accepts it, falling
back to SDL3's tray API otherwise (and on Windows and macOS).

## Quick example

```nim
Application.appId = "org.example.myapp"
Application.stayAliveWhenHidden = true

let tray = newTrayIcon(form, tooltip = "My App", iconPath = "assets/icon.png")
tray.onClick = proc() =
  form.bringToFront()

tray.addItem("Show window", proc() = form.bringToFront())
let sub = tray.addSubmenu("Status")
tray.addItem(sub, "Available", proc() = echo "available")
tray.addItem(sub, "Away", proc() = echo "away")
tray.addSeparator()
tray.addItem("Quit", proc() = Application.terminate())
tray.show()
```

## Common properties

| Name | Type | Description |
|---|---|---|
| `tooltip` | string | Hover tooltip text (update with `tooltip = ...` or `setTooltip`) |
| `iconPath` | string | Path to the icon image file (update with `iconPath = ...` or `setIcon`) |
| `picture` | `Image` | Single in-memory or form-embedded icon image |
| `images` | `ImageList` | Shared `ImageList` for switching between state icons |
| `imageIndex` | int | Index into `images` (`-1` for none) |
| `popupMenu` | `PopupMenu` | Linked `PopupMenu` whose items mirror into the native tray menu |
| `visible` | bool | True while the native tray icon is shown |
| `available` | bool | True while a native backend (SNI or SDL3) is active |
| `items` | `seq[TrayMenuItem]` | Top-level menu items |
| `sniBusName` | string | D-Bus name when using StatusNotifierItem, or `""` |

Icon resolution priority: a valid `images[imageIndex]` entry wins first, then
`picture`, then `iconPath`. Changing `imageIndex`, `picture`, `iconPath` or the
linked `ImageList` refreshes a visible tray icon immediately. Setting
`popupMenu` mirrors that menu's items, submenus, separators, check states and
actions into the native tray menu (and keeps them in sync).

`TrayMenuItem` fields: `caption`, `enabled`, `checked`, `isCheckbox`,
`isSeparator`, `isSubmenu`, `children`, `onClick`, plus read-only `itemId` and
`iconPath`.

## Events

| Event | Signature | Description |
|---|---|---|
| `TrayIcon.onClick` | `proc()` | Left-click on the tray icon (StatusNotifierItem backend only) |
| `TrayMenuItem.onClick` | `proc()` | Menu item activated, always dispatched on the UI thread |

## Methods

| Method | Description |
|---|---|
| `show()` | Creates and displays the native tray icon and its menu; degrades silently when headless or unsupported |
| `hide()` | Destroys the native icon while keeping configured menu items for a later `show()` |
| `destroy()` | Hides the icon, clears menu items, unregisters callbacks and detaches from the owner (idempotent) |
| `setIcon(path)` | Updates the tray icon from an image file (PNG, SVG, etc. via `sdl3_image`) |
| `setTooltip(text)` | Updates the hover tooltip |
| `addItem(caption, onClick, enabled = true, iconPath = "")` | Appends a top-level clickable item |
| `addItem(parent, caption, onClick, enabled = true, iconPath = "")` | Appends a clickable item to submenu `parent` |
| `addSubmenu(caption, enabled = true, iconPath = "")` | Appends a submenu item |
| `addSeparator()` / `addSeparator(parent)` | Appends a separator line at top level or inside a submenu |
| `clearMenu()` / `clearChildren(parent)` | Removes all items (or all items in a submenu) and unregisters their callbacks |
| `poll()` | Services pending SNI D-Bus requests; runs automatically during `Application.run`: when the connection has data on Linux, or via an internal 100 ms `Timer` where descriptors cannot be watched or a `popupMenu` is linked |

Item update helpers on `TrayMenuItem`: `setCaption(text)`, `setEnabled(bool)`,
`setChecked(bool)`, `setIcon(path)`.

## Tips

* **Tray apps that stay running when closed:** set `Application.stayAliveWhenHidden = true` and return `action = caHide` in `form.onClose`; closing the main window hides it instead of terminating the app, and the tray menu can call `form.bringToFront()` or `Application.terminate()`.
* **Icons:** large icon files are smoothly downscaled to 48 px for SNI via `scaledImage`. Per-item menu icons (`iconPath` / `item.setIcon`) are encoded as PNG and shown on the StatusNotifierItem backend.
* **Thread safety:** SDL3/GTK tray callbacks are marshalled back to the UI thread via `runOnUi`, so menu handlers can touch controls directly.
* **Headless / tests:** `show()` degrades gracefully without raising when no tray host or display is available.

[Back to the index](../README.md)
