# RichView

A read-only rich document viewer with vertical scrolling. It displays a
`RichDocument` made of headings, paragraphs, bulleted list items and fenced code
blocks, with bold, italic, underlined, struck out and coloured text, code chips
and clickable links.

## Quick example

```nim
let view = newRichView(form, left = 16, top = 16, width = 420, height = 280)
view.document = RichDocument(blocks: @[
  RichBlock(kind: rbHeading, level: 1, runs: @[
    RichRun(text: "Release notes")]),
  RichBlock(kind: rbParagraph, runs: @[
    RichRun(text: "Use "),
    RichRun(text: "nimvcl", styles: {rsCode}),
    RichRun(text: " with "),
    RichRun(text: "bold", styles: {rsBold}),
    RichRun(text: " and "),
    RichRun(text: "clickable links", styles: {rsLink}, href: "https://github.com/Vyrnexis/nimvcl"),
    RichRun(text: ".")]),
  RichBlock(kind: rbListItem, runs: @[
    RichRun(text: "Word-wrapped layout with automatic vertical scrollbar.")]),
  RichBlock(kind: rbCodeBlock, code: "import nimvcl\nApplication.run(newForm())")
])
view.onLinkClick = proc(sender: Control, href: string) =
  echo "clicked link: ", href
```

## Document types

| Type | Fields / Values | Description |
|---|---|---|
| `RichDocument` | `blocks: seq[RichBlock]` | Top-level document |
| `RichBlock` | `kind: RichBlockKind`, `level: int`, `runs: seq[RichRun]`, `code: string`, `hangIndent: float32` | One block; `level` (1..4) scales headings, `code` holds raw text for `rbCodeBlock`, `hangIndent` is where wrapped lines and the text after a tab start |
| `RichBlockKind` | `rbParagraph`, `rbHeading`, `rbListItem`, `rbCodeBlock` | Block layout kind |
| `RichRun` | `text: string`, `styles: set[RichRunStyle]`, `href: string`, `color`, `background: Color`, `image: Image`, `imageHeight: float32` | Inline styled text span; a transparent colour (the default) means the theme's. An `image` is drawn instead of the text, at `imageHeight` or its own size; `text` is then what is copied |
| `RichRunStyle` | `rsBold`, `rsItalic`, `rsCode`, `rsLink`, `rsUnderline`, `rsStrikeOut` | Inline styles (`rsCode` draws a pill chip; `rsLink` underlines and highlights on hover) |

## Common properties

| Name | Type | Description |
|---|---|---|
| `document` | `RichDocument` | Document to render; scrolls to the top, unless `followEnd` is on and the view is at the end |
| `markdown` | `seq[string]` | The document as lines of Markdown, also in the designer; a plain string can be assigned too |
| `markerText` | string | Label in the marker line, see [below](#a-log-or-chat) |
| `scrollY` | float32 | Vertical scroll offset in logical pixels |
| `padding` | `Spacing` / float32 | Inner padding around the document (default `12` px; accepts a single `float32` for uniform padding) |
| `color` | Color | Own background color; defaults to `theme.surface` |
| `font` | `FontSpec` | Base body font; headings and code blocks scale from it |

## Events

| Event | Signature | Description |
|---|---|---|
| `onLinkClick` | `proc(sender: Control, href: string)` | Fired when the user clicks a `rsLink` run or activates the focused link with `Enter` or `Space` |
| `onLinkHover` | `proc(sender: Control, href: string)` | The mouse moved onto a link, or off it (`href` is then `""`); use it to show the address |

## Methods

| Method | Description |
|---|---|
| `ensureLayout()` | Lays out new blocks, or all when the width or a font changed |
| `appendBlock(blk)`, `appendBlocks(blocks)` | Add blocks at the end; the others are not laid out again and the visible text stays in place |
| `clear()` | Removes all blocks |
| `blockCount` | Number of blocks |
| `followEnd` | Stay at the end while blocks are added, if the end is in view (default `false`) |
| `maxBlocks` | Drop the oldest blocks above this number; `0` keeps all (default) |
| `scrollToEnd()` | Shows the end |
| `setMarker()`, `clearMarker()`, `hasMarker` | The marker line below what is there now |
| `selectedLinkBounds()` | `Option[Slice[float64]]` with the top and bottom of the link Enter would open, including wrapped lines. Returns `none` when no link is in the viewport. |
| `linkAt(x, y)` | Returns the `href` at client coordinates `(x, y)`, or `""` |

## Selecting text

Drag, double click for a word, triple click for a block, or Shift+click. With the
keyboard: `Shift` with the arrows, `Home` and `End` (`Ctrl+Shift` for words and
the whole text), `Ctrl+A` and `Ctrl+C`. A right click shows the usual menu.

| Name | Description |
|---|---|
| `selText` | The selected text, without formatting |
| `hasSelection`, `selStartPos`, `selEndPos` | What is selected; a position is `(line, col)`, where a line is a block and `col` a byte index |
| `select(first, last)`, `selectAll()`, `clearSelection()` | Change the selection |
| `copyToClipboard()` | Copies the selected text |
| `onSelectionChange` | Event: the selection changed |

## Finding text

```nim
let bar = newFindBar(form)
bar.textView = view            # or in the designer
bar.findEdit.setFocus()
```

The bar marks all matches in the view, counts them and goes from one to the next;
`F3` and `Shift+F3` do the same in the view. Closing the bar removes the marks.
From code: `find(text, opts)`, `findNext(forward = true)`, and `find("")` to end.

## A log or chat

```nim
view.followEnd = true
view.maxBlocks = 5000
view.appendBlock RichBlock(hangIndent: 110, runs: @[
  RichRun(text: "12:01 ", color: view.theme.textMuted),
  RichRun(text: "ann\t", styles: {rsBold}, color: hex"#2563eb"),
  RichRun(text: "hello")])
```

The view follows new blocks while its end is visible. After scrolling up it
stays where it is, also when old blocks are dropped. The cost of adding a block
does not grow with their number. `document` returns a copy of everything, so use
`blockCount` to count.

The tab and `hangIndent` make a column: the message and its wrapped lines start
110 px from the left.

`setMarker` draws a line below the last block, for example when the window loses
the focus, so the user sees what is new. Calling it again moves the line. It
shows only when another block follows.

## Rendering Markdown (`parseMarkdown`)

`nimvcl/controls/markdown` (re-exported by `nimvcl`) converts Markdown strings
into a `RichDocument` via `parseMarkdown(src: string): RichDocument`, and also
exports `parseInlineRuns(text, baseStyles = {}): seq[RichRun]`:

````nim
let view = newRichView(form, left = 16, top = 16, width = 420, height = 280)
view.document = parseMarkdown("""
# Guide

Read the [Layout guide](../guide/layout.md) or use `setAnchorSide`.

- **Bold**, *italic*, and ***both*** inline spans
- Escaped characters like \*literal\*

```nim
echo "hello"
```
""")
view.onLinkClick = proc(sender: Control, href: string) =
  echo "link clicked: ", href
````

`parseMarkdown` supports ATX headings (`#`–`######`), paragraphs, unordered and
ordered lists, blockquotes (rendered in italic), horizontal rules (which end
the current paragraph), fenced code blocks (`` ``` `` or `~~~`), inline
`` `code` ``, `**bold**`, `*italic*`, `***bold italic***`, links
(`[label](href)`), and backslash escapes.

`onLinkClick` receives the raw `href` string; `RichView` does not open files
or web URLs itself. Inline image syntax (`![alt](path)`) is not rendered as an
embedded image: add a `RichRun` with an `image` for that.

## Emoji

Emoji are shown in colour when the system has a colour emoji font: Noto Color
Emoji on Linux, Segoe UI Emoji on Windows, Apple Color Emoji on macOS.
`setEmojiFont(path)` uses another font, and `setEmojiFont("")` turns them off.
Other controls draw the plain symbols of the text font.

## Links inside a scrolling page

When a page scrolls around a full-height `RichView`, use `selectedLinkBounds()`
on focus and after keyboard navigation to reveal just the link in the page.
The bounds are in document coordinates. Subtract `scrollPosY` from each end
to get offsets from the viewport top, then add the viewport’s position in
the page. Query again after scrolling or reflow. If the previous link has
scrolled away, Enter targets the first visible link.

## Tips

* Hovering a link switches the cursor to `crHand` and tints the link text.
* `Tab` focuses a `RichView` that has text. `Up`, `Down`, `PageUp`, `PageDown`, `Home` and `End` scroll; `Up` and `Down` stop at links on the way. `Left` and `Right` go to the previous or next link, and `Enter` or `Space` fires `onLinkClick`.
* `RichView` is a `TextView`, a `ScrollingControl` with `hScrollMode = sbmNever` and `vScrollMode = sbmAuto`: long code lines soft-wrap to the viewport width.
* Explicit `\n` characters inside a `RichRun.text` force a line break within the same block.

[Back to the index](../README.md)
