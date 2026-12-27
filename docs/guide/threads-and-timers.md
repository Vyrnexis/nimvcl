# Threads and timers

All UI work happens on one thread, the one that calls `Application.run`. Never
touch a control from another thread. Use `Timer` for periodic work and
`runOnUi` / `Application.queue` to send results back from workers.

## Timer

`Timer` (Delphi `TTimer`) calls `onTimer` on the UI thread. It is a
component, not a control.

```nim
var seconds = 0
let clock = newLabel(form, "0", 16, 16)

let tick = newTimer(form, 1000)           # owner, interval in ms
tick.onTimer = proc(sender: Timer) =
  inc seconds
  clock.caption = $seconds
tick.enabled = true                       # starts the timer
```

A new timer is disabled. Set `enabled = true` to start it and `false` to stop it.
`interval` can change while it runs. An enabled timer stays alive through the
registry, so set `enabled = false` (or call `free`) when you are done with it;
freeing the control that owns a timer stops it. Ticks are not queued up: a
handler slower than the interval misses ticks rather than being called back to
back.

Behind the scenes the SDL timer thread queues a tick with `tryPushTimerEvent(id)`
(`nimvcl/platform/events`), which is safe from any thread and returns false when
the event could not be queued; the timer then retries on its next period instead of
going silent.

See [Timer](../components/timer.md).

## Run code on the UI thread

`runOnUi` is the safe way to report from a worker thread. It moves `data` to the
UI thread and calls a plain top-level proc there.

```nim
import std/os
import nimvcl

var status: Label                          # created on the UI thread

proc showResult(msg: string) =             # runs on the UI thread
  status.caption = msg

proc work() {.thread.} =
  sleep(1500)                              # the long job
  runOnUi("Done!", showResult)

let form = newForm()
status = newLabel(form, "Working...", 16, 16)

var worker: Thread[void]
createThread(worker, work)
Application.run(form)
```

Rules:

* The handler must be a top-level proc (no captured variables).
* The data must be an owned value: string, seq, an object of those.
  For ref graphs wrap them with `isolate(x)` and use `Application.queue`.
* Order is kept per sending thread.

## Shutdown and restart

Stop or join your workers before shutting down the application. Once shutdown
starts, NimVCL stops accepting posts and waits for in-flight SDL event pushes
before it clears queued work. Jobs submitted during shutdown or before the
next initialization are discarded. A native dialog reply from an older
session cannot complete a new request. A worker still running after restart
can submit new jobs, so cancel it at the source if its results are obsolete.

## Application.queue

`Application.queue` is the general form (Delphi `TThread.Queue`). It is the
only thread-safe entry point of the library.

| Call | Use |
|---|---|
| `queue(data, handler)` | `handler(data)` runs on the UI thread; `handler` is `proc(data: T) {.nimcall.}` |
| `queue(isolate(x), handler)` | Same for ref graphs |
| `queue(handler)` | A plain `proc() {.nimcall.}` with no data |
| `queue(p: QueuedProc)` | A closure; see the caveat below |

From a worker thread you need `{.cast(gcsafe).}` around `Application.queue`,
because `Application` is a global. `runOnUi` has that built in, so prefer it.

Closure caveat: with ORC, a closure whose environment is shared by two threads
corrupts the cycle collector. Build the closure in a small helper proc and pass
the result straight in:

```nim
proc job(v: int): QueuedProc =
  result = proc() = echo v
Application.queue(job(42))
```

## Asyncdispatch integration

For programs using `std/asyncdispatch` (async sockets, `sleepAsync`, HTTP
clients), import the optional `nimvcl/asyncloop` module. It is not imported by
`nimvcl` or `nimvcl/prelude`.

```nim
import std/asyncdispatch
import nimvcl
import nimvcl/asyncloop

let form = newForm(nil, 320, 120)
let status = newLabel(form, "Loading...", 16, 16)

proc fetchSomething(target: Label) {.async.} =
  await sleepAsync(200)                    # or a socket, an HTTP request...
  target.caption = "Loaded"                # runs on the UI thread

Application.useAsyncDispatch()
spawnAsync(fetchSomething(status))
Application.run(form)
```

* `Application.useAsyncDispatch()` runs async operations on the UI thread inside
  `Application.run`, modal dialogs (`showModal` / `runModalLoop`), and
  `Application.processMessages`.
* `Application.stopAsyncDispatch()` removes the hook and cleanly stops the
  watcher thread. Calling `useAsyncDispatch()` again restarts it.
* `spawnAsync(fut)` behaves like `asyncCheck`, but routes any failure to
  `Application`'s normal error path (`onException` / `reraiseErrors` /
  `showError`).
* On Linux, macOS and BSD, a lightweight watcher thread blocks in `poll()` on
  the dispatcher's selector file descriptor and wakes the UI thread with
  `runOnUi`, so open silent sockets do not spin. Pending timers and callbacks
  limit the loop's wait time directly. On Windows (IOCP), the loop wakes roughly
  every 15 ms while `hasPendingOperations()` is true.

## Watch a file descriptor

`watchFd(fd, onReady)` runs `onReady` on the UI thread when a socket, pipe or
D-Bus connection can be read, so it needs no polling timer (Linux). It returns
nil where that is not supported or `fd` cannot be watched; use a `Timer` there.

```nim
let watch = watchFd(fd, proc() = readEverything(fd))
# ...
watch.stop()                 # before closing fd
```

The handler should read all it can without blocking; it is called again while
data is left. Pass `pending`, a `proc(): bool`, when a library reads ahead into its
own queue, as libdbus does: the loop does not sleep while it returns true. A
watch ends by itself after the other side hangs up and the data is read, and
`Application.shutdown` stops every watch. Call it only on the UI thread.

## Idle work

`Application.onIdle` runs after each batch of events, and
`Application.addIdleHook(id, hook)` adds named hooks. Both run on the UI
thread, only when events happened. `Application.addLoopHook(id, hook)`
connects another event source: the `maxWait` of a `LoopHook` limits how long the loop
may sleep, and its `tick` runs after each wait. For a long job on the UI thread, call
`Application.processMessages()` now and then. Prefer a worker thread.

[Back to the index](../README.md)
