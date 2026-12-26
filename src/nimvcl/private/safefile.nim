## Writing files so that a full disk or a size limit is reported, and never
## leaves half a file in place of a good one.

import std/os

when defined(posix):
  import std/posix
else:
  import std/[tempfiles, widestrs, winlean]
  proc c_commit(fd: cint): cint {.importc: "_commit", header: "<io.h>".}

proc c_fflush(f: File): cint {.importc: "fflush", header: "<stdio.h>".}
proc c_ferror(f: File): cint {.importc: "ferror", header: "<stdio.h>".}
proc c_fclose(f: File): cint {.importc: "fclose", header: "<stdio.h>".}
when defined(posix):
  proc c_rename(a, b: cstring): cint {.importc: "rename", header: "<stdio.h>".}

proc failed(what, path: string) {.noreturn.} =
  raise newException(IOError, "cannot " & what & " " & path & ": " & osErrorMsg(osLastError()))

proc writeAndClose*(f: File, data: string, path: string, sync = false) =
  ## Writes `data` and closes `f`, also on failure. Buffered bytes reach the
  ## system only at the flush and the close, whose errors `close` drops.
  var isOpen = true
  try:
    if data.len > 0 and f.writeBuffer(unsafeAddr data[0], data.len) != data.len:
      failed("write", path)
    if c_fflush(f) != 0 or c_ferror(f) != 0: failed("write", path)
    if sync:
      when defined(posix):
        if fsync(getFileHandle(f)) != 0: failed("sync", path)
      else:
        if c_commit(cint(getFileHandle(f))) != 0: failed("sync", path)
    isOpen = false
    if c_fclose(f) != 0: failed("close", path)
  finally:
    if isOpen: discard c_fclose(f)

var tmpSerial = 0

proc writeFileAtomic*(path, data: string) =
  ## Replaces `path` with `data` in one step, from a new file next to it: the
  ## old file stays whole unless everything worked. A link stays a link, the
  ## permissions are kept, and a read-only file is not replaced. A device or
  ## a pipe is written into. Replacing a regular file requires write access
  ## to its directory. Raises `IOError`.
  var path = path
  var f: File = nil
  when defined(posix):
    # /proc/self/fd links for pipes have no usable filesystem target.
    var st = Stat()
    let exists = stat(path.cstring, st) == 0
    if exists and not S_ISREG(st.st_mode) and not S_ISDIR(st.st_mode):
      if not open(f, path, fmWrite): failed("open", path)
      f.writeAndClose(data, path)
      return
    if not exists and errno != ENOENT: failed("write", path)
  try:
    var hops = 0
    while symlinkExists(path) and hops < 40:    # also a link to no file yet
      let to = expandSymlink(path)
      path = if isAbsolute(to): to
             else: path[0 ..< path.len - extractFilename(path).len] & to
      inc hops
  except OSError as e:
    raise newException(IOError, e.msg)
  let dir = path[0 ..< path.len - extractFilename(path).len]
  var tmp = ""
  when defined(posix):
    if exists and access(path.cstring, W_OK) != 0: failed("write", path)
    var fd = cint(-1)
    for attempt in 0 ..< 100:
      inc tmpSerial
      # not from the target's name, which may use the whole length there is
      tmp = dir & ".nimvcl-" & $getCurrentProcessId() & "-" & $tmpSerial & ".tmp"
      # a new file gets what the umask allows; a replacement is private until
      # it has the old file's permissions
      fd = posix.open(tmp.cstring, O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC,
                      Mode(if exists: 0o600 else: 0o666))
      if fd >= 0 or errno != EEXIST: break
    if fd < 0: failed("create", tmp)
    if not open(f, FileHandle(fd), fmWrite):
      discard posix.close(fd)
      discard tryRemoveFile(tmp)
      failed("open", tmp)
  else:
    if fileExists(path) and fpUserWrite notin getFilePermissions(path):
      raise newException(IOError, "cannot write " & path & ": it is read-only")
    try: (f, tmp) = createTempFile(".nimvcl-", ".tmp", if dir.len > 0: dir else: ".")
    except OSError as e: raise newException(IOError, e.msg)
  var replaced = false
  try:
    var isOpen = true
    try:
      when defined(posix):
        if exists:
          discard fchown(fd, Uid(high(uint32)), st.st_gid)   # EPERM: not in the group
          if fchmod(fd, Mode(st.st_mode.int and 0o1777)) != 0 and
              errno notin [ENOTSUP, EOPNOTSUPP]:
            failed("set the permissions of", tmp)
      isOpen = false
      f.writeAndClose(data, tmp, sync = true)
    finally:
      if isOpen: discard c_fclose(f)
    when defined(posix):
      if c_rename(tmp.cstring, path.cstring) != 0: failed("replace", path)
    else:
      if moveFileExW(newWideCString(tmp), newWideCString(path),
                     MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) == 0:
        failed("replace", path)
    replaced = true
  finally:
    if not replaced: discard tryRemoveFile(tmp)
