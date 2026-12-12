## Converts legacy `.nfm` form files to `.nif` (NIF) form files. `.nfm` is no
## longer read or written by nimvcl; this is the way to migrate old files.
##
##   nim c -r tools/nfm2nif.nim <file.nfm|dir> [...] [--delete]
##
## Writes `<name>.nif` next to each `<name>.nfm` (a directory is searched for
## `.nfm` files, recursively). `ancestor = 'x.nfm'` of an inherited form becomes
## `(ancestor "x.nif")` when `x.nfm` is converted in the same run. The `.nfm`
## files are kept unless `--delete` is given. Exits non-zero on any error.
##
## The conversion itself is `nfmToNif` in `nimvcl/dsl/nifform`.

import std/[os, strutils, sets, algorithm]
import nimvcl/dsl/[nfmsyntax, nifform]

proc usage() =
  echo "usage: nfm2nif <file.nfm|dir> [...] [--delete]"
  echo "  writes <name>.nif next to each <name>.nfm; --delete removes the .nfm afterwards"

proc main(): int =
  var inputs: seq[string]
  var deleteOld = false
  for a in commandLineParams():
    case a
    of "--delete": deleteOld = true
    of "-h", "--help":
      usage()
      return 0
    else:
      if a.startsWith("--"):
        stderr.writeLine "nfm2nif: unknown option " & a
        return 2
      inputs.add a
  if inputs.len == 0:
    usage()
    return 2
  var files: seq[string]
  var errors = 0
  for a in inputs:
    if dirExists(a):
      var found: seq[string]
      for f in walkDirRec(a):
        if f.toLowerAscii.endsWith(".nfm"): found.add f
      found.sort()
      files.add found
    elif fileExists(a):
      if a.toLowerAscii.endsWith(".nfm"): files.add a
      else:
        stderr.writeLine "nfm2nif: " & a & ": not a .nfm file"
        inc errors
    else:
      stderr.writeLine "nfm2nif: " & a & ": no such file or directory"
      inc errors
  var converted = initHashSet[string]()
  for f in files: converted.incl absolutePath(f).normalizedPath
  var done: seq[string]
  for f in files:
    let outFile = f[0 ..< f.len - 4] & ".nif"
    try:
      let text = readFile(f)
      let root = parseNfm(text, f)
      var rewrite = false
      var note = ""
      if root.ancestor.len > 0:
        let apath = normalizedPath(if root.ancestor.isAbsolute: root.ancestor
                                   else: absolutePath(f).parentDir / root.ancestor)
        if root.ancestor.toLowerAscii.endsWith(".nfm") and apath in converted:
          rewrite = true
          note = " (ancestor " & root.ancestor & " -> " &
                 root.ancestor[0 ..< root.ancestor.len - 4] & ".nif)"
        elif root.ancestor.toLowerAscii.endsWith(".nfm"):
          note = " (ancestor " & root.ancestor & " is not converted in this run; unchanged)"
      let nif = nfmToNif(text, f, rewrite)
      # the result must read back to the same form
      let back = parseNifForm(nif, outFile)
      let want = parseNfm(text, f)
      if rewrite: want.ancestor = want.ancestor[0 ..< want.ancestor.len - 4] & ".nif"
      if writeNifForm(back) != writeNifForm(want):
        raise newException(NfmError, "internal error: the converted file does not read back the same")
      let existed = fileExists(outFile)
      writeFile(outFile, nif)
      echo f & " -> " & outFile & (if existed: " (overwritten)" else: "") & note
      done.add f
    except CatchableError as e:
      stderr.writeLine "nfm2nif: " & f & ": " & e.msg
      inc errors
  if deleteOld:
    for f in done:
      removeFile f
      echo "deleted " & f
  echo $done.len & " file(s) converted" & (if errors > 0: ", " & $errors & " error(s)" else: "")
  if errors > 0: 1 else: 0

quit main()
