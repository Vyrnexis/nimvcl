# Printer and PrintDialog

`Printer` draws pages with the same `Canvas` a control paints with, then prints
them or saves them as a PDF file (Delphi's `Printer`). `PrintDialog` asks the user
for the printer, paper, copies and pages (`TPrintDialog`).

In the NimRAD Tool Palette, `PrintDialog` lives under **Dialogs**.

## Quick example

```nim
let printer = newPrinter("Shopping list")
let dialog = newPrintDialog(form)
if dialog.execute(printer):
  let lines = @["Bread", "Milk", "Apples"]
  let f = font(size = 12)
  printer.beginDoc()
  let page = printer.contentRect              # the sheet without its margins
  var y = page.y
  for line in lines:
    let h = printer.canvas.fontMetrics(f).lineHeight
    if y + h > page.bottom:
      printer.newPage()
      y = page.y
    printer.canvas.drawText(line, f, page.x, y, clBlack)
    y += h
  printer.endDoc()                            # prints, or writes the PDF file
```

Without the dialog, `printer.fileName = "list.pdf"` writes a file, and an empty
`printerName` means the system's default printer.

## Printer

Coordinates are logical pixels, 96 to the inch, from the corner of the sheet: text
of size 12 is as large as in a window at normal scale. Everything in
[painting](../guide/painting.md) works, paths and images included.

| Name | Description |
|---|---|
| `newPrinter(title = "")` | `title` is shown in the print queue |
| `beginDoc()`, `newPage()`, `endDoc()` | A document of one or more pages. Nothing is sent before `endDoc` |
| `abort()` | Throws the document away |
| `canvas` | Draws on the current page; ask for it again after `newPage` |
| `pageRect`, `contentRect` | The sheet, and the sheet without `margin` |
| `margin` | Default 48, half an inch. Most printers cannot print the outer quarter inch |
| `paperSize` | `pzA4` (default), `pzA3`, `pzA5`, `pzLetter`, `pzLegal` |
| `orientation` | `pgPortrait` or `pgLandscape` |
| `resolution` | Dots per inch, 72 to 600 (default 300) |
| `printerName`, `copies` | Where to, and how often |
| `fileName` | Not empty: write this PDF file instead |
| `printing`, `pageNumber` | Whether a document is open, and its page |
| `pageImages` | The finished pages as [images](image.md), for a preview |
| `systemPrinters()`, `defaultPrinter()` | The system's printers |

When saving a PDF, `endDoc` writes a temporary file in the destination directory
and checks the final write before replacing the old file. The directory must be
writable. A failed write leaves the previous PDF intact.

Errors, such as a missing printer, raise `PrintError`. Drawing code that can fail
should call `abort` in that case, or the next `beginDoc` raises `PrintError` too.

## PrintDialog

`execute(printer)` returns true when the user chose Print or Save, and puts the
choices into `printer`. It does not print. It asks before it takes the name of a
PDF file that exists; `Printer` itself replaces the file without a question.

| Persisted property | Type | Description |
|---|---|---|
| `title` | `string` | Window title (empty: "Print") |
| `allowFile` | `bool` | Offer "Save as PDF" among the printers (default true) |
| `copies` | `int` | Copies, 1 to 999 |
| `minPage`, `maxPage` | `int` | The pages there are; `maxPage` 0 hides the choice of pages |
| `printRange` | `PrintRange` | `prAllPages` or `prPageNums` |
| `fromPage`, `toPage` | `int` | The pages the user chose |

`dialog.includes(page)` tells whether the user wants a page.

## Tips

* Linux and macOS print through CUPS (its `lp` program), Windows through GDI.
* A page is a picture, so text in the PDF file cannot be selected or searched.
* `beginDoc` to `endDoc` runs on the UI thread, about a tenth of a second for each
  A4 page.

[Back to the index](../README.md)
