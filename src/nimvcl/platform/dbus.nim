## Minimal Linux D-Bus session-bus binding and `org.freedesktop.Notifications`
## `DbusNotifier` backend.
##
## `libdbus-1` is loaded dynamically via `std/dynlib` (`libdbus-1.so.3` /
## `libdbus-1.so`) so there is no hard link dependency on D-Bus. When D-Bus is
## absent (or on non-Linux platforms, or headless sessions without a session
## bus), every operation degrades gracefully without raising or crashing.

import std/dynlib
import ../private/utf8

const
  DbusBusSession = 0.cint
  DbusTypeInt32 = ord('i').cint
  DbusTypeUint32 = ord('u').cint
  DbusTypeString = ord('s').cint
  DbusTypeArray = ord('a').cint

  NotifBusName = "org.freedesktop.Notifications"
  NotifObjectPath = "/org/freedesktop/Notifications"
  NotifInterface = "org.freedesktop.Notifications"
  NotifMatchRule = "type='signal',sender='org.freedesktop.Notifications'," &
    "path='/org/freedesktop/Notifications'," &
    "interface='org.freedesktop.Notifications'"
  BusName = "org.freedesktop.DBus"
  BusPath = "/org/freedesktop/DBus"
  OwnerMatchRule = "type='signal',sender='org.freedesktop.DBus'," &
    "path='/org/freedesktop/DBus',interface='org.freedesktop.DBus'," &
    "member='NameOwnerChanged',arg0='org.freedesktop.Notifications'"

type
  DBusBool = uint32
  DBusConnection = pointer
  DBusMessage = pointer

  DBusError {.bycopy.} = object
    name: cstring
    message: cstring
    flags: cuint
    padding1: pointer

  DBusMessageIter {.bycopy.} = object
    dummy1: pointer
    dummy2: pointer
    dummy3: uint32
    dummy4: cint
    dummy5: cint
    dummy6: cint
    dummy7: cint
    dummy8: cint
    dummy9: cint
    dummy10: cint
    dummy11: cint
    pad1: cint
    pad2: pointer
    pad3: pointer

  DBusApi = object
    loaded: bool
    available: bool
    lib: LibHandle
    errorInit: proc(err: ptr DBusError) {.cdecl, raises: [].}
    errorFree: proc(err: ptr DBusError) {.cdecl, raises: [].}
    errorIsSet: proc(err: ptr DBusError): DBusBool {.cdecl, raises: [].}
    busGetPrivate: proc(busType: cint, err: ptr DBusError): DBusConnection {.cdecl, raises: [].}
    busAddMatch: proc(conn: DBusConnection, rule: cstring, err: ptr DBusError) {.cdecl, raises: [].}
    setExitOnDisconnect: proc(conn: DBusConnection, exitOnDisconnect: DBusBool) {.cdecl, raises: [].}
    connectionClose: proc(conn: DBusConnection) {.cdecl, raises: [].}
    connectionUnref: proc(conn: DBusConnection) {.cdecl, raises: [].}
    readWrite: proc(conn: DBusConnection, timeoutMs: cint): DBusBool {.cdecl, raises: [].}
    popMessage: proc(conn: DBusConnection): DBusMessage {.cdecl, raises: [].}
    sendWithReplyAndBlock: proc(conn: DBusConnection, msg: DBusMessage,
                                timeoutMs: cint, err: ptr DBusError): DBusMessage {.cdecl, raises: [].}
    newMethodCall: proc(busName, path, iface, meth: cstring): DBusMessage {.cdecl, raises: [].}
    messageUnref: proc(msg: DBusMessage) {.cdecl, raises: [].}
    messageGetPath: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageGetSender: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageIsSignal: proc(msg: DBusMessage, iface, signalName: cstring): DBusBool {.cdecl, raises: [].}
    iterInitAppend: proc(msg: DBusMessage, iter: ptr DBusMessageIter) {.cdecl, raises: [].}
    iterAppendBasic: proc(iter: ptr DBusMessageIter, kind: cint, value: pointer): DBusBool {.cdecl, raises: [].}
    iterOpenContainer: proc(iter: ptr DBusMessageIter, kind: cint,
                            containedSig: cstring, sub: ptr DBusMessageIter): DBusBool {.cdecl, raises: [].}
    iterCloseContainer: proc(iter: ptr DBusMessageIter, sub: ptr DBusMessageIter): DBusBool {.cdecl, raises: [].}
    iterInit: proc(msg: DBusMessage, iter: ptr DBusMessageIter): DBusBool {.cdecl, raises: [].}
    iterGetArgType: proc(iter: ptr DBusMessageIter): cint {.cdecl, raises: [].}
    iterGetBasic: proc(iter: ptr DBusMessageIter, value: pointer) {.cdecl, raises: [].}
    iterNext: proc(iter: ptr DBusMessageIter): DBusBool {.cdecl, raises: [].}

  NotifyAction* = object
    id*: string
    label*: string

  NotifyActionCallback* = proc(notificationId: uint32, actionKey: string)
  NotifyClosedCallback* = proc(notificationId: uint32, reason: uint32)

  NotifConn = object
    ## Owns the libdbus connection. Its own `=destroy` runs when the
    ## `DbusNotifier` is collected: a custom destructor on `DbusNotifierObj`
    ## itself would skip the other (managed) fields.
    p: DBusConnection

  DbusNotifierObj = object
    appName*: string
    appIcon*: string
    onAction*: NotifyActionCallback
    onClosed*: NotifyClosedCallback
    conn: NotifConn
    owner: string          ## unique name owning org.freedesktop.Notifications ("" = unknown); resolved at connect and kept by NameOwnerChanged
    notifSubscribed: bool  ## the notification signal match rule succeeded
    ownerTracked: bool     ## the NameOwnerChanged subscription succeeded; without it `owner` could go stale, so no signal is trusted
    closed: bool

  DbusNotifier* = ref DbusNotifierObj

when defined(nimvclDbusTest):
  var
    failMatchRule*: int    ## 0 = none, 1 = 1st AddMatch, 2 = 2nd, -1 = all
    matchAttempts*: int

var api: DBusApi

proc loadSym[T](lib: LibHandle, name: string, target: var T): bool =
  let p = lib.symAddr(name)
  if p == nil:
    return false
  target = cast[T](p)
  true

proc ensureDbusLoaded(): bool =
  if api.loaded:
    return api.available
  api.loaded = true
  when defined(linux):
    var lib = loadLib("libdbus-1.so.3")
    if lib == nil:
      lib = loadLib("libdbus-1.so")
    if lib == nil:
      return false
    let ok =
      loadSym(lib, "dbus_error_init", api.errorInit) and
      loadSym(lib, "dbus_error_free", api.errorFree) and
      loadSym(lib, "dbus_error_is_set", api.errorIsSet) and
      loadSym(lib, "dbus_bus_get_private", api.busGetPrivate) and
      loadSym(lib, "dbus_bus_add_match", api.busAddMatch) and
      loadSym(lib, "dbus_connection_set_exit_on_disconnect", api.setExitOnDisconnect) and
      loadSym(lib, "dbus_connection_close", api.connectionClose) and
      loadSym(lib, "dbus_connection_unref", api.connectionUnref) and
      loadSym(lib, "dbus_connection_read_write", api.readWrite) and
      loadSym(lib, "dbus_connection_pop_message", api.popMessage) and
      loadSym(lib, "dbus_connection_send_with_reply_and_block", api.sendWithReplyAndBlock) and
      loadSym(lib, "dbus_message_new_method_call", api.newMethodCall) and
      loadSym(lib, "dbus_message_unref", api.messageUnref) and
      loadSym(lib, "dbus_message_get_path", api.messageGetPath) and
      loadSym(lib, "dbus_message_get_sender", api.messageGetSender) and
      loadSym(lib, "dbus_message_is_signal", api.messageIsSignal) and
      loadSym(lib, "dbus_message_iter_init_append", api.iterInitAppend) and
      loadSym(lib, "dbus_message_iter_append_basic", api.iterAppendBasic) and
      loadSym(lib, "dbus_message_iter_open_container", api.iterOpenContainer) and
      loadSym(lib, "dbus_message_iter_close_container", api.iterCloseContainer) and
      loadSym(lib, "dbus_message_iter_init", api.iterInit) and
      loadSym(lib, "dbus_message_iter_get_arg_type", api.iterGetArgType) and
      loadSym(lib, "dbus_message_iter_get_basic", api.iterGetBasic) and
      loadSym(lib, "dbus_message_iter_next", api.iterNext)
    if not ok:
      unloadLib(lib)
      return false
    api.lib = lib
    api.available = true
    true
  else:
    false

proc closeConn(conn: var DBusConnection) =
  if conn != nil and api.available:
    api.connectionClose(conn)
    api.connectionUnref(conn)
    conn = nil

proc openSessionConn(): DBusConnection =
  if not ensureDbusLoaded():
    return nil
  var err: DBusError
  api.errorInit(addr err)
  let conn = api.busGetPrivate(DbusBusSession, addr err)
  if api.errorIsSet(addr err) != 0 or conn == nil:
    api.errorFree(addr err)
    if conn != nil:
      api.connectionClose(conn)
      api.connectionUnref(conn)
    return nil
  api.errorFree(addr err)
  api.setExitOnDisconnect(conn, 0)
  conn

proc `=destroy`(x: NotifConn) =
  var c = x.p
  closeConn(c)

proc `=copy`(a: var NotifConn, b: NotifConn) {.error.}

proc dbusAvailable*(): bool =
  ## Returns true when `libdbus-1` loads and a session bus connection can be
  ## opened.
  var conn = openSessionConn()
  if conn == nil:
    return false
  closeConn(conn)
  true

proc addMatch(conn: DBusConnection, rule: cstring): bool =
  when defined(nimvclDbusTest):
    inc matchAttempts
    if failMatchRule == -1 or failMatchRule == matchAttempts:
      return false
  var err: DBusError
  api.errorInit(addr err)
  api.busAddMatch(conn, rule, addr err)
  result = api.errorIsSet(addr err) == 0
  api.errorFree(addr err)

proc available*(n: DbusNotifier): bool =
  ## True when `n` is open and connected to the session bus.
  n != nil and not n.closed and n.conn.p != nil and api.available

func notificationsSubscribed*(n: DbusNotifier): bool =
  ## True when the `org.freedesktop.Notifications` signal subscription succeeded.
  n != nil and n.notifSubscribed

func ownerTrackingActive*(n: DbusNotifier): bool =
  ## True when the `NameOwnerChanged` subscription succeeded.
  n != nil and n.ownerTracked

func callbacksActive*(n: DbusNotifier): bool =
  ## True when `n` is open and both D-Bus match subscriptions succeeded so
  ## `onAction` and `onClosed` can be delivered safely.
  n != nil and not n.closed and n.conn.p != nil and
    n.notifSubscribed and n.ownerTracked

proc resolveOwner(n: DbusNotifier): string

proc newDbusNotifier*(appName: string, appIcon = ""): DbusNotifier =
  ## Creates a desktop notifier connected to the D-Bus session bus (if
  ## available). Never raises when D-Bus is unavailable.
  ##
  ## Both the notification signal subscription and the `NameOwnerChanged`
  ## subscription are tracked independently. If either fails, `notify` still
  ## works in degraded mode, `callbacksActive` returns false, and `onAction` /
  ## `onClosed` are never called (fail closed).
  new result
  result.appName = appName
  result.appIcon = appIcon
  let conn = openSessionConn()
  if conn != nil:
    result.notifSubscribed = addMatch(conn, NotifMatchRule.cstring)
    # follow owner changes (a restarted daemon has a new unique name) before
    # the first lookup, so a change in between is not missed
    result.ownerTracked = addMatch(conn, OwnerMatchRule.cstring)
    result.conn.p = conn
    result.owner = result.resolveOwner()    # blocks here once, never inside `poll`

proc appendString(iter: ptr DBusMessageIter, s: string): bool =
  let safe = utf8Safe(s)
  var cs = safe.cstring
  api.iterAppendBasic(iter, DbusTypeString, addr cs) != 0

proc appendUint32(iter: ptr DBusMessageIter, v: uint32): bool =
  var val = v
  api.iterAppendBasic(iter, DbusTypeUint32, addr val) != 0

proc appendInt32(iter: ptr DBusMessageIter, v: int32): bool =
  var val = v
  api.iterAppendBasic(iter, DbusTypeInt32, addr val) != 0

proc notify*(n: DbusNotifier, summary, body: string,
             actions: openArray[NotifyAction] = @[],
             timeoutMs: int32 = -1, replacesId: uint32 = 0): uint32 =
  ## Calls `org.freedesktop.Notifications.Notify` on the session bus and
  ## returns the notification id, or `0` if D-Bus is unavailable or the call
  ## fails.
  if n == nil or n.closed or n.conn.p == nil or not api.available:
    return 0'u32

  let msg = api.newMethodCall(NotifBusName.cstring, NotifObjectPath.cstring,
                              NotifInterface.cstring, "Notify".cstring)
  if msg == nil:
    return 0'u32
  defer: api.messageUnref(msg)

  var iter: DBusMessageIter
  api.iterInitAppend(msg, addr iter)

  if not appendString(addr iter, n.appName): return 0'u32
  if not appendUint32(addr iter, replacesId): return 0'u32
  if not appendString(addr iter, n.appIcon): return 0'u32
  if not appendString(addr iter, summary): return 0'u32
  if not appendString(addr iter, body): return 0'u32

  var actionsIter: DBusMessageIter
  if api.iterOpenContainer(addr iter, DbusTypeArray, "s".cstring, addr actionsIter) == 0:
    return 0'u32
  for act in actions:
    if not appendString(addr actionsIter, act.id) or
       not appendString(addr actionsIter, act.label):
      discard api.iterCloseContainer(addr iter, addr actionsIter)
      return 0'u32
  if api.iterCloseContainer(addr iter, addr actionsIter) == 0:
    return 0'u32

  var hintsIter: DBusMessageIter
  if api.iterOpenContainer(addr iter, DbusTypeArray, "{sv}".cstring, addr hintsIter) == 0:
    return 0'u32
  if api.iterCloseContainer(addr iter, addr hintsIter) == 0:
    return 0'u32

  if not appendInt32(addr iter, timeoutMs): return 0'u32

  var err: DBusError
  api.errorInit(addr err)
  let reply = api.sendWithReplyAndBlock(n.conn.p, msg, 1000.cint, addr err)
  let failed = api.errorIsSet(addr err) != 0
  api.errorFree(addr err)
  if failed or reply == nil:
    if reply != nil:
      api.messageUnref(reply)
    return 0'u32
  defer: api.messageUnref(reply)

  var riter: DBusMessageIter
  if api.iterInit(reply, addr riter) == 0:
    return 0'u32
  if api.iterGetArgType(addr riter) != DbusTypeUint32:
    return 0'u32
  var notifId: uint32 = 0
  api.iterGetBasic(addr riter, addr notifId)
  notifId

func signalTrusted*(ownerTracked: bool, sender, owner: string): bool =
  ## Whether a notification signal may drive the callbacks: the owner must be
  ## tracked (the `NameOwnerChanged` subscription worked) and `sender` must be it.
  ownerTracked and sender.len > 0 and owner.len > 0 and sender == owner

func isFromOwner*(sender, owner: string): bool =
  ## True when a signal's `sender` (a unique name) is the verified `owner` of
  ## the notification service; an unknown owner or sender never matches.
  owner.len > 0 and sender == owner

proc resolveOwner(n: DbusNotifier): string =
  ## Asks the bus who currently owns `org.freedesktop.Notifications`; "" when
  ## nobody does or the call fails.
  let msg = api.newMethodCall(BusName.cstring, BusPath.cstring,
                              BusName.cstring, "GetNameOwner".cstring)
  if msg == nil: return ""
  defer: api.messageUnref(msg)
  var iter: DBusMessageIter
  api.iterInitAppend(msg, addr iter)
  if not appendString(addr iter, NotifBusName): return ""
  var err: DBusError
  api.errorInit(addr err)
  let reply = api.sendWithReplyAndBlock(n.conn.p, msg, 1000.cint, addr err)
  let failed = api.errorIsSet(addr err) != 0
  api.errorFree(addr err)
  if reply == nil: return ""
  defer: api.messageUnref(reply)
  if failed: return ""
  var riter: DBusMessageIter
  if api.iterInit(reply, addr riter) == 0 or
     api.iterGetArgType(addr riter) != DbusTypeString:
    return ""
  var cs: cstring
  api.iterGetBasic(addr riter, addr cs)
  if cs != nil: $cs else: ""

func ownerAfterChange*(current, sender, name, newOwner: string): string =
  ## The owner of the notification service after a `NameOwnerChanged(name, old,
  ## new)` signal from `sender`: only the bus itself may announce it, and only
  ## about `org.freedesktop.Notifications`; anything else leaves `current`.
  ## An empty `newOwner` (the service left the bus) leaves the owner unknown.
  if sender == BusName and name == NotifBusName: newOwner else: current

proc poll*(n: DbusNotifier) =
  ## Non-blocking dispatch of pending `ActionInvoked` and `NotificationClosed`
  ## signals. Safe to hook into `Application.onIdle` or a `Timer`.
  if n == nil or n.closed or n.conn.p == nil or not api.available:
    return
  GC_ref(n)                     # a callback may close `n` and drop the caller's
  defer: GC_unref(n)            # last reference to it

  discard api.readWrite(n.conn.p, 0.cint)
  while not n.closed and n.conn.p != nil:
    let msg = api.popMessage(n.conn.p)
    if msg == nil:
      break

    var isAction = false
    var isClosed = false
    var notifId: uint32 = 0
    var actionKey = ""
    var reason: uint32 = 0

    # Only the real notification service may drive callbacks: another client
    # on the bus could otherwise forge these signals.
    var trusted = false
    let path = api.messageGetPath(msg)
    let sender = api.messageGetSender(msg)
    if path != nil and sender != nil:
      if $path == NotifObjectPath:
        # an unknown owner (service not on the bus yet) trusts nobody: the
        # signal is dropped, and NameOwnerChanged sets the owner when it appears
        trusted = n.notifSubscribed and signalTrusted(n.ownerTracked, $sender, n.owner)
      elif $path == BusPath and $sender == BusName and
           api.messageIsSignal(msg, BusName.cstring, "NameOwnerChanged".cstring) != 0:
        var iter: DBusMessageIter
        var strs: array[3, string]
        var got = 0
        if api.iterInit(msg, addr iter) != 0:
          while got < 3 and api.iterGetArgType(addr iter) == DbusTypeString:
            var cs: cstring
            api.iterGetBasic(addr iter, addr cs)
            if cs != nil: strs[got] = $cs
            inc got
            if api.iterNext(addr iter) == 0: break
        if got == 3:
          n.owner = ownerAfterChange(n.owner, $sender, strs[0], strs[2])

    if not trusted:
      discard
    elif api.messageIsSignal(msg, NotifInterface.cstring, "ActionInvoked".cstring) != 0:
      var iter: DBusMessageIter
      if api.iterInit(msg, addr iter) != 0 and
         api.iterGetArgType(addr iter) == DbusTypeUint32:
        api.iterGetBasic(addr iter, addr notifId)
        if api.iterNext(addr iter) != 0 and
           api.iterGetArgType(addr iter) == DbusTypeString:
          var cs: cstring
          api.iterGetBasic(addr iter, addr cs)
          if cs != nil: actionKey = $cs
          isAction = true
    elif api.messageIsSignal(msg, NotifInterface.cstring, "NotificationClosed".cstring) != 0:
      var iter: DBusMessageIter
      if api.iterInit(msg, addr iter) != 0 and
         api.iterGetArgType(addr iter) == DbusTypeUint32:
        api.iterGetBasic(addr iter, addr notifId)
        if api.iterNext(addr iter) != 0 and
           api.iterGetArgType(addr iter) == DbusTypeUint32:
          api.iterGetBasic(addr iter, addr reason)
          isClosed = true

    api.messageUnref(msg)

    if isAction:
      let cb = n.onAction
      if cb != nil: cb(notifId, actionKey)
    elif isClosed:
      let cb = n.onClosed
      if cb != nil: cb(notifId, reason)

proc close*(n: DbusNotifier) =
  ## Closes and cleans up the D-Bus connection. Idempotent.
  if n == nil:
    return
  n.closed = true
  closeConn(n.conn.p)
