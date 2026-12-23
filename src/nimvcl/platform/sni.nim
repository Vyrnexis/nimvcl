## Native Linux tray item: `org.kde.StatusNotifierItem` plus its
## `com.canonical.dbusmenu` context menu, as used by KDE Plasma, Waybar, the
## GNOME AppIndicator extension and others.
##
## `libdbus-1` is loaded dynamically via `std/dynlib`, so there is no hard link
## dependency (and no GTK). `newSni` returns nil when the library, the session
## bus or a StatusNotifier host is missing, and on non-Linux platforms.
##
## Single-threaded: nothing happens until `poll` is called, which answers the
## pending method calls and runs the callbacks on the calling thread. Messages
## are taken with `dbus_connection_pop_message`, so libdbus never calls back
## into Nim.

import std/[dynlib, os, unicode]
from sdl3 import ioFromDynamicMem, getIOSize, seekIO, readIO, closeIO, IOWhence
from sdl3_image import nil
import ../graphics/image

const
  ItemIface = "org.kde.StatusNotifierItem"
  MenuIface = "com.canonical.dbusmenu"
  PropsIface = "org.freedesktop.DBus.Properties"
  IntrospectIface = "org.freedesktop.DBus.Introspectable"
  PeerIface = "org.freedesktop.DBus.Peer"
  WatcherName = "org.kde.StatusNotifierWatcher"
  WatcherPath = "/StatusNotifierWatcher"
  ItemPath = "/StatusNotifierItem"
  MenuPath = "/MenuBar"
  WatcherMatch = "type='signal',sender='org.freedesktop.DBus'," &
    "interface='org.freedesktop.DBus',member='NameOwnerChanged'," &
    "arg0='org.kde.StatusNotifierWatcher'"
  ErrUnknownMethod = "org.freedesktop.DBus.Error.UnknownMethod"
  ErrUnknownProperty = "org.freedesktop.DBus.Error.UnknownProperty"
  ErrInvalidArgs = "org.freedesktop.DBus.Error.InvalidArgs"
  FallbackIconName = "application-x-executable"
  SniIconSize* = 48          ## larger icons are scaled down to this edge length
  SniMenuIconSize* = 32      ## the same for menu entry icons
  CallTimeoutMs = 1000.cint
  MaxMessagesPerPoll = 256
  MaxGroupRequestIds = 4096       ## ids accepted in one `GetGroupProperties`
  MaxGroupWantedNames = 64        ## property names accepted in one request
  MaxGroupReplyBytes = 4 * 1024 * 1024   ## projected reply size limit

  TInt32 = ord('i').cint
  TUint32 = ord('u').cint
  TBool = ord('b').cint
  TByte = ord('y').cint
  TString = ord('s').cint
  TPath = ord('o').cint
  TArray = ord('a').cint
  TVariant = ord('v').cint
  TStruct = ord('r').cint
  TDictEntry = ord('e').cint
  MsgMethodCall = 1.cint

type
  DBusBool = uint32
  DBusConnection = pointer
  DBusMessage = pointer

  DBusError {.bycopy.} = object
    name: cstring
    message: cstring
    flags: cuint
    padding1: pointer

  Iter {.bycopy.} = object
    dummy1, dummy2: pointer
    dummy3: uint32
    dummy4, dummy5, dummy6, dummy7, dummy8, dummy9, dummy10, dummy11, pad1: cint
    pad2, pad3: pointer

  DBusApi = object
    loaded, available: bool
    errorInit: proc(err: ptr DBusError) {.cdecl, raises: [].}
    errorFree: proc(err: ptr DBusError) {.cdecl, raises: [].}
    errorIsSet: proc(err: ptr DBusError): DBusBool {.cdecl, raises: [].}
    busGetPrivate: proc(busType: cint, err: ptr DBusError): DBusConnection {.cdecl, raises: [].}
    busAddMatch: proc(conn: DBusConnection, rule: cstring, err: ptr DBusError) {.cdecl, raises: [].}
    busRequestName: proc(conn: DBusConnection, name: cstring, flags: cuint,
                         err: ptr DBusError): cint {.cdecl, raises: [].}
    setExitOnDisconnect: proc(conn: DBusConnection, v: DBusBool) {.cdecl, raises: [].}
    connectionClose: proc(conn: DBusConnection) {.cdecl, raises: [].}
    connectionUnref: proc(conn: DBusConnection) {.cdecl, raises: [].}
    readWrite: proc(conn: DBusConnection, timeoutMs: cint): DBusBool {.cdecl, raises: [].}
    popMessage: proc(conn: DBusConnection): DBusMessage {.cdecl, raises: [].}
    send: proc(conn: DBusConnection, msg: DBusMessage, serial: ptr uint32): DBusBool {.cdecl, raises: [].}
    flush: proc(conn: DBusConnection) {.cdecl, raises: [].}
    sendWithReplyAndBlock: proc(conn: DBusConnection, msg: DBusMessage,
                                timeoutMs: cint, err: ptr DBusError): DBusMessage {.cdecl, raises: [].}
    newMethodCall: proc(busName, path, iface, meth: cstring): DBusMessage {.cdecl, raises: [].}
    newMethodReturn: proc(call: DBusMessage): DBusMessage {.cdecl, raises: [].}
    newError: proc(call: DBusMessage, name, text: cstring): DBusMessage {.cdecl, raises: [].}
    newSignal: proc(path, iface, name: cstring): DBusMessage {.cdecl, raises: [].}
    messageUnref: proc(msg: DBusMessage) {.cdecl, raises: [].}
    messageGetType: proc(msg: DBusMessage): cint {.cdecl, raises: [].}
    messageGetPath: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageGetInterface: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageGetMember: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageIsSignal: proc(msg: DBusMessage, iface, name: cstring): DBusBool {.cdecl, raises: [].}
    iterInitAppend: proc(msg: DBusMessage, iter: ptr Iter) {.cdecl, raises: [].}
    iterAppendBasic: proc(iter: ptr Iter, kind: cint, value: pointer): DBusBool {.cdecl, raises: [].}
    iterAppendFixedArray: proc(iter: ptr Iter, kind: cint, value: pointer,
                               n: cint): DBusBool {.cdecl, raises: [].}
    iterOpenContainer: proc(iter: ptr Iter, kind: cint, sig: cstring,
                            sub: ptr Iter): DBusBool {.cdecl, raises: [].}
    iterCloseContainer: proc(iter: ptr Iter, sub: ptr Iter): DBusBool {.cdecl, raises: [].}
    iterInit: proc(msg: DBusMessage, iter: ptr Iter): DBusBool {.cdecl, raises: [].}
    iterRecurse: proc(iter, sub: ptr Iter) {.cdecl, raises: [].}
    iterGetArgType: proc(iter: ptr Iter): cint {.cdecl, raises: [].}
    iterGetBasic: proc(iter: ptr Iter, value: pointer) {.cdecl, raises: [].}
    iterNext: proc(iter: ptr Iter): DBusBool {.cdecl, raises: [].}

  SniPixmap* = object
    ## One `IconPixmap` entry: `data` holds `width * height * 4` bytes in
    ## ARGB32 network byte order (A, R, G, B per pixel).
    width*, height*: int32
    data*: seq[byte]

  SniMenuItem* = object
    id*: int32               ## unique and greater than 0 (0 is the menu root)
    label*: string
    enabled*: bool
    separator*: bool
    checkbox*: bool
    checked*: bool
    radio*: bool             ## when `checkbox` is set, export toggle-type "radio"
    submenu*: bool           ## opens a submenu, even while it has no children
    children*: seq[SniMenuItem]
    iconPng*: seq[byte]      ## PNG file bytes sent as `icon-data`; empty: no icon

  SniConn = object
    ## Owns the libdbus connection. Its own `=destroy` runs when `SniObj` is
    ## collected: a custom destructor on `SniObj` itself would skip the other
    ## (managed) fields.
    p: DBusConnection

  SniObj = object
    onActivate*: proc ()                    ## left click on the icon
    onMenuItemClick*: proc (id: int32)
    onAboutToShow*: proc (id: int32): bool  ## before AboutToShow reply; true when menu changed
    conn: SniConn
    fBusName: string
    fId, fTitle: string
    pixmaps: seq[SniPixmap]
    items: seq[SniMenuItem]
    revision: uint32
    watcherTracked: bool  ## the StatusNotifierWatcher NameOwnerChanged match succeeded
  Sni* = ref SniObj

when defined(nimvclDbusTest):
  var failWatcherMatch*: bool

var
  api: DBusApi
  nextSeq = 0

proc loadSym[T](lib: LibHandle, name: string, target: var T): bool =
  let p = lib.symAddr(name)
  if p == nil:
    return false
  target = cast[T](p)
  true

proc ensureLoaded(): bool =
  if api.loaded:
    return api.available
  api.loaded = true
  when defined(linux):
    var lib = loadLib("libdbus-1.so.3")
    if lib == nil:
      lib = loadLib("libdbus-1.so")
    if lib == nil:
      return false
    template sym(name: string, field: untyped): bool = loadSym(lib, name, api.field)
    let ok =
      sym("dbus_error_init", errorInit) and
      sym("dbus_error_free", errorFree) and
      sym("dbus_error_is_set", errorIsSet) and
      sym("dbus_bus_get_private", busGetPrivate) and
      sym("dbus_bus_add_match", busAddMatch) and
      sym("dbus_bus_request_name", busRequestName) and
      sym("dbus_connection_set_exit_on_disconnect", setExitOnDisconnect) and
      sym("dbus_connection_close", connectionClose) and
      sym("dbus_connection_unref", connectionUnref) and
      sym("dbus_connection_read_write", readWrite) and
      sym("dbus_connection_pop_message", popMessage) and
      sym("dbus_connection_send", send) and
      sym("dbus_connection_flush", flush) and
      sym("dbus_connection_send_with_reply_and_block", sendWithReplyAndBlock) and
      sym("dbus_message_new_method_call", newMethodCall) and
      sym("dbus_message_new_method_return", newMethodReturn) and
      sym("dbus_message_new_error", newError) and
      sym("dbus_message_new_signal", newSignal) and
      sym("dbus_message_unref", messageUnref) and
      sym("dbus_message_get_type", messageGetType) and
      sym("dbus_message_get_path", messageGetPath) and
      sym("dbus_message_get_interface", messageGetInterface) and
      sym("dbus_message_get_member", messageGetMember) and
      sym("dbus_message_is_signal", messageIsSignal) and
      sym("dbus_message_iter_init_append", iterInitAppend) and
      sym("dbus_message_iter_append_basic", iterAppendBasic) and
      sym("dbus_message_iter_append_fixed_array", iterAppendFixedArray) and
      sym("dbus_message_iter_open_container", iterOpenContainer) and
      sym("dbus_message_iter_close_container", iterCloseContainer) and
      sym("dbus_message_iter_init", iterInit) and
      sym("dbus_message_iter_recurse", iterRecurse) and
      sym("dbus_message_iter_get_arg_type", iterGetArgType) and
      sym("dbus_message_iter_get_basic", iterGetBasic) and
      sym("dbus_message_iter_next", iterNext)
    if not ok:
      unloadLib(lib)
      return false
    api.available = true
    true
  else:
    false

# ------------------------------------------------------------------ helpers

func argbFromRgba*(rgba: openArray[byte]): seq[byte] =
  ## Reorders R, G, B, A pixels into the A, R, G, B byte order of `IconPixmap`.
  result = newSeq[byte](rgba.len div 4 * 4)
  for i in countup(0, result.len - 1, 4):
    result[i] = rgba[i + 3]
    result[i + 1] = rgba[i]
    result[i + 2] = rgba[i + 1]
    result[i + 3] = rgba[i + 2]

proc sniPixmaps*(img: Image, maxDim = SniIconSize): seq[SniPixmap] =
  ## Converts an in-memory `Image` into an `IconPixmap` list, smoothly scaled
  ## down to at most `maxDim`. Does not mutate or free `img`; empty when nil.
  if img == nil or img.surface == nil or img.width <= 0 or img.height <= 0:
    return
  let scaled =
    try: scaledImage(img, maxDim)
    except ImageError: return
  let w = scaled.width
  let h = scaled.height
  if w <= 0 or h <= 0 or scaled.surface == nil:
    return
  var rgba = newSeq[byte](w * h * 4)
  let surf = scaled.surface
  let pixels = cast[ptr UncheckedArray[byte]](surf.pixels)
  for y in 0 ..< h:
    copyMem(addr rgba[y * w * 4], addr pixels[y * int(surf.pitch)], w * 4)
  @[SniPixmap(width: int32(w), height: int32(h), data: argbFromRgba(rgba))]

proc loadSniPixmaps*(path: string): seq[SniPixmap] =
  ## Loads an image file as the `IconPixmap` list, smoothly scaled down to at
  ## most `SniIconSize`; empty when it cannot be read.
  if path.len == 0:
    return
  let img =
    try: loadImageScaled(path, SniIconSize)
    except ImageError: return
  sniPixmaps(img, SniIconSize)

proc menuIconPng*(img: Image, maxDim = SniMenuIconSize): seq[byte] =
  ## Encodes an in-memory `Image` as PNG bytes (for `SniMenuItem.iconPng`),
  ## smoothly scaled down to at most `maxDim`. Does not mutate or free `img`;
  ## empty when nil or encoding fails.
  if img == nil or img.surface == nil or img.width <= 0 or img.height <= 0:
    return
  let scaled =
    try: scaledImage(img, maxDim)
    except ImageError: return
  if scaled.surface == nil:
    return
  let io = ioFromDynamicMem()
  if io == nil:
    return
  defer: discard closeIO(io)
  if not sdl3_image.savePNG_IO(scaled.surface, io, false):
    return
  let size = getIOSize(io)
  if size <= 0 or seekIO(io, 0, IOWhence.IO_SEEK_SET) != 0:
    return
  var data = newSeq[byte](int(size))
  if readIO(io, addr data[0], csize_t(data.len)) == csize_t(data.len):
    result = data

proc loadMenuIconPng*(path: string, maxDim = SniMenuIconSize): seq[byte] =
  ## Loads an image file, smoothly scaled down to at most `maxDim`, and returns
  ## it encoded as PNG (for `SniMenuItem.iconPng`); empty when that fails.
  if path.len == 0:
    return
  let img =
    try: loadImageScaled(path, maxDim)
    except ImageError: return
  menuIconPng(img, maxDim)

# ---------------------------------------------------------------- appending

proc addStr(it: var Iter, s: string, kind = TString) =
  # libdbus rejects invalid UTF-8, so replace such text instead of sending it.
  let safe = if validateUtf8(s) < 0: s else: "?"
  var cs = safe.cstring
  discard api.iterAppendBasic(addr it, kind, addr cs)

proc addI32(it: var Iter, v: int32) =
  var x = v
  discard api.iterAppendBasic(addr it, TInt32, addr x)

proc addU32(it: var Iter, v: uint32) =
  var x = v
  discard api.iterAppendBasic(addr it, TUint32, addr x)

proc addBool(it: var Iter, v: bool) =
  var x = DBusBool(ord(v))
  discard api.iterAppendBasic(addr it, TBool, addr x)

template container(it: var Iter, kind: cint, sig: cstring, sub, body: untyped) =
  ## Runs `body` against the open container `sub`; skipped (and the container
  ## left unclosed) when libdbus fails to open it, e.g. out of memory.
  block:
    var sub: Iter
    if api.iterOpenContainer(addr it, kind, sig, addr sub) != 0:
      body
      discard api.iterCloseContainer(addr it, addr sub)

template variant(it: var Iter, sig: cstring, sub, body: untyped) =
  container(it, TVariant, sig, sub): body

proc addBytes(it: var Iter, data: seq[byte]) =
  ## Appends an `ay` array.
  container(it, TArray, "y", bytes):
    if data.len > 0:
      var first = unsafeAddr data[0]
      discard api.iterAppendFixedArray(addr bytes, TByte, addr first,
                                       cint(data.len))

proc addPixmaps(it: var Iter, pixmaps: seq[SniPixmap]) =
  container(it, TArray, "(iiay)", arr):
    for p in pixmaps:
      container(arr, TStruct, nil, st):
        st.addI32(p.width)
        st.addI32(p.height)
        st.addBytes(p.data)

# --------------------------------------------------------------- properties

func propNames(iface: string): seq[string] =
  case iface
  of ItemIface:
    @["Category", "Id", "Title", "Status", "WindowId", "IconName", "IconPixmap",
      "OverlayIconName", "AttentionIconName", "ItemIsMenu", "Menu", "ToolTip"]
  of MenuIface: @["Version", "Status", "TextDirection"]
  else: @[]

proc addPropValue(it: var Iter, s: Sni, iface, name: string) =
  ## Appends the variant of a property listed by `propNames(iface)`.
  template str(value: string) =
    variant(it, "s", v): v.addStr(value)
  if iface == MenuIface:
    case name
    of "Version":
      variant(it, "u", v): v.addU32(3)
    of "Status": str("normal")
    else: str("ltr")
    return
  case name
  of "Category": str("ApplicationStatus")
  of "Id": str(s.fId)
  of "Title": str(s.fTitle)
  of "Status": str("Active")
  of "WindowId":
    variant(it, "u", v): v.addU32(0)
  of "IconName": str(if s.pixmaps.len > 0: "" else: FallbackIconName)
  of "IconPixmap":
    variant(it, "a(iiay)", v): v.addPixmaps(s.pixmaps)
  of "ItemIsMenu":
    variant(it, "b", v): v.addBool(false)
  of "Menu":
    variant(it, "o", v): v.addStr(MenuPath, TPath)
  of "ToolTip":
    variant(it, "(sa(iiay)ss)", v):
      container(v, TStruct, nil, st):
        st.addStr("")
        st.addPixmaps(@[])
        st.addStr(s.fTitle)
        st.addStr("")
  else: str("")

# --------------------------------------------------------------------- menu

func findItem(items: seq[SniMenuItem], id: int32,
              found: var SniMenuItem): bool =
  ## Depth-first search through the menu tree.
  for item in items:
    if item.id == id:
      found = item
      return true
    if findItem(item.children, id, found):
      return true
  false

func layoutDepth*(requested: int32): int32 =
  ## Normalises the `GetLayout` depth argument: any negative value means
  ## unlimited and becomes -1, so no later arithmetic can overflow.
  if requested < 0: -1'i32 else: requested

func hasItem(s: Sni, id: int32): bool =
  var item: SniMenuItem
  findItem(s.items, id, item)

func allIds(items: seq[SniMenuItem]): seq[int32] =
  for item in items:
    result.add item.id
    result.add allIds(item.children)

func menuPropNames(s: Sni, id: int32): seq[string] =
  if id == 0:
    return @["children-display"]
  var item: SniMenuItem
  if not findItem(s.items, id, item): return @[]
  if item.separator:
    return @["type", "visible"]
  result = @["label", "enabled", "visible", "type"]
  if item.checkbox:
    result.add ["toggle-type", "toggle-state"]
  if item.submenu or item.children.len > 0:
    result.add "children-display"
  if item.iconPng.len > 0:
    result.add "icon-data"

proc addMenuValue(it: var Iter, s: Sni, id: int32, name: string) =
  ## Appends the variant of a property listed by `menuPropNames(s, id)`.
  var item: SniMenuItem
  discard findItem(s.items, id, item)
  template str(value: string) =
    variant(it, "s", v): v.addStr(value)
  case name
  of "children-display": str("submenu")
  # A single underscore marks a mnemonic in dbusmenu labels.
  of "label":
    var label = ""
    for c in item.label:
      if c == '_': label.add "__"
      else: label.add c
    str(label)
  of "enabled":
    variant(it, "b", v): v.addBool(item.enabled)
  of "visible":
    variant(it, "b", v): v.addBool(true)
  of "type": str(if item.separator: "separator" else: "standard")
  of "icon-data":
    variant(it, "ay", v): v.addBytes(item.iconPng)
  of "toggle-type": str(if item.radio: "radio" else: "checkmark")
  of "toggle-state":
    variant(it, "i", v): v.addI32(int32(ord(item.checked)))
  else: str("")

proc addMenuProps(it: var Iter, s: Sni, id: int32, wanted: seq[string]) =
  container(it, TArray, "{sv}", dict):
    for name in s.menuPropNames(id):
      if wanted.len == 0 or name in wanted:
        container(dict, TDictEntry, nil, entry):
          entry.addStr(name)
          entry.addMenuValue(s, id, name)

proc addLayout(it: var Iter, s: Sni, id: int32, depth: int32,
               wanted: seq[string]) =
  ## Appends one `(ia{sv}av)` menu node. `depth` < 0 means unlimited.
  container(it, TStruct, nil, node):
    node.addI32(id)
    node.addMenuProps(s, id, wanted)
    container(node, TArray, "v", children):
      if depth != 0:
        # Unlimited (< 0) stays unlimited; only a positive depth counts down.
        let childDepth = if depth > 0: depth - 1 else: -1
        var item = SniMenuItem(children: (if id == 0: s.items else: @[]))
        if id != 0: discard findItem(s.items, id, item)
        for child in item.children:
          variant(children, "(ia{sv}av)", v):
            v.addLayout(s, child.id, childDepth, wanted)

# ------------------------------------------------------------------ reading

proc argType(it: var Iter): cint = api.iterGetArgType(addr it)
proc advance(it: var Iter) = discard api.iterNext(addr it)

proc readStr(it: var Iter): string =
  if it.argType == TString:
    var cs: cstring
    api.iterGetBasic(addr it, addr cs)
    if cs != nil: result = $cs
  it.advance()

proc readI32(it: var Iter): int32 =
  if it.argType == TInt32:
    api.iterGetBasic(addr it, addr result)
  it.advance()

proc readI32Array(it: var Iter, limit: int, tooMany: var bool): seq[int32] =
  ## Reads an `ai` argument, stopping (with `tooMany` set) after `limit`
  ## elements so a hostile array never grows `result` without bound.
  if it.argType == TArray:
    var sub: Iter
    api.iterRecurse(addr it, addr sub)
    while sub.argType == TInt32:
      if result.len >= limit:
        tooMany = true
        break
      result.add sub.readI32()
  it.advance()

proc readStrArray(it: var Iter, limit: int, tooMany: var bool): seq[string] =
  ## Like `readI32Array`, for `as`.
  if it.argType == TArray:
    var sub: Iter
    api.iterRecurse(addr it, addr sub)
    while sub.argType == TString:
      if result.len >= limit:
        tooMany = true
        break
      result.add sub.readStr()
  it.advance()

func groupIds*(items: seq[SniMenuItem], requested: seq[int32]): seq[int32] =
  ## The ids a `GetGroupProperties` request answers: each known id (0 is the
  ## root) once, in request order; the whole menu when nothing is requested.
  var seen: seq[int32]
  template take(id: int32) =
    if id notin seen:
      seen.add id
      result.add id
  if requested.len == 0:
    take(0'i32)
    for id in allIds(items): take(id)
  else:
    var item: SniMenuItem
    for id in requested:
      if id == 0 or findItem(items, id, item): take(id)

func groupReplyEstimate*(items: seq[SniMenuItem], ids: seq[int32]): int =
  ## Upper-bound estimate of the bytes `GetGroupProperties` would append for
  ## `ids` (labels can double through underscore escaping, icons are sent whole).
  var item: SniMenuItem
  for id in ids:
    result += 256
    if id != 0 and findItem(items, id, item):
      result += item.label.len * 2 + item.iconPng.len

# ------------------------------------------------------------ introspection

const
  IntrospectHeader = "<!DOCTYPE node PUBLIC " &
    "\"-//freedesktop//DTD D-BUS Object Introspection 1.0//EN\"\n" &
    "\"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd\">\n"
  CommonXml = """
<interface name="org.freedesktop.DBus.Introspectable">
 <method name="Introspect"><arg type="s" direction="out"/></method>
</interface>
<interface name="org.freedesktop.DBus.Properties">
 <method name="Get"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method>
 <method name="GetAll"><arg type="s" direction="in"/><arg type="a{sv}" direction="out"/></method>
</interface>
"""
  ItemXml = """
<interface name="org.kde.StatusNotifierItem">
 <property name="Category" type="s" access="read"/>
 <property name="Id" type="s" access="read"/>
 <property name="Title" type="s" access="read"/>
 <property name="Status" type="s" access="read"/>
 <property name="WindowId" type="u" access="read"/>
 <property name="IconName" type="s" access="read"/>
 <property name="IconPixmap" type="a(iiay)" access="read"/>
 <property name="OverlayIconName" type="s" access="read"/>
 <property name="AttentionIconName" type="s" access="read"/>
 <property name="ItemIsMenu" type="b" access="read"/>
 <property name="Menu" type="o" access="read"/>
 <property name="ToolTip" type="(sa(iiay)ss)" access="read"/>
 <method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
 <method name="SecondaryActivate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
 <method name="ContextMenu"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
 <method name="Scroll"><arg type="i" direction="in"/><arg type="s" direction="in"/></method>
 <signal name="NewTitle"/>
 <signal name="NewIcon"/>
 <signal name="NewToolTip"/>
</interface>
"""
  MenuXml = """
<interface name="com.canonical.dbusmenu">
 <property name="Version" type="u" access="read"/>
 <property name="Status" type="s" access="read"/>
 <property name="TextDirection" type="s" access="read"/>
 <method name="GetLayout"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="as" direction="in"/><arg type="u" direction="out"/><arg type="(ia{sv}av)" direction="out"/></method>
 <method name="GetGroupProperties"><arg type="ai" direction="in"/><arg type="as" direction="in"/><arg type="a(ia{sv})" direction="out"/></method>
 <method name="GetProperty"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method>
 <method name="Event"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/><arg type="u" direction="in"/></method>
 <method name="EventGroup"><arg type="a(isvu)" direction="in"/><arg type="ai" direction="out"/></method>
 <method name="AboutToShow"><arg type="i" direction="in"/><arg type="b" direction="out"/></method>
 <method name="AboutToShowGroup"><arg type="ai" direction="in"/><arg type="ai" direction="out"/><arg type="ai" direction="out"/></method>
 <signal name="LayoutUpdated"><arg type="u"/><arg type="i"/></signal>
</interface>
"""

func introspection(path: string): string =
  ## Introspection XML of an object (or a parent node of one), "" if unknown.
  let body =
    case path
    of "/": "<node name=\"StatusNotifierItem\"/>\n<node name=\"MenuBar\"/>\n"
    of ItemPath: CommonXml & ItemXml
    of MenuPath: CommonXml & MenuXml
    else: return ""
  IntrospectHeader & "<node>\n" & body & "</node>\n"

# ----------------------------------------------------------------- messages

proc sendAndUnref(s: Sni, msg: DBusMessage) =
  if msg == nil: return
  discard api.send(s.conn.p, msg, nil)
  api.messageUnref(msg)

template reply(s: Sni, call: DBusMessage, it, body: untyped) =
  block:
    let msg = api.newMethodReturn(call)
    if msg != nil:
      var it {.used.}: Iter
      api.iterInitAppend(msg, addr it)
      body
      s.sendAndUnref(msg)

proc replyEmpty(s: Sni, call: DBusMessage) =
  s.sendAndUnref(api.newMethodReturn(call))

proc replyError(s: Sni, call: DBusMessage, name, text: string) =
  s.sendAndUnref(api.newError(call, name.cstring, text.cstring))

proc emit(s: Sni, path, iface, name: string) =
  s.sendAndUnref(api.newSignal(path.cstring, iface.cstring, name.cstring))

proc registerCall(s: Sni): DBusMessage =
  result = api.newMethodCall(WatcherName, WatcherPath, WatcherName,
                             "RegisterStatusNotifierItem")
  if result != nil:
    var it: Iter
    api.iterInitAppend(result, addr it)
    it.addStr(s.fBusName)

type
  Pending = object
    ## Callbacks requested by one message, run after it has been answered.
    activate: bool
    clicks: seq[int32]

proc handleProperties(s: Sni, msg: DBusMessage, path, member: string,
                      args: var Iter) =
  let iface = if path == ItemPath: ItemIface else: MenuIface
  let asked = args.readStr()
  if asked.len > 0 and asked != iface:
    s.replyError(msg, ErrInvalidArgs, "no such interface")
    return
  case member
  of "Get":
    let name = args.readStr()
    if name in propNames(iface):
      s.reply(msg, it):
        it.addPropValue(s, iface, name)
    else:
      s.replyError(msg, ErrUnknownProperty, "no such property")
  of "GetAll":
    s.reply(msg, it):
      container(it, TArray, "{sv}", dict):
        for name in propNames(iface):
          container(dict, TDictEntry, nil, entry):
            entry.addStr(name)
            entry.addPropValue(s, iface, name)
  else:
    s.replyError(msg, ErrUnknownMethod, "properties are read-only")

proc handleItem(s: Sni, msg: DBusMessage, member: string, pending: var Pending) =
  case member
  of "Activate":
    pending.activate = true
    s.replyEmpty(msg)
  of "SecondaryActivate", "ContextMenu", "Scroll", "ProvideXdgActivationToken":
    s.replyEmpty(msg)
  else:
    s.replyError(msg, ErrUnknownMethod, "unknown method")

proc handleMenu(s: Sni, msg: DBusMessage, member: string, args: var Iter,
                pending: var Pending) =
  case member
  of "GetLayout":
    let parent = args.readI32()
    let depth = layoutDepth(args.readI32())
    var tooMany = false
    let wanted = args.readStrArray(MaxGroupWantedNames, tooMany)
    if tooMany:
      s.replyError(msg, ErrInvalidArgs, "too many property names")
      return
    if parent != 0 and not s.hasItem(parent):
      s.replyError(msg, ErrInvalidArgs, "no such menu item")
      return
    s.reply(msg, it):
      it.addU32(s.revision)
      it.addLayout(s, parent, depth, wanted)
  of "GetGroupProperties":
    var tooMany = false
    let requested = args.readI32Array(MaxGroupRequestIds, tooMany)
    let wanted = args.readStrArray(MaxGroupWantedNames, tooMany)
    if tooMany:
      s.replyError(msg, ErrInvalidArgs, "too many ids or property names")
      return
    let ids = groupIds(s.items, requested)
    if groupReplyEstimate(s.items, ids) > MaxGroupReplyBytes:
      s.replyError(msg, ErrInvalidArgs, "reply would be too large")
      return
    s.reply(msg, it):
      container(it, TArray, "(ia{sv})", arr):
        for id in ids:
          container(arr, TStruct, nil, st):
            st.addI32(id)
            st.addMenuProps(s, id, wanted)
  of "GetProperty":
    let id = args.readI32()
    let name = args.readStr()
    if name in s.menuPropNames(id):
      s.reply(msg, it):
        it.addMenuValue(s, id, name)
    else:
      s.replyError(msg, ErrUnknownProperty, "no such property")
  of "Event":
    let id = args.readI32()
    if args.readStr() == "clicked":
      pending.clicks.add id
    s.replyEmpty(msg)
  of "EventGroup":
    if args.argType == TArray:
      var events: Iter
      api.iterRecurse(addr args, addr events)
      while events.argType == TStruct:
        var ev: Iter
        api.iterRecurse(addr events, addr ev)
        let id = ev.readI32()
        if ev.readStr() == "clicked":
          pending.clicks.add id
        events.advance()
    s.reply(msg, it):
      container(it, TArray, "i", errors): discard
  of "AboutToShow":
    let id = args.readI32()
    var needsUpdate = false
    let cb = s.onAboutToShow
    if cb != nil:
      let revBefore = s.revision
      needsUpdate = cb(id) or s.revision != revBefore
      if s.conn.p == nil: return
    s.reply(msg, it):
      it.addBool(needsUpdate)
  of "AboutToShowGroup":
    var tooMany = false
    let requested = args.readI32Array(MaxGroupRequestIds, tooMany)
    if tooMany:
      s.replyError(msg, ErrInvalidArgs, "too many ids")
      return
    let ids = groupIds(s.items, requested)
    var updated: seq[int32]
    let cb = s.onAboutToShow
    if cb != nil:
      for id in ids:
        let revBefore = s.revision
        if cb(id) or s.revision != revBefore:
          updated.add id
        if s.conn.p == nil: return
    s.reply(msg, it):
      container(it, TArray, "i", updates):
        for id in updated: updates.addI32(id)
      container(it, TArray, "i", errors): discard
  else:
    s.replyError(msg, ErrUnknownMethod, "unknown method")

proc handleMessage(s: Sni, msg: DBusMessage, pending: var Pending) =
  if api.messageIsSignal(msg, "org.freedesktop.DBus", "NameOwnerChanged") != 0:
    # A restarted watcher (panel crash or restart) has forgotten us.
    var args: Iter
    if api.iterInit(msg, addr args) != 0 and args.readStr() == WatcherName:
      discard args.readStr()
      if args.readStr().len > 0:
        s.sendAndUnref(s.registerCall())
    return
  if api.messageGetType(msg) != MsgMethodCall:
    return
  let path = $api.messageGetPath(msg)
  let iface = $api.messageGetInterface(msg)     # "" when the caller omits it
  let member = $api.messageGetMember(msg)
  var args: Iter
  discard api.iterInit(msg, addr args)

  if iface == PeerIface and member == "Ping":
    s.replyEmpty(msg)
  elif member == "Introspect" and iface in [IntrospectIface, ""]:
    let xml = introspection(path)
    if xml.len > 0:
      s.reply(msg, it):
        it.addStr(xml)
    else:
      s.replyError(msg, ErrUnknownMethod, "no such object")
  elif path notin [ItemPath, MenuPath]:
    s.replyError(msg, ErrUnknownMethod, "no such object")
  elif iface == PropsIface:
    s.handleProperties(msg, path, member, args)
  elif path == ItemPath and iface in [ItemIface, ""]:
    s.handleItem(msg, member, pending)
  elif path == MenuPath and iface in [MenuIface, ""]:
    s.handleMenu(msg, member, args, pending)
  else:
    s.replyError(msg, ErrUnknownMethod, "unknown interface")

# --------------------------------------------------------------- public API

func busName*(s: Sni): string =
  ## The well-known bus name under which the item is registered.
  if s == nil: "" else: s.fBusName

func watcherTrackingActive*(s: Sni): bool =
  ## True when `s` is connected and subscribed to watcher restarts.
  s != nil and s.conn.p != nil and s.watcherTracked

proc close*(s: Sni) =
  ## Drops the connection, which removes the item from the tray. Idempotent.
  if s == nil or s.conn.p == nil: return
  s.watcherTracked = false
  api.flush(s.conn.p)
  api.connectionClose(s.conn.p)
  api.connectionUnref(s.conn.p)
  s.conn.p = nil

proc `=destroy`(x: SniConn) =
  ## Drops a connection the owner forgot to `close`.
  if x.p != nil:
    api.flush(x.p)
    api.connectionClose(x.p)
    api.connectionUnref(x.p)

proc `=copy`(a: var SniConn, b: SniConn) {.error.}

proc hostMissing(s: Sni): bool =
  ## True only when the watcher answers that no host displays tray items.
  let msg = api.newMethodCall(WatcherName, WatcherPath, PropsIface, "Get")
  if msg == nil: return false
  defer: api.messageUnref(msg)
  var it: Iter
  api.iterInitAppend(msg, addr it)
  it.addStr(WatcherName)
  it.addStr("IsStatusNotifierHostRegistered")
  var err: DBusError
  api.errorInit(addr err)
  let answer = api.sendWithReplyAndBlock(s.conn.p, msg, CallTimeoutMs, addr err)
  api.errorFree(addr err)
  if answer == nil: return false
  defer: api.messageUnref(answer)
  var args, value: Iter
  if api.iterInit(answer, addr args) == 0 or args.argType != TVariant:
    return false
  api.iterRecurse(addr args, addr value)
  if value.argType != TBool: return false
  var registered: DBusBool
  api.iterGetBasic(addr value, addr registered)
  registered == 0

proc addWatcherMatch(conn: DBusConnection): bool =
  when defined(nimvclDbusTest):
    if failWatcherMatch: return false
  var err: DBusError
  api.errorInit(addr err)
  api.busAddMatch(conn, WatcherMatch, addr err)
  result = api.errorIsSet(addr err) == 0
  api.errorFree(addr err)

proc connect(s: Sni): bool =
  var err: DBusError
  api.errorInit(addr err)
  defer: api.errorFree(addr err)
  s.conn.p = api.busGetPrivate(0.cint, addr err)      # DBUS_BUS_SESSION
  if s.conn.p == nil: return false
  api.setExitOnDisconnect(s.conn.p, 0)
  if s.hostMissing(): return false

  inc nextSeq
  s.fBusName = ItemIface & "-" & $getCurrentProcessId() & "-" & $nextSeq
  # 4 = DBUS_NAME_FLAG_DO_NOT_QUEUE, result 1 = primary owner.
  if api.busRequestName(s.conn.p, s.fBusName.cstring, 4, addr err) != 1:
    return false
  s.watcherTracked = addWatcherMatch(s.conn.p)

  let msg = s.registerCall()
  if msg == nil: return false
  defer: api.messageUnref(msg)
  let answer = api.sendWithReplyAndBlock(s.conn.p, msg, CallTimeoutMs, addr err)
  if answer == nil: return false
  api.messageUnref(answer)
  true

proc newSni*(id, title: string, pixmaps: seq[SniPixmap] = @[],
             items: seq[SniMenuItem] = @[]): Sni =
  ## Registers a tray item with the StatusNotifier watcher. Returns nil (never
  ## raises) when that is not possible. Call `poll` regularly afterwards.
  if not ensureLoaded():
    return nil
  let s = Sni(fId: id, fTitle: title, pixmaps: pixmaps, items: items,
              revision: 1)
  if not s.connect():
    s.close()
    return nil
  s

proc setTitle*(s: Sni, title: string) =
  ## Updates the title and tooltip.
  if s == nil or s.conn.p == nil or s.fTitle == title: return
  s.fTitle = title
  s.emit(ItemPath, ItemIface, "NewTitle")
  s.emit(ItemPath, ItemIface, "NewToolTip")
  api.flush(s.conn.p)

proc setPixmaps*(s: Sni, pixmaps: seq[SniPixmap]) =
  if s == nil or s.conn.p == nil or s.pixmaps == pixmaps: return
  s.pixmaps = pixmaps
  s.emit(ItemPath, ItemIface, "NewIcon")
  api.flush(s.conn.p)

proc emitLayoutUpdated(s: Sni, parent: int32) =
  let msg = api.newSignal(MenuPath, MenuIface, "LayoutUpdated")
  if msg != nil:
    var it: Iter
    api.iterInitAppend(msg, addr it)
    it.addU32(s.revision)
    it.addI32(parent)
    s.sendAndUnref(msg)

func changedSubmenus(previous, current: seq[SniMenuItem]): seq[int32] =
  ## Ids of items present in both trees whose children differ.
  for item in current:
    var old: SniMenuItem
    if findItem(previous, item.id, old):
      if old.children != item.children:
        result.add item.id
      result.add changedSubmenus(previous, item.children)

proc setItems*(s: Sni, items: seq[SniMenuItem]) =
  ## Replaces the menu; emits `LayoutUpdated` only when something changed, for
  ## the root and for each submenu whose children differ.
  if s == nil or s.conn.p == nil or s.items == items: return
  let changed = changedSubmenus(s.items, items)
  s.items = items
  inc s.revision
  s.emitLayoutUpdated(0)
  for id in changed:        # some hosts only reload the submenu that is named
    s.emitLayoutUpdated(id)
  api.flush(s.conn.p)

proc poll*(s: Sni) =
  ## Answers all pending requests without blocking and runs `onActivate` /
  ## `onMenuItemClick`. A callback may call `close`, or `poll` again (from a
  ## modal loop).
  if s == nil or s.conn.p == nil: return
  GC_ref(s)                     # a callback may drop the caller's last reference
  defer: GC_unref(s)            # (TrayIcon.hide), so keep `s` alive until we return
  discard api.readWrite(s.conn.p, 0)              # fill the queue once
  for _ in 1 .. MaxMessagesPerPoll:
    if s.conn.p == nil: return                    # a callback closed the item
    let msg = api.popMessage(s.conn.p)
    if msg == nil: break
    var pending: Pending
    try:
      s.handleMessage(msg, pending)
    finally:
      api.messageUnref(msg)
    if s.conn.p != nil:
      api.flush(s.conn.p)
    if pending.activate:
      let cb = s.onActivate
      if cb != nil: cb()
    for id in pending.clicks:
      if s.conn.p == nil: return                  # a callback closed the item
      let cb = s.onMenuItemClick
      if cb != nil: cb(id)
