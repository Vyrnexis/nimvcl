## ShellTreeView and ShellListView on a folder made for the test. Headless
## (offscreen SDL), events built by hand; the clipboard is not used.

import std/[unittest, os, strutils, tempfiles, times]
import nimvcl
import nimvcl/dsl/nfm

let work = expandFilename(createTempDir("nimvcl_shell_", ""))
proc put(path: string, size = 1) = writeFile(work / path, repeat('x', size))
proc makeFiles() =
  removeDir(work)
  createDir(work)
  for d in ["src" / "core" / "deep", "docs", "Archive", ".git" / "refs", "empty"]: createDir(work / d)
  put "file 10.txt", 300
  put "file 9.txt", 5000
  put "notes.md", 20
  put "B.TXT"
  put ".hidden"
  put "src" / "main.nim", 100
  put "src" / "core" / "a.nim"
  when defined(windows):                           # a dot in front hides nothing there
    for name in [".git", ".hidden"]: discard execShellCmd("attrib +h \"" & work / name & "\"")
  setLastModificationTime(work / "notes.md", fromUnix(1_000_000_000))

proc names(lv: ShellListView): string =
  for i in 0 ..< lv.count:
    if i > 0: result.add ","
    result.add lv.itemCaption(i)
proc rows(tv: TreeView): string =
  for i in 0 ..< tv.rowCount:
    if i > 0: result.add ","
    result.add tv.nodeAtRow(i).text
proc tap(c: Control, k: Key, shift: ShiftState = {}) =
  var key = k
  c.doKeyDown(key, shift)

suite "names":
  test "compareNames counts":
    check compareNames("file 9", "file 10") < 0
    check compareNames("a2b10", "a2b9") > 0
    check compareNames("a01", "a1") != 0 and compareNames("a1", "a1") == 0
    check compareNames("a", "a1") < 0 and compareNames("", "a") < 0
    check compareNames("99999999999999999999998", "99999999999999999999999") < 0
    check compareNames("b", "a5") > 0

  test "filters":
    check matchesFilter("a.PNG", "*.png;*.jpg") and matchesFilter("a.jpg", "*.png; *.jpg")
    check not matchesFilter("a.gif", "*.png;*.jpg")
    check matchesFilter("anything", "") and matchesFilter("anything", " ; ")
    check matchesFilter("ab.nim.bak", "*.nim*") and not matchesFilter("ab.nimx", "*.nim")
    check matchesFilter("caf\u00e9.txt", "caf?.txt") and matchesFilter("aXbXc", "a*b*c")
    check not matchesFilter("\u{1F600}ax", "*??a*") and matchesFilter("b\u{1F600}ax", "*??a*")
    check not matchesFilter("", "?") and matchesFilter("", "*")

  test "sizes":
    check fileSizeText(0) == "0 bytes" and fileSizeText(1) == "1 byte"
    check fileSizeText(1024) == "1 KB" and fileSizeText(1025) == "2 KB"
    check fileSizeText(3 * 1024 * 1024 + 512 * 1024) == "3.5 MB"
    check fileSizeText(5'i64 * 1024 * 1024 * 1024) == "5.0 GB"
    check fileSizeText(4000'i64 * 1024 * 1024 * 1024 * 1024) == "4000.0 TB"

suite "shell views":
  setup:
    Application.init()
    makeFiles()
    let f {.used.} = newForm(nil, 800, 400)
  teardown:
    for x in openForms(): x.freeWindow()

  test "the files of a folder":
    let lv = newShellListView(f, work)
    check lv.names == "Archive,docs,empty,src,B.TXT,file 9.txt,file 10.txt,notes.md"
    check lv.pathOf(3) == work / "src" and lv.pathOf(99) == "" and lv.pathOf(-1) == ""
    check lv.entry(0).isFolder and lv.entry(5).size == 5000
    check lv.getItem(5).subItems[0 .. 1] == @["5 KB", "TXT file"]
    check lv.getItem(0).subItems[0 .. 1] == @["", "Folder"]
    check "2001" in lv.getItem(7).subItems[2] or "01" in lv.getItem(7).subItems[2]
    lv.filter = "*.txt"
    check lv.names == "Archive,docs,empty,src,B.TXT,file 9.txt,file 10.txt"
    lv.showFolders = false
    check lv.names == "B.TXT,file 9.txt,file 10.txt"
    lv.filter = ""
    lv.showHidden = true
    check lv.names == ".hidden,B.TXT,file 9.txt,file 10.txt,notes.md"
    lv.directory = ""
    check lv.count == 0 and lv.lastError == ""

  test "sorting, and what stays selected":
    let lv = newShellListView(f, work)
    f.show()
    lv.multiSelect = true
    lv.setSelection([4, 7], 7)
    lv.sortBy(1, soDescending)
    check lv.names == "src,empty,docs,Archive,file 9.txt,file 10.txt,notes.md,B.TXT"
    check lv.selectedPaths == @[work / "notes.md", work / "B.TXT"]
    check lv.selectedPath == work / "notes.md"
    lv.doColumnClick(lv.columns[3])
    check lv.sortColumn == 3 and lv.sortOrder == soAscending
    check lv.itemCaption(4) == "notes.md"
    lv.doColumnClick(lv.columns[3])
    check lv.sortOrder == soDescending and lv.itemCaption(7) == "notes.md"
    lv.sortColumn = 0
    lv.sortOrder = soAscending
    removeFile(work / "B.TXT")
    put "zeta.txt"
    lv.tap(keyF5)
    check lv.names == "Archive,docs,empty,src,file 9.txt,file 10.txt,notes.md,zeta.txt"
    check lv.selectedPaths == @[work / "notes.md"]
    removeFile(work / "notes.md")
    lv.reload()
    check lv.selCount == 0 and lv.itemIndex == -1

  test "opening folders and files":
    let lv = newShellListView(f, work)
    f.show()
    var opened: seq[string]
    var moved = 0
    lv.onOpenFile = proc(s: Control, path: string) = opened.add path
    lv.onDirectoryChange = proc(s: Control) = inc moved
    lv.itemIndex = 3
    lv.tap(keyEnter)
    check lv.directory == work / "src" and lv.names == "core,main.nim" and moved == 1
    check lv.itemIndex == -1
    lv.itemIndex = 1
    lv.tap(keyEnter)
    check opened == @[work / "src" / "main.nim"] and moved == 1
    lv.tap(keyBackspace)
    check lv.directory == work and lv.selectedPath == work / "src"
    lv.autoNavigate = false
    lv.tap(keyEnter)
    check lv.directory == work
    # with the mouse
    lv.autoNavigate = true
    discard f.paintIfDirty()
    f.layoutIfNeeded()
    let r = lv.itemRect(0)
    let p = lv.clientToForm(pointF(r.x + 40, r.y + 5))
    for kind in [ekMouseDown, ekMouseUp]:
      Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: p.x, y: p.y,
                                         button: mbLeft, clicks: 2, shift: {ssDouble}))
    check lv.directory == work / "Archive"
    discard f.paintIfDirty()                       # paints "Nothing to show here."
    # a handler that goes elsewhere wins
    lv.directory = work
    lv.onItemDblClick = proc(s: Control, index, column: int) = lv.directory = work / "src"
    let before = opened.len
    for kind in [ekMouseDown, ekMouseUp]:
      Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id, x: p.x, y: p.y,
                                         button: mbLeft, clicks: 2, shift: {ssDouble}))
    check lv.directory == work / "src" and opened.len == before
    lv.directory = "/"
    when not defined(windows): check not lv.goUp()

  test "folders that cannot be read":
    let lv = newShellListView(f, work / "nothing")
    f.show()
    check lv.count == 0 and lv.lastError.len > 0
    discard f.paintIfDirty()
    lv.directory = work & DirSep & "src" & DirSep & ".."
    check lv.directory == work and lv.lastError == ""
    let tv = newShellTreeView(f, work / "nothing")
    check tv.rows == "nothing"
    check tv.selected == nil and tv.path == ""

  test "the tree":
    let tv = newShellTreeView(f, work)
    let top = lastPathPart(work)
    check tv.rows == top & ",Archive,docs,empty,src"
    check tv.path == ""
    tv.path = work / "src" / "core"
    check tv.path == work / "src" / "core"
    check tv.rows == top & ",Archive,docs,empty,src,core"
    tv.path = work / "none"
    check tv.path == ""
    tv.path = work / "src" / "core" / "deep"
    createDir(work / "src" / "new")
    removeDir(work / "src" / "core" / "deep")
    tv.tap(keyF5)
    check tv.path == work / "src" / "core"
    check tv.rows == top & ",Archive,docs,empty,src,core,new"
    tv.findPath(work / "empty").expand()
    check not tv.findPath(work / "empty").hasChildren
    # a hidden folder appears when it is asked for
    tv.path = work / ".git" / "refs"
    check tv.path == work / ".git" / "refs"
    check tv.rows == top & ",.git,refs,Archive,docs,empty,src,core,new"
    tv.path = work
    tv.showFiles = true
    check "notes.md" in tv.rows and ".hidden" notin tv.rows
    tv.path = work / "notes.md"
    check tv.path == work / "notes.md" and not tv.selected.hasChildren
    # "*" opens one level, not the whole disk
    tv.path = work
    tv.selected.collapse()
    for i in 0 ..< tv.selected.childCount: tv.selected.child(i).collapse()
    tv.tap('*'.key)
    var typed = "*"
    tv.doKeyPress(typed)
    check tv.selected.expanded and not tv.findPath(work / "src").expanded

  test "the top of the computer":
    let tv = newShellTreeView(f)
    check tv.items.topCount >= 2 and tv.items.top(0).text == "Home"
    check tv.path == ""
    let home = getHomeDir()
    if dirExists(home):
      tv.path = home
      check tv.selected == tv.items.top(0)
    tv.path = work                                 # below "/" or a drive
    check cmpPaths(tv.path, work) == 0

  test "tree and list follow each other":
    let tv = newShellTreeView(f, work)
    let lv = newShellListView(f)
    f.show()
    var changes = 0
    lv.onDirectoryChange = proc(s: Control) = inc changes
    tv.path = work / "docs"
    tv.fileList = lv
    check lv.directory == work / "docs" and changes == 1
    tv.path = work / "src"
    check lv.directory == work / "src" and changes == 2
    lv.open(0)
    check tv.path == work / "src" / "core" and changes == 3
    lv.goUp()
    check tv.path == work / "src" and changes == 4
    check lv.selectedPath == work / "src" / "core"
    tv.showFiles = true
    tv.path = work / "src" / "main.nim"            # a file: its folder is shown
    check lv.directory == work / "src" and changes == 4
    tv.fileList = nil
    lv.directory = work
    tv.fileList = lv                               # the file stays selected
    check tv.path == work / "src" / "main.nim" and lv.directory == work / "src"
    lv.directory = getTempDir()                    # outside the tree
    check tv.path == ""
    tv.path = work / "src" / "core"
    removeDir(work / "src" / "core")
    var selected = 0
    tv.onChange = proc(s: Control, n: TreeNode) = inc selected
    tv.reload()
    check selected == 1
    check tv.path == work / "src" and lv.directory == work / "src"
    let other = newShellTreeView(f, work)
    other.fileList = lv
    check tv.fileList == nil
    lv.free()
    check other.fileList == nil
    other.path = work / "docs"
    let third = newShellListView(f)
    other.fileList = third
    other.free()
    third.directory = work

  test "form files":
    f.name = "F"
    let lv = newShellListView(f, work)
    lv.name = "files"
    lv.sortBy(1, soDescending)
    lv.filter = "*.md"
    let tv = newShellTreeView(f, work)
    tv.name = "folders"
    tv.fileList = lv
    tv.path = work / "src"
    let text = formToNfm(f)
    check "ListColumn" notin text and "Home" notin text
    let g = loadNfm(text)
    let tree = ShellTreeView(g.findComponent("folders"))
    let list = ShellListView(g.findComponent("files"))
    check tree.fileList == list and tree.path == work / "src"
    check list.directory == work / "src" and list.filter == "*.md"
    check list.sortColumn == 1 and list.sortOrder == soDescending
    check list.columns.len == 4
    check formToNfm(g) == text

  test "onKeyDown comes before the keys of the views":
    makeFiles()
    let lv = newShellListView(f)
    lv.directory = work / "src"
    let tv = newShellTreeView(f, work)
    var seen = 0
    let handler = proc(s: Control, key: var Key, sh: ShiftState) =
      inc seen
      if seen == 1: key = Key(0)
    lv.onKeyDown = handler
    lv.tap(keyBackspace)
    check seen == 1 and lv.directory == work / "src"
    lv.tap(keyBackspace)
    check seen == 2 and lv.directory == work
    seen = 0
    tv.onKeyDown = handler
    tv.tap(keyF5)
    tv.tap(keyF5)
    check seen == 2

  test "a handler that disables the view, or takes the star, is obeyed":
    let lv = newShellListView(f, work)
    lv.itemIndex = lv.indexOfFile("notes.md")
    var opened = 0
    lv.onOpenFile = proc(s: Control, path: string) = inc opened
    lv.onKeyDown = proc(s: Control, key: var Key, sh: ShiftState) = s.enabled = false
    lv.tap(keyEnter)
    check opened == 0
    let tv = newShellTreeView(f, work)
    let top = tv.items[0]
    top.collapse()
    tv.selected = top
    var star = "*"
    tv.onKeyDown = proc(s: Control, key: var Key, sh: ShiftState) = key = Key(0)
    tv.tap('*'.key)
    tv.doKeyPress(star)
    check not top.expanded
    tv.onKeyDown = nil
    tv.tap('*'.key)
    star = "*"
    tv.doKeyPress(star)
    check top.expanded
    # a star key whose text never came does not swallow the next star
    top.collapse()
    tv.onKeyDown = proc(s: Control, key: var Key, sh: ShiftState) = s.enabled = false
    tv.tap('*'.key)
    check not top.expanded
    tv.onKeyDown = nil
    tv.enabled = true
    tv.tap('8'.key, {ssShift})
    star = "*"
    tv.doKeyPress(star)
    check top.expanded

  test "a big folder is quick":
    createDir(work / "many")
    for i in 1 .. 3000: writeFile(work / "many" / "f" & $i, "")
    let lv = newShellListView(f)
    let t0 = cpuTime()
    lv.directory = work / "many"
    lv.multiSelect = true
    lv.selectAll()
    lv.reload()
    check lv.selCount == 3000 and lv.itemCaption(2999) == "f3000"
    check cpuTime() - t0 < 2.0

removeDir(work)
