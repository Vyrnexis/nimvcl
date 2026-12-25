## Headless tests for `nimvcl/asyncloop` (`std/asyncdispatch` integration).

import std/[unittest, asyncdispatch, asyncnet, strutils, monotimes, times]
import nimvcl
import nimvcl/asyncloop

proc pumpUntil(cond: proc(): bool, timeoutMs = 2000) =
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while not cond() and getMonoTime() < deadline:
    Application.processMessages(50)

suite "asyncloop":
  setup:
    Application.init()
    Application.useAsyncDispatch()

  teardown:
    Application.stopAsyncDispatch()
    Application.onException = nil
    Application.onIdle = nil
    Application.shutdown()

  test "sleepAsync runs on the UI thread":
    var done = false
    proc sleeper() {.async.} =
      await sleepAsync(40)
      done = true
    spawnAsync(sleeper())
    pumpUntil(proc(): bool = done, 1500)
    check done

  test "spawnAsync routes errors to Application.onException":
    var gotMsg = ""
    Application.onException = proc(e: ref Exception) =
      gotMsg = e.msg
    proc boom() {.async.} =
      await sleepAsync(10)
      raise newException(IOError, "async boom")
    spawnAsync(boom())
    pumpUntil(proc(): bool = gotMsg.len > 0, 1500)
    check gotMsg == "async boom"

  test "an error is reported once, also when onException raises it again":
    var reports = 0
    Application.onException = proc(e: ref Exception) =
      inc reports
      raise e
    proc boom() {.async.} = raise newException(IOError, "async boom")
    spawnAsync(boom())
    var raised = 0
    for _ in 1 .. 4:
      try: Application.processMessages(10)
      except IOError: inc raised
    check reports == 1 and raised == 1

  test "local TCP echo on 127.0.0.1":
    var reply = ""
    var serverDone = false
    let server = newAsyncSocket()
    server.setSockOpt(OptReuseAddr, true)
    server.bindAddr(Port(0), "127.0.0.1")
    server.listen()
    let (_, port) = server.getLocalAddr()

    proc runServer() {.async.} =
      let client = await server.accept()
      let line = await client.recvLine()
      await client.send(line & "\r\n")
      client.close()
      server.close()
      serverDone = true

    proc runClient() {.async.} =
      let sock = newAsyncSocket()
      await sock.connect("127.0.0.1", port)
      await sock.send("hello-echo\r\n")
      reply = await sock.recvLine()
      sock.close()

    spawnAsync(runServer())
    spawnAsync(runClient())
    pumpUntil(proc(): bool = reply.len > 0 and serverDone, 2000)
    check reply == "hello-echo"
    check serverDone

  test "re-entrancy: async proc opening modal loop lets nested async finish":
    var innerDone = false
    var outerDone = false

    proc inner() {.async.} =
      await sleepAsync(30)
      innerDone = true

    proc outer() {.async.} =
      await sleepAsync(10)
      spawnAsync(inner())
      runModalLoop(proc(): bool = innerDone)
      outerDone = true

    spawnAsync(outer())
    pumpUntil(proc(): bool = outerDone, 2000)
    check innerDone
    check outerDone

  test "idle loop with an open silent socket wakes only rarely":
    let server = newAsyncSocket()
    server.setSockOpt(OptReuseAddr, true)
    server.bindAddr(Port(0), "127.0.0.1")
    server.listen()
    let (_, port) = server.getLocalAddr()

    var accepted: AsyncSocket = nil
    var connected = false
    var readDone = false

    proc acceptOne() {.async.} =
      accepted = await server.accept()

    proc connectSilent() {.async.} =
      let sock = newAsyncSocket()
      await sock.connect("127.0.0.1", port)
      connected = true
      # Wait on the silent socket (will be closed when test finishes)
      discard await sock.recv(16)
      sock.close()
      readDone = true

    spawnAsync(acceptOne())
    spawnAsync(connectSilent())
    pumpUntil(proc(): bool = connected and accepted != nil, 1500)
    check connected and accepted != nil

    # Pump with a long timeout (200 ms) while socket stays silent
    var wakes = 0
    let start = getMonoTime()
    while getMonoTime() - start < initDuration(milliseconds = 200):
      Application.processMessages(200)
      inc wakes
    when defined(windows): check wakes <= 20     # it looks every 15 ms there
    else: check wakes <= 3

    # Clean up the silent socket
    if accepted != nil:
      accepted.close()
    server.close()
    pumpUntil(proc(): bool = readDone, 1000)
    check readDone

  test "I/O begun in an idle handler wakes a loop that waits long":
    let server = newAsyncSocket()
    server.setSockOpt(OptReuseAddr, true)
    server.bindAddr(Port(0), "127.0.0.1")
    server.listen()
    let (_, port) = server.getLocalAddr()
    var began = false
    var accepted = false
    proc serve() {.async.} =
      let c = await server.accept()
      accepted = true
      c.close()
    proc visit() {.async.} =
      let sock = newAsyncSocket()
      await sock.connect("127.0.0.1", port)
      sock.close()
    Application.onIdle = proc() =
      if not began:
        began = true
        spawnAsync(serve())
        spawnAsync(visit())
    Application.processMessages(0)
    check began
    let start = getMonoTime()
    while not accepted and getMonoTime() - start < initDuration(seconds = 4):
      Application.processMessages(4000)
    check accepted
    check getMonoTime() - start < initDuration(seconds = 2)
    server.close()

  test "stopAsyncDispatch followed by useAsyncDispatch works again":
    check Application.isAsyncDispatchActive
    Application.stopAsyncDispatch()
    check not Application.isAsyncDispatchActive
    Application.useAsyncDispatch()
    check Application.isAsyncDispatchActive

    var done = false
    proc again() {.async.} =
      await sleepAsync(25)
      done = true
    spawnAsync(again())
    pumpUntil(proc(): bool = done, 1500)
    check done

  test "a ValueError of a callback is reported, and so is a failing wait hook":
    var errors: seq[string] = @[]
    let was = Application.reraiseErrors
    Application.reraiseErrors = false
    Application.onException = proc(e: ref Exception) = errors.add e.msg
    callSoon(proc() {.gcsafe.} = raise newException(ValueError, "oops"))
    Application.processMessages(0)
    Application.addLoopHook("bad", LoopHook(maxWait: proc(t: int): int =
      raise newException(IOError, "wait")))
    Application.processMessages(0)
    Application.removeLoopHook("bad")
    Application.onException = nil
    Application.reraiseErrors = was
    check errors.len == 2
    check errors[0].startsWith("oops")
    check errors[1] == "wait"

  test "a new dispatcher is watched, and a timer of 30 days does not overflow":
    proc late() {.async.} = await sleepAsync(5)
    spawnAsync(late())
    pumpUntil(proc(): bool = not hasPendingOperations(), 1500)
    let old = getGlobalDispatcher()
    let ev0 = newAsyncEvent()
    ev0.addEvent(proc(fd: AsyncFD): bool {.gcsafe.} = true)
    Application.processMessages(0)              # arms the watcher on the old one
    setGlobalDispatcher(newDispatcher())
    discard sleepAsync(2_592_000_000.int)
    let ev = newAsyncEvent()
    var got = false
    ev.addEvent(proc(fd: AsyncFD): bool {.gcsafe.} =
      got = true
      true)
    Application.processMessages(0)
    ev.trigger()
    let start = getMonoTime()
    while not got and getMonoTime() - start < initDuration(seconds = 4):
      Application.processMessages(-1)
    check got
    check getMonoTime() - start < initDuration(seconds = 2)
    ev.close()
    setGlobalDispatcher(old)
    ev0.trigger()
    Application.processMessages(50)
    ev0.close()
