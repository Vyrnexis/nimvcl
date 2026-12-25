## Pure unit tests for `controls/dateformat.nim` and `platform/localedate.nim`.

import std/[unittest, times]
import nimvcl/platform/localedate
import nimvcl/controls/dateformat

suite "localedate":
  test "systemDateSettings returns valid names and bounds":
    let ds = systemDateSettings()
    check ds.firstDayOfWeek in 0 .. 6
    check ds.shortDateFormat.len > 0
    check ds.timeFormat.len > 0
    for m in ds.longMonthNames: check m.len > 0
    for m in ds.shortMonthNames: check m.len > 0
    for d in ds.shortDayNames: check d.len > 0

  test "dateSettings can be replaced and reset":
    var custom = englishDateSettings()
    custom.firstDayOfWeek = 1
    custom.shortDateFormat = "dd.mm.yyyy"
    custom.longMonthNames[0] = "Januar"
    dateSettings = custom
    check dateSettings.firstDayOfWeek == 1
    check dateSettings.shortDateFormat == "dd.mm.yyyy"
    check dateSettings.longMonthNames[0] == "Januar"
    resetDateSettings()
    check dateSettings.shortDateFormat == systemDateSettings().shortDateFormat

suite "dateformat":
  let eng = englishDateSettings()
  var de = englishDateSettings()
  de.shortDateFormat = "dd.mm.yyyy"
  de.longMonthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni",
                       "Juli", "August", "September", "Oktober", "November", "Dezember"]
  de.shortMonthNames = ["Jan", "Feb", "Mär", "Apr", "Mai", "Jun",
                        "Jul", "Aug", "Sep", "Okt", "Nov", "Dez"]

  test "formatDate handles numeric, name, 2-digit year and quoted literals":
    check formatDate(2026, 5, 4, "yyyy-mm-dd", eng) == "2026-05-04"
    check formatDate(2026, 5, 4, "d/m/yy", eng) == "4/5/26"
    check formatDate(2026, 5, 4, "dd mmm yyyy", eng) == "04 May 2026"
    check formatDate(2026, 3, 9, "d. mmmm yyyy", de) == "9. März 2026"
    check formatDate(2026, 5, 4, "'Date:' dd'.'mm'.'yyyy 'it''s'", eng) == "Date: 04.05.2026 it's"
    check formatDate(2026, 5, 4, "", de) == "04.05.2026"

  test "parseDate handles ISO, lenient separators, missing leading zeros and month names":
    check parseDate("2026-05-14", "dd.mm.yyyy", de) == (true, 2026, 5, 14)
    check parseDate("4.5.2026", "dd.mm.yyyy", de) == (true, 2026, 5, 4)
    check parseDate("4/5/2026", "dd.mm.yyyy", de) == (true, 2026, 5, 4)
    check parseDate("4 May 2026", "dd mmm yyyy", eng) == (true, 2026, 5, 4)
    check parseDate("9. März 2026", "dd. mmmm yyyy", de) == (true, 2026, 3, 9)
    check parseDate("14 Okt 2026", "dd mmm yyyy", de) == (true, 2026, 10, 14)
    check not parseDate("", "yyyy-mm-dd", eng).ok
    check not parseDate("2025-02-29", "yyyy-mm-dd", eng).ok
    check parseDate("2024-02-29", "yyyy-mm-dd", eng) == (true, 2024, 2, 29)
    check not parseDate("99/99/2026", "dd/mm/yyyy", eng).ok
    # dots in short names, words of the format, month names in any place
    var fr = eng
    fr.shortMonthNames[1] = "févr."
    check parseDate("3 févr. 2026", "d mmm yyyy", fr) == (true, 2026, 2, 3)
    check parseDate("5 de May de 2026", "d 'de' mmmm 'de' yyyy", eng) == (true, 2026, 5, 5)
    check parseDate("2026年12月25日", "yyyy'年'm'月'd'日'", eng) == (true, 2026, 12, 25)
    check parseDate("25 Dec 2026", "mm/dd/yyyy", eng) == (true, 2026, 12, 25)
    check parseDate("2026/12/25", "dd.mm.yyyy", de) == (true, 2026, 12, 25)
    check not parseDate("25 12", "dd.mm.yyyy", de).ok
    check not parseDate("1 2 99999999999999999999", "dd.mm.yyyy", de).ok

  test "parseDate two-digit year window is 50 back and 49 ahead":
    let cur = now().year
    let past = cur - 40
    let future = cur + 40
    let p1 = parseDate($((past mod 100)) & "-01-15", "yy-mm-dd", eng)
    let p2 = parseDate($((future mod 100)) & "-01-15", "yy-mm-dd", eng)
    check p1.ok and p1.y == past
    check p2.ok and p2.y == future

suite "timeformat":
  test "parseTime accepts lenient formats":
    check parseTime("9") == (true, 9, 0, 0)
    check parseTime("930") == (true, 9, 30, 0)
    check parseTime("093045") == (true, 9, 30, 45)
    check parseTime("9:30") == (true, 9, 30, 0)
    check parseTime("9.30") == (true, 9, 30, 0)
    check parseTime("9:30:15") == (true, 9, 30, 15)
    check parseTime("9:30 pm") == (true, 21, 30, 0)
    check parseTime("12:00 am") == (true, 0, 0, 0)
    check parseTime("12:00 pm") == (true, 12, 0, 0)
    check not parseTime("24:00").ok
    check not parseTime("9:60").ok
    check not parseTime("").ok

  test "odd formats and month names in other letter case":
    check parseDate("May 15 2026", "dd-dd-yyyy", englishDateSettings()).ok == false
    var st = englishDateSettings()
    st.longMonthNames[2] = "M\u00e4rz"
    check parseDate("3. M\u00c4RZ 2026", "dd.mm.yyyy", st) == (true, 2026, 3, 3)
