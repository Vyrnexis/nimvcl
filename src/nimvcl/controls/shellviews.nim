## `ShellTreeView` and `ShellListView` (VCL TShellTreeView, TShellListView): the
## folders of the computer as a tree, and the files of one folder as a list.
##
##   tree.fileList = list        # they follow each other from here on
##   tree.path = getHomeDir()
##   list.onOpenFile = proc(sender: Control, path: string) = Application.openFile(path)
##
## Both only read the disk: they never change, start or delete a file. A folder
## is read when it is opened, on the UI thread, and again with `reload` or F5;
## nothing watches it in between.

import std/[os, sets, strutils, times, unicode]
from std/algorithm import sort
import ../graphics/[path, imagecanvas]
import ../platform/[clipboard, localedate]
import ./common, ./treeview, ./listview, ./dateformat

type
  FileEntry* = object
    ## A file or folder of a `ShellListView`.
    name*: string
    isFolder*: bool
    size*: BiggestInt             ## bytes; 0 for a folder
    time*: Time                   ## of the last change
    key: string                   ## what it is sorted by: the name in lower case

  OpenFileEvent* = proc(sender: Control, path: string)

  ShellTreeView* = ref object of TreeView
    fRootDir: string
    fTops: seq[tuple[node: TreeNode, path: string]]
    fShowHidden, fShowFiles: bool
    fFileList: ShellListView
    fTelling: bool                ## the tree and the list are telling each other
    fSkipStar: bool               ## the key of the next `*` is dealt with

  ShellListView* = ref object of ListView
    fDirectory, fFilter, fError: string
    fEntries: seq[FileEntry]
    fShowHidden, fShowFolders: bool
    fTree: ShellTreeView          ## the tree whose `fileList` this is
    autoNavigate*: bool           ## opening a folder shows its files (default true)
    onDirectoryChange*: NotifyEvent
    onOpenFile*: OpenFileEvent    ## a double click or Enter on a file

const
  FolderIcon = 0
  FileIcon = 1
  DriveIcon = 2
  FileKinds = {pcFile, pcLinkToFile}

# ------------------------------------------------------------------- helpers

func compareNames*(a, b: string): int =
  ## Compares names as a file manager does: "file 9" comes before "file 10".
  ## Letter case counts; compare the names in lower case to ignore it.
  var i, j = 0
  while i < a.len and j < b.len:
    if a[i] in Digits and b[j] in Digits:
      while i < a.len and a[i] == '0': inc i
      while j < b.len and b[j] == '0': inc j
      let (si, sj) = (i, j)
      while i < a.len and a[i] in Digits: inc i
      while j < b.len and b[j] in Digits: inc j
      if i - si != j - sj: return cmp(i - si, j - sj)      # more digits: larger
      for k in 0 ..< i - si:
        if a[si + k] != b[sj + k]: return cmp(a[si + k], b[sj + k])
    else:
      if a[i] != b[j]: return cmp(a[i], b[j])
      inc i
      inc j
  result = cmp(a.len - i, b.len - j)
  if result == 0: result = cmp(a.len, b.len)               # "01" and "1"

func matchesPattern(name, pattern: string): bool =
  ## `*` is any text, `?` one character.
  var i, j = 0
  var star = -1
  var mark = 0
  while i < name.len:
    if j < pattern.len and pattern[j] == '*':
      star = j
      mark = i
      inc j
    elif j < pattern.len and (pattern[j] == name[i] or pattern[j] == '?'):
      # a "?" takes all bytes of a character
      i += (if pattern[j] == '?': max(name.runeLenAt(i), 1) else: 1)
      inc j
    elif star >= 0:
      mark += max(name.runeLenAt(mark), 1)
      i = mark
      j = star + 1
    else: return false
  while j < pattern.len and pattern[j] == '*': inc j
  j == pattern.len

func matchesFilter*(name, filter: string): bool =
  ## Whether a file name fits one of the patterns, such as "*.png;*.jpg". Letter
  ## case does not count, and an empty filter fits everything.
  result = true
  let low = unicode.toLower(name)
  for part in filter.split(';'):
    let p = unicode.toLower(part.strip())
    if p.len == 0: continue
    if low.matchesPattern(p): return true
    result = false

func fileSizeText*(bytes: BiggestInt): string =
  ## "512 bytes", "14 KB", "3.2 MB".
  if bytes < 1024: return $bytes & (if bytes == 1: " byte" else: " bytes")
  if bytes < 1024 * 1024: return $((bytes + 1023) div 1024) & " KB"
  var v = bytes.float / (1024 * 1024)
  for unit in [" MB", " GB", " TB"]:
    if v < 1024 or unit == " TB": return formatFloat(v, ffDecimal, 1) & unit
    v = v / 1024
  ""

proc absolute(path: string): string =
  ## Without "~", "..", and a separator at the end; "" stays "".
  if path.len == 0: return ""
  result = path
  try: result = normalizedPath(absolutePath(expandTilde(path)))
  except CatchableError: discard              # no current folder: as it is

func isRootFolder(path: string): bool =
  path == "/" or (path.len == 3 and path[1] == ':')

proc parentFolder(path: string): string =
  ## "" for a drive or "/".
  if path.isRootFolder: "" else: parentDir(path)

proc samePath(a, b: string): bool = cmpPaths(a, b) == 0

proc isInside(path, folder: string): bool =
  ## Also when they are the same.
  if folder.len == 0 or path.len < folder.len: return false
  if not samePath(path.substr(0, folder.high), folder): return false
  path.len == folder.len or folder[^1] in {DirSep, AltSep} or path[folder.len] in {DirSep, AltSep}

proc folderLabel(path: string): string =
  result = if path.isRootFolder: path else: lastPathPart(path)
  if result.len == 0: result = path

when defined(windows):
  proc getLogicalDrives(): uint32 {.stdcall, dynlib: "kernel32", importc: "GetLogicalDrives".}

proc topFolders(root: string): seq[tuple[label, path: string]] =
  result = @[]
  if root.len > 0: return @[(root.folderLabel, root)]
  let home = absolute(getHomeDir())
  if home.len > 0 and not home.isRootFolder: result.add ("Home", home)
  when defined(windows):
    let drives = getLogicalDrives()
    for i in 0 .. 25:
      if (drives and (1'u32 shl i)) != 0:
        let drive = $chr(ord('A') + i) & ":\\"
        result.add (drive, drive)
  else: result.add ("/", "/")

proc drawFolder(c: Canvas) =
  var back = PathData()
  back.moveTo(1, 13)
  back.lineTo(1, 3.5)
  back.quadCurveTo(1, 2.5, 2, 2.5)
  back.lineTo(6, 2.5)
  back.lineTo(7.5, 4.5)
  back.lineTo(14, 4.5)
  back.quadCurveTo(15, 4.5, 15, 5.5)
  back.lineTo(15, 13)
  back.closePath()
  c.fillPath(back, rgb(0xd9, 0x8c, 0x1a))
  c.fillRoundRect(rectF(1, 6, 14, 7.5), 1, rgb(0xf5, 0xb0, 0x3c))

proc drawFile(c: Canvas) =
  var page = PathData()
  page.moveTo(3, 1.5)
  page.lineTo(9.5, 1.5)
  page.lineTo(13, 5)
  page.lineTo(13, 14.5)
  page.lineTo(3, 14.5)
  page.closePath()
  c.fillPath(page, rgb(0xf4, 0xf6, 0xf9))
  c.strokePath(page, rgb(0x7a, 0x86, 0x99), pen(1, join = ljRound))
  var fold = PathData()
  fold.addPolygon([pointF(9.5, 1.5), pointF(9.5, 5), pointF(13, 5)], closed = false)
  c.strokePath(fold, rgb(0x7a, 0x86, 0x99), pen(1, join = ljRound))

proc drawDrive(c: Canvas) =
  c.fillRoundRect(rectF(1, 5, 14, 7), 1.5, rgb(0x7a, 0x86, 0x99))
  c.fillRect(rectF(3, 8, 6, 1), rgb(0xf4, 0xf6, 0xf9))
  c.fillEllipse(rectF(11.5, 7.5, 2, 2), rgb(0x5f, 0xd0, 0x7a))

proc shellIcons(size: int): ImageList =
  ## Twice as many pixels as `size`, for screens with a high scale. In the order
  ## of the constants above.
  result = newImageList(size.float32, size.float32)
  proc icon(which: int): Image =
    result = newImage(size * 2, size * 2)
    result.drawOn(proc(c: Canvas) =
      case which
      of FolderIcon: c.drawFolder()
      of FileIcon: c.drawFile()
      else: c.drawDrive(), scale = size / 8)
  try:
    for which in FolderIcon .. DriveIcon: result.add icon(which)
  except CatchableError: discard              # without a font: no pictures

proc addSorted(list: var seq[FileEntry]) =
  ## Folders first, then by name.
  list.sort(proc(a, b: FileEntry): int =
    if a.isFolder != b.isFolder: return (if a.isFolder: -1 else: 1)
    compareNames(a.key, b.key))

proc entryKey(name: string): string = unicode.toLower(name)

# ------------------------------------------------------------- ShellListView

func directory*(lv: ShellListView): string = lv.fDirectory
func filter*(lv: ShellListView): string = lv.fFilter
func showHidden*(lv: ShellListView): bool = lv.fShowHidden
func showFolders*(lv: ShellListView): bool = lv.fShowFolders
func lastError*(lv: ShellListView): string = lv.fError
  ## Why the folder could not be read; "" when it could.
func entry*(lv: ShellListView, i: int): FileEntry =
  ## Row `i`; an empty entry when there is none.
  if i in 0 ..< lv.fEntries.len: lv.fEntries[i] else: FileEntry()
proc pathOf*(lv: ShellListView, i: int): string =
  ## The full path of row `i`, "" when there is none.
  if i in 0 ..< lv.fEntries.len: lv.fDirectory / lv.fEntries[i].name else: ""
proc selectedPath*(lv: ShellListView): string = lv.pathOf(lv.itemIndex)
proc selectedPaths*(lv: ShellListView): seq[string] =
  ## Of every selected row, with `multiSelect`.
  result = @[]
  for i in lv.selectedIndices: result.add lv.pathOf(i)

proc indexOfFile*(lv: ShellListView, name: string): int =
  ## The row of a file or folder, -1 for none.
  for i in 0 ..< lv.fEntries.len:
    if samePath(lv.fEntries[i].name, name): return i
  -1

func typeText(e: FileEntry): string =
  if e.isFolder: return "Folder"
  let ext = e.name.splitFile.ext
  if ext.len > 1: unicode.toUpper(ext.substr(1)) & " file" else: "File"

proc sortEntries(lv: ShellListView) =
  let col = lv.sortColumn
  let down = lv.sortOrder == soDescending
  lv.fEntries.sort(proc(a, b: FileEntry): int =
    if a.isFolder != b.isFolder: return (if a.isFolder: -1 else: 1)
    result = case col
             of 1: cmp(a.size, b.size)
             of 2: cmp(a.typeText, b.typeText)
             of 3: cmp(a.time, b.time)
             else: 0
    if result == 0: result = compareNames(a.key, b.key)
    if down: result = -result)

proc keepSelection(lv: ShellListView, change: proc()) =
  ## Selects the same files again after `change`, as far as they still exist.
  let focus = lv.entry(lv.itemIndex).name
  var names = initHashSet[string]()
  for i in lv.selectedIndices: names.incl lv.entry(i).name
  change()
  var rows: seq[int] = @[]
  for i in 0 ..< lv.fEntries.len:
    if names.len > 0 and lv.fEntries[i].name in names: rows.add i
  lv.itemsCount = lv.fEntries.len
  if rows.len > 0: lv.setSelection(rows, lv.indexOfFile(focus))
  else: lv.itemIndex = -1
  lv.refreshData()

proc readEntries(lv: ShellListView) =
  lv.fEntries.setLen(0)
  lv.fError = ""
  if lv.fDirectory.len == 0: return
  try:
    for kind, path in walkDir(lv.fDirectory, checkDir = true):
      var e = FileEntry(name: lastPathPart(path), isFolder: kind notin FileKinds)
      if e.isFolder:
        if not lv.fShowFolders: continue
      elif not e.name.matchesFilter(lv.fFilter): continue
      if not lv.fShowHidden and isHidden(path): continue
      try:
        let info = getFileInfo(path)
        if not e.isFolder: e.size = info.size
        e.time = info.lastWriteTime
      except OSError: discard                 # a link to nothing is still listed
      e.key = entryKey(e.name)
      lv.fEntries.add e
  except OSError as err: lv.fError = err.msg.splitLines()[0]
  lv.sortEntries()

proc reload*(lv: ShellListView) =
  ## Reads the folder again (F5). The selected files stay selected.
  lv.keepSelection(proc() = lv.readEntries())

proc `path=`*(tv: ShellTreeView, v: string)

proc `directory=`*(lv: ShellListView, v: string) =
  ## The folder to list; "" lists nothing. When it cannot be read the list is
  ## empty and shows why (`lastError`).
  let dir = absolute(v)
  if samePath(dir, lv.fDirectory): return
  lv.itemIndex = -1
  lv.fDirectory = dir
  lv.readEntries()
  lv.itemsCount = lv.fEntries.len
  lv.scrollTo(0, 0)
  lv.refreshData()
  let tree = lv.fTree
  if tree != nil and not tree.fTelling:
    tree.fTelling = true
    try: tree.path = dir
    finally: tree.fTelling = false
  if lv.onDirectoryChange != nil: lv.onDirectoryChange(lv)

proc `filter=`*(lv: ShellListView, v: string) =
  ## Patterns for the files, such as "*.png;*.jpg"; "" shows all. Folders are
  ## always shown.
  if v == lv.fFilter: return
  lv.fFilter = v
  lv.reload()
proc `showHidden=`*(lv: ShellListView, v: bool) =
  if v == lv.fShowHidden: return
  lv.fShowHidden = v
  lv.reload()
proc `showFolders=`*(lv: ShellListView, v: bool) =
  if v == lv.fShowFolders: return
  lv.fShowFolders = v
  lv.reload()

proc sortBy*(lv: ShellListView, column: int, order = soAscending) =
  ## 0 name, 1 size, 2 type, 3 time; folders always come first.
  listview.`sortColumn=`(ListView(lv), column)
  listview.`sortOrder=`(ListView(lv), order)
  lv.keepSelection(proc() = lv.sortEntries())
proc `sortColumn=`*(lv: ShellListView, v: int) = lv.sortBy(v, lv.sortOrder)
proc `sortOrder=`*(lv: ShellListView, v: SortOrder) = lv.sortBy(lv.sortColumn, v)

proc goUp*(lv: ShellListView): bool {.discardable.} =
  ## Shows the parent folder and selects the one it came from (Backspace,
  ## Alt+Up). False at the top.
  let dir = lv.fDirectory
  let up = parentFolder(dir)
  if up.len == 0: return false
  lv.directory = up
  lv.itemIndex = lv.indexOfFile(lastPathPart(dir))
  true

proc open*(lv: ShellListView, i: int) =
  ## What a double click and Enter do: shows a folder (`autoNavigate`), or fires
  ## `onOpenFile`.
  if i notin 0 ..< lv.fEntries.len: return
  let path = lv.pathOf(i)
  if not lv.fEntries[i].isFolder:
    if lv.onOpenFile != nil: lv.onOpenFile(lv, path)
  elif lv.autoNavigate: lv.directory = path

proc copyToClipboard*(lv: ShellListView): bool {.discardable.} =
  ## Copies the selected files, for a file manager to paste (Ctrl+C).
  let paths = lv.selectedPaths
  paths.len > 0 and setClipboardContent(ClipboardContent(files: paths))

method fillItem*(lv: ShellListView, item: ListItem) =
  if item.index in 0 ..< lv.fEntries.len:
    let e = lv.fEntries[item.index]
    item.caption = e.name
    item.imageIndex = if e.isFolder: FolderIcon else: FileIcon
    var changed = ""
    if e.time != Time():
      let t = e.time.local
      changed = formatDate(t.year, t.month.ord, t.monthday, dateSettings.shortDateFormat,
                           dateSettings) & "  " &
                formatTime(t.hour, t.minute, t.second, dateSettings.timeFormat, dateSettings)
    item.subItems = @[if e.isFolder: "" else: fileSizeText(e.size), e.typeText, changed]
  procCall fillItem(ListView(lv), item)

method doColumnClick*(lv: ShellListView, column: ListColumn) =
  let again = column.index == lv.sortColumn and lv.sortOrder == soAscending
  lv.sortBy(column.index, if again: soDescending else: soAscending)
  procCall doColumnClick(ListView(lv), column)

method doDblClick*(lv: ShellListView) =
  let i = lv.hitTestAt(lv.lastMousePos).index
  let path = lv.pathOf(i)
  procCall doDblClick(ListView(lv))
  if lv.pathOf(i) == path: lv.open(i)         # unless a handler showed something else

method doKeyDown*(lv: ShellListView, key: var Key, shift: ShiftState) =
  let mods = shift * {ssShift, ssCtrl, ssAlt, ssSuper}
  let opens = key == keyEnter and mods == {} and lv.itemIndex >= 0
  let up = (key == keyBackspace and mods == {}) or (key == keyUp and mods == {ssAlt})
  let reloads = key == keyF5 and mods == {}
  let copies = key == 'c'.key and mods == {ssCtrl} and lv.selCount > 0
  if not (opens or up or reloads or copies) or not lv.isEnabled or lv.isEditing:
    procCall doKeyDown(ListView(lv), key, shift)
    return
  procCall doKeyDown(Control(lv), key, shift)      # `onKeyDown` may take it
  if key == Key(0) or not lv.isEnabled or lv.isEditing: return
  key = Key(0)
  if opens: lv.open(lv.itemIndex)
  elif up: lv.goUp()
  elif reloads: lv.reload()
  else: lv.copyToClipboard()

method paint*(lv: ShellListView, c: Canvas) =
  procCall paint(ListView(lv), c)
  if lv.fEntries.len > 0 or lv.fDirectory.len == 0: return
  let t = lv.theme
  let vp = lv.viewport.inflate(-12)
  c.textRect(if lv.fError.len > 0: "This folder cannot be read.\n" & lv.fError
             else: "Nothing to show here.",
             lv.font, rectF(vp.x, vp.y, vp.w, min(vp.h, 72)),
             legible(t.textMuted, lv.fieldFill(t, lv.isEnabled)), taCenter, vaCenter, wrap = true)

proc initShellListView*(lv: ShellListView, owner: Component = nil) =
  lv.initListView(owner)
  lv.ownerData = true
  lv.readOnly = true
  lv.fShowFolders = true
  lv.autoNavigate = true
  lv.smallImages = shellIcons(16)
  lv.largeImages = shellIcons(48)
  lv.columns.add("Name", 220)
  lv.columns.add("Size", 80, taRight)
  lv.columns.add("Type", 90)
  lv.columns.add("Modified", 150)
  listview.`sortColumn=`(ListView(lv), 0)
  listview.`sortOrder=`(ListView(lv), soAscending)
  lv.setBounds(0, 0, 420, 220)

proc newShellListView*(parent: Container = nil, directory = "", left = 0'f32, top = 0'f32,
                       width = -1'f32, height = -1'f32): ShellListView {.discardable.} =
  new result
  result.initShellListView(parent)
  result.placeControl(parent, left, top, width, height)
  result.directory = directory

# ------------------------------------------------------------- ShellTreeView

func root*(tv: ShellTreeView): string = tv.fRootDir
func showHidden*(tv: ShellTreeView): bool = tv.fShowHidden
func showFiles*(tv: ShellTreeView): bool = tv.fShowFiles
func fileList*(tv: ShellTreeView): ShellListView = tv.fFileList

proc pathOf*(tv: ShellTreeView, n: TreeNode): string =
  ## The full path of a node, "" for nil.
  result = ""
  if n == nil or n.tree != tv: return
  var parts: seq[string] = @[]
  var p = n
  while p.parent != nil:
    parts.add p.text
    p = p.parent
  for (node, path) in tv.fTops:
    if node == p: result = path
  for i in countdown(parts.high, 0): result = result / parts[i]

proc path*(tv: ShellTreeView): string = tv.pathOf(tv.selected)
  ## The selected folder (or file, with `showFiles`); "" for none.

func isFolderNode(n: TreeNode): bool = n.imageIndex != FileIcon

proc addNode(parent: TreeNode, index: int, name: string, isFolder: bool): TreeNode =
  result = parent.insert(index, name)
  result.imageIndex = if isFolder: FolderIcon else: FileIcon
  result.selectedIndex = result.imageIndex
  result.hasChildren = isFolder

proc readChildren(tv: ShellTreeView, n: TreeNode) =
  ## The folders in `n`. One that cannot be read just has none.
  var list: seq[FileEntry] = @[]
  try:
    for kind, path in walkDir(tv.pathOf(n), checkDir = true):
      let isFolder = kind notin FileKinds
      if not (isFolder or tv.fShowFiles): continue
      if not tv.fShowHidden and isHidden(path): continue
      let name = lastPathPart(path)
      list.add FileEntry(name: name, isFolder: isFolder, key: entryKey(name))
  except OSError: discard
  list.addSorted()
  tv.beginUpdate()
  try:
    for e in list: discard n.addNode(n.childCount, e.name, e.isFolder)
    n.hasChildren = list.len > 0
  finally: tv.endUpdate()

proc childNamed(tv: ShellTreeView, n: TreeNode, name: string): TreeNode =
  ## Adds a folder the tree leaves out, such as a hidden one. nil when there is
  ## none on the disk either.
  if n.childCount == 0 and n.hasChildren: tv.readChildren(n)
  for k in n.children:
    if samePath(k.text, name): return k
  let path = tv.pathOf(n) / name
  if not dirExists(path): return nil
  let key = entryKey(name)
  var at = 0
  while at < n.childCount and n.child(at).isFolderNode and
        compareNames(entryKey(n.child(at).text), key) < 0: inc at
  n.addNode(at, name, true)

proc findPath*(tv: ShellTreeView, path: string): TreeNode =
  ## The node of a path below the root, reading the folders on the way; nil when
  ## there is none.
  let want = absolute(path)
  var base = ""
  result = nil
  for (node, top) in tv.fTops:                # the closest: Home rather than "/"
    if want.isInside(top) and top.len > base.len:
      result = node
      base = top
  if result == nil: return
  for part in want.substr(base.len).split({DirSep, AltSep}):
    if part.len == 0: continue
    result = tv.childNamed(result, part)
    if result == nil: return

proc `path=`*(tv: ShellTreeView, v: string) =
  ## Selects a folder and opens the ones above it. Nothing is selected when it
  ## does not exist or lies outside `root`.
  if v.len > 0 and samePath(absolute(v), tv.path): return
  tv.selected = tv.findPath(v)

proc addTops(tv: ShellTreeView) =
  tv.items.clear()
  tv.fTops.setLen(0)
  for (label, path) in topFolders(tv.fRootDir):
    let n = tv.items.addChild(nil, label)
    n.imageIndex = if path.isRootFolder: DriveIcon else: FolderIcon
    n.selectedIndex = n.imageIndex
    n.hasChildren = true
    tv.fTops.add (n, path)

proc collectOpen(tv: ShellTreeView, n: TreeNode, open: var seq[string]) =
  if not n.expanded: return
  open.add tv.pathOf(n)
  for k in n.children: tv.collectOpen(k, open)

proc rebuild(tv: ShellTreeView, open: seq[string], selected: string) =
  let y = tv.scrollPosY
  let wasSyncing = tv.fTelling
  tv.fTelling = true                          # the list hears of it once, at the end
  tv.beginUpdate()
  try:
    tv.addTops()
    for p in open:
      let n = tv.findPath(p)
      if n != nil: n.expand()
    var p = selected                          # or the closest that is left
    while p.len > 0 and tv.findPath(p) == nil: p = parentFolder(p)
    tv.path = p
  finally:
    tv.fTelling = wasSyncing
    tv.endUpdate()
  tv.scrollTo(tv.scrollPosX, y)

proc reload*(tv: ShellTreeView) =
  ## Reads the folders again (F5); the open ones stay open.
  var open: seq[string] = @[]
  for (node, path) in tv.fTops: tv.collectOpen(node, open)
  tv.rebuild(open, tv.path)

proc `root=`*(tv: ShellTreeView, v: string) =
  ## The folder at the top; "" (the default) shows the home folder and all drives.
  let dir = absolute(v)
  if samePath(dir, tv.fRootDir): return
  tv.fRootDir = dir
  tv.addTops()
  if dir.len > 0: tv.fTops[0].node.expand()
proc `showHidden=`*(tv: ShellTreeView, v: bool) =
  if v == tv.fShowHidden: return
  tv.fShowHidden = v
  tv.reload()
proc `showFiles=`*(tv: ShellTreeView, v: bool) =
  ## Files in the tree too; it shows folders only by default.
  if v == tv.fShowFiles: return
  tv.fShowFiles = v
  tv.reload()

proc folderOf(tv: ShellTreeView, n: TreeNode): string =
  if n == nil: "" elif n.isFolderNode: tv.pathOf(n) else: tv.pathOf(n.parent)

proc `fileList=`*(tv: ShellTreeView, lv: ShellListView) =
  ## The list that shows the files of the selected folder. The tree follows it
  ## when the user opens a folder there.
  if lv == tv.fFileList: return
  if tv.fFileList != nil: tv.fFileList.fTree = nil
  tv.fFileList = lv
  if lv == nil: return
  if lv.fTree != nil: lv.fTree.fFileList = nil
  lv.fTree = tv
  if tv.selected != nil:
    tv.fTelling = true
    try: lv.directory = tv.folderOf(tv.selected)
    finally: tv.fTelling = false
  elif lv.fDirectory.len > 0: tv.path = lv.fDirectory

method doExpanding*(tv: ShellTreeView, n: TreeNode, allow: var bool) =
  if n.childCount == 0: tv.readChildren(n)
  procCall doExpanding(TreeView(tv), n, allow)

method doChange*(tv: ShellTreeView) =
  if tv.fFileList != nil and not tv.fTelling and tv.selected != nil:
    tv.fTelling = true
    try: tv.fFileList.directory = tv.folderOf(tv.selected)
    finally: tv.fTelling = false
  procCall doChange(TreeView(tv))

method doKeyDown*(tv: ShellTreeView, key: var Key, shift: ShiftState) =
  tv.fSkipStar = false                 # the text of an earlier key may never have come
  let reloads = key == keyF5
  # the second is the keypad's; a TreeView would read the whole disk
  let expands = key == '*'.key or key == Key(0x40000055)
  if not (reloads or expands) or not tv.isEnabled or tv.isEditing or
     shift * {ssCtrl, ssAlt, ssSuper} != {}:
    procCall doKeyDown(TreeView(tv), key, shift)
    return
  tv.fSkipStar = expands                           # done or refused here
  procCall doKeyDown(Control(tv), key, shift)      # `onKeyDown` may take it
  if key == Key(0) or not tv.isEnabled or tv.isEditing: return
  key = Key(0)
  if reloads: tv.reload()
  elif tv.selected != nil: tv.selected.expand()

method doKeyPress*(tv: ShellTreeView, text: var string) =
  if text == "*":
    if tv.selected != nil and not tv.isEditing and not tv.fSkipStar: tv.selected.expand()
    text = ""
  tv.fSkipStar = false
  procCall doKeyPress(TreeView(tv), text)

method releaseResources*(tv: ShellTreeView) =
  tv.fileList = nil
  procCall releaseResources(TreeView(tv))

method releaseResources*(lv: ShellListView) =
  if lv.fTree != nil: lv.fTree.fileList = nil
  procCall releaseResources(ListView(lv))

proc initShellTreeView*(tv: ShellTreeView, owner: Component = nil) =
  tv.initTreeView(owner)
  tv.readOnly = true
  tv.images = shellIcons(16)
  tv.addTops()

proc newShellTreeView*(parent: Container = nil, root = "", left = 0'f32, top = 0'f32,
                       width = -1'f32, height = -1'f32): ShellTreeView {.discardable.} =
  new result
  result.initShellTreeView(parent)
  result.placeControl(parent, left, top, width, height)
  result.root = root
