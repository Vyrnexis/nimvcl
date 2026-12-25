## Unit tests for `nimvcl/platform/dbus` (D-Bus DbusNotifier backend).
## Headless-safe: does not require a running notification daemon.

import std/unittest
import nimvcl/platform/dbus

when defined(requireSessionBus):
  import std/importutils

suite "D-Bus Notifier":
  when defined(requireSessionBus):
    test "owner tracking reflects the bus subscription limit":
      privateAccess(DbusNotifier)
      let notifier = newDbusNotifier("SubscriptionTest")
      defer: notifier.close()
      check notifier.notificationsSubscribed
      check notifier.ownerTracked == (not defined(limitedSessionBus))
      check notifier.ownerTrackingActive == notifier.ownerTracked
      check notifier.callbacksActive == (not defined(limitedSessionBus))
      when defined(limitedSessionBus):
        check not signalTrusted(notifier.ownerTracked, ":1.42", ":1.42")

    test "invalid UTF-8 in a notification does not abort the process":
      let notifier = newDbusNotifier("Bad\xFFName")
      defer: notifier.close()
      discard notifier.notify("caf\xE9", "\xED\xA0\x80 \xC0\x80",
                              [NotifyAction(id: "a\xFF", label: "b\xFF")])
      check true                        # libdbus calls abort() on such text

  when defined(requireSessionBus) and defined(nimvclDbusTest):
    test "rejecting either match rule marks callbacks inactive independently":
      failMatchRule = 1
      matchAttempts = 0
      let n1 = newDbusNotifier("FailFirst")
      defer: n1.close()
      check not n1.notificationsSubscribed
      check n1.ownerTrackingActive
      check not n1.callbacksActive

      failMatchRule = 2
      matchAttempts = 0
      let n2 = newDbusNotifier("FailSecond")
      defer: n2.close()
      check n2.notificationsSubscribed
      check not n2.ownerTrackingActive
      check not n2.callbacksActive

      failMatchRule = -1
      matchAttempts = 0
      let n3 = newDbusNotifier("FailBoth")
      defer: n3.close()
      check not n3.notificationsSubscribed
      check not n3.ownerTrackingActive
      check not n3.callbacksActive

      failMatchRule = 0
      matchAttempts = 0
      let n4 = newDbusNotifier("BothOk")
      defer: n4.close()
      check n4.notificationsSubscribed
      check n4.ownerTrackingActive
      check n4.callbacksActive

  test "NotifyAction and DbusNotifier fields and callbacks":
    let act = NotifyAction(id: "open", label: "Open App")
    check act.id == "open"
    check act.label == "Open App"

    var gotActionId: uint32 = 0
    var gotActionKey = ""
    var gotClosedId: uint32 = 0
    var gotClosedReason: uint32 = 0

    let n = newDbusNotifier("TestApp", "dialog-information")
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
    when defined(requireSessionBus):
      check avail
    else:
      discard avail

  test "nil DbusNotifier operations are safe no-ops":
    var n: DbusNotifier = nil
    check n.notify("Summary", "Body") == 0'u32
    n.poll()
    n.close()

  test "closed DbusNotifier returns 0 and ignores poll":
    let n = newDbusNotifier("ClosedTest")
    n.close()
    check n.notify("Title", "Message", @[NotifyAction(id: "ok", label: "OK")],
                   timeoutMs = 1000, replacesId = 1'u32) == 0'u32
    n.poll()
    n.close()

  test "graceful degradation on unconnected DbusNotifier (no D-Bus connection)":
    let n = DbusNotifier(appName: "OfflineApp", appIcon: "icon")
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

  test "the notification owner follows NameOwnerChanged from the bus only":
    const svc = "org.freedesktop.Notifications"
    const bus = "org.freedesktop.DBus"
    # the bus announces a new owner, a departure, and a restart
    check ownerAfterChange("", bus, svc, ":1.42") == ":1.42"
    check ownerAfterChange(":1.42", bus, svc, "") == ""
    check ownerAfterChange(":1.42", bus, svc, ":1.77") == ":1.77"
    # another client cannot move the owner, nor can the bus talk about other names
    check ownerAfterChange(":1.42", ":1.99", svc, ":1.99") == ":1.42"
    check ownerAfterChange(":1.42", bus, "org.example.Other", ":1.99") == ":1.42"
    # a departed or unknown owner trusts no sender
    check not isFromOwner(":1.42", "")
    check isFromOwner(":1.77", ownerAfterChange(":1.42", bus, svc, ":1.77"))
    check not isFromOwner(":1.42", ownerAfterChange(":1.42", bus, svc, ""))

  test "signals are not trusted when the owner could not be tracked (fail closed)":
    check signalTrusted(true, ":1.42", ":1.42")
    check not signalTrusted(false, ":1.42", ":1.42")   # NameOwnerChanged subscription failed
    check not signalTrusted(true, ":1.42", "")
    check not signalTrusted(true, "", "")
    check not signalTrusted(true, ":1.99", ":1.42")
