# DiffView

A read-only, side-by-side comparison of two texts. Both halves share one pair of
scroll bars and the same aligned rows, so unequal line lengths and inserted or
deleted lines stay in step. Lines carry line numbers and optional syntax colours,
and the words that changed inside a modified line are highlighted. A header with
**Previous** and **Next** buttons moves between changes. `DiffView` subclasses
`ScrollingControl`.

## Quick example

```nim
let diff = newDiffView(form, 8, 8, 760, 400)
diff.align = alClient
diff.setTexts(readFile("old.nim"), readFile("new.nim"),
              leftCaption = "old.nim", rightCaption = "new.nim",
              lexer = newNimHighlighter())
echo diff.changeCount, " changes"      # also selects the first one
```

The control takes focus. F7 jumps to the next change and Shift+F7 to the
previous one; the arrow keys, PageUp, PageDown, Home and End scroll.

## Properties

| Name | Type | Description |
|---|---|---|
| `comparison` | `LineDiff` | The aligned result currently shown (read only) |
| `changeCount` | int | Number of contiguous changes |
| `currentChange` | int | The selected change, one based; zero if the texts are identical |
| `leftCaption`, `rightCaption` | string | Captions given to `setTexts` / `setComparison` (read only) |

## Methods

| Method | Description |
|---|---|
| `setTexts(oldText, newText, leftCaption = "Old", rightCaption = "New", lexer = nil)` | Compares two texts with `lineDiff` and shows the result; scrolls to the first change. `lexer` is a `Highlighter` for the syntax colours (nil is plain text) |
| `setComparison(data: LineDiff, leftCaption, rightCaption, lexer)` | Shows a `LineDiff` you computed yourself |
| `nextChange()`, `previousChange()` | Select and scroll to the following or preceding change |

## Selecting text

Drag, double click for a word, triple click for a line, or Shift+click. With the
keyboard: `Shift` with the arrows, `Home` and `End` (`Ctrl+Shift` for words and
the whole text), `Ctrl+A` and `Ctrl+C`. A right click shows the usual menu.
Text is selected in one half at a time, without the empty rows.

| Name | Description |
|---|---|
| `selText` | The selected text, without formatting |
| `hasSelection`, `selStartPos`, `selEndPos` | What is selected; a position is `(line, col)`, where a line is a source line of the half that was clicked and `col` a byte index |
| `select(first, last)`, `selectAll()`, `clearSelection()` | Change the selection |
| `copyToClipboard()` | Copies the selected text |
| `onSelectionChange` | Event: the selection changed |

## Finding text

```nim
let bar = newFindBar(form)
bar.textView = view            # or in the designer
bar.findEdit.setFocus()
```

The bar marks all matches in the half with the selection, counts them and goes from one to the next;
`F3` and `Shift+F3` do the same in the view. Closing the bar removes the marks.
From code: `find(text, opts)`, `findNext(forward = true)`, and `find("")` to end.

## Comparing without a control

`lineDiff` is pure Nim and needs no SDL, so it also works in tools and tests.
`import nimvcl/controls/linediff`.

```nim
let d = lineDiff("a\nb\nc\n", "a\nB\nc\n")
for row in d.rows:
  if row.changed:
    echo row.left, " -> ", row.right      # -1 marks a filler (no line on that side)
echo d.changes                            # first aligned row of each change
```

| Name | Description |
|---|---|
| `lineDiff(oldText, newText): LineDiff` | Aligns two texts line by line. CRLF and LF are treated alike, and invalid UTF-8 is repaired |
| `LineDiff` | `left`, `right`: the lines of each text; `rows: seq[DiffRow]`: the aligned rows; `changes: seq[int]`: the first row of each contiguous change |
| `DiffRow` | `left`, `right`: zero-based line index on that side, `-1` for a filler; `changed: bool`; `leftSpans`, `rightSpans`: the changed words |
| `DiffSpan` | `(first, stop)`: a half-open byte range within the source line |

[Back to the index](../README.md)
