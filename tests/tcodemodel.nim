## CodeModel: pure logic, no SDL.

import std/[unittest, strutils, random, os, unicode, tempfiles, atomics, times]
when defined(posix): import std/posix
import nimvcl/controls/codemodel

proc mk(s: string): CodeModel = newCodeModel(s)

suite "codemodel load":
  test "lines, endings and trailing newline":
    let m = mk("a\nb\nc")
    check m.lineCount == 3 and m.text == "a\nb\nc"
    check not m.trailingNewline and m.lineEnding == leLF
    let t = mk("a\r\nb\r\n")
    check t.lineCount == 3 and t.line(0) == "a" and t.line(2) == ""
    check t.lineEnding == leCRLF and t.trailingNewline and not t.mixedEndings
    check t.toText == "a\r\nb\r\n"
    check t.text == "a\nb\n"
    check mk("").lineCount == 1

  test "mixed endings are reported and normalised to the dominant one":
    let m = newCodeModel()
    let r = m.loadText("a\r\nb\r\nc\nd")
    check r.mixedEndings and r.lineEnding == leCRLF and r.lines == 4
    check m.toText == "a\r\nb\r\nc\r\nd"

  test "a normalized lone CR counts once when choosing the dominant ending":
    let m = newCodeModel()
    let r = m.loadText("a\r\nb\r\nc\rd")
    check r.loneCr == 1 and r.mixedEndings and r.lineEnding == leCRLF
    check m.toText == "a\r\nb\r\nc\r\nd"

  test "a lone CR is a line break":
    let m = newCodeModel()
    let r = m.loadText("a\rb\nc\r\nd\r")
    check m.lineCount == 5 and m.line(0) == "a" and m.line(1) == "b" and m.line(3) == "d"
    check r.loneCr == 2 and m.trailingNewline and r.bytes == 9
    check mk("a\rb").lineCount == 2 and mk("a\r\nb").lineCount == 2
    let mac = mk("x\ry\rz")
    check mac.lineCount == 3 and mac.lineEnding == leLF and not mac.mixedEndings

  test "invalid UTF-8 becomes U+FFFD and is counted":
    let m = newCodeModel()
    let r = m.loadText("ok\n\xFF\xFEab\n\xC3(\nfine é")
    check r.invalidBytes == 3
    check m.line(1) == "\u{FFFD}\u{FFFD}ab"
    check m.line(2) == "\u{FFFD}("
    check m.line(3) == "fine é"
    check r.bytes == 18
    # truncated sequence at the end and an overlong one
    let r2 = m.loadText("a\xE2\x82")
    check r2.invalidBytes == 2 and m.line(0) == "a\u{FFFD}\u{FFFD}"
    check m.loadText("\xC0\x80").invalidBytes == 2

  test "tabs and control characters are stored as-is":
    let m = mk("\tx\x01y")
    check m.line(0) == "\tx\x01y"

  test "file round trip keeps bytes, BOM is stripped":
    let dir = getTempDir() / "tcodemodel_rt"
    createDir dir
    let p = dir / "a.txt"
    for content in ["x\r\ny\r\n", "one\ntwo", "", "\n\n"]:
      writeFile(p, content)
      let m = newCodeModel()
      discard m.loadFile(p)
      m.saveFile(p)
      check readFile(p) == content
    writeFile(p, "\xEF\xBB\xBFhi")
    let m = newCodeModel()
    discard m.loadFile(p)
    check m.text == "hi"
    check m.hasBom
    m.saveFile(p, ensureTrailingNewline = true)
    check readFile(p) == "\xEF\xBB\xBFhi\n"       # the BOM is kept
    m.hasBom = false
    m.saveFile(p)
    check readFile(p) == "hi"
    check not m.loadText("hi").bom and not m.hasBom
    check m.loadText("\xEF\xBB\xBFa\r\nb").bom and m.toText == "a\r\nb"
    removeDir dir

  when defined(linux):
    test "a write cut short by a file size limit fails and keeps the old file":
      # the text sits in the stdio buffer until the flush: its error used to be
      # dropped, the short file replaced the old one and the save "worked".
      # The limit and the ignored SIGXFSZ stay in a child process.
      var RLIMIT_FSIZE {.importc: "RLIMIT_FSIZE", header: "<sys/resource.h>".}: cint
      let dir = createTempDir("tcodemodel-limit-", "")
      let p = dir / "a.txt"
      writeFile(p, "old\n")
      let m = mk("x".repeat(620))
      let pid = fork()
      if pid == 0:
        discard signal(SIGXFSZ, SIG_IGN)            # EFBIG instead of the signal
        var lim: RLimit
        discard getrlimit(RLIMIT_FSIZE, lim)
        lim.rlim_cur = 64
        if setrlimit(RLIMIT_FSIZE, lim) != 0: exitnow(3)
        var code = 1
        try: m.saveFile(p)
        except IOError: code = 0
        exitnow(code.cint)
      var status: cint
      doAssert waitpid(pid, status, 0) == pid
      check WIFEXITED(status) and WEXITSTATUS(status) == 0
      check readFile(p) == "old\n"
      var left: seq[string]
      for f in walkDir(dir): left.add f.path.extractFilename
      check left == @["a.txt"]                       # no temporary file left
      removeDir dir

  when defined(posix):
    test "the temporary file is new: a link at a likely name is not written through":
      let dir = createTempDir("tcodemodel-tmp-", "")
      let p = dir / "a.txt"
      let victim = dir / "victim.txt"
      writeFile(p, "old\n")
      writeFile(victim, "keep\n")
      setFilePermissions(p, {fpUserRead, fpUserWrite, fpGroupRead})
      createSymlink(victim, p & ".nimvcl-tmp")       # a name an older version used
      let m = mk("new\n")
      m.saveFile(p)
      check readFile(p) == "new\n"
      check readFile(victim) == "keep\n"
      check symlinkExists(p & ".nimvcl-tmp")         # not ours: left alone
      check getFilePermissions(p) == {fpUserRead, fpUserWrite, fpGroupRead}
      var n = 0
      for f in walkDir(dir): inc n
      check n == 3
      removeDir dir

  when defined(posix):
    test "saving a file whose name fills the file name limit works":
      let dir = createTempDir("tcodemodel-long-", "")
      let p = dir / repeat('n', 250)                 # NAME_MAX is 255 on common file systems
      writeFile(p, "old\n")
      let m = mk("new\n")
      m.saveFile(p)
      check readFile(p) == "new\n"
      var n = 0
      for f in walkDir(dir): inc n
      check n == 1
      removeDir dir

    test "set-ID bits are not carried over, the group and permissions are kept":
      let dir = createTempDir("tcodemodel-mode-", "")
      let p = dir / "a.txt"
      writeFile(p, "old\n")
      check chmod(p.cstring, Mode(0o2640)) == 0
      let me = getegid()
      var other = me                                 # a second group of this user, if any
      var gs: array[256, Gid]
      let ng = getgroups(256, addr gs)
      for i in 0 ..< max(ng, 0):
        if gs[i] != me:
          other = gs[i]
          break
      if other != me: check chown(p.cstring, Uid(high(uint32)), other) == 0
      let m = mk("new\n")
      m.saveFile(p)
      check readFile(p) == "new\n"
      var st: Stat
      check stat(p.cstring, st) == 0
      check (st.st_mode.int and 0o7777) == 0o640     # no set-group-ID
      check st.st_gid == other
      removeDir dir

    test "a stat error other than a missing file fails the save and leaves nothing":
      let dir = createTempDir("tcodemodel-loop-", "")
      let p = dir / "loop"
      createSymlink("loop", p)                       # stat: ELOOP
      let m = mk("new\n")
      expect IOError: m.saveCopy(p)
      var n = 0
      for f in walkDir(dir): inc n
      check n == 1 and symlinkExists(p)
      let q = dir / "fresh.txt"                      # a missing file is just a new file
      m.saveCopy(q)
      check readFile(q) == "new\n"
      removeDir dir

  when defined(posix):
    test "the temporary file is made next to the file, not next to its folder":
      # it used to be named "<folder>.<name>...", one level up: a save failed
      # when only the file's own folder was writable
      let top = createTempDir("tcodemodel-dir-", "")
      let sub = top / "sub"
      createDir sub
      let p = sub / "a.txt"
      writeFile(p, "old\n")
      setFilePermissions(top, {fpUserRead, fpUserExec})
      try:
        mk("new\n").saveFile(p)
        check readFile(p) == "new\n"
      finally:
        setFilePermissions(top, {fpUserRead, fpUserWrite, fpUserExec})
      var left: seq[string]
      for f in walkDir(top): left.add f.path.extractFilename
      check left == @["sub"]
      removeDir top

  when defined(linux):
    test "a folder link to another file system: the file is replaced in one step":
      # the temporary file landed on the link's side and the replace became a
      # copy and delete (which a full disk leaves half written)
      if not dirExists("/dev/shm"): skip()
      else:
        let here = createTempDir("tcodemodel-link-", "")
        let there = createTempDir("tcodemodel-other-", "", "/dev/shm")
        createSymlink(there, here / "link")
        let p = here / "link" / "a.txt"
        writeFile(p, "old\n")
        var before, after: Stat
        doAssert stat(p.cstring, before) == 0
        mk("new\n").saveFile(p)
        doAssert stat(p.cstring, after) == 0
        check readFile(p) == "new\n"
        check after.st_ino != before.st_ino          # renamed into place, not copied over
        var left: seq[string]
        for f in walkDir(here): left.add f.path.extractFilename
        check left == @["link"]
        removeDir here
        removeDir there

    test "a path through a link and \"..\": the temporary file is where the system puts the file":
      # "link/.." was cleaned up as written, so the temporary file went to
      # the folder the link is in, not the one the system reaches
      let top = createTempDir("tcodemodel-dotdot-", "")
      createDir top / "real" / "sub"
      createSymlink(top / "real" / "sub", top / "link")
      let p = top / "link" & "/../a.txt"            # the system: real/a.txt
      writeFile(top / "real" / "a.txt", "old\n")
      setFilePermissions(top, {fpUserRead, fpUserExec})
      try:
        mk("new\n").saveFile(p)
        check readFile(top / "real" / "a.txt") == "new\n"
      finally:
        setFilePermissions(top, {fpUserRead, fpUserWrite, fpUserExec})
      check not fileExists(top / "a.txt")
      removeDir top

    test "a new file gets the umask in force when it is saved":
      # the umask was read once at start
      let dir = createTempDir("tcodemodel-newmode-", "")
      let saved = umask(0o077)
      try:
        mk("x\n").saveFile(dir / "private.txt")
        discard umask(0o002)
        mk("x\n").saveFile(dir / "shared.txt")
      finally:
        discard umask(saved)
      check getFilePermissions(dir / "private.txt") == {fpUserRead, fpUserWrite}
      check getFilePermissions(dir / "shared.txt") ==
        {fpUserRead, fpUserWrite, fpGroupRead, fpGroupWrite, fpOthersRead}
      var n = 0
      for f in walkDir(dir): inc n
      check n == 2                                     # no probe left
      removeDir dir

    test "saving does not change the process umask, which other threads use":
      # it was set to 0 for a moment to read it: a file another thread made
      # then was open to everyone
      proc readUmask(): string =
        for line in lines("/proc/self/status"):
          if line.startsWith("Umask:"): return line.split(':')[1].strip
      var stop, seenZero: Atomic[bool]
      var th: Thread[ptr (Atomic[bool], Atomic[bool])]
      var flags = (stop, seenZero)
      let mask = umask(0o022)
      createThread(th, proc (f: ptr (Atomic[bool], Atomic[bool])) {.thread.} =
        while not f[0].load:
          if readUmask() == "0000": f[1].store(true)
      , addr flags)
      let dir = createTempDir("tcodemodel-umask-", "")
      let m = mk("x\n")
      let t0 = epochTime()
      var i = 0
      while epochTime() - t0 < 2.0 and not flags[1].load:
        let p = dir / ("f" & $i & ".txt")
        m.saveFile(p)                                # new files: the default mode is read
        removeFile p
        inc i
      flags[0].store(true)
      joinThread th
      discard umask(mask)
      check not flags[1].load
      removeDir dir

  test "a name outside the ANSI code page is saved under that name":
    # Windows: the narrow fopen read "é" in the ANSI code page ("Ã©")
    let dir = createTempDir("tcodemodel-name-", "")
    let p = dir / "é ж 字.txt"
    mk("new\n").saveFile(p)
    check readFile(p) == "new\n"
    var left: seq[string]
    for f in walkDir(dir): left.add f.path.extractFilename
    check left == @["é ж 字.txt"]
    removeDir dir

suite "codemodel positions":
  test "snapping and offsets":
    let m = mk("héllo\nwörld\n!")
    check m.snapPos((0, 2)) == (0, 1)
    check m.snapPos((9, 0)) == m.docEnd
    check m.snapPos((-1, 5)) == (0, 0)
    check m.offsetOf((1, 0)) == "héllo".len + 1
    check m.posAtOffset(m.offsetOf((1, 3))) == (1, 3)
    check m.posAtOffset(10_000) == (2, 1)
    check m.textBetween((0, 1), (1, 3)) == "éllo\nwö"

  test "visual columns with tabs":
    check visualCol("\tab", 1, 4) == 4
    check visualCol("a\tb", 2, 4) == 4
    check visualCol("abc\td", 4, 4) == 4
    check visualCol("héllo", 3, 4) == 2
    check colAtVisual("\tab", 4, 4) == 1
    check colAtVisual("\tab", 2, 4) == 0
    check colAtVisual("\tab", 2, 4, roundNearest = true) == 1
    check colAtVisual("ab", 99, 4) == 2
    check colAtVisual("héllo", 2, 4) == 3
    check indentWidth("\t  x", 4) == 6 and indentWidth("   ", 4) == -1
    check indentWidth("", 4) == -1
    let m = mk("\tx")
    m.tabWidth = 8
    check visualCol(m.line(0), 1, m.tabWidth) == 8

  test "word boundaries use code identifiers":
    check wordLeftIn("foo_bar baz", 7) == 0
    check wordLeftIn("foo_bar baz", 11) == 8
    check wordRightIn("foo_bar  baz", 0) == 9
    check wordRightIn("a+=b", 0) == 1
    check wordRangeIn("foo_bar(x)", 2) == (0, 7)
    check wordRangeIn("foo_bar(x)", 7) == (7, 8)
    check identRangeIn("foo_bar(x)", 7) == (0, 7)       # caret just after the identifier
    check identRangeIn("a + b", 2) == (2, 2)
    check identRangeIn("héllo wörld", 3) == (0, 6)
    let m = mk("ab\n  cd")
    check m.wordLeftPos((1, 2)) == (1, 0)
    check m.wordLeftPos((1, 0)) == (0, 2)
    check m.wordRightPos((0, 2)) == (1, 0)

suite "codemodel editing":
  test "insert, delete, replace across lines":
    let m = mk("hello world")
    check m.insert((0, 5), ",\nnew")
    check m.text == "hello,\nnew world"
    check m.caret == (1, 3)
    check m.delete((0, 5), (1, 3))
    check m.text == "hello world"
    check m.replace((0, 0), (0, 5), "HI\r\nthere")
    check m.text == "HI\nthere world"
    check not m.insert((0, 0), "")         # nothing changes
    check m.lineCount == 2

  test "positions are snapped, ranges reordered":
    let m = mk("é")
    check m.replace((0, 1), (0, 0), "x")
    check m.text == "xé"                       # (0,1) snaps to 0
    let n = mk("héllo")
    check n.delete((0, 5), (0, 2))
    check n.text == "ho"                       # (0,2) snaps to 1
    check validateUtf8(n.text) < 0

  test "invalid and CR input is repaired":
    let m = mk("")
    check m.typeText("a\r\nb\rc\xFF")
    check m.text == "a\nb\nc\u{FFFD}"

  test "read-only blocks edits and undo":
    let m = mk("abc")
    check m.insert((0, 0), "x")
    m.readOnly = true
    check not m.insert((0, 0), "y") and not m.undo()
    check m.text == "xabc"
    m.readOnly = false
    check m.undo() and m.text == "abc"

  test "change notifications carry the affected line range":
    let m = mk("a\nb\nc")
    var ev: seq[(int, int, int)]
    let id = m.addChangeListener(proc(f, o, n: int) = ev.add (f, o, n))
    discard m.insert((1, 1), "x")
    check ev == @[(1, 1, 1)]
    ev.setLen 0
    discard m.insert((1, 0), "p\nq\n")
    check ev == @[(1, 1, 3)]
    ev.setLen 0
    discard m.delete((0, 0), (3, 0))
    check ev == @[(0, 4, 1)]
    ev.setLen 0
    discard m.undo()
    check ev == @[(0, 1, 4)]
    m.removeChangeListener(id)
    ev.setLen 0
    discard m.insert((0, 0), "z")
    check ev.len == 0

  test "version and modified":
    let m = mk("a")
    let v = m.version
    check not m.modified
    discard m.insert((0, 1), "b")
    check m.version > v and m.modified
    m.markSaved()
    check not m.modified
    discard m.insert((0, 2), "c")
    check m.modified
    discard m.undo()
    check not m.modified
    discard m.undo()
    check m.modified

suite "codemodel undo":
  test "typing coalesces within a word, spaces and punctuation split":
    let m = mk("")
    for ch in "foo bar":
      discard m.typeText($ch)
    check m.text == "foo bar"
    discard m.undo()
    check m.text == "foo "
    discard m.undo()
    check m.text == "foo"
    discard m.undo()
    check m.text == "" and not m.canUndo
    discard m.redo()
    check m.text == "foo"
    discard m.redo(); discard m.redo()
    check m.text == "foo bar" and not m.canRedo

  test "paste, newline and replace are one step each":
    let m = mk("abc")
    discard m.typeText("x")
    m.setSelection(sel((0, 0), (0, 2)))
    discard m.typeText("PASTE\nED")
    check m.text == "PASTE\nEDbc"
    discard m.undo()
    check m.text == "xabc"
    check m.selection == sel((0, 0), (0, 2))
    discard m.undo()
    check m.text == "abc"

  test "selection moves break coalescing; undo restores selection":
    let m = mk("")
    discard m.typeText("a")
    discard m.typeText("b")
    m.setCaret((0, 0))
    m.setCaret((0, 2))
    discard m.typeText("c")
    check m.text == "abc"
    discard m.undo()
    check m.text == "ab" and m.caret == (0, 2)
    discard m.undo()
    check m.text == "" and m.caret == (0, 0)

  test "backspace and delete runs coalesce":
    let m = mk("abcdef")
    m.setCaret((0, 6))
    for _ in 1 .. 3: discard m.deleteBackward()
    check m.text == "abc"
    discard m.undo()
    check m.text == "abcdef" and m.caret == (0, 6)
    m.setCaret((0, 0))
    for _ in 1 .. 2: discard m.deleteForward()
    check m.text == "cdef"
    discard m.undo()
    check m.text == "abcdef"
    m.setCaret((1 - 1, 3))
    check m.deleteBackward(word = true)
    check m.text == "def"

  test "backspace joins lines and keeps UTF-8 whole":
    let m = mk("é\nb")
    m.setCaret((1, 0))
    check m.deleteBackward()
    check m.text == "éb" and m.caret == (0, 2)
    check m.deleteBackward()
    check m.text == "b"
    m.setCaret(m.docEnd)
    check not m.deleteForward()

  test "groups merge edits into one step":
    let m = mk("a\nb\nc")
    m.beginGroup()
    discard m.replaceInGroup((0, 0), (0, 1), "AA")
    discard m.replaceInGroup((1, 0), (1, 1), "BB")
    m.beginGroup()                      # nested
    discard m.replaceInGroup((2, 0), (2, 1), "CC")
    m.endGroup()
    m.endGroup()
    check m.text == "AA\nBB\nCC"
    discard m.undo()
    check m.text == "a\nb\nc" and not m.canUndo
    discard m.redo()
    check m.text == "AA\nBB\nCC"

  test "a new edit clears redo; history is bounded":
    let m = mk("")
    m.maxUndoSteps = 3
    for i in 1 .. 5: discard m.insert(m.docEnd, $i & "\n")
    var n = 0
    while m.undo(): inc n
    check n == 3
    discard m.redo()
    discard m.insert((0, 0), "z")
    check not m.canRedo

  test "undoTopId and redoTopId identify exact steps and dropRedoTop discards rolled-back steps":
    let m = mk("token")
    check m.undoTopId == 0 and m.redoTopId == 0
    discard m.replace((0, 0), (0, 5), "item")
    let step1 = m.undoTopId
    check step1 > 0 and m.redoTopId == 0
    discard m.replace((0, 0), (0, 4), "token")
    let step2 = m.undoTopId
    check step2 > step1
    discard m.replace((0, 0), (0, 5), "item")
    let step3 = m.undoTopId
    check step3 > step2
    # Even when text matches step1's result ("item"), undoTopId distinguishes step3 from step1.
    check m.text == "item" and m.undoTopId != step1
    check m.undo()
    check m.redoTopId == step3 and m.undoTopId == step2
    check m.dropRedoTop()
    check not m.canRedo and m.redoTopId == 0 and m.undoTopId == step2
    check not m.dropRedoTop()
    check m.undo()
    check m.undoTopId == step1 and m.redoTopId == step2
    check m.undo()
    check m.undoTopId == 0 and m.redoTopId == step1
    check m.redo()
    check m.undoTopId == step1 and m.redoTopId == step2

  test "dropRedoTop clears dependent redo steps and an unreachable save point":
    let m = mk("")
    discard m.insert((0, 0), "\n")          # step 1 creates line 1
    discard m.insert((1, 0), "x")           # step 2 edits line 1 (depends on step 1)
    m.markSaved()
    check m.undo() and m.undo()
    check m.canRedo
    check m.dropRedoTop()
    check not m.canRedo and m.redoTopId == 0
    check not m.redo()                      # no dependent step left to run
    check m.text == "" and m.lineCount == 1
    check m.modified                        # the save point was in the dropped redo
    check not m.dropRedoTop()

  test "onSplice says which history operation causes a replacement; isLiveStep tracks the history":
    let m = mk("abc")
    var seen: seq[(SpliceKind, int, int)]
    m.onSplice = proc(a, b: CodePos, repl: string) =
      seen.add (m.spliceKind, m.spliceStepId, m.spliceOpIndex)
    discard m.replace((0, 0), (0, 1), "X")
    let s1 = m.undoTopId
    m.beginGroup()
    discard m.replaceInGroup((0, 1), (0, 2), "Y")
    discard m.replaceInGroup((0, 2), (0, 3), "Z")
    m.endGroup()
    let s2 = m.undoTopId
    check seen == @[(skEdit, s1, 0), (skEdit, s2, 0), (skEdit, s2, 1)]
    seen.setLen 0
    check m.undo()
    check seen == @[(skUndo, s2, 1), (skUndo, s2, 0)]
    check m.isLiveStep(s1) and m.isLiveStep(s2)     # s2 is on the redo stack
    seen.setLen 0
    check m.redo()
    check seen == @[(skRedo, s2, 0), (skRedo, s2, 1)]
    check m.spliceStepId == 0 and m.spliceKind == skEdit
    check m.undo() and m.undo()
    discard m.insert((0, 0), "q")                   # a new edit discards both redo steps
    check not m.isLiveStep(s1) and not m.isLiveStep(s2)
    check m.isLiveStep(m.undoTopId) and not m.isLiveStep(0)

  test "maxUndoSteps reads back the limit":
    let m = mk("")
    check m.maxUndoSteps == DefaultMaxUndo
    m.maxUndoSteps = 7
    check m.maxUndoSteps == 7
    m.maxUndoSteps = 0
    check m.maxUndoSteps == 1

  test "coalesced typing enforces the byte limit":
    let m = mk("")
    m.maxUndoBytes = 100
    discard m.insert((0, 0), repeat('p', 60))          # step 1: 60 bytes
    for i in 1 .. 60: discard m.typeText("a")          # step 2 grows by coalescing
    var n = 0
    while m.undo(): inc n
    check n == 1                                       # step 1 was trimmed away
    check m.text == repeat('p', 60)

  test "history is bounded by bytes too; trimming keeps undo and the saved state right":
    let m = mk("")
    m.maxUndoBytes = 1000
    for i in 1 .. 5: discard m.insert(m.docEnd, repeat('x', 400) & "\n")
    var n = 0
    while m.undo(): inc n
    check n == 2                                    # 800 bytes fit, a third step would be 1200
    check m.text.len == 3 * 401
    # many small steps: the oldest are dropped without disturbing the newest
    let k = mk("")
    k.maxUndoSteps = 300
    for i in 1 .. 5000:
      discard k.insert(k.docEnd, "a\n")
      if i == 4000: k.markSaved()
    check k.modified
    var c = 0
    while k.undo(): inc c
    check c == 300 and k.modified                   # the saved state was trimmed away
    check k.lineCount == 4701
    let j = mk("")
    j.maxUndoSteps = 3
    for i in 1 .. 600: discard j.insert(j.docEnd, "b\n")
    j.markSaved()
    check not j.modified and j.undo() and j.modified and j.redo() and not j.modified

  test "multiple selections are kept as a type":
    let m = mk("abc\ndef")
    m.setSelections([sel((0, 0), (0, 1)), sel((1, 0), (1, 2))])
    check m.selections.len == 2 and m.selection == sel((0, 0), (0, 1))
    check m.selectedText == "a"
    m.beginGroup()
    discard m.replaceInGroup((1, 0), (1, 2), "X")
    discard m.replaceInGroup((0, 0), (0, 1), "Y")
    m.endGroup()
    check m.text == "Ybc\nXf"
    check m.selections.len == 2
    discard m.undo()
    check m.text == "abc\ndef" and m.selections.len == 2

suite "codemodel: save point, notifications, groups":
  test "a save point inside a discarded redo branch is unreachable":
    let m = mk("")
    discard m.insert((0, 0), "a")
    m.markSaved()
    discard m.undo()
    discard m.insert((0, 0), "x")
    discard m.replace((0, 1), (0, 1), "yy")
    check m.text == "xyy" and m.modified
    discard m.undo()
    check m.text == "x" and m.modified          # differs from the saved "a"
    discard m.undo()
    check m.modified
    discard m.redo()
    discard m.redo()
    check m.modified

  test "a save point still reachable through undo and redo":
    let m = mk("")
    discard m.insert((0, 0), "a")
    m.markSaved()
    discard m.insert((0, 1), " b")
    discard m.undo()
    check not m.modified
    discard m.redo()
    check m.modified
    discard m.undo()
    check not m.modified

  test "listeners see the final selection, and a group notifies once per undo":
    let m = mk("abc\ndef\nghi")
    var seen: seq[CodePos]
    var calls = 0
    discard m.addChangeListener(proc(f, o, n: int) =
      inc calls
      seen.add m.caret
      check m.caret.line < m.lineCount and m.caret.col <= m.lineLen(m.caret.line))
    m.setCaret((2, 3))
    discard m.delete((0, 0), (2, 3))             # caret goes to (0, 0)
    check seen == @[(0, 0)]
    discard m.undo()
    check seen[^1] == (2, 3)
    m.beginGroup()
    discard m.replaceInGroup((0, 0), (0, 1), "X")
    discard m.replaceInGroup((2, 0), (2, 1), "Y\nZ")
    m.endGroup()
    calls = 0
    seen.setLen 0
    var ev: seq[(int, int, int)]
    discard m.addChangeListener(proc(f, o, n: int) = ev.add (f, o, n))
    discard m.undo()
    check calls == 1 and m.text == "abc\ndef\nghi"
    check ev == @[(0, 4, 3)]                      # covers both edits
    discard m.redo()
    check calls == 2 and m.text == "Xbc\ndef\nY\nZhi"
    check ev[^1] == (0, 3, 4)

  test "withGroup closes the group when the body raises":
    let m = mk("a")
    try:
      m.withGroup:
        discard m.insert((0, 1), "b")
        raise newException(ValueError, "boom")
    except ValueError: discard
    check not m.inGroup
    discard m.insert((0, 2), "c")
    discard m.undo()
    check m.text == "ab"

  test "overwrite typing is one undo step":
    let m = mk("xyz")
    for i in 0 ..< 3: discard m.replace((0, i), (0, i + 1), "abc"[i .. i], ekTyping)
    check m.text == "abc"
    discard m.undo()
    check m.text == "xyz" and not m.canUndo

  test "insertionEnd matches what edit does with CR and bad bytes":
    let m = mk("")
    check insertionEnd((0, 0), "a\r\nb") == (1, 1)
    check insertionEnd((0, 0), "\xFF") == (0, 3)
    discard m.edit((0, 0), (0, 0), "\xFF", ekOther, sel(insertionEnd((0, 0), "\xFF")))
    check m.caret == (0, 3)

suite "codemodel fuzz":
  test "random edits match a flat string; undo/redo are exact":
    for seed in 1 .. 200:
      var rng = initRand(seed)
      let alphabet = ["a", "b", " ", "\n", "é", "\t", "xy", "\n\n", "世"]
      var model = ""
      for _ in 0 ..< rng.rand(0 .. 20): model.add alphabet[rng.rand(alphabet.high)]
      let m = mk(model)
      let start = m.text
      var steps = 0
      for _ in 0 ..< 60:
        var ins = ""
        for _ in 0 ..< rng.rand(0 .. 4): ins.add alphabet[rng.rand(alphabet.high)]
        let a = (rng.rand(m.lineCount - 1), rng.rand(0 .. 8))
        let b = (rng.rand(m.lineCount - 1), rng.rand(0 .. 8))
        var pa = m.snapPos(a)
        var pb = m.snapPos(b)
        if pb < pa: swap pa, pb
        let oa = m.offsetOf(pa)
        let ob = m.offsetOf(pb)
        let expected = m.text[0 ..< oa] & ins & m.text[ob .. ^1]
        let before = m.text
        let kind = if ins.len > 0 and oa == ob and rng.rand(1) == 0: ekTyping else: ekOther
        let ok = m.replace(a, b, ins, kind)
        check m.text == expected
        check ok == (expected != before)
        check validateUtf8(m.text) < 0
        # model invariants
        check m.lineCount >= 1
        for i in 0 ..< m.lineCount: check '\n' notin m.line(i)
        if ok: inc steps
        if rng.rand(9) == 0: m.breakGroup()
      let final = m.text
      while m.undo(): discard
      check m.text == start
      while m.redo(): discard
      check m.text == final
