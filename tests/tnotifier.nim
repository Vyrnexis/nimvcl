## Headless tests for `Notifier` component (`controls/notifier.nim`).
## Uses a fake `NotifierBackend` and a dead D-Bus address so no real desktop
## notification is ever shown.

import std/[unittest, os, options, strutils, sequtils, tempfiles]
when defined(linux):
  from std/posix import pipe, write, read, close
import nimvcl
import nimvcl/platform/[wintoast, macnotify]
from nimvcl/controls/notifier {.all.} import listenMs

type
  FakeBackend = ref object of NotifierBackend
    isAvailable: bool
    nextId: uint32
    pollCalls: int
    closed: bool
    lastAppName: string
    lastAppIcon: string
    lastSummary: string
    lastBody: string
    lastReplacesId: uint32
    lastTimeoutMs: int32
    pendingAction: tuple[active: bool, id: uint32, key: string]
    pendingClosed: seq[tuple[id, reason: uint32]]
    fd: Option[cint]

method available(b: FakeBackend): bool = b.isAvailable

method notify(b: FakeBackend, appName, appIcon, summary, body: string,
              actions: openArray[NotifyAction], timeoutMs: int32,
              replacesId: uint32): uint32 =
  if not b.isAvailable:
    return 0'u32
  b.lastAppName = appName
  b.lastAppIcon = appIcon
  b.lastSummary = summary
  b.lastBody = body
  b.lastReplacesId = replacesId
  b.lastTimeoutMs = timeoutMs
  if replacesId != 0'u32:
    return replacesId
  inc b.nextId
  b.nextId

method poll(b: FakeBackend) =
  inc b.pollCalls
  if b.pendingAction.active:
    let a = b.pendingAction
    b.pendingAction.active = false
    if b.onAction != nil:
      b.onAction(a.id, a.key)
  let closed = b.pendingClosed
  b.pendingClosed = @[]
  for item in closed:
    if b.onClosed != nil:
      b.onClosed(item.id, item.reason)

method pollFd(b: FakeBackend): cint = b.fd.get(-1)

method close(b: FakeBackend) =
  b.closed = true

suite "Notifier component":
  test "constructors and lazy idle state":
    let f = newForm()
    let owned = newNotifier(f)
    check owned.owner == f
    check owned.appName == ""
    check owned.appIcon == ""
    check not owned.isPolling
    check owned.openCount == 0

    let standalone = newNotifier("MyApp", "dialog-information")
    check standalone.owner == nil
    check standalone.appName == "MyApp"
    check standalone.appIcon == "dialog-information"
    check not standalone.isPolling
    check standalone.openCount == 0
    f.free()

  test "polls only while notifications are open and stops on close":
    let f = newForm()
    let n = newNotifier(f)
    let fake = FakeBackend(isAvailable: true)
    n.setBackend(fake)
    check n.available
    check not n.isPolling

    var gotAction: tuple[id: uint32, key: string] = (0'u32, "")
    var gotClosed: seq[tuple[id, reason: uint32]] = @[]
    n.onAction = proc(id: uint32, key: string) =
      gotAction = (id, key)
    n.onClosed = proc(id: uint32, reason: uint32) =
      gotClosed.add (id, reason)

    let id1 = n.notify("One", "First", [NotifyAction(id: "open", label: "Open")], 5000)
    let id2 = n.notify("Two", "Second", timeoutMs = 5000)
    check id1 == 1'u32 and id2 == 2'u32
    check n.openCount == 2
    check n.isPolling
    check fake.lastSummary == "Two"

    # Replacing an open id does not duplicate tracking
    let id1b = n.notify("One+", "Updated", replacesId = id1)
    check id1b == id1
    check n.openCount == 2

    # Action keeps polling alive
    fake.pendingAction = (true, id1, "open")
    n.poll()
    check gotAction == (id1, "open")
    check n.openCount == 2
    check n.isPolling

    # Closing one keeps polling alive
    fake.pendingClosed.add (id1, 1'u32)
    n.poll()
    check gotClosed == @[(id1, 1'u32)]
    check n.openCount == 1
    check n.isPolling

    # Closing the last stops polling
    fake.pendingClosed.add (id2, 2'u32)
    n.poll()
    check gotClosed.len == 2
    check n.openCount == 0
    check not n.isPolling
    f.free()
    check fake.closed

  when defined(linux) and compileOption("threads"):
    test "a connection that can be watched is asked only when it has data":
      var p: array[2, cint]
      require pipe(p) == 0
      let n = newNotifier("Watched")
      let fake = FakeBackend(isAvailable: true, fd: some(p[0]))
      n.setBackend(fake)
      check n.notify("One", "First", timeoutMs = 5000) != 0
      for _ in 1 .. 10: Application.processMessages(50)      # over two polls' worth
      check fake.pollCalls == 0
      fake.pendingClosed.add (1'u32, 2'u32)
      var c = 'x'
      check write(p[1], addr c, 1) == 1
      for _ in 1 .. 100:
        if n.openCount == 0: break
        Application.processMessages(20)
      check n.openCount == 0 and fake.pollCalls > 0
      check not n.isPolling
      n.close()
      discard close(p[0])
      discard close(p[1])

  test "a connection that cannot be watched is asked after the last one closed too":
    let n = newNotifier("Unwatched")
    let fake = FakeBackend(isAvailable: true, fd: some(9999.cint))   # no such descriptor
    n.setBackend(fake)
    let id = n.notify("One", "First")
    fake.pendingClosed.add (id, 1'u32)
    n.poll()
    check n.openCount == 0 and n.isPolling
    n.close()
    check not n.isPolling

  test "a long notification is listened to until its own timeout":
    check listenMs(5_000) > 5_000
    check listenMs(20 * 60_000) > 20 * 60_000
    check listenMs(high(int32)) > int64(high(int32))
    check listenMs(-1) == 5 * 60_000

  test "empty appName falls back to main form caption or program name":
    let f = newForm()
    f.caption = "Demo Window"
    Application.mainForm = f
    let n = newNotifier(f)
    let fake = FakeBackend(isAvailable: true)
    n.setBackend(fake)
    discard n.notify("Hello", "World")
    check fake.lastAppName == "Demo Window"
    n.appName = "Explicit"
    discard n.notify("Hello", "Again")
    check fake.lastAppName == "Explicit"
    Application.mainForm = nil
    f.free()

  test "design mode never connects or sends":
    let f = newForm()
    let n = newNotifier(f)
    let fake = FakeBackend(isAvailable: true)
    n.setBackend(fake)
    n.prepareForDesign()
    check fake.closed
    check not n.available
    check n.notify("No", "Popup") == 0'u32
    check not n.isPolling
    check n.openCount == 0
    f.free()

  test "closing inside onClosed is safe":
    let f = newForm()
    let n = newNotifier(f)
    let fake = FakeBackend(isAvailable: true)
    n.setBackend(fake)
    var fired = false
    n.onClosed = proc(id: uint32, reason: uint32) =
      fired = true
      n.close()
    let id = n.notify("Bye", "Now")
    check id == 1'u32
    fake.pendingClosed.add (id, 3'u32)
    n.poll()
    check fired
    check not n.isPolling
    check fake.closed
    check n.notify("After", "Close") == 0'u32
    f.free()

  test "unavailable backend degrades gracefully without raising":
    let n = newNotifier("OfflineApp", "icon")
    let fake = FakeBackend(isAvailable: false)
    n.setBackend(fake)
    check not n.available
    check n.notify("Title", "Body") == 0'u32
    check not n.isPolling
    check n.openCount == 0
    n.poll()
    n.close()
    n.close()

  test "dead D-Bus session address degrades gracefully when run isolated":
    if getEnv("DBUS_SESSION_BUS_ADDRESS") == "unix:path=/nonexistent/nimvcl-test-bus":
      let n = newNotifier("OfflineApp", "icon")
      check not n.available
      check n.notify("Title", "Body") == 0'u32
      check not n.isPolling
      check n.openCount == 0
      n.poll()
      n.close()

  test "freeing owner form stops polling and closes backend":
    let f = newForm()
    let n = newNotifier(f)
    let fake = FakeBackend(isAvailable: true)
    n.setBackend(fake)
    discard n.notify("Owned", "Notif")
    check n.isPolling
    f.free()
    check fake.closed
    check not n.isPolling
    check n.openCount == 0

  test "a late callback of a replaced backend is ignored":
    let n = newNotifier("Late")
    let a = FakeBackend(isAvailable: true)
    n.setBackend(a)
    discard n.notify("a", "a")
    let late = a.onClosed
    n.setBackend(FakeBackend(isAvailable: true))
    let id = n.notify("b", "b")
    late(id, 1)
    check n.openCount == 1
    check n.isPolling
    n.close()

suite "Windows toasts":
  test "the XML of a toast":
    check toastXml("A & <B>", "", "", [], -1) ==
      "<toast launch=\"-1\"><visual><binding template=\"ToastGeneric\">" &
      "<text>A &amp; &lt;B&gt;</text></binding></visual></toast>"
    let x = toastXml("t", "a\nb\x01\xFF", "C:\\my dir\\é&.png",
                     [NotifyAction(id: "default", label: "x"), NotifyAction(id: "open", label: "O\"k"),
                      NotifyAction(id: "bare")], 0)
    check "<text>a&#10;b\xEF\xBF\xBD</text>" in x and "scenario=\"reminder\"" in x
    check "src=\"file:///C:/my%20dir/%C3%A9%26.png\"" in x
    check "content=\"O&quot;k\" arguments=\"1\"" in x and "content=\"bare\" arguments=\"2\"" in x
    check "arguments=\"0\"" notin x                       # the click on the toast itself
    check "duration=\"long\"" in toastXml("t", "", "", [], 0)
    check "duration=\"long\"" in toastXml("t", "", "", [], 20_000)
    let long = repeat("\"", 9000)
    let many = newSeqWith(9, NotifyAction(id: long, label: long))
    for body in [repeat("é", 5000), repeat("漢", 5000), long]:
      check toastXml(repeat("漢", 500), body, "C:\\i.png", many, -1).len <= 5000
    let five = newSeqWith(5, NotifyAction(id: "x", label: repeat("\"", 60)))
    check toastXml(repeat("\"", 200), repeat("\"", 800), "C:\\" & repeat("é", 400) & ".png",
                   five, -1).len <= 5000
    check fileUri("\\\\server\\my share\\i.png") == "file://server/my%20share/i.png"
    check fileUri("\\\\?\\C:\\i.png") == "file:///C:/i.png"
    check fileUri("\\\\?\\UNC\\server\\i.png") == "file://server/i.png"

when not defined(windows):
  suite "macOS notifications":
    let work = createTempDir("nimvcl_notify_", "")
    let tool = work / "osascript"
    proc script(body: string) =
      writeFile(tool, "#!/bin/sh\n" & body)
      setFilePermissions(tool, {fpUserRead, fpUserWrite, fpUserExec})

    proc wait(b: MacNotifications, done: proc(): bool): bool =
      for _ in 0 ..< 300:
        b.poll()
        if done(): return true
        sleep 10
      false

    test "the texts are arguments, not a part of the script":
      let log = work / "args.txt"
      script("printf '%s\\n' \"$@\" > " & quoteShell(log & ".new") & "; mv " & quoteShell(log & ".new") &
             " " & quoteShell(log) & "\n")
      let b = newMacNotifications(tool)
      check b.available
      var closed: seq[(uint32, uint32)] = @[]
      b.onClosed = proc(id, reason: uint32) = closed.add (id, reason)
      let id = b.notify("App", "", "-e \"quit\"", "$(boom)", [], 300, 0)
      check id == 1'u32
      check b.wait(proc(): bool = closed.len == 1) and closed == @[(1'u32, nrExpired)]
      let args = readFile(log).splitLines
      check args[0 .. 5].count("-e") == 3 and args[6 .. 9] == @["nimvcl", "-e \"quit\"", "$(boom)", "App"]
      check b.notify("App", "", "again", "", [], 300, id) == id      # replaces
      check b.notify("App", "", "more", "", [], 300, 0) == 2'u32
      check b.wait(proc(): bool = closed.len == 3)
      b.close()

    test "no process is left behind":
      when defined(linux):
        proc children(): int =
          readFile("/proc/self/task/" & $getCurrentProcessId() & "/children").splitWhitespace.len
        let before = children()
        script("sleep 0.3\n")
        let b = newMacNotifications(tool)
        var closed = 0
        b.onClosed = proc(id, reason: uint32) = inc closed
        let id = b.notify("App", "", "a", "", [], 1, 0)
        discard b.notify("App", "", "b", "", [], 1, id)
        check children() == before + 2
        check b.wait(proc(): bool = closed == 1 and children() == before)
        discard b.notify("App", "", "c", "", [], 1, 0)
        b.close()
        check children() == before

    test "a script that fails, and none at all":
      script("exit 1\n")
      let b = newMacNotifications(tool)
      var reasons: seq[uint32] = @[]
      b.onClosed = proc(id, reason: uint32) = reasons.add reason
      check b.notify("App", "", "a", "b", [], -1, 0) == 1'u32
      check b.wait(proc(): bool = reasons.len > 0) and reasons == @[nrUndefined]
      let none = newMacNotifications(work / "missing")
      check not none.available and none.notify("App", "", "a", "b", [], -1, 0) == 0'u32
      removeDir work
