## The one binding to `libdbus-1` for the notifications (`dbus`), the tray icon
## (`sni`) and the accessibility bridge (`atspi`).
##
## The library is loaded at run time, so a program has no link dependency on
## D-Bus: `dbusLoaded` is false where it is missing, and nothing of `api` may be
## called then. UI thread only.
##
## Strings given to libdbus must be valid UTF-8 without NULs (`utf8Safe`): it ends
## the program otherwise.

import std/dynlib

const
  DbusTypeInvalid* = 0.cint
  DbusTypeByte* = ord('y').cint
  DbusTypeBoolean* = ord('b').cint
  DbusTypeInt16* = ord('n').cint
  DbusTypeInt32* = ord('i').cint
  DbusTypeUint32* = ord('u').cint
  DbusTypeDouble* = ord('d').cint
  DbusTypeString* = ord('s').cint
  DbusTypeObjectPath* = ord('o').cint
  DbusTypeArray* = ord('a').cint
  DbusTypeVariant* = ord('v').cint
  DbusTypeStruct* = ord('r').cint
  DbusTypeDictEntry* = ord('e').cint
  DbusMessageTypeMethodCall* = 1.cint
  DbusHandlerHandled* = 0.cint
  DbusHandlerNotYetHandled* = 1.cint
  DbusDispatchDataRemains* = 0.cint
  DbusBusSession = 0.cint

type
  DBusBool* = uint32
  DBusConnection* = pointer
  DBusMessage* = pointer

  DBusError* {.bycopy.} = object
    name, message: cstring
    flags: cuint                      # five one-bit fields
    padding1: pointer

  DBusMessageIter* {.bycopy.} = object
    ## 72 bytes on 64-bit systems. Lives on the caller's stack.
    dummy1, dummy2: pointer
    dummy3: uint32
    dummy4, dummy5, dummy6, dummy7, dummy8, dummy9, dummy10, dummy11: cint
    pad1: cint
    pad2, pad3: pointer

  MessageFn* = proc(conn: DBusConnection, msg: DBusMessage,
                    user: pointer): cint {.cdecl, raises: [].}
  UnregisterFn* = proc(conn: DBusConnection, user: pointer) {.cdecl, raises: [].}

  DBusObjectPathVTable* {.bycopy.} = object
    unregister*: UnregisterFn
    message*: MessageFn
    pad1, pad2, pad3, pad4: pointer

  Err = ptr DBusError
  It = ptr DBusMessageIter

  DBusApi* = object
    errorInit*: proc(err: Err) {.cdecl, raises: [].}
    errorFree*: proc(err: Err) {.cdecl, raises: [].}
    errorIsSet*: proc(err: Err): DBusBool {.cdecl, raises: [].}
    busGetPrivate: proc(busType: cint, err: Err): DBusConnection {.cdecl, raises: [].}
    busAddMatch: proc(conn: DBusConnection, rule: cstring, err: Err) {.cdecl, raises: [].}
    busRequestName*: proc(conn: DBusConnection, name: cstring, flags: cuint,
                          err: Err): cint {.cdecl, raises: [].}
    busRegister*: proc(conn: DBusConnection, err: Err): DBusBool {.cdecl, raises: [].}
    uniqueName*: proc(conn: DBusConnection): cstring {.cdecl, raises: [].}
    openPrivate*: proc(address: cstring, err: Err): DBusConnection {.cdecl, raises: [].}
    setExitOnDisconnect*: proc(conn: DBusConnection, v: DBusBool) {.cdecl, raises: [].}
    connectionClose: proc(conn: DBusConnection) {.cdecl, raises: [].}
    connectionUnref: proc(conn: DBusConnection) {.cdecl, raises: [].}
    readWrite*: proc(conn: DBusConnection, timeoutMs: cint): DBusBool {.cdecl, raises: [].}
    dispatch*: proc(conn: DBusConnection): cint {.cdecl, raises: [].}
    popMessage*: proc(conn: DBusConnection): DBusMessage {.cdecl, raises: [].}
    send*: proc(conn: DBusConnection, msg: DBusMessage, serial: ptr uint32): DBusBool {.cdecl, raises: [].}
    flush*: proc(conn: DBusConnection) {.cdecl, raises: [].}
    getUnixFd: proc(conn: DBusConnection, fd: ptr cint): DBusBool {.cdecl, raises: [].}
    dispatchStatus: proc(conn: DBusConnection): cint {.cdecl, raises: [].}
    sendWithReplyAndBlock*: proc(conn: DBusConnection, msg: DBusMessage,
                                 timeoutMs: cint, err: Err): DBusMessage {.cdecl, raises: [].}
    registerFallback*: proc(conn: DBusConnection, path: cstring,
                            vtable: ptr DBusObjectPathVTable,
                            user: pointer): DBusBool {.cdecl, raises: [].}
    unregisterPath*: proc(conn: DBusConnection, path: cstring): DBusBool {.cdecl, raises: [].}
    newMethodCall*: proc(busName, path, iface, meth: cstring): DBusMessage {.cdecl, raises: [].}
    newMethodReturn*: proc(call: DBusMessage): DBusMessage {.cdecl, raises: [].}
    newError*: proc(call: DBusMessage, name, text: cstring): DBusMessage {.cdecl, raises: [].}
    newSignal*: proc(path, iface, name: cstring): DBusMessage {.cdecl, raises: [].}
    messageUnref*: proc(msg: DBusMessage) {.cdecl, raises: [].}
    messageGetType*: proc(msg: DBusMessage): cint {.cdecl, raises: [].}
    messageGetPath*: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageGetInterface*: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageGetMember*: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageGetSender*: proc(msg: DBusMessage): cstring {.cdecl, raises: [].}
    messageGetNoReply*: proc(msg: DBusMessage): DBusBool {.cdecl, raises: [].}
    messageHasSignature*: proc(msg: DBusMessage, sig: cstring): DBusBool {.cdecl, raises: [].}
    messageIsSignal*: proc(msg: DBusMessage, iface, name: cstring): DBusBool {.cdecl, raises: [].}
    iterInitAppend*: proc(msg: DBusMessage, iter: It) {.cdecl, raises: [].}
    iterAppendBasic*: proc(iter: It, kind: cint, value: pointer): DBusBool {.cdecl, raises: [].}
    iterAppendFixedArray*: proc(iter: It, kind: cint, value: pointer, n: cint): DBusBool {.cdecl, raises: [].}
      ## `value` is the address of a pointer to the first element.
    iterOpenContainer*: proc(iter: It, kind: cint, sig: cstring, sub: It): DBusBool {.cdecl, raises: [].}
    iterCloseContainer*: proc(iter, sub: It): DBusBool {.cdecl, raises: [].}
    iterInit*: proc(msg: DBusMessage, iter: It): DBusBool {.cdecl, raises: [].}
    iterRecurse*: proc(iter, sub: It) {.cdecl, raises: [].}
    iterGetArgType*: proc(iter: It): cint {.cdecl, raises: [].}
    iterGetBasic*: proc(iter: It, value: pointer) {.cdecl, raises: [].}
    iterNext*: proc(iter: It): DBusBool {.cdecl, raises: [].}

var
  api*: DBusApi               ## valid once `dbusLoaded()` was true
  tried, loaded: bool

proc loadSym[T](lib: LibHandle, name: string, target: var T): bool =
  let p = lib.symAddr(name)
  if p != nil: target = cast[T](p)
  p != nil

proc loadApi(lib: LibHandle): bool =
  template sym(name: string, field: untyped): bool = loadSym(lib, name, api.field)
  sym("dbus_error_init", errorInit) and
    sym("dbus_error_free", errorFree) and
    sym("dbus_error_is_set", errorIsSet) and
    sym("dbus_bus_get_private", busGetPrivate) and
    sym("dbus_bus_add_match", busAddMatch) and
    sym("dbus_bus_request_name", busRequestName) and
    sym("dbus_bus_register", busRegister) and
    sym("dbus_bus_get_unique_name", uniqueName) and
    sym("dbus_connection_open_private", openPrivate) and
    sym("dbus_connection_set_exit_on_disconnect", setExitOnDisconnect) and
    sym("dbus_connection_close", connectionClose) and
    sym("dbus_connection_unref", connectionUnref) and
    sym("dbus_connection_read_write", readWrite) and
    sym("dbus_connection_dispatch", dispatch) and
    sym("dbus_connection_pop_message", popMessage) and
    sym("dbus_connection_send", send) and
    sym("dbus_connection_flush", flush) and
    sym("dbus_connection_get_unix_fd", getUnixFd) and
    sym("dbus_connection_get_dispatch_status", dispatchStatus) and
    sym("dbus_connection_send_with_reply_and_block", sendWithReplyAndBlock) and
    sym("dbus_connection_register_fallback", registerFallback) and
    sym("dbus_connection_unregister_object_path", unregisterPath) and
    sym("dbus_message_new_method_call", newMethodCall) and
    sym("dbus_message_new_method_return", newMethodReturn) and
    sym("dbus_message_new_error", newError) and
    sym("dbus_message_new_signal", newSignal) and
    sym("dbus_message_unref", messageUnref) and
    sym("dbus_message_get_type", messageGetType) and
    sym("dbus_message_get_path", messageGetPath) and
    sym("dbus_message_get_interface", messageGetInterface) and
    sym("dbus_message_get_member", messageGetMember) and
    sym("dbus_message_get_sender", messageGetSender) and
    sym("dbus_message_get_no_reply", messageGetNoReply) and
    sym("dbus_message_has_signature", messageHasSignature) and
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

proc dbusLoaded*(): bool =
  ## Loads libdbus the first time; false when there is none, and on other systems
  ## than Linux. It is never unloaded.
  when defined(linux):
    if not tried:
      tried = true
      var lib = loadLib("libdbus-1.so.3")
      if lib == nil: lib = loadLib("libdbus-1.so")
      if lib != nil:
        loaded = loadApi(lib)
        if not loaded: unloadLib(lib)
  loaded

proc closeBus*(conn: var DBusConnection) =
  ## Closes a private connection and sets it to nil; nil is fine.
  if conn != nil:
    api.connectionClose(conn)
    api.connectionUnref(conn)
    conn = nil

proc busFd*(conn: DBusConnection): cint =
  ## The connection's socket, to wait on only (`core/fdwatch`); -1 without one.
  result = -1
  if conn != nil and api.getUnixFd(conn, addr result) == 0: result = -1

proc busPending*(conn: DBusConnection): bool =
  ## Messages already read from the socket wait to be handled. Even sending can
  ## read some, so waiting on `busFd` alone could leave them there for ever.
  conn != nil and api.dispatchStatus(conn) == DbusDispatchDataRemains

proc openSessionBus*(): DBusConnection =
  ## A connection of its own to the session bus, for `closeBus`; nil without
  ## libdbus or a bus. Losing the bus does not end the program.
  if not dbusLoaded(): return nil
  var err: DBusError
  api.errorInit(addr err)
  result = api.busGetPrivate(DbusBusSession, addr err)
  if api.errorIsSet(addr err) != 0: closeBus(result)
  api.errorFree(addr err)
  if result != nil: api.setExitOnDisconnect(result, 0)

proc addMatch*(conn: DBusConnection, rule: string): bool =
  ## Asks the bus for the signals of a match rule; waits for its answer.
  var err: DBusError
  api.errorInit(addr err)
  api.busAddMatch(conn, rule.cstring, addr err)
  result = api.errorIsSet(addr err) == 0
  api.errorFree(addr err)
