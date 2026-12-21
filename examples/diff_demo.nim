## Side-by-side text comparison demo built with the `form` macro.
##
## Demonstrates `DiffView` with syntax colours, line numbers, word-level change
## highlights and F7 / Shift+F7 hunk navigation.
##
##   nim c -r examples/diff_demo.nim

import nimvcl

const
  OldSource = """import std/strutils

type ServerConfig = object
  host: string
  port: int

proc endpoint(c: ServerConfig): string =
  result = "http://" & c.host & ":" & $c.port

let cfg = ServerConfig(host: "localhost", port: 8080)
echo "Listening on ", endpoint(cfg)
"""
  NewSource = """import std/[strutils, net]

type ServerConfig = object
  host: string
  port: Port
  tls: bool

proc endpoint(c: ServerConfig): string =
  let scheme = if c.tls: "https://" else: "http://"
  result = scheme & c.host & ":" & $c.port

let cfg = ServerConfig(host: "127.0.0.1", port: Port(8443), tls: true)
echo "Serving at ", endpoint(cfg)
"""

form DiffDemoForm:
  caption = "nimvcl DiffView demo"
  width = 820; height = 480
  position = poScreenCenter
  constraints = constraints(minWidth = 600, minHeight = 360)

  Panel topBar:
    align = alTop; height = 44
    borderStyle = pbNone

    Label info:
      caption = "Use the toolbar buttons or F7 / Shift+F7 to jump between changes."
      left = 14; top = 12; width = 540
      muted = true

    ToggleSwitch darkSw:
      caption = "&Dark"
      left = 716; top = 10
      anchors = {akTop, akRight}
      onChange = proc(s: Control) =
        Application.theme = if self.darkSw.checked: themeDark() else: themeLight()

  DiffView diff:
    align = alClient

  init:
    self.diff.setTexts(OldSource, NewSource,
                       leftCaption = "server.nim (old)",
                       rightCaption = "server.nim (new)")

when isMainModule:
  Application.run(newDiffDemoForm())
