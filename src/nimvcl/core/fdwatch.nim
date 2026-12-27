## `watchFd`: runs a handler on the UI thread when a file descriptor can be read,
## so a socket or D-Bus connection needs no polling timer (Linux).
##
## One background thread waits for all watched descriptors. It never reads them
## and never runs a handler: it only tells the UI thread which one is ready. Each
## descriptor then stays quiet until the loop is about to wait again, so a handler
## is not asked twice for the same data, and one that opens a modal dialog is
## still called for new data inside it.
##
## ```nim
## let watch = watchFd(fd, proc() = readEverything(fd))
## if watch == nil: ...          # not supported here: use a `Timer`
## watch.stop()                  # before closing `fd`
## ```
##
## UI thread only. `Application.shutdown` stops every watch.

import std/tables
import ./application

type
  FdWatch* = ref object
    fd: cint                    ## our own duplicate: its number cannot be reused under us
    id: uint64
    fired: bool                 ## reported, and not armed again yet
    onReady: proc()
    pending: proc(): bool

func active*(w: FdWatch): bool =
  ## False for nil, after `stop`, after the other side hung up and after
  ## `Application.shutdown`.
  w != nil and w.fd >= 0

when defined(linux) and compileOption("threads"):
  import std/[epoll, posix]

  const
    LoopHookId = "nimvcl.fdwatch"
    StopId = 0'u64
    ReadyEvents = EPOLLIN or EPOLLONESHOT

  type Ready = tuple[id: uint64, hungUp: bool]

  var
    watches: OrderedTable[uint64, FdWatch]
    lastId = StopId
    epollFd = -1.cint
    stopFd = -1.cint            ## an eventfd that ends the thread
    watcher: Thread[cint]
    hooked = false

  proc eventfd(initial: cuint, flags: cint): cint
    {.importc, header: "<sys/eventfd.h>".}
  proc ioctlInt(fd: cint, request: culong, value: ptr cint): cint
    {.importc: "ioctl", header: "<sys/ioctl.h>".}
  let FIONREAD {.importc, header: "<sys/ioctl.h>".}: culong

  proc control(op: cint, fd: cint, id: uint64, events: uint32): bool =
    var ev = EpollEvent(events: events, data: EpollData(u64: id))
    epoll_ctl(epollFd, op, fd, addr ev) == 0

  proc stop*(w: FdWatch) =
    ## Ends the watch. Call it before closing the descriptor. Idempotent.
    if not w.active: return
    discard control(EPOLL_CTL_DEL, w.fd, w.id, 0)
    discard close(w.fd)
    w.fd = -1
    watches.del w.id
    w.onReady = nil             # they usually hold the owner of `w`: a cycle otherwise
    w.pending = nil

  proc run(w: FdWatch) =
    let h = w.onReady           # a copy: the handler may stop the watch
    if h != nil: h()

  proc onFdReady(r: Ready) {.nimcall.} =
    let w = watches.getOrDefault(r.id)
    if w == nil: return         # stopped meanwhile
    w.fired = true
    try: w.run()
    finally:
      # A closed connection is readable for ever. Once all it sent is read, stop,
      # so an owner that missed the end does not keep the loop spinning.
      if r.hungUp and w.active:
        var left: cint = 0
        if ioctlInt(w.fd, FIONREAD, addr left) != 0 or left <= 0: w.stop()

  proc watchLoop(epfd: cint) {.thread.} =
    var events = default(array[16, EpollEvent])
    while true:
      let n = epoll_wait(epfd, addr events[0], cint(events.len), -1)
      if n < 0:
        if errno == EINTR: continue
        return
      for i in 0 ..< n:
        let id = events[i].data.u64
        if id == StopId: return
        let r: Ready = (id, (events[i].events and uint32(EPOLLHUP or EPOLLERR)) != 0)
        runOnUi(r, onFdReady)

  proc snapshot(): seq[FdWatch] =
    ## The callbacks may start and stop watches, so never call one from `watches`.
    result = @[]
    for w in watches.values: result.add w

  proc beforeWait(timeoutMs: int): int =
    ## Right before the loop blocks: what was reported has been handled by now.
    result = timeoutMs
    for w in snapshot():
      if w.fired and w.active:
        w.fired = false
        discard control(EPOLL_CTL_MOD, w.fd, w.id, uint32(ReadyEvents))
      if w.pending != nil and w.pending(): result = 0

  proc runPending() =
    for w in snapshot():
      if w.pending != nil and w.pending(): w.run()

  proc closeAll() =
    for fd in [addr epollFd, addr stopFd]:
      if fd[] >= 0: discard close(fd[])
      fd[] = -1

  proc stopThread() =
    if epollFd < 0: return
    var one = 1'u64
    discard write(stopFd, addr one, sizeof(one))
    joinThread(watcher)
    closeAll()

  proc stopAllWatches() {.nimcall.} =
    for w in snapshot(): w.stop()
    Application.removeLoopHook(LoopHookId)
    stopThread()

  proc startThread(): bool =
    if epollFd >= 0: return true
    epollFd = epoll_create1(EPOLL_CLOEXEC)
    stopFd = eventfd(0, EPOLL_CLOEXEC)
    result = epollFd >= 0 and stopFd >= 0 and
      control(EPOLL_CTL_ADD, stopFd, StopId, uint32(EPOLLIN))
    if result:
      try: createThread(watcher, watchLoop, epollFd)
      except ResourceExhaustedError: result = false
    if not result: closeAll()
    elif not hooked:
      hooked = true
      addShutdownHook(stopAllWatches)

  proc watchFd*(fd: cint, onReady: proc(), pending: proc(): bool = nil): FdWatch =
    ## Calls `onReady` whenever `fd` has something to read, until `stop`. The
    ## handler must read all there is, or it is called again at once. nil when
    ## `fd` cannot be watched (a regular file, a full system, another platform).
    ##
    ## `pending` is for a library that reads ahead: it says whether input already
    ## taken from `fd` still waits, which the system cannot see. It is asked in
    ## every round of the loop, so it must be cheap, and `onReady` must clear it.
    if fd < 0 or not startThread(): return nil
    let own = fcntl(fd, F_DUPFD_CLOEXEC, 0)
    if own < 0: return nil
    inc lastId
    if not control(EPOLL_CTL_ADD, own, lastId, uint32(EPOLLONESHOT)):
      discard close(own)
      return nil
    # `fired`: input is asked for only when the loop first waits, as a report made
    # before `Application.init` would be dropped.
    result = FdWatch(fd: own, id: lastId, fired: true, onReady: onReady, pending: pending)
    watches[lastId] = result
    Application.addLoopHook(LoopHookId, LoopHook(maxWait: beforeWait, tick: runPending))
else:
  proc stop*(w: FdWatch) = discard
    ## Ends the watch.

  proc watchFd*(fd: cint, onReady: proc(), pending: proc(): bool = nil): FdWatch =
    ## Always nil here: use a `Timer`.
    nil
