## Application.onClipboardChange: dedupe, own copies, synthetic updates, focus.
## Headless (offscreen SDL); skipped when the video driver has no clipboard.

import std/[os, strutils, unittest]
import nimvcl
import nimvcl/platform/[clipboard, sdlutil]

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

suite "images in files and memory":
  setup:
    let img = newImage(8, 4, rgb(200, 30, 30))
    img.setPixel(1, 1, rgba(0, 0, 0, 0))

  test "encode and decode":
    for format in ImageFormat:
      let back = imageFromMemory(img.encode(format), "")
      checkpoint $format
      check back.width == 8 and back.height == 4
      let c = back.getPixel(6, 3)
      check c.r > 170 and c.g < 70 and c.a == 255
    check imageFromMemory(img.encode(), "").getPixel(1, 1).a == 0
    check imageFromMemory(img.encode(ifBmp), "").getPixel(1, 1).a == 0
    let bmp = img.flattened.encode(ifBmp)
    check ord(bmp[14]) == 40 and ord(bmp[28]) == 24      # plain header, 24 bits
    let white = newImage(16, 16, rgba(0, 0, 0, 0)).flattened
    check white.getPixel(3, 3) == rgb(255, 255, 255)

  test "saveToFile":
    let dir = getTempDir() / "nimvcl_tclipboard"
    createDir(dir)
    defer: removeDir(dir)
    for ext in ["png", "JPG", "jpeg", "bmp"]:
      let path = dir / "a." & ext
      img.saveToFile(path)
      check loadImage(path).width == 8
    check readFile(dir / "a.png").startsWith("\x89PNG")
    expect ImageError: img.saveToFile(dir / "a.xyz")
    expect IOError: img.saveToFile(dir / "none" / "a.png")
    let other = img.copy
    other.setPixel(0, 0, rgb(1, 2, 3))
    check img.getPixel(0, 0) == rgb(200, 30, 30)

suite "clipboard formats":
  setup:
    Application.init()

  test "file URLs":
    when defined(windows):
      const path = "C:\\a b\\100%#ü.txt"
      check fileUrl(path) == "file:///C:/a%20b/100%25%23%C3%BC.txt"
    else:
      const path = "/a b/100%#ü+.txt"
      check fileUrl(path) == "file:///a%20b/100%25%23%C3%BC%2B.txt"
    check pathOfFileUrl(fileUrl(path)) == path
    check parseUriList("# note\r\n" & fileUrl(path) & "\r\nhttps://x.org/a\r\n\0") == @[path]
    check pathOfFileUrl("file://") == "" and pathOfFileUrl("file:///a%00b") == ""

    when defined(windows):
      check pathOfFileUrl("file://box/share/a.txt") == "\\\\box\\share\\a.txt"
    else:
      check pathOfFileUrl("file://box/etc/passwd") == ""
      check pathOfFileUrl("file://localhost/etc/x") == "/etc/x"
    check pathOfFileUrl("file:relative") == ""

  test "HTML for Windows, and UTF-16":
    for s in ["<b>Hi</b>", "", "ü漢😀"]:
      let data = toWindowsHtml(s)
      check fromWindowsHtml(data) == s and fromWindowsHtml(data & "\0") == s
      let at = data.find("<html>")
      check ("StartHTML:" & align($at, 10, '0')) in data
      check ("EndHTML:" & align($data.len, 10, '0')) in data
    check fromWindowsHtml("StartFragment:5\r\nEndFragment:99999") == ""
    check fromWindowsHtml("StartFragment:99999999999999999999999\r\nEndFragment:3") == ""
    check fromWindowsHtml("StartFragment:-1\r\nEndFragment:5") == ""
    check fromWindowsHtml("StartFragment:\r\nEndFragment:5") == ""
    # only header lines count, not the same words in the page or in another name
    check fromWindowsHtml("<html><body>StartFragment:12\nEndFragment:20\n</body></html>") == ""
    check fromWindowsHtml("MyStartFragment:10\r\nMyEndFragment:15\r\n0123456789HELLO") == ""
    check fromWindowsHtml("Version:0.9\nStartFragment:47\nEndFragment:48\n<a>xxxxxxx") == "x"
    check utf8Of("\xFF\xFEa\0\x3D\xD8\x00\xDE\0\0") == "a😀"
    check utf8Of("\xFE\xFF\0a") == "a"
    check utf8Of("\xFF\xFE\x3D\xD8") == "\uFFFD"
    check utf8Of("\xEF\xBB\xBFx\0") == "x"

  test "one thing in several forms":
    let img = newImage(5, 3, rgb(10, 200, 30))
    let path = getTempDir() / "a b.txt"
    Application.setClipboard(ClipboardContent(text: "Hi", html: "<b>Hi</b>", image: img,
                                              files: @[path]))
    img.setPixel(0, 0, rgb(0, 0, 0))       # not seen by the clipboard
    if not Application.clipboardHas(cfText):
      echo "SKIP: this SDL video driver has no working clipboard"
      skip()
    else:
      check Application.clipboard == "Hi"
      check Application.clipboardHtml == "<b>Hi</b>"
      check Application.clipboardFiles == @[path]
      let back = Application.clipboardImage
      check back.width == 5 and back.getPixel(0, 0) == rgb(10, 200, 30)
      for f in ClipboardFormat: check Application.clipboardHas(f)
      Application.clipboardFiles = @[path]
      check Application.clipboard == path
      check Application.clipboardImage == nil and Application.clipboardHtml == ""
      check not Application.clipboardHas(cfImage)
      Application.clipboardImage = img
      check Application.clipboard == "" and Application.clipboardFiles.len == 0
      check Application.clipboardImage.height == 3
      Application.clipboard = "text"
      check Application.clipboardImage == nil
      Application.setClipboard(ClipboardContent())
      check not Application.clipboardHas(cfText)
