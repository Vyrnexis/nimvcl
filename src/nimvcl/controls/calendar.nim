## `CalendarView` and `DateEdit`: month-grid calendar and ISO date input
## (`YYYY-MM-DD`) with leap-year validation and keyboard navigation.

import std/[strutils, math]
import ./common, ./edit, ./button

proc isLeapYear*(y: int): bool =
  (y mod 4 == 0 and y mod 100 != 0) or (y mod 400 == 0)

proc daysInMonth*(y, m: int): int =
  case clamp(m, 1, 12)
  of 1, 3, 5, 7, 8, 10, 12: 31
  of 4, 6, 9, 11: 30
  of 2: (if isLeapYear(y): 29 else: 28)
  else: 30

proc dayOfWeek*(y, m, d: int): int =
  ## 0 = Sunday .. 6 = Saturday (Sakamoto's algorithm).
  const offsets = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
  var yr = y
  if m < 3: dec yr
  (yr + yr div 4 - yr div 100 + yr div 400 + offsets[clamp(m, 1, 12) - 1] + d) mod 7

proc formatIsoDate*(y, m, d: int): string =
  align($y, 4, '0') & "-" & align($m, 2, '0') & "-" & align($d, 2, '0')

proc parseIsoDate*(s: string): tuple[ok: bool, y, m, d: int] =
  let parts = s.strip().split('-')
  if parts.len != 3: return (false, 0, 0, 0)
  try:
    let y = parseInt(parts[0])
    let m = parseInt(parts[1])
    let d = parseInt(parts[2])
    if y < 1 or y > 9999 or m < 1 or m > 12: return (false, 0, 0, 0)
    if d < 1 or d > daysInMonth(y, m): return (false, 0, 0, 0)
    (true, y, m, d)
  except ValueError:
    (false, 0, 0, 0)

# --------------------------------------------------------------- CalendarView

type
  CalendarView* = ref object of Control
    fYear, fMonth, fDay: int
    onChange*: NotifyEvent

func year*(c: CalendarView): int = c.fYear
func month*(c: CalendarView): int = c.fMonth
func day*(c: CalendarView): int = c.fDay
func dateIso*(c: CalendarView): string = formatIsoDate(c.fYear, c.fMonth, c.fDay)

proc setDate*(c: CalendarView, y, m, d: int) =
  let ny = clamp(y, 1, 9999)
  let nm = clamp(m, 1, 12)
  let nd = clamp(d, 1, daysInMonth(ny, nm))
  if ny == c.fYear and nm == c.fMonth and nd == c.fDay: return
  c.fYear = ny
  c.fMonth = nm
  c.fDay = nd
  c.invalidate()
  if c.onChange != nil: c.onChange(c)

proc `year=`*(c: CalendarView, y: int) = c.setDate(y, c.fMonth, c.fDay)
proc `month=`*(c: CalendarView, m: int) = c.setDate(c.fYear, m, c.fDay)
proc `day=`*(c: CalendarView, d: int) = c.setDate(c.fYear, c.fMonth, d)

proc `dateIso=`*(c: CalendarView, s: string) =
  let p = parseIsoDate(s)
  if p.ok: c.setDate(p.y, p.m, p.d)

proc prevMonth*(c: CalendarView) =
  if c.fMonth == 1:
    if c.fYear <= 1: c.setDate(1, 1, 1)
    else: c.setDate(c.fYear - 1, 12, c.fDay)
  else: c.setDate(c.fYear, c.fMonth - 1, c.fDay)

proc nextMonth*(c: CalendarView) =
  if c.fMonth == 12:
    if c.fYear >= 9999: c.setDate(9999, 12, 31)
    else: c.setDate(c.fYear + 1, 1, c.fDay)
  else: c.setDate(c.fYear, c.fMonth + 1, c.fDay)

const
  MonthNames = ["January", "February", "March", "April", "May", "June",
                "July", "August", "September", "October", "November", "December"]
  WeekdayAbbr = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

method paint*(c: CalendarView, canvas: Canvas) =
  let th = c.theme
  let r = c.clientRect
  canvas.fillRect(r, if c.ownColor: c.color else: th.surface)
  canvas.frameRect(r, if c.focused: th.focusRing else: th.border)
  let headerH = 28'f32
  let dowH = 20'f32
  canvas.fillRect(rectF(1, 1, max(0'f32, r.w - 2), headerH), th.surfaceAlt)
  let title = MonthNames[c.fMonth - 1] & " " & $c.fYear
  canvas.drawText("<", c.effectiveFont, 10'f32, 6'f32, th.text)
  canvas.drawText(">", c.effectiveFont, max(24'f32, r.w - 20'f32), 6'f32, th.text)
  canvas.drawText(title, c.effectiveFont, max(28'f32, (r.w - 90'f32) / 2'f32), 6'f32, th.text)
  let cellW = max(16'f32, (r.w - 8'f32) / 7'f32)
  let gridTop = headerH + dowH + 2'f32
  let cellH = max(16'f32, (r.h - gridTop - 4'f32) / 6'f32)
  for i, w in WeekdayAbbr:
    canvas.drawText(w, c.effectiveFont, 4'f32 + float32(i) * cellW + 4'f32, headerH + 3'f32, th.textMuted)
  let firstDow = dayOfWeek(c.fYear, c.fMonth, 1)
  let dim = daysInMonth(c.fYear, c.fMonth)
  for d in 1 .. dim:
    let slot = firstDow + d - 1
    let col = slot mod 7
    let row = slot div 7
    let cx = 4'f32 + float32(col) * cellW
    let cy = gridTop + float32(row) * cellH
    let cellRect = rectF(cx + 1, cy + 1, max(4'f32, cellW - 2), max(4'f32, cellH - 2))
    if d == c.fDay:
      canvas.fillRoundRect(cellRect, 3'f32, th.accent)
      canvas.drawText($d, c.effectiveFont, cx + 6'f32, cy + 3'f32, th.accentText)
    else:
      canvas.drawText($d, c.effectiveFont, cx + 6'f32, cy + 3'f32, th.text)

method doMouseDown*(c: CalendarView, b: MouseButton, sh: ShiftState, x, y: float32) =
  procCall doMouseDown(Control(c), b, sh, x, y)
  if b != mbLeft or not c.enabled: return
  c.setFocus()
  let headerH = 28'f32
  let dowH = 20'f32
  if y <= headerH:
    if x < 28'f32: c.prevMonth()
    elif x > c.width - 28'f32: c.nextMonth()
    return
  let gridTop = headerH + dowH + 2'f32
  if y < gridTop: return
  let cellW = max(16'f32, (c.width - 8'f32) / 7'f32)
  let cellH = max(16'f32, (c.height - gridTop - 4'f32) / 6'f32)
  let col = int(floor((x - 4'f32) / cellW))
  let row = int(floor((y - gridTop) / cellH))
  if col < 0 or col >= 7 or row < 0 or row >= 6: return
  let d = row * 7 + col - dayOfWeek(c.fYear, c.fMonth, 1) + 1
  if d >= 1 and d <= daysInMonth(c.fYear, c.fMonth):
    c.day = d

method doKeyDown*(c: CalendarView, key: var Key, sh: ShiftState) =
  procCall doKeyDown(Control(c), key, sh)
  if key == Key(0): return
  case key
  of keyLeft:
    if c.fDay > 1: c.day = c.fDay - 1
    elif c.fMonth == 1 and c.fYear <= 1:
      c.setDate(1, 1, 1)
    else:
      let (ny, nm) = if c.fMonth == 1: (c.fYear - 1, 12)
                     else: (c.fYear, c.fMonth - 1)
      c.setDate(ny, nm, daysInMonth(ny, nm))
    key = Key(0)
  of keyRight:
    if c.fDay < daysInMonth(c.fYear, c.fMonth): c.day = c.fDay + 1
    elif c.fMonth == 12 and c.fYear >= 9999:
      c.setDate(9999, 12, 31)
    else:
      let (ny, nm) = if c.fMonth == 12: (c.fYear + 1, 1)
                     else: (c.fYear, c.fMonth + 1)
      c.setDate(ny, nm, 1)
    key = Key(0)
  of keyUp:
    c.day = max(1, c.fDay - 7)
    key = Key(0)
  of keyDown:
    c.day = min(daysInMonth(c.fYear, c.fMonth), c.fDay + 7)
    key = Key(0)
  else: discard

proc initCalendarView*(c: CalendarView, owner: Component = nil) =
  c.initControl(owner)
  c.fYear = 2026
  c.fMonth = 1
  c.fDay = 1
  c.tabStop = true

proc newCalendarView*(parent: Container = nil, year = 2026, month = 1, day = 1,
                      left = 0'f32, top = 0'f32, width = 240'f32, height = 210'f32): CalendarView {.discardable.} =
  new result
  result.initCalendarView(parent)
  result.setDate(year, month, day)
  result.placeControl(parent, left, top, width, height)

# ------------------------------------------------------------------- DateEdit

type
  DateEdit* = ref object of Container
    edit*: Edit
    button*: Button
    fYear, fMonth, fDay: int
    fSyncing: bool
    onChange*: NotifyEvent

func year*(de: DateEdit): int = de.fYear
func month*(de: DateEdit): int = de.fMonth
func day*(de: DateEdit): int = de.fDay
func dateIso*(de: DateEdit): string = formatIsoDate(de.fYear, de.fMonth, de.fDay)

proc syncDateText(de: DateEdit) =
  if de.edit == nil: return
  de.fSyncing = true
  de.edit.text = de.dateIso
  de.fSyncing = false

proc setDate*(de: DateEdit, y, m, d: int) =
  let ny = clamp(y, 1, 9999)
  let nm = clamp(m, 1, 12)
  let nd = clamp(d, 1, daysInMonth(ny, nm))
  let changed = ny != de.fYear or nm != de.fMonth or nd != de.fDay
  de.fYear = ny
  de.fMonth = nm
  de.fDay = nd
  de.syncDateText()
  if changed and de.onChange != nil: de.onChange(de)

proc `dateIso=`*(de: DateEdit, s: string) =
  let p = parseIsoDate(s)
  if p.ok: de.setDate(p.y, p.m, p.d)
  else: de.syncDateText()

proc commitText*(de: DateEdit) =
  if de.edit == nil: return
  let p = parseIsoDate(de.edit.text)
  if p.ok: de.setDate(p.y, p.m, p.d)
  else: de.syncDateText()

proc stepDay*(de: DateEdit, delta: int) =
  de.commitText()
  const MaxSpan = 4_000_000
  var y = de.fYear
  var m = de.fMonth
  var d = de.fDay + clamp(delta, -MaxSpan, MaxSpan)
  while d > daysInMonth(y, m):
    if y == 9999 and m == 12:
      y = 9999
      m = 12
      d = 31
      break
    d -= daysInMonth(y, m)
    inc m
    if m > 12:
      m = 1
      inc y
  while d < 1:
    if y == 1 and m == 1:
      y = 1
      m = 1
      d = 1
      break
    dec m
    if m < 1:
      m = 12
      dec y
    d += daysInMonth(y, m)
  de.setDate(y, m, d)

proc initDateEdit*(de: DateEdit, owner: Component = nil) =
  de.initContainer(owner)
  de.fYear = 2026
  de.fMonth = 1
  de.fDay = 1
  de.button = newButton(de, "+", width = 26'f32)
  de.button.align = alRight
  de.button.onClick = proc(s: Control) = de.stepDay(1)
  de.edit = newEdit(de)
  de.edit.align = alClient
  de.edit.onExit = proc(s: Control) = de.commitText()
  de.edit.onKeyDown = proc(s: Control, key: var Key, sh: ShiftState) =
    case key
    of keyUp:
      de.stepDay(1)
      key = Key(0)
    of keyDown:
      de.stepDay(-1)
      key = Key(0)
    of keyEnter:
      de.commitText()
      key = Key(0)
    else: discard
  de.syncDateText()

proc newDateEdit*(parent: Container = nil, dateIso = "2026-01-01",
                  left = 0'f32, top = 0'f32, width = 150'f32, height = 28'f32): DateEdit {.discardable.} =
  new result
  result.initDateEdit(parent)
  result.dateIso = dateIso
  result.placeControl(parent, left, top, width, height)
