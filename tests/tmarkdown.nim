## Tests for `MarkdownHighlighter` and `parseMarkdown` -> `RichView`.
import std/[unittest, os, strutils]
import nimvcl

if not existsEnv("SDL_VIDEO_DRIVER"): putEnv("SDL_VIDEO_DRIVER", "offscreen")
putEnv("SDL_RENDER_DRIVER", "software")

proc assertContiguous(line: string, toks: seq[Token]) =
  if line.len == 0:
    check toks.len == 0
    return
  check toks.len > 0
  check toks[0].start == 0
  for i in 0 ..< toks.len:
    check toks[i].len > 0
    if i > 0:
      check toks[i].start == toks[i - 1].stop
  check toks[^1].stop == line.len

suite "markdown highlighter":
  test "language detection picks markdown":
    check languageForFile("tutorial.md") == "markdown"
    check languageForFile("README.MARKDOWN") == "markdown"
    let hl = guessHighlighter("docs/tutorial.md")
    check hl != nil
    check hl.languageName == "markdown"

  test "lexes headings, lists, quotes, inline spans and code fences":
    let m = newCodeModel()
    m.setText("""# Welcome

> A helpful quote

- Item with `code`, **bold**, *italic*, and [Docs](https://example.com)
1. Numbered step

---

```nim
let x = 42
```

~~~
tilde fence
~~~
""")
    let hl = newMarkdownHighlighter(m)
    for lineIdx in 0 ..< m.lineCount:
      let text = m.line(lineIdx)
      let toks = hl.tokens(lineIdx)
      assertContiguous(text, toks)
    check hl.tokens(0)[0].kind == tkKeyword
    check hl.tokens(2)[0].kind == tkComment
    check hl.tokens(4)[0].kind == tkOperator
    check hl.tokens(5)[0].kind == tkOperator
    check hl.tokens(7)[0].kind == tkPunct
    check hl.tokens(9)[0].kind == tkPreproc
    check hl.tokens(10)[0].kind == tkString
    check hl.tokens(11)[0].kind == tkPreproc
    check hl.tokens(13)[0].kind == tkPreproc
    check hl.tokens(14)[0].kind == tkString
    check hl.tokens(15)[0].kind == tkPreproc

  test "respects maxLineBytes guard":
    let m = newCodeModel()
    let longLine = "# " & repeat("a", DefaultMaxLexLineBytes + 128)
    m.setText(longLine)
    let hl = newMarkdownHighlighter(m)
    let toks = hl.tokens(0)
    assertContiguous(longLine, toks)
    check toks.len == 1
    check toks[0].kind == tkText

suite "parseMarkdown and RichView":
  test "parses headings, paragraphs, lists, quotes, code blocks and inline runs":
    let doc = parseMarkdown("""# Main Title #

First line of paragraph
second line joined cleanly.

## Subheading

- Use `nim c` for **fast** *builds* and ***both***
- Open [Tutorial](docs/tutorial.md) or escaped \*literal\*

1. First step

> Quoted note

```nim
echo "hello"
```
""")
    check doc.blocks.len == 8
    check doc.blocks[0].kind == rbHeading
    check doc.blocks[0].level == 1
    check doc.blocks[0].runs[0].text == "Main Title"

    check doc.blocks[1].kind == rbParagraph
    check doc.blocks[1].runs[0].text == "First line of paragraph second line joined cleanly."

    check doc.blocks[2].kind == rbHeading
    check doc.blocks[2].level == 2
    check doc.blocks[2].runs[0].text == "Subheading"

    check doc.blocks[3].kind == rbListItem
    var sawCode, sawBold, sawItalic, sawBoth = false
    for r in doc.blocks[3].runs:
      if rsCode in r.styles and r.text == "nim c": sawCode = true
      if r.styles == {rsBold} and r.text == "fast": sawBold = true
      if r.styles == {rsItalic} and r.text == "builds": sawItalic = true
      if r.styles == {rsBold, rsItalic} and r.text == "both": sawBoth = true
    check sawCode and sawBold and sawItalic and sawBoth

    check doc.blocks[4].kind == rbListItem
    var sawLink = false
    for r in doc.blocks[4].runs:
      if rsLink in r.styles and r.text == "Tutorial" and r.href == "docs/tutorial.md":
        sawLink = true
    check sawLink

    check doc.blocks[5].kind == rbListItem
    check doc.blocks[5].runs[0].text.startsWith("1. ")

    check doc.blocks[6].kind == rbParagraph
    check rsItalic in doc.blocks[6].runs[0].styles

    check doc.blocks[7].kind == rbCodeBlock
    check doc.blocks[7].code == "echo \"hello\""

  test "handles malformed and unclosed markdown without hanging":
    let doc = parseMarkdown("""```
unclosed fence
**unclosed bold `unclosed code [unclosed link(href""")
    check doc.blocks.len == 1
    check doc.blocks[0].kind == rbCodeBlock
    check "unclosed fence" in doc.blocks[0].code

    let doc2 = parseMarkdown("**unclosed bold *unclosed italic `unclosed [broken](noend")
    check doc2.blocks.len == 1
    check doc2.blocks[0].kind == rbParagraph
    check doc2.blocks[0].runs.len > 0

  test "renders parsed markdown inside RichView":
    Application.init()
    let f = newForm(width = 640, height = 480)
    let rv = newRichView(f)
    rv.align = alClient
    rv.padding = 16
    rv.document = parseMarkdown("# Hello\n\nClick [here](docs/guide.md) to read more.\n")
    f.layout()
    check rv.document.blocks.len == 2
    f.free()

suite "Markdown delimiter and fence regressions":
  test "unmatched link starts share one suffix search":
    let line = repeat('[', 32000) & "]"
    let model = newCodeModel()
    model.setText(line)
    let hl = newMarkdownHighlighter(model)
    assertContiguous(line, hl.tokens(0))
    let doc = parseMarkdown(line & "\n" & line)
    check doc.blocks[0].runs[0].text == line & " " & line

  test "only a bare matching fence of sufficient length closes the block":
    for marker in ["`", "~"]:
      let opening = repeat(marker, 4)
      let body = repeat(marker, 3) & "\n" & opening & "nim\n# code"
      let source = opening & "text\n" & body & "\n" & opening & marker & "  \n# End"
      let doc = parseMarkdown(source)
      check doc.blocks.len == 2
      check doc.blocks[0].code == body
      check doc.blocks[1].kind == rbHeading
      let model = newCodeModel()
      model.setText(source)
      let hl = newMarkdownHighlighter(model)
      for i in 1..3: check hl.tokens(i)[0].kind == tkString
      check hl.tokens(4)[0].kind == tkPreproc
      check hl.tokens(5)[0].kind == tkKeyword

  test "images become plain alt text and adjacent links remain clickable":
    let runs = parseInlineRuns("![shot](image.png) [Docs](guide.md)")
    check runs.len == 2
    check runs[0].text == "shot "
    check runs[0].href == ""
    check runs[1].href == "guide.md"
