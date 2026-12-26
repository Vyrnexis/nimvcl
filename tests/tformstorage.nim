## FormStorage component (headless, temp directory only).

import std/[unittest, os, strutils]
import nimvcl/graphics/geometry
import nimvcl/core/[types, control, form, application]
import nimvcl/controls/[common, panel, splitter, formstorage]
import ./filelimit

proc makeTempDir(tag: string): string =
  result = getTempDir() / ("nimvcl_formstorage_" & tag & "_" & $getCurrentProcessId())
  if dirExists(result):
    removeDir(result)
  createDir(result)

suite "FormStorage":
  setup:
    Application.init()
    Application.forceScale = 0
  teardown:
    for f in openForms(): f.freeWindow()

  test "saves and restores bounds, custom values, and splitters on show/close":
    let dir = makeTempDir("roundtrip")
    defer: removeDir(dir)
    let iniPath = dir / "forms.ini"

    var saved = 0
    var restored = 0
    var gotCustom = ""

    block:
      let f = newForm(nil, 700, 500)
      f.name = "MainForm"
      let leftPanel = newPanel(f, "", width = 180)
      leftPanel.align = alLeft
      leftPanel.name = "LeftPanel"
      let sp = newSplitter(f, alLeft)
      sp.name = "MainSplit"
      sp.collapsible = true
      let body = newPanel(f)
      body.align = alClient
      body.name = "Body"
      let fs = newFormStorage(f)
      fs.fileName = iniPath
      fs.onSave = proc(s: FormStorage) =
        inc saved
        s["theme"] = "dark\naccent=blue"
        s["user"] = "ada"
      f.show()
      sp.resizeTo(240)
      sp.collapsed = true
      f.setBounds(10, 20, 720, 480)
      f.close()
      f.freeWindow()

    check fileExists(iniPath)
    check saved == 1

    block:
      let f2 = newForm(nil, 600, 400)
      f2.name = "MainForm"
      let leftPanel = newPanel(f2, "", width = 120)
      leftPanel.align = alLeft
      leftPanel.name = "LeftPanel"
      let sp = newSplitter(f2, alLeft)
      sp.name = "MainSplit"
      sp.collapsible = true
      let body = newPanel(f2)
      body.align = alClient
      body.name = "Body"
      let fs = newFormStorage(f2)
      fs.fileName = iniPath
      fs.onRestore = proc(s: FormStorage) =
        inc restored
        gotCustom = s.get("theme")
        check s.get("missing", "fallback") == "fallback"
        check s.get("user") == "ada"
      f2.show()
      check restored == 1
      check gotCustom == "dark\naccent=blue"
      check sp.collapsed
      sp.collapsed = false
      check int(leftPanel.width) == 240
      check int(f2.width) == 720 and int(f2.height) == 480
      f2.freeWindow()

  test "normal bounds are kept when maximized or full screen; minimized never saved":
    let dir = makeTempDir("states")
    defer: removeDir(dir)
    let iniPath = dir / "states.ini"

    let f = newForm(nil, 500, 360)
    f.name = "StateForm"
    f.setBounds(30, 40, 500, 360)
    f.recordNormalBounds()
    let fs = newFormStorage(f)
    fs.fileName = iniPath

    # Simulate maximized with different bounds
    f.windowState = wsMaximized
    f.setBounds(0, 0, 1920, 1080)
    check fs.save()
    let content1 = readFile(iniPath)
    check "width=500" in content1
    check "height=360" in content1
    check "maximized=true" in content1

    # Full screen also keeps normal bounds
    f.windowState = wsNormal
    f.setBounds(30, 40, 500, 360)
    f.fullScreen = true
    f.setBounds(0, 0, 1920, 1080)
    check fs.save()
    let content2 = readFile(iniPath)
    check "width=500" in content2
    check "height=360" in content2

    # Minimized is never saved (previous bounds & maximized stay intact)
    f.fullScreen = false
    f.windowState = wsMinimized
    f.setBounds(0, 0, 100, 20)
    check fs.save()
    let content3 = readFile(iniPath)
    check "width=500" in content3
    check "height=360" in content3
    check "width=100" notin content3

  test "two forms share one INI file without losing each other's sections":
    let dir = makeTempDir("shared")
    defer: removeDir(dir)
    let iniPath = dir / "shared.ini"

    let f1 = newForm(nil, 400, 300)
    f1.name = "FormA"
    let s1 = newFormStorage(f1)
    s1.fileName = iniPath
    s1["k"] = "fromA"
    check s1.save()

    let f2 = newForm(nil, 500, 350)
    f2.name = "FormB"
    let s2 = newFormStorage(f2)
    s2.fileName = iniPath
    s2["k"] = "fromB"
    check s2.save()

    let s1b = newFormStorage(f1)
    s1b.fileName = iniPath
    check s1b.restore()
    check s1b.get("k") == "fromA"

    let s2b = newFormStorage(f2)
    s2b.fileName = iniPath
    check s2b.restore()
    check s2b.get("k") == "fromB"

  test "missing, damaged, and unreadable files change nothing and never raise":
    let dir = makeTempDir("bad")
    defer: removeDir(dir)

    let f = newForm(nil, 420, 310)
    f.name = "SafeForm"
    let fs = newFormStorage(f)

    # Missing
    fs.fileName = dir / "does_not_exist.ini"
    check not fs.restore()
    check f.width == 420
    check f.height == 310

    # Damaged garbage
    let badIni = dir / "damaged.ini"
    writeFile(badIni, "[SafeForm\nwidth=notanumber\nheight=NaN\nmaximized=maybe\n===junk===\n\x00\x01")
    fs.fileName = badIni
    discard fs.restore()
    check f.width == 420
    check f.height == 310

    # Unreadable target (directory at file path)
    let dirAsFile = dir / "is_a_dir"
    createDir(dirAsFile)
    fs.fileName = dirAsFile
    check not fs.restore()
    check not fs.save()

  test "clamps off-display positions and oversized windows to display and constraints":
    let displays = @[
      rectF(0, 0, 1280, 720),
      rectF(1280, 0, 1024, 768)
    ]
    # Off every display (disconnected monitor)
    let moved = clampRectToDisplays(rectF(3000, 100, 800, 600), displays, 200, 150, 0, 0)
    check moved.x >= 1280 and moved.x + moved.w <= 2304
    check moved.y >= 0 and moved.y + moved.h <= 768
    check moved.w == 800 and moved.h == 600

    # Oversized window clamped to display
    let shrunk = clampRectToDisplays(rectF(50, 50, 2000, 1200), displays, 200, 150, 0, 0)
    check shrunk.w == 1280 and shrunk.h == 720
    check shrunk.x == 0 and shrunk.y == 0

    # Form constraints respected
    let constrained = clampRectToDisplays(rectF(10, 10, 100, 80), displays, 320, 240, 640, 480)
    check constrained.w == 320 and constrained.h == 240

  test "design mode and inactive do nothing":
    let dir = makeTempDir("design")
    defer: removeDir(dir)
    let iniPath = dir / "design.ini"

    let f = newForm(nil, 400, 300)
    f.name = "DesignForm"
    let fs = newFormStorage(f)
    fs.fileName = iniPath
    fs.prepareForDesign()
    check not fs.save()
    check not fs.restore()
    check not fileExists(iniPath)

    let fs2 = newFormStorage(f)
    fs2.fileName = iniPath
    fs2.active = false
    check not fs2.save()
    check not fs2.restore()
    check not fileExists(iniPath)

  test "exception in onSave/onRestore resets busy flag":
    let dir = makeTempDir("exc")
    defer: removeDir(dir)
    let iniPath = dir / "exc.ini"

    let f = newForm(nil, 400, 300)
    f.name = "ExcForm"
    let fs = newFormStorage(f)
    fs.fileName = iniPath
    fs.onSave = proc(s: FormStorage) =
      raise newException(ValueError, "boom")
    expect(ValueError):
      discard fs.save()
    fs.onSave = nil
    check fs.save()
    check fileExists(iniPath)

  test "any key and value comes back, also under an odd section name":
    let dir = makeTempDir("escape")
    defer: removeDir(dir)
    let f = newForm(nil, 400, 300)
    let fs = newFormStorage(f)
    fs.fileName = dir / "e.ini"
    fs.section = "a]b\n[c]"
    let pairs = {"a=b": " x ", "back\\slash": "\\n", "k": "one\n[two]\nwidth=3", " s\t": "\t"}
    for (k, v) in pairs: fs[k] = v
    check fs.save()
    let fs2 = newFormStorage(f)
    fs2.fileName = fs.fileName
    fs2.section = fs.section
    check fs2.restore()
    for (k, v) in pairs: check fs2.get(k) == v

  test "a file that cannot be read is not written over, a link stays a link":
    when defined(posix):
      let dir = makeTempDir("keep")
      defer: removeDir(dir)
      let real = dir / "real.ini"
      writeFile(real, "[Other]\nx=1\n")
      let link = dir / "link.ini"
      createSymlink(real, link)
      let f = newForm(nil, 400, 300)
      let fs = newFormStorage(f)
      fs.fileName = link
      check fs.save()
      check symlinkExists(link)
      check "[Other]" in readFile(real) and "[Form]" in readFile(real)
      setFilePermissions(real, {})
      var readable = true
      try: discard readFile(real)
      except IOError: readable = false
      if not readable:                      # root reads everything
        check not fs.save()
      setFilePermissions(real, {fpUserRead, fpUserWrite})
      check "[Other]" in readFile(real)

  test "what is not ours survives a save byte for byte":
    let dir = makeTempDir("others")
    defer: removeDir(dir)
    let iniPath = dir / "o.ini"
    let f = newForm(nil, 400, 300)
    f.name = "Main"
    let fs = newFormStorage(f)
    fs.fileName = iniPath
    const Other = "; kept\r\n[Paths]\r\nhome = C:\\Users\\bob\r\n# too\r\njunk\r\n"
    writeFile(iniPath, "\xEF\xBB\xBF[Main]\r\n; mine\r\nwidth=111\r\nkey.dir=C:\\Users\r\n" &
                       "other=1\r\n\r\n" & Other)
    check fs.restore()
    check fs.get("dir") == "C:\\Users"
    f.setBounds(0, 0, 420, 300)
    fs["new"] = "v"
    check fs.save()
    let s = readFile(iniPath)
    check s.startsWith("\xEF\xBB\xBF[Main]\r\n; mine\r\nwidth=420\r\n")
    check "key.dir=C:\\Users\r\nother=1\r\n" in s and "key.new=v\r\n" in s
    check s.endsWith("\r\n\r\n" & Other)
    check s.count("[Main]") == 1 and s.count("width=") == 1
    check s.count("\n") == s.count("\r\n")

    writeFile(iniPath, "[Paths]\nhome=C:\\x")            # no line end at the end
    check fs.save()
    check readFile(iniPath).startsWith("[Paths]\nhome=C:\\x\n\n[Main]\nleft=")
    writeFile(iniPath, "[Main]")
    check fs.save()
    check readFile(iniPath).startsWith("[Main]\nleft=")

    const Wide = "\xFF\xFE[\0a\0]\0"                     # UTF-16: left alone
    writeFile(iniPath, Wide)
    check not fs.save()
    check readFile(iniPath) == Wide

  test "a write that fails at the last moment keeps the old file":
    when defined(linux):
      let dir = makeTempDir("full")
      defer: removeDir(dir)
      let iniPath = dir / "f.ini"
      writeFile(iniPath, "[Other]\nx=1\n")
      let f = newForm(nil, 400, 300)
      let fs = newFormStorage(f)
      fs.fileName = iniPath
      var saved = true
      withFileLimit 0:
        saved = fs.save()
      check not saved
      check readFile(iniPath) == "[Other]\nx=1\n"
      var left = 0
      for _ in walkDir(dir): inc left
      check left == 1
      setFilePermissions(iniPath, {fpUserRead, fpUserWrite, fpGroupRead})
      check fs.save()
      check getFilePermissions(iniPath) == {fpUserRead, fpUserWrite, fpGroupRead}

  test "a splitter on a page that is not shown yet keeps its size":
    let dir = makeTempDir("page")
    defer: removeDir(dir)
    proc build(): (Form, Panel, Splitter, FormStorage) =
      let f = newForm(nil, 700, 500)
      f.name = "Paged"
      let page = newPanel(f)
      page.align = alClient
      page.visible = false
      let host = newPanel(page)
      host.align = alClient
      let left = newPanel(host, "", 0, 0, 220, 100)
      left.align = alLeft
      let sp = newSplitter(host, alLeft)
      sp.minSize = 120
      let fs = newFormStorage(f)
      fs.fileName = dir / "p.ini"
      (f, page, sp, fs)
    for i in 0 .. 2:
      let (f, page, sp, fs) = build()
      f.show()
      check fs.active
      if i == 1: page.visible = true
      check sp.neighbour.width == 220
      f.close()
      f.freeWindow()
