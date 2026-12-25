## LinkLabel tests, headless (offscreen SDL): events go through
## Application.dispatch like the loop does.

import std/unittest
import nimvcl
import nimvcl/core/[application, form, control, input, theme, types]
import nimvcl/platform/events

proc newShown(): Form =
  result = newForm(nil, 480, 240)
  result.show()

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id,
                                     key: k, shift: shift))

proc mouse(f: Form, kind: EventKind, x, y: float32, button = mbLeft) =
  Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id,
                                     x: x, y: y, button: button, clicks: 1))

proc settle(f: Form) = discard f.paintIfDirty()

suite "linklabel":
  setup:
    Application.init()
    Application.forceScale = 0

  test "parses href, bare anchor, entities and malformed tags":
    let f = newShown()
    let ll = newLinkLabel(f,
      "See <a href=\"https://a.test/x&amp;y\">A &lt;B&gt;</a> and <a>self</a> <a bad>plain",
      10, 10, 440, 40)
    check ll.linkCount == 2
    check ll.linkHref(0) == "https://a.test/x&y"
    check ll.linkHref(1) == "self"

  test "tab focus only when a link exists; Left/Right and Enter/Space":
    let f = newShown()
    let plain = newLinkLabel(f, "no links here", 10, 10, 200, 24)
    let linked = newLinkLabel(f,
      "<a href=\"one\">One</a> <a href=\"two\">Two</a>", 10, 44, 240, 24)
    f.settle()
    check not plain.canFocus
    check linked.canFocus

    var clicked: seq[string] = @[]
    linked.onLinkClick = proc(s: Control, href: string) = clicked.add href

    linked.setFocus()
    check linked.focused
    check linked.focusedLink == 0
    f.key(keyEnter)
    check clicked == @["one"]
    f.key(keyRight)
    check linked.focusedLink == 1
    f.key(keySpace)
    check clicked == @["one", "two"]
    f.key(keyLeft)
    check linked.focusedLink == 0

  test "mouse hover cursor and click only on press+release over same link":
    let f = newShown()
    let ll = newLinkLabel(f,
      "Hi <a href=\"first\">First</a> middle <a href=\"second\">Second</a>",
      10, 10, 400, 28)
    f.settle()

    var clicked: seq[string] = @[]
    ll.onLinkClick = proc(s: Control, href: string) = clicked.add href

    # Click on "First"
    let firstX = ll.left + 32
    let firstY = ll.top + 10
    f.mouse(ekMouseMove, firstX, firstY)
    check ll.cursor == crHand
    f.mouse(ekMouseDown, firstX, firstY)
    f.mouse(ekMouseUp, firstX, firstY)
    check clicked == @["first"]

    # Press on "First", release outside: does not fire
    f.mouse(ekMouseDown, firstX, firstY)
    f.mouse(ekMouseUp, ll.left + 380, firstY)
    check clicked == @["first"]

    # Hover off link resets cursor
    f.mouse(ekMouseMove, ll.left + 380, firstY)
    check ll.cursor == crDefault

    # Disabled ignores clicks and focus
    ll.enabled = false
    check not ll.canFocus
    f.mouse(ekMouseDown, firstX, firstY)
    f.mouse(ekMouseUp, firstX, firstY)
    check clicked == @["first"]

  test "paints cleanly in light and dark theme with focus ring":
    let f = newShown()
    let ll = newLinkLabel(f,
      "Visit <a href=\"https://example.com\">Example</a>", 10, 10, 300, 28)
    ll.setFocus()
    setTheme(themeLight())
    f.settle()
    setTheme(themeDark())
    f.settle()
    setTheme(themeLight())

  test "links that change, modifiers and empty links":
    let f = newShown()
    let ll = newLinkLabel(f, "<a href=\"a\">A</a> <a href=\"b\">B</a>", 10, 10, 300, 28)
    var clicked: seq[string]
    ll.onLinkClick = proc(s: Control, href: string) = clicked.add href
    ll.setFocus()
    ll.caption = "none"
    check ll.focusedLink == -1
    ll.caption = "<a href=\"c\">C</a> <a href=\"d\">D</a>"
    check ll.focusedLink == 0
    var key = keyEnter
    ll.doKeyDown(key, {ssCtrl})
    check key == keyEnter and clicked.len == 0
    key = keyRight
    ll.doKeyDown(key, {ssAlt})
    check key == keyRight and ll.focusedLink == 0
    key = keyEnter
    ll.doKeyDown(key, {})
    check key == Key(0) and clicked == @["c"]
    ll.caption = "x<a href=\"e\"></a>y"
    check ll.linkCount == 0 and not ll.canFocus
