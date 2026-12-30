# CodeEdit

A source code editor (Delphi's SynEdit): monospace text with a gutter, syntax
highlighting, code folding, bracket matching, find and replace, auto-indent and
a buffer that opens very large files quickly. Use `Memo` for plain multi-line
text and `CodeEdit` for code. `examples/editor_demo.nim` is a small text editor
built from it (file tree, tabs, find bar, status bar).

## Quick example

```nim
let ed = newCodeEdit(form, "", 8, 8, 560, 380)
ed.align = alClient
ed.language = "nim"                  # or ed.highlighter = newNimHighlighter()
ed.text = "proc hello() =\n  echo \"hi\"\n"
ed.tabWidth = 2
ed.onCaretMove = proc(sender: Control, line, col: int) =
  echo "Ln ", line + 1, ", Col ", col + 1
ed.onModifiedChanged = proc(sender: Control) =
  echo "modified: ", CodeEdit(sender).modified

ed.addMarker(0, mkBreakpoint)        # an icon in the gutter
ed.find("echo")                      # selects the first match
ed.showFindBar(replace = true)       # Ctrl+H does the same
```

Opening and saving a file keeps the line endings and picks the language by
extension (see [File associations](#file-associations)).

```nim
let report = ed.loadFromFile("main.nim")     # LoadReport: lineEnding, invalidBytes, ...
echo ed.fileName, " ", ed.language, " ", report.lines, " lines"
ed.saveToFile()                              # back to the same name, same line endings
```

Positions are `(line, col)`, both **zero based**; `col` is a byte index in the
UTF-8 line (the status bar of an editor shows `line + 1`).

## Properties

| Name | Type | Description |
|---|---|---|
| `text` | string | All lines joined with `\n`; setting it clears history, markers and scroll |
| `lineCount` | int | Number of lines (a text ending in a newline has an empty last line) |
| `lineAt(i)` | string | One line, no terminator |
| `color` | Color | Own editor background (the gutter is a shade of it); default `theme.surface`. Syntax token colors are kept, made readable on the fill |
| `font.color` | Color | Color of the plain text (VCL `Font.Color`); alpha 0 uses the theme's text color |
| `readOnly` | bool | No typing; programmatic edits and `text =` still work |
| `modified` | bool | Differs from the last `markSaved` / `saveToFile` / `loadFromFile`; assign `false` for `markSaved`, `true` to flag it without a change |
| `fileName` | string | Remembered name; setting it picks the language (see `autoHighlighter`) |
| `language` | string | `nim`, `json`, `xml`, `html`, `css`, `markdown` or `text` |
| `highlighter` | `Highlighter` | The language; nil is plain text. One highlighter per editor |
| `autoHighlighter` | bool | `fileName` / `loadFromFile` choose the language (default true) |
| `caretPos` | `CodePos` | `(line, col)`; setting expands folds and scrolls |
| `selection` | `Selection` | `sel(anchor, caret)`; `select(a, b)` is the same |
| `selectedText`, `hasSelection` | | The primary selection (see also multi-cursor methods below) |
| `borderStyle` | `BorderStyle` | `bsSingle` (default) or `bsNone`: no border, no focus ring and square corners, so the control can sit flush in a panel |
| `tabWidth` | int | Width of a TAB in cells (default 4) |
| `insertSpaces` | bool | Tab and indentation insert spaces (default) or TABs |
| `wordWrap` | bool | Long lines go on in further rows, see below (default false) |
| `showMinimap` | bool | A small overview of the text at the right edge; click or drag it to scroll (default false) |
| `showWhitespace` | bool | Dots for spaces, arrows for TABs |
| `showLineNumbers` | bool | The number column of the gutter (default true) |
| `showIndentGuides` | bool | Thin vertical lines in the indentation (default true) |
| `highlightCurrentLine`, `highlightBrackets` | bool | Current line band, matching bracket boxes (default true) |
| `folding` | bool | Fold column and folding (default true) |
| `foldKinds` | `set[FoldKind]` | `fkIndent`, `fkBrackets`, `fkMarkers`; default depends on the language |
| `markerColumn` | bool | Always show the marker column (it also appears while markers exist) |
| `overwrite` | bool | Overwrite mode with a block caret (Insert key) |
| `lineComment` | string | Prefix of Ctrl+/; default: the highlighter's `commentToken` (`#` for Nim) |
| `indentAfter` | string | Characters that make Enter indent one more level (`:=([{` for Nim, `([{` otherwise) |
| `lineEnding` | `LineEnding` | `leLF` or `leCRLF`, written by `saveToFile` |
| `encoding` | `TextEncoding` | `teUtf8`, `teUtf16LE`, `teUtf16BE`, `teWindows1252`, `teLatin1`, `teLatin9` used by `saveToFile` / `saveCopyTo` (`encodingName(ed.encoding)` gives the display name); setting it marks the text modified without changing it, and turns `hasBom` on for UTF-16 and off otherwise. Assigning `text` goes back to UTF-8 |
| `hasBom` | bool | The file started with a byte order mark; saving writes it again |
| `ensureTrailingNewline` | bool | `saveToFile` adds a final newline when missing (default false: the file is written as read) |
| `topLine`, `visibleRowCount` | int | First line in view, rows that fit |
| `rowHeight`, `charWidth`, `gutterWidth` | float32 | Metrics in logical pixels |
| `font` | `FontSpec` | Default: the theme's monospace font (bundled Noto Sans Mono) |
| `markerPainter` | `MarkerPainter` | Draws your own marker icons (return false for the built-in one) |
| `gotoLineDialog` | `proc(e: CodeEdit)` | What Ctrl+G does; default asks with `inputQuery` |
| `stickyScroll` | bool | Pins the header lines of the enclosing blocks at the top of the view; click one to go there. Uses the fold regions, so needs `folding` (default false) |
| `stickyMaxLines` | int | The most pinned rows, outermost kept (default 5) |
| `hoverDelay` | float | Rest delay in seconds before `onHover` fires (default `0.4`; `0` fires immediately on mouse move) |
| `autoComplete` | bool | Automatically open the completion list while typing (default false) |
| `autoCompleteMin` | int | Minimum prefix characters before `autoComplete` opens (default 3) |
| `completionTriggers` | string | Characters that immediately open completion when `autoComplete` is on (default `"."`) |
| `wordCompletion` | bool | Include identifiers near the caret in completion items (default false) |

Long lines scroll horizontally. With `wordWrap = true` they go on in further rows
instead, broken after a blank where there is one and indented like the line. The
text itself is not changed, and the line numbers still count lines. Up, Down,
Home and End then go by rows (press Home or End again for the whole line);
`rowsOfLine(line)` tells how many rows a line takes.

## Events

| Event | Description |
|---|---|
| `onChange` | The text changed (once per operation) |
| `onCaretMove(sender, line, col)` | The caret moved |
| `onModifiedChanged` | `modified` changed |
| `onOverwriteChange` | Insert toggled overwrite mode |
| `onGutterClick(sender, line, area, button, handled)` | A click on the marker column (`gaMarkers`) or on a line number (`gaNumbers`). Set `handled = true` to skip the default (selecting the line); an IDE toggles a breakpoint here |
| `onLinesMove(e, first, last, nbFirst, nbLast, up)` | Lines are about to swap places with the block next to them (Alt+Up, Alt+Down) |
| `onCtrlClick(e, line, col)` | Ctrl+click on an identifier; while it is set, Ctrl+hover shows a hand |
| `onHover(e, pos, area, pt)` | The mouse rested over text (`haText`) or the gutter (`haGutter`) for `hoverDelay` seconds; `pt` is in editor coordinates |
| `onHoverEnd(e)` | Fired once when an active hover ends (mouse moved to another position, left the control, scrolled, clicked, or a key was pressed) |
| `onCompletion(e, prefix, items)` | Fills `items` (`seq[CompletionItem]`) for the built-in completion list |
| `onCompletionAccept(e, item)` | Fired after a completion item is inserted |

Attach a `PopupMenu` with `attachPopupMenu(ed, menu)`: a right click moves the
caret first unless it lands inside the selection.

## Methods

| Method | Description |
|---|---|
| `loadFromFile(path)`, `loadFromFile(path, encoding)`, `saveToFile(path = "")`, `saveCopyTo(path)` | Files; encoding detected on load (or forced to reopen with encoding), line endings, BOM and trailing newline preserved |
| `markSaved()` | Declare the text saved |
| `gotoLine(line, col = 0)` | Caret there (clamped), folds expanded, line centred when it was out of view |
| `ensureVisible(line, col = 0, center = false)` | Scroll without moving the caret |
| `replaceRange(a, b, text, keepSelection = false)`, `insertAt(pos, text)` | Edit from outside the way the user would: one undo step, repaint, `onChange`. The caret ends after the new text, or with `keepSelection` the selection stays (shifted along with the text). Returns false when read-only or nothing changes |
| `beginUndoGroup()`, `endUndoGroup()` | Make every edit in between one undo step (they nest) |
| `touched(follow = true)` | After you changed `model` directly: resync, repaint and fire `onChange`, `onCaretMove`, `onModifiedChanged` |
| `undo()`, `redo()`, `cutToClipboard()`, `copyToClipboard()`, `pasteFromClipboard()`, `selectAll()` | Without a selection copy and cut take the whole line, including any rows folded under it |
| `deleteSelection()`, `pasteText(text)` | Delete and paste without touching the clipboard; one undo step each, also with several carets. `deleteSelection` returns false when nothing is selected |
| `indent()`, `outdent()`, `toggleComment()`, `duplicateLine()`, `deleteLine()`, `moveLineUp()`, `moveLineDown()` | Line commands; one undo step each |
| `foldAll()`, `unfoldAll()`, `foldCaret()`, `unfoldCaret()`, `toggleFold(line)` | Folding; `isFolded(line)`, `canFold(line)`, `isLineVisible(line)` |
| `setSearch(pattern, opts)`, `find(pattern, opts, forward)`, `findNext()`, `findPrev()` | Search from the caret, wrapping; the match is selected |
| `replaceCurrent(text)`, `replaceAll(pattern, text, opts)` | Replace; `replaceAll` is one undo step and returns the count |
| `showFindBar(replace = false)`, `hideFindBar()`, `findBarVisible`, `findBar` | The built-in find bar |
| `addMarker(line, kind)`, `removeMarker`, `toggleMarker`, `hasMarker`, `clearMarkers([kind])`, `markerLines(kind)`, `nextMarker(kind, fromLine)` | Gutter markers |
| `setDecorations(layer, items)`, `clearDecorations(layer)`, `decorations(layer)`, `decorationsAt(pos)` | Layered range decorations (error/warning/info wavy squiggles, underlines, backgrounds) that track edits and undo |
| `setSyntaxStyles(styles)`, `clearSyntaxStyles()`, `hasCustomSyntaxStyles()`, `syntaxStyles()` | Override the theme's syntax highlighting palette (`SyntaxStyles`, `TokenStyle`, `syntaxStylesFor`) persistently across theme changes until cleared |
| `checkHover()`, `endHover()`, `isHovering()`, `hoverPos()` | Programmatic hover helpers |
| `posAtPoint(x, y)`, `pointOfPos(pos)`, `caretRect` | Hit testing in client coordinates |
| `showCompletion()`, `showCompletion(items)`, `hideCompletion()`, `completionVisible` | Built-in completion popup. A handler that has to wait for its items leaves `items` empty and calls `showCompletion(items)` later; the answer is dropped when the caret has left the word or the list was dismissed |
| `stickyHeaders` | The header lines pinned for the current scroll position |
| `addCaret(pos, anchor)`, `extraCarets`, `extraCaretCount`, `hasMultipleCarets`, `clearExtraCarets()` | Secondary carets (multi-cursor); typing, Enter, Tab, Backspace, Delete, clipboard and arrow/Home/End/Page keys act on all carets as one undo step |
| `selectNextOccurrence()`, `splitSelectionIntoLines()` | Multi-cursor commands (Ctrl+D and Ctrl+Shift+L) |
| `setExtraCarets(carets)` | Replaces all secondary carets with a `seq`/array of `ExtraCaret(pos, anchor)` in one pass: positions are snapped, overlapping carets merge, and the selection is announced once (cheaper than `addCaret` per caret when restoring many). An empty list is `clearExtraCarets` |
| `cancelChord()` | Forgets a pending Ctrl+K chord. A host that consumes the chord's second key itself calls this, or the next Ctrl+key would be taken as that second key |
| `searchAborted` | True when the last search, count or replace met a line where the regex gave up (step budget), so the result may be incomplete. Replace All then changes nothing |
| `model`, `foldMap` | The underlying `CodeModel` and `FoldMap` for advanced use |

Sticky scroll (`stickyScroll = true`) keeps the header lines of the blocks that
enclose the top of the view pinned there, nested ones stacked and at most
`stickyMaxLines` of them. Clicking a pinned line goes to it. It is built on the
fold regions, so `folding` must stay on.

The undo history lives in `ed.model`. A new model keeps `DefaultMaxUndo` (10,000)
steps; `ed.model.maxUndoSteps` reads the limit and `ed.model.maxUndoSteps = n`
changes it (at least 1). While `model.onSplice` runs, `spliceKind`,
`spliceStepId` and `spliceOpIndex` say which history operation causes the change,
and `isLiveStep(id)` tells whether a step is still in the history.

`SearchOptions` has `ignoreCase`, `wholeWord` and `regex`. A bad regular
expression makes `find` return false (the find bar shows "Invalid pattern").

The regular expressions come from a built-in engine (`minire`; `std/re` needs
PCRE at run time) that works on one line at a time: literals, `.`, classes
`[a-z_]` / `[^...]`, `\d \w \s` and their negations, `\b \B`, `^ $`, groups
`( )` and `(?: )`, `|`, greedy and lazy quantifiers (`* + ? {n,m}`, `*?` ...)
and the escapes `\t \n \r \xHH \uHHHH`. No backreferences, lookaround or
possessive quantifiers. Matching time grows with pattern size times line length,
so nested repetition such as `(a|aa)+$` is safe and a group that can match
nothing (`(a*)*b`) works. **Whole word** means the match does not start or end
inside a word, so it also works for patterns that begin or end with punctuation.
F3 and Replace step past an empty match, Find Previous visits every position,
and **Replace All** builds the new text once: one undo step, fast on a 40,000
line file.

## Keys

| Keys | Action |
|---|---|
| Arrows, Ctrl+Left / Right | Move; by word with Ctrl. Shift extends |
| Home | First non-blank, then column 0 |
| End, Ctrl+Home, Ctrl+End, PgUp, PgDn | As usual; Ctrl+Up / Down scroll |
| Ctrl+A, Ctrl+Z, Ctrl+Y, Ctrl+Shift+Z | Select all, undo, redo |
| Ctrl+X / C / V, Ctrl+Insert, Shift+Insert, Shift+Delete | Clipboard |
| Ctrl+D | Select the word under the caret, then add the next occurrence as a secondary caret |
| Ctrl+Shift+D | Duplicate the line (or the selected lines) |
| Ctrl+Shift+L | Split a multi-line selection into one caret per line |
| Ctrl+Shift+K | Delete the line(s) |
| Alt+Up / Alt+Down | Move the line(s); a folded block moves as a whole |
| Tab, Shift+Tab | Indent and outdent; Tab on a caret inserts up to the next tab stop |
| Backspace | In the indentation: back to the previous tab stop |
| Enter | Keeps the indentation; one more level after `:` `=` or an open bracket (not after `==`, `+=`, nor inside a comment or string); between `(` `)`, `[` `]`, `{` `}` it opens a three-line block |
| Ctrl+Enter | Insert a new line below without splitting the current line |
| Ctrl+/ | Toggle the line comment |
| Ctrl+Space | Open the completion list (when `onCompletion` or `wordCompletion` is enabled) |
| Ctrl+Shift+[ / ] | Fold / unfold the region around the caret |
| Ctrl+K Ctrl+0 / Ctrl+K Ctrl+J | Fold all / unfold all |
| Ctrl+K Ctrl+C / Ctrl+K Ctrl+U | Comment / uncomment |
| Ctrl+F, Ctrl+H | Find bar, find and replace bar |
| F3, Shift+F3 | Next / previous match |
| Ctrl+G | Go to line (`line` or `line:column`) |
| Insert | Overwrite mode |
| Esc | Close the completion list, collapse extra carets, or close the find bar |

Mouse: click, Shift+click, Alt+click (add a secondary caret or remove an extra
caret clicked), double click (word) and triple click (line), both
extend by words or lines while dragging, drag with auto-scroll, wheel
(Shift = horizontal). A click on the gutter selects the line (drag for more); a
click on a fold chevron or on the "..." pill of a folded line folds or unfolds.

## The find bar

`showFindBar` (Ctrl+F) puts a small card at the top right of the text area: the
find field (Enter next, Shift+Enter previous), toggles for match case (Alt+C),
whole word (Alt+W) and regular expression (Alt+R), a counter ("3 of 12",
"No results"), previous / next / close buttons and, with the replace row open
(Ctrl+H), the replace field with "Replace" (Enter) and "All" (Ctrl+Enter).
While it is open every match in view is highlighted. Typing searches as you type
from the start of the current selection. The bar is a `FindBar` container
(`ed.findBar`); it only reports through callbacks, `CodeEdit` does the work.
A standalone `FindBar` placed on a form can also bind directly to a `CodeEdit`
by setting `findBar.editor = ed` (in code or in the Object Inspector).

## Markers

```nim
ed.addMarker(12, mkBreakpoint)       # kinds: mkBookmark, mkInfo, mkWarning,
ed.addMarker(20, mkError)            #   mkBreakpoint, mkError, mkCurrent,
ed.addMarker(31, mkCurrent)          #   mkUser0 .. mkUser3
ed.onGutterClick = proc(sender: Control, line: int, area: GutterArea,
                        button: MouseButton, handled: var bool) =
  if area == gaMarkers:
    CodeEdit(sender).toggleMarker(line, mkBreakpoint)
    handled = true
```

Markers follow their line when lines are inserted or removed above them; a line
deleted with Ctrl+Shift+K takes its markers along, lines merged away by other
edits hand theirs to the surviving line. `mkCurrent` also tints the line.

## Range decorations and hover

Layered range decorations (`DecorationKind`: `dkSquiggleError`,
`dkSquiggleWarning`, `dkSquiggleInfo`, `dkUnderline`, `dkBackground`) paint
squiggles, underlines or background spans over `startPos ..< endPos` (empty
ranges highlight one character) and shift/shrink/drop automatically on edits
and undo:

```nim
ed.setDecorations("lsp", @[
  Decoration(
    startPos: (line: 4, col: 2),
    endPos: (line: 4, col: 9),
    kind: dkSquiggleError,
    tip: "undeclared identifier: 'foo'"
  )
])
ed.onHover = proc(e: CodeEdit, pos: CodePos, area: HoverArea, pt: PointF) =
  for d in e.decorationsAt(pos):
    if d.tip.len > 0: echo d.tip
```

Passing a `color` with alpha `0` uses the default palette colour for that
`DecorationKind`. `setDecorations(layer, @[])` or `clearDecorations(layer)`
removes only that layer; `text =` and `loadFromFile` clear all layers.

## Completion

Provide completion items through `onCompletion` and/or enable `wordCompletion`
for nearby document identifiers. Each `CompletionItem` has `text` (shown and
matched), `insertText` (`""` inserts `text`), `detail` (muted label at the
right), and `kind: CompletionKind` (`ckVariable`, `ckFunction`, `ckType`,
`ckField`, `ckConstant`, `ckKeyword`, `ckModule`, `ckText`):

```nim
ed.autoComplete = true
ed.wordCompletion = true
ed.onCompletion = proc(e: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
  items.add CompletionItem(text: "println", insertText: "echo ",
                           detail: "write a line", kind: ckFunction)
ed.onCompletionAccept = proc(e: CodeEdit, item: CompletionItem) =
  echo "inserted ", item.text
```

## File associations

With `autoHighlighter` enabled, setting `fileName` or loading a file selects
Nim (`.nim`, `.nims`, `.nimble`), JSON (`.json`), XML (`.xml`), HTML
(`.html`, `.htm`), CSS (`.css`) or Markdown (`.md`, `.markdown`). Extensions
ignore case. Other files open as plain text. Use `languageForFile(path)` for
the language name or `guessHighlighter(path)` for a fresh lexer. HTML script
and style contents stay plain text. The lexers colour incomplete input and do
not validate files.

## Tips

* **Theme**: syntax colours come from `syntaxStylesFor(theme)`, so switching
  between `themeLight()` and `themeDark()` repaints in the matching palette
  unless a custom palette was applied with `setSyntaxStyles(styles)` (call
  `clearSyntaxStyles()` to follow the theme again).
* **Large files**: only the rows in view are measured and painted, positions
  are float64 and the buffer is a line array that loads 100 MB / 2 million
  lines in about a second (release build). Highlighting is incremental. When
  the view jumps more than 5000 lines past what has been lexed, the visible
  lines are painted from an approximate lex of the lines around them
  (`approximateHighlight` tells) until a background pass catches up; documents
  over 150,000 lines are not warmed up in the background and become exact only
  when scrolled through. Individual lines longer than `highlighter.maxLineBytes`
  (default `DefaultMaxLexLineBytes`, 32 KiB; `<= 0` disables the guard) fall
  back to a single plain `tkText` token covering the whole line without
  splitting UTF-8 codepoints, preserving source bytes. The multiline state
  policy is configurable via `highlighter.longLineStatePolicy`
  (`llspPreserve` keeps the incoming state by default; `llspReset` resets it
  to `0`). The same guard applies to cache fills, direct `lexLine` calls on
  `NimHighlighter` / base `Highlighter`, far-jump approximate lexing and
  sticky scroll headers. Folding is switched off above 500,000 lines (the
  region scan is a full pass per edit). Measured in release on a 2,000,000 line
  file: paint after a jump to the end 4 ms, wheel scrolling 4 ms per frame,
  typing in the middle 4 ms.
* **Folded lines** never hold the caret: moving into them, a search hit,
  `gotoLine` or `caretPos =` unfold first; folding with the caret inside moves
  it to the header.
* **Caret blink** repaints only the caret rectangle (partial repaint).
* **IME**: the composition is drawn inline at the caret and underlined.
* **Non-ASCII**: ASCII characters are placed by arithmetic (advance times
  column); other text is measured. Every codepoint counts as one cell for
  `Up` / `Down` and the status column, so wide CJK characters shift visual
  columns slightly.
* `CodeEdit` is built on `ScrollingControl`; the highlighter, fold map and
  searcher are separate modules (`highlight`, `nimlexer`, `folding`, `search`)
  that need no window and are documented in their module comments.

[Back to the index](../README.md)
