## Native file dialogs (SDL3 `SDL_ShowOpenFileDialog` & co.).
##
## SDL shows these asynchronously and calls back on a thread of its choosing
## (often not the UI thread). The native callback queues C-heap storage for
## the UI thread to convert and deliver. The completion node is reserved
## before the dialog opens, so allocation failure cannot strand a request.
##
## `showFileDialogImpl` is the injection point: tests replace it with a fake
## that calls `done` from another thread. It is called on the UI thread.
##
## `ok` is false when the user cancelled or SDL reported an error (`files`
## then empty). Paths are UTF-8, one entry per selection.

when not (defined(gcOrc) or defined(gcArc) or defined(gcAtomicArc)):
  {.error: "nimvcl: runOnUi and the file dialog callbacks hand values to the UI thread by moving them; they are only safe with --mm:orc, --mm:arc or --mm:atomicArc.".}

import std/[atomics, syncio]
import sdl3
import ./[events, window]
import ../private/postgate

type
  FileDialogKind* = enum fdkOpen, fdkSave, fdkFolder

  FileDialogRequest* = object
    kind*: FileDialogKind
    title*: string
    initialDir*: string          ## starting folder (or file) path, may be ""
    filters*: seq[(string, string)]  ## (name, "ext1;ext2") like ("Images", "png;jpg")
    multiSelect*: bool
    parent*: PlatformWindow      ## may be nil

  FileDialogDone* = proc(token: int, ok: bool, files: seq[string],
                         filter = -1) {.nimcall, gcsafe.}
    ## `filter`: index of the file type the user had selected, -1 when unknown.

  FileDialogImpl* = proc(req: FileDialogRequest, token: int,
                         done: FileDialogDone)

  CallbackBox = object
    ## Lives on the C heap (`c_calloc`/`c_free`): SDL invokes `sdlCallback` on
    ## a foreign OS thread (e.g. `SDL_Windows_ShowFileDialog` on Windows) whose
    ## Nim thread-local allocator is not initialised, so the callback must not
    ## touch Nim's allocator, strings, seqs, or exceptions.
    generation: uint64
    token: int
    done: FileDialogDone
    title: cstring
    location: cstring
    filters: ptr UncheckedArray[DialogFileFilter]
    nfilters: int

    # The callback reuses this allocation as the queued reply.
    next: ptr CallbackBox
    ok: bool
    count: int
    filter: int
    files: ptr UncheckedArray[cstring]

proc rawCalloc(nmemb, size: csize_t): pointer {.importc: "calloc", header: "<stdlib.h>".}

when defined(nimvclDialogAllocTest):
  var
    failAllocation*: Atomic[int]
    failPropSet*: Atomic[int]
    createPropCalls*: Atomic[int]
    destroyPropCalls*: Atomic[int]
    submittedDialogs*: Atomic[int]

  proc shouldFail(counter: var Atomic[int]): bool {.inline, raises: [], gcsafe.} =
    var cur = counter.load(moRelaxed)
    while cur > 0:
      if counter.compareExchangeWeak(cur, cur - 1, moRelaxed, moRelaxed):
        return cur == 1
    false

proc c_calloc(nmemb, size: csize_t): pointer {.inline, raises: [], gcsafe.} =
  when defined(nimvclDialogAllocTest):
    if shouldFail(failAllocation): return nil
  result = rawCalloc(nmemb, size)

proc c_free(p: pointer) {.importc: "free", header: "<stdlib.h>".}
proc c_strlen(s: cstring): csize_t {.importc: "strlen", header: "<string.h>".}
proc c_memcpy(dst, src: pointer, n: csize_t): pointer {.importc: "memcpy", header: "<string.h>".}

var pendingReplies: Atomic[pointer]   ## lock-free LIFO of `ptr CallbackBox`

proc deliver*(done: FileDialogDone, token: int, ok: bool, files: seq[string],
              filter = -1) =
  ## Calls `done`; nothing it raises may escape into SDL's C code.
  if done == nil: return
  try:
    done(token, ok, files, filter)
  except Exception as e:
    when not defined(release):
      stderr.writeLine "nimvcl: file dialog callback raised " & $e.name & ": " & e.msg

proc dupCString(s: string): cstring =
  ## A NUL-terminated copy of `s` on the C heap; free with `c_free`.
  let p = c_calloc(csize_t(s.len + 1), 1)
  if p == nil: return nil
  if s.len > 0:
    discard c_memcpy(p, unsafeAddr s[0], csize_t(s.len))
  cast[cstring](p)

proc dupRawCString(s: cstring): cstring {.inline, gcsafe, raises: [].} =
  ## Foreign-thread safe copy of a C string onto the C heap.
  if s == nil: return nil
  let n = c_strlen(s)
  let p = c_calloc(n + 1, 1)
  if p == nil: return nil
  if n > 0:
    discard c_memcpy(p, cast[pointer](s), n)
  cast[cstring](p)

proc freeBox(box: ptr CallbackBox) =
  ## Releases `box` and everything it owns on the C heap.
  if box == nil: return
  c_free(cast[pointer](box.title))
  c_free(cast[pointer](box.location))
  if box.filters != nil:
    for i in 0 ..< box.nfilters:
      c_free(cast[pointer](box.filters[i].name))
      c_free(cast[pointer](box.filters[i].pattern))
    c_free(cast[pointer](box.filters))
  c_free(cast[pointer](box))

proc freeReply(r: ptr CallbackBox) =
  if r == nil: return
  if r.files != nil:
    for i in 0 ..< r.count:
      c_free(cast[pointer](r.files[i]))
    c_free(cast[pointer](r.files))
  freeBox(r)

proc pushReply(r: ptr CallbackBox) {.inline, gcsafe, raises: [].} =
  var head = pendingReplies.load(moRelaxed)
  while true:
    r.next = cast[ptr CallbackBox](head)
    if pendingReplies.compareExchangeWeak(head, cast[pointer](r),
                                          moRelease, moRelaxed):
      break

proc popAllReplies(): ptr CallbackBox =
  ## Atomically takes all queued replies and reverses them into FIFO order.
  var cur = cast[ptr CallbackBox](pendingReplies.exchange(nil, moAcquireRelease))
  var prev: ptr CallbackBox = nil
  while cur != nil:
    let next = cur.next
    cur.next = prev
    prev = cur
    cur = next
  prev

proc sdlCallback(userdata: pointer, filelist: cstringArray, filter: cint)
                {.cdecl, gcsafe, raises: [].} =
  ## Runs on SDL's worker thread (a foreign OS thread on Windows): touch only
  ## C heap memory and synchronized scalar state, then wake the UI thread to convert and deliver.
  let reply = cast[ptr CallbackBox](userdata)
  reply.filter = int(filter)
  if filelist != nil:
    var count = 0
    while filelist[count] != nil:
      inc count
    if count > 0:
      let arr = cast[ptr UncheckedArray[cstring]](
        c_calloc(csize_t(count), csize_t(sizeof(cstring))))
      if arr != nil:
        reply.files = arr
        for i in 0 ..< count:
          arr[i] = dupRawCString(filelist[i])
          if arr[i] == nil: break
          inc reply.count
        reply.ok = reply.count == count
  if not beginPost(reply.generation):
    freeReply(reply)
    return
  defer: endPost()
  pushReply(reply)
  pushWake()

proc drainFileDialogReplies*() =
  ## UI thread: converts queued C-heap replies to Nim strings, frees them, and
  ## invokes each dialog's `done` callback.
  var cur = popAllReplies()
  while cur != nil:
    let next = cur.next
    # Direct quitPlatform invalidates the closed generation immediately.
    if cur.generation != currentGeneration():
      freeReply(cur)
      cur = next
      continue
    var files: seq[string] = @[]
    if cur.ok:
      files = newSeqOfCap[string](cur.count)
      for i in 0 ..< cur.count:
        if cur.files[i] != nil:
          files.add $cur.files[i]
    let ok = cur.ok and files.len > 0
    let token = cur.token
    let done = cur.done
    let filter = cur.filter
    freeReply(cur)
    if done != nil:
      deliver(done, token, ok, files, filter)
    cur = next

proc discardFileDialogReplies*() =
  ## UI thread shutdown: frees undelivered C-heap replies without invoking them.
  var cur = popAllReplies()
  while cur != nil:
    let next = cur.next
    freeReply(cur)
    cur = next

proc realShow(req: FileDialogRequest, token: int, done: FileDialogDone) =
  let box = cast[ptr CallbackBox](c_calloc(1, csize_t(sizeof(CallbackBox))))
  if box == nil:
    deliver(done, token, false, @[])
    return
  box.generation = currentGeneration()
  box.token = token
  box.done = done
  template reject() =
    freeBox(box)
    deliver(done, token, false, @[])
    return
  # SDL wants ';'-separated extensions without dots; it copies the strings
  # only after the callback runs on some platforms, so keep them in the box.
  if req.title.len > 0:
    box.title = dupCString(req.title)
    if box.title == nil: reject()
  if req.initialDir.len > 0:
    box.location = dupCString(req.initialDir)
    if box.location == nil: reject()
  if req.filters.len > 0:
    box.filters = cast[ptr UncheckedArray[DialogFileFilter]](
      c_calloc(csize_t(req.filters.len), csize_t(sizeof(DialogFileFilter))))
    if box.filters == nil: reject()
    box.nfilters = req.filters.len
    for i, (name, pat) in req.filters:
      box.filters[i] = DialogFileFilter(name: dupCString(name), pattern: dupCString(pat))
      if box.filters[i].name == nil or box.filters[i].pattern == nil: reject()
  let props = createProperties()
  if uint32(props) == 0: reject()
  when defined(nimvclDialogAllocTest):
    discard createPropCalls.fetchAdd(1, moRelaxed)
  defer:
    destroyProperties(props)
    when defined(nimvclDialogAllocTest):
      discard destroyPropCalls.fetchAdd(1, moRelaxed)
  template requireProperty(call: untyped) =
    when defined(nimvclDialogAllocTest):
      if shouldFail(failPropSet): reject()
    if not call: reject()
  if box.title != nil:
    requireProperty setStringProperty(props, PROP_FILE_DIALOG_TITLE_STRING.cstring, box.title)
  if box.location != nil:
    requireProperty setStringProperty(props, PROP_FILE_DIALOG_LOCATION_STRING.cstring, box.location)
  if req.multiSelect:
    requireProperty setBooleanProperty(props, PROP_FILE_DIALOG_MANY_BOOLEAN.cstring, true)
  if req.parent != nil and req.parent.window != nil:
    requireProperty setPointerProperty(props, PROP_FILE_DIALOG_WINDOW_POINTER.cstring,
                                       cast[pointer](req.parent.window))
  if req.kind != fdkFolder and box.nfilters > 0:
    requireProperty setPointerProperty(props, PROP_FILE_DIALOG_FILTERS_POINTER.cstring,
                                       addr box.filters[0])
    requireProperty setNumberProperty(props, PROP_FILE_DIALOG_NFILTERS_NUMBER.cstring,
                                      box.nfilters.int64)
  let kind = case req.kind
             of fdkOpen: FILEDIALOG_OPENFILE
             of fdkSave: FILEDIALOG_SAVEFILE
             of fdkFolder: FILEDIALOG_OPENFOLDER
  when defined(nimvclDialogAllocTest):
    discard submittedDialogs.fetchAdd(1, moRelaxed)
  showFileDialogWithProperties(kind, sdlCallback, box, props)

var showFileDialogImpl*: FileDialogImpl = realShow
  ## Replace to fake the native dialog (tests).

proc showFileDialog*(req: FileDialogRequest, token: int, done: FileDialogDone) =
  ## Starts a dialog; `done` is called once, possibly from another thread.
  showFileDialogImpl(req, token, done)

type
  ForeignTestArg = object
    box: ptr CallbackBox
    filelist: ptr UncheckedArray[cstring]

proc foreignTestThread(data: pointer): cint {.cdecl, gcsafe, raises: [].} =
  let arg = cast[ptr ForeignTestArg](data)
  sdlCallback(arg.box, cast[cstringArray](arg.filelist), 0)
  0

proc simulateForeignDialogReply*(token: int, done: FileDialogDone,
                                 paths: openArray[string]) =
  ## Test seam: invokes `sdlCallback` from a foreign SDL OS thread (not created
  ## by Nim) to verify no Nim allocator/GC state is touched off the UI thread.
  let box = cast[ptr CallbackBox](c_calloc(1, csize_t(sizeof(CallbackBox))))
  doAssert box != nil
  box.generation = currentGeneration()
  box.token = token
  box.done = done
  var list: ptr UncheckedArray[cstring] = nil
  if paths.len > 0:
    list = cast[ptr UncheckedArray[cstring]](
      c_calloc(csize_t(paths.len + 1), csize_t(sizeof(cstring))))
    doAssert list != nil
    for i, p in paths:
      list[i] = dupCString(p)
  let arg = cast[ptr ForeignTestArg](c_calloc(1, csize_t(sizeof(ForeignTestArg))))
  doAssert arg != nil
  arg.box = box
  arg.filelist = list
  let th = createThreadRuntime(foreignTestThread, "nimvcl_foreign_dlg_test", arg, nil, nil)
  doAssert th != nil
  var status: cint
  waitThread(th, status)
  if list != nil:
    for i in 0 ..< paths.len:
      c_free(cast[pointer](list[i]))
    c_free(cast[pointer](list))
  c_free(cast[pointer](arg))
