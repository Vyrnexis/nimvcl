## The system's printers, for `Printer`: which there are, and sending pages to one.
##
## Linux, macOS and BSD go through CUPS's `lp` and `lpstat` programs with a PDF
## file; Windows through GDI with one picture for each page.

import std/strutils
import ../graphics/pdf

type
  PrintJob* = object
    printer*: string              ## "" is the system's default printer
    title*: string
    copies*: int
    media*: string                ## CUPS name of the paper, such as "A4"
    paperCode*: int               ## the same as a Windows `DMPAPER` number
    landscape*: bool
    outputFile*: string           ## Windows: where a printer that prints to a
                                  ## file puts it, instead of asking
    pages*: seq[PdfPage]

# ------------------------------------------------ settings of a Windows printer
# Here and not below, so that every system can test them with a driver that fails.

type
  DriverCall = proc(output, input: pointer, mode: uint32): int32
    ## `DocumentPropertiesW` for one printer.

const
  Refused = "The printer does not accept these settings"
  DmOut = 2'u32
  DmIn = 8'u32
  # byte offsets in DEVMODEW
  DmFields = 72
  DmOrientation = 76
  DmPaperSize = 78
  DmCopies = 86

proc driverSettings(job: PrintJob, ask: DriverCall): seq[uint64] =
  ## The driver's settings with those of `job` put in; empty when it has none.
  ## Raises `IOError` when it has some but does not take ours: the document would
  ## come out on another paper, turned, or in another number.
  result = @[]
  let size = ask(nil, nil, 0)
  if size < DmCopies + sizeof(int16): return
  result = newSeq[uint64](size div 8 + 1)             # aligned for the fields
  if ask(addr result[0], nil, DmOut) < 0: raise newException(IOError, Refused)
  let bytes = cast[ptr UncheckedArray[uint8]](addr result[0])
  template put(offset, bit, value: int) =
    cast[ptr int16](addr bytes[offset])[] = int16(value)
    let fields = cast[ptr uint32](addr bytes[DmFields])
    fields[] = fields[] or uint32(bit)
  put DmOrientation, 1, (if job.landscape: 2 else: 1)
  if job.paperCode > 0: put DmPaperSize, 2, job.paperCode
  put DmCopies, 0x100, clamp(job.copies, 1, 999)
  if ask(addr result[0], addr result[0], DmIn or DmOut) < 0:
    raise newException(IOError, Refused)

func printsAsItIs(job: PrintJob, width, height: float32): bool =
  ## Whether a printer without settings prints `job` right: one upright copy on
  ## the paper that is in it, `width` by `height` points.
  const Off = 6'f32                                   # A4 and Letter differ by 17
  result = job.copies <= 1 and not job.landscape
  for page in job.pages:
    if abs(page.width - width) > Off or abs(page.height - height) > Off: result = false

when defined(windows):
  import std/widestrs
  import sdl3
  import ../graphics/image

  type
    Handle = pointer
    PrinterInfo4 {.bycopy.} = object
      name, server: WideCString
      attributes: uint32
    DocInfo {.bycopy.} = object
      size: cint
      docName, output, dataType: WideCString
      kind: uint32
    BitmapInfo {.bycopy.} = object
      size: uint32
      width, height: int32
      planes, bitCount: uint16
      compression, sizeImage: uint32
      xPels, yPels: int32
      used, important: uint32
      colors: array[4, uint8]

  const
    EnumLocal = 2'u32 or 4'u32    # PRINTER_ENUM_LOCAL, PRINTER_ENUM_CONNECTIONS
    LogPixelsX = 88.cint
    LogPixelsY = 90.cint
    PhysicalWidth = 110.cint
    PhysicalHeight = 111.cint
    PhysicalOffsetX = 112.cint
    PhysicalOffsetY = 113.cint
    Halftone = 4.cint
    SrcCopy = 0x00CC0020'u32

  {.push stdcall, importc, dynlib: "winspool.drv".}
  proc EnumPrintersW(flags: uint32, name: WideCString, level: uint32, buf: pointer,
                     size: uint32, needed, count: ptr uint32): int32
  proc GetDefaultPrinterW(buf: pointer, size: ptr uint32): int32
  proc OpenPrinterW(name: WideCString, h: ptr Handle, defaults: pointer): int32
  proc ClosePrinter(h: Handle): int32
  proc DocumentPropertiesW(wnd, printer: Handle, name: WideCString, dmOut, dmIn: pointer,
                           mode: uint32): int32
  {.pop.}
  {.push stdcall, importc, dynlib: "gdi32".}
  proc CreateDCW(driver, device, port: WideCString, mode: pointer): Handle
  proc DeleteDC(dc: Handle): int32
  proc GetDeviceCaps(dc: Handle, index: cint): cint
  proc StartDocW(dc: Handle, info: ptr DocInfo): cint
  proc EndDoc(dc: Handle): cint
  proc AbortDoc(dc: Handle): cint
  proc StartPage(dc: Handle): cint
  proc EndPage(dc: Handle): cint
  proc SetStretchBltMode(dc: Handle, mode: cint): cint
  proc StretchDIBits(dc: Handle, x, y, w, h, sx, sy, sw, sh: cint, bits, info: pointer,
                     usage, rop: uint32): cint
  {.pop.}

  proc systemPrinters*(): seq[string] =
    ## Names of the installed printers.
    result = @[]
    var needed, count = 0'u32
    discard EnumPrintersW(EnumLocal, nil, 4, nil, 0, addr needed, addr count)
    if needed == 0: return
    # aligned for the records at its start; the names follow in the same memory
    var buf = newSeq[uint64](needed div 8 + 1)
    if EnumPrintersW(EnumLocal, nil, 4, addr buf[0], needed, addr needed, addr count) == 0:
      return
    let infos = cast[ptr UncheckedArray[PrinterInfo4]](addr buf[0])
    for i in 0 ..< int(count):
      if infos[i].name != nil: result.add $infos[i].name

  proc defaultPrinter*(): string =
    ## "" when there is none.
    result = ""
    var size = 0'u32
    discard GetDefaultPrinterW(nil, addr size)
    if size == 0: return
    var buf = newSeq[Utf16Char](size)
    if GetDefaultPrinterW(addr buf[0], addr size) != 0: result = $cast[WideCString](addr buf[0])

  proc deviceMode(job: PrintJob, printer: string, name: WideCString): seq[uint64] =
    ## See `driverSettings`.
    var h: Handle = nil
    if OpenPrinterW(name, addr h, nil) == 0:
      raise newException(IOError, "Cannot open the printer " & printer)
    defer: discard ClosePrinter(h)
    job.driverSettings(proc(output, input: pointer, mode: uint32): int32 =
      DocumentPropertiesW(nil, h, name, output, input, mode))

  proc drawPage(dc: Handle, page: PdfPage): bool =
    let img = imageFromMemory(page.png)
    let surf = convertSurface(img.surface, PIXELFORMAT_XRGB8888)
    if surf == nil: return false
    defer: destroySurface(surf)
    var info = BitmapInfo(size: 40, width: surf.w, height: -surf.h, planes: 1, bitCount: 32)
    discard SetStretchBltMode(dc, Halftone)
    # the canvas is the whole sheet; the device begins where the printer can print
    StretchDIBits(dc, -GetDeviceCaps(dc, PhysicalOffsetX), -GetDeviceCaps(dc, PhysicalOffsetY),
                  GetDeviceCaps(dc, PhysicalWidth), GetDeviceCaps(dc, PhysicalHeight),
                  0, 0, surf.w, surf.h, surf.pixels, addr info, 0, SrcCopy) > 0

  proc sendToPrinter*(job: PrintJob) =
    ## Prints the pages. Raises `IOError`.
    let printer = if job.printer.len > 0: job.printer else: defaultPrinter()
    if printer.len == 0: raise newException(IOError, "There is no printer")
    let name = newWideCString(printer)
    let title = newWideCString(job.title)
    let output = newWideCString(job.outputFile)
    var mode = job.deviceMode(printer, name)
    let dc = CreateDCW(newWideCString("WINSPOOL"), name, nil,
                       if mode.len > 0: addr mode[0] else: nil)
    if dc == nil: raise newException(IOError, "Cannot open the printer " & printer)
    defer: discard DeleteDC(dc)
    template points(size, dpi: cint): float32 =
      float32(GetDeviceCaps(dc, size)) * 72 / float32(max(GetDeviceCaps(dc, dpi), 1))
    if mode.len == 0 and not job.printsAsItIs(points(PhysicalWidth, LogPixelsX),
                                              points(PhysicalHeight, LogPixelsY)):
      raise newException(IOError, Refused)
    var info = DocInfo(size: cint(sizeof(DocInfo)), docName: title)
    if job.outputFile.len > 0: info.output = output
    if StartDocW(dc, addr info) <= 0:
      raise newException(IOError, "The printer " & printer & " does not take the document")
    for page in job.pages:
      var ok = false
      try: ok = StartPage(dc) > 0 and dc.drawPage(page) and EndPage(dc) > 0
      except ImageError: ok = false
      if not ok:
        discard AbortDoc(dc)
        raise newException(IOError, "The printer " & printer & " stopped")
    if EndDoc(dc) <= 0: raise newException(IOError, "The printer " & printer & " stopped")

else:
  import std/[osproc, os, streams, strtabs, tempfiles, monotimes, times]
  import std/posix except Time
  import ../private/safefile

  const MaxOutput = 1 shl 20      # more than any list of printers

  proc runTool(cmd: string, args: openArray[string], ms: int): tuple[output: string, code: int] =
    ## Runs a CUPS program in English; `code` is not 0 when it is missing, fails
    ## or takes too long (a print server that does not answer).
    result = ("", -1)
    try:
      var env = newStringTable(modeCaseSensitive)
      for k, v in envPairs(): env[k] = v
      env["LC_ALL"] = "C"
      let p = startProcess(cmd, args = args, env = env, options = {poUsePath, poStdErrToStdOut})
      defer: p.close()
      p.inputStream.close()                   # nobody answers a question
      # read while it runs: a full pipe would stop it
      let deadline = getMonoTime() + initDuration(milliseconds = ms)
      template left(): int = int((deadline - getMonoTime()).inMilliseconds)
      var buf = newString(4096)
      while left() > 0:
        var fd = TPollfd(fd: p.outputHandle, events: POLLIN)
        if poll(addr fd, 1, max(left(), 0).cint) <= 0: continue     # a signal, or too late
        let n = read(p.outputHandle, addr buf[0], buf.len)
        if n == 0 or (n < 0 and errno != EINTR): break
        if n > 0 and result.output.len < MaxOutput: result.output.add buf.substr(0, n - 1)
      while p.running and left() > 0: sleep 2
      if p.running:
        p.kill()
        discard p.waitForExit()
        return ("no answer from " & cmd, -1)
      result.code = p.peekExitCode()
    except OSError, IOError: result = (cmd & " is not installed", -1)

  proc systemPrinters*(): seq[string] =
    ## Names of the installed printers; empty without CUPS.
    result = @[]
    let (output, code) = runTool("lpstat", ["-e"], 3000)
    if code != 0: return
    for line in output.splitLines:
      let name = line.strip
      if name.len > 0 and ' ' notin name: result.add name

  proc defaultPrinter*(): string =
    ## "" when there is none.
    result = ""
    let (output, code) = runTool("lpstat", ["-d"], 3000)
    let at = output.find("destination: ")
    if code == 0 and at >= 0: result = output.substr(at + "destination: ".len).splitLines[0].strip

  proc sendToPrinter*(job: PrintJob) =
    ## Prints the pages. Raises `IOError`.
    let (f, path) =
      try: createTempFile("nimvcl_print_", ".pdf")
      except OSError as e: raise newException(IOError, e.msg)
    defer: discard tryRemoveFile(path)          # lp has its own copy by then
    var isOpen = true
    try:
      let data = pdfDocument(job.pages, job.title)
      isOpen = false
      f.writeAndClose(data, path)               # raises: a cut file is not printed
    finally:
      if isOpen: f.close()
    var args = @["-n", $clamp(job.copies, 1, 999)]
    if job.printer.len > 0: args.add ["-d", job.printer]
    if job.title.len > 0: args.add ["-t", job.title.multiReplace(("\n", " "), ("\r", " "), ("\0", " "))]
    if job.media.len > 0: args.add ["-o", "media=" & job.media]
    args.add ["-o", "fit-to-page", absolutePath(path)]
    let (output, code) = runTool("lp", args, 60_000)
    if code != 0: raise newException(IOError, "Printing failed: " & output.strip)
