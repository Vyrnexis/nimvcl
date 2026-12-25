## Pictures, HTML and files on the clipboard. Text alone is in `sdlutil`.
##
## SDL hands over any kind of data on X11, Wayland and macOS, by its MIME type. On
## Windows it only takes the text; the rest goes through the Win32 API.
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
  ## The local path of a `file:` URL, or "" for anything else.
  if not url.toLowerAscii.startsWith("file:"): return ""
  var rest = url[5 .. ^1]
  if rest.startsWith("//"):                # //host/path: the host is this machine
    let slash = rest.find('/', 2)
    if slash < 0: return ""
    rest = rest[slash .. ^1]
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
    result = -1
    let at = s.find(name & ":")
    if at < 0: return
    var i = at + name.len + 1
    var n = 0
    while i < s.len and s[i] in Digits and n < 100_000_000:
      n = n * 10 + ord(s[i]) - ord('0')
      inc i
    result = n
  let a = field("StartFragment")
  let b = field("EndFragment")
  if a < 0 or b < a or b > s.len: "" else: s[a ..< b]

# ------------------------------------------------------------------ Windows

when defined(windows):
  import std/widestrs

  const
    CF_DIB = 8'u32
    CF_HDROP = 15'u32
    BmpFileHeader = 14
    GMEM_MOVEABLE = 2'u32

  type DropFiles {.packed.} = object
    pFiles: uint32                         # where the paths start
    x, y: int32
    fNC, fWide: int32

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

  proc opened(): bool =
    ## Another program may hold the clipboard for a moment.
    for i in 1 .. 10:
      if openClipboard(nil) != 0: return true
      sleep(5)
    result = false

  proc addFormat(format: uint32, data: string) =
    ## Needs an open clipboard, which owns the memory afterwards.
    let h = globalAlloc(GMEM_MOVEABLE, uint(max(data.len, 1)))
    if h == nil: return
    let p = globalLock(h)
    if p != nil and data.len > 0: copyMem(p, unsafeAddr data[0], data.len)
    if p != nil: globalUnlock(h)
    if p == nil or setClipboardHandle(format, h) == nil: globalFree(h)

  proc readFormat(format: uint32): string =
    result = ""
    if isFormatAvailable(format) == 0 or not opened(): return
    defer: closeClipboard()
    let h = getClipboardHandle(format)
    if h == nil: return
    let p = globalLock(h)
    if p == nil: return
    defer: globalUnlock(h)
    result = newString(int(globalSize(h)))
    if result.len > 0: copyMem(addr result[0], p, result.len)

  proc dropData(files: seq[string]): string =
    var head = DropFiles(pFiles: uint32(sizeof(DropFiles)), fWide: 1)
    result = newString(sizeof(DropFiles))
    copyMem(addr result[0], addr head, sizeof(DropFiles))
    for f in files:
      let w = newWideCString(f.replace('/', '\\'))
      for i in 0 .. w.len:                 # with the zero at the end
        let u = uint16(w[i])
        result.add char(u and 255)
        result.add char(u shr 8)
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

  proc addWindowsFormats(c: ClipboardContent, clear: bool): bool =
    ## What SDL did not take. Adds to the clipboard, unless `clear`.
    if not opened(): return false
    defer: closeClipboard()
    if clear: emptyClipboard()
    if c.html.len > 0: addFormat(htmlFormat(), toWindowsHtml(c.html) & "\0")
    if c.files.len > 0: addFormat(CF_HDROP, dropData(c.files))
    if c.image != nil:
      addFormat(pngFormat(), c.image.encode(ifPng))      # keeps transparency
      addFormat(CF_DIB, c.image.flattened.encode(ifBmp)[BmpFileHeader .. ^1])
    result = true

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
  ## Replaces the clipboard. False when the system refused.
  var c = content
  for f in c.files.mitems: f = absolutePath(f)
  if c.text.len == 0: c.text = c.files.join("\n")
  # Later changes to the picture do not reach the clipboard.
  if c.image != nil: c.image = c.image.copy
  var types: seq[cstring] = @[]
  if c.text.len > 0:
    for t in TextTypes: types.add t.cstring
  when defined(windows):
    let win = useWin32()
  else:
    const win = false
  if not win:
    if c.image != nil: types.add ["image/png".cstring, "image/bmp"]
    if c.html.len > 0: types.add HtmlType.cstring
    if c.files.len > 0: types.add [FilesType.cstring, GnomeFilesType]
  if types.len == 0: result = clearClipboardData()
  else:
    let o = Offer(content: c)
    GC_ref(o)
    result = setClipboardData(provide, release, cast[pointer](o), types)
  when defined(windows):
    if win and (c.html.len > 0 or c.files.len > 0 or c.image != nil):
      result = addWindowsFormats(c, clear = types.len == 0) and result

proc read(mime: string): string =
  var size: csize_t = 0
  let p = getClipboardData(mime.cstring, size)
  if p == nil: return ""
  result = newString(int(size))
  if size > 0: copyMem(addr result[0], p, int(size))
  sdlFree(p)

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
