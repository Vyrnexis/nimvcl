## Application.onClipboardChange: dedupe, own copies, synthetic updates, focus.
## Headless (offscreen SDL); skipped when the video driver has no clipboard.

import std/unittest
import nimvcl
import nimvcl/platform/sdlutil

suite "clipboard change":
  test "onClipboardChange":
    Application.init()
    discard setClipboard("probe")
    if getClipboard() != "probe":
      echo "SKIP: this SDL video driver has no working clipboard"
      skip()
    else:
      let f = newForm(nil, 100, 100)
      f.show()
      var got: seq[string]
      Application.onClipboardChange = proc(t: string) = got.add t
      Application.dispatch(PlatformEvent(kind: ekClipboardUpdate))
      check got == @["probe"]            # startup text reported once
      got.setLen 0
      Application.clipboard = "a"
      check got == @["a"]
      Application.clipboard = "a"
      check got == @["a"]                # unchanged: no second fire
      discard setClipboard("b")
      Application.dispatch(PlatformEvent(kind: ekClipboardUpdate))
      check got == @["a", "b"]
      Application.dispatch(PlatformEvent(kind: ekWindowFocusGained, windowId: f.win.id))
      check got == @["a", "b"]           # focus with unchanged text: no fire
      discard setClipboard("c")
      Application.dispatch(PlatformEvent(kind: ekWindowFocusGained, windowId: f.win.id))
      check got == @["a", "b", "c"]      # focus picks up a missed copy
      discard setClipboard("")
      Application.dispatch(PlatformEvent(kind: ekClipboardUpdate))
      check got.len == 3                 # empty text never fires
      Application.onClipboardChange = nil
      f.free()
