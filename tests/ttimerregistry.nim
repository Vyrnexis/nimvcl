## Model callback suspension at both sides of an SDL event push. Reuse the
## handle immediately to make the same interleavings independent of timing.
import std/[unittest, monotimes, times]
import nimvcl/private/timerregistry
import nimvcl/platform/[events, timers]

suite "platform timer registration":
  test "late claim and failed push cannot modify a replacement timer":
    var tag = 0
    let old = reserveTimer(101)
    bindTimer(7, old)
    check claimTick(old, tag) == post
    check tag == 101
    retireTimer(7)
    let current = reserveTimer(202)
    bindTimer(7, current)
    check claimTick(old, tag) == stopped
    check claimTick(current, tag) == post
    check tag == 202
    releaseTick(old)
    check claimTick(current, tag) == coalesced
    acknowledgeTimer(7)
    check claimTick(current, tag) == post
    retireTimer(7)

  test "failed starts and platform restart invalidate old registrations":
    var tag = 0
    let failed = reserveTimer(123)
    bindTimer(0, failed)
    check claimTick(failed, tag) == stopped
    initPlatform()
    let prior = reserveTimer(999)
    bindTimer(3, prior)
    quitPlatform()
    initPlatform()
    let next = reserveTimer(1000)
    bindTimer(3, next)
    check claimTick(prior, tag) == stopped
    check claimTick(next, tag) == post
    retireTimer(3)
    quitPlatform()

  test "real SDL callback still ticks after rapid starts and stops":
    initPlatform()
    for i in 1..500:
      let handle = startPlatformTimer(1, i)
      doAssert handle != 0
      stopPlatformTimer(handle)
    let handle = startPlatformTimer(2, 501)
    doAssert handle != 0
    var ticks = 0
    let deadline = getMonoTime() + initDuration(seconds = 3)
    while ticks < 3 and getMonoTime() < deadline:
      var ev: PlatformEvent
      if waitPlatformEvent(ev, 50) and ev.kind == ekTimer and ev.timerId == 501:
        inc ticks
        ackPlatformTimer(handle)
    check ticks == 3
    stopPlatformTimer(handle)
    quitPlatform()
