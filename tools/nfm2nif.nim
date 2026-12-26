## Converts legacy `.nfm` form files to `.nif` (NIF) form files. `.nfm` is no
## longer read or written by nimvcl; this is the way to migrate old files.
##
##   nim c -r tools/nfm2nif.nim <file.nfm|dir> [...] [--force] [--delete]
##
## Writes `<name>.nif` next to each `<name>.nfm` (a directory is searched for
## `.nfm` files, recursively). `ancestor = 'x.nfm'` of an inherited form becomes
## `(ancestor "x.nif")` when `x.nfm` is converted in the same run; a form whose
## ancestor in the run fails to convert fails as well. Every result is checked
## to read back as the same form.
##
## An existing `.nif` is never overwritten (that file is an error) unless
## `--force` is given. Conflicting outputs and symbolic links are always errors. The `.nfm` files are kept; `--delete` removes them, but
## only when the whole run had no error (otherwise nothing is deleted). Notes
## about ancestors are printed. Exits non-zero on any error.
##
## The conversion itself is `convertNfmFiles` in `nimvcl/dsl/nifform`.

import std/[os, strutils, algorithm]
import nimvcl/dsl/nifform
import nimvcl/private/safefile

proc usage() =
  echo "usage: nfm2nif <file.nfm|dir> [...] [--force] [--delete]"
  echo "  writes <name>.nif next to each <name>.nfm; an existing .nif is an error unless --force;"
  echo "  --delete removes the .nfm files afterwards, only if there was no error at all"

proc main(): int =
  var inputs: seq[string]
  var deleteOld = false
  var force = false
  for a in commandLineParams():
    case a
    of "--delete": deleteOld = true
    of "--force": force = true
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
  let results = convertNfmFiles(files)
  var written: seq[string]
  for r in results:
    let note = if r.note.len > 0: " (" & r.note & ")" else: ""
    var err = r.error
    if err.len == 0 and symlinkExists(r.outPath):
      err = "refusing to overwrite symbolic link " & r.outPath
    if err.len == 0 and fileExists(r.outPath) and not force:
      err = r.outPath & " exists (use --force to overwrite it)"
    if err.len == 0:
      try:
        writeFileAtomic(r.outPath, r.nif)
        echo r.path & " -> " & r.outPath & note
        written.add r.path
      except CatchableError as e:
        err = e.msg
    if err.len > 0:
      stderr.writeLine "nfm2nif: " & r.path & ": " & err & note
      inc errors
  if deleteOld:
    if errors > 0:
      echo "nothing deleted: there were errors"
    else:
      for f in written:
        removeFile f
        echo "deleted " & f
  echo $written.len & " file(s) converted" & (if errors > 0: ", " & $errors & " error(s)" else: "")
  if errors > 0: 1 else: 0

quit main()
