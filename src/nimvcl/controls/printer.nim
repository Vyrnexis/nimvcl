## `Printer` and `PrintDialog` (Delphi's `Printer` and `TPrintDialog`): draw pages
## with the same `Canvas` a control uses, then print them or save them as PDF.
##
## A page is a picture of `resolution` dots per inch. Nothing is sent before
## `endDoc`. UI thread only.

import std/[math, os]
import ../graphics/[image, imagecanvas, pdf]
import ../platform/printing
import ../private/safefile
import ../core/[component, form]
import ../dsl/formmacro
import ./[common, label, button, checkbox, combobox, spinedit, pathedit, dialogs]

export printing.systemPrinters, printing.defaultPrinter

type
  PrintError* = object of CatchableError

  PageOrientation* = enum pgPortrait, pgLandscape
  PaperSize* = enum pzA4, pzA3, pzA5, pzLetter, pzLegal

  Printer* = ref object
    ## See `newPrinter`.
    title*: string                 ## of the document, shown in the print queue
    printerName*: string           ## "": the system's default printer
    fileName*: string              ## not empty: write this PDF file instead of printing
    copies*: int
    fPaper: PaperSize
    fOrientation: PageOrientation
    fResolution: int
    fMargin: float32
    fPrinting: bool
    fPage: ImageCanvas             ## the page being drawn
    fDone: seq[PdfPage]

const
  PrinterDpi = 96'f32              # logical pixels per inch, as on the screen
  PaperInches: array[PaperSize, tuple[w, h: float32]] = [
    (210 / 25.4, 297 / 25.4), (297 / 25.4, 420 / 25.4), (148 / 25.4, 210 / 25.4),
    (8.5'f32, 11'f32), (8.5'f32, 14'f32)]
  MediaNames: array[PaperSize, string] = ["A4", "A3", "A5", "Letter", "Legal"]
  PaperCodes: array[PaperSize, int] = [9, 8, 11, 1, 5]      # DMPAPER_...

proc fail(msg: string) {.noreturn.} = raise newException(PrintError, msg)

proc newPrinter*(title = ""): Printer =
  ## A4 or Letter are not guessed: set `paperSize`. 300 dots per inch, margins of
  ## half an inch.
  Printer(title: title, copies: 1, fResolution: 300, fMargin: 48)

func printing*(p: Printer): bool = p.fPrinting
  ## Between `beginDoc` and `endDoc` or `abort`.

func pageNumber*(p: Printer): int = (if p.fPrinting: p.fDone.len + 1 else: p.fDone.len)
  ## The page being drawn, counted from 1; after `endDoc` the number of pages.

proc idle(p: Printer) =
  if p.fPrinting: fail("The document has begun already")

func paperSize*(p: Printer): PaperSize = p.fPaper
proc `paperSize=`*(p: Printer, v: PaperSize) =
  ## Not while a document is being drawn (`PrintError`), like the next two.
  p.idle()
  p.fPaper = v

func orientation*(p: Printer): PageOrientation = p.fOrientation
proc `orientation=`*(p: Printer, v: PageOrientation) =
  p.idle()
  p.fOrientation = v

func resolution*(p: Printer): int = p.fResolution
proc `resolution=`*(p: Printer, v: int) =
  ## Dots per inch, 72 to 600. An A4 page at 300 takes 35 MB while it is drawn.
  p.idle()
  p.fResolution = clamp(v, 72, 600)

func margin*(p: Printer): float32 = p.fMargin
proc `margin=`*(p: Printer, v: float32) =
  ## Space around `contentRect` in logical pixels (96 are an inch). Most printers
  ## cannot print the outer quarter inch.
  p.fMargin = if v > 0: v else: 0

func inches(p: Printer): tuple[w, h: float32] =
  result = PaperInches[p.fPaper]
  if p.fOrientation == pgLandscape: swap(result.w, result.h)

func pageRect*(p: Printer): RectF =
  ## The whole sheet in logical pixels, 96 to the inch: text of 12 is as large as
  ## in a window at normal scale.
  let s = p.inches
  rectF(0, 0, s.w * PrinterDpi, s.h * PrinterDpi)

func contentRect*(p: Printer): RectF =
  ## The sheet without its margins.
  let r = p.pageRect
  r.inflate(-min(p.fMargin, min(r.w, r.h) / 2))

proc canvas*(p: Printer): Canvas =
  ## Draws on the current page; (0, 0) is the corner of the sheet. Another one
  ## for each page. Raises `PrintError` outside a document.
  if not p.fPrinting: fail("Call beginDoc first")
  p.fPage.canvas

proc blankPage(p: Printer) =
  p.fPage.begin(clWhite)

proc finishPage(p: Printer) =
  p.fPage.finish()
  let s = p.inches
  p.fDone.add PdfPage(png: pagePng(p.fPage.image), width: s.w * 72, height: s.h * 72)

proc dropPage(p: Printer) =
  p.fPrinting = false
  if p.fPage != nil:
    p.fPage.close()
    p.fPage = nil

proc abort*(p: Printer) =
  ## Throws the document away; nothing is printed.
  p.dropPage()
  p.fDone = @[]

proc beginDoc*(p: Printer) =
  ## Starts a document with a blank page. Finish it with `endDoc` or `abort`.
  p.idle()
  p.fDone = @[]
  let s = p.inches
  let dpi = float32(p.fResolution)
  try:
    p.fPage = newImageCanvas(newImage(int(round(s.w * dpi)), int(round(s.h * dpi))),
                             dpi / PrinterDpi)
    p.blankPage()
  except CatchableError as e:
    p.dropPage()
    fail("Cannot make a page: " & e.msg)
  p.fPrinting = true

proc newPage*(p: Printer) =
  ## Finishes the page and starts a blank one. Raises `PrintError`; the document
  ## is over then.
  if not p.fPrinting: fail("Call beginDoc first")
  try:
    p.finishPage()
    p.blankPage()
  except CatchableError as e:
    p.abort()
    fail("Cannot finish the page: " & e.msg)

proc endDoc*(p: Printer) =
  ## Finishes the last page and prints the document, or writes `fileName`. Raises
  ## `PrintError`; the document is over then too. A file that cannot be written
  ## completely leaves the one already there as it was.
  if not p.fPrinting: fail("Call beginDoc first")
  try: p.finishPage()
  except CatchableError as e:
    p.abort()
    fail("Cannot finish the page: " & e.msg)
  p.dropPage()
  try:
    if p.fileName.len > 0: writeFileAtomic(p.fileName, pdfDocument(p.fDone, p.title))
    else:
      sendToPrinter(PrintJob(printer: p.printerName, title: p.title, copies: p.copies,
        media: MediaNames[p.fPaper], paperCode: PaperCodes[p.fPaper],
        landscape: p.fOrientation == pgLandscape, pages: p.fDone))
  except CatchableError as e: fail(e.msg)

proc pageImages*(p: Printer): seq[Image] =
  ## The finished pages as pictures, for a preview; all of them after `endDoc`.
  result = @[]
  for page in p.fDone: result.add imageFromMemory(page.png)

# ---------------------------------------------------------------- PrintDialog

type
  PrintRange* = enum prAllPages, prPageNums

  PrintDialog* = ref object of Component
    fTitle: string
    fCopies, fMinPage, fMaxPage, fFromPage, fToPage: int
    fPrintRange: PrintRange
    fAllowFile: bool
    listPrinters*: proc(): tuple[names: seq[string], default: string]
      ## Tests and programs with a list of their own replace the system's.

func title*(d: PrintDialog): string = d.fTitle
proc `title=`*(d: PrintDialog, v: string) = d.fTitle = v
func copies*(d: PrintDialog): int = d.fCopies
proc `copies=`*(d: PrintDialog, v: int) = d.fCopies = clamp(v, 1, 999)
func minPage*(d: PrintDialog): int = d.fMinPage
proc `minPage=`*(d: PrintDialog, v: int) = d.fMinPage = max(v, 0)
func maxPage*(d: PrintDialog): int = d.fMaxPage
proc `maxPage=`*(d: PrintDialog, v: int) =
  ## The last page there is; 0 hides the choice of pages.
  d.fMaxPage = max(v, 0)
func fromPage*(d: PrintDialog): int = d.fFromPage
proc `fromPage=`*(d: PrintDialog, v: int) = d.fFromPage = max(v, 0)
func toPage*(d: PrintDialog): int = d.fToPage
proc `toPage=`*(d: PrintDialog, v: int) = d.fToPage = max(v, 0)
func printRange*(d: PrintDialog): PrintRange = d.fPrintRange
proc `printRange=`*(d: PrintDialog, v: PrintRange) = d.fPrintRange = v
func allowFile*(d: PrintDialog): bool = d.fAllowFile
proc `allowFile=`*(d: PrintDialog, v: bool) =
  ## Offers "Save as PDF" among the printers.
  d.fAllowFile = v

func includes*(d: PrintDialog, page: int): bool =
  ## Whether the user wants this page.
  d.fPrintRange == prAllPages or (page >= d.fFromPage and page <= d.fToPage)

const PdfChoice = "Save as PDF"

form PrintDlgForm:
  width = 420; height = 300
  borderStyle = bsSingle
  position = poScreenCenter
  var hasFile, hasPages: bool
  var agreed: string       # the name chosen in the save dialog, which asks itself
  Label printerLbl: caption = "&Printer:"; left = 20; top = 24; autoSize = false; width = 96; height = 20
  ComboBox printers: style = csDropDownList; left = 120; top = 20; width = 280
  Label fileLbl: caption = "&File:"; left = 20; top = 60; autoSize = false; width = 96; height = 20
  FileNameEdit file: left = 120; top = 56; width = 280; saveMode = true; filter = "PDF files|pdf"
  Label paperLbl: caption = "P&aper:"; left = 20; top = 96; autoSize = false; width = 96; height = 20
  ComboBox paper: style = csDropDownList; left = 120; top = 92; width = 120
  CheckBox landscape: caption = "&Landscape"; left = 256; top = 96
  Label copiesLbl: caption = "&Copies:"; left = 20; top = 132; autoSize = false; width = 96; height = 20
  SpinEdit copies: left = 120; top = 128; width = 90; minValue = 1; maxValue = 999
  CheckBox some: caption = "Only pa&ges"; left = 20; top = 172
  SpinEdit first: left = 136; top = 168; width = 90
  Label toLbl: caption = "to"; left = 238; top = 172
  SpinEdit last: left = 268; top = 168; width = 90
  Label problem: left = 20; top = 206; autoSize = false; width = 380; height = 40; wordWrap = true; textRole = tcDanger
  Button ok: caption = "Print"; left = 208; top = 252; width = 92; isDefault = true
  Button cancel: caption = "Cancel"; left = 308; top = 252; width = 92; isCancel = true; modalResult = mrCancel

  proc sync(self: PrintDlgForm) =
    let toFile = self.hasFile and self.printers.itemIndex == self.printers.items.len - 1
    self.file.enabled = toFile
    self.fileLbl.enabled = toFile
    self.copies.enabled = not toFile
    self.copiesLbl.enabled = not toFile
    self.ok.caption = if toFile: "Save" else: "Print"
    self.ok.enabled = self.printers.itemIndex >= 0
    self.first.enabled = self.some.checked
    self.last.enabled = self.some.checked
    self.problem.caption = if self.printers.items.len == 0: "No printer was found." else: ""

proc pdfName(f: PrintDlgForm): string =
  ## The file the user chose, with the extension it gets.
  result = f.file.fileName
  if result.splitFile.ext.len == 0: result.add ".pdf"

proc browse(f: PrintDlgForm): bool {.discardable.} =
  result = f.file.browse()
  if result: f.agreed = f.file.fileName

proc newPrintDialogForm*(d: PrintDialog, p: Printer): PrintDlgForm =
  ## The dialog without showing it (tests, screenshots).
  let f = newPrintDlgForm()
  f.caption = if d.fTitle.len > 0: d.fTitle else: "Print"
  let (names, default) = if d.listPrinters != nil: d.listPrinters()
                         else: (systemPrinters(), defaultPrinter())
  f.hasFile = d.fAllowFile
  f.hasPages = d.fMaxPage > 0
  f.printers.items = if d.fAllowFile: names & PdfChoice else: names
  let wanted = if p.printerName.len > 0: p.printerName else: default
  f.printers.itemIndex = if p.fileName.len > 0 and d.fAllowFile: names.len
                         elif wanted in names: names.find(wanted)
                         elif f.printers.items.len > 0: 0
                         else: -1
  f.file.fileName = p.fileName
  f.paper.items = @MediaNames
  f.paper.itemIndex = ord(p.paperSize)
  f.landscape.checked = p.orientation == pgLandscape
  f.copies.value = d.fCopies
  let low = max(d.fMinPage, 1)
  let high = max(d.fMaxPage, low)
  for e in [f.first, f.last]:
    e.minValue = low
    e.maxValue = high
  f.first.value = if d.fFromPage > 0: d.fFromPage else: low
  f.last.value = if d.fToPage > 0: d.fToPage else: high
  f.some.checked = f.hasPages and d.fPrintRange == prPageNums
  for c in [Control(f.some), f.first, f.toLbl, f.last]: c.visible = f.hasPages
  f.printerLbl.focusControl = f.printers
  f.fileLbl.focusControl = f.file.edit
  f.paperLbl.focusControl = f.paper
  f.copiesLbl.focusControl = f.copies.edit
  f.file.button.onClick = proc(s: Control) = f.browse()
  f.printers.onChange = proc(s: Control) = f.sync()
  f.some.onChange = proc(s: Control) = f.sync()
  f.ok.onClick = proc(s: Control) =
    f.first.commitText()
    f.last.commitText()
    if f.file.enabled and f.file.fileName.len == 0:
      if not f.browse(): return
    if f.some.checked and f.first.value > f.last.value:
      f.problem.caption = "The first page comes after the last one."
      return
    if f.file.enabled:
      # differs from `agreed` too when only the extension was added
      let name = f.pdfName
      if name != f.agreed and fileExists(name) and
          messageDlg(extractFilename(name) & " already exists. Replace it?",
                     mtConfirmation, {mbYes, mbNo}, mbNo) != mrYes: return
    f.modalResult = mrOk
  f.sync()
  f

proc apply*(d: PrintDialog, f: PrintDlgForm, p: Printer) =
  ## Takes over what the user chose in the dialog.
  if f.file.enabled:
    p.fileName = f.pdfName
  else:
    p.fileName = ""
    p.printerName = f.printers.items[f.printers.itemIndex]
  p.paperSize = PaperSize(f.paper.itemIndex)
  p.orientation = if f.landscape.checked: pgLandscape else: pgPortrait
  d.fCopies = f.copies.value
  p.copies = d.fCopies
  d.fPrintRange = if f.some.checked: prPageNums else: prAllPages
  if f.some.checked:
    d.fFromPage = f.first.value
    d.fToPage = f.last.value

proc execute*(d: PrintDialog, printer: Printer): bool =
  ## Asks for the printer, paper, copies and pages. True when the user chose
  ## Print or Save; `printer` has the choices then. It does not print.
  if printer.printing: fail("The document has begun already")
  let f = d.newPrintDialogForm(printer)
  try:
    result = f.showModal() == mrOk
    if result: d.apply(f, printer)
  finally: f.freeWindow()

proc initPrintDialog*(d: PrintDialog, owner: Component = nil) =
  d.initComponent(owner)
  d.fCopies = 1
  d.fAllowFile = true

proc newPrintDialog*(owner: Component = nil): PrintDialog {.discardable.} =
  new result
  result.initPrintDialog(owner)
