## The document model of `RichView`: blocks of styled text runs. `parseMarkdown`
## (`controls/markdown.nim`) makes one from Markdown.

import ../graphics/[color, image]

type
  RichRunStyle* = enum
    rsBold, rsItalic
    rsCode                   ## a chip in the theme's code font
    rsLink                   ## clickable, with the address in `href`
    rsUnderline, rsStrikeOut

  RichRun* = object
    text*: string
    styles*: set[RichRunStyle]
    href*: string
    color*, background*: Color   ## fully transparent (the default): the theme's

    image*: Image                ## drawn instead of `text`, which is what is copied
    imageHeight*: float32
      ## Logical px, 0 for the size in the file. Give a small picture that belongs
      ## to the text the height of the font. A wide one shrinks to the view.

  RichBlockKind* = enum rbParagraph, rbHeading, rbListItem, rbCodeBlock

  RichBlock* = object
    kind*: RichBlockKind
    level*: int                  ## of a heading, from 1
    runs*: seq[RichRun]
    code*: string                ## text of an `rbCodeBlock`
    hangIndent*: float32
      ## Where wrapped lines start, in logical px. A tab in the first line moves
      ## to the same place, which makes a column for a time or a name.

  RichDocument* = object
    blocks*: seq[RichBlock]

func plainText*(b: RichBlock): string =
  ## The text of a block without its formatting.
  if b.kind == rbCodeBlock: return b.code
  result = ""
  for run in b.runs: result.add run.text
