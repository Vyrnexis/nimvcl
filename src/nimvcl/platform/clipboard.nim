## Pictures, HTML and files on the clipboard. Text alone is in `sdlutil`.
##
## SDL hands over any kind of data on X11, Wayland and macOS, by its MIME type. On
## Windows it only takes text; content in other forms goes through the Win32 API.
## Everything runs on the UI thread, also the callback that delivers the data
## when another program pastes.

import std/[os, strutils, unicode, uri]
import sdl3 except Color, Image
import ../graphics/image

type
  ClipboardFormat* = enum cfText, cfImage, cfHtml, cfFiles

  ClipboardContent* = object
    ## One thing in several forms; empty ones are left out.
    text*: string            ## "" with `files`: their paths
    html*: string            ## a fragment, such as `<b>Hi</b>`
    image*: Image
    files*: seq[string]

  Offer = ref object
    ## What this program has on the clipboard. SDL holds a reference until
    ## something else is copied.
    content: ClipboardContent
    encoded: array[ImageFormat, string]    # made when first asked for
    sent: string                           # SDL reads it until the next call

const
  TextTypes = ["text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "TEXT", "STRING"]
  ImageTypes = ["image/png", "image/bmp", "image/webp", "image/jpeg", "image/gif", "image/tiff"]
  HtmlType = "text/html"
  FilesType = "text/uri-list"
  GnomeFilesType = "x-special/gnome-copied-files"
  MaxData = 1 shl 30                       # larger data from other programs is not read

# --------------------------------------------------------------- pure parts

func fileUrl*(path: string): string =
  ## `file:` URL of an absolute path, with `/` or `\` separators.
  result = "file://"
  if path.len > 0 and path[0] notin {'/', '\\'}: result.add '/'       # C:\...
  for ch in path:
    case ch
    of '\\': result.add (when defined(windows): "/" else: "%5C")
    of '/', ':': result.add ch
    else: result.add encodeUrl($ch, usePlus = false)

func pathOfFileUrl*(url: string): string =
  ## The absolute path of a `file:` URL, or "" for anything else, also a file on
  ## another machine. Windows turns those into `\\host\share` paths.
  if not url.toLowerAscii.startsWith("file:"): return ""
  var rest = url[5 .. ^1]
  if rest.startsWith("//"):                # //host/path
    let slash = rest.find('/', 2)
    if slash < 0: return ""
    if rest[2 ..< slash].toLowerAscii notin ["", "localhost"]:
      when not defined(windows): return ""
    else: rest = rest[slash .. ^1]
  if not rest.startsWith("/"): return ""
  result = decodeUrl(rest, decodePlus = false)
  if '\0' in result: return ""
  when defined(windows):
    if result.len > 2 and result[0] == '/' and result[2] == ':': result = result[1 .. ^1]
    result = result.replace('/', '\\')

func parseUriList*(s: string): seq[string] =
  ## The local files of a `text/uri-list`.
  result = @[]
  for line in s.splitLines:
    if line.len == 0 or line[0] == '#': continue
    let path = pathOfFileUrl(line.strip(chars = {' ', '\0'}))
    if path.len > 0: result.add path

func utf8Of*(s: string): string =
  ## Text that may be UTF-16 with a byte order mark (some programs copy HTML so)
  ## or end with zeros.
  if s.len >= 2 and (s[0] == '\xFF' and s[1] == '\xFE' or s[0] == '\xFE' and s[1] == '\xFF'):
    let lo = if s[0] == '\xFF': 0 else: 1
    template unit(i: int): int = ord(s[i + lo]) or ord(s[i + 1 - lo]) shl 8
    result = ""
    var i = 2
    while i + 1 < s.len:
      var cp = unit(i)
      i += 2
      if cp in 0xD800 .. 0xDBFF and i + 1 < s.len and unit(i) in 0xDC00 .. 0xDFFF:
        cp = 0x10000 + (cp - 0xD800) shl 10 + (unit(i) - 0xDC00)
        i += 2
      elif cp in 0xD800 .. 0xDFFF: cp = 0xFFFD
      result.add Rune(cp)
  elif s.startsWith("\xEF\xBB\xBF"): result = s[3 .. ^1]
  else: result = s
  result = result.strip(leading = false, chars = {'\0'})

const
  FragmentStart = "<!--StartFragment-->"
  FragmentEnd = "<!--EndFragment-->"

func toWindowsHtml*(fragment: string): string =
  ## The "HTML Format" of Windows: a header with byte positions, then a page.
  const Prefix = "<html><body>\r\n" & FragmentStart
  const Suffix = FragmentEnd & "\r\n</body></html>"
  func header(a, b, c, d: int): string =
    "Version:0.9\r\nStartHTML:" & align($a, 10, '0') & "\r\nEndHTML:" & align($b, 10, '0') &
      "\r\nStartFragment:" & align($c, 10, '0') & "\r\nEndFragment:" & align($d, 10, '0') & "\r\n"
  let start = header(0, 0, 0, 0).len
  let first = start + Prefix.len
  let stop = first + fragment.len
  result = header(start, stop + Suffix.len, first, stop) & Prefix & fragment & Suffix

func fromWindowsHtml*(s: string): string =
  ## The fragment in "HTML Format" data, or "" when the header is wrong.
  func field(name: string): int =
    ## The number in the header line `name:number`; the page starts at the first `<`.
    result = -1
    var i = 0
    while i < s.len and s[i] != '<':
      if s.continuesWith(name & ":", i):
        i += name.len + 1
        while i < s.len and s[i] in Digits:
          if result > MaxData div 10: return -1
          result = max(result, 0) * 10 + ord(s[i]) - ord('0')
          inc i
        return
      while i < s.len and s[i] notin {'\r', '\n', '<'}: inc i
      while i < s.len and s[i] in {'\r', '\n'}: inc i
  let a = field("StartFragment")
  let b = field("EndFragment")
  if a < 0 or b < a or b > s.len: "" else: s[a ..< b]

# ------------------------------------------------------------------ Windows

when defined(windows):
  import std/widestrs

  const
    CF_DIB = 8'u32
    CF_UNICODETEXT = 13'u32
    CF_HDROP = 15'u32
    BmpFileHeader = 14
    GMEM_MOVEABLE = 2'u32

  type DropFiles {.packed.} = object
    pFiles: uint32                         # where the paths start
    x, y: int32
    fNC, fWide: int32

  proc createWindow(exStyle: uint32, class, title: WideCString, style: uint32, x, y, w, h: int32,
                    parent, menu, instance, param: pointer): pointer
    {.stdcall, dynlib: "user32", importc: "CreateWindowExW".}
  proc openClipboard(owner: pointer): int32 {.stdcall, dynlib: "user32", importc: "OpenClipboard".}
  proc closeClipboard(): int32 {.stdcall, dynlib: "user32", importc: "CloseClipboard", discardable.}
  proc emptyClipboard(): int32 {.stdcall, dynlib: "user32", importc: "EmptyClipboard", discardable.}
  proc setClipboardHandle(format: uint32, h: pointer): pointer
    {.stdcall, dynlib: "user32", importc: "SetClipboardData".}
  proc getClipboardHandle(format: uint32): pointer
    {.stdcall, dynlib: "user32", importc: "GetClipboardData".}
  proc isFormatAvailable(format: uint32): int32
    {.stdcall, dynlib: "user32", importc: "IsClipboardFormatAvailable".}
  proc registerFormat(name: WideCString): uint32
    {.stdcall, dynlib: "user32", importc: "RegisterClipboardFormatW".}
  proc globalAlloc(flags: uint32, size: uint): pointer {.stdcall, dynlib: "kernel32", importc: "GlobalAlloc".}
  proc globalFree(h: pointer): pointer {.stdcall, dynlib: "kernel32", importc: "GlobalFree", discardable.}
  proc globalLock(h: pointer): pointer {.stdcall, dynlib: "kernel32", importc: "GlobalLock".}
  proc globalUnlock(h: pointer): int32 {.stdcall, dynlib: "kernel32", importc: "GlobalUnlock", discardable.}
  proc globalSize(h: pointer): uint {.stdcall, dynlib: "kernel32", importc: "GlobalSize".}
  proc dragQueryFile(h: pointer, index: uint32, buf: pointer, len: uint32): uint32
    {.stdcall, dynlib: "shell32", importc: "DragQueryFileW".}

  proc useWin32(): bool =
    ## False with the headless drivers, which keep a clipboard of their own.
    $getCurrentVideoDriver() == "windows"

  proc htmlFormat(): uint32 = registerFormat(newWideCString("HTML Format"))
  proc pngFormat(): uint32 = registerFormat(newWideCString("PNG"))

  var ownerWindow: pointer = nil

  proc owner(): pointer =
    ## An invisible window. Without one, nothing can be put on an emptied clipboard.
    const MessageOnly = -3
    if ownerWindow == nil:
      ownerWindow = createWindow(0, newWideCString("STATIC"), nil, 0, 0, 0, 0, 0,
                                 cast[pointer](MessageOnly), nil, nil, nil)
    result = ownerWindow

  proc opened(window: pointer = nil): bool =
    ## Another program may hold the clipboard for a moment.
    for i in 1 .. 10:
      if openClipboard(window) != 0: return true
      sleep(5)
    result = false

  proc addFormat(format: uint32, data: string): bool =
    ## Needs an open clipboard, which owns the memory afterwards.
    if format == 0: return false
    let h = globalAlloc(GMEM_MOVEABLE, uint(max(data.len, 1)))
    if h == nil: return false
    let p = globalLock(h)
    if p != nil:
      if data.len > 0: copyMem(p, unsafeAddr data[0], data.len)
      globalUnlock(h)
    result = p != nil and setClipboardHandle(format, h) != nil
    if not result: globalFree(h)

  proc readFormat(format: uint32): string =
    result = ""
    if isFormatAvailable(format) == 0 or not opened(): return
    defer: closeClipboard()
    let h = getClipboardHandle(format)
    if h == nil: return
    let p = globalLock(h)
    if p == nil: return
    defer: globalUnlock(h)
    let size = globalSize(h)
    if size > uint(MaxData): return
    result = newString(int(size))
    if result.len > 0: copyMem(addr result[0], p, result.len)

  proc addWide(s: var string, text: string) =
    ## UTF-16 with a zero at the end.
    let w = newWideCString(text)
    for i in 0 .. w.len:
      let u = uint16(w[i])
      s.add char(u and 255)
      s.add char(u shr 8)

  proc dropData(files: seq[string]): string =
    var head = DropFiles(pFiles: uint32(sizeof(DropFiles)), fWide: 1)
    result = newString(sizeof(DropFiles))
    copyMem(addr result[0], addr head, sizeof(DropFiles))
    for f in files: result.addWide f.replace('/', '\\')
    result.add "\0\0"

  proc readFiles(): seq[string] =
    result = @[]
    if isFormatAvailable(CF_HDROP) == 0 or not opened(): return
    defer: closeClipboard()
    let h = getClipboardHandle(CF_HDROP)
    if h == nil: return
    for i in 0'u32 ..< dragQueryFile(h, 0xFFFFFFFF'u32, nil, 0):
      let n = dragQueryFile(h, i, nil, 0)
      var buf = newSeq[uint16](int(n) + 1)
      if dragQueryFile(h, i, addr buf[0], n + 1) > 0:
        result.add $cast[WideCString](addr buf[0])

  proc setWindowsContent(c: ClipboardContent): bool =
    ## Every form at once, so that no other program can come in between.
    var data: seq[(uint32, string)] = @[]     # made first: the clipboard is open only briefly
    if c.text.len > 0:
      var wide = ""
      wide.addWide c.text.replace("\r\n", "\n").replace("\n", "\r\n")
      data.add (CF_UNICODETEXT, wide)
    if c.html.len > 0: data.add (htmlFormat(), toWindowsHtml(c.html) & "\0")
    if c.files.len > 0: data.add (CF_HDROP, dropData(c.files))
    if c.image != nil:
      data.add (pngFormat(), c.image.encode(ifPng))      # keeps transparency
      data.add (CF_DIB, c.image.flattened.encode(ifBmp)[BmpFileHeader .. ^1])
    let window = owner()
    if window == nil or not opened(window): return false
    defer: closeClipboard()
    result = emptyClipboard() != 0
    if result:
      for (format, bytes) in data:
        if not addFormat(format, bytes): result = false

# --------------------------------------------------------------------- SDL

proc dataFor(o: Offer, mime: string): string =
  template picture(f: ImageFormat, made: untyped): string =
    if o.encoded[f].len == 0: o.encoded[f] = made
    o.encoded[f]
  case mime
  of HtmlType: o.content.html
  of FilesType, GnomeFilesType:
    var urls: seq[string] = @[]
    for f in o.content.files: urls.add fileUrl(f)
    if mime == FilesType: urls.join("\r\n") & "\r\n" else: "copy\n" & urls.join("\n")
  of "image/png": picture(ifPng, o.content.image.encode(ifPng))
  of "image/bmp": picture(ifBmp, o.content.image.flattened.encode(ifBmp))
  else: o.content.text

proc provide(userdata: pointer, mime: cstring, size: ptr csize_t): pointer {.cdecl.} =
  size[] = 0
  result = nil
  if userdata == nil or mime == nil: return
  let o = cast[Offer](userdata)
  try: o.sent = o.dataFor($mime)
  except CatchableError: return            # nothing may be raised through SDL
  if o.sent.len == 0: return
  size[] = csize_t(o.sent.len)
  result = addr o.sent[0]

proc release(userdata: pointer) {.cdecl.} =
  if userdata != nil: GC_unref(cast[Offer](userdata))

proc setClipboardContent*(content: ClipboardContent): bool =
  ## Replaces the clipboard. False when the system refused, also in part.
  # Without video SDL fails before it takes the offer, and would never release it.
  if getCurrentVideoDriver() == nil: return false
  var c = content
  for f in c.files.mitems: f = absolutePath(f)
  if c.text.len == 0: c.text = c.files.join("\n")
  # Later changes to the picture do not reach the clipboard.
  if c.image != nil: c.image = c.image.copy
  when defined(windows):
    if (c.html.len > 0 or c.files.len > 0 or c.image != nil) and useWin32():
      return setWindowsContent(c)
  var types: seq[cstring] = @[]
  if c.text.len > 0:
    for t in TextTypes: types.add t.cstring
  if c.image != nil: types.add ["image/png".cstring, "image/bmp"]
  if c.html.len > 0: types.add HtmlType.cstring
  if c.files.len > 0: types.add [FilesType.cstring, GnomeFilesType]
  if types.len == 0: return clearClipboardData()
  let o = Offer(content: c)
  GC_ref(o)
  result = setClipboardData(provide, release, cast[pointer](o), types)

proc read(mime: string): string =
  var size: csize_t = 0
  let p = getClipboardData(mime.cstring, size)
  if p == nil: return ""
  defer: sdlFree(p)
  if size == 0 or size > csize_t(MaxData): return ""
  result = newString(int(size))
  copyMem(addr result[0], p, int(size))

proc clipboardHas*(format: ClipboardFormat): bool =
  ## Whether the clipboard has something of this kind.
  when defined(windows):
    if useWin32():
      case format
      of cfHtml: return isFormatAvailable(htmlFormat()) != 0
      of cfFiles: return isFormatAvailable(CF_HDROP) != 0
      of cfImage:
        if isFormatAvailable(pngFormat()) != 0: return true
      of cfText: discard
  case format
  of cfText: result = hasClipboardText()
  of cfHtml: result = hasClipboardData(HtmlType)
  of cfFiles: result = hasClipboardData(FilesType)
  of cfImage:
    result = false
    for t in ImageTypes:
      if hasClipboardData(t.cstring): return true

proc getClipboardImage*(): Image =
  ## The picture on the clipboard, or nil when there is none that can be read.
  result = nil
  var found: seq[string] = @[]
  when defined(windows):
    if useWin32(): found.add readFormat(pngFormat())
  for t in ImageTypes:
    if hasClipboardData(t.cstring): found.add t
  for item in found:
    let data = if item in ImageTypes: read(item) else: item
    if data.len == 0: continue
    try: return imageFromMemory(data)
    except ImageError: discard             # perhaps another format can be read

proc getClipboardHtml*(): string =
  ## HTML from the clipboard, or "".
  when defined(windows):
    if useWin32(): return fromWindowsHtml(readFormat(htmlFormat()))
  if hasClipboardData(HtmlType): utf8Of(read(HtmlType)) else: ""

proc getClipboardFiles*(): seq[string] =
  ## Paths of files copied in a file manager.
  when defined(windows):
    if useWin32(): return readFiles()
  if hasClipboardData(FilesType): parseUriList(read(FilesType)) else: @[]
