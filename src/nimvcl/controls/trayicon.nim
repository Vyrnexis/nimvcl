## `TrayIcon`: system tray icon and context menu backed by SDL3's tray API.
##
## Menu entry callbacks fired by SDL/GTK are marshalled back onto the UI thread
## via `runOnUi` using an integer item ID lookup table so the `{.cdecl.}`
## callback never touches GC-managed Nim state directly.

import std/tables
import sdl3 except Color
from sdl3_image import nil
import ../platform/events
import ../core/[component, application]

# `nim-lang/sdl3` declares `createTray(icon: Surface, ...)` by value instead of
# `ptr Surface` (C signature is `SDL_CreateTray(SDL_Surface *icon, const char *tooltip)`).
when defined(emscripten):
  proc sdlCreateTray(icon: ptr Surface, tooltip: cstring): Tray {.
      cdecl, importc: "SDL_CreateTray".}
else:
  proc sdlCreateTray(icon: ptr Surface, tooltip: cstring): Tray {.
      cdecl, importc: "SDL_CreateTray", dynlib: sdl3.LibName.}

type
  TrayMenuItem* = ref object
    caption*: string
    enabled*: bool
    checked*: bool
    isCheckbox*: bool
    isSeparator*: bool
    onClick*: proc ()
    fId: int
    fHandle: TrayEntry

  TrayIcon* = ref object of Component
    fTooltip: string
    fIconPath: string
    fVisible: bool
    fTray: Tray
    fMenu: TrayMenu
    fItems: seq[TrayMenuItem]

var
  itemRegistry: Table[int, TrayMenuItem]
  nextItemId = 1

proc dispatchTrayItem*(itemId: int) {.nimcall.} =
  ## Executes a tray menu item's `onClick` handler on the UI thread.
  let item = itemRegistry.getOrDefault(itemId)
  if item == nil or item.isSeparator or not item.enabled:
    return
  let cb = item.onClick
  if cb != nil:
    cb()

proc trayEntryCallback(userdata: pointer, entry: ptr TrayEntry) {.cdecl.} =
  ## Raw C callback invoked by SDL3/GTK. Marshals the item ID to the UI thread.
  let itemId = cast[int](userdata)
  if itemId > 0:
    runOnUi(itemId, dispatchTrayItem)

proc attachNativeEntry(t: TrayIcon, item: TrayMenuItem) =
  if t.fMenu == nil:
    return
  if item.isSeparator:
    item.fHandle = insertTrayEntryAt(t.fMenu, -1.cint, nil, 0'u32)
  else:
    var flags =
      if item.isCheckbox: TrayEntryFlags(TRAYENTRY_CHECKBOX)
      else: TrayEntryFlags(TRAYENTRY_BUTTON)
    if not item.enabled:
      flags = flags or TrayEntryFlags(TRAYENTRY_DISABLED)
    if item.isCheckbox and item.checked:
      flags = flags or TrayEntryFlags(TRAYENTRY_CHECKED)
    item.fHandle = insertTrayEntryAt(t.fMenu, -1.cint, item.caption.cstring, flags)
    if item.fHandle != nil:
      setTrayEntryCallback(item.fHandle, trayEntryCallback, cast[pointer](item.fId))

proc newTrayIcon*(owner: Component = nil, tooltip = "",
                  iconPath = ""): TrayIcon {.discardable.} =
  ## Creates a `TrayIcon` component. Call `show` to create the native tray icon.
  new result
  result.initComponent(owner)
  result.fTooltip = tooltip
  result.fIconPath = iconPath

func tooltip*(t: TrayIcon): string =
  if t == nil: "" else: t.fTooltip

func iconPath*(t: TrayIcon): string =
  if t == nil: "" else: t.fIconPath

func visible*(t: TrayIcon): bool =
  if t == nil: false else: t.fVisible

func items*(t: TrayIcon): seq[TrayMenuItem] =
  if t == nil: @[] else: t.fItems

func itemId*(item: TrayMenuItem): int =
  if item == nil: 0 else: item.fId

proc setIcon*(t: TrayIcon, iconPath: string) =
  ## Sets the tray icon from an image file (PNG/SVG/etc. via `sdl3_image.load`).
  ## The temporary SDL surface is destroyed immediately after updating the tray.
  if t == nil:
    return
  t.fIconPath = iconPath
  if t.fTray == nil:
    return
  if iconPath.len == 0:
    setTrayIcon(t.fTray, nil)
    return
  let surf = sdl3_image.load(iconPath.cstring)
  if surf != nil:
    setTrayIcon(t.fTray, surf)
    destroySurface(surf)

proc setTooltip*(t: TrayIcon, text: string) =
  ## Updates the tray icon's hover tooltip.
  if t == nil:
    return
  t.fTooltip = text
  if t.fTray != nil:
    setTrayTooltip(t.fTray, if text.len > 0: text.cstring else: nil)

proc addItem*(t: TrayIcon, caption: string, onClick: proc (),
              enabled = true): TrayMenuItem {.discardable.} =
  ## Appends a clickable menu item to the tray menu.
  if t == nil:
    return nil
  let id = nextItemId
  inc nextItemId
  result = TrayMenuItem(
    caption: caption,
    enabled: enabled,
    isSeparator: false,
    onClick: onClick,
    fId: id
  )
  itemRegistry[id] = result
  t.fItems.add(result)
  t.attachNativeEntry(result)

proc addSeparator*(t: TrayIcon) =
  ## Appends a separator line to the tray menu.
  if t == nil:
    return
  let sep = TrayMenuItem(isSeparator: true)
  t.fItems.add(sep)
  t.attachNativeEntry(sep)

proc setEnabled*(item: TrayMenuItem, enabled: bool) =
  ## Enables or disables a tray menu item.
  if item == nil or item.isSeparator:
    return
  item.enabled = enabled
  if item.fHandle != nil:
    setTrayEntryEnabled(item.fHandle, enabled)

proc setChecked*(item: TrayMenuItem, checked: bool) =
  ## Updates the checked state of a checkbox tray menu item.
  if item == nil or item.isSeparator:
    return
  item.checked = checked
  if item.fHandle != nil:
    setTrayEntryChecked(item.fHandle, checked)

proc setCaption*(item: TrayMenuItem, caption: string) =
  ## Updates the label of a tray menu item.
  if item == nil or item.isSeparator:
    return
  item.caption = caption
  if item.fHandle != nil:
    setTrayEntryLabel(item.fHandle, caption.cstring)

proc clearMenu*(t: TrayIcon) =
  ## Removes all items from the tray menu and unregisters their callbacks.
  if t == nil:
    return
  for item in t.fItems:
    if item.fHandle != nil:
      removeTrayEntry(item.fHandle)
      item.fHandle = nil
    if item.fId != 0:
      itemRegistry.del(item.fId)
      item.fId = 0
  t.fItems.setLen(0)

proc show*(t: TrayIcon) =
  ## Creates and displays the native system tray icon and its menu.
  ## Degrades gracefully (stays hidden, no error) if the platform cannot create
  ## a tray icon (e.g. headless/offscreen video driver).
  if t == nil:
    return
  if t.fVisible and t.fTray != nil:
    return
  initPlatform()
  var surf: ptr Surface = nil
  if t.fIconPath.len > 0:
    surf = sdl3_image.load(t.fIconPath.cstring)
  let tip = if t.fTooltip.len > 0: t.fTooltip.cstring else: nil
  t.fTray = sdlCreateTray(surf, tip)
  if surf != nil:
    destroySurface(surf)
  if t.fTray == nil:
    t.fVisible = false
    t.fMenu = nil
    return
  t.fVisible = true
  t.fMenu = createTrayMenu(t.fTray)
  for item in t.fItems:
    t.attachNativeEntry(item)

proc hide*(t: TrayIcon) =
  ## Hides (destroys) the native tray icon while keeping configured menu items
  ## so a subsequent `show` restores them.
  if t == nil:
    return
  for item in t.fItems:
    item.fHandle = nil
  if t.fTray != nil:
    destroyTray(t.fTray)
    t.fTray = nil
  t.fMenu = nil
  t.fVisible = false

proc destroy*(t: TrayIcon) =
  ## Hides the tray icon, clears all menu items, unregisters callbacks, and
  ## detaches from the owner. Idempotent.
  if t == nil:
    return
  t.hide()
  t.clearMenu()
  if t.owner != nil:
    removeComponent(t.owner, t)

method releaseResources*(t: TrayIcon) =
  ## Freeing the owner component destroys the tray icon as well.
  t.destroy()

proc simulateClick*(item: TrayMenuItem) =
  ## Test helper: invokes the raw `{.cdecl.}` SDL tray callback for `item`,
  ## marshalling it onto the UI thread via `runOnUi`.
  if item == nil or item.fId <= 0:
    return
  trayEntryCallback(cast[pointer](item.fId), nil)
