## `Application`: the global event loop, form registry and cross-thread queue.
##
## Loop (`run`): paint dirty forms, block in `waitEvent` (zero CPU while
## idle), dispatch it, drain the rest of the queue with `pollEvent`, run
## queued procs, `onIdle`, repeat. `showModal` runs the same loop nested.
##
## `queue` is the only thread-safe entry point (like TThread.Queue): work runs
## later on the UI thread, in the order it was queued by each thread. Prefer the
## two overloads that cannot be misused:
##
## ```nim
## proc show(msg: string) = echo msg          # a plain top-level proc
## # in any worker thread:
## runOnUi("done", show)                      # data is moved to the UI thread
## ```
##
## `runOnUi` is the gcsafe free-proc form of the two `queue` overloads below;
## use it from workers so no `{.cast(gcsafe).}` is needed.
##
## * `queue(a, data, handler)`: `data` is moved into a heap box and handed to
##   `handler(data)` on the UI thread. `handler` is a `{.nimcall.}` proc, so it
##   has no captured environment to share between threads. Give it an owned
##   value (string, seq, object of those) or an `Isolated[T]` (`isolate(x)`) for
##   ref graphs. Do not pass refs that the worker keeps using.
## * `queue(a, handler)`: the same without data.
##
## The closure overload `queue(a, p: QueuedProc)` is only for closures that
## are created by a helper proc and passed straight in (see below), and for
## calls made on the UI thread itself.
##
## ORC caveat for closures: an environment that is reference-counted on two
## threads corrupts the cycle collector's per-thread root table. A closure
## literal written inside a worker proc shares its environment with that proc's
## frame, which is exactly that case. So build the closure in a small helper
## that returns it, and pass the result straight to `queue` (taken by move):
##
## ```nim
## proc job(v: int): QueuedProc = result = proc() = show(v)
## Application.queue(job(42))
## ```

import std/syncio
import std/[locks, isolation, deques, monotimes, times, os]
from sdl3 import setHint, HINT_APP_ID

when not (defined(gcOrc) or defined(gcArc) or defined(gcAtomicArc)):
  {.error: "nimvcl: runOnUi and the file dialog callbacks hand values to the UI thread by moving them; they are only safe with --mm:orc, --mm:arc or --mm:atomicArc.".}
import ../graphics/[geometry, image]
import ../platform/[events, cursors, sdlutil, clipboard]
from ../platform/window import id, keyboardFocusId
import ./theme, ./control, ./form, ./timer, ./input, ./popup, ./dragdrop
import ../private/postgate
export popup, dragdrop
export clipboard.ClipboardContent, clipboard.ClipboardFormat

type
  LoopHook* = object
    ## Optional generic hook into the event loop (`pump`).
    maxWait*: proc(timeoutMs: int): int
      ## Limits how long `pump` may block (-1 = forever). Return a non-negative
      ## millisecond value to wake sooner, or `timeoutMs` unchanged.
    tick*: proc()
      ## Runs on the UI thread after waiting for events and running queued jobs.

  TApplication* = ref object
    terminated: bool
    fAppId: string
    stayAliveWhenHidden*: bool            ## keep `run` alive when all forms are hidden until `terminate`
    onActivate*, onDeactivate*: proc()
      ## One of the application's windows got the keyboard focus / none has it
      ## any more. Moving between its own windows fires neither.
    fActive: bool
    onIdle*: proc()                       ## after each batch of events, before blocking
    onException*: proc(e: ref Exception)
      ## Replaces what happens to an exception that leaves a handler, a queued
      ## job, layout or paint. Without it the error is written to stderr and
      ## shown with `showError`, and the loop goes on.
    reraiseErrors*: bool
      ## Lets every such exception, Defects too, out of the loop, which ends it.
      ## For tests: a failed assertion in a handler then fails the test. On from
      ## the start with `-d:nimvclReraiseErrors`. `onException` goes first.
    onShowError*: proc(message, details: string)
      ## Replaces the message box of `showError`, also without a display.
    showingError: bool                    ## one box at a time
    shuttingDown: bool                    ## errors are only logged
    lastError: string                     ## the last unhandled one that was shown ...
    lastErrorAt: MonoTime                 ## ... and when it was last raised
    idleFailed: bool                      ## `onIdle` raised the last time it ran
    onClipboardChange*: proc(text: string)
      ## the clipboard text changed (set here or by another app). Gets the new
      ## non-empty text, only when it differs from the last text seen. The
      ## clipboard is read only on SDL's clipboard-update event, when a window
      ## gains focus (some platforms, e.g. Wayland, do not report other apps'
      ## copies while unfocused) and after `Application.clipboard = ...`; never
      ## per frame, and nothing but the last string is kept. Nothing is read
      ## while no handler is set, so the first check after installing one
      ## reports whatever is on the clipboard then (once, if non-empty).
    lastClipboard: string
    idleHooks: seq[tuple[id: string, hook: proc(), failed: bool]]
    loopHooks: seq[tuple[id: string, hook: LoopHook]]

  EventObserver* = proc(f: Form, pe: PlatformEvent)
    ## Sees every event after it was routed. `f` is the form it belongs to (the
    ## owner for popup windows), nil for events of no form. Used by hints and
    ## menus; must not raise.

  QueuedProc* = proc() {.closure.}

  Job = object
    ## One queued unit of work: a closure, a plain proc, or boxed data plus the
    ## typed trampoline that unboxes it and calls the handler.
    closure: QueuedProc
    plain: proc() {.nimcall.}
    run: proc(box, handler: pointer) {.nimcall.}
    box, handler: pointer
    drop: proc(box: pointer) {.nimcall.}   ## frees `box` without running the handler

var
  Application* = TApplication(            ## the singleton
    reraiseErrors: defined(nimvclReraiseErrors))
  uiThread = getThreadId()
  queueLock: Lock
  queued: Deque[Job]
  observers: seq[EventObserver]
  notifying = 0                 ## `notify` calls in progress
  queuedHooks: seq[proc() {.nimcall.}]
  shutdownHooks: seq[proc() {.nimcall.}]
  pendingQuit = false           ## a quit request arrived while a modal state was active (or within one batch of events)
  quitAsking = false            ## the main form's close query of a quit request is running

initLock(queueLock)

proc init*(a: TApplication) =
  ## Initialises SDL, SDL_ttf and the user event types and clears a pending
  ## `terminate` (idempotent otherwise; `Form` and `Timer` also initialise SDL
  ## on demand).
  initPlatform()
  uiThread = getThreadId()
  a.shuttingDown = false
  a.terminated = false
  a.fActive = false
  # jobs queued before this could not wake the loop
  var waiting = false
  {.cast(gcsafe).}:
    withLock queueLock: waiting = queued.len > 0
  if waiting: pushWake()

proc forms*(a: TApplication): seq[Form] = openForms()
proc mainForm*(a: TApplication): Form = form.mainForm()
proc `mainForm=`*(a: TApplication, f: Form) = setMainForm(f)
proc activeForm*(a: TApplication): Form = form.activeForm()
proc terminated*(a: TApplication): bool = a.terminated

proc terminate*(a: TApplication) =
  ## Ends `run` (and any modal loop) after the current event.
  a.terminated = true
  pushWake()

# ------------------------------------------------------------- theme etc.

proc theme*(a: TApplication): Theme = currentTheme()
proc `theme=`*(a: TApplication, t: Theme) =
  ## Switches the global theme and repaints every form.
  setTheme(t)
  for f in openForms():
    f.relayoutAll()
    f.invalidate()

proc forceScale*(a: TApplication): float32 = forcedScale()
proc `forceScale=`*(a: TApplication, s: float32) =
  ## Forces the display scale (headless testing; 0 = real density). Affects
  ## windows created afterwards; open windows are re-synced (their logical size
  ## is kept, the window and the render scale follow).
  setForcedScale(s)

proc userZoom*(a: TApplication): float32 = form.userZoom()
proc `userZoom=`*(a: TApplication, z: float32) =
  ## Application zoom on top of the display scale (clamped to 0.5 .. 3; <= 0
  ## = 1). Open windows keep their logical size; window and render scale follow.
  setUserZoom(z)

proc clipboard*(a: TApplication): string = getClipboard()

proc checkClipboard(a: TApplication) =
  ## Reads the clipboard and fires `onClipboardChange` if the text is new.
  let h = a.onClipboardChange
  if h == nil: return
  let t = getClipboard()
  if t.len == 0 or t == a.lastClipboard: return
  a.lastClipboard = t
  h(t)

proc `clipboard=`*(a: TApplication, text: string) =
  ## Sets the clipboard text; `onClipboardChange` fires right away if it is new
  ## (even where SDL does not echo the app's own copies).
  if setClipboard(text): a.checkClipboard()

proc clipboardHas*(a: TApplication, format: ClipboardFormat): bool = clipboardHas(format)
  ## Whether the clipboard holds text, a picture, HTML or files. Cheap: reads nothing.

proc setClipboard*(a: TApplication, content: ClipboardContent) =
  ## Puts the same thing on the clipboard in several forms, so each program takes
  ## what it can use: `ClipboardContent(text: "Hi", html: "<b>Hi</b>")`.
  if setClipboardContent(content): a.checkClipboard()

proc clipboardImage*(a: TApplication): Image = getClipboardImage()
  ## The picture on the clipboard, or nil.
proc `clipboardImage=`*(a: TApplication, img: Image) =
  a.setClipboard(ClipboardContent(image: img))

proc clipboardHtml*(a: TApplication): string = getClipboardHtml()
  ## Formatted text as HTML, or "". `Application.clipboard` is the plain text.
  ## It comes from another program: treat it as untrusted.

proc clipboardFiles*(a: TApplication): seq[string] = getClipboardFiles()
  ## Paths of the files copied in a file manager.
proc `clipboardFiles=`*(a: TApplication, paths: seq[string]) =
  ## A file manager can then paste copies of the files.
  a.setClipboard(ClipboardContent(files: paths))

proc primarySelection*(a: TApplication): string =
  ## Primary selection text (Linux/BSD only; "" elsewhere).
  getPrimarySelection()

proc `primarySelection=`*(a: TApplication, text: string) =
  ## Sets the primary selection text (Linux/BSD only; no-op elsewhere).
  discard setPrimarySelection(text)

proc cursor*(a: TApplication): Cursor = forcedCursor()
proc `cursor=`*(a: TApplication, v: Cursor) =
  ## The mouse cursor for the whole application (VCL `Screen.Cursor`), whatever
  ## control is under the mouse; `crDefault` gives it back to the controls. For
  ## a wait cursor see `withWaitCursor`.
  forceCursor(v)

template withWaitCursor*(a: TApplication, body: untyped) =
  ## Shows the wait cursor everywhere while `body` runs, also when it raises.
  let before = a.cursor
  a.cursor = crWait
  try: body
  finally: a.cursor = before

proc openUrl*(a: TApplication, url: string): bool {.discardable.} =
  ## Opens a web address, `mailto:` link or other URL in the user's default
  ## application. False when that is known to have failed. The system decides
  ## what the URL starts, so check addresses that come from somebody else.
  url.len > 0 and openUrlImpl(url)

proc openFile*(a: TApplication, path: string): bool {.discardable.} =
  ## Opens a file or folder in its default application, like a double click in
  ## the file manager. False when it does not exist or could not be opened.
  if path.len == 0 or not (fileExists(path) or dirExists(path)): return false
  openUrlImpl(fileUrl(absolutePath(path)))

proc appId*(a: TApplication): string = a.fAppId
proc `appId=`*(a: TApplication, v: string) =
  ## Sets the application ID hint (`SDL_APP_ID`) for Wayland/X11 desktop integration.
  a.fAppId = v
  discard setHint(HINT_APP_ID, v.cstring)

# ---------------------------------------------------------------- queueing

proc push(j: sink Job) =
  if not beginPost(allowBeforeInit = true):
    {.cast(gcsafe).}:
      if j.drop != nil: j.drop(j.box)
    return
  defer: endPost()
  {.cast(gcsafe).}:
    withLock queueLock:
      queued.addLast j
  pushWake()

proc queue*(a: TApplication, p: sink QueuedProc) =
  ## Runs `p` on the UI thread later. Safe to call from any thread; wakes the
  ## loop. Work submitted during shutdown is discarded until the next init.
  ## Only for closures created via helper procs (see the module comment)
  ## or called on the UI thread; from workers prefer the `data, handler` form.
  push Job(closure: move(p))

proc queue*(a: TApplication, handler: proc() {.nimcall.}) =
  ## Runs the plain proc `handler` on the UI thread later. Thread-safe.
  push Job(plain: handler)

proc trampoline[T](box, handler: pointer) {.nimcall.} =
  let b = cast[ptr T](box)
  let h = cast[proc(data: T) {.nimcall.}](handler)
  var data = move b[]
  `=destroy`(b[])
  deallocShared(box)
  h(data)

proc dropBox[T](box: pointer) {.nimcall.} =
  let b = cast[ptr T](box)
  `=destroy`(b[])
  deallocShared(box)

proc runOnUi*(handler: proc() {.nimcall.}) {.gcsafe.} =
  ## Same as `Application.queue(handler)`, callable from worker threads
  ## without `{.cast(gcsafe).}` (it does not touch the `Application` global).
  push Job(plain: handler)

proc runOnUi*[T](data: sink T, handler: proc(data: T) {.nimcall.}) {.gcsafe.} =
  ## Same as `Application.queue(data, handler)`, callable from worker threads
  ## without `{.cast(gcsafe).}`.
  let box = cast[ptr T](allocShared0(sizeof(T)))
  box[] = move data
  push Job(run: trampoline[T], box: box, handler: cast[pointer](handler),
           drop: dropBox[T])

proc queue*[T](a: TApplication, data: sink T, handler: proc(data: T) {.nimcall.}) =
  ## Moves `data` to the UI thread and calls `handler(data)` there. Thread-safe.
  ## `data` must own what it references (see the module comment); `handler`
  ## cannot capture anything, so nothing else is shared between the threads.
  runOnUi(move data, handler)

proc queue*[T](a: TApplication, data: sink Isolated[T],
               handler: proc(data: T) {.nimcall.}) =
  ## Like the plain `data` overload for an isolated ref graph.
  a.queue(extract(data), handler)

# ------------------------------------------------------------------ errors

proc logError(text: string) =
  try: stderr.writeLine "nimvcl: " & text
  except IOError: discard                # no console (a Windows GUI program)

proc releaseInput() =
  ## Closes the popups and ends every press and drag: the message box takes the
  ## mouse and the keyboard, so their end would never arrive.
  try:
    closeAllPopups(nil)
    for f in openForms(): f.ui.cancelInteraction()
  except Exception as e:                 # a handler of the state being left
    logError "while showing an error: " & $e.name & ": " & e.msg

type ErrorText = tuple[message, details: string]

proc showError*(a: TApplication, message: string, details = "") =
  ## Shows an error to the user and returns when the box is closed. The way to
  ## report an error that a handler has caught:
  ##
  ## ```nim
  ## try: saveFile(path)
  ## except IOError as e: Application.showError("The file was not saved.", e.msg)
  ## ```
  ##
  ## It is the system's own simple box, which works even when the application's
  ## forms do not. One is shown at a time: an error raised meanwhile, during
  ## `shutdown` or without a display is written to stderr. From another thread
  ## the box is shown later, on the UI thread, and the call returns at once.
  if getThreadId() != uiThread:
    runOnUi((message, details), proc(t: ErrorText) =
      Application.showError(t.message, t.details))
    return
  let text = if details.len > 0: message & "\n\n" & details else: message
  if a.showingError or a.shuttingDown or (a.onShowError == nil and not hasDisplay()):
    logError text
    return
  a.showingError = true
  defer: a.showingError = false
  releaseInput()
  if a.onShowError != nil:
    try: a.onShowError(message, details)
    except Exception as e:               # showing that one would fail the same way
      if a.reraiseErrors: raise
      logError text & "\nonShowError: " & $e.name & ": " & e.msg
    return
  let f = form.activeForm()
  let owner = if f != nil: f else: form.mainForm()
  let m = form.mainForm()
  let title = if m != nil and m.caption.len > 0: m.caption else: "Error"
  if not errorBox(title, text, if owner != nil and owner.hasWindow: owner.win.window else: nil):
    logError text

proc isRepeat(a: TApplication, what: string): bool =
  ## The error just shown, raised again without a second's pause: a timer that
  ## always fails must not fill the screen with boxes the user cannot get past.
  let now = getMonoTime()
  result = what == a.lastError and now - a.lastErrorAt < initDuration(seconds = 1)
  a.lastError = what
  a.lastErrorAt = now

proc handleError(a: TApplication, e: ref Exception, again = false) =
  ## An exception nobody caught. The loop goes on, so one bug in a handler does
  ## not close the application and lose the user's work. `again`: the same place
  ## failed the last time too and will keep failing (a paint, an idle handler),
  ## so the user has seen it.
  let h = a.onException
  if h != nil:
    h(e)
    return
  if a.reraiseErrors: raise e
  if again: return
  let what = $e.name & ": " & e.msg
  logError "unhandled " & what & "\n" & e.getStackTrace()
  if a.isRepeat(what): return
  if a.shuttingDown or a.showingError: return      # logged above
  if e of CatchableError:
    a.showError(if e.msg.len > 0: e.msg else: $e.name)
  else:
    a.showError("The program has an internal error.",
                what & "\n\nSave your work and restart the program.")
  a.lastErrorAt = getMonoTime()                    # counts from when the box closed

proc reportError*(a: TApplication, e: ref Exception) =
  ## Routes an exception caught outside a normal UI callback through
  ## `Application`'s standard error path (`onException` / `reraiseErrors` /
  ## `showError`).
  if e != nil:
    a.handleError(e)

proc reraiseDefects*(a: TApplication): bool {.deprecated: "use reraiseErrors".} =
  a.reraiseErrors
proc `reraiseDefects=`*(a: TApplication, v: bool) {.deprecated: "use reraiseErrors".} =
  a.reraiseErrors = v

proc addQueuedHook*(hook: proc() {.nimcall.}) =
  ## Registers a UI-thread drain callback run on every `runQueued` tick (e.g.
  ## foreign-thread replies marshalled through C memory + `pushWake`).
  queuedHooks.add hook

proc runQueued(a: TApplication) =
  ## Runs the jobs queued when it starts, one at a time: a job is taken off the
  ## queue just before it runs, so a job that opens a modal dialog (whose loop
  ## runs the queue again) does not hold back the jobs behind it. A job that
  ## raises goes to `handleError` and the others still run; when `handleError`
  ## re-raises, the jobs not run yet stay queued for the next round.
  for h in queuedHooks:
    try: h()
    except Exception as e: a.handleError(e)
  var count = 0
  {.cast(gcsafe).}:
    withLock queueLock:
      count = queued.len
  try:
    for _ in 0 ..< count:
      var j: Job
      var got = false
      {.cast(gcsafe).}:
        withLock queueLock:
          if queued.len > 0:
            j = queued.popFirst()
            got = true
      if not got: break
      try:
        if j.run != nil: j.run(j.box, j.handler)
        elif j.plain != nil: j.plain()
        elif j.closure != nil: j.closure()
      except Exception as e: a.handleError(e)
  finally:
    var more = false
    {.cast(gcsafe).}:
      withLock queueLock:
        more = queued.len > 0
    if more: pushWake()

proc dropQueued() =
  ## Discards the queued jobs, freeing the data boxed for the UI thread.
  var batch: Deque[Job]
  {.cast(gcsafe).}:
    withLock queueLock:
      swap(batch, queued)
  for j in batch:
    if j.box != nil and j.drop != nil: j.drop(j.box)

# ---------------------------------------------------------------- dispatch

proc addEventObserver*(a: TApplication, o: EventObserver) =
  ## Registers a function that is called after each dispatched window event.
  observers.add o

proc removeEventObserver*(a: TApplication, o: EventObserver) =
  ## Unregisters an observer added with `addEventObserver` (the same proc value);
  ## no effect when it is not registered. An observer may remove itself.
  let i = observers.find(o)
  if i < 0: return
  if notifying > 0: observers[i] = nil       # compacted when the notification ends
  else: observers.delete i

proc notify(f: Form, pe: PlatformEvent) =
  if f != nil:                   # Alt state, also for keys that went to a popup
    case pe.kind
    of ekKeyDown:
      if pe.key == keyLAlt or pe.key == keyRAlt: f.ui.setAlt(true)
    of ekKeyUp:
      if pe.key == keyLAlt or pe.key == keyRAlt: f.ui.setAlt(false)
    of ekWindowFocusLost: f.ui.setAlt(false)
    else: discard
  inc notifying
  try:
    for i in 0 ..< observers.len:       # (an observer added meanwhile waits for the next event)
      let o = observers[i]
      if o != nil: o(f, pe)
  finally:
    dec notifying
    if notifying == 0:
      for i in countdown(observers.high, 0):
        if observers[i] == nil: observers.delete i

proc requestQuit(a: TApplication) =
  # one request at a time: more requests that arrive while the close query is
  # running (a signal during its dialog) are the same request and are dropped
  quitAsking = true
  defer:
    quitAsking = false
    pendingQuit = false
  let m = mainForm()
  if m != nil and m.visible and m.acceptsInput:
    # Closes like the close box, so onCloseQuery can still veto and onClose can
    # save, but a hide that stayAliveWhenHidden would keep running still ends the app.
    let prevStay = a.stayAliveWhenHidden
    a.stayAliveWhenHidden = false
    try: m.close()
    finally:
      if not a.terminated:
        a.stayAliveWhenHidden = prevStay
  else:
    # A tray app may have hidden its main form while documents remain open.
    for f in openForms():
      if f.visible: f.close()
    for f in openForms():
      if f.visible: return
    a.terminate()

proc dispatch*(a: TApplication, pe: PlatformEvent) =
  ## Routes one translated event to its form (the loop's single entry point).
  case pe.kind
  of ekNone, ekWake: discard
  of ekQuit:                    # SIGINT/SIGTERM: quit cleanly, never just hide to the tray
    # While a modal form or native dialog blocks input the request is deferred
    # until the outermost modal state unwinds; then the main form's vetoable
    # close query runs (once), so unsaved work is never dropped silently.
    if quitAsking: discard
    elif modalActive(): pendingQuit = true
    else: a.requestQuit()
  of ekTimer: discard dispatchTimer(pe.timerId)
  of ekClipboardUpdate: a.checkClipboard()
  of ekRenderReset, ekRenderDeviceReset, ekRenderDeviceLost:
    # windowId 0: every window. Tooltips and windows behind a modal form ignore
    # input but must still repaint, so this goes around the popup routing.
    for f in openForms():
      if f.win != nil and pe.windowId in [0'u32, f.win.id]: discard f.ui.handle(pe)
    for p in openPopups():
      if p.ui.win != nil and pe.windowId in [0'u32, p.ui.win.id]: discard p.ui.handle(pe)
  else:
    if pe.kind == ekWindowFocusGained: a.checkClipboard()
    let po = popupOwnerOf(pe.windowId)
    if handlePopupEvent(pe):
      notify(if po != nil: po else: findForm(pe.windowId), pe)
      return
    let f = findForm(pe.windowId)
    if f == nil: return
    defer: notify(f, pe)
    case pe.kind
    of ekWindowClose:
      if f.acceptsInput: f.close()
    of ekWindowFocusGained: f.windowActivated(true)
    of ekWindowFocusLost:
      f.windowActivated(false)
    of ekMouseMove, ekMouseDown, ekMouseUp, ekMouseWheel, ekKeyDown, ekKeyUp,
       ekTextInput, ekTextEditing, ekWindowMouseLeave:
      if f.acceptsInput: discard f.ui.handle(pe)
      elif pe.kind == ekWindowMouseLeave: discard f.ui.handle(pe)
    of ekWindowResized, ekWindowPixelSize, ekWindowScale:
      f.handleScaleChange()
    of ekWindowMoved: f.recordNormalBounds()
    of ekWindowFullScreenOn: f.handleFullScreen(true)
    of ekWindowFullScreenOff: f.handleFullScreen(false)
    of ekDropBegin:
      if f.acceptsInput: f.handleDropBegin()
    of ekDropFile:
      if f.acceptsInput: f.handleDropFile(pe.text, pointF(pe.x, pe.y))
    of ekDropText:
      if f.acceptsInput: f.handleDropText(pe.text, pointF(pe.x, pe.y))
    of ekDropComplete:
      if f.acceptsInput: f.handleDropComplete()
    else: discard f.ui.handle(pe)

proc dispatchEvent*(a: TApplication, ev: var Event) =
  ## Translates and dispatches a raw SDL event; the same path the loop uses.
  a.dispatch(translate(ev))

proc paintForms*(a: TApplication) =
  ## Paints the dirty forms and popups. A failure in layout or paint is handled
  ## like one in an event handler. A failed paint is tried again each round, so
  ## without `onException` it is reported once per window, until a paint succeeds.
  template guarded(root: UiRoot, body: untyped) =
    try: body
    except Exception as e:
      let again = root.paintFailed
      root.paintFailed = true
      a.handleError(e, again)
  for f in openForms():
    guarded(f.ui): discard f.paintIfDirty()
  for p in openPopups():
    guarded(p.ui): discard p.paintIfDirty()

proc safeDispatch(a: TApplication, pe: PlatformEvent) =
  if pe.kind == ekQuit:
    # the loop collects quit requests: however many arrive in one batch (or
    # while a modal state is active), one close query runs once the batch is done
    if not quitAsking: pendingQuit = true
    return
  try: a.dispatch(pe)
  except Exception as e: a.handleError(e)

proc addIdleHook*(a: TApplication, id: string, hook: proc()) =
  ## Registers `hook` to run, like `onIdle`, after each batch of events (once per
  ## wake-up of the loop, never continuously). Same `id` replaces. Used by
  ## actions (`onUpdate`).
  for h in a.idleHooks.mitems:
    if h.id == id:
      h.hook = hook
      return
  a.idleHooks.add (id, hook, false)

proc removeIdleHook*(a: TApplication, id: string) =
  for i in 0 ..< a.idleHooks.len:
    if a.idleHooks[i].id == id:
      a.idleHooks.delete(i)
      return

proc addLoopHook*(a: TApplication, id: string, hook: LoopHook) =
  ## Registers a generic event-loop hook (wait-timeout limit and post-wait
  ## tick). Runs in `run`, modal loops and `processMessages`. Same `id` replaces.
  for h in a.loopHooks.mitems:
    if h.id == id:
      h.hook = hook
      return
  a.loopHooks.add (id, hook)

proc removeLoopHook*(a: TApplication, id: string) =
  ## Unregisters a loop hook added with `addLoopHook`.
  for i in 0 ..< a.loopHooks.len:
    if a.loopHooks[i].id == id:
      a.loopHooks.delete(i)
      return

proc effectiveWaitMs(a: TApplication, timeoutMs: int): int =
  result = timeoutMs
  let hooks = a.loopHooks
  for h in hooks:
    if h.hook.maxWait != nil:
      var lim = -1
      try: lim = h.hook.maxWait(result)
      except Exception as e: a.handleError(e)
      if lim >= 0 and (result < 0 or lim < result):
        result = lim

proc runLoopTicks(a: TApplication) =
  let hooks = a.loopHooks
  for h in hooks:
    if h.hook.tick != nil:
      try: h.hook.tick()
      except Exception as e: a.handleError(e)

proc runIdleHooks(a: TApplication) =
  let hooks = a.idleHooks           # a copy: a hook may change the list
  for h in hooks:
    var still = false                 # an earlier hook may have removed it
    for cur in a.idleHooks:
      if cur.id == h.id: still = true
    if not still: continue
    var failure: ref Exception = nil
    try: h.hook()
    except Exception as e: failure = e
    for cur in a.idleHooks.mitems:
      if cur.id == h.id: cur.failed = failure != nil
    if failure != nil: a.handleError(failure, again = h.failed)

proc runPendingQuit(a: TApplication): bool =
  ## Runs the deferred quit request, once, when no modal state is active.
  ## True when it ran.
  if pendingQuit and not modalActive() and not quitAsking:
    # a quit that is already queued is the same request: drain the pending
    # events without blocking (quits coalesce into the one request) so a veto
    # of this close query is not followed by a second one for the queued quit
    var pe: PlatformEvent
    while pollPlatformEvent(pe): a.safeDispatch(pe)
    if modalActive() or quitAsking: return   # an event started a modal state: stay deferred
    pendingQuit = false
    result = true
    try: a.requestQuit()
    except Exception as e: a.handleError(e)

func active*(a: TApplication): bool = a.fActive
  ## One of the application's windows has the keyboard focus.

proc trackActivation(a: TApplication) =
  ## After a whole batch of events: going from one window to another is a lost
  ## and a gained focus. A popup window can have the focus instead of a form.
  let now = a.activeForm != nil or keyboardFocusId() != 0
  if now == a.fActive: return
  a.fActive = now
  let h = if now: a.onActivate else: a.onDeactivate
  if h != nil:
    try: h()
    except Exception as e: a.handleError(e)

proc pump(a: TApplication, timeoutMs: int) =
  ## Waits up to `timeoutMs` (-1 = forever) for one event, drains the pending
  ## ones, runs queued procs, loop hooks and the idle hook.
  # a quit request that was left over (it arrived in a modal state that has
  # unwound since, say from an idle hook) must not wait for another event
  if a.runPendingQuit(): return     # the loop re-checks whether the app is over
  let waitMs = a.effectiveWaitMs(timeoutMs)
  if waitMs != 0 and openForms().len == 0: ensureWakeWindow()
  var pe: PlatformEvent
  if waitPlatformEvent(pe, waitMs):
    a.safeDispatch(pe)
    while pollPlatformEvent(pe): a.safeDispatch(pe)
  a.trackActivation()
  a.runQueued()
  a.runLoopTicks()
  discard a.runPendingQuit()
  let idle = a.onIdle           # a copy: the handler may change `onIdle`
  if idle == nil: a.idleFailed = false
  else:
    try:
      idle()
      a.idleFailed = false
    except Exception as e:
      let again = a.idleFailed
      a.idleFailed = true
      a.handleError(e, again)
  a.runIdleHooks()

proc processMessages*(a: TApplication, timeoutMs = 0) =
  ## Handles pending events and queued procs, then paints dirty forms. Waits up
  ## to `timeoutMs` for the first event (0 = do not wait).
  a.pump(timeoutMs)
  a.paintForms()

# ------------------------------------------------------------ run / modal

proc addShutdownHook*(hook: proc() {.nimcall.}) =
  ## Registers a module-level cleanup that `Application.shutdown` runs (after
  ## the forms are freed). For state that must not outlive one init/shutdown
  ## cycle, such as the pending native dialog replies.
  shutdownHooks.add hook

proc shutdown*(a: TApplication) =
  ## Frees every form (renderer-bound resources first), stops timers, quits
  ## SDL_ttf and SDL. A later `init` starts them again. An exception from a
  ## handler (`onExit`, `onClosed`) does not stop it: the first one goes to
  ## `onException`, or to stderr, after everything is released.
  a.shuttingDown = true
  defer: a.shuttingDown = false      # a form shown later starts SDL without `init`
  var failed: ref Exception = nil
  template guarded(body: untyped) =
    try: body
    except Exception as e:
      if failed == nil: failed = e
  closePosts()
  stopAllTimers()
  guarded: closeAllPopups(nil)
  for f in shutdownOrder():
    guarded: f.freeWindow()
  freeCursors()
  setMainForm(nil)
  resetModalState()
  pendingQuit = false
  dropQueued()
  for h in shutdownHooks:
    guarded: h()
  quitPlatform()
  if failed != nil: a.handleError(failed)

proc run*(a: TApplication, mainForm: Form = nil) =
  ## Shows `mainForm` (if given) and runs the loop until `terminate` or the
  ## main form closes; then shuts down.
  a.init()
  a.terminated = false
  try:
    if mainForm != nil:
      setMainForm(mainForm)
      mainForm.show()
    a.runIdleHooks()                  # initial action state before the first frame
    while not a.terminated and (a.stayAliveWhenHidden or openForms().len > 0):
      a.paintForms()
      a.pump(-1)
  finally:
    a.shutdown()

proc modalLoop(f: Form) =
  let a = Application
  while f.visible and not a.terminated:
    if f.modalResult != mrNone:
      try: f.close()
      except Exception as e:
        # Failed validation vetoes this attempt. Never retry it on every tick.
        if f.visible: f.modalResult = mrNone
        a.handleError(e)
      continue
    a.paintForms()
    a.pump(-1)
  if a.terminated and f.visible:
    f.modalResult = mrCancel

modalLoopProc = modalLoop
terminateProc = proc() = Application.terminate()
stayAliveProc = proc(): bool = Application.stayAliveWhenHidden


proc runModalLoop*(until: proc(): bool) =
  ## Runs a nested event loop (painting, dispatching, queued procs) until
  ## `until()` returns true or the application terminates. Input of every form
  ## is gated meanwhile (`beginModalState`); popups close. Errors in handlers
  ## are handled as in the main loop, which goes on: tests that drive dialogs
  ## should set `Application.reraiseErrors = true`. Use it to wait for
  ## something that has no form of its own, such as a native file dialog.
  ## `until` is checked after every batch of events; something must wake the
  ## loop (an event or `runOnUi`/`queue`) when it becomes true.
  let a = Application
  beginModalState()
  try:
    while not until() and not a.terminated:
      a.paintForms()
      a.pump(-1)
  finally:
    endModalState()
