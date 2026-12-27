## `TrayIcon`: system tray icon and context menu.
##
## On Linux a native StatusNotifierItem (`platform/sni`) is used when a tray
## host accepts it; it is polled by an internal 100 ms `Timer` on the UI thread
## and is the only backend that reports left clicks (`onClick`). Otherwise
## SDL3's tray API is used.
##
## Icon resolution order: a valid `images[imageIndex]`
## (default `imageIndex = -1`), then `picture`, then `iconPath` (file fallback).
## Changes to `images` update an active icon live; `images = nil`, `destroy`
## and `releaseResources` detach the listener.
##
## Menu source: attach a `PopupMenu` via `popupMenu` to adapt its visible items
## (captions with `&` mnemonics stripped, separators, submenus, check/radio and
## enabled states, menu item icons, `MenuItem.onClick` and linked `Action`s),
## or use the direct `addItem`/`addSubmenu`/`addSeparator` API when `popupMenu`
## is nil.
##
## Menu entry callbacks fired by SDL/GTK are marshalled back onto the UI thread
## via `runOnUi` using an integer item ID lookup table so the `{.cdecl.}`
## callback never touches GC-managed Nim state directly.

import std/[os, tables, times]
import sdl3 except Color
from sdl3_image import nil
import ../platform/[events, sni]
import ../graphics/image
import ../core/[component, control, design, form, input, application, timer, fdwatch]
import ./[common, imagelist, menus]

const
  PollIntervalMs = 100
  MaxMenuIcons = 256
  SeparatorIdBase = 0x40000000'i32   ## menu ids of separators (they have no item id)

# `nim-lang/sdl3` declares `createTray(icon: Surface, ...)` by value instead of
# `ptr Surface` (C signature is `SDL_CreateTray(SDL_Surface *icon, const char *tooltip)`).
when defined(emscripten):
  proc sdlCreateTray(icon: ptr Surface, tooltip: cstring): Tray {.
      cdecl, importc: "SDL_CreateTray".}
else:
  proc sdlCreateTray(icon: ptr Surface, tooltip: cstring): Tray {.
      cdecl, importc: "SDL_CreateTray", dynlib: sdl3.LibName.}

type PendingLink = object
  ## Links a tray icon that waits for its form into `pendingTrays`, without
  ## keeping it alive: a form that is never shown can still be collected.
  tray: pointer                    ## the `TrayIcon` this is a field of; nil: not linked
  prev, next: ptr PendingLink

var pendingTrays: ptr PendingLink  # the most recent first

proc unlink(l: PendingLink) =
  if l.tray == nil: return
  if l.prev != nil: l.prev.next = l.next else: pendingTrays = l.next
  if l.next != nil: l.next.prev = l.prev

proc `=destroy`(l: PendingLink) = unlink(l)
proc `=copy`(a: var PendingLink, b: PendingLink) {.error.}

type
  TrayClickEvent* = proc ()
    ## Left click callback on a `TrayIcon` (StatusNotifierItem backend only).

  TrayMenuItem* = ref object
    caption*: string
    enabled*: bool
    checked*: bool
    isCheckbox*: bool
    isRadio*: bool
    isSeparator*: bool
    onClick*: proc ()
    isSubmenu*: bool
    children*: seq[TrayMenuItem]   ## entries of a submenu
    fId: int                       ## 0 for separators and removed items
    fSeparatorId: int32            ## id of a separator in the exported menu
    fHandle: TrayEntry
    fSubmenu: TrayMenu             ## SDL backend only
    fIconPath: string
    fIconPng: seq[byte]            ## encoded once, when the path or image is set
    fIconImageId: uint64           ## adapted MenuItem icon cache key (0: none)
    fIconImageGen: uint32          ## adapted MenuItem icon cache generation
    fSourceItem: MenuItem          ## source MenuItem when adapted from `popupMenu`
    fOwner: TrayIcon

  TrayIcon* = ref object of Component
    fTooltip: string
    fIconPath: string
    fPicture: Image
    fImages: ImageListRef
    fImageIndex: int
    fPopupMenu: PopupMenu
    fPopupImages: ImageListRef     ## subscription to `fPopupMenu.images`
    fPopupItems: seq[TrayMenuItem] ## adapted entries while `fPopupMenu != nil`
    fVisible: bool                 ## true while a native tray icon is active
    fPendingShow: bool             ## `visible = true` deferred until owner form shows
    fPending: PendingLink
    fDesignMode: bool              ## inert in a form designer (see `prepareForDesign`)
    fTray: Tray
    fMenu: TrayMenu
    fItems: seq[TrayMenuItem]      ## manual items (used while `fPopupMenu == nil`)
    fSni: Sni
    fPoll: Timer                   ## only without `fWatch`, or to follow `fPopupMenu`
    fWatch: FdWatch                ## answers the desktop as soon as it asks
    fMenuDirty: bool
    onClick*: TrayClickEvent       ## left click on the icon (StatusNotifierItem backend only)

type MenuIconKey = tuple[path: string, changed: times.Time, size: BiggestInt]

var
  menuIcons: Table[MenuIconKey, seq[byte]]      ## see `menuIconFor`
  itemRegistry: Table[int, TrayMenuItem]
  nextItemId = 1
  nextSeparatorId = SeparatorIdBase
  livePopupTrays: seq[TrayIcon]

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

func activeItems(t: TrayIcon): seq[TrayMenuItem] =
  if t == nil: @[]
  elif t.fPopupMenu != nil: t.fPopupItems
  else: t.fItems

proc snapshot(items: seq[TrayMenuItem]): seq[SniMenuItem] =
  result = @[]
  for item in items:
    result.add SniMenuItem(
      id: (if item.isSeparator: item.fSeparatorId else: int32(item.fId)),
      label: item.caption,
      enabled: item.enabled,
      separator: item.isSeparator,
      checkbox: item.isCheckbox,
      checked: item.checked,
      radio: item.isRadio,
      submenu: item.isSubmenu,
      children: snapshot(item.children),
      iconPng: item.fIconPng)

proc syncMenu(t: TrayIcon) =
  if t.fSni != nil and t.fMenuDirty:
    t.fMenuDirty = false
    t.fSni.setItems(snapshot(t.activeItems))

proc initTrayIcon*(t: TrayIcon, owner: Component = nil) =
  ## Initialises a `TrayIcon` component (for subclass constructors).
  t.initComponent(owner)
  t.fImageIndex = -1

proc newTrayIcon*(owner: Component = nil, tooltip = "",
                  iconPath = ""): TrayIcon {.discardable.} =
  ## Creates a `TrayIcon` component. Call `show` (or set `visible = true`) to
  ## create the native tray icon.
  new result
  result.initTrayIcon(owner)
  result.fTooltip = tooltip
  result.fIconPath = iconPath

func tooltip*(t: TrayIcon): string =
  if t == nil: "" else: t.fTooltip

func iconPath*(t: TrayIcon): string =
  if t == nil: "" else: t.fIconPath

func picture*(t: TrayIcon): Image =
  if t == nil: nil else: t.fPicture

func images*(t: TrayIcon): ImageList =
  if t == nil: nil else: t.fImages.list

func imageIndex*(t: TrayIcon): int =
  if t == nil: -1 else: t.fImageIndex

func popupMenu*(t: TrayIcon): PopupMenu =
  if t == nil: nil else: t.fPopupMenu

func resolvedImage*(t: TrayIcon): Image =
  ## Effective in-memory icon image: `images[imageIndex]`, else `picture`,
  ## else nil (in which case `iconPath` is used as a file fallback).
  if t == nil: return nil
  let il = t.fImages.list
  if il != nil: result = il.image(t.fImageIndex)
  if result == nil: result = t.fPicture

func visible*(t: TrayIcon): bool =
  if t == nil: false else: t.fVisible or t.fPendingShow

func items*(t: TrayIcon): seq[TrayMenuItem] =
  t.activeItems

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

proc resolvedSniPixmaps(t: TrayIcon): seq[SniPixmap] =
  result = @[]
  let img = t.resolvedImage()
  if img != nil:
    return sniPixmaps(img)
  if t.fIconPath.len > 0:
    return loadSniPixmaps(t.fIconPath)

proc withResolvedSdlSurface(t: TrayIcon, body: proc(surf: ptr Surface)) =
  ## Passes the resolved SDL surface to `body`. Surfaces backed by an `Image`
  ## remain owned by that `Image` (never destroyed here); surfaces loaded from
  ## `iconPath` are destroyed right after `body` returns.
  let img = t.resolvedImage()
  if img != nil and img.surface != nil:
    body(img.surface)
    return
  if t.fIconPath.len > 0:
    let surf = sdl3_image.load(t.fIconPath.cstring)
    if surf != nil:
      try: body(surf)
      finally: destroySurface(surf)
      return
  body(nil)

proc refreshIcon(t: TrayIcon) =
  if t == nil:
    return
  if t.fSni != nil:
    t.fSni.setPixmaps(t.resolvedSniPixmaps())
  if t.fTray != nil:
    t.withResolvedSdlSurface(proc(surf: ptr Surface) =
      setTrayIcon(t.fTray, surf))

proc syncPopupMenu(t: TrayIcon)

proc poll*(t: TrayIcon) =
  ## Answers pending tray requests and applies menu item changes. Runs
  ## automatically while `Application` processes events; call it only when
  ## driving the tray without that loop. UI thread only.
  if t == nil or t.fSni == nil:
    return
  GC_ref(t)                     # a menu callback may destroy the icon and drop the
  defer: GC_unref(t)            # last reference to it while it is being polled
  if t.fPopupMenu != nil:
    t.syncPopupMenu()
  t.syncMenu()
  t.fSni.poll()
  if t.fPopupMenu != nil:
    t.syncPopupMenu()
  t.syncMenu()      # a handler may have changed the menu

proc setIcon*(t: TrayIcon, iconPath: string) =
  ## Sets the fallback tray icon file path (PNG/SVG/etc. via `sdl3_image.load`).
  ## Used when neither `picture` nor `images[imageIndex]` resolves to an `Image`.
  ## Any temporary SDL surface loaded from disk is destroyed immediately.
  if t == nil:
    return
  t.fIconPath = iconPath
  t.refreshIcon()

proc `picture=`*(t: TrayIcon, value: Image) =
  ## Sets the in-memory tray icon `Image` used when the list entry is missing.
  if t == nil:
    return
  t.fPicture = value
  t.refreshIcon()

proc `images=`*(t: TrayIcon, value: ImageList) =
  ## Sets the `ImageList` used with `imageIndex` (takes precedence over `picture`).
  ## Subscribes for live updates; nil detaches.
  if t == nil or value == t.fImages.list:
    return
  let tray = t
  t.fImages.attach(value, proc() =
    tray.refreshIcon())
  t.refreshIcon()

proc `imageIndex=`*(t: TrayIcon, value: int) =
  ## Selects an icon from `images` (-1 or out of range uses `picture` or `iconPath`).
  if t == nil or value == t.fImageIndex:
    return
  t.fImageIndex = value
  t.refreshIcon()

proc setTooltip*(t: TrayIcon, text: string) =
  ## Updates the tray icon's hover tooltip.
  if t == nil:
    return
  t.fTooltip = text
  if t.fSni != nil:
    t.fSni.setTitle(text)
  if t.fTray != nil:
    setTrayTooltip(t.fTray, if text.len > 0: text.cstring else: nil)

proc menuIconFor(path: string): seq[byte] =
  ## `loadMenuIconPng`, remembered while the file stays the same: programs rebuild
  ## a menu for any change in it, and entries often share a default icon.
  if path.len == 0: return
  var key = default(MenuIconKey)
  try:
    let info = getFileInfo(path)
    key = (path, info.lastWriteTime, info.size)
  except OSError: return
  menuIcons.withValue(key, png): return png[]
  result = loadMenuIconPng(path)
  if menuIcons.len >= MaxMenuIcons: menuIcons.clear()
  menuIcons[key] = result

proc setIcon*(item: TrayMenuItem, iconPath: string) =
  ## Sets the icon of a tray menu item from an image file; "" removes it. A
  ## file that cannot be read shows no icon. Menu item icons appear only with
  ## the StatusNotifierItem backend.
  if item == nil or item.isSeparator:
    return
  item.fIconPath = iconPath
  item.fIconImageId = 0
  item.fIconImageGen = 0
  let png = menuIconFor(iconPath)
  if png == item.fIconPng: return
  item.fIconPng = png
  if item.fOwner != nil:
    item.fOwner.fMenuDirty = true

proc newEntry(caption: string, onClick: proc (), enabled: bool,
              iconPath: string): TrayMenuItem =
  let id = nextItemId
  inc nextItemId
  result = TrayMenuItem(caption: caption, enabled: enabled, onClick: onClick,
                        fId: id)
  if iconPath.len > 0:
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
  if t.fPopupMenu == nil:
    attachNativeEntry(t.fMenu, item)
    t.fMenuDirty = true
    t.syncMenu()

proc append(t: TrayIcon, parent, item: TrayMenuItem) =
  item.fOwner = t
  parent.children.add(item)
  if t.fPopupMenu == nil:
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
  if item.enabled != enabled and item.fOwner != nil:
    item.fOwner.fMenuDirty = true
  item.enabled = enabled
  if item.fHandle != nil:
    setTrayEntryEnabled(item.fHandle, enabled)

proc setChecked*(item: TrayMenuItem, checked: bool) =
  ## Updates the checked state of a checkbox tray menu item.
  if item == nil or item.isSeparator:
    return
  if item.checked != checked and item.fOwner != nil:
    item.fOwner.fMenuDirty = true
  item.checked = checked
  if item.fHandle != nil:
    setTrayEntryChecked(item.fHandle, checked)

proc setCaption*(item: TrayMenuItem, caption: string) =
  ## Updates the label of a tray menu item.
  if item == nil or item.isSeparator:
    return
  if item.caption != caption and item.fOwner != nil:
    item.fOwner.fMenuDirty = true
  item.caption = caption
  if item.fHandle != nil:
    setTrayEntryLabel(item.fHandle, caption.cstring)

proc release(items: var seq[TrayMenuItem]) =
  ## Removes native entries and callbacks, submenu contents first.
  for item in items:
    release(item.children)
    item.fOwner = nil
    item.fSubmenu = nil
    item.fSourceItem = nil
    if item.fHandle != nil:
      removeTrayEntry(item.fHandle)
      item.fHandle = nil
    if item.fId != 0:
      itemRegistry.del(item.fId)
      item.fId = 0
  items.setLen(0)

proc detachNative(items: seq[TrayMenuItem]) =
  ## Removes native SDL entries without discarding item definitions or IDs.
  for item in items:
    detachNative(item.children)
    item.fSubmenu = nil
    if item.fHandle != nil:
      removeTrayEntry(item.fHandle)
      item.fHandle = nil

proc clearMenu*(t: TrayIcon) =
  ## Removes all manual items from the tray menu and unregisters their callbacks.
  if t == nil:
    return
  release(t.fItems)
  if t.fPopupMenu == nil:
    t.fMenuDirty = true
    t.syncMenu()

proc clearChildren*(t: TrayIcon, parent: TrayMenuItem) =
  ## Empties the submenu `parent` and unregisters the callbacks of its items.
  if t == nil or parent == nil:
    return
  release(parent.children)
  if t.fPopupMenu == nil:
    t.fMenuDirty = true
    t.syncMenu()

# --------------------------------------------------------- PopupMenu adapter

func visibleChildren(root: MenuItem): seq[MenuItem] =
  result = @[]
  if root == nil: return
  for child in root:
    if child.visible:
      result.add child

func menuItemImage(m: MenuItem): Image =
  let il = m.images
  if il != nil: il.image(m.imageIndex) else: nil

func isPopupCheckItem(m: MenuItem): bool =
  not m.hasSubmenu and (m.checked or m.autoCheck or m.radioItem)

proc clearPendingShow(t: TrayIcon) =
  t.fPendingShow = false
  unlink(t.fPending)
  t.fPending.tray = nil

proc registerLivePopup(t: TrayIcon) =
  if t != nil and t notin livePopupTrays:
    livePopupTrays.add t

proc unregisterLivePopup(t: TrayIcon) =
  let i = livePopupTrays.find(t)
  if i >= 0: livePopupTrays.delete(i)

proc attachPopupImages(t: TrayIcon) =
  let pmImgs = if t.fPopupMenu != nil: t.fPopupMenu.images else: nil
  if pmImgs == t.fPopupImages.list: return
  let tray = t
  t.fPopupImages.attach(pmImgs, proc() =
    tray.syncPopupMenu())

proc makePopupItemClick(t: TrayIcon, pm: PopupMenu, src: MenuItem,
                        adapted: TrayMenuItem): proc () =
  result = proc () =
    if src == nil: return
    src.click()
    if t != nil and t.fPopupMenu == pm:
      t.syncPopupMenu()
      # Reassert checkbox state on SDL (native backends auto-toggle on click).
      if adapted.fHandle != nil and adapted.isCheckbox:
        setTrayEntryChecked(adapted.fHandle, adapted.checked)

proc buildPopupItems(t: TrayIcon, pm: PopupMenu, root: MenuItem): seq[TrayMenuItem] =
  result = @[]
  for m in visibleChildren(root):
    if m.isSeparator:
      let sep = newSeparator()
      sep.fOwner = t
      sep.fSourceItem = m
      result.add sep
      continue
    let sub = m.hasSubmenu
    let chk = isPopupCheckItem(m)
    let item = newEntry(displayText(m.caption), nil, m.enabled, "")
    item.fOwner = t
    item.fSourceItem = m
    item.isSubmenu = sub
    item.isCheckbox = chk
    item.isRadio = chk and m.radioItem
    item.checked = if chk: m.checked else: false
    let img = menuItemImage(m)
    if img != nil:
      item.fIconImageId = img.id
      item.fIconImageGen = img.generation
      item.fIconPng = menuIconPng(img)
    if sub:
      item.children = buildPopupItems(t, pm, m)
    else:
      item.onClick = makePopupItemClick(t, pm, m, item)
    result.add item

func matchesPopupShape(adapted: seq[TrayMenuItem], root: MenuItem): bool =
  let vis = visibleChildren(root)
  if adapted.len != vis.len:
    return false
  for i, m in vis:
    let item = adapted[i]
    if item.fSourceItem != m or item.isSeparator != m.isSeparator:
      return false
    if not m.isSeparator:
      let sub = m.hasSubmenu
      let chk = isPopupCheckItem(m)
      let rad = chk and m.radioItem
      if item.isSubmenu != sub or item.isCheckbox != chk or item.isRadio != rad:
        return false
      if sub and not matchesPopupShape(item.children, m):
        return false
  true

proc updatePopupInPlace(adapted: seq[TrayMenuItem], root: MenuItem, dirty: var bool) =
  let vis = visibleChildren(root)
  for i, m in vis:
    if m.isSeparator: continue
    let item = adapted[i]
    let cap = displayText(m.caption)
    if item.caption != cap:
      item.caption = cap
      dirty = true
      if item.fHandle != nil:
        setTrayEntryLabel(item.fHandle, cap.cstring)
    if item.enabled != m.enabled:
      item.enabled = m.enabled
      dirty = true
      if item.fHandle != nil:
        setTrayEntryEnabled(item.fHandle, m.enabled)
    let chk = if item.isCheckbox: m.checked else: false
    if item.checked != chk:
      item.checked = chk
      dirty = true
      if item.fHandle != nil:
        setTrayEntryChecked(item.fHandle, chk)
    let img = menuItemImage(m)
    let imgId = if img != nil: img.id else: 0'u64
    let imgGen = if img != nil: img.generation else: 0'u32
    if item.fIconImageId != imgId or item.fIconImageGen != imgGen:
      item.fIconImageId = imgId
      item.fIconImageGen = imgGen
      item.fIconPng = if img != nil: menuIconPng(img) else: @[]
      dirty = true
    if item.isSubmenu:
      updatePopupInPlace(item.children, m, dirty)

proc syncPopupMenu(t: TrayIcon) =
  if t == nil or t.fPopupMenu == nil:
    return
  t.attachPopupImages()
  let root = t.fPopupMenu.items
  if matchesPopupShape(t.fPopupItems, root):
    var dirty = false
    updatePopupInPlace(t.fPopupItems, root, dirty)
    if dirty:
      t.fMenuDirty = true
      t.syncMenu()
    return
  release(t.fPopupItems)
  t.fPopupItems = buildPopupItems(t, t.fPopupMenu, root)
  if t.fMenu != nil:
    for item in t.fPopupItems:
      attachNativeEntry(t.fMenu, item)
  t.fMenuDirty = true
  t.syncMenu()

proc refreshMenu*(t: TrayIcon) =
  ## Re-synchronises the tray menu from the attached `popupMenu` (if any).
  ## Called automatically before SNI opens the menu, on poll ticks, on idle
  ## while visible, and after adapted item clicks; call manually when driving
  ## the tray without the event loop.
  if t == nil or t.fPopupMenu == nil:
    return
  t.syncPopupMenu()

proc startPolling(t: TrayIcon)

proc `popupMenu=`*(t: TrayIcon, value: PopupMenu) =
  ## Attaches a `PopupMenu` to drive the tray icon's context menu (nil detaches
  ## and restores any manually added `TrayMenuItem`s).
  if t == nil or value == t.fPopupMenu:
    return
  let hadPopup = t.fPopupMenu != nil
  if hadPopup:
    release(t.fPopupItems)
    t.fPopupImages.detach()
  else:
    detachNative(t.fItems)
  t.fPopupMenu = value
  if value != nil:
    t.attachPopupImages()
    t.fPopupItems = buildPopupItems(t, value, value.items)
    if t.fMenu != nil:
      for item in t.fPopupItems:
        attachNativeEntry(t.fMenu, item)
    if t.available:
      t.registerLivePopup()
  else:
    t.unregisterLivePopup()
    if t.fMenu != nil:
      for item in t.fItems:
        attachNativeEntry(t.fMenu, item)
  t.fMenuDirty = true
  t.syncMenu()
  t.startPolling()

# ------------------------------------------------------------- SNI & lifecycle

func findEntry(items: seq[TrayMenuItem], id: int): TrayMenuItem =
  for item in items:
    if not item.isSeparator and item.fId == id:
      return item
    let child = findEntry(item.children, id)
    if child != nil:
      return child

proc sniMenuClicked(t: TrayIcon, id: int32) =
  let item = findEntry(t.activeItems, int(id))
  if item != nil and item.enabled:
    if item.isCheckbox and item.fSourceItem == nil:  # SDL toggles checkboxes itself, too
      item.checked = not item.checked
      t.fMenuDirty = true
    dispatchTrayItem(item.fId)

proc sniAboutToShow(t: TrayIcon): bool =
  if t == nil or t.fPopupMenu == nil:
    return false
  let before = snapshot(t.fPopupItems)
  if menuOpening != nil:
    menuOpening()
  if t.fPopupMenu != nil and t.fPopupMenu.onPopup != nil:
    t.fPopupMenu.popupComponent = t
    t.fPopupMenu.onPopup(t.fPopupMenu)
  if t.fPopupMenu != nil:
    t.syncPopupMenu()
  t.syncMenu()
  t.fPopupMenu != nil and snapshot(t.fPopupItems) != before

proc startPolling(t: TrayIcon) =
  ## Also restarts what `Application.shutdown` stopped.
  if t.fSni == nil: return
  if not t.fWatch.active:
    t.fWatch = watchFd(t.fSni.pollFd,
      proc() =
        t.poll()
        if t.fSni.pollFd < 0: t.fWatch.stop(),      # the bus is gone
      proc(): bool =
        t.fSni.pollFd >= 0 and (t.fMenuDirty or t.fSni.hasPending))
  # Nothing announces a change inside a `PopupMenu`, so that one is compared.
  let ticking = not t.fWatch.active or t.fPopupMenu != nil
  if ticking and t.fPoll == nil:
    t.fPoll = newTimer(t, PollIntervalMs)
    t.fPoll.onTimer = proc (sender: Timer) =
      t.poll()
  if t.fPoll != nil: t.fPoll.enabled = ticking

proc showSni(t: TrayIcon): bool =
  let name =
    if Application.appId.len > 0: Application.appId
    elif t.fTooltip.len > 0: t.fTooltip
    else: "nimvcl"
  if t.fPopupMenu != nil:
    t.syncPopupMenu()
  t.fSni = newSni(name, t.fTooltip, t.resolvedSniPixmaps(), snapshot(t.activeItems))
  if t.fSni == nil:
    return false
  t.fMenuDirty = false
  t.fSni.onActivate = proc () =
    let cb = t.onClick
    if cb != nil: cb()
  t.fSni.onMenuItemClick = proc (id: int32) =
    t.sniMenuClicked(id)
  t.fSni.onAboutToShow = proc (id: int32): bool =
    t.sniAboutToShow()
  t.startPolling()
  true

proc isInsideDesignScope(c: Control): bool =
  if c == nil: return false
  let h = c.host
  if h != nil and h of UiRoot:
    let ui = UiRoot(h)
    for d in ui.designers:
      if d == nil or d.scope == nil: continue
      var x = c
      while x != nil:
        if x == Control(d.scope): return true
        x = Control(x.parent)
  false

proc canShowNow(t: TrayIcon): bool =
  ## True when setting `visible = true` may create the native tray icon now.
  ## Returns false in design mode, or while owned by an unshown `Form`, a
  ## detached `Control`/`Frame`, or anything inside an active `DesignHook`
  ## scope (preventing the IDE designer or non-shown form loads from spawning
  ## live tray icons).
  if t == nil or t.fDesignMode: return false
  var c = t.owner
  while c != nil:
    if c of Form:
      let f = Form(c)
      if not f.hasWindow: return false
      if isInsideDesignScope(Control(f)): return false
      return true
    if c of Control:
      let ctl = Control(c)
      if isInsideDesignScope(ctl): return false
      let r = ctl.root
      if r of Form:
        if not Form(r).hasWindow: return false
        if isInsideDesignScope(r): return false
        return true
      return false
    c = c.owner
  true

proc show*(t: TrayIcon) =
  ## Creates and displays the native system tray icon and its menu.
  ## Degrades gracefully (stays hidden, no error) if the platform cannot create
  ## a tray icon (e.g. headless/offscreen video driver). Inert after
  ## `prepareForDesign`.
  if t == nil:
    return
  if t.fDesignMode:
    t.fPendingShow = true
    return
  t.clearPendingShow()
  if t.fVisible and t.available:
    t.startPolling()
    if t.fPopupMenu != nil:
      t.syncPopupMenu()
      t.registerLivePopup()
    return
  if t.fPopupMenu != nil:
    t.syncPopupMenu()
  initPlatform()
  when defined(linux):
    if t.showSni():
      t.fVisible = true
      if t.fPopupMenu != nil:
        t.registerLivePopup()
      return
  let tip = if t.fTooltip.len > 0: t.fTooltip.cstring else: nil
  var tray: Tray = nil
  t.withResolvedSdlSurface(proc(surf: ptr Surface) =
    tray = sdlCreateTray(surf, tip))
  t.fTray = tray
  if t.fTray == nil:
    t.fVisible = false
    t.fMenu = nil
    return
  t.fVisible = true
  t.fMenu = createTrayMenu(t.fTray)
  for item in t.activeItems:
    attachNativeEntry(t.fMenu, item)
  if t.fPopupMenu != nil:
    t.registerLivePopup()

proc detach(items: seq[TrayMenuItem]) =
  ## Forgets the native handles, which die with the tray.
  for item in items:
    item.fHandle = nil
    item.fSubmenu = nil
    detach(item.children)

proc hide*(t: TrayIcon) =
  ## Hides (destroys) the native tray icon while keeping configured menu items
  ## and linked `popupMenu`/`images`/`picture` so a subsequent `show` restores them.
  if t == nil:
    return
  t.clearPendingShow()
  t.unregisterLivePopup()
  detach(t.fItems)
  detach(t.fPopupItems)
  t.fWatch.stop()
  if t.fPoll != nil:
    t.fPoll.free()
    if t.fPoll.owner != nil:
      removeComponent(t.fPoll.owner, t.fPoll)
    t.fPoll = nil
  if t.fSni != nil:
    t.fSni.onActivate = nil
    t.fSni.onMenuItemClick = nil
    t.fSni.onAboutToShow = nil
    t.fSni.close()
    t.fSni = nil
  if t.fTray != nil:
    destroyTray(t.fTray)
    t.fTray = nil
  t.fMenu = nil
  t.fVisible = false

method prepareForDesign*(t: TrayIcon) =
  ## Retains the requested `visible` state without creating a native tray icon
  ## in a form designer.
  let want = t.visible
  t.hide()
  t.fDesignMode = true
  t.fPendingShow = want

proc `visible=`*(t: TrayIcon, value: bool) =
  ## Shows or hides the tray icon. In design mode (`prepareForDesign`), or when
  ## owned by an unshown `Form`, a detached `Control`, or a designed surface,
  ## `visible = true` is recorded and deferred until the owning form is shown
  ## at run time (never creating a native tray icon in the IDE designer).
  if t == nil:
    return
  if t.fDesignMode:
    t.fPendingShow = value
    return
  if value:
    if t.fVisible and t.available:
      t.clearPendingShow()
      t.startPolling()
      return
    if t.canShowNow():
      t.show()
    else:
      t.fPendingShow = true
      if t.fPending.tray == nil:
        t.fPending.tray = cast[pointer](t)
        t.fPending.prev = nil
        t.fPending.next = pendingTrays
        if pendingTrays != nil: pendingTrays.prev = addr t.fPending
        pendingTrays = addr t.fPending
  else:
    t.hide()

proc destroy*(t: TrayIcon) =
  ## Hides the tray icon, clears all menu items, unregisters callbacks,
  ## detaches `images` and `popupMenu`, and detaches from the owner. Idempotent.
  if t == nil:
    return
  t.hide()
  t.clearMenu()
  release(t.fPopupItems)
  t.fPopupImages.detach()
  t.fPopupMenu = nil
  t.fImages.detach()
  t.fPicture = nil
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

proc idleTraySync() =
  if pendingTrays != nil:
    var pending: seq[TrayIcon] = @[]     # showing one changes the list
    var l = pendingTrays
    while l != nil:
      pending.add cast[TrayIcon](l.tray)
      l = l.next
    for i in countdown(pending.high, 0):
      let t = pending[i]
      if t.fPendingShow and t.canShowNow():
        t.show()
  if livePopupTrays.len > 0:
    let live = livePopupTrays
    for t in live:
      if t.available and t.fPopupMenu != nil:
        t.syncPopupMenu()

Application.addIdleHook("trayicon", idleTraySync)
