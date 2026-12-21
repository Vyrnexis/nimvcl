## Accessibility tree (core/accessibility) and the AT-SPI bridge
## (platform/atspi). Headless: the bridge must degrade without a bus.

import std/[unittest, os, parsexml, streams, strutils, sequtils, unicode, importutils]
import nimvcl/core/[control, form, layout]
import nimvcl/controls/[common, button, checkbox, edit, label, panel, listbox, menus]
import nimvcl/core/accessibility
import nimvcl/platform/atspi

proc nodeOf(s: A11ySnapshot, c: Control): A11yNode =
  for n in s.nodes:
    if n.control == c: return n
  raise newException(KeyError, "no node for " & c.name)

proc children(s: A11ySnapshot, n: A11yNode): seq[A11yNode] =
  for id in n.childIds: result.add s.nodes[s.findNode(id)]

proc items(s: A11ySnapshot, n: A11yNode): seq[A11yNode] =
  ## The list items among `n`'s children (a list also has its scroll bars).
  s.children(n).filterIt(it.role == arListItem)

proc wellFormed(xml: string): bool =
  ## Parses `xml` with std/parsexml; true when no error and tags balance.
  var p: XmlParser
  p.open(newStringStream(xml), "introspect.xml")
  defer: p.close()
  var depth = 0
  while true:
    p.next()
    case p.kind
    of xmlError: return false
    of xmlElementStart, xmlElementOpen: inc depth
    of xmlElementEnd: dec depth
    of xmlEof: break
    else: discard
  depth == 0

type Fixture = object
  f: Form
  pnl: Panel
  ok, off: Button
  chk: CheckBox
  ed: Edit
  lbl, caption: Label
  clicks, offClicks: int

proc makeFixture(): ref Fixture =
  result = new Fixture
  let fx = result
  fx.f = newForm(nil, 400, 300)
  fx.f.name = "MainForm"
  Control(fx.f).caption = "Login"
  fx.f.setBounds(100, 50, 400, 300)
  fx.pnl = newPanel(fx.f, "", 10, 10, 300, 200)
  fx.pnl.name = "Panel1"
  fx.ok = newButton(fx.pnl, "&OK", 10, 150)
  fx.ok.name = "OkButton"
  fx.ok.onClick = proc(s: Control) = inc fx.clicks
  fx.off = newButton(fx.pnl, "Disabled", 100, 150)
  fx.off.enabled = false
  fx.off.onClick = proc(s: Control) = inc fx.offClicks
  fx.chk = newCheckBox(fx.pnl, "Remember me", true, 10, 110)
  fx.lbl = newLabel(fx.pnl, "&Password:", 10, 10)
  fx.ed = newEdit(fx.pnl, "secret", 10, 40)
  fx.ed.passwordChar = '*'
  fx.lbl.focusControl = fx.ed
  fx.caption = newLabel(fx.pnl, "Plain text", 10, 80)
  fx.f.show()
  layoutIfNeeded(fx.f)
  fx.f.activeControl = fx.ed

suite "accessibility snapshot":
  test "roles, names, links and bounds of a real form":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f, "TestApp")
    check s.appName == "TestApp"
    check s.rootId == A11yRootId
    let app = s.nodes[s.findNode(A11yRootId)]
    check app.role == arApplication
    check app.name == "TestApp"
    check app.parentId == A11yNoId

    let win = s.nodeOf(fx.f)
    check win.role == arWindow
    check win.name == "Login"
    check win.parentId == A11yRootId
    check app.childIds == @[win.id]
    let (fl, ft) = (fx.f.left, fx.f.top)     # where show() placed the window
    check win.bounds == rectF(fl, ft, 400, 300)
    check win.windowBounds == rectF(0, 0, 400, 300)

    let pnl = s.nodeOf(fx.pnl)
    check pnl.role == arPanel
    check pnl.parentId == win.id
    check win.childIds == @[pnl.id]
    check s.children(pnl).mapIt(it.control) ==
      @[Control(fx.ok), fx.off, fx.chk, fx.lbl, fx.ed, fx.caption]

    let ok = s.nodeOf(fx.ok)
    check ok.role == arButton
    check ok.name == "OK"                      # mnemonic stripped
    check ok.activatable
    check ok.parentId == pnl.id
    # screen bounds = form position + position in the form
    let o = fx.ok.formOrigin
    check ok.windowBounds == rectF(o.x, o.y, fx.ok.width, fx.ok.height)
    check ok.bounds == rectF(fl + o.x, ft + o.y, fx.ok.width, fx.ok.height)

    check s.nodeOf(fx.chk).role == arCheckBox
    check s.nodeOf(fx.chk).name == "Remember me"
    check s.nodeOf(fx.lbl).role == arLabel
    check s.nodeOf(fx.lbl).name == "Password:"
    check not s.nodeOf(fx.lbl).activatable

    let ed = s.nodeOf(fx.ed)
    check ed.role == arTextField
    check ed.name == "Password:"               # from the label pointing at it
    check ed.value == ""                       # password text is never exposed

  test "states: focus, disabled, checked, password, showing":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f)
    let ed = s.nodeOf(fx.ed)
    check {asVisible, asShowing, asEnabled, asSensitive, asFocusable,
           asFocused, asPassword} <= ed.states
    let ok = s.nodeOf(fx.ok)
    check asFocused notin ok.states
    check {asEnabled, asSensitive, asFocusable} <= ok.states
    let off = s.nodeOf(fx.off)
    check asEnabled notin off.states
    check asSensitive notin off.states
    check asVisible in off.states
    check asChecked in s.nodeOf(fx.chk).states
    fx.chk.state = cbGrayed
    check asIndeterminate in buildA11ySnapshot(fx.f).nodeOf(fx.chk).states
    fx.f.hide()
    check asShowing notin buildA11ySnapshot(fx.f).nodeOf(fx.ok).states

  test "hidden controls are left out unless includeHidden":
    let fx = makeFixture()
    fx.caption.visible = false
    check buildA11ySnapshot(fx.f).nodes.allIt(it.control != fx.caption)
    let b = newA11yBuilder()
    b.includeHidden = true
    let n = b.buildA11ySnapshot(fx.f).nodeOf(fx.caption)
    check asVisible notin n.states

  test "ids are stable across snapshots and forgotten for removed controls":
    let fx = makeFixture()
    let b = newA11yBuilder()
    let s1 = b.buildA11ySnapshot(fx.f)
    let s2 = b.buildA11ySnapshot(fx.f)
    check s1.nodeOf(fx.ok).id == s2.nodeOf(fx.ok).id
    check s1.nodeOf(fx.ed).id == s2.nodeOf(fx.ed).id
    let oldId = s1.nodeOf(fx.caption).id
    fx.caption.free()
    let s3 = b.buildA11ySnapshot(fx.f)
    check s3.findNode(oldId) == -1
    check s3.nodeOf(fx.ok).id == s1.nodeOf(fx.ok).id
    # every node is indexed and every child link resolves
    for i, n in s3.nodes:
      check s3.findNode(n.id) == i
      for c in n.childIds:
        check s3.nodes[s3.findNode(c)].parentId == n.id

  test "closed forms are not retained by the id tables":
    let a = makeFixture()
    let c = makeFixture()
    let b = newA11yBuilder()
    discard b.buildA11ySnapshot([a.f, c.f])
    let both = b.idCount
    check both > 0
    discard b.buildA11ySnapshot([a.f])      # c.f is open: a partial snapshot
    check b.idCount == both                 # keeps its ids
    c.f.onClose = proc(f: Form, action: var CloseAction) = action = caFree
    c.f.close()
    check c.f notin openForms()
    discard b.buildA11ySnapshot([a.f])      # c.f closed and not built: forgotten
    check b.idCount < both
    discard b.buildA11ySnapshot([a.f, c.f])
    check b.idCount == both
    b.retireA11yForm(c.f)                   # explicit retirement
    check b.idCount < both

  test "menu ids stay stable and are pruned when items leave the snapshot":
    privateAccess(A11yBuilder)
    let a = makeFixture()
    let c = makeFixture()
    let menu = newMainMenu(a.f)
    let live = menu.addItem("Live")
    let removed = menu.addItem("Removed")
    let closed = newMainMenu(c.f).addItem("Closed")
    let b = newA11yBuilder()
    let first = b.buildA11ySnapshot([a.f, c.f])
    let liveId = b.menuIds[live]
    let removedId = b.menuIds[removed]
    let closedId = b.menuIds[closed]
    check first.findNode(liveId) >= 0
    check first.findNode(removedId) >= 0
    check first.findNode(closedId) >= 0

    menu.items.delete(1)
    c.f.onClose = proc(f: Form, action: var CloseAction) = action = caFree
    c.f.close()
    check c.f notin openForms()
    let next = b.buildA11ySnapshot(a.f)
    check b.menuIds[live] == liveId
    check next.findNode(liveId) >= 0
    check not b.menuIds.hasKey(removed)
    check not b.menuIds.hasKey(closed)
    check next.findNode(removedId) == -1
    check next.findNode(closedId) == -1

  test "overrides and providers":
    let fx = makeFixture()
    let b = newA11yBuilder()
    b.setA11yMeta(fx.caption, A11yOverride(role: some arStatusBar,
                                           name: some "Status",
                                           description: some "Shows status",
                                           addStates: {asReadOnly}))
    b.setA11yMeta(fx.off, A11yOverride(hidden: true))
    var s = b.buildA11ySnapshot(fx.f)
    let c = s.nodeOf(fx.caption)
    check c.role == arStatusBar
    check c.name == "Status"
    check c.description == "Shows status"
    check asReadOnly in c.states
    check s.nodes.allIt(it.control != fx.off)
    b.clearA11yMeta(fx.off)
    check b.buildA11ySnapshot(fx.f).nodeOf(fx.off).role == arButton

    b.addProvider(proc(c: Control, n: var A11yNode,
                       items: var seq[A11yVirtualItem]): bool =
      if c == fx.lbl:
        n.role = arImage
        n.name = "logo"
        return true)
    s = b.buildA11ySnapshot(fx.f)
    check s.nodeOf(fx.lbl).role == arImage
    check s.nodeOf(fx.lbl).name == "logo"

  test "default builder: setA11yMeta on a control":
    let fx = makeFixture()
    setA11yMeta(fx.ok, A11yOverride(name: some "Sign in"))
    check buildA11ySnapshot(fx.f).nodeOf(fx.ok).name == "Sign in"
    clearA11yMeta(fx.ok)
    check buildA11ySnapshot(fx.f).nodeOf(fx.ok).name == "OK"

suite "activation":
  test "activateNode clicks enabled activatable controls only":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f)
    check s.activateNode(s.nodeOf(fx.ok).id)
    check fx.clicks == 1
    check not s.activateNode(s.nodeOf(fx.off).id)        # disabled
    check fx.offClicks == 0
    check not s.activateNode(s.nodeOf(fx.lbl).id)        # not activatable
    check not s.activateNode(s.nodeOf(fx.ed).id)
    check not s.activateNode(987654321'u64)              # unknown
    check not s.activateNode(A11yRootId)
    # a check box toggles through its own click
    check s.activateNode(s.nodeOf(fx.chk).id)
    check not fx.chk.checked
    # disabled after the snapshot was taken: refused too
    fx.ok.enabled = false
    check not s.activateNode(s.nodeOf(fx.ok).id)
    check fx.clicks == 1

  test "activation and focus respect the modal input gate":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f)
    let okId = s.nodeOf(fx.ok).id
    check s.acceptsInput(okId)
    beginModalState()               # no nested loop: cannot block
    try:
      check not s.acceptsInput(okId)
      check not s.activateNode(okId)
      check fx.clicks == 0
      check not s.focusNode(okId)
      check not fx.ok.focused
    finally:
      endModalState()
    check s.acceptsInput(okId)
    check s.activateNode(okId)
    check fx.clicks == 1
    check s.focusNode(okId)

  test "insensitive nodes are refused":
    let fx = makeFixture()
    let b = newA11yBuilder()
    b.setA11yMeta(fx.ok, A11yOverride(removeStates: {asSensitive}))
    let s = b.buildA11ySnapshot(fx.f)
    check not s.activateNode(s.nodeOf(fx.ok).id)
    check fx.clicks == 0

suite "virtual collections":
  test "list box items carry positionInSet / setSize":
    let fx = makeFixture()
    let lb = newListBox(fx.pnl, 150, 10, 100, 80)
    for s in ["one", "two", "three"]: lb.items.add s
    lb.itemIndex = 1
    let s = buildA11ySnapshot(fx.f)
    let items = s.items(s.nodeOf(lb))
    check items.mapIt(it.name) == @["one", "two", "three"]
    check items.mapIt(it.role).allIt(it == arListItem)
    check items.mapIt(it.positionInSet) == @[1, 2, 3]
    check items.allIt(it.setSize == 3)
    check asSelected in items[1].states
    check asSelected notin items[0].states

  test "multi-select list box reports every selected row and the focus row":
    let fx = makeFixture()
    let lb = newListBox(fx.pnl, 150, 10, 100, 80)
    for s in ["a", "b", "c", "d"]: lb.items.add s
    lb.multiSelect = true
    lb.setSelected(0, true)
    lb.setSelected(2, true)
    lb.itemIndex = 1
    lb.setSelected(0, true)
    lb.setSelected(3, true)
    let s = buildA11ySnapshot(fx.f)
    let items = s.items(s.nodeOf(lb))
    check items.len == 4
    check lb.selCount >= 2
    for i in 0 ..< 4:
      check (asSelected in items[i].states) == lb.selected(i)
      check (asFocused in items[i].states) == (i == lb.itemIndex)

  test "a window of a huge virtual list keeps the real position and size":
    let fx = makeFixture()
    let b = newA11yBuilder()
    var activated = -1
    var win = virtualItems(["row 100", "row 101", "row 102"], selected = 101,
                           first = 100, total = 10_000)
    win[0].action = proc() = activated = 100
    b.setA11yMeta(fx.caption, A11yOverride(role: some arList,
                                           virtualItems: some win))
    let s = b.buildA11ySnapshot(fx.f)
    let items = s.children(s.nodeOf(fx.caption))
    check items.len == 3
    check items.mapIt(it.positionInSet) == @[101, 102, 103]
    check items.allIt(it.setSize == 10_000)
    check asSelected in items[1].states
    check items[0].activatable
    check not items[1].activatable
    check s.activateNode(items[0].id)
    check activated == 100
    check not s.activateNode(items[1].id)
    # item ids are stable too
    let again = b.buildA11ySnapshot(fx.f)
    check again.children(again.nodeOf(fx.caption)).mapIt(it.id) == items.mapIt(it.id)

  test "inferred items are capped, setSize stays exact":
    let fx = makeFixture()
    let lb = newListBox(fx.pnl, 150, 10, 100, 80)
    for i in 0 ..< 50: lb.items.add "item " & $i
    let b = newA11yBuilder()
    b.maxVirtualItems = 10
    let s = b.buildA11ySnapshot(fx.f)
    let items = s.items(s.nodeOf(lb))
    check items.len == 10
    check items.allIt(it.setSize == 50)

  test "focusNode checks canTakeFocus and host, returning false for disabled, hidden, or detached":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f)
    let okId = s.nodeOf(fx.ok).id
    check s.focusNode(okId)
    check fx.ok.focused
    fx.ok.enabled = false
    check not s.focusNode(okId)
    fx.ok.enabled = true
    fx.ok.visible = false
    check not s.focusNode(okId)
    fx.ok.visible = true
    fx.ok.parent = nil
    check not s.focusNode(okId)

suite "AT-SPI mapping":
  test "object paths come from numeric ids only":
    check atspiObjectPath(A11yRootId) == "/org/a11y/atspi/accessible/root"
    check atspiObjectPath(42) == "/org/a11y/atspi/accessible/42"
    check atspiObjectPath(A11yNoId) == "/org/a11y/atspi/null"
    let fx = makeFixture()
    fx.ok.name = "../../evil name"
    Control(fx.ok).caption = "a/b\"<x>"
    let s = buildA11ySnapshot(fx.f)
    for n in s.nodes:
      let p = atspiObjectPath(n.id)
      check p.startsWith("/org/a11y/atspi/accessible/")
      check p[27 .. ^1] == "root" or p[27 .. ^1].allCharsInSet(Digits)
      var back: uint64
      check parseAtspiObjectPath(p, back)
      check back == n.id
    var id: uint64
    check not parseAtspiObjectPath("/org/a11y/atspi/accessible/../x", id)
    check not parseAtspiObjectPath("/org/a11y/atspi/accessible/OkButton", id)
    check not parseAtspiObjectPath("/org/a11y/atspi/accessible/", id)
    check not parseAtspiObjectPath("/org/a11y/atspi/accessible/99999999999999999999999", id)
    check not parseAtspiObjectPath("/org/a11y/atspi/accessible/0", id)
    check not parseAtspiObjectPath("/elsewhere/7", id)

  test "only answered interfaces are advertised":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f)
    let app = s.nodes[s.findNode(A11yRootId)]
    check advertisedInterfaces(app) ==
      @["org.a11y.atspi.Accessible", "org.a11y.atspi.Application"]
    check advertisedInterfaces(s.nodeOf(fx.ok)) ==
      @["org.a11y.atspi.Accessible", "org.a11y.atspi.Component",
        "org.a11y.atspi.Action"]
    check advertisedInterfaces(s.nodeOf(fx.lbl)) ==
      @["org.a11y.atspi.Accessible", "org.a11y.atspi.Component"]
    for n in s.nodes:
      let ifs = advertisedInterfaces(n)
      check "org.a11y.atspi.Text" notin ifs
      check "org.a11y.atspi.EditableText" notin ifs
      check "org.a11y.atspi.Value" notin ifs
    var zero = s.nodeOf(fx.ok)
    zero.bounds = rectF(5, 5, 0, 10)
    check "org.a11y.atspi.Component" notin advertisedInterfaces(zero)

  test "roles and states map to AT-SPI numbers":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f)
    check atspiRoleOf(s.nodeOf(fx.ok)) == 43              # PUSH_BUTTON
    check atspiRoleOf(s.nodeOf(fx.ed)) == 40              # PASSWORD_TEXT
    check atspiRoleOf(s.nodeOf(fx.f)) == 23               # FRAME
    check atspiRoleName(s.nodeOf(fx.chk)) == "check box"
    let st = atspiStates(s.nodeOf(fx.ed))
    check (st[0] and (1'u32 shl 12)) != 0                 # FOCUSED
    check (st[0] and (1'u32 shl 8)) != 0                  # ENABLED
    check (st[0] and (1'u32 shl 26)) != 0                 # SINGLE_LINE
    let off = atspiStates(s.nodeOf(fx.off))
    check (off[0] and (1'u32 shl 8)) == 0
    check (off[0] and (1'u32 shl 24)) == 0                # not SENSITIVE
    let chk = atspiStates(s.nodeOf(fx.chk))
    check (chk[0] and (1'u32 shl 4)) != 0                 # CHECKED
    check (chk[1] and (1'u32 shl (41 - 32))) != 0         # CHECKABLE
    var item = A11yNode(role: arListItem, positionInSet: 3, setSize: 9)
    check ("posinset", "3") in atspiAttributes(item)
    check ("setsize", "9") in atspiAttributes(item)

  test "call signatures are exact":
    when defined(linux):
      check callSignature("org.a11y.atspi.Component", "Contains") == "iiu"
      check callSignature("org.a11y.atspi.Component", "GetExtents") == "u"
      check callSignature("org.a11y.atspi.Accessible", "GetChildAtIndex") == "i"
      check callSignature("org.a11y.atspi.Action", "DoAction") == "i"
      check callSignature("org.freedesktop.DBus.Properties", "Set") == "ssv"
      check callSignature("org.a11y.atspi.Accessible", "GetRole") == ""
      check callSignature("org.a11y.atspi.Accessible", "Nope") == "?"

  test "introspection XML is well-formed and matches the interfaces":
    let fx = makeFixture()
    let s = buildA11ySnapshot(fx.f)
    for n in s.nodes:
      let xml = introspectXml(n)
      check wellFormed(xml)
      for iface in ["org.a11y.atspi.Accessible", "org.a11y.atspi.Application",
                    "org.a11y.atspi.Component", "org.a11y.atspi.Action",
                    "org.a11y.atspi.Text"]:
        check (("<interface name=\"" & iface & "\">") in xml) ==
              (iface in advertisedInterfaces(n))
      check "org.freedesktop.DBus.Introspectable" in xml
      check "org.freedesktop.DBus.Properties" in xml
    let ok = introspectXml(s.nodeOf(fx.ok))
    check "<method name=\"DoAction\">" in ok
    check "<method name=\"GetExtents\">" in ok
    let tree = introspectTreeXml(s)
    check wellFormed(tree)
    check "<node name=\"root\"/>" in tree
    check ("<node name=\"" & $s.nodeOf(fx.ok).id & "\"/>") in tree

  test "strings are made safe for D-Bus":
    check utf8Safe("plain é") == "plain é"
    check utf8Safe("a\xFFb") == "a\xEF\xBF\xBDb"
    check utf8Safe("x\0y") == "x?y"
    check validateUtf8(utf8Safe("\xC3\x28\xA0\xA1ok")) == -1

suite "AT-SPI bridge (headless)":
  test "unconnected bridge is a safe no-op":
    let b = newAtspiBridge("TestApp", connect = false)
    check not b.isAvailable
    check b.snapshot.findNode(A11yRootId) == 0
    let fx = makeFixture()
    b.update(buildA11ySnapshot(fx.f, "TestApp"))
    check b.snapshot.nodes.len > 3
    b.pump()
    b.close()
    b.close()                                     # idempotent
    b.pump()
    b.update(buildA11ySnapshot(fx.f))             # ignored after close
    check not b.isAvailable

  test "nil bridge is safe":
    var b: AtspiBridge = nil
    check not b.isAvailable
    b.pump()
    b.update(A11ySnapshot())
    b.close()

  test "NO_AT_BRIDGE disables the bridge":
    let saved = getEnv("NO_AT_BRIDGE")
    putEnv("NO_AT_BRIDGE", "1")
    let b = newAtspiBridge("TestApp")
    check not b.isAvailable
    b.pump()
    b.close()
    if saved.len == 0: delEnv("NO_AT_BRIDGE") else: putEnv("NO_AT_BRIDGE", saved)

  test "connecting degrades without an accessibility bus":
    # Point the bridge at a bus that does not exist: it must not raise.
    let saved = getEnv("AT_SPI_BUS_ADDRESS")
    let savedNo = getEnv("NO_AT_BRIDGE")
    delEnv("NO_AT_BRIDGE")
    putEnv("AT_SPI_BUS_ADDRESS", "unix:path=/nonexistent/nimvcl-a11y-bus")
    let b = newAtspiBridge("TestApp")
    check not b.isAvailable
    b.pump()
    b.close()
    if saved.len == 0: delEnv("AT_SPI_BUS_ADDRESS") else: putEnv("AT_SPI_BUS_ADDRESS", saved)
    if savedNo.len > 0: putEnv("NO_AT_BRIDGE", savedNo)

  test "default connect attempt never crashes":
    let fx = makeFixture()
    let b = newAtspiBridge("TestApp")
    check b.isAvailable in {false, true}
    b.update(buildA11ySnapshot(fx.f, "TestApp"))
    for _ in 0 ..< 3: b.pump()
    b.close()
    check not b.isAvailable
