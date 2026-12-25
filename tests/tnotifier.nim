## Headless tests for `Notifier` component (`controls/notifier.nim`).
## Uses a fake `NotifierBackend` and a dead D-Bus address so no real desktop
## notification is ever shown.

import std/[unittest, os]
import nimvcl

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
