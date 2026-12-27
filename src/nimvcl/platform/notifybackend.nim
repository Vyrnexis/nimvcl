## What `Notifier` needs from a platform: D-Bus, Windows toasts, macOS, or a fake
## in a test.

type
  NotifyAction* = object
    id*: string
    label*: string

  NotifyActionCallback* = proc(notificationId: uint32, actionKey: string)
  NotifyClosedCallback* = proc(notificationId: uint32, reason: uint32)

  NotifierBackend* = ref object of RootObj
    ## Backend interface used by `Notifier`. The callbacks come from `poll`, on
    ## the UI thread. Tests may supply a fake via `setBackend`.
    onAction*: NotifyActionCallback
    onClosed*: NotifyClosedCallback

const                            # reasons of `onClosed`, as D-Bus numbers them
  nrExpired* = 1'u32
  nrDismissed* = 2'u32           ## by the user
  nrClosed* = 3'u32              ## by the program
  nrUndefined* = 4'u32

method notify*(b: NotifierBackend, appName, appIcon, summary, body: string,
               actions: openArray[NotifyAction], timeoutMs: int32,
               replacesId: uint32): uint32 {.base.} =
  0'u32

method poll*(b: NotifierBackend) {.base.} =
  discard

method pollFd*(b: NotifierBackend): cint {.base.} =
  ## A descriptor that becomes readable when `poll` has work; -1 without one.
  -1

method hasPending*(b: NotifierBackend): bool {.base.} =
  ## Input already read from `pollFd` waits for `poll`.
  false

method close*(b: NotifierBackend) {.base.} =
  discard

method available*(b: NotifierBackend): bool {.base.} =
  false
