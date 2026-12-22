import std/assertions
import nimvcl

block syntax:
  doAssert parseProfileShortcut(" Primary + Alternate + shift + A ") == shortcut("Ctrl+Alt+Shift+A")
  doAssert parseProfileShortcut("Control+Esc") == shortcut("Ctrl+Escape")
  doAssert parseProfileShortcut("Alt+Plus") == shortcut('+', {ssAlt})
  for text in ["", "Ctrl+", "Ctrl++A", "Shift", "Ctrl+primary+a", "Alt+alternate+X",
               "A+B", "X+Ctrl", "unknown+F1", "F88", "Ctrl+K, Ctrl+C"]:
    doAssertRaises ValueError:
      discard parseProfileShortcut(text)

let defaults: seq[ShortcutBinding] = @[
  ("save", @[shortcut("Ctrl+S"), shortcut("F2")]),
  ("open", @[shortcut("Ctrl+O")])]
block swap:
  let swapped = resolveShortcuts(defaults, [("save", @["Ctrl+O"]), ("open", @["Primary+S", "F2"])])
  doAssert swapped[0].keys == defaults[1].keys
  doAssert swapped[1].keys == defaults[0].keys
block unbind:
  let unbound = resolveShortcuts(defaults, [("open", @["F2"]), ("save", newSeq[string]())])
  doAssert unbound[0].keys.len == 0
  doAssert unbound[1].keys == @[shortcut("F2")]
block invalid:
  for bad in [("unknown", @["F3"]), ("open", @["primary+s"]), ("open", @["F2"]),
              ("save", @["F1", "f1"]), ("save", @["Alt+"])]:
    doAssertRaises ValueError:
      discard resolveShortcuts(defaults, [bad])
  doAssertRaises ValueError:
    discard resolveShortcuts(defaults, [("save", @["F3"]), ("save", @["F4"])])
  doAssertRaises ValueError:
    discard resolveShortcuts([defaults[0], defaults[0]], [])
  doAssert resolveShortcuts(defaults, []) == defaults
  doAssert defaults[0].keys == @[shortcut("Ctrl+S"), shortcut("F2")]
