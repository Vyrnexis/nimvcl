## `TrayIcon`: system tray icon and context menu.
##
## On Linux a native StatusNotifierItem (`platform/sni`) is used when a tray
## host accepts it; it is polled by an internal 100 ms `Timer` on the UI thread
## and is the only backend that reports left clicks (`onClick`). Otherwise
## SDL3's tray API is used.
##
## Menu entry callbacks fired by SDL/GTK are marshalled back onto the UI thread
## via `runOnUi` using an integer item ID lookup table so the `{.cdecl.}`
## callback never touches GC-managed Nim state directly.

import std/tables
import sdl3 except Color
from sdl3_image import nil
import ../platform/[events, sni]
import ../core/[component, application, timer]

const
  PollIntervalMs = 100
  SeparatorIdBase = 0x40000000'i32   ## menu ids of separators (they have no item id)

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
    isSubmenu*: bool
    children*: seq[TrayMenuItem]   ## entries of a submenu
    fId: int                       ## 0 for separators and removed items
    fSeparatorId: int32            ## id of a separator in the exported menu
    fHandle: TrayEntry
    fSubmenu: TrayMenu             ## SDL backend only
    fIconPath: string
    fIconPng: seq[byte]            ## encoded once, when the path is set
    fOwner: TrayIcon

  TrayIcon* = ref object of Component
    fTooltip: string
    fIconPath: string
    fVisible: bool
    fTray: Tray
    fMenu: TrayMenu
    fItems: seq[TrayMenuItem]
    fSni: Sni
    fPoll: Timer
    fMenuDirty: bool
    onClick*: proc ()   ## left click on the icon (StatusNotifierItem backend only)

var
  itemRegistry: Table[int, TrayMenuItem]
  nextItemId = 1
  nextSeparatorId = SeparatorIdBase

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

proc attachNativeEntry(menu: TrayMenu, item: TrayMenuItem) =
  if menu == nil:
    return
  if item.isSeparator:
    item.fHandle = insertTrayEntryAt(menu, -1.cint, nil, 0'u32)
    return
  var flags =
    if item.isSubmenu: TrayEntryFlags(TRAYENTRY_SUBMENU)
    elif item.isCheckbox: TrayEntryFlags(TRAYENTRY_CHECKBOX)
    else: TrayEntryFlags(TRAYENTRY_BUTTON)
  if not item.enabled:
    flags = flags or TrayEntryFlags(TRAYENTRY_DISABLED)
  if item.isCheckbox and item.checked:
    flags = flags or TrayEntryFlags(TRAYENTRY_CHECKED)
  item.fHandle = insertTrayEntryAt(menu, -1.cint, item.caption.cstring, flags)
  if item.fHandle == nil:
    return
  if item.isSubmenu:
    item.fSubmenu = createTraySubmenu(item.fHandle)
    for child in item.children:
      attachNativeEntry(item.fSubmenu, child)
  else:
    setTrayEntryCallback(item.fHandle, trayEntryCallback, cast[pointer](item.fId))

proc snapshot(items: seq[TrayMenuItem]): seq[SniMenuItem] =
  for item in items:
    result.add SniMenuItem(
      id: (if item.isSeparator: item.fSeparatorId else: int32(item.fId)),
      label: item.caption,
      enabled: item.enabled,
      separator: item.isSeparator,
      checkbox: item.isCheckbox,
      checked: item.checked,
      submenu: item.isSubmenu,
      children: snapshot(item.children),
      iconPng: item.fIconPng)

proc syncMenu(t: TrayIcon) =
  if t.fSni != nil and t.fMenuDirty:
    t.fMenuDirty = false
    t.fSni.setItems(snapshot(t.fItems))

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

func iconPath*(item: TrayMenuItem): string =
  if item == nil: "" else: item.fIconPath

func available*(t: TrayIcon): bool =
  ## True while a native tray icon exists, i.e. after a successful `show`.
  t != nil and (t.fSni != nil or t.fTray != nil)

func sniBusName*(t: TrayIcon): string =
  ## D-Bus name of the StatusNotifierItem, "" when that backend is not in use.
  if t == nil: "" else: t.fSni.busName

proc poll*(t: TrayIcon) =
  ## Answers pending tray requests and applies menu item changes. Runs
  ## automatically while `Application` processes events; call it only when
  ## driving the tray without that loop. UI thread only.
  if t == nil or t.fSni == nil:
    return
  GC_ref(t)                     # a menu callback may destroy the icon and drop the
  defer: GC_unref(t)            # last reference to it while it is being polled
  t.syncMenu()
  t.fSni.poll()
  t.syncMenu()      # a handler may have changed the menu

proc setIcon*(t: TrayIcon, iconPath: string) =
  ## Sets the tray icon from an image file (PNG/SVG/etc. via `sdl3_image.load`).
  ## The temporary SDL surface is destroyed immediately after updating the tray.
  if t == nil:
    return
  t.fIconPath = iconPath
  if t.fSni != nil:
    t.fSni.setPixmaps(loadSniPixmaps(iconPath))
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
  if t.fSni != nil:
    t.fSni.setTitle(text)
  if t.fTray != nil:
    setTrayTooltip(t.fTray, if text.len > 0: text.cstring else: nil)

proc setIcon*(item: TrayMenuItem, iconPath: string) =
  ## Sets the icon of a tray menu item from an image file; "" removes it. A
  ## file that cannot be read shows no icon. Menu item icons appear only with
  ## the StatusNotifierItem backend.
  if item == nil or item.isSeparator:
    return
  item.fIconPath = iconPath
  item.fIconPng = loadMenuIconPng(iconPath)
  if item.fOwner != nil:
    item.fOwner.fMenuDirty = true

proc newEntry(caption: string, onClick: proc (), enabled: bool,
              iconPath: string): TrayMenuItem =
  let id = nextItemId
  inc nextItemId
  result = TrayMenuItem(caption: caption, enabled: enabled, onClick: onClick,
                        fId: id)
  result.setIcon(iconPath)
  itemRegistry[id] = result

proc newSeparator(): TrayMenuItem =
  result = TrayMenuItem(isSeparator: true, fSeparatorId: nextSeparatorId)
  inc nextSeparatorId

func isOpenSubmenu(item: TrayMenuItem): bool =
  ## False for nil, plain items and submenus already removed from their menu.
  item != nil and item.isSubmenu and item.fId != 0

proc append(t: TrayIcon, item: TrayMenuItem) =
  item.fOwner = t
  t.fItems.add(item)
  attachNativeEntry(t.fMenu, item)
  t.fMenuDirty = true
  t.syncMenu()

proc append(t: TrayIcon, parent, item: TrayMenuItem) =
  item.fOwner = t
  parent.children.add(item)
  attachNativeEntry(parent.fSubmenu, item)
  t.fMenuDirty = true
  t.syncMenu()

proc addItem*(t: TrayIcon, caption: string, onClick: proc (),
              enabled = true, iconPath = ""): TrayMenuItem {.discardable.} =
  ## Appends a clickable menu item to the tray menu. `iconPath` is an optional
  ## image file shown next to the caption (see `setIcon`).
  if t == nil:
    return nil
  result = newEntry(caption, onClick, enabled, iconPath)
  t.append(result)

proc addItem*(t: TrayIcon, parent: TrayMenuItem, caption: string,
              onClick: proc (), enabled = true,
              iconPath = ""): TrayMenuItem {.discardable.} =
  ## Appends a clickable item to the submenu `parent` (see `addSubmenu`).
  ## Returns nil when `parent` is not a submenu of the menu.
  if t == nil or not parent.isOpenSubmenu:
    return nil
  result = newEntry(caption, onClick, enabled, iconPath)
  t.append(parent, result)

proc addSubmenu*(t: TrayIcon, caption: string, enabled = true,
                 iconPath = ""): TrayMenuItem {.discardable.} =
  ## Appends an item that opens a submenu. Fill it with `addItem(parent, ...)`.
  if t == nil:
    return nil
  result = newEntry(caption, nil, enabled, iconPath)
  result.isSubmenu = true
  t.append(result)

proc addSeparator*(t: TrayIcon) =
  ## Appends a separator line to the tray menu.
  if t == nil:
    return
  t.append(newSeparator())

proc addSeparator*(t: TrayIcon, parent: TrayMenuItem) =
  ## Appends a separator line to the submenu `parent`.
  if t == nil or not parent.isOpenSubmenu:
    return
  t.append(parent, newSeparator())

proc setEnabled*(item: TrayMenuItem, enabled: bool) =
  ## Enables or disables a tray menu item.
  if item == nil or item.isSeparator:
    return
  item.enabled = enabled
  if item.fOwner != nil:
    item.fOwner.fMenuDirty = true
  if item.fHandle != nil:
    setTrayEntryEnabled(item.fHandle, enabled)

proc setChecked*(item: TrayMenuItem, checked: bool) =
  ## Updates the checked state of a checkbox tray menu item.
  if item == nil or item.isSeparator:
    return
  item.checked = checked
  if item.fOwner != nil:
    item.fOwner.fMenuDirty = true
  if item.fHandle != nil:
    setTrayEntryChecked(item.fHandle, checked)

proc setCaption*(item: TrayMenuItem, caption: string) =
  ## Updates the label of a tray menu item.
  if item == nil or item.isSeparator:
    return
  item.caption = caption
  if item.fOwner != nil:
    item.fOwner.fMenuDirty = true
  if item.fHandle != nil:
    setTrayEntryLabel(item.fHandle, caption.cstring)

proc release(items: var seq[TrayMenuItem]) =
  ## Removes native entries and callbacks, submenu contents first.
  for item in items:
    release(item.children)
    item.fOwner = nil
    item.fSubmenu = nil
    if item.fHandle != nil:
      removeTrayEntry(item.fHandle)
      item.fHandle = nil
    if item.fId != 0:
      itemRegistry.del(item.fId)
      item.fId = 0
  items.setLen(0)

proc clearMenu*(t: TrayIcon) =
  ## Removes all items from the tray menu and unregisters their callbacks.
  if t == nil:
    return
  release(t.fItems)
  t.fMenuDirty = true
  t.syncMenu()

proc clearChildren*(t: TrayIcon, parent: TrayMenuItem) =
  ## Empties the submenu `parent` and unregisters the callbacks of its items.
  if t == nil or parent == nil:
    return
  release(parent.children)
  t.fMenuDirty = true
  t.syncMenu()

func findEntry(items: seq[TrayMenuItem], id: int): TrayMenuItem =
  for item in items:
    if not item.isSeparator and item.fId == id:
      return item
    let child = findEntry(item.children, id)
    if child != nil:
      return child

proc sniMenuClicked(t: TrayIcon, id: int32) =
  let item = findEntry(t.fItems, int(id))
  if item != nil and item.enabled:
    if item.isCheckbox:                 # SDL toggles checkboxes itself, too
      item.checked = not item.checked
      t.fMenuDirty = true
    dispatchTrayItem(item.fId)

proc showSni(t: TrayIcon): bool =
  let name =
    if Application.appId.len > 0: Application.appId
    elif t.fTooltip.len > 0: t.fTooltip
    else: "nimvcl"
  t.fSni = newSni(name, t.fTooltip, loadSniPixmaps(t.fIconPath), snapshot(t.fItems))
  if t.fSni == nil:
    return false
  t.fMenuDirty = false
  t.fSni.onActivate = proc () =
    let cb = t.onClick
    if cb != nil: cb()
  t.fSni.onMenuItemClick = proc (id: int32) =
    t.sniMenuClicked(id)
  t.fPoll = newTimer(t, PollIntervalMs)
  t.fPoll.onTimer = proc (sender: Timer) =
    t.poll()
  t.fPoll.enabled = true
  true

proc show*(t: TrayIcon) =
  ## Creates and displays the native system tray icon and its menu.
  ## Degrades gracefully (stays hidden, no error) if the platform cannot create
  ## a tray icon (e.g. headless/offscreen video driver).
  if t == nil:
    return
  if t.fVisible and t.available:
    if t.fPoll != nil:
      t.fPoll.enabled = true      # `Application.shutdown` stops all timers
    return
  initPlatform()
  when defined(linux):
    if t.showSni():
      t.fVisible = true
      return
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
    attachNativeEntry(t.fMenu, item)

proc detach(items: seq[TrayMenuItem]) =
  ## Forgets the native handles, which die with the tray.
  for item in items:
    item.fHandle = nil
    item.fSubmenu = nil
    detach(item.children)

proc hide*(t: TrayIcon) =
  ## Hides (destroys) the native tray icon while keeping configured menu items
  ## so a subsequent `show` restores them.
  if t == nil:
    return
  detach(t.fItems)
  if t.fPoll != nil:
    t.fPoll.free()
    if t.fPoll.owner != nil:
      removeComponent(t.fPoll.owner, t.fPoll)
    t.fPoll = nil
  if t.fSni != nil:
    t.fSni.onActivate = nil
    t.fSni.onMenuItemClick = nil
    t.fSni.close()
    t.fSni = nil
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

proc `tooltip=`*(t: TrayIcon, value: string) = t.setTooltip(value)
proc `iconPath=`*(t: TrayIcon, value: string) = t.setIcon(value)
