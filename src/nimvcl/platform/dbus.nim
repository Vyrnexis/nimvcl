## `DbusNotifier`: desktop notifications (`org.freedesktop.Notifications`) on
## Linux.
##
## `libdbus-1` is loaded at run time (see `libdbus`), so there is no hard link
## dependency on D-Bus. When D-Bus is absent, on other platforms, and in a
## session without a bus, every operation does nothing, without raising.

import ../private/utf8
import ./[libdbus, notifybackend]
export NotifyAction, NotifyActionCallback, NotifyClosedCallback

const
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

proc `=destroy`(x: NotifConn) =
  var c = x.p
  closeBus(c)

proc `=copy`(a: var NotifConn, b: NotifConn) {.error.}

proc dbusAvailable*(): bool =
  ## Returns true when `libdbus-1` loads and a session bus connection can be
  ## opened.
  var conn = openSessionBus()
  result = conn != nil
  closeBus(conn)

proc subscribe(conn: DBusConnection, rule: string): bool =
  when defined(nimvclDbusTest):
    inc matchAttempts
    if failMatchRule == -1 or failMatchRule == matchAttempts:
      return false
  addMatch(conn, rule)

proc available*(n: DbusNotifier): bool =
  ## True when `n` is open and connected to the session bus.
  n != nil and not n.closed and n.conn.p != nil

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
  let conn = openSessionBus()
  if conn != nil:
    result.notifSubscribed = subscribe(conn, NotifMatchRule)
    # follow owner changes (a restarted daemon has a new unique name) before
    # the first lookup, so a change in between is not missed
    result.ownerTracked = subscribe(conn, OwnerMatchRule)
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
  if n == nil or n.closed or n.conn.p == nil:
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
  if n == nil or n.closed or n.conn.p == nil:
    return
  GC_ref(n)                     # a callback may close `n` and drop the caller's
  defer: GC_unref(n)            # last reference to it

  # 0: the bus is gone. What it sent before is still answered below.
  let lost = api.readWrite(n.conn.p, 0.cint) == 0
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
  if lost: closeBus(n.conn.p)            # `available` is false from now on

proc pollFd*(n: DbusNotifier): cint =
  ## The socket to wait on before the next `poll`; -1 when not connected.
  if n == nil or n.closed: -1.cint else: busFd(n.conn.p)

proc hasPending*(n: DbusNotifier): bool =
  ## Signals already read from the socket wait for `poll`.
  n != nil and not n.closed and busPending(n.conn.p)

proc close*(n: DbusNotifier) =
  ## Closes and cleans up the D-Bus connection. Idempotent.
  if n == nil:
    return
  n.closed = true
  closeBus(n.conn.p)
