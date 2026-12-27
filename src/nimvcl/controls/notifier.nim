## `Notifier`: a non-visual desktop notification component: D-Bus on Linux
## (`platform/dbus`), toasts on Windows (`platform/wintoast`), and plain banners
## on macOS (`platform/macnotify`).
##
## Connects lazily on the first `notify` call (never in design mode). While at
## least one notification is open, an internal `Timer` polls for `ActionInvoked`
## and `NotificationClosed` signals; the timer stops once the last open
## notification closes or expires (an upper bound handles daemons that never
## send `NotificationClosed`). When notifications are unavailable, every call
## degrades gracefully without raising.

import std/[monotimes, times, os, strutils]
import ../platform/[dbus, notifybackend]
import ../core/[component, control, timer, application, fdwatch]
when defined(windows): import ../platform/wintoast
elif defined(macosx): import ../platform/macnotify
export notifybackend, dbus.dbusAvailable

const
  PollIntervalMs = 200
  DefaultMaxOpenMs = 5 * 60 * 1000   ## without a timeout: upper bound when daemon never reports closing
  ExpiryGraceMs = 5 * 1000           ## extra window after timeoutMs before stopping poll

type
  DbusBackend = ref object of NotifierBackend
    inner: DbusNotifier

  OpenNotif = object
    id: uint32
    expiresAt: MonoTime

  Notifier* = ref object of Component
    fAppName: string
    fAppIcon: string
    fBackend: NotifierBackend
    fPoll: Timer
    fWatch: FdWatch
    fOpen: seq[OpenNotif]
    fClosed: bool
    fDesignMode: bool
    onAction*: NotifyActionCallback
    onClosed*: NotifyClosedCallback

# ------------------------------------------------------------- D-Bus backend

method notify*(b: DbusBackend, appName, appIcon, summary, body: string,
               actions: openArray[NotifyAction], timeoutMs: int32,
               replacesId: uint32): uint32 =
  if b.inner == nil:
    return 0'u32
  b.inner.appName = appName
  b.inner.appIcon = appIcon
  b.inner.notify(summary, body, actions, timeoutMs, replacesId)

method poll*(b: DbusBackend) =
  if b.inner != nil:
    b.inner.poll()

method pollFd*(b: DbusBackend): cint = b.inner.pollFd
method hasPending*(b: DbusBackend): bool = b.inner.hasPending

method close*(b: DbusBackend) =
  if b.inner != nil:
    b.inner.onAction = nil            # they hold `b`: a cycle otherwise
    b.inner.onClosed = nil
    b.inner.close()

method available*(b: DbusBackend): bool =
  b.inner != nil and b.inner.available

proc newDbusBackend(appName, appIcon: string): DbusBackend =
  result = DbusBackend(inner: newDbusNotifier(appName, appIcon))
  let backend = result
  result.inner.onAction = proc(id: uint32, actionKey: string) =
    let cb = backend.onAction
    if cb != nil: cb(id, actionKey)
  result.inner.onClosed = proc(id: uint32, reason: uint32) =
    let cb = backend.onClosed
    if cb != nil: cb(id, reason)

# ------------------------------------------------------------- helpers

proc effectiveAppName(n: Notifier): string =
  if n.fAppName.len > 0:
    return n.fAppName
  if Application.mainForm != nil and Application.mainForm.caption.len > 0:
    return Application.mainForm.caption
  if Application.appId.len > 0:
    return Application.appId
  let exe = try: splitFile(getAppFilename()).name except OSError: ""
  if exe.len > 0: exe else: "nimvcl"

proc effectiveAppId(): string =
  ## Windows keeps the user's settings under this name: letters, digits and dots.
  result = Application.appId
  if result.len == 0:
    result = "nimvcl." & (try: splitFile(getAppFilename()).name except OSError: "app")
  for c in result.mitems:
    if c notin Letters + Digits + {'.', '-', '_'}: c = '_'
  if result.len > 128: result.setLen 128

proc stopPolling(n: Notifier) =
  if n.fPoll != nil:
    n.fPoll.enabled = false

proc poll*(n: Notifier)

proc updatePolling(n: Notifier) =
  ## With a watch the timer only forgets notifications the desktop never reported
  ## as closed. Without one it asks for answers: while a notification is open, and
  ## on a connection that could be watched elsewhere for as long as it lasts, as
  ## a notification kept in the desktop's history can still be clicked.
  let connected = n.fBackend != nil and not n.fClosed and not n.fDesignMode
  if not connected or (n.fOpen.len == 0 and
      (n.fWatch.active or n.fBackend.pollFd < 0)):
    n.stopPolling()
    return
  var ms = PollIntervalMs
  if n.fWatch.active:
    var next = n.fOpen[0].expiresAt
    for item in n.fOpen: next = min(next, item.expiresAt)
    ms = int(max((next - getMonoTime()).inMilliseconds + 1, 1))
  if n.fPoll == nil:
    let self = n
    n.fPoll = newTimer(nil, ms)
    n.fPoll.onTimer = proc(sender: Timer) =
      self.poll()
  n.fPoll.interval = ms
  n.fPoll.enabled = true

proc pruneExpired(n: Notifier) =
  let now = getMonoTime()
  var i = 0
  while i < n.fOpen.len:
    if now >= n.fOpen[i].expiresAt:
      n.fOpen.delete(i)
    else:
      inc i
  n.updatePolling()

proc removeOpen(n: Notifier, id: uint32) =
  for i in countdown(n.fOpen.high, 0):
    if n.fOpen[i].id == id:
      n.fOpen.delete(i)
  n.updatePolling()

proc wireBackend(n: Notifier, b: NotifierBackend) =
  let self = n
  b.onAction = proc(id: uint32, actionKey: string) =
    if self.fClosed or self.fBackend != b: return      # late, from a replaced backend
    let cb = self.onAction
    if cb != nil: cb(id, actionKey)
  b.onClosed = proc(id: uint32, reason: uint32) =
    if self.fClosed or self.fBackend != b: return
    self.removeOpen(id)
    let cb = self.onClosed
    if cb != nil: cb(id, reason)

func listenMs(timeoutMs: int32): int64 =
  ## How long to wait for an answer to a notification.
  if timeoutMs > 0: int64(timeoutMs) + ExpiryGraceMs else: DefaultMaxOpenMs

proc trackOpen(n: Notifier, id: uint32, timeoutMs: int32) =
  let exp = getMonoTime() + initDuration(milliseconds = listenMs(timeoutMs))
  var replaced = false
  for item in n.fOpen.mitems:
    if item.id == id:
      item.expiresAt = exp
      replaced = true
      break
  if not replaced:
    n.fOpen.add OpenNotif(id: id, expiresAt: exp)
  n.updatePolling()

proc watchBackend(n: Notifier) =
  ## Handles answers as they arrive, also to a notification no longer
  ## tracked: the desktop may keep it in its history.
  if n.fWatch.active: return
  let self = n
  n.fWatch = watchFd(n.fBackend.pollFd,
    proc() =
      self.poll()
      if self.fBackend == nil or self.fBackend.pollFd < 0:
        self.fWatch.stop()
        self.updatePolling(),
    proc(): bool = self.fBackend != nil and self.fBackend.hasPending)

proc ensureBackend(n: Notifier): bool =
  if n.fBackend != nil:
    n.watchBackend()
    return true
  if n.fClosed or n.fDesignMode:
    return false
  let b: NotifierBackend =
    when defined(windows): newWinToasts(effectiveAppId())
    elif defined(macosx): newMacNotifications()
    else: newDbusBackend(n.effectiveAppName, n.fAppIcon)
  n.wireBackend(b)
  n.fBackend = b
  n.watchBackend()
  true

# ------------------------------------------------------------- public API

func appName*(n: Notifier): string =
  if n == nil: "" else: n.fAppName

proc `appName=`*(n: Notifier, value: string) =
  if n == nil: return
  n.fAppName = value

func appIcon*(n: Notifier): string =
  if n == nil: "" else: n.fAppIcon

proc `appIcon=`*(n: Notifier, value: string) =
  if n == nil: return
  n.fAppIcon = value

func isPolling*(n: Notifier): bool =
  ## True while the internal timer is active (usually: a notification is open).
  n != nil and n.fPoll != nil and n.fPoll.enabled

func openCount*(n: Notifier): int =
  ## Number of currently tracked open notifications.
  if n == nil: 0 else: n.fOpen.len

proc available*(n: Notifier): bool =
  ## True when desktop notifications can be sent. Does not keep a connection
  ## open if called before the first `notify`.
  if n == nil or n.fDesignMode or n.fClosed:
    return false
  if n.fBackend != nil:
    return n.fBackend.available
  when defined(windows): winToastsAvailable()
  elif defined(macosx): newMacNotifications().available
  else: dbusAvailable()

proc setBackend*(n: Notifier, backend: NotifierBackend) =
  ## Replaces the notification backend (primarily for tests). Closing any
  ## previous backend detaches its callbacks cleanly.
  if n == nil: return
  n.fWatch.stop()
  if n.fBackend != nil:
    n.fBackend.onAction = nil
    n.fBackend.onClosed = nil
    n.fBackend.close()
  n.fOpen.setLen(0)
  n.stopPolling()
  n.fBackend = backend
  if backend != nil and not n.fClosed:
    n.wireBackend(backend)

proc notify*(n: Notifier, summary, body: string,
             actions: openArray[NotifyAction] = @[],
             timeoutMs: int32 = -1, replacesId: uint32 = 0): uint32 =
  ## Sends a desktop notification and returns its id, or `0` if unavailable,
  ## closed, in design mode, or if sending fails. Connects lazily on the first
  ## call and starts internal polling while the notification remains open.
  if n == nil or n.fClosed or n.fDesignMode:
    return 0'u32
  if not n.ensureBackend():
    return 0'u32
  let id = n.fBackend.notify(n.effectiveAppName, n.fAppIcon, summary, body,
                             actions, timeoutMs, replacesId)
  if id != 0'u32:
    n.trackOpen(id, timeoutMs)
  id

proc poll*(n: Notifier) =
  ## Dispatches pending `ActionInvoked` and `NotificationClosed` signals and
  ## stops the internal timer once no notifications remain open. Usually called
  ## automatically by the internal timer.
  if n == nil or n.fClosed or n.fDesignMode:
    return
  GC_ref(n)
  defer: GC_unref(n)
  let b = n.fBackend
  if b != nil:
    GC_ref(b)                    # a callback may close `n`, which drops it
    defer: GC_unref(b)
    b.poll()
  n.pruneExpired()

proc close*(n: Notifier) =
  ## Closes the underlying backend connection and stops polling. Idempotent.
  if n == nil: return
  n.fClosed = true
  n.fOpen.setLen(0)
  n.stopPolling()
  n.fWatch.stop()
  if n.fBackend != nil:
    let b = n.fBackend
    b.onAction = nil
    b.onClosed = nil
    n.fBackend = nil
    b.close()

# ------------------------------------------------------------- lifecycle

method releaseResources*(n: Notifier) =
  n.close()
  if n.fPoll != nil:
    n.fPoll.free()
    n.fPoll = nil
  procCall releaseResources(Component(n))

method prepareForDesign*(n: Notifier) =
  n.fDesignMode = true
  n.fOpen.setLen(0)
  n.stopPolling()
  n.fWatch.stop()
  if n.fBackend != nil:
    let b = n.fBackend
    b.onAction = nil
    b.onClosed = nil
    n.fBackend = nil
    b.close()
  procCall prepareForDesign(Component(n))

proc initNotifier*(n: Notifier, owner: Component = nil) =
  ## Initialises a `Notifier` component without opening a connection.
  n.initComponent(owner)
  n.fAppName = ""
  n.fAppIcon = ""
  n.fOpen = @[]

proc newNotifier*(owner: Component): Notifier {.discardable.} =
  ## Creates a `Notifier` component owned by `owner`. Connects lazily on the
  ## first `notify`.
  new result
  result.initNotifier(owner)

proc newNotifier*(appName: string, appIcon = ""): Notifier {.discardable.} =
  ## Creates a standalone `Notifier` component with the given `appName` and
  ## optional `appIcon`. Connects lazily on the first `notify`.
  new result
  result.initNotifier(nil)
  result.fAppName = appName
  result.fAppIcon = appIcon
