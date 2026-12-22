## A transient target allocation failure should not disable partial paints
## indefinitely. A renderer without target support gets a bounded retry.
{.define: nimvclBackbufferTest.}
import nimvcl/platform/[events, window]

initPlatform()
let win = createPlatformWindow("retry", 200, 150, true, false, false)
backbufferFailures = 1
doAssert not win.ensureBackbuffer()
doAssert not win.hasBackbuffer
doAssert win.ensureBackbuffer()
doAssert win.hasBackbuffer
doAssert not win.ensureBackbuffer()

win.dropBackbuffer()
backbufferFailures = 10
for i in 1..20:
  doAssert not win.ensureBackbuffer()
  doAssert not win.hasBackbuffer
doAssert backbufferFailures == 8

win.dropBackbuffer()
backbufferFailures = 0
doAssert win.ensureBackbuffer()
win.destroy()
quitPlatform()
