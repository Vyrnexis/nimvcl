# RichView

A read-only rich document viewer with vertical scrolling. It displays a
`RichDocument` made of headings, paragraphs, bulleted list items and fenced code
blocks, with inline bold, italic, code chips and clickable links.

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
| `RichBlock` | `kind: RichBlockKind`, `level: int`, `runs: seq[RichRun]`, `code: string` | One block; `level` (1..4) scales headings, `code` holds raw text for `rbCodeBlock` |
| `RichBlockKind` | `rbParagraph`, `rbHeading`, `rbListItem`, `rbCodeBlock` | Block layout kind |
| `RichRun` | `text: string`, `styles: set[RichRunStyle]`, `href: string` | Inline styled text span |
| `RichRunStyle` | `rsBold`, `rsItalic`, `rsCode`, `rsLink` | Inline styles (`rsCode` draws a pill chip; `rsLink` underlines and highlights on hover) |

## Common properties

| Name | Type | Description |
|---|---|---|
| `document` | `RichDocument` | Document to render; resets scroll position to the top |
| `scrollY` | float32 | Vertical scroll offset in logical pixels |
| `padding` | `Spacing` / float32 | Inner padding around the document (default `12` px; accepts a single `float32` for uniform padding) |
| `color` | Color | Own background color; defaults to `theme.surface` |
| `font` | `FontSpec` | Base body font; headings and code blocks scale from it |

## Events

| Event | Signature | Description |
|---|---|---|
| `onLinkClick` | `proc(sender: Control, href: string)` | Fired when the user clicks a `rsLink` run or activates the focused link with `Enter` or `Space` |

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
| `linkAt(x, y)` | Returns the `href` at client coordinates `(x, y)`, or `""` |

## A log or chat

```nim
view.followEnd = true
view.maxBlocks = 5000
view.appendBlock RichBlock(runs: @[
  RichRun(text: "<ann> ", styles: {rsBold}), RichRun(text: "hello")])
```

The view follows new blocks while its end is visible. After scrolling up it
stays where it is, also when old blocks are dropped. The cost of adding a block
does not grow with their number. `document` returns a copy of everything, so use
`blockCount` to count.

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
`` `code` ``, `**bold**`, `*italic*`, `***bold italic***`, `[label](href)`
links, and backslash escapes.

`onLinkClick` receives the raw `href` string; `RichView` does not open files
or web URLs itself. Inline image syntax (`![alt](path)`) is not rendered as an
embedded image.

## Tips

* Hovering a link switches the cursor to `crHand` and tints the link text.
* When the document contains links, `Tab` focuses the `RichView`, arrow keys move the focus ring between links (scrolling them into view), and `Enter` or `Space` fires `onLinkClick`.
* `RichView` subclasses `ScrollingControl` with `hScrollMode = sbmNever` and `vScrollMode = sbmAuto`: long code lines soft-wrap to the viewport width.
* Explicit `\n` characters inside a `RichRun.text` force a line break within the same block.

[Back to the index](../README.md)
