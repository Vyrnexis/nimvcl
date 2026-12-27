## Printer, PDF files and PrintDialog. No real printer is ever used: `lp` and
## `lpstat` are replaced by scripts, and nothing prints on Windows.

import std/[unittest, os, strutils, tempfiles]
import nimvcl
import nimvcl/graphics/pdf
import nimvcl/platform/printing {.all.}
import nimvcl/dsl/[props_std, nfm]
import ./filelimit

when defined(linux):
  from std/posix import pipe, close, read
  import nimvcl/private/safefile

let work = createTempDir("nimvcl_printer_", "")
let red = rgb(255, 0, 0)

proc twoPages(p: Printer) =
  p.beginDoc()
  p.canvas.fillRect(rectF(0, 0, 96, 96), red)
  p.canvas.drawText("First", font(size = 12), 200, 200, clBlack)
  p.newPage()
  p.canvas.fillRect(rectF(96, 96, 96, 96), red)
  p.endDoc()

suite "printer":
  test "a PDF file with two pages":
    let p = newPrinter("Zoë's \u{1F600} report")
    p.fileName = work / "two.pdf"
    p.resolution = 96
    p.twoPages()
    check not p.printing and p.pageNumber == 2
    let s = readFile(p.fileName)
    check s.startsWith("%PDF-1.5") and s.endsWith("%%EOF\n")
    check "/Count 2" in s and "/MediaBox [0 0 595.28 841.89]" in s
    check "<FEFF005A006F00EB00270073" in s and "D83DDE00" in s
    # every entry of the table points at its object
    let table = parseInt(s.substr(s.rfind("startxref") + 10).splitLines[0])
    let rows = s.substr(table).splitLines
    check rows[0] == "xref" and rows[1] == "0 10"
    for i in 1 .. 9:
      let at = parseInt(rows[2 + i].substr(0, 9))
      check s.substr(at).startsWith($i & " 0 obj\n")
      check rows[2 + i].len == 19                 # and the line end: 20 bytes
    let pages = p.pageImages
    check pages.len == 2 and pages[0].width == 794 and pages[0].height == 1123
    check pages[0].getPixel(50, 50) == red and pages[0].getPixel(100, 100) == clWhite
    check pages[1].getPixel(50, 50) == clWhite and pages[1].getPixel(100, 100) == red
    when defined(linux):
      if findExe("pdftoppm").len > 0:             # what another program sees
        check execShellCmd("pdftoppm -r 96 -png " & quoteShell(p.fileName) & " " &
                           quoteShell(work / "seen")) == 0
        let seen = loadImage(work / "seen-2.png")
        check seen.getPixel(140, 140) == red and seen.getPixel(50, 50) == clWhite

  test "paper, orientation and resolution":
    let p = newPrinter()
    p.paperSize = pzLetter
    check p.pageRect == rectF(0, 0, 816, 1056)
    p.orientation = pgLandscape
    check p.pageRect.w == 1056 and p.contentRect == rectF(48, 48, 960, 720)
    p.margin = -4
    check p.contentRect == p.pageRect
    p.margin = 1e9
    check p.contentRect.w >= 0 and p.contentRect.h >= 0
    p.resolution = 100000
    check p.resolution == 600
    p.resolution = 1
    check p.resolution == 72
    p.fileName = work / "wide.pdf"
    p.beginDoc()
    check p.printing and p.pageNumber == 1
    expect PrintError: p.beginDoc()
    expect PrintError: p.paperSize = pzA4
    p.canvas.fillRect(rectF(1000, 0, 56, 56), red)
    p.endDoc()
    check "/MediaBox [0 0 792.00 612.00]" in readFile(p.fileName)
    check p.pageImages[0].getPixel(760, 10) == red

  test "outside a document, aborted, and a file that cannot be written":
    let p = newPrinter()
    expect PrintError: discard p.canvas
    expect PrintError: p.newPage()
    expect PrintError: p.endDoc()
    p.resolution = 72
    p.fileName = work / "none.pdf"
    p.beginDoc()
    p.newPage()
    p.abort()
    p.abort()
    check not p.printing and p.pageImages.len == 0 and not fileExists(p.fileName)
    p.fileName = work / "missing" / "x.pdf"
    p.beginDoc()
    expect PrintError: p.endDoc()
    check not p.printing
    p.fileName = work / "again.pdf"
    p.beginDoc()
    p.endDoc()
    check fileExists(p.fileName)

  when defined(linux):
    test "a pipe behind a file descriptor link receives the output":
      var ends: array[2, cint]
      require pipe(ends) == 0
      defer:
        discard close(ends[0])
        discard close(ends[1])
      writeFileAtomic("/proc/self/fd/" & $ends[1], "%PDF")
      var data = newString(4)
      check read(ends[0], addr data[0], 4) == 4 and data == "%PDF"

  test "a PDF that cannot be written completely keeps the old file":
    when defined(linux):
      let dir = work / "full"
      createDir dir
      let p = newPrinter()
      p.resolution = 72
      p.fileName = dir / "doc.pdf"
      writeFile(p.fileName, "old")
      for limit in [0, 100]:                # at the flush, and part way through
        p.beginDoc()
        p.canvas.fillRect(rectF(0, 0, 96, 96), red)
        var failed = false
        withFileLimit limit:
          try: p.endDoc()
          except PrintError: failed = true
        check failed and not p.printing
        check readFile(p.fileName) == "old"
      var left = 0
      for _ in walkDir(dir): inc left
      check left == 1
      createSymlink("doc.pdf", dir / "link.pdf")
      p.fileName = dir / "link.pdf"
      p.beginDoc()
      p.endDoc()
      check symlinkExists(p.fileName) and readFile(dir / "doc.pdf").startsWith("%PDF")
      if fileExists("/dev/full"):           # not a file: written into, not replaced
        p.fileName = "/dev/full"
        p.beginDoc()
        expect PrintError: p.endDoc()

  test "a document dropped half way frees its page":
    proc drop() =
      let p = newPrinter()
      p.resolution = 72
      p.beginDoc()
      p.canvas.drawText("x", font(size = 12), 0, 0, clBlack)
    drop()
    GC_fullCollect()

  test "a picture that is not a page":
    expect ImageError: discard pdfDocument([PdfPage(png: "nonsense", width: 10, height: 10)])
    let good = newImage(20, 20, red).pagePng
    for n in [8, 33, 40, good.len - 20]:                  # cut off
      let cut = good.substr(0, n - 1)
      try: check pdfDocument([PdfPage(png: cut, width: 10, height: 10)]).endsWith("%%EOF\n")
      except ImageError: discard
    expect ImageError: discard pdfDocument([PdfPage(png: good.substr(0, 32), width: 10, height: 10)])
    for bad in [0'f32, -1, NaN, Inf]:
      expect ImageError: discard pdfDocument([PdfPage(png: good, width: bad, height: 10)])
      expect ImageError: discard pdfDocument([PdfPage(png: good, width: 10, height: bad)])

  test "pictures compressed here":
    # the fixed codes, checked with zlib: a literal, repeats of every size and place
    check zlibRgb([], 3).toHex == "7801030000000001"
    check zlibRgb([1'u8, 2, 3], 3).toHex == "78016364620600000D0007"
    # an RGBA file goes the same way; another program reads it back
    let img = newImage(301, 200, clWhite)
    img.drawOn(proc(c: Canvas) =
      c.fillEllipse(rectF(20, 20, 250, 150), linearGradient(0, 0, 301, 0, red, rgb(0, 0, 255)))
      c.drawText("Text", font(size = 40), 90, 60, clBlack))
    for y in 180 ..< 200:                          # noise: hardly any repeats
      for x in 0 ..< 301: img.setPixel(x, y, rgb((x * 7919 + y * 104729) mod 251, x mod 256, y))
    writeFile(work / "rgba.pdf", pdfDocument([PdfPage(png: img.encode, width: 301, height: 200)]))
    when defined(linux):
      if findExe("pdfimages").len > 0:              # the picture itself, not resampled
        check execShellCmd("pdfimages -png " & quoteShell(work / "rgba.pdf") & " " &
                           quoteShell(work / "rgba")) == 0
        let seen = loadImage(work / "rgba-000.png")
        check seen.width == 301 and seen.height == 200
        var wrong = 0
        for y in 0 ..< 200:
          for x in 0 ..< 301:
            if seen.getPixel(x, y) != img.getPixel(x, y): inc wrong
        check wrong == 0

  when defined(windows):
    test "through the Windows printer that makes a file":
      const ToFile = "Microsoft Print to PDF"
      if ToFile in systemPrinters():
        let output = work / "gdi.pdf"
        sendToPrinter(PrintJob(printer: ToFile, title: "nimvcl test", copies: 1, paperCode: 9,
          landscape: true, outputFile: output, pages: @[
            PdfPage(png: newImage(300, 200, red).pagePng, width: 841.89, height: 595.28)]))
        var waited = 0
        while waited < 10_000 and (not fileExists(output) or getFileSize(output) == 0):
          sleep 100
          waited += 100
        check readFile(output).startsWith("%PDF")
      expect IOError:
        sendToPrinter(PrintJob(printer: "no such printer", copies: 1))
  else:
    proc tool(name, body: string) =
      let path = work / "bin" / name
      createDir path.parentDir
      writeFile(path, "#!/bin/sh\n" & body)
      setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec})

    let oldPath = getEnv("PATH")

    test "printing through lp":
      putEnv("PATH", work / "bin" & ":" & oldPath)
      defer: putEnv("PATH", oldPath)
      let log = quoteShell(work / "args.txt")
      let copy = quoteShell(work / "sent.pdf")
      tool "lpstat", """
if [ "$1" = -e ]; then echo Office; echo Home_2; else echo "system default destination: Home_2"; fi
"""
      tool "lp", "printf '%s\\n' \"$@\" > " & log & "\nfor f; do :; done\ncp \"$f\" " & copy & "\n"
      check systemPrinters() == @["Office", "Home_2"] and defaultPrinter() == "Home_2"
      let p = newPrinter("Bill; rm -rf $HOME\nx")
      p.resolution = 72
      p.printerName = "Office"
      p.copies = 3
      p.paperSize = pzLegal
      p.twoPages()
      let args = readFile(work / "args.txt").splitLines
      check args[0 .. 9] == @["-n", "3", "-d", "Office", "-t", "Bill; rm -rf $HOME x", "-o",
                              "media=Legal", "-o", "fit-to-page"]
      check "/Count 2" in readFile(work / "sent.pdf")
      check not fileExists(args[10])               # the temporary file is gone

      tool "lp", "echo 'lp: Error - no default destination available.' >&2; exit 1\n"
      p.beginDoc()
      var message = ""
      try: p.endDoc()
      except PrintError as e: message = e.msg
      check "no default destination" in message and not p.printing
      tool "lpstat", "echo 'lpstat: Bad file descriptor'; exit 1\n"
      check systemPrinters().len == 0 and defaultPrinter() == ""
      tool "lpstat", "echo 'no system default destination'\n"
      check defaultPrinter() == ""
      # more than a pipe holds
      tool "lpstat", "i=0; while [ $i -lt 9000 ]; do echo Printer_$i; i=$((i+1)); done\n"
      check systemPrinters().len == 9000
      # it waits for an answer nobody gives, then goes on
      tool "lpstat", "read x; echo Office\n"
      check systemPrinters() == @["Office"]
      tool "lpstat", "exec sleep 20\n"
      check systemPrinters().len == 0

    test "a PDF that was cut off is not sent to lp":
      when defined(linux):
        putEnv("PATH", work / "bin" & ":" & oldPath)
        defer: putEnv("PATH", oldPath)
        let ran = work / "ran"
        tool "lp", ": > " & quoteShell(ran) & "\n"
        let p = newPrinter()
        p.resolution = 72
        p.beginDoc()
        var message = ""
        withFileLimit 0:
          try: p.endDoc()
          except PrintError as e: message = e.msg
        check "cannot write" in message and not fileExists(ran)

    test "without CUPS":
      putEnv("PATH", work / "empty")
      defer: putEnv("PATH", oldPath)
      check systemPrinters().len == 0 and defaultPrinter() == ""
      let p = newPrinter()
      p.resolution = 72
      p.beginDoc()
      expect PrintError: p.endDoc()

suite "settings of a Windows printer":
  # a stand-in for the driver: the size it tells, and the calls that fail
  const
    Size = 220
    Good = 1'i32                                   # IDOK
  type Buffer = ptr UncheckedArray[uint8]
  func short(p: pointer, at: int): int = int(cast[ptr int16](addr cast[Buffer](p)[at])[])

  test "the settings of the job reach the driver, and the rest stays":
    var modes: seq[uint32] = @[]
    let job = PrintJob(landscape: true, paperCode: 11, copies: 3)
    let got = job.driverSettings(proc(output, input: pointer, mode: uint32): int32 =
      modes.add mode
      if output == nil: return Size
      if input == nil:
        cast[Buffer](output)[Size - 1] = 77          # the driver's own part
        cast[Buffer](output)[DmFields + 1] = 0x80
      Good)
    check modes == @[0'u32, DmOut, DmIn or DmOut] and got.len * 8 >= Size
    let p = cast[Buffer](addr got[0])
    check short(p, DmOrientation) == 2 and short(p, DmPaperSize) == 11 and short(p, DmCopies) == 3
    check p[DmFields] == 3 and p[DmFields + 1] == 0x81 and p[Size - 1] == 77

  test "a driver that fails is an error, not other settings":
    for bad in [DmOut, DmIn or DmOut]:
      var message = ""
      try:
        discard PrintJob(copies: 1).driverSettings(
          proc(output, input: pointer, mode: uint32): int32 =
            (if mode == bad: -1'i32 elif output == nil: Size else: Good))
      except IOError as e: message = e.msg
      check message == "The printer does not accept these settings"

  test "without settings only what the printer does anyway is printed":
    for size in [-1'i32, 0, DmCopies]:
      check PrintJob(copies: 1).driverSettings(
        proc(output, input: pointer, mode: uint32): int32 = size).len == 0
    const (W, H) = (595.28'f32, 841.89'f32)          # A4
    let page = PdfPage(width: W, height: H)
    var job = PrintJob(copies: 1, paperCode: 9, pages: @[page, page])
    check job.printsAsItIs(W, H) and job.printsAsItIs(595, 842)
    check not job.printsAsItIs(612, 792) and not job.printsAsItIs(H, W)
    job.copies = 2
    check not job.printsAsItIs(W, H)
    job.copies = 1
    job.landscape = true
    check not job.printsAsItIs(W, H) and not job.printsAsItIs(H, W)

suite "print dialog":
  setup: Application.init()

  proc dialog(names: seq[string], default = ""): PrintDialog =
    result = newPrintDialog()
    result.listPrinters = proc(): tuple[names: seq[string], default: string] = (names, default)

  test "it shows the printer's settings and gives back the choices":
    let p = newPrinter()
    let d = dialog(@["Office", "Home"], "Home")
    d.maxPage = 12
    d.copies = 2
    let f = d.newPrintDialogForm(p)
    defer: f.freeWindow()
    check f.printers.items.len == 3 and f.printers.items[2] == "Save as PDF" and f.printers.itemIndex == 1
    check not f.file.enabled and f.copies.value == 2 and f.last.value == 12
    check not f.some.checked and not f.first.enabled
    f.printers.itemIndex = 0
    f.paper.itemIndex = ord(pzLetter)
    f.landscape.checked = true
    f.some.checked = true
    f.first.value = 3
    f.last.value = 5
    f.copies.value = 4
    f.ok.click()
    check f.modalResult == mrOk
    d.apply(f, p)
    check p.printerName == "Office" and p.fileName == "" and p.copies == 4
    check p.paperSize == pzLetter and p.orientation == pgLandscape
    check d.includes(3) and d.includes(5) and not d.includes(6) and not d.includes(2)

  test "saving as PDF":
    let p = newPrinter()
    let d = dialog(@[])
    let f = d.newPrintDialogForm(p)
    defer: f.freeWindow()
    check f.printers.itemIndex == 0 and f.file.enabled and not f.copies.enabled
    check f.ok.caption == "Save" and not f.some.visible
    f.file.onBrowse = proc(s: FileNameEdit, chosen: var string): bool = false
    f.ok.click()                                   # asks for a name; cancelled
    check f.modalResult == mrNone
    f.file.fileName = "report"
    f.ok.click()
    check f.modalResult == mrOk
    d.apply(f, p)
    check p.fileName == "report.pdf" and d.includes(99)

  test "it asks before it replaces a file":
    let p = newPrinter()
    let f = dialog(@[]).newPrintDialogForm(p)
    defer: f.freeWindow()
    let there = work / "there.pdf"
    writeFile(there, "old")
    var asked = 0
    proc save(answer: Key): ModalResult =
      f.modalResult = mrNone
      let countAsked = addr asked
      Application.queue(proc() {.closure, gcsafe.} =
        {.cast(gcsafe).}:
          let q = modalForm()
          if q != nil:
            inc countAsked[]
            if answer == Key('y'):
              for c in q.children:
                if c of Button and c.caption == "Yes": Button(c).click()
            else:
              Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: q.win.id,
                                                 key: answer)))
      f.ok.click()
      Application.processMessages()
      f.modalResult
    f.file.fileName = there
    check save(keyEscape) == mrNone and asked == 1
    check save(keyEnter) == mrNone and asked == 2        # No is the default
    check save(Key('y')) == mrOk and asked == 3
    f.file.fileName = work / "there"                     # it gets the extension
    check save(keyEscape) == mrNone and asked == 4
    f.file.fileName = work / "new"
    check save(keyEscape) == mrOk and asked == 4
    # the save dialog asked itself, but only about the name chosen there
    f.file.onBrowse = proc(s: FileNameEdit, chosen: var string): bool =
      chosen = there
      true
    f.file.button.click()
    check save(keyEscape) == mrOk and asked == 4
    f.file.onBrowse = proc(s: FileNameEdit, chosen: var string): bool =
      chosen = work / "there"
      true
    f.file.button.click()
    check save(keyEscape) == mrNone and asked == 5

  test "the wrong way round, and no printer at all":
    let p = newPrinter()
    let d = dialog(@["Office"], "gone")
    d.maxPage = 9
    d.printRange = prPageNums
    d.fromPage = 8
    d.toPage = 2
    let f = d.newPrintDialogForm(p)
    defer: f.freeWindow()
    f.ok.click()
    check f.modalResult == mrNone and f.problem.caption.len > 0
    let none = dialog(@[])
    none.allowFile = false
    let g = none.newPrintDialogForm(p)
    defer: g.freeWindow()
    check not g.ok.enabled and g.problem.caption.len > 0

  test "form file":
    let f = newForm()
    defer: f.free()
    f.name = "Main"
    let d = newPrintDialog(f)
    d.name = "Print1"
    d.maxPage = 7
    d.allowFile = false
    let g = loadNfm(formToNfm(f))
    defer: g.free()
    let e = PrintDialog(g.findComponent("Print1"))
    check e.maxPage == 7 and not e.allowFile and e.copies == 1

removeDir(work)
