## `CalendarView` and `DateEdit`: month-grid calendar and ISO date input
## (`YYYY-MM-DD`) with leap-year validation and keyboard navigation.

import std/[strutils, math, times]
import ../platform/localedate
import ./common, ./edit, ./editbase, ./button, ./dateformat
export localedate, dateformat

# --------------------------------------------------------------- CalendarView

type
  FirstDayOfWeek* = enum
    fdSystem, fdSunday, fdMonday, fdTuesday, fdWednesday, fdThursday, fdFriday, fdSaturday

  CalendarView* = ref object of Control
    fYear, fMonth, fDay: int
    fFirstDay: FirstDayOfWeek
    fMinDate, fMaxDate: string
    fHotDay: int                     # 1..31, 0 = none
    fHotArrow: int                   # -1 = prev, 1 = next, 0 = none
    onChange*: NotifyEvent
    onPick*: NotifyEvent

func year*(c: CalendarView): int = c.fYear
func month*(c: CalendarView): int = c.fMonth
func day*(c: CalendarView): int = c.fDay
func dateIso*(c: CalendarView): string = formatIsoDate(c.fYear, c.fMonth, c.fDay)
func firstDayOfWeek*(c: CalendarView): FirstDayOfWeek = c.fFirstDay
func minDate*(c: CalendarView): string = c.fMinDate
func maxDate*(c: CalendarView): string = c.fMaxDate

proc effectiveFirstDow(fd: FirstDayOfWeek): int =
  case fd
  of fdSystem: clamp(dateSettings.firstDayOfWeek, 0, 6)
  of fdSunday: 0
  of fdMonday: 1
  of fdTuesday: 2
  of fdWednesday: 3
  of fdThursday: 4
  of fdFriday: 5
  of fdSaturday: 6

proc clampToRange(minIso, maxIso: string, y, m, d: int): tuple[y, m, d: int] =
  result = (clamp(y, 1, 9999), clamp(m, 1, 12), d)
  result.d = clamp(result.d, 1, daysInMonth(result.y, result.m))
  if minIso.len > 0:
    let p = parseIsoDate(minIso)
    if p.ok and compareDates(result.y, result.m, result.d, p.y, p.m, p.d) < 0:
      result = (p.y, p.m, p.d)
  if maxIso.len > 0:
    let p = parseIsoDate(maxIso)
    if p.ok and compareDates(result.y, result.m, result.d, p.y, p.m, p.d) > 0:
      result = (p.y, p.m, p.d)

proc inDateRange(minIso, maxIso: string, y, m, d: int): bool =
  if minIso.len > 0:
    let p = parseIsoDate(minIso)
    if p.ok and compareDates(y, m, d, p.y, p.m, p.d) < 0: return false
  if maxIso.len > 0:
    let p = parseIsoDate(maxIso)
    if p.ok and compareDates(y, m, d, p.y, p.m, p.d) > 0: return false
  true

proc setDate*(c: CalendarView, y, m, d: int) =
  let (ny, nm, nd) = clampToRange(c.fMinDate, c.fMaxDate, y, m, d)
  if ny == c.fYear and nm == c.fMonth and nd == c.fDay: return
  c.fYear = ny
  c.fMonth = nm
  c.fDay = nd
  c.invalidate()
  c.notifyValue()
  let h = c.onChange
  if h != nil: h(c)

proc firePick(c: CalendarView) =
  let h = c.onPick
  if h != nil: h(c)

method hasValue*(c: CalendarView): bool = true
method valueText*(c: CalendarView): string = c.dateIso
method setValueText*(c: CalendarView, s: string): bool =
  let p = parseIsoDate(s)
  result = p.ok
  if result: c.setDate(p.y, p.m, p.d)

proc `year=`*(c: CalendarView, y: int) = c.setDate(y, c.fMonth, c.fDay)
proc `month=`*(c: CalendarView, m: int) = c.setDate(c.fYear, m, c.fDay)
proc `day=`*(c: CalendarView, d: int) = c.setDate(c.fYear, c.fMonth, d)

proc `dateIso=`*(c: CalendarView, s: string) =
  let p = parseIsoDate(s)
  if p.ok: c.setDate(p.y, p.m, p.d)

proc `firstDayOfWeek=`*(c: CalendarView, v: FirstDayOfWeek) =
  if v == c.fFirstDay: return
  c.fFirstDay = v
  c.invalidate()

proc `minDate=`*(c: CalendarView, s: string) =
  let trimmed = s.strip()
  if trimmed.len == 0:
    if c.fMinDate.len == 0: return
    c.fMinDate = ""
    c.invalidate()
    return
  let p = parseIsoDate(trimmed)
  if not p.ok: return
  let norm = formatIsoDate(p.y, p.m, p.d)
  c.fMinDate = norm
  if c.fMaxDate.len > 0:
    let mp = parseIsoDate(c.fMaxDate)
    if mp.ok and compareDates(p.y, p.m, p.d, mp.y, mp.m, mp.d) > 0:
      c.fMaxDate = norm
  c.setDate(c.fYear, c.fMonth, c.fDay)
  c.invalidate()

proc `maxDate=`*(c: CalendarView, s: string) =
  let trimmed = s.strip()
  if trimmed.len == 0:
    if c.fMaxDate.len == 0: return
    c.fMaxDate = ""
    c.invalidate()
    return
  let p = parseIsoDate(trimmed)
  if not p.ok: return
  let norm = formatIsoDate(p.y, p.m, p.d)
  c.fMaxDate = norm
  if c.fMinDate.len > 0:
    let mp = parseIsoDate(c.fMinDate)
    if mp.ok and compareDates(p.y, p.m, p.d, mp.y, mp.m, mp.d) < 0:
      c.fMinDate = norm
  c.setDate(c.fYear, c.fMonth, c.fDay)
  c.invalidate()

proc addMonths(y, m, d, delta: int): tuple[y, m, d: int] =
  let total = (y - 1) * 12 + (m - 1) + delta
  if total < 0: return (1, 1, 1)
  if total > 9998 * 12 + 11: return (9999, 12, 31)
  let ny = total div 12 + 1
  let nm = total mod 12 + 1
  (ny, nm, clamp(d, 1, daysInMonth(ny, nm)))

proc prevMonth*(c: CalendarView) =
  let (y, m, d) = addMonths(c.fYear, c.fMonth, c.fDay, -1)
  c.setDate(y, m, d)

proc nextMonth*(c: CalendarView) =
  let (y, m, d) = addMonths(c.fYear, c.fMonth, c.fDay, 1)
  c.setDate(y, m, d)

proc prevYear*(c: CalendarView) =
  let (y, m, d) = addMonths(c.fYear, c.fMonth, c.fDay, -12)
  c.setDate(y, m, d)

proc nextYear*(c: CalendarView) =
  let (y, m, d) = addMonths(c.fYear, c.fMonth, c.fDay, 12)
  c.setDate(y, m, d)

proc calendarLayout(c: CalendarView): tuple[headerH, dowH, gridTop, cellW, cellH: float32] =
  result.headerH = 28'f32
  result.dowH = 20'f32
  result.gridTop = result.headerH + result.dowH + 2'f32
  result.cellW = max(16'f32, (c.width - 8'f32) / 7'f32)
  result.cellH = max(16'f32, (c.height - result.gridTop - 4'f32) / 6'f32)

proc dayAtPoint(c: CalendarView, x, y: float32): int =
  let lay = c.calendarLayout()
  if y < lay.gridTop: return 0
  let col = int(floor((x - 4'f32) / lay.cellW))
  let row = int(floor((y - lay.gridTop) / lay.cellH))
  if col < 0 or col >= 7 or row < 0 or row >= 6: return 0
  let startDow = effectiveFirstDow(c.fFirstDay)
  let offset = (dayOfWeek(c.fYear, c.fMonth, 1) - startDow + 7) mod 7
  let d = row * 7 + col - offset + 1
  if d >= 1 and d <= daysInMonth(c.fYear, c.fMonth): d else: 0

proc arrowAtPoint(c: CalendarView, x, y: float32): int =
  let lay = c.calendarLayout()
  if y < 0 or y > lay.headerH: return 0
  if x >= 0 and x < 28'f32: -1
  elif x > c.width - 28'f32 and x <= c.width: 1
  else: 0

method paint*(c: CalendarView, canvas: Canvas) =
  let th = c.theme
  let r = c.clientRect
  let bg = if c.ownColor: c.color else: th.surface
  let enabled = c.isEnabled
  let f = c.effectiveFont
  let ds = dateSettings
  canvas.fillRect(r, bg)
  canvas.frameRect(r, if c.focused and enabled: th.focusRing else: th.border)
  let lay = c.calendarLayout()
  canvas.fillRect(rectF(1, 1, max(0'f32, r.w - 2), lay.headerH), th.surfaceAlt)

  if enabled and c.fHotArrow == -1:
    canvas.fillRoundRect(rectF(2, 2, 24, lay.headerH - 4), 3'f32, th.hover)
  elif enabled and c.fHotArrow == 1:
    canvas.fillRoundRect(rectF(max(2'f32, r.w - 26), 2, 24, lay.headerH - 4), 3'f32, th.hover)

  let arrowColor = if enabled: th.text else: th.textMuted
  canvas.drawArrow(pointF(14'f32, lay.headerH / 2'f32), 4'f32, adLeft, arrowColor)
  canvas.drawArrow(pointF(max(14'f32, r.w - 14'f32), lay.headerH / 2'f32), 4'f32, adRight, arrowColor)

  let title = ds.longMonthNames[c.fMonth - 1] & " " & $c.fYear
  canvas.textRect(title, f, rectF(28'f32, 0'f32, max(0'f32, r.w - 56'f32), lay.headerH),
                  if enabled: th.text else: th.textMuted, taCenter, vaCenter)

  let startDow = effectiveFirstDow(c.fFirstDay)
  for i in 0 ..< 7:
    let w = ds.shortDayNames[(startDow + i) mod 7]
    let wr = rectF(4'f32 + float32(i) * lay.cellW, lay.headerH, lay.cellW, lay.dowH)
    canvas.textRect(w, f, wr, th.textMuted, taCenter, vaCenter)

  let t = now()
  let (ty, tm, td) = (t.year, ord(t.month), t.monthday)
  let offset = (dayOfWeek(c.fYear, c.fMonth, 1) - startDow + 7) mod 7
  let dim = daysInMonth(c.fYear, c.fMonth)
  for d in 1 .. dim:
    let slot = offset + d - 1
    let col = slot mod 7
    let row = slot div 7
    let cx = 4'f32 + float32(col) * lay.cellW
    let cy = lay.gridTop + float32(row) * lay.cellH
    let cellRect = rectF(cx + 1, cy + 1, max(4'f32, lay.cellW - 2), max(4'f32, lay.cellH - 2))
    let allowed = inDateRange(c.fMinDate, c.fMaxDate, c.fYear, c.fMonth, d)
    let isToday = c.fYear == ty and c.fMonth == tm and d == td
    if d == c.fDay:
      canvas.fillRoundRect(cellRect, 3'f32, if enabled and allowed: th.accent else: th.border)
      canvas.textRect($d, f, cellRect, if enabled and allowed: th.accentText else: th.textMuted,
                      taCenter, vaCenter)
    else:
      if enabled and allowed and d == c.fHotDay:
        canvas.fillRoundRect(cellRect, 3'f32, th.hover)
      if isToday:
        canvas.strokeRoundRect(cellRect, 3'f32, th.accent, 1'f32)
      let tc = if enabled and allowed: th.text else: th.textMuted
      canvas.textRect($d, f, cellRect, tc, taCenter, vaCenter)

method doMouseMove*(c: CalendarView, sh: ShiftState, x, y: float32) =
  procCall doMouseMove(Control(c), sh, x, y)
  let arrow = c.arrowAtPoint(x, y)
  let day = if arrow == 0: c.dayAtPoint(x, y) else: 0
  if arrow != c.fHotArrow or day != c.fHotDay:
    c.fHotArrow = arrow
    c.fHotDay = day
    c.invalidate()

method doMouseLeave*(c: CalendarView) =
  if c.fHotArrow != 0 or c.fHotDay != 0:
    c.fHotArrow = 0
    c.fHotDay = 0
    c.invalidate()
  procCall doMouseLeave(Control(c))

method doMouseDown*(c: CalendarView, b: MouseButton, sh: ShiftState, x, y: float32) =
  procCall doMouseDown(Control(c), b, sh, x, y)
  if b != mbLeft or not c.isEnabled: return
  c.setFocus()
  let arrow = c.arrowAtPoint(x, y)
  if arrow == -1:
    c.prevMonth()
    return
  elif arrow == 1:
    c.nextMonth()
    return
  let d = c.dayAtPoint(x, y)
  if d > 0 and inDateRange(c.fMinDate, c.fMaxDate, c.fYear, c.fMonth, d):
    c.setDate(c.fYear, c.fMonth, d)
    c.firePick()

method doKeyDown*(c: CalendarView, key: var Key, sh: ShiftState) =
  procCall doKeyDown(Control(c), key, sh)
  if key == Key(0): return
  if key == keyPageUp:
    key = Key(0)
    if ssCtrl in sh: c.prevYear() else: c.prevMonth()
  elif key == keyPageDown:
    key = Key(0)
    if ssCtrl in sh: c.nextYear() else: c.nextMonth()
  elif key == keyHome:
    key = Key(0)
    c.setDate(c.fYear, c.fMonth, 1)
  elif key == keyEnd:
    key = Key(0)
    c.setDate(c.fYear, c.fMonth, daysInMonth(c.fYear, c.fMonth))
  elif key == keyEnter:
    key = Key(0)
    if inDateRange(c.fMinDate, c.fMaxDate, c.fYear, c.fMonth, c.fDay):
      c.firePick()
  elif key == keyLeft:
    key = Key(0)
    let (y, m, d) = addDays(c.fYear, c.fMonth, c.fDay, -1)
    c.setDate(y, m, d)
  elif key == keyRight:
    key = Key(0)
    let (y, m, d) = addDays(c.fYear, c.fMonth, c.fDay, 1)
    c.setDate(y, m, d)
  elif key == keyUp:
    key = Key(0)
    let (y, m, d) = addDays(c.fYear, c.fMonth, c.fDay, -7)
    c.setDate(y, m, d)
  elif key == keyDown:
    key = Key(0)
    let (y, m, d) = addDays(c.fYear, c.fMonth, c.fDay, 7)
    c.setDate(y, m, d)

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
  DateEdit* = ref object of EditBase
    button*: Button
    fYear, fMonth, fDay: int         # all 0 while the date is empty
    fAllowEmpty: bool
    fSyncing: bool

func year*(de: DateEdit): int = de.fYear
func month*(de: DateEdit): int = de.fMonth
func day*(de: DateEdit): int = de.fDay
func isEmpty*(de: DateEdit): bool = de.fYear == 0
  ## There is no date; `year`, `month` and `day` are 0 and `dateIso` is "".
func allowEmpty*(de: DateEdit): bool = de.fAllowEmpty
func dateIso*(de: DateEdit): string =
  if de.isEmpty: "" else: formatIsoDate(de.fYear, de.fMonth, de.fDay)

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
  if changed:
    de.notifyValue()
    let h = de.onChange
    if h != nil: h(de)

proc setToday(de: DateEdit) =
  let t = now()
  de.setDate(t.year, ord(t.month), t.monthday)

proc clear*(de: DateEdit) =
  ## Makes the date empty. Does nothing unless `allowEmpty` is set.
  if not de.fAllowEmpty: return
  let changed = not de.isEmpty
  de.fYear = 0
  de.fMonth = 0
  de.fDay = 0
  de.syncDateText()
  if changed:
    de.notifyValue()
    let h = de.onChange
    if h != nil: h(de)

proc `allowEmpty=`*(de: DateEdit, v: bool) =
  ## Whether the user can delete the date (default false: an emptied field gets
  ## its date back). Turning it off while the date is empty sets today's.
  if v == de.fAllowEmpty: return
  de.fAllowEmpty = v
  if not v and de.isEmpty: de.setToday()

proc `dateIso=`*(de: DateEdit, s: string) =
  ## "" makes the date empty when `allowEmpty` is set; any other text that is
  ## not a date changes nothing.
  let p = parseIsoDate(s)
  if p.ok: de.setDate(p.y, p.m, p.d)
  elif de.fAllowEmpty and s.strip().len == 0: de.clear()
  else: de.syncDateText()

method hasValue*(de: DateEdit): bool = true
method valueText*(de: DateEdit): string = de.dateIso
method setValueText*(de: DateEdit, s: string): bool =
  if s.len == 0:
    if de.fAllowEmpty:
      de.clear()
      return true
    return false
  let p = parseIsoDate(s)
  if p.ok:
    de.setDate(p.y, p.m, p.d)
    return true
  false

method commitText*(de: DateEdit) =
  if de.edit != nil: de.dateIso = de.edit.text

method canStep*(de: DateEdit): bool = true

proc stepDay*(de: DateEdit, delta: int) =
  ## Moves the date by `delta` days; an empty one becomes today.
  de.commitText()
  if de.isEmpty:
    de.setToday()
    return
  let (y, m, d) = addDays(de.fYear, de.fMonth, de.fDay, delta)
  de.setDate(y, m, d)

method stepValue*(de: DateEdit, dir: int, count = 1) =
  de.stepDay(dir * count)

proc initDateEdit*(de: DateEdit, owner: Component = nil) =
  de.initEditBase(owner)
  de.fYear = 2026
  de.fMonth = 1
  de.fDay = 1
  de.button = newButton(de, "+", width = 26'f32)
  de.button.align = alRight
  de.button.onClick = proc(s: Control) = de.stepDay(1)
  de.syncDateText()

proc newDateEdit*(parent: Container = nil, dateIso = "2026-01-01",
                  left = 0'f32, top = 0'f32, width = 150'f32, height = 28'f32): DateEdit {.discardable.} =
  new result
  result.initDateEdit(parent)
  result.dateIso = dateIso
  result.placeControl(parent, left, top, width, height)
