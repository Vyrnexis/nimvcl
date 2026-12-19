## Unit tests for `nimvcl/platform/dbus` (D-Bus Notifier).
## Headless-safe: does not require a running notification daemon.

import std/unittest
import nimvcl/platform/dbus

suite "D-Bus Notifier":
  test "NotifyAction and Notifier fields and callbacks":
    let act = NotifyAction(id: "open", label: "Open App")
    check act.id == "open"
    check act.label == "Open App"

    var gotActionId: uint32 = 0
    var gotActionKey = ""
    var gotClosedId: uint32 = 0
    var gotClosedReason: uint32 = 0

    let n = newNotifier("TestApp", "dialog-information")
    check n != nil
    check n.appName == "TestApp"
    check n.appIcon == "dialog-information"
    check n.onAction == nil
    check n.onClosed == nil

    n.onAction = proc(id: uint32, key: string) =
      gotActionId = id
      gotActionKey = key
    n.onClosed = proc(id: uint32, reason: uint32) =
      gotClosedId = id
      gotClosedReason = reason

    # Direct callback invocation check
    n.onAction(42'u32, "open")
    n.onClosed(42'u32, 2'u32)
    check gotActionId == 42'u32
    check gotActionKey == "open"
    check gotClosedId == 42'u32
    check gotClosedReason == 2'u32

    n.poll()
    n.close()
    # Close is idempotent
    n.close()

  test "dbusAvailable returns cleanly without crashing":
    let avail = dbusAvailable()
    check avail in {false, true}

  test "nil Notifier operations are safe no-ops":
    var n: Notifier = nil
    check n.notify("Summary", "Body") == 0'u32
    n.poll()
    n.close()

  test "closed Notifier returns 0 and ignores poll":
    let n = newNotifier("ClosedTest")
    n.close()
    check n.notify("Title", "Message", @[NotifyAction(id: "ok", label: "OK")],
                   timeoutMs = 1000, replacesId = 1'u32) == 0'u32
    n.poll()
    n.close()

  test "graceful degradation on unconnected Notifier (no D-Bus connection)":
    let n = Notifier(appName: "OfflineApp", appIcon: "icon")
    check n.appName == "OfflineApp"
    check n.appIcon == "icon"
    check n.notify("Hello", "World", @[NotifyAction(id: "a", label: "A")]) == 0'u32
    n.poll()
    n.close()

  test "notification signals are trusted only from the service owner":
    check isFromOwner(":1.42", ":1.42")
    check not isFromOwner(":1.99", ":1.42")
    check not isFromOwner(":1.42", "")
    check not isFromOwner("", "")
