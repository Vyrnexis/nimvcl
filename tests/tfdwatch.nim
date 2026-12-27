## Unit tests for `watchFd`, and for the components that wait with it.

import std/unittest

when defined(linux):
  import std/[monotimes, posix, times]
  import nimvcl/core/[application, fdwatch, form, timer]

  proc pump(ms: int, done: proc(): bool = nil) =
    ## Runs the loop for `ms`, or until `done`.
    let deadline = getMonoTime() + initDuration(milliseconds = ms)
    while getMonoTime() < deadline and (done == nil or not done()):
      Application.processMessages(10)

  proc newPair(): array[2, cint] =
    doAssert pipe(result) == 0
    for fd in result: doAssert fcntl(fd, F_SETFL, O_NONBLOCK) == 0

  proc put(fd: cint, text = "x") =
    doAssert write(fd, text.cstring, text.len) == text.len

  proc drain(fd: cint): int =
    var buf: array[64, char]
    while true:
      let n = read(fd, addr buf[0], buf.len)
      if n <= 0: return
      result += n

  suite "watchFd":
    setup:
      Application.init()
      var p = newPair()
    teardown:
      Application.shutdown()
      discard close(p[0])
      if p[1] >= 0: discard close(p[1])

    test "runs the handler for each arrival and stays quiet in between":
      var calls, got = 0
      let w = watchFd(p[0], proc() =
        inc calls
        got += drain(p[0]))
      require w.active
      pump(60)
      check calls == 0
      for i in 1 .. 3:
        put(p[1])
        pump(2000, proc(): bool = got == i)
        check got == i
      pump(60)
      check calls == 3
      w.stop()

    test "a handler that leaves data is called again":
      var got = 0
      let w = watchFd(p[0], proc() =
        var c: char
        if read(p[0], addr c, 1) == 1: inc got)
      put(p[1], "abc")
      pump(2000, proc(): bool = got == 3)
      check got == 3
      w.stop()

    test "works inside a modal loop its own handler started":
      var got: seq[int]
      let w = watchFd(p[0], proc() =
        got.add drain(p[0])
        if got.len == 1:
          put(p[1], "yz")
          let deadline = getMonoTime() + initDuration(seconds = 2)
          runModalLoop(proc(): bool = got.len > 1 or getMonoTime() > deadline))
      # wakes the modal loop so its deadline is looked at when this fails
      let t = newTimer(nil, interval = 50)
      t.enabled = true
      put(p[1])
      pump(3000, proc(): bool = got.len > 1)
      t.free()
      check got == @[1, 2]
      w.stop()

    test "pending input is handled without the descriptor":
      var left = 2
      let w = watchFd(p[0], (proc() = dec left), proc(): bool = left > 0)
      let started = getMonoTime()
      while left > 0 and getMonoTime() - started < initDuration(seconds = 2):
        Application.processMessages(1000)      # must not wait for the second
      check left == 0
      check getMonoTime() - started < initDuration(milliseconds = 900)
      w.stop()

    test "stop drops a report that is already on its way":
      var calls = 0
      let w = watchFd(p[0], proc() = inc calls)
      put(p[1])
      discard usleep(50_000)
      w.stop()
      w.stop()
      check not w.active
      pump(60)
      check calls == 0

    test "a hang-up is reported, what was sent is read, then the watch ends":
      var calls, got = 0
      let w = watchFd(p[0], proc() =
        inc calls
        var c: char
        if read(p[0], addr c, 1) == 1: inc got)
      put(p[1], "ab")
      discard close(p[1])
      p[1] = -1
      pump(2000, proc(): bool = not w.active)
      check not w.active
      check got == 2
      let before = calls
      pump(60)
      check calls == before

    test "watches are independent, also when a descriptor number is reused":
      var q = newPair()
      var a, b = 0
      let first = watchFd(q[0], proc() = a += drain(q[0]))
      discard close(q[0])
      discard close(q[1])
      first.stop()                              # late: after the owner closed it
      q = newPair()                             # the same numbers again
      let second = watchFd(q[0], proc() = b += drain(q[0]))
      put(q[1])
      pump(2000, proc(): bool = b > 0)
      check (a, b) == (0, 1)
      second.stop()
      discard close(q[0])
      discard close(q[1])

    test "shutdown stops the watches and a later session can watch again":
      var got = 0
      for round in 1 .. 3:
        let w = watchFd(p[0], proc() = got += drain(p[0]))
        require w.active
        put(p[1])
        pump(2000, proc(): bool = got == round)
        check got == round
        Application.shutdown()
        check not w.active
        Application.init()

    test "a watch made between two sessions is not lost":
      Application.shutdown()
      var got = 0
      let w = watchFd(p[0], proc() = got += drain(p[0]))
      put(p[1])
      discard usleep(50_000)                                 # reported while nobody listens
      Application.init()
      pump(2000, proc(): bool = got > 0)
      check got == 1
      w.stop()

    test "`pending` may stop its own watch and start another":
      var first, second: FdWatch
      first = watchFd(p[0], proc() = discard, proc(): bool =
        first.stop()
        if second == nil: second = watchFd(p[0], proc() = discard)
        false)
      pump(60)
      check not first.active and second.active
      second.stop()

    test "what cannot be watched gives nil, which is safe to use":
      check watchFd(-1, proc() = discard) == nil
      let file = open("/proc/self/exe", O_RDONLY)
      check watchFd(file, proc() = discard) == nil
      discard close(file)
      let none: FdWatch = nil
      check not none.active
      none.stop()

else:
  suite "watchFd":
    test "unsupported here":
      skip()
