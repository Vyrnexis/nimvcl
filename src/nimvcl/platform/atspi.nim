## Opt-in Linux AT-SPI bridge: publishes an `A11ySnapshot`
## (core/accessibility.nim) on the accessibility bus so screen readers (Orca)
## and other assistive technologies can read and operate a nimvcl UI.
##
## `libdbus-1` is loaded dynamically (as in platform/dbus.nim): there is no
## link dependency on D-Bus, GLib or at-spi2. The bridge does nothing (and
## `isAvailable` is false) when the library is missing, when no accessibility
## bus can be found (`AT_SPI_BUS_ADDRESS`, or `org.a11y.Bus.GetAddress` on the
## session bus), when `NO_AT_BRIDGE=1` is set (the GTK/Qt convention), and on
## other platforms.
##
## Usage::
##
##   let bridge = newAtspiBridge("MyApp")
##   bridge.update(buildA11ySnapshot(mainForm, "MyApp"))
##   # in Application.onIdle or a Timer:
##   bridge.update(buildA11ySnapshot(mainForm, "MyApp"))   # when the UI changed
##   bridge.pump()
##   ...
##   bridge.close()
##
## Every node is served below one object-path fallback
## (`/org/a11y/atspi/accessible`); paths are built from node ids only
## (`atspiObjectPath`). Implemented: `org.a11y.atspi.Accessible`, `Application`,
## `Component`, `Action` (`DoAction(0)` runs `onActivate`, by default
## `activateNode`), plus `org.freedesktop.DBus.Introspectable` / `Properties`.
## Each node advertises only the interfaces it answers (`advertisedInterfaces`).
##
## `DoAction` and `GrabFocus` answer whether the request was accepted; `pump`
## then runs it once the answer is sent. A handler may thus open a modal form:
## the caller does not wait for it, and a `pump` from the modal loop goes on
## answering.

import std/[os, tables]
import ../core/[accessibility, control, input]
import ../private/utf8

export accessibility, utf8.utf8Safe

type
  AtspiActivateCallback* = proc(snap: A11ySnapshot, id: uint64): bool
    ## Runs a node's default action; returns whether it ran (the caller on the
    ## bus has its answer by then).

const
  AtspiToolkitName* = "nimvcl"
  AtspiVersion* = "2.1"
  AtspiActionName = "click"

# ------------------------------------------------------- AT-SPI value mapping
# (pure; available on every platform)

func atspiRole*(r: A11yRole): uint32 =
  ## `AtspiRole` number (atspi-constants.h).
  case r
  of arUnknown: 67
  of arApplication: 75
  of arWindow: 23           # FRAME
  of arPanel: 39
  of arButton: 43           # PUSH_BUTTON
  of arCheckBox: 7
  of arRadioButton: 44
  of arToggleSwitch: 62     # TOGGLE_BUTTON (SWITCH=130 is too new for older ATs)
  of arLabel: 29
  of arTextField: 79        # ENTRY (PASSWORD_TEXT for masked ones, see atspiRoleOf)
  of arTextArea: 61         # TEXT
  of arList: 31
  of arListItem: 32
  of arTree: 65
  of arTreeItem: 91
  of arTable: 55
  of arTabList: 38
  of arTab: 37
  of arComboBox: 11
  of arSlider: 51
  of arProgressBar: 42
  of arMenuBar: 34
  of arMenu: 33
  of arMenuItem: 35
  of arToolBar: 63
  of arStatusBar: 54
  of arScrollBar: 48
  of arGroup: 99            # GROUPING
  of arImage: 27
  of arCalendar: 5
  of arChart: 80
  of arNotification: 101

func atspiRoleOf*(n: A11yNode): uint32 =
  if n.role == arTextField and asPassword in n.states: 40'u32   # PASSWORD_TEXT
  else: atspiRole(n.role)

func atspiRoleName*(n: A11yNode): string =
  case atspiRoleOf(n)
  of 67: "unknown"
  of 75: "application"
  of 23: "frame"
  of 39: "panel"
  of 43: "push button"
  of 7: "check box"
  of 44: "radio button"
  of 62: "toggle button"
  of 29: "label"
  of 79: "entry"
  of 40: "password text"
  of 61: "text"
  of 31: "list"
  of 32: "list item"
  of 65: "tree"
  of 91: "tree item"
  of 55: "table"
  of 38: "page tab list"
  of 37: "page tab"
  of 11: "combo box"
  of 51: "slider"
  of 42: "progress bar"
  of 34: "menu bar"
  of 33: "menu"
  of 35: "menu item"
  of 63: "tool bar"
  of 54: "status bar"
  of 48: "scroll bar"
  of 99: "grouping"
  of 27: "image"
  of 5: "calendar"
  of 80: "chart"
  of 101: "notification"
  else: "unknown"

func atspiStates*(n: A11yNode): array[2, uint32] =
  ## The `GetState` bit set (two 32-bit words of `AtspiStateType` bits).
  var bits: set[0..63]
  for s in n.states:
    case s
    of asVisible: bits.incl 30
    of asShowing: bits.incl 25
    of asEnabled: bits.incl 8
    of asSensitive: bits.incl 24
    of asFocusable: bits.incl 11
    of asFocused: bits.incl 12
    of asChecked: bits.incl 4
    of asPressed: bits.incl 20
    of asSelected: bits.incl 23
    of asExpanded: bits.incl 10
    of asExpandable: bits.incl 9
    of asReadOnly: bits.incl 43
    of asModal: bits.incl 16
    of asIndeterminate: bits.incl 32
    of asPassword: discard          # a role (PASSWORD_TEXT), not a state
    of asInvalid: bits.incl 36      # INVALID_ENTRY
  case n.role
  of arCheckBox, arRadioButton, arToggleSwitch: bits.incl 41      # CHECKABLE
  of arTextField:
    bits.incl 26                                                  # SINGLE_LINE
    if asReadOnly notin n.states: bits.incl 7                     # EDITABLE
  of arTextArea:
    bits.incl 17                                                  # MULTI_LINE
    if asReadOnly notin n.states: bits.incl 7
  of arListItem, arTreeItem, arTab: bits.incl 22                  # SELECTABLE
  of arWindow:
    if asFocused in n.states or asShowing in n.states: bits.incl 1  # ACTIVE
  else: discard
  for b in bits:
    if b < 32: result[0] = result[0] or (1'u32 shl b)
    else: result[1] = result[1] or (1'u32 shl (b - 32))

func atspiAttributes*(n: A11yNode): seq[(string, string)] =
  ## `GetAttributes` pairs: toolkit, and the set position of list/menu items
  ## (`posinset` / `setsize`, the ARIA names Orca reads).
  result.add ("toolkit", AtspiToolkitName)
  if n.positionInSet > 0: result.add ("posinset", $n.positionInSet)
  if n.setSize > 0: result.add ("setsize", $n.setSize)

# ------------------------------------------------------- introspection XML

const
  IntrospectHeader = """<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
"""
  XmlIntrospectable = """  <interface name="org.freedesktop.DBus.Introspectable">
    <method name="Introspect"><arg name="xml_data" type="s" direction="out"/></method>
  </interface>
"""
  XmlProperties = """  <interface name="org.freedesktop.DBus.Properties">
    <method name="Get"><arg name="interface_name" type="s" direction="in"/><arg name="property_name" type="s" direction="in"/><arg name="value" type="v" direction="out"/></method>
    <method name="Set"><arg name="interface_name" type="s" direction="in"/><arg name="property_name" type="s" direction="in"/><arg name="value" type="v" direction="in"/></method>
    <method name="GetAll"><arg name="interface_name" type="s" direction="in"/><arg name="props" type="a{sv}" direction="out"/></method>
  </interface>
"""
  XmlAccessible = """  <interface name="org.a11y.atspi.Accessible">
    <property name="Name" type="s" access="read"/>
    <property name="Description" type="s" access="read"/>
    <property name="Parent" type="(so)" access="read"/>
    <property name="ChildCount" type="i" access="read"/>
    <property name="Locale" type="s" access="read"/>
    <property name="AccessibleId" type="s" access="read"/>
    <property name="HelpText" type="s" access="read"/>
    <method name="GetChildAtIndex"><arg name="index" type="i" direction="in"/><arg type="(so)" direction="out"/></method>
    <method name="GetChildren"><arg type="a(so)" direction="out"/></method>
    <method name="GetIndexInParent"><arg type="i" direction="out"/></method>
    <method name="GetRelationSet"><arg type="a(ua(so))" direction="out"/></method>
    <method name="GetRole"><arg type="u" direction="out"/></method>
    <method name="GetRoleName"><arg type="s" direction="out"/></method>
    <method name="GetLocalizedRoleName"><arg type="s" direction="out"/></method>
    <method name="GetState"><arg type="au" direction="out"/></method>
    <method name="GetAttributes"><arg type="a{ss}" direction="out"/></method>
    <method name="GetApplication"><arg type="(so)" direction="out"/></method>
    <method name="GetInterfaces"><arg type="as" direction="out"/></method>
  </interface>
"""
  XmlApplication = """  <interface name="org.a11y.atspi.Application">
    <property name="ToolkitName" type="s" access="read"/>
    <property name="Version" type="s" access="read"/>
    <property name="AtspiVersion" type="s" access="read"/>
    <property name="Id" type="i" access="readwrite"/>
    <method name="GetLocale"><arg name="lctype" type="u" direction="in"/><arg type="s" direction="out"/></method>
  </interface>
"""
  XmlComponent = """  <interface name="org.a11y.atspi.Component">
    <method name="Contains"><arg name="x" type="i" direction="in"/><arg name="y" type="i" direction="in"/><arg name="coord_type" type="u" direction="in"/><arg type="b" direction="out"/></method>
    <method name="GetAccessibleAtPoint"><arg name="x" type="i" direction="in"/><arg name="y" type="i" direction="in"/><arg name="coord_type" type="u" direction="in"/><arg type="(so)" direction="out"/></method>
    <method name="GetExtents"><arg name="coord_type" type="u" direction="in"/><arg type="(iiii)" direction="out"/></method>
    <method name="GetPosition"><arg name="coord_type" type="u" direction="in"/><arg name="x" type="i" direction="out"/><arg name="y" type="i" direction="out"/></method>
    <method name="GetSize"><arg name="width" type="i" direction="out"/><arg name="height" type="i" direction="out"/></method>
    <method name="GetLayer"><arg type="u" direction="out"/></method>
    <method name="GetMDIZOrder"><arg type="n" direction="out"/></method>
    <method name="GrabFocus"><arg type="b" direction="out"/></method>
    <method name="GetAlpha"><arg type="d" direction="out"/></method>
  </interface>
"""
  XmlAction = """  <interface name="org.a11y.atspi.Action">
    <property name="NActions" type="i" access="read"/>
    <method name="GetDescription"><arg name="index" type="i" direction="in"/><arg type="s" direction="out"/></method>
    <method name="GetName"><arg name="index" type="i" direction="in"/><arg type="s" direction="out"/></method>
    <method name="GetLocalizedName"><arg name="index" type="i" direction="in"/><arg type="s" direction="out"/></method>
    <method name="GetKeyBinding"><arg name="index" type="i" direction="in"/><arg type="s" direction="out"/></method>
    <method name="GetActions"><arg type="a(sss)" direction="out"/></method>
    <method name="DoAction"><arg name="index" type="i" direction="in"/><arg type="b" direction="out"/></method>
  </interface>
"""

func introspectXml*(node: A11yNode): string =
  ## Introspection data of one node: the standard D-Bus interfaces plus exactly
  ## its `advertisedInterfaces`.
  result = IntrospectHeader & "<node>\n" & XmlIntrospectable & XmlProperties
  for iface in advertisedInterfaces(node):
    case iface
    of "org.a11y.atspi.Accessible": result.add XmlAccessible
    of "org.a11y.atspi.Application": result.add XmlApplication
    of "org.a11y.atspi.Component": result.add XmlComponent
    of "org.a11y.atspi.Action": result.add XmlAction
    else: discard
  result.add "</node>\n"

func introspectTreeXml*(snap: A11ySnapshot): string =
  ## Introspection data of the `/org/a11y/atspi/accessible` prefix itself: the
  ## node paths below it (child names are numeric ids or `root`).
  result = IntrospectHeader & "<node>\n" & XmlIntrospectable
  for n in snap.nodes:
    let p = atspiObjectPath(n.id)
    result.add "  <node name=\"" & p[AtspiPathPrefix.len + 1 .. ^1] & "\"/>\n"
  result.add "</node>\n"

proc noAtBridge(): bool =
  let v = getEnv("NO_AT_BRIDGE")
  v.len > 0 and v != "0"

# ================================================================== bridge

when defined(linux):
  import ../graphics/geometry
  import ./libdbus

  const
    IfaceIntrospectable = "org.freedesktop.DBus.Introspectable"
    IfaceProperties = "org.freedesktop.DBus.Properties"
    IfaceAccessible = "org.a11y.atspi.Accessible"
    IfaceApplication = "org.a11y.atspi.Application"
    IfaceComponent = "org.a11y.atspi.Component"
    IfaceAction = "org.a11y.atspi.Action"
    ErrUnknownObject = "org.freedesktop.DBus.Error.UnknownObject"
    ErrUnknownMethod = "org.freedesktop.DBus.Error.UnknownMethod"
    ErrUnknownProperty = "org.freedesktop.DBus.Error.UnknownProperty"
    ErrInvalidArgs = "org.freedesktop.DBus.Error.InvalidArgs"

  type
    It = ptr DBusMessageIter

    AtspiLink = object
      ## Owns the private bus connection; closing it unregisters the handler.
      conn: DBusConnection

  proc closeConn(conn: var DBusConnection) =
    if conn != nil: discard api.unregisterPath(conn, AtspiPathPrefix.cstring)
    closeBus(conn)

  proc `=destroy`(x: AtspiLink) =
    var c = x.conn
    closeConn(c)
  proc `=copy`(a: var AtspiLink, b: AtspiLink) {.error.}
  proc `=dup`(b: AtspiLink): AtspiLink {.error.}

type
  RequestKind = enum rkNone, rkActivate, rkFocus

  Request = object
    ## An accepted call that runs application code. It owns the snapshot the
    ## caller saw: the handler may publish another one or close the bridge.
    kind: RequestKind
    id: uint64
    snap: A11ySnapshot

  AtspiBridgeObj = object
    appName*: string
    onActivate*: AtspiActivateCallback
      ## Runs `Action.DoAction`; nil = `activateNode`.
    snapshot: A11ySnapshot
    appId: int32
    busName: string               ## our unique name on the accessibility bus
    parentBus, parentPath: string ## the registry's root (from `Socket.Embed`)
    closed, connected: bool
    request: Request
      ## Left by the message handler for `pump`, which takes it right after that
      ## one dispatch: there is never more than one.
    when defined(linux):
      link: AtspiLink
        ## Its `=destroy` closes the connection when the bridge is collected
        ## without `close` (the other fields are destroyed as usual).

  AtspiBridge* = ref AtspiBridgeObj

func isAvailable*(b: AtspiBridge): bool =
  ## True while the bridge is connected to an accessibility bus.
  when defined(linux):
    b != nil and b.connected and not b.closed and b.link.conn != nil
  else:
    false

func snapshot*(b: AtspiBridge): lent A11ySnapshot = b.snapshot
func busName*(b: AtspiBridge): string = b.busName

proc update*(b: AtspiBridge, snap: sink A11ySnapshot) =
  ## Publishes a new snapshot; queries are answered from it from now on.
  if b == nil or b.closed: return
  b.snapshot = snap

when defined(linux):
  proc canActivate(b: AtspiBridge, n: A11yNode): bool =
    ## Whether `DoAction` is accepted. A custom `onActivate` must not reach
    ## around a modal gate either; the rest is what `activateNode` refuses.
    if not b.snapshot.acceptsInput(n.id): return false
    if b.onActivate != nil: return true
    n.isActionable and (n.action != nil or
      (n.control != nil and n.control.isEnabled and n.control.isVisible))

  proc canGrabFocus(b: AtspiBridge, n: A11yNode): bool =
    ## Whether `GrabFocus` is accepted: what `focusNode` refuses.
    if n.control == nil or not b.snapshot.acceptsInput(n.id): return false
    let t = n.control.focusTarget
    t != nil and t.host != nil and canTakeFocus(t)

  proc runRequest(b: AtspiBridge) =
    ## Runs the accepted request, if any. Only outside `api.dispatch`: libdbus
    ## holds the connection's dispatch lock there, so a nested `pump` would wait
    ## for itself.
    let req = move(b.request)          # a nested `pump` must not run it again
    try:
      case req.kind
      of rkNone: discard
      of rkActivate:
        let cb = b.onActivate
        if cb != nil: discard cb(req.snap, req.id)
        else: discard activateNode(req.snap, req.id)
      of rkFocus: discard focusNode(req.snap, req.id)
    except CatchableError: discard     # an assistive tool must not end the program

  # ------------------------------------------------------------ marshaling

  proc putBasic[T](it: It, kind: cint, v: T) =
    var x = v
    discard api.iterAppendBasic(it, kind, addr x)

  proc putStr(it: It, s: string) =
    let safe = utf8Safe(s)
    var cs = safe.cstring
    discard api.iterAppendBasic(it, DbusTypeString, addr cs)

  proc putPath(it: It, p: string) =
    var cs = p.cstring
    discard api.iterAppendBasic(it, DbusTypeObjectPath, addr cs)

  proc putI32(it: It, v: int) = putBasic(it, DbusTypeInt32, int32(clamp(v, int32.low.int, int32.high.int)))
  proc putU32(it: It, v: uint32) = putBasic(it, DbusTypeUint32, v)
  proc putBool(it: It, v: bool) = putBasic(it, DbusTypeBoolean, DBusBool(ord(v)))

  template container(it: It, kind: cint, sig: string, sub, body: untyped) =
    var subIter: DBusMessageIter
    let sub = addr subIter
    discard api.iterOpenContainer(it, kind, (if sig.len == 0: nil else: sig.cstring), sub)
    body
    discard api.iterCloseContainer(it, sub)

  proc putRef(b: AtspiBridge, it: It, id: uint64) =
    ## (so): bus name + object path; the null reference for `A11yNoId`.
    container(it, DbusTypeStruct, "", s):
      if id == A11yNoId and b.parentBus.len > 0:
        putStr(s, b.parentBus); putPath(s, b.parentPath)
      elif id == A11yNoId:
        putStr(s, ""); putPath(s, AtspiNullPath)
      else:
        putStr(s, b.busName); putPath(s, atspiObjectPath(id))

  proc getArgs(msg: DBusMessage): seq[(cint, int64, string)] =
    ## The basic arguments of a call (type, integer value, string value).
    var iter: DBusMessageIter
    if api.iterInit(msg, addr iter) == 0: return
    while true:
      let t = api.iterGetArgType(addr iter)
      if t == DbusTypeInvalid: break
      case t
      of DbusTypeInt32:
        var v: int32
        api.iterGetBasic(addr iter, addr v)
        result.add (t, int64(v), "")
      of DbusTypeUint32:
        var v: uint32
        api.iterGetBasic(addr iter, addr v)
        result.add (t, int64(v), "")
      of DbusTypeString, DbusTypeObjectPath:
        var cs: cstring
        api.iterGetBasic(addr iter, addr cs)
        result.add (t, 0'i64, (if cs == nil: "" else: $cs))
      of DbusTypeVariant:
        var sub: DBusMessageIter
        api.iterRecurse(addr iter, addr sub)
        let st = api.iterGetArgType(addr sub)
        if st == DbusTypeInt32:
          var v: int32
          api.iterGetBasic(addr sub, addr v)
          result.add (t, int64(v), "")
        else:
          result.add (t, -1'i64, "")      # not an int32: never a valid value
      else:
        result.add (t, 0'i64, "")
      if api.iterNext(addr iter) == 0: break

  # ---------------------------------------------------------- properties

  func propSig(iface, prop: string): string =
    ## D-Bus signature of a property, "" when unknown.
    case iface
    of IfaceAccessible:
      case prop
      of "Name", "Description", "HelpText", "Locale", "AccessibleId": "s"
      of "Parent": "(so)"
      of "ChildCount": "i"
      else: ""
    of IfaceApplication:
      case prop
      of "ToolkitName", "Version", "AtspiVersion": "s"
      of "Id": "i"
      else: ""
    of IfaceAction:
      if prop == "NActions": "i" else: ""
    else: ""

  proc putPropValue(b: AtspiBridge, it: It, n: A11yNode, iface, prop: string) =
    case prop
    of "Name": putStr(it, n.name)
    of "Description", "HelpText": putStr(it, n.description)
    of "Parent": b.putRef(it, n.parentId)
    of "ChildCount": putI32(it, n.childIds.len)
    of "Locale", "Version": putStr(it, "")
    of "AccessibleId": putStr(it, $n.id)
    of "ToolkitName": putStr(it, AtspiToolkitName)
    of "AtspiVersion": putStr(it, AtspiVersion)
    of "Id": putI32(it, b.appId)
    of "NActions": putI32(it, 1)
    else: discard

  proc putProp(b: AtspiBridge, it: It, n: A11yNode, iface, prop: string): bool =
    ## Writes property `iface.prop` of `n` as a variant; false if unknown.
    if iface notin advertisedInterfaces(n): return false
    let sig = propSig(iface, prop)
    if sig.len == 0: return false
    container(it, DbusTypeVariant, sig, vv):
      b.putPropValue(vv, n, iface, prop)
    true

  const PropNames = [
    (IfaceAccessible, @["Name", "Description", "HelpText", "Parent", "ChildCount",
                        "Locale", "AccessibleId"]),
    (IfaceApplication, @["ToolkitName", "Version", "AtspiVersion", "Id"]),
    (IfaceAction, @["NActions"])]

  # ------------------------------------------------------------- dispatch

  proc reply(conn: DBusConnection, msg: DBusMessage, r: DBusMessage) =
    if r == nil: return
    if api.messageGetNoReply(msg) == 0:
      discard api.send(conn, r, nil)
    api.messageUnref(r)

  proc replyError(conn: DBusConnection, msg: DBusMessage, name, text: string) =
    reply(conn, msg, api.newError(msg, name.cstring, utf8Safe(text).cstring))

  proc extents(snap: A11ySnapshot, n: A11yNode, coordType: int64): RectF =
    ## `coordType`: 0 the screen, 1 the window, 2 the parent.
    case coordType
    of 0: result = n.bounds
    of 1: result = n.windowBounds
    else:
      result = n.bounds
      let p = snap.findNode(n.parentId)
      if p >= 0:
        result.x -= snap.nodes[p].bounds.x
        result.y -= snap.nodes[p].bounds.y

  const
    AccessibleMembers = ["GetChildAtIndex", "GetChildren", "GetIndexInParent",
                         "GetRelationSet", "GetRole", "GetRoleName",
                         "GetLocalizedRoleName", "GetState", "GetAttributes",
                         "GetApplication", "GetInterfaces"]
    ComponentMembers = ["Contains", "GetAccessibleAtPoint", "GetExtents",
                        "GetPosition", "GetSize", "GetLayer", "GetMDIZOrder",
                        "GrabFocus", "GetAlpha"]
    ActionMembers = ["GetDescription", "GetName", "GetLocalizedName",
                     "GetKeyBinding", "GetActions", "DoAction"]

  func callSignature*(iface, member: string): string =
    ## The exact D-Bus argument signature the call must carry; "?" for a member
    ## that is not validated (unknown or ignoring its arguments). Exposed for
    ## tests.
    case iface
    of IfaceProperties:
      case member
      of "Get": "ss"
      of "GetAll": "s"
      of "Set": "ssv"
      else: "?"
    of IfaceIntrospectable:
      if member == "Introspect": "" else: "?"
    of IfaceAccessible:
      case member
      of "GetChildAtIndex": "i"
      of "GetChildren", "GetIndexInParent", "GetRelationSet", "GetRole",
         "GetRoleName", "GetLocalizedRoleName", "GetState", "GetAttributes",
         "GetApplication", "GetInterfaces": ""
      else: "?"
    of IfaceComponent:
      case member
      of "Contains", "GetAccessibleAtPoint": "iiu"
      of "GetExtents", "GetPosition": "u"
      of "GetSize", "GetLayer", "GetMDIZOrder", "GrabFocus", "GetAlpha": ""
      else: "?"
    of IfaceAction:
      case member
      of "GetDescription", "GetName", "GetLocalizedName", "GetKeyBinding",
         "DoAction": "i"
      of "GetActions": ""
      else: "?"
    of IfaceApplication:
      if member == "GetLocale": "u" else: "?"
    else: "?"

  func coordTypeArg(iface, member: string): int =
    ## Index of the `AtspiCoordType` argument of a call, -1 when it has none.
    if iface != IfaceComponent: -1
    elif member in ["Contains", "GetAccessibleAtPoint"]: 2
    elif member in ["GetExtents", "GetPosition"]: 0
    else: -1

  func ifaceOf(member: string): string =
    ## The interface a call without an interface name means.
    if member in AccessibleMembers: IfaceAccessible
    elif member in ComponentMembers: IfaceComponent
    elif member in ActionMembers: IfaceAction
    elif member == "GetLocale": IfaceApplication
    elif member == "Introspect": IfaceIntrospectable
    else: ""

  proc handleCall(b: AtspiBridge, conn: DBusConnection, msg: DBusMessage): bool =
    ## Answers one method call addressed below the fallback path.
    let pathC = api.messageGetPath(msg)
    let path = if pathC == nil: "" else: $pathC
    let memberC = api.messageGetMember(msg)
    let member = if memberC == nil: "" else: $memberC
    let ifaceC = api.messageGetInterface(msg)
    let iface = if ifaceC == nil: ifaceOf(member) else: $ifaceC
    let snap = b.snapshot

    if path == AtspiPathPrefix:
      if member == "Introspect" and iface == IfaceIntrospectable:
        let r = api.newMethodReturn(msg)
        if r != nil:
          var it: DBusMessageIter
          api.iterInitAppend(r, addr it)
          putStr(addr it, introspectTreeXml(snap))
        reply(conn, msg, r)
      else:
        replyError(conn, msg, ErrUnknownObject, "no accessible at this path")
      return true

    var id: uint64
    let idx = if parseAtspiObjectPath(path, id): snap.findNode(id) else: -1
    if idx < 0:
      replyError(conn, msg, ErrUnknownObject, "no accessible at this path")
      return true
    let n = snap.nodes[idx]
    let ifaces = advertisedInterfaces(n)
    let args = getArgs(msg)
    proc argInt(i: int): int64 =
      if i < args.len and args[i][0] in [DbusTypeInt32, DbusTypeUint32, DbusTypeVariant]: args[i][1]
      else: -1
    proc argStr(i: int): string =
      if i < args.len and args[i][0] == DbusTypeString: args[i][2] else: ""

    # Validate the arguments before anything is allocated or run.
    let want = callSignature(iface, member)
    if want != "?" and (iface in ifaces or iface in [IfaceProperties, IfaceIntrospectable]):
      let exact = api.messageHasSignature(msg, want.cstring) != 0
      if not exact:
        replyError(conn, msg, ErrInvalidArgs,
                   "expected signature '" & want & "' for " & member)
        return true
      let ci = coordTypeArg(iface, member)
      if ci >= 0 and argInt(ci) notin 0'i64 .. 2'i64:   # screen, window, parent
        replyError(conn, msg, ErrInvalidArgs, "invalid coordinate type")
        return true
    if iface == IfaceProperties and member == "Set" and
       not (argStr(0) == IfaceApplication and argStr(1) == "Id" and
            n.role == arApplication and argInt(2) >= 0):
      replyError(conn, msg, ErrInvalidArgs, "read-only or unknown property")
      return true

    let r = api.newMethodReturn(msg)
    if r == nil: return true
    var it0: DBusMessageIter
    api.iterInitAppend(r, addr it0)
    let it = addr it0
    var ok = true
    var errName = ErrUnknownMethod
    var errText = "unknown method " & iface & "." & member

    if iface == IfaceIntrospectable:
      if member == "Introspect": putStr(it, introspectXml(n)) else: ok = false
    elif iface == IfaceProperties:
      case member
      of "Get":
        if not b.putProp(it, n, argStr(0), argStr(1)):
          ok = false
          errName = ErrUnknownProperty
          errText = "unknown property " & argStr(0) & "." & argStr(1)
      of "GetAll":
        let want = argStr(0)
        container(it, DbusTypeArray, "{sv}", arr):
          for (pi, names) in PropNames:
            if pi != want or pi notin ifaces: continue
            for p in names:
              container(arr, DbusTypeDictEntry, "", e):
                putStr(e, p)
                discard b.putProp(e, n, pi, p)
      of "Set":
        if argStr(0) == IfaceApplication and argStr(1) == "Id" and
           n.role == arApplication and argInt(2) >= 0:
          b.appId = int32(argInt(2))
        else:
          ok = false
          errName = ErrInvalidArgs
          errText = "read-only or unknown property"
      else: ok = false
    elif iface notin ifaces:
      ok = false            # not advertised for this node: not answered either
    elif iface == IfaceAccessible:
      case member
      of "GetChildAtIndex":
        let i = argInt(0)
        b.putRef(it, if i >= 0 and i < n.childIds.len: n.childIds[i] else: A11yNoId)
      of "GetChildren":
        container(it, DbusTypeArray, "(so)", arr):
          for cid in n.childIds: b.putRef(arr, cid)
      of "GetIndexInParent":
        putI32(it, if n.id == A11yRootId: -1 else: snap.indexInParent(n.id))
      of "GetRelationSet":
        container(it, DbusTypeArray, "(ua(so))", arr): discard arr
      of "GetRole": putU32(it, atspiRoleOf(n))
      of "GetRoleName", "GetLocalizedRoleName": putStr(it, atspiRoleName(n))
      of "GetState":
        let st = atspiStates(n)
        container(it, DbusTypeArray, "u", arr):
          putU32(arr, st[0]); putU32(arr, st[1])
      of "GetAttributes":
        container(it, DbusTypeArray, "{ss}", arr):
          for (k, v) in atspiAttributes(n):
            container(arr, DbusTypeDictEntry, "", e):
              putStr(e, k); putStr(e, v)
      of "GetApplication": b.putRef(it, A11yRootId)
      of "GetInterfaces":
        container(it, DbusTypeArray, "s", arr):
          for s in ifaces: putStr(arr, s)
      else: ok = false
    elif iface == IfaceApplication:
      if member == "GetLocale": putStr(it, getEnv("LANG", "C")) else: ok = false
    elif iface == IfaceComponent:
      case member
      of "Contains":
        let e = snap.extents(n, argInt(2))
        let x = float32(argInt(0))
        let y = float32(argInt(1))
        putBool(it, x >= e.x and y >= e.y and x < e.x + e.w and y < e.y + e.h)
      of "GetAccessibleAtPoint":
        var x = float32(argInt(0))
        var y = float32(argInt(1))
        if argInt(2) == 2:             # from the parent's corner to the screen
          let e = snap.extents(n, 2)
          x += n.bounds.x - e.x
          y += n.bounds.y - e.y
        let ci = snap.nodeAtPoint(n.id, x, y, screen = argInt(2) != 1)
        b.putRef(it, if ci >= 0: snap.nodes[ci].id else: A11yNoId)
      of "GetExtents":
        let e = snap.extents(n, argInt(0))
        container(it, DbusTypeStruct, "", s):
          putI32(s, int(e.x)); putI32(s, int(e.y))
          putI32(s, int(e.w)); putI32(s, int(e.h))
      of "GetPosition":
        let e = snap.extents(n, argInt(0))
        putI32(it, int(e.x)); putI32(it, int(e.y))
      of "GetSize":
        putI32(it, int(n.bounds.w)); putI32(it, int(n.bounds.h))
      of "GetLayer": putU32(it, if n.role == arWindow: 7'u32 else: 3'u32)
      of "GetMDIZOrder": putBasic(it, DbusTypeInt16, 0'i16)
      of "GrabFocus":
        let accepted = b.canGrabFocus(n)
        if accepted: b.request = Request(kind: rkFocus, id: n.id, snap: snap)
        putBool(it, accepted)
      of "GetAlpha": putBasic(it, DbusTypeDouble, 1.0'f64)
      else: ok = false
    elif iface == IfaceAction:
      let i = argInt(0)
      case member
      of "GetName", "GetLocalizedName":
        putStr(it, if i == 0: AtspiActionName else: "")
      of "GetDescription", "GetKeyBinding": putStr(it, "")
      of "GetActions":
        container(it, DbusTypeArray, "(sss)", arr):
          container(arr, DbusTypeStruct, "", s):
            putStr(s, AtspiActionName); putStr(s, ""); putStr(s, "")
      of "DoAction":
        let accepted = i == 0 and b.canActivate(n)
        if accepted: b.request = Request(kind: rkActivate, id: n.id, snap: snap)
        putBool(it, accepted)
      else: ok = false
    else:
      ok = false

    if ok:
      reply(conn, msg, r)
    else:
      api.messageUnref(r)
      replyError(conn, msg, errName, errText)
    true

  proc onMessage(conn: DBusConnection, msg: DBusMessage,
                 user: pointer): cint {.cdecl, raises: [].} =
    if user == nil or msg == nil or
       api.messageGetType(msg) != DbusMessageTypeMethodCall:
      return DbusHandlerNotYetHandled
    let b {.cursor.} = cast[AtspiBridge](user)
    if b.closed: return DbusHandlerNotYetHandled
    try:
      if b.handleCall(conn, msg): DbusHandlerHandled
      else: DbusHandlerNotYetHandled
    except Exception:
      DbusHandlerNotYetHandled

  proc onUnregister(conn: DBusConnection, user: pointer) {.cdecl, raises: [].} =
    discard

  var vtable = DBusObjectPathVTable(unregister: onUnregister, message: onMessage)

  # ------------------------------------------------------------ connecting

  proc callForString(conn: DBusConnection, dest, path, iface, meth: string): string =
    let msg = api.newMethodCall(dest.cstring, path.cstring, iface.cstring, meth.cstring)
    if msg == nil: return ""
    defer: api.messageUnref(msg)
    var err: DBusError
    api.errorInit(addr err)
    let r = api.sendWithReplyAndBlock(conn, msg, 1000.cint, addr err)
    let failed = api.errorIsSet(addr err) != 0
    api.errorFree(addr err)
    if failed or r == nil:
      if r != nil: api.messageUnref(r)
      return ""
    defer: api.messageUnref(r)
    var it: DBusMessageIter
    if api.iterInit(r, addr it) != 0 and api.iterGetArgType(addr it) == DbusTypeString:
      var cs: cstring
      api.iterGetBasic(addr it, addr cs)
      if cs != nil: result = $cs

  proc sessionBusUsable(): bool =
    # Without these libdbus may try X11 autolaunch (spawning dbus-launch).
    getEnv("DBUS_SESSION_BUS_ADDRESS").len > 0 or
      (getEnv("XDG_RUNTIME_DIR").len > 0 and
       fileExists(getEnv("XDG_RUNTIME_DIR") / "bus"))

  proc a11yBusAddress(): string =
    result = getEnv("AT_SPI_BUS_ADDRESS")
    if result.len > 0 or not sessionBusUsable(): return
    var conn = openSessionBus()
    if conn == nil: return
    result = callForString(conn, "org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus",
                           "GetAddress")
    closeBus(conn)

  proc embed(b: AtspiBridge) =
    ## Registers the application with the AT-SPI registry
    ## (`org.a11y.atspi.Socket.Embed`), which answers with its root.
    let conn = b.link.conn
    let msg = api.newMethodCall("org.a11y.atspi.Registry".cstring, AtspiRootPath.cstring,
                                "org.a11y.atspi.Socket".cstring, "Embed".cstring)
    if msg == nil: return
    defer: api.messageUnref(msg)
    var it: DBusMessageIter
    api.iterInitAppend(msg, addr it)
    container(addr it, DbusTypeStruct, "", s):
      putStr(s, b.busName); putPath(s, AtspiRootPath)
    var err: DBusError
    api.errorInit(addr err)
    let r = api.sendWithReplyAndBlock(conn, msg, 1000.cint, addr err)
    let failed = api.errorIsSet(addr err) != 0
    api.errorFree(addr err)
    if failed or r == nil:
      if r != nil: api.messageUnref(r)
      return
    defer: api.messageUnref(r)
    var ri, si: DBusMessageIter
    if api.iterInit(r, addr ri) == 0 or api.iterGetArgType(addr ri) != DbusTypeStruct:
      return
    api.iterRecurse(addr ri, addr si)
    var bus, path: cstring
    if api.iterGetArgType(addr si) == DbusTypeString:
      api.iterGetBasic(addr si, addr bus)
      if api.iterNext(addr si) != 0 and api.iterGetArgType(addr si) == DbusTypeObjectPath:
        api.iterGetBasic(addr si, addr path)
        if bus != nil and path != nil:
          b.parentBus = $bus
          b.parentPath = $path

  proc connect(b: AtspiBridge, address: string): bool =
    if address.len == 0: return false
    var err: DBusError
    api.errorInit(addr err)
    var conn = api.openPrivate(address.cstring, addr err)
    var failed = api.errorIsSet(addr err) != 0
    api.errorFree(addr err)
    if failed or conn == nil:
      closeBus(conn)
      return false
    api.setExitOnDisconnect(conn, 0)
    api.errorInit(addr err)
    let registered = api.busRegister(conn, addr err) != 0
    failed = api.errorIsSet(addr err) != 0
    api.errorFree(addr err)
    if failed or not registered or
       api.registerFallback(conn, AtspiPathPrefix.cstring, addr vtable,
                            cast[pointer](b)) == 0:
      closeBus(conn)
      return false
    let un = api.uniqueName(conn)
    b.busName = if un == nil: "" else: $un
    b.link.conn = conn
    b.connected = true
    b.embed()
    true

proc newAtspiBridge*(appName = "nimvcl", connect = true): AtspiBridge =
  ## Creates the bridge and (unless `connect` is false, or `NO_AT_BRIDGE` is
  ## set) connects it to the accessibility bus. Never raises; check
  ## `isAvailable`.
  result = AtspiBridge(appName: appName)
  result.snapshot = A11ySnapshot(appName: appName, rootId: A11yRootId)
  result.snapshot.nodes.add A11yNode(id: A11yRootId, role: arApplication,
                                     name: appName)
  result.snapshot.index[A11yRootId] = 0
  when defined(linux):
    if connect and not noAtBridge() and dbusLoaded():
      discard result.connect(a11yBusAddress())

proc pump*(b: AtspiBridge) =
  ## Answers every pending query without blocking, and runs the actions asked
  ## for. Call it when `pollFd` can be read (`core/fdwatch`), or from a `Timer`,
  ## which makes every query of a screen reader wait for the next tick; a handler
  ## run here may pump again (a modal loop), update or close the bridge.
  when defined(linux):
    if not b.isAvailable: return
    GC_ref(b)                  # a handler may drop the last reference
    defer: GC_unref(b)
    if api.readWrite(b.link.conn, 0.cint) == 0:     # disconnected
      b.connected = false
      closeConn(b.link.conn)
      return
    # A handler may close the connection: read it again each time.
    for _ in 0 ..< 10_000:
      if b.link.conn == nil: break
      let more = api.dispatch(b.link.conn) == DbusDispatchDataRemains
      if b.request.kind != rkNone:
        api.flush(b.link.conn)               # the caller has its answer first
        b.runRequest()
      if not more: break
    if b.link.conn != nil: api.flush(b.link.conn)
  else:
    discard b

proc pollFd*(b: AtspiBridge): cint =
  ## The socket to wait on before the next `pump`; -1 when not connected.
  when defined(linux):
    if b.isAvailable: busFd(b.link.conn) else: -1.cint
  else: -1.cint

proc hasPending*(b: AtspiBridge): bool =
  ## Queries already read from the socket wait for `pump`.
  when defined(linux): b.isAvailable and busPending(b.link.conn)
  else: false

proc close*(b: AtspiBridge) =
  ## Leaves the registry and closes the connection. Idempotent.
  if b == nil or b.closed: return
  when defined(linux):
    if b.isAvailable:
      let msg = api.newMethodCall("org.a11y.atspi.Registry".cstring,
                                  AtspiRootPath.cstring,
                                  "org.a11y.atspi.Socket".cstring, "Unembed".cstring)
      if msg != nil:
        var it: DBusMessageIter
        api.iterInitAppend(msg, addr it)
        container(addr it, DbusTypeStruct, "", s):
          putStr(s, b.busName); putPath(s, AtspiRootPath)
        discard api.send(b.link.conn, msg, nil)
        api.flush(b.link.conn)
        api.messageUnref(msg)
    b.closed = true
    b.connected = false
    closeConn(b.link.conn)
  else:
    b.closed = true
