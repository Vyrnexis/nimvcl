## Lets a test run code as if the disk were full: on Linux no file can grow
## past `bytes`. Small writes then fail only at the flush or the close. Do not
## `check` inside: the test's own output may be a file.

when defined(linux):
  import std/posix

  var
    RLIMIT_FSIZE {.importc, header: "<sys/resource.h>".}: cint
    SIGXFSZ {.importc, header: "<signal.h>".}: cint

  template withFileLimit*(bytes: int, body: untyped) =
    var old, low: RLimit
    doAssert getrlimit(RLIMIT_FSIZE, old) == 0
    low = old
    low.rlim_cur = bytes
    let oldHandler = signal(SIGXFSZ, SIG_IGN)     # fail the write, do not kill
    doAssert setrlimit(RLIMIT_FSIZE, low) == 0
    try:
      body
    finally:
      doAssert setrlimit(RLIMIT_FSIZE, old) == 0
      signal(SIGXFSZ, oldHandler)
