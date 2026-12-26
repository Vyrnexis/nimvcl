## Shutdown drains admitted posts without letting a prior SDL session leak
## events, queued work or native replies into the next one.
import std/[atomics, typedthreads, unittest]
import nimvcl/core/application
import nimvcl/platform/[events, dialogs]
import nimvcl/private/postgate

var
  entered, released, finish: Atomic[bool]
  calls: int

proc holdPost() {.thread.} =
  doAssert beginPost()
  entered.store(true)
  # The UI thread must close admission before waiting for this post.
  while beginPost(): endPost()
  released.store(true)
  endPost()

proc produce() {.thread.} =
  while not finish.load():
    pushWake()
    discard tryPushTimerEvent(99)

proc countJob(value: string) = inc calls

proc countReply(token: int, ok: bool, files: seq[string], filter = -1) {.nimcall, gcsafe.} =
  inc calls

suite "shutdown and late event producers":
  test "an admitted producer finishes before teardown":
    Application.init()
    let epoch = currentGeneration()
    var worker: Thread[void]
    createThread(worker, holdPost)
    while not entered.load(): discard
    Application.shutdown()
    check released.load()
    joinThread(worker)
    check not tryPushTimerEvent(42)
    runOnUi("stale", countJob)
    simulateForeignDialogReply(42, countReply, ["late"])
    Application.init()
    check not beginPost(epoch)
    Application.processMessages()
    drainFileDialogReplies()
    check calls == 0
    runOnUi("fresh", countJob)
    Application.processMessages()
    check calls == 1
    Application.shutdown()

  test "native replies queued before direct platform teardown expire":
    initPlatform()
    let before = calls
    simulateForeignDialogReply(43, countReply, ["prior"])
    quitPlatform()
    # Draining after quitPlatform and BEFORE reinitializing must discard it.
    drainFileDialogReplies()
    check calls == before
    initPlatform()
    drainFileDialogReplies()
    check calls == before
    # Also verify a queued reply survives neither quit nor reinit.
    simulateForeignDialogReply(44, countReply, ["prior2"])
    quitPlatform()
    initPlatform()
    drainFileDialogReplies()
    check calls == before
    simulateForeignDialogReply(45, countReply, ["new"])
    drainFileDialogReplies()
    check calls == before + 1
    quitPlatform()

  test "a live producer can race repeated SDL shutdown and restart":
    var worker: Thread[void]
    createThread(worker, produce)
    for i in 1..30:
      Application.init()
      Application.shutdown()
    finish.store(true)
    joinThread(worker)
