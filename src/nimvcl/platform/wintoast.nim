## Toast notifications on Windows 10 and 11 through WinRT, without its headers.
##
## Windows calls the event handlers on threads of its own, which know nothing of
## Nim's memory: they only put a number into `Mailbox`, and `poll` turns that into
## `onAction` and `onClosed` on the UI thread.

import std/[strutils, unicode]
import ../private/utf8
import ./notifybackend

const
  MaxTitle = 200
  MaxButton = 60
  MaxButtons = 5
  MaxXml = 5000                  # Windows refuses more than 5 KB

func xmlText(s: string, limit: int): string =
  ## Valid XML 1.0 for a text or an attribute.
  result = ""
  var n = 0
  for r in utf8Safe(s).runes:
    if n == limit:
      result.add "…"
      break
    inc n
    case int(r)
    of ord('&'): result.add "&amp;"
    of ord('<'): result.add "&lt;"
    of ord('>'): result.add "&gt;"
    of ord('"'): result.add "&quot;"
    of 9, 10: result.add "&#" & $int(r) & ";"
    of 0 .. 8, 11 .. 31, 0xFFFE, 0xFFFF: discard     # not allowed at all
    else: result.add r

func fileUri*(path: string): string =
  ## `C:\a b.png` as `file:///C:/a%20b.png`.
  var path = path
  if path.startsWith("\\\\?\\UNC\\"): path = "\\\\" & path.substr(8)
  elif path.startsWith("\\\\?\\"): path = path.substr(4)
  # \\server\share is file://server/share
  result = if path.startsWith("\\\\"): "file:" else: "file:///"
  for c in path:
    if c == '\\': result.add '/'
    elif c in Letters + Digits + {'/', ':', '.', '-', '_', '~'}: result.add c
    else: result.add '%' & toHex(ord(c), 2)

func toastXml(summary, body, iconFile: string, actions: openArray[NotifyAction],
              timeoutMs: int32, maxText: int): string =
  result = "<toast launch=\"-1\""
  var buttons = ""
  var n = 0
  for i, a in actions:
    if a.id == "default" or n == MaxButtons: continue
    inc n
    buttons.add "<action activationType=\"foreground\" content=\"" &
      xmlText(if a.label.len > 0: a.label else: a.id, MaxButton) & "\" arguments=\"" & $i & "\"/>"
  # only a toast with a button may stay until it is answered
  if timeoutMs == 0 and n > 0: result.add " scenario=\"reminder\""
  elif timeoutMs == 0 or timeoutMs > 7000: result.add " duration=\"long\""
  result.add "><visual><binding template=\"ToastGeneric\"><text>" & xmlText(summary, MaxTitle) &
    "</text>"
  if body.len > 0: result.add "<text>" & xmlText(body, maxText) & "</text>"
  if iconFile.len > 0:
    result.add "<image placement=\"appLogoOverride\" src=\"" & xmlText(fileUri(iconFile), 2000) &
      "\"/>"
  result.add "</binding></visual>"
  if n > 0: result.add "<actions>" & buttons & "</actions>"
  result.add "</toast>"

func toastXml*(summary, body, iconFile: string, actions: openArray[NotifyAction],
               timeoutMs: int32): string =
  ## A button passes its index, the toast itself -1. An action called "default" is
  ## the click on the toast, as on Linux, and gets no button. A long text is cut:
  ## only a few lines are visible anyway. Too long still, it loses its picture.
  result = ""
  for limit in [800, 400, 200, 50]:
    result = toastXml(summary, body, iconFile, actions, timeoutMs, limit)
    if result.len <= MaxXml: return
  result = toastXml(summary, body, "", actions, timeoutMs, 50)

when defined(windows):
  import std/[dynlib, locks, monotimes, times, os, widestrs]
  from system/ansi_c import c_calloc, c_free

  type
    HResult = int32
    HString = pointer
    Guid = object
      a: uint32
      b, c: uint16
      d: array[8, uint8]

  func guid(a: uint32, b, c: uint16, d: array[8, uint8]): Guid = Guid(a: a, b: b, c: c, d: d)

  const
    IidUnknown = guid(0x00000000'u32, 0, 0, [0xC0'u8, 0, 0, 0, 0, 0, 0, 0x46])
    IidAgile = guid(0x94ea2b94'u32, 0xe9cc, 0x49e0, [0xc0'u8, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90])
    IidManager = guid(0x50ac103f'u32, 0xd235, 0x4598, [0xbb'u8, 0xef, 0x98, 0xfe, 0x4d, 0x1a, 0x3a, 0xd4])
    IidFactory = guid(0x04124b20'u32, 0x82c6, 0x4229, [0xb1'u8, 0x09, 0xfd, 0x9e, 0xd4, 0x66, 0x2b, 0x53])
    IidToast2 = guid(0x9dfb9fd1'u32, 0x143a, 0x490e, [0x90'u8, 0xbf, 0xb9, 0xfb, 0xa7, 0x13, 0x2d, 0xe7])
    IidDismissedArgs = guid(0x3f89d935'u32, 0xd9cb, 0x4538, [0xa0'u8, 0xf0, 0xff, 0xe7, 0x65, 0x99, 0x38, 0xf8])
    IidActivatedArgs = guid(0xe3bf92f3'u32, 0xc197, 0x436f, [0x82'u8, 0x65, 0x06, 0x25, 0x82, 0x4f, 0x8d, 0xac])
    IidXmlIo = guid(0x6cd0e74e'u32, 0xee65, 0x4489, [0x9e'u8, 0xbf, 0xca, 0x43, 0xe8, 0x7b, 0xa6, 0x37])
    IidXml = guid(0xf7f3a506'u32, 0x1e87, 0x42d6, [0xbc'u8, 0xfb, 0xb8, 0xc8, 0x09, 0xfa, 0x54, 0x94])
    IidOnActivated = guid(0xab54de2d'u32, 0x97d9, 0x5528, [0xb6'u8, 0xad, 0x10, 0x5a, 0xfe, 0x15, 0x65, 0x30])
    IidOnDismissed = guid(0x61c2402f'u32, 0x0ed0, 0x5a18, [0xab'u8, 0x69, 0x59, 0xf4, 0xaa, 0x99, 0xa3, 0x68])
    IidOnFailed = guid(0x95e3e803'u32, 0xc969, 0x5e3a, [0x97'u8, 0x53, 0xea, 0x2a, 0xd2, 0x2a, 0x9a, 0x33])
    NoInterface = cast[HResult](0x80004002'u32)
    ToastClass = "Windows.UI.Notifications.ToastNotification"
    ManagerClass = "Windows.UI.Notifications.ToastNotificationManager"
    XmlClass = "Windows.Data.Xml.Dom.XmlDocument"
    # places in the method tables; IInspectable takes the first six
    ManagerCreateNotifier = 7
    FactoryCreate = 6
    NotifierShow = 6
    NotifierHide = 7
    NotifierSetting = 8
    ToastAddDismissed = 9
    ToastAddActivated = 11
    ToastAddFailed = 13
    Toast2PutTag = 6
    XmlIoLoad = 6
    ArgsGet = 6

  # ------------------------------------------------------- pointers to objects

  type
    Methods = ptr UncheckedArray[pointer]

    Com = object
      ## Owns one reference to an object of Windows.
      p: pointer

    QueryProc = proc(self: pointer, iid: ptr Guid, res: ptr pointer): HResult {.stdcall, gcsafe, raises: [].}
    CountProc = proc(self: pointer): uint32 {.stdcall, gcsafe, raises: [].}
    TakeProc = proc(self, value: pointer): HResult {.stdcall, gcsafe, raises: [].}
    MakeProc = proc(self, value: pointer, res: ptr pointer): HResult {.stdcall, gcsafe, raises: [].}
    IntProc = proc(self: pointer, res: ptr int32): HResult {.stdcall, gcsafe, raises: [].}
    TextProc = proc(self: pointer, res: ptr HString): HResult {.stdcall, gcsafe, raises: [].}
    AddProc = proc(self, handler: pointer, token: ptr int64): HResult {.stdcall, gcsafe, raises: [].}

  template slot(p: pointer, i: int, T: typedesc): untyped = cast[T](cast[ptr Methods](p)[][i])

  proc `=destroy`(c: Com) =
    if c.p != nil: discard slot(c.p, 2, CountProc)(c.p)
  proc `=copy`(a: var Com, b: Com) {.error.}

  proc query(c: Com, iid: Guid): Com =
    result = Com()
    var id = iid
    if c.p != nil and slot(c.p, 0, QueryProc)(c.p, addr id, addr result.p) < 0: result.p = nil

  # -------------------------------------------------------- the event handlers

  const MailboxSize = 64

  type
    MailKind = enum mkActivated, mkDismissed, mkFailed

    Mail = object
      serial: uint32             ## of the toast
      kind: MailKind
      value: int32               ## the button, or why it was dismissed

    Mailbox = object
      ## In C's memory: a handler may outlive the backend, and any thread frees it.
      lock: Lock
      refs: int32
      count: int
      mails: array[MailboxSize, Mail]

    GetTextProc = proc(s: HString, len: ptr uint32): ptr UncheckedArray[uint16] {.stdcall, gcsafe, raises: [].}
    DeleteTextProc = proc(s: HString): HResult {.stdcall, gcsafe, raises: [].}

    Handler = object
      ## A COM object, freed by its last `Release`.
      table: ptr HandlerTable
      refs: int32
      iid: Guid
      serial: uint32
      kind: MailKind
      box: ptr Mailbox
      getText: GetTextProc
      deleteText: DeleteTextProc

    HandlerTable = object
      query: QueryProc
      addRef, release: CountProc
      invoke: proc(self, sender, args: pointer): HResult {.stdcall, gcsafe, raises: [].}

  # These run on foreign threads: nothing here may allocate Nim memory, raise or
  # keep a stack trace.
  {.push stackTrace: off, checks: off, profiler: off.}

  # `allocShared` keeps books for each thread, and Nim's own atomics are plain
  # additions with --threads:off; Windows has its threads anyway.
  when defined(vcc):
    proc exchangeAdd(p: ptr int32, v: int32): int32 {.importc: "_InterlockedExchangeAdd", header: "<intrin.h>".}
    template add(p: ptr int32, v: int32): int32 = exchangeAdd(p, v) + v
  else:
    proc addFetch(p: ptr int32, v, order: int32): int32 {.importc: "__atomic_add_fetch", nodecl.}
    template add(p: ptr int32, v: int32): int32 = addFetch(p, v, 4)       # acquire and release

  proc release(box: ptr Mailbox) =
    if add(addr box.refs, -1) == 0:
      deinitLock(box.lock)
      c_free(box)

  proc put(box: ptr Mailbox, m: Mail) =
    acquire(box.lock)
    if box.count < MailboxSize:              # else nobody polls any more
      box.mails[box.count] = m
      inc box.count
    release(box.lock)

  proc handlerAddRef(self: pointer): uint32 {.stdcall, gcsafe, raises: [].} =
    uint32(add(addr cast[ptr Handler](self).refs, 1))

  proc handlerRelease(self: pointer): uint32 {.stdcall, gcsafe, raises: [].} =
    let h = cast[ptr Handler](self)
    let left = add(addr h.refs, -1)
    if left == 0:
      release(h.box)
      c_free(h)
    uint32(left)

  proc handlerQuery(self: pointer, iid: ptr Guid, res: ptr pointer): HResult {.stdcall, gcsafe, raises: [].} =
    let h = cast[ptr Handler](self)
    var (unknown, agile) = (IidUnknown, IidAgile)
    if equalMem(iid, addr unknown, sizeof(Guid)) or equalMem(iid, addr agile, sizeof(Guid)) or
       equalMem(iid, addr h.iid, sizeof(Guid)):
      discard handlerAddRef(self)
      res[] = self
      return 0
    res[] = nil
    NoInterface

  proc handlerInvoke(self, sender, args: pointer): HResult {.stdcall, gcsafe, raises: [].} =
    let h = cast[ptr Handler](self)
    var m = Mail(serial: h.serial, kind: h.kind, value: -1)
    if h.kind != mkFailed and args != nil:
      var iid = if h.kind == mkActivated: IidActivatedArgs else: IidDismissedArgs
      var a: pointer = nil
      if slot(args, 0, QueryProc)(args, addr iid, addr a) >= 0 and a != nil:
        if h.kind == mkDismissed: discard slot(a, ArgsGet, IntProc)(a, addr m.value)
        else:
          var s: HString = nil
          if slot(a, ArgsGet, TextProc)(a, addr s) >= 0:
            var n = 0'u32
            let text = h.getText(s, addr n)
            if n >= 1'u32 and n <= 4'u32 and text[0] != uint16(ord('-')):
              m.value = 0
              for i in 0 ..< int(n): m.value = m.value * 10 + int32(text[i]) - int32(ord('0'))
            discard h.deleteText(s)
        discard slot(a, 2, CountProc)(a)
    h.box.put m
    0
  {.pop.}

  let handlerTable = HandlerTable(query: handlerQuery, addRef: handlerAddRef,
                                  release: handlerRelease, invoke: handlerInvoke)

  # --------------------------------------------------------------- the backend

  type
    Runtime = object
      ## `combase.dll`, loaded at run time: Windows 7 has none.
      lib: LibHandle
      started: bool
      stop: proc() {.stdcall, gcsafe, raises: [].}
      makeText: proc(s: pointer, len: uint32, res: ptr HString): HResult {.stdcall, gcsafe, raises: [].}
      deleteText: DeleteTextProc
      getText: GetTextProc
      activate: proc(class: HString, res: ptr pointer): HResult {.stdcall, gcsafe, raises: [].}
      factory: proc(class: HString, iid: ptr Guid, res: ptr pointer): HResult {.stdcall, gcsafe, raises: [].}

    OpenToast = object
      id, serial: uint32
      toast: Com
      actions: seq[string]
      expires: bool
      deadline: MonoTime
      expired: bool

    WinToasts* = ref object of NotifierBackend
      open: seq[OpenToast]
      notifier: Com
      toasts: Com                ## makes them
      box: MailboxRef
      runtime: Runtime
      appId, registered: string
      lastId, lastSerial: uint32

    MailboxRef = object
      p: ptr Mailbox

  proc `=destroy`(r: MailboxRef) =
    if r.p != nil: release(r.p)
  proc `=copy`(a: var MailboxRef, b: MailboxRef) {.error.}

  proc RegSetKeyValueW(key: uint, subKey, name: WideCString, kind: uint32, data: pointer,
                       size: uint32): int32 {.stdcall, importc, dynlib: "advapi32".}

  proc start(r: var Runtime): bool =
    ## `r.lib` is only set when everything is there.
    # the handlers read Nim's error flag, which foreign threads then do not have
    when compileOption("tlsEmulation"): return false
    let lib = loadLib("combase.dll")
    if lib == nil: return false
    template load(field: untyped, name: string) =
      field = cast[typeof(field)](lib.symAddr(name))
      if field == nil:
        unloadLib(lib)
        return false
    var init: proc(kind: int32): HResult {.stdcall, gcsafe, raises: [].}
    load init, "RoInitialize"
    load r.stop, "RoUninitialize"
    load r.makeText, "WindowsCreateString"
    load r.deleteText, "WindowsDeleteString"
    load r.getText, "WindowsGetStringRawBuffer"
    load r.activate, "RoActivateInstance"
    load r.factory, "RoGetActivationFactory"
    r.lib = lib
    r.started = init(0) >= 0       # an error means it runs already, in another mode
    true

  proc finish(r: var Runtime) =
    ## When the last object is gone. The library stays loaded: a handler may still
    ## run in it.
    if r.started: r.stop()
    r = Runtime()

  template withText(r: Runtime, s: string, h, body: untyped) =
    ## `h` is `s` for Windows while `body` runs; not at all when it cannot be made.
    block:
      let wide = newWideCString(s)
      var h: HString = nil
      if r.makeText(cast[pointer](toWideCString(wide)), uint32(wide.len), addr h) >= 0:
        try: body
        finally: discard r.deleteText(h)

  proc factoryOf(r: Runtime, class: string, iid: Guid): Com =
    result = Com()
    var id = iid
    r.withText(class, name):
      if r.factory(name, addr id, addr result.p) < 0: result.p = nil

  proc register(b: WinToasts, appName, iconFile: string) =
    ## Windows only shows toasts of a program it knows; the entry gives its name.
    let state = appName & "\0" & iconFile
    if b.registered == state: return
    let key = newWideCString("Software\\Classes\\AppUserModelId\\" & b.appId)
    proc put(name, value: string) =
      let v = newWideCString(value)
      discard RegSetKeyValueW(cast[uint](cast[int32](0x80000001'u32)), key, newWideCString(name), 1,
                              cast[pointer](toWideCString(v)), uint32((v.len + 1) * 2))
    put("DisplayName", appName)
    if iconFile.len > 0: put("IconUri", iconFile)
    b.registered = state

  proc connect(b: WinToasts): bool =
    if b.notifier.p != nil: return true
    if b.runtime.lib == nil and not b.runtime.start(): return false
    let manager = b.runtime.factoryOf(ManagerClass, IidManager)
    b.toasts = b.runtime.factoryOf(ToastClass, IidFactory)
    if manager.p == nil or b.toasts.p == nil: return false
    b.runtime.withText(b.appId, id):
      if slot(manager.p, ManagerCreateNotifier, MakeProc)(manager.p, id, addr b.notifier.p) < 0:
        b.notifier.p = nil
    if b.box.p == nil:
      b.box.p = cast[ptr Mailbox](c_calloc(1, csize_t(sizeof(Mailbox))))
      b.box.p.refs = 1
      initLock(b.box.p.lock)
    b.notifier.p != nil

  proc newWinToasts*(appId: string): WinToasts =
    ## Connects at the first notification. `appId` has no spaces and at most 128
    ## characters.
    WinToasts(appId: appId)

  proc winToastsAvailable*(): bool =
    ## Whether this Windows has toasts at all.
    var r = Runtime()
    result = false
    if r.start():
      block:                             # releases the object before `finish`
        let manager = r.factoryOf(ManagerClass, IidManager)
        result = manager.p != nil
    r.finish()

  method available*(b: WinToasts): bool =
    ## False too when the user has switched off the notifications of the program.
    if not b.connect(): return false
    var setting = 0'i32
    # it fails for a program Windows has not seen yet
    slot(b.notifier.p, NotifierSetting, IntProc)(b.notifier.p, addr setting) < 0 or setting == 0

  proc document(b: WinToasts, xml: string): Com =
    result = Com()
    var doc = Com()
    b.runtime.withText(XmlClass, name):
      if b.runtime.activate(name, addr doc.p) < 0: doc.p = nil
    let io = doc.query(IidXmlIo)
    if io.p == nil: return
    var ok = false
    b.runtime.withText(xml, text): ok = slot(io.p, XmlIoLoad, TakeProc)(io.p, text) >= 0
    if ok: result = doc.query(IidXml)

  proc listen(b: WinToasts, toast: Com, serial: uint32, kind: MailKind, iid: Guid, place: int) =
    let h = cast[ptr Handler](c_calloc(1, csize_t(sizeof(Handler))))
    discard add(addr b.box.p.refs, 1)
    h[] = Handler(table: addr handlerTable, refs: 1, iid: iid, serial: serial, kind: kind,
                  box: b.box.p, getText: b.runtime.getText, deleteText: b.runtime.deleteText)
    var token = 0'i64
    discard slot(toast.p, place, AddProc)(toast.p, h, addr token)
    discard handlerRelease(h)             # the toast has its own reference

  method notify*(b: WinToasts, appName, appIcon, summary, body: string,
                 actions: openArray[NotifyAction], timeoutMs: int32,
                 replacesId: uint32): uint32 =
    result = 0
    # a name of an icon theme means nothing here
    let icon = if appIcon.len > 0 and fileExists(appIcon): absolutePath(appIcon) else: ""
    if not b.connect(): return
    b.register(appName, icon)                   # first: `available` asks about the entry
    if not b.available: return
    let doc = b.document(toastXml(summary, body, icon, actions, timeoutMs))
    if doc.p == nil: return
    var t = OpenToast(id: replacesId)
    if slot(b.toasts.p, FactoryCreate, MakeProc)(b.toasts.p, doc.p, addr t.toast.p) < 0:
      t.toast.p = nil
      return
    if t.id == 0:
      inc b.lastId
      if b.lastId == 0: b.lastId = 1
      t.id = b.lastId
    inc b.lastSerial
    t.serial = b.lastSerial
    let tagged = t.toast.query(IidToast2)       # a toast replaces the one with its tag
    if tagged.p != nil:
      b.runtime.withText($getCurrentProcessId() & "." & $t.id, tag):
        discard slot(tagged.p, Toast2PutTag, TakeProc)(tagged.p, tag)
    b.listen(t.toast, t.serial, mkActivated, IidOnActivated, ToastAddActivated)
    b.listen(t.toast, t.serial, mkDismissed, IidOnDismissed, ToastAddDismissed)
    b.listen(t.toast, t.serial, mkFailed, IidOnFailed, ToastAddFailed)
    if slot(b.notifier.p, NotifierShow, TakeProc)(b.notifier.p, t.toast.p) < 0: return
    for a in actions: t.actions.add a.id
    t.expires = timeoutMs > 0
    if t.expires: t.deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
    result = t.id
    for i in countdown(b.open.high, 0):
      if b.open[i].id == t.id: b.open.delete i
    b.open.add move(t)

  method poll*(b: WinToasts) =
    if b.box.p == nil: return
    let now = getMonoTime()
    for t in b.open.mitems:
      if t.expires and not t.expired and now >= t.deadline:
        t.expired = true                 # `Dismissed` follows
        discard slot(b.notifier.p, NotifierHide, TakeProc)(b.notifier.p, t.toast.p)
    var mails: seq[Mail] = @[]
    acquire(b.box.p.lock)
    for i in 0 ..< b.box.p.count: mails.add b.box.p.mails[i]
    b.box.p.count = 0
    release(b.box.p.lock)
    for m in mails:
      var at = -1
      for i in 0 ..< b.open.len:
        if b.open[i].serial == m.serial: at = i
      if at < 0: continue                # replaced, or closed already
      let id = b.open[at].id
      var key = ""
      var reason = nrUndefined
      case m.kind
      of mkActivated:
        reason = nrDismissed             # it is gone after any click
        if m.value in 0 ..< b.open[at].actions.len.int32: key = b.open[at].actions[m.value]
        elif "default" in b.open[at].actions: key = "default"
      of mkDismissed:
        reason = case m.value
                 of 0: nrDismissed
                 of 1: (if b.open[at].expired: nrExpired else: nrClosed)
                 of 2: nrExpired
                 else: nrUndefined
      of mkFailed: discard
      b.open.delete at                   # first: a callback may notify or close
      if key.len > 0 and b.onAction != nil: b.onAction(id, key)
      if b.notifier.p == nil: return     # `onAction` closed it
      var again = false                  # `onAction` may have replaced it
      for t in b.open: again = again or t.id == id
      if not again and b.onClosed != nil: b.onClosed(id, reason)

  method close*(b: WinToasts) =
    ## The toasts stay on the screen, but nobody hears of them.
    b.open.setLen 0
    b.notifier = Com()
    b.toasts = Com()
    b.runtime.finish()
