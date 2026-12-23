import std/[assertions, random, strutils]
import nimvcl

proc scan(h: Highlighter, s: string, state = 0): tuple[items: seq[Token], finish: int] =
  result = (@[], 0)
  result.finish = h.lexLine(s, state, result.items)
  var offset = 0
  for t in result.items:
    doAssert t.start == offset and t.len > 0
    offset = t.stop
  doAssert offset == s.len

block json:
  let h = newJsonHighlighter()
  doAssert h.languageName() == "json"
  let row = h.scan("""{"name": "a\"b", "n": -3.5e+4}""")
  doAssert row.items[1].kind == tkIdent
  doAssert row.items[4].kind == tkString
  doAssert row.items[^2].kind == tkNumber
  for word in ["true", "false", "null"]:
    doAssert h.scan(word).items[0].kind == tkKeyword
  for bad in ["01", "1.", "1e", "-", "\"unfinished"]:
    doAssert h.scan(bad).items[0].kind == tkError

block css:
  let m = newCodeModel(".box {\n/* note\ncolor: #fff;\n}")
  let h = newCssHighlighter(m)
  doAssert h.languageName() == "css"
  doAssert h.kindAt(2, 0) == tkComment
  doAssert m.insert((1, 7), " */")
  doAssert h.kindAt(2, 0) == tkKeyword
  doAssert h.kindAt(2, 8) == tkNumber
  doAssert h.scan("2em").items == @[Token(start: 0, len: 3, kind: tkNumber)]
  h.detach()

block markup:
  let xml = newMarkupHighlighter()
  let html = newMarkupHighlighter(html = true)
  doAssert xml.languageName() == "xml" and html.languageName() == "html"
  let tag = xml.scan("<book title=\"A")
  doAssert tag.items[1].kind == tkKeyword and tag.items[^1].kind == tkString
  let rest = xml.scan("B\">&amp;</book>", tag.finish)
  doAssert rest.finish == 0 and rest.items[2].kind == tkChar
  let raw = html.scan("<SCRIPT>")
  doAssert html.scan("a<b", raw.finish).items[0].kind == tkText
  doAssert html.scan("</script>", raw.finish).finish == 0
  doAssert xml.scan("x]]>", xml.scan("<![CDATA[").finish).finish == 0
  doAssert xml.scan("x-->", xml.scan("<!--").finish).finish == 0

block coverage:
  var rng = initRand(429)
  for h in [Highlighter(newJsonHighlighter()), newCssHighlighter(),
            newMarkupHighlighter(), newMarkupHighlighter(html = true)]:
    var state = 0
    for n in 0 ..< 400:
      var line = ""
      for i in 0 ..< rng.rand(80):
        line.add(rng.sample("a<>=!?&\t\0#:.+-*[]{}123/'\" é"))
      state = h.scan(line, state).finish
    let long = "x".repeat(DefaultMaxLexLineBytes + 1)
    let guarded = h.scan(long, 1)
    doAssert guarded.items == @[Token(start: 0, len: long.len, kind: tkText)]
    doAssert guarded.finish == 1
    h.longLineStatePolicy = llspReset
    doAssert h.scan(long, 1).finish == 0

block associations:
  let editor = newCodeEdit()
  for (path, lang) in [("a.JSON", "json"), ("b.Xml", "xml"), ("x.HTM", "html"),
                       ("x.html", "html"), ("x.css", "css"), ("x.nims", "nim"),
                       ("a.txt", "text")]:
    editor.fileName = path
    doAssert editor.language == lang
    editor.language = lang.toUpperAscii()
    doAssert editor.language == lang
  editor.free()
