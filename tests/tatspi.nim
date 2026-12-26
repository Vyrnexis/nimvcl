## The AT-SPI bridge on a bus of its own: calls that run application code
## (`DoAction`, `GrabFocus`). The program is the application and the assistive
## tool at once, over two connections; nothing reaches the user's bus.

when defined(linux):
  import std/[os, osproc, streams, strutils, tempfiles, unittest]
  import nimvcl
  import nimvcl/platform/libdbus

  const
    ChildVar = "NIMVCL_TEST_ATSPI_BUS"
    MethodReturn = 2.cint
    BusConfig = """<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:dir=$1</listen>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
"""  # no service directories: the bus starts no program

  type Tool = object
    conn: DBusConnection

  proc send(t: Tool, b: AtspiBridge, id: uint64, iface, meth: string, arg = -1) =
    let msg = api.newMethodCall(b.busName.cstring, atspiObjectPath(id).cstring,
                                ("org.a11y.atspi." & iface).cstring, meth.cstring)
    if arg >= 0:
      var it: DBusMessageIter
      api.iterInitAppend(msg, addr it)
      var v = int32(arg)
      discard api.iterAppendBasic(addr it, DbusTypeInt32, addr v)
    discard api.send(t.conn, msg, nil)
    api.messageUnref(msg)
    api.flush(t.conn)

  proc answer(t: Tool): int =
    ## The value of the next answer that is there; -1 for none.
    result = -1
    discard api.readWrite(t.conn, 0)
    while result < 0:
      let msg = api.popMessage(t.conn)
      if msg == nil: return
      if api.messageGetType(msg) == MethodReturn:
        var it: DBusMessageIter
        if api.iterInit(msg, addr it) != 0:
          var v: uint32                       # booleans and roles: 32 bits
          api.iterGetBasic(addr it, addr v)
          result = int(v)
      api.messageUnref(msg)

  proc call(t: Tool, b: AtspiBridge, id: uint64, iface, meth: string, arg = -1): int =
    ## Sends a call and pumps the bridge until the answer is there.
    result = -1
    t.send(b, id, iface, meth, arg)
    for _ in 1 .. 400:
      b.pump()
      result = t.answer()
      if result >= 0: return
      sleep 5

  proc waitAnswer(t: Tool): int =
    ## An answer that was already sent: the bridge is not pumped.
    result = -1
    for _ in 1 .. 400:
      result = t.answer()
      if result >= 0: return
      sleep 5

  proc idOf(s: A11ySnapshot, c: Control): uint64 =
    for n in s.nodes:
      if n.control == c: return n.id

  proc openTool(address: string): Tool =
    doAssert dbusLoaded()
    var err: DBusError
    api.errorInit(addr err)
    result.conn = api.openPrivate(address.cstring, addr err)
    doAssert result.conn != nil
    api.setExitOnDisconnect(result.conn, 0)
    doAssert api.busRegister(result.conn, addr err) != 0
    api.errorFree(addr err)

  proc runTests(address: string) =
    var tool = openTool(address)
    defer: closeBus(tool.conn)

    suite "AT-SPI bridge on a private bus":
      setup:
        let f = newForm(nil, 300, 200)
        let button = newButton(f, "Go", 10, 10)
        let edit = newEdit(f, "", 10, 60)
        f.show()
        let bridge = newAtspiBridge("Test")
        require bridge.isAvailable
        bridge.update(buildA11ySnapshot(f))
        let buttonId = bridge.snapshot.idOf(button)
        let editId = bridge.snapshot.idOf(edit)
      teardown:
        bridge.close()
        f.close()

      test "a modal form opened by DoAction can be read and closed":
        let dlg = newForm(nil, 100, 80)
        let ok = newButton(dlg, "OK", 10, 10)
        ok.onClick = proc(s: Control) = dlg.modalResult = mrOk
        var answered, gated, role, accepted = -1
        var shown = mrNone
        var ticks = 0
        let timer = newTimer(nil, 10)
        timer.onTimer = proc(s: Timer) =
          inc ticks
          if ticks > 1: return
          bridge.update(buildA11ySnapshot(f))         # replaces the caller's
          role = tool.call(bridge, buttonId, "Accessible", "GetRole")
          gated = tool.call(bridge, buttonId, "Action", "DoAction", 0)
          bridge.update(buildA11ySnapshot(dlg))
          accepted = tool.call(bridge, bridge.snapshot.idOf(ok), "Action", "DoAction", 0)
          if accepted != 1: dlg.modalResult = mrCancel
        button.onClick = proc(s: Control) =
          answered = tool.waitAnswer()
          timer.enabled = true
          shown = dlg.showModal()
        tool.send(bridge, buttonId, "Action", "DoAction", 0)
        for _ in 1 .. 400:
          bridge.pump()
          if answered >= 0: break
          sleep 5
        timer.enabled = false
        check answered == 1                 # before the handler went on
        check role == 43
        check gated == 0
        check accepted == 1
        check shown == mrOk

      test "GrabFocus runs the focus handlers outside the dispatch":
        var role = -1
        edit.onEnter = proc(s: Control) =
          discard tool.waitAnswer()
          role = tool.call(bridge, buttonId, "Accessible", "GetRole")
        tool.send(bridge, editId, "Component", "GrabFocus")
        for _ in 1 .. 400:
          bridge.pump()
          if edit.focused: break
          sleep 5
        check edit.focused
        check role == 43

      test "refused calls answer false and run nothing":
        var clicks = 0
        button.onClick = proc(s: Control) = inc clicks
        check tool.call(bridge, buttonId, "Action", "DoAction", 1) == 0
        button.enabled = false
        check tool.call(bridge, buttonId, "Action", "DoAction", 0) == 0
        check tool.call(bridge, buttonId, "Component", "GrabFocus") == 0
        button.enabled = true
        beginModalState()
        check tool.call(bridge, buttonId, "Action", "DoAction", 0) == 0
        check tool.call(bridge, editId, "Component", "GrabFocus") == 0
        endModalState()
        check clicks == 0
        check not edit.focused
        check tool.call(bridge, buttonId, "Action", "DoAction", 0) == 1
        check clicks == 1

      test "a handler may replace the snapshot and close the bridge":
        var nodes = 0
        bridge.onActivate = proc(snap: A11ySnapshot, id: uint64): bool =
          bridge.update(A11ySnapshot())
          bridge.close()
          nodes = snap.nodes.len
          snap.idOf(button) == id
        let want = bridge.snapshot.nodes.len
        check tool.call(bridge, buttonId, "Action", "DoAction", 0) == 1
        check nodes == want
        check not bridge.isAvailable

      test "an error in a handler does not end the bridge":
        button.onClick = proc(s: Control) = raise newException(ValueError, "x")
        check tool.call(bridge, buttonId, "Action", "DoAction", 0) == 1
        check tool.call(bridge, buttonId, "Accessible", "GetRole") == 43

  proc main() =
    let daemon = findExe("dbus-daemon")
    if daemon.len == 0 or not dbusLoaded():
      when defined(requireSessionBus): quit "dbus-daemon or libdbus is missing"
      else:
        echo "skipped: no dbus-daemon or libdbus"
        return
    let dir = createTempDir("nimvcl", "atspi")
    defer: removeDir(dir)
    writeFile(dir / "bus.conf", BusConfig % dir)
    let bus = startProcess(daemon, args = ["--nofork", "--print-address=1",
                                           "--config-file=" & dir / "bus.conf"])
    defer:
      bus.terminate()
      discard bus.waitForExit()
      bus.close()
    let address = bus.outputStream.readLine()
    putEnv("AT_SPI_BUS_ADDRESS", address)
    putEnv(ChildVar, address)
    delEnv("NO_AT_BRIDGE")
    # The tests run in a child: a deadlock in libdbus must fail, not hang.
    let child = startProcess(getAppFilename(), options = {poParentStreams})
    defer: child.close()
    let code = child.waitForExit(30_000)
    if child.peekExitCode() == -1:
      child.kill()
      discard child.waitForExit()
    if code != 0:
      echo "the tests failed or hung: exit code ", code
      programResult = 1

  if existsEnv(ChildVar): runTests(getEnv(ChildVar))
  else: main()
