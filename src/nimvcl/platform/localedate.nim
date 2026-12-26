## Locale date/time naming and format settings without mutating process locale.
##
## On Linux and macOS this uses `newlocale` / `nl_langinfo_l` / `freelocale`
## (never `setlocale`). On Windows it uses `GetLocaleInfoEx`. Any failure falls
## back to English names, Sunday first, `"yyyy-mm-dd"` and `"hh:nn"`.

import std/strutils

type
  DateSettings* = object
    longMonthNames*: array[12, string]
    shortMonthNames*: array[12, string]
    shortDayNames*: array[7, string]   ## 0 = Sunday .. 6 = Saturday
    firstDayOfWeek*: int               ## 0 = Sunday .. 6 = Saturday
    shortDateFormat*: string           ## e.g. "yyyy-mm-dd", "dd.mm.yyyy"
    timeFormat*: string                ## e.g. "hh:nn", "hh:nn am/pm"

proc englishDateSettings*(): DateSettings =
  ## Fixed English / ISO defaults used as fallback and by deterministic tests.
  DateSettings(
    longMonthNames: ["January", "February", "March", "April", "May", "June",
                     "July", "August", "September", "October", "November", "December"],
    shortMonthNames: ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"],
    shortDayNames: ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"],
    firstDayOfWeek: 0,
    shortDateFormat: "yyyy-mm-dd",
    timeFormat: "hh:nn"
  )

proc strftimeToDateFormat(s: string): string =
  ## Converts a POSIX strftime date pattern (from `D_FMT`) into tokens
  ## understood by `controls/dateformat.nim`.
  result = ""
  var i = 0
  while i < s.len:
    if s[i] == '%' and i + 1 < s.len:
      inc i
      if s[i] in {'-', '_', '0'} and i + 1 < s.len:
        inc i
      case s[i]
      of 'Y': result.add "yyyy"
      of 'y': result.add "yy"
      of 'm': result.add "mm"
      of 'b', 'h': result.add "mmm"
      of 'B': result.add "mmmm"
      of 'd': result.add "dd"
      of 'e': result.add "d"
      of 'F': result.add "yyyy-mm-dd"
      of 'D': result.add "mm/dd/yy"
      of '%': result.add '%'
      else: discard
    else:
      result.add s[i]
    inc i
  if result.len == 0:
    result = "yyyy-mm-dd"

proc strftimeToTimeFormat(s: string): string =
  ## Converts a POSIX strftime time pattern (from `T_FMT`) into `"hh:nn"` or
  ## `"hh:nn am/pm"` style tokens.
  var has12 = false
  var hasAmPm = false
  var i = 0
  while i < s.len:
    if s[i] == '%' and i + 1 < s.len:
      inc i
      if s[i] in {'-', '_', '0'} and i + 1 < s.len:
        inc i
      case s[i]
      of 'I', 'l', 'r': has12 = true
      of 'p', 'P': hasAmPm = true
      else: discard
    inc i
  if has12 or hasAmPm: "hh:nn am/pm" else: "hh:nn"

proc winFormatToDateFormat(s: string): string =
  ## Converts a Windows short-date format (e.g. "M/d/yyyy") to lowercase tokens.
  result = ""
  var inQuote = false
  for ch in s:
    if ch == '\'':
      inQuote = not inQuote
      result.add ch
    elif inQuote:
      result.add ch
    elif ch in {'y', 'Y', 'm', 'M', 'd', 'D'}:
      result.add ch.toLowerAscii
    else:
      result.add ch
  if result.len == 0:
    result = "yyyy-mm-dd"

proc winFormatToTimeFormat(s: string): string =
  ## Converts a Windows short-time format (e.g. "h:mm tt" or "HH:mm") to our style.
  let low = s.toLowerAscii
  if "tt" in low or ("h" in low and "hh" notin low and "H" notin s):
    "hh:nn am/pm"
  else:
    "hh:nn"

proc shortDayLabel(name: string): string =
  ## Shortens a day name to at most 2 runes for compact calendar column headers.
  result = ""
  var count = 0
  var idx = 0
  while idx < name.len and count < 2:
    let b = ord(name[idx])
    let step =
      if (b and 0x80) == 0: 1
      elif (b and 0xE0) == 0xC0: 2
      elif (b and 0xF0) == 0xE0: 3
      elif (b and 0xF8) == 0xF0: 4
      else: 1
    let endIdx = min(idx + step, name.len)
    result.add name[idx ..< endIdx]
    idx = endIdx
    inc count

when defined(linux) or defined(macosx):
  {.passC: "-D_GNU_SOURCE".}
  when defined(macosx):
    # `xlocale.h` declares the `_l` calls, for headers included before it.
    const
      LocaleHeader = "#include <locale.h>\n#include <langinfo.h>\n#include <xlocale.h>"
      LangHeader = LocaleHeader
  else:
    const
      LocaleHeader = "<locale.h>"
      LangHeader = "<langinfo.h>"

  type
    LocaleT {.importc: "locale_t", header: LocaleHeader.} = pointer
    NlItem {.importc: "nl_item", header: LangHeader.} = cint

  var
    LC_TIME_MASK {.importc: "LC_TIME_MASK", header: LocaleHeader.}: cint
    D_FMT {.importc: "D_FMT", header: LangHeader.}: NlItem
    T_FMT {.importc: "T_FMT", header: LangHeader.}: NlItem
    MON_1 {.importc: "MON_1", header: LangHeader.}: NlItem
    ABMON_1 {.importc: "ABMON_1", header: LangHeader.}: NlItem
    ABDAY_1 {.importc: "ABDAY_1", header: LangHeader.}: NlItem

  when defined(linux):
    var
      NL_TIME_FIRST_WEEKDAY {.importc: "_NL_TIME_FIRST_WEEKDAY", header: LangHeader.}: NlItem
      NL_TIME_WEEK_1STDAY {.importc: "_NL_TIME_WEEK_1STDAY", header: LangHeader.}: NlItem

  proc cNewLocale(categoryMask: cint, locale: cstring, base: LocaleT): LocaleT
    {.importc: "newlocale", header: LocaleHeader.}
  proc cFreeLocale(loc: LocaleT)
    {.importc: "freelocale", header: LocaleHeader.}
  proc cNlLanginfoL(item: NlItem, loc: LocaleT): cstring
    {.importc: "nl_langinfo_l", header: LangHeader.}

  when defined(macosx):
    {.passL: "-framework CoreFoundation".}
    proc cfCalendarCopyCurrent(): pointer {.importc: "CFCalendarCopyCurrent", cdecl.}
    proc cfCalendarGetFirstWeekday(cal: pointer): int
      {.importc: "CFCalendarGetFirstWeekday", cdecl.}
    proc cfRelease(p: pointer) {.importc: "CFRelease", cdecl.}

  proc readLangStr(loc: LocaleT, item: NlItem): string =
    let p = cNlLanginfoL(item, loc)
    if p != nil:
      let s = $p
      if s.len > 0: return s
    ""

  proc readSystemDateSettings(): DateSettings =
    result = englishDateSettings()
    let loc = cNewLocale(LC_TIME_MASK, "".cstring, nil)
    if loc == nil:
      return
    try:
      for i in 0 ..< 12:
        let lm = readLangStr(loc, NlItem(ord(MON_1) + i))
        if lm.len > 0: result.longMonthNames[i] = lm
        let sm = readLangStr(loc, NlItem(ord(ABMON_1) + i))
        if sm.len > 0: result.shortMonthNames[i] = sm
      for i in 0 ..< 7:
        let sd = readLangStr(loc, NlItem(ord(ABDAY_1) + i))
        if sd.len > 0: result.shortDayNames[i] = shortDayLabel(sd)
      let df = readLangStr(loc, D_FMT)
      if df.len > 0: result.shortDateFormat = strftimeToDateFormat(df)
      let tf = readLangStr(loc, T_FMT)
      if tf.len > 0: result.timeFormat = strftimeToTimeFormat(tf)
      when defined(linux):
        let fwPtr = cNlLanginfoL(NL_TIME_FIRST_WEEKDAY, loc)
        let w1Ptr = cNlLanginfoL(NL_TIME_WEEK_1STDAY, loc)
        if fwPtr != nil:
          let fw = int(cast[ptr uint8](fwPtr)[])
          var baseDay = 0 # 0 = Sunday
          if w1Ptr != nil:
            # glibc returns _NL_TIME_WEEK_1STDAY as an integer encoded in the pointer value.
            # Only the low 32 bits are the value; glibc leaves the rest undefined.
            let w1 = cast[uint](w1Ptr) and 0xFFFF_FFFF'u
            if w1 == 19971201'u: baseDay = 1
          if fw >= 1 and fw <= 7:
            result.firstDayOfWeek = (baseDay + fw - 1) mod 7
      elif defined(macosx):
        let cal = cfCalendarCopyCurrent()
        if cal != nil:
          # 1 = Sunday .. 7 = Saturday
          result.firstDayOfWeek = clamp(cfCalendarGetFirstWeekday(cal) - 1, 0, 6)
          cfRelease(cal)
    finally:
      cFreeLocale(loc)

elif defined(windows):
  import std/widestrs

  type
    LCType = uint32
    WCharPtr = ptr uint16

  const
    LOCALE_NAME_USER_DEFAULT = nil
    LOCALE_IFIRSTDAYOFWEEK: LCType = 0x0000100C
    LOCALE_SSHORTDATE: LCType = 0x0000001F
    LOCALE_SSHORTTIME: LCType = 0x00000079
    LOCALE_SMONTHNAME1: LCType = 0x00000038
    LOCALE_SABBREVMONTHNAME1: LCType = 0x00000044
    LOCALE_SABBREVDAYNAME1: LCType = 0x00000031 # Monday = 1 .. Sunday = 7

  proc getLocaleInfoEx(lpLocaleName: WCharPtr, lcType: LCType,
                       lpLCData: WCharPtr, cchData: cint): cint
    {.stdcall, dynlib: "kernel32", importc: "GetLocaleInfoEx".}

  proc readWinStr(lcType: LCType): string =
    var buf: array[128, uint16]
    let n = getLocaleInfoEx(LOCALE_NAME_USER_DEFAULT, lcType,
                            addr buf[0], cint(buf.len))
    if n <= 1 or n > cint(buf.len):
      return ""
    $cast[WideCString](addr buf[0])

  proc readSystemDateSettings(): DateSettings =
    result = englishDateSettings()
    for i in 0 ..< 12:
      let lm = readWinStr(LOCALE_SMONTHNAME1 + uint32(i))
      if lm.len > 0: result.longMonthNames[i] = lm
      let sm = readWinStr(LOCALE_SABBREVMONTHNAME1 + uint32(i))
      if sm.len > 0: result.shortMonthNames[i] = sm
    for i in 0 ..< 7:
      # Windows LOCALE_SABBREVDAYNAME1 is Monday; map to 0 = Sunday .. 6 = Saturday.
      let sd = readWinStr(LOCALE_SABBREVDAYNAME1 + uint32(i))
      if sd.len > 0: result.shortDayNames[(i + 1) mod 7] = shortDayLabel(sd)
    let fw = readWinStr(LOCALE_IFIRSTDAYOFWEEK)
    if fw.len > 0:
      try:
        let v = parseInt(fw.strip())
        if v >= 0 and v <= 6:
          # Windows 0 = Monday .. 6 = Sunday; convert to 0 = Sunday .. 6 = Saturday.
          result.firstDayOfWeek = (v + 1) mod 7
      except ValueError:
        discard
    let df = readWinStr(LOCALE_SSHORTDATE)
    if df.len > 0: result.shortDateFormat = winFormatToDateFormat(df)
    let tf = readWinStr(LOCALE_SSHORTTIME)
    if tf.len > 0: result.timeFormat = winFormatToTimeFormat(tf)

else:
  proc readSystemDateSettings(): DateSettings =
    englishDateSettings()

var
  fSystemCached = false
  fSystemCache: DateSettings

proc systemDateSettings*(): DateSettings =
  ## Reads and caches the OS locale's date/time names and formats once.
  if not fSystemCached:
    fSystemCache = readSystemDateSettings()
    fSystemCached = true
  fSystemCache

var dateSettings*: DateSettings = systemDateSettings()
  ## Active date/time settings (like VCL's `FormatSettings`). Applications and
  ## tests can replace it directly.

proc resetDateSettings*() =
  ## Restores `dateSettings` to `systemDateSettings()`.
  dateSettings = systemDateSettings()
