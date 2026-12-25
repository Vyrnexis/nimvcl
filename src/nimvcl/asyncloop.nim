## Optional `std/asyncdispatch` integration for nimvcl's event loop.
##
## This module is **not** imported by `nimvcl` or `nimvcl/prelude`. Import it
## explicitly when an application uses `asyncdispatch` (sockets, `sleepAsync`,
## HTTP clients, etc.):
##
## ```nim
## import nimvcl
## import nimvcl/asyncloop
##
## Application.useAsyncDispatch()
## spawnAsync(myAsyncProc())
## Application.run(form)
## ```
##
## On Linux, macOS and BSD a lightweight watcher thread blocks with `poll()` on
## the dispatcher's selector file descriptor (no GC-managed memory is shared)
## and wakes the UI thread via `runOnUi` only when I/O becomes ready. Idle
## sockets consume virtually zero CPU. Pending timers and callbacks limit the
## event loop's wait time directly from the dispatcher's `timers` and
## `callbacks` fields. On Windows (IOCP) the loop wakes roughly every 15 ms
## while `hasPendingOperations()` is true.

import std/[asyncdispatch, selectors, deques, heapqueue, monotimes, times, importutils]
import ./core/application

const
  UsePosixWatcher = defined(linux) or defined(macosx) or defined(freebsd) or
                    defined(openbsd) or defined(netbsd) or defined(dragonfly)
  LoopHookId = "nimvcl.asyncloop"
  WindowsPollMs = 15

when UsePosixWatcher:
  import std/posix

  type
    WatcherArgs = object
      selFd: cint
      cmdR: cint

  var
    watcherThread: Thread[WatcherArgs]
    watcherRunning = false
    watcherSelFd: cint = -1
    cmdR: cint = -1
    cmdW: cint = -1
    watcherArmed = false

var
  asyncEnabled = false
  shutdownRegistered = false

proc selectorFd(): cint =
  when UsePosixWatcher:
    privateAccess(PDispatcher)
    let d = getGlobalDispatcher()
    if d == nil:
      return -1.cint
    cint(d.selector.getFd)
  else:
    -1.cint

proc drainOnce()

when UsePosixWatcher:
  proc onSelectorReady() {.nimcall.} =
    watcherArmed = false
    if asyncEnabled:
      drainOnce()

  proc writeCmd(ch: char) =
    if cmdW < 0: return
    var b = ch
    discard posix.write(cmdW, addr b, 1)

  proc watcherProc(args: WatcherArgs) {.thread.} =
    var armed = false
    var quit = false
    var buf: array[16, char]
    while not quit:
      var fds: array[2, TPollfd]
      var nfds: Tnfds = 1
      fds[0] = TPollfd(fd: args.cmdR, events: POLLIN, revents: 0)
      if armed and args.selFd >= 0:
        fds[1] = TPollfd(fd: args.selFd, events: POLLIN, revents: 0)
        nfds = 2
      let rc = posix.poll(addr fds[0], nfds, -1.cint)
      if rc <= 0:
        continue
      if (fds[0].revents and (POLLIN or POLLHUP or POLLERR or POLLNVAL)) != 0:
        let n = posix.read(args.cmdR, addr buf[0], buf.len)
        if n < 0 and errno == EINTR: continue
        if n <= 0:
          quit = true
          break
        for i in 0 ..< n:
          case buf[i]
          of 'A': armed = true
          of 'Q': quit = true
          else: discard
        if quit:
          break
      if nfds == 2 and armed and
         (fds[1].revents and (POLLIN or POLLERR or POLLHUP or POLLNVAL)) != 0:
        armed = false
        runOnUi(onSelectorReady)

  proc stopWatcher() =
    if watcherRunning:
      writeCmd('Q')
      joinThread(watcherThread)
      watcherRunning = false
    if cmdR >= 0:
      discard posix.close(cmdR)
      cmdR = -1
    if cmdW >= 0:
      discard posix.close(cmdW)
      cmdW = -1
    watcherSelFd = -1
    watcherArmed = false

  proc ensureWatcher() =
    let sfd = selectorFd()
    if sfd < 0:
      stopWatcher()
      return
    if watcherRunning and watcherSelFd == sfd:
      return
    stopWatcher()
    var pfd: array[2, cint]
    if posix.pipe(pfd) != 0:
      return
    cmdR = pfd[0]
    cmdW = pfd[1]
    watcherSelFd = sfd
    watcherArmed = false
    createThread(watcherThread, watcherProc, WatcherArgs(selFd: sfd, cmdR: cmdR))
    watcherRunning = true          # the next `stopWatcher` closes the pipe if it raised

  proc armWatcher() =
    if not asyncEnabled or (watcherArmed and watcherSelFd == selectorFd()):
      return
    if not hasPendingOperations():
      return
    ensureWatcher()
    if watcherRunning:
      watcherArmed = true
      writeCmd('A')
else:
  proc stopWatcher() = discard
  proc armWatcher() = discard

proc asyncMaxWait(timeoutMs: int): int =
  result = timeoutMs
  if not asyncEnabled:
    return
  let d = getGlobalDispatcher()
  if d == nil:
    return
  armWatcher()                    # a timer or an idle handler may have begun something
  if d.callbacks.len > 0:
    return 0
  if d.timers.len > 0:
    let diff = d.timers[0].finishAt - getMonoTime()
    let us = diff.inMicroseconds
    # SDL takes 32 bits; a longer timer just waits again
    let ms = if us <= 0: 0 else: int(min((us + 999) div 1000, int64(high(int32))))
    if result < 0 or ms < result:
      result = ms
  when not UsePosixWatcher:
    if hasPendingOperations():
      if result < 0 or WindowsPollMs < result:
        result = WindowsPollMs

proc drainOnce() =
  if not asyncEnabled:
    return
  if not hasPendingOperations():
    return
  defer:
    if asyncEnabled and hasPendingOperations():
      armWatcher()
  asyncdispatch.poll(0)            # the event loop reports what it raises

proc asyncTick() =
  drainOnce()

proc onAppShutdown() {.nimcall.} =
  asyncEnabled = false
  stopWatcher()
  Application.removeLoopHook(LoopHookId)

proc useAsyncDispatch*(a: TApplication) =
  ## Enables `std/asyncdispatch` integration inside `Application.run`, modal
  ## dialogs (`showModal` / `runModalLoop`) and `processMessages`.
  ## Safe to call repeatedly or again after `stopAsyncDispatch`.
  if not shutdownRegistered:
    shutdownRegistered = true
    addShutdownHook(onAppShutdown)
  asyncEnabled = true
  a.addLoopHook(LoopHookId, LoopHook(maxWait: asyncMaxWait, tick: asyncTick))
  when UsePosixWatcher:
    ensureWatcher()
    if hasPendingOperations():
      armWatcher()

proc stopAsyncDispatch*(a: TApplication) =
  ## Disables `std/asyncdispatch` integration and cleanly stops the watcher
  ## thread (if running).
  asyncEnabled = false
  a.removeLoopHook(LoopHookId)
  stopWatcher()

proc isAsyncDispatchActive*(a: TApplication): bool =
  ## True while `asyncdispatch` is hooked into the event loop.
  asyncEnabled

proc spawnAsync*[T](fut: Future[T]) =
  ## Like `asyncCheck`, but forwards any failure to `Application`'s normal
  ## error path (`onException` / `reraiseErrors` / `showError`), from the event
  ## loop.
  if fut == nil:
    return
  fut.addCallback(proc() {.gcsafe.} =
    if fut.failed:
      let err = fut.error
      if err != nil:
        # raised by a job of its own, so the event loop reports it, once: `poll`
        # must not run the event loop of an error box
        {.cast(gcsafe).}:
          Application.queue(proc() = raise err))
