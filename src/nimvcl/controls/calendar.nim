## `CalendarView` and `DateEdit`: month-grid calendar and ISO date input
## (`YYYY-MM-DD`) with leap-year validation and keyboard navigation.

import std/[strutils, math, times]
import ../core/[form, popup, timer]
import ../platform/localedate
import ./common, ./edit, ./editbase, ./button, ./spinedit, ./dateformat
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
    fPressDay: int                   # day the button went down on, 0 = none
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
  result = default(typeof(result))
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
  procCall paint(Control(c), canvas)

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
    c.fPressDay = d
    c.setDate(c.fYear, c.fMonth, d)

method doMouseUp*(c: CalendarView, b: MouseButton, sh: ShiftState, x, y: float32) =
  procCall doMouseUp(Control(c), b, sh, x, y)
  if b != mbLeft: return
  let pressed = c.fPressDay
  c.fPressDay = 0
  # `onChange` or a drag may have moved the date since the press
  if pressed > 0 and pressed == c.fDay and c.dayAtPoint(x, y) == pressed: c.firePick()

method captureLost*(c: CalendarView) =
  c.fPressDay = 0
  procCall captureLost(Control(c))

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
  elif key == keyEnter and c.onPick != nil:   # else a default button gets it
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
  DateDropPanel = ref object of Container
    ownerEdit: DateEdit

  DateDropButton = ref object of Button

  DateEdit* = ref object of EditBase
    button*: Button
    fYear, fMonth, fDay: int         # all 0 while the date is empty
    fAllowEmpty: bool
    fDateFormat: string
    fMinDate, fMaxDate: string
    fFirstDay: FirstDayOfWeek
    fCal: CalendarView               # nil while closed
    fPopup: PopupWindow
    fPicked: bool
    fPickY, fPickM, fPickD: int
    onDropDown*: NotifyEvent
    onCloseUp*: NotifyEvent

func year*(de: DateEdit): int = de.fYear
func month*(de: DateEdit): int = de.fMonth
func day*(de: DateEdit): int = de.fDay
func isEmpty*(de: DateEdit): bool = de.fYear == 0
  ## There is no date; `year`, `month` and `day` are 0 and `dateIso` is "".
func allowEmpty*(de: DateEdit): bool = de.fAllowEmpty
func dateFormat*(de: DateEdit): string = de.fDateFormat
func minDate*(de: DateEdit): string = de.fMinDate
func maxDate*(de: DateEdit): string = de.fMaxDate
func firstDayOfWeek*(de: DateEdit): FirstDayOfWeek = de.fFirstDay
func droppedDown*(de: DateEdit): bool = de.fCal != nil
func calendar*(de: DateEdit): CalendarView = de.fCal
  ## The popup `CalendarView`, or nil while closed.
func popupWindow*(de: DateEdit): PopupWindow = de.fPopup
func dateIso*(de: DateEdit): string =
  if de.isEmpty: "" else: formatIsoDate(de.fYear, de.fMonth, de.fDay)

proc formatDisplayDate(de: DateEdit): string =
  if de.isEmpty: ""
  else: formatDate(de.fYear, de.fMonth, de.fDay, de.fDateFormat, dateSettings)

proc syncDateText(de: DateEdit) =
  if de.edit == nil: return
  de.edit.text = de.formatDisplayDate()

proc setDate*(de: DateEdit, y, m, d: int) =
  let (ny, nm, nd) = clampToRange(de.fMinDate, de.fMaxDate, y, m, d)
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

method clearValue*(de: DateEdit) =
  ## Empty even without `allowEmpty`, which is about what the user may do.
  if de.isEmpty: return
  de.fYear = 0
  de.fMonth = 0
  de.fDay = 0
  de.syncDateText()
  de.notifyValue()
  let h = de.onChange
  if h != nil: h(de)

proc clear*(de: DateEdit) =
  ## Makes the date empty. Does nothing unless `allowEmpty` is set.
  if de.fAllowEmpty: de.clearValue()

proc `allowEmpty=`*(de: DateEdit, v: bool) =
  ## Whether the user can delete the date (default false: an emptied field gets
  ## its date back). Turning it off while the date is empty sets today's.
  if v == de.fAllowEmpty: return
  de.fAllowEmpty = v
  if not v and de.isEmpty: de.setToday()

proc `dateFormat=`*(de: DateEdit, fmt: string) =
  if fmt == de.fDateFormat: return
  de.fDateFormat = fmt
  de.syncDateText()

proc `firstDayOfWeek=`*(de: DateEdit, v: FirstDayOfWeek) =
  de.fFirstDay = v
  if de.fCal != nil: de.fCal.firstDayOfWeek = v

proc `minDate=`*(de: DateEdit, s: string) =
  let trimmed = s.strip()
  if trimmed.len == 0:
    de.fMinDate = ""
    if de.fCal != nil: de.fCal.minDate = ""
    return
  let p = parseIsoDate(trimmed)
  if not p.ok: return
  let norm = formatIsoDate(p.y, p.m, p.d)
  de.fMinDate = norm
  if de.fMaxDate.len > 0:
    let mp = parseIsoDate(de.fMaxDate)
    if mp.ok and compareDates(p.y, p.m, p.d, mp.y, mp.m, mp.d) > 0:
      de.fMaxDate = norm
  if not de.isEmpty:
    de.setDate(de.fYear, de.fMonth, de.fDay)
  if de.fCal != nil:
    de.fCal.minDate = de.fMinDate
    de.fCal.maxDate = de.fMaxDate

proc `maxDate=`*(de: DateEdit, s: string) =
  let trimmed = s.strip()
  if trimmed.len == 0:
    de.fMaxDate = ""
    if de.fCal != nil: de.fCal.maxDate = ""
    return
  let p = parseIsoDate(trimmed)
  if not p.ok: return
  let norm = formatIsoDate(p.y, p.m, p.d)
  de.fMaxDate = norm
  if de.fMinDate.len > 0:
    let mp = parseIsoDate(de.fMinDate)
    if mp.ok and compareDates(p.y, p.m, p.d, mp.y, mp.m, mp.d) < 0:
      de.fMinDate = norm
  if not de.isEmpty:
    de.setDate(de.fYear, de.fMonth, de.fDay)
  if de.fCal != nil:
    de.fCal.minDate = de.fMinDate
    de.fCal.maxDate = de.fMaxDate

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
  if de.edit == nil: return
  # Untouched text changes nothing: the format may show less than the date
  # (a two-digit year).
  if de.edit.text == de.formatDisplayDate(): return
  let txt = de.edit.text.strip()
  if txt.len == 0:
    if de.fAllowEmpty: de.clear()
    else: de.syncDateText()
    return
  let p = parseDate(txt, de.fDateFormat, dateSettings)
  if p.ok: de.setDate(p.y, p.m, p.d)
  else: de.syncDateText()

method canStep*(de: DateEdit): bool = true

proc stepDay*(de: DateEdit, delta: int) =
  ## Moves the date by `delta` days; an empty one becomes today.
  de.commitText()
  if de.isEmpty:
    de.setToday()
    return
  let (y, m, d) = addDays(de.fYear, de.fMonth, de.fDay, delta)
  de.setDate(y, m, d)

func boundedSteps(dir, count, limit: int): int =
  # Beyond the full range only the direction matters. Bound both factors
  # before multiplying so even low(int) is safe on 32- and 64-bit targets.
  let steps = int64(clamp(dir, -limit, limit)) * clamp(count, -limit, limit)
  int(clamp(steps, -int64(limit), int64(limit)))

method stepValue*(de: DateEdit, dir: int, count = 1) =
  de.stepDay(boundedSteps(dir, count, 4_000_000))

# ------------------------------------------------------------- drop-down popup

proc closeUp*(de: DateEdit) =
  ## Closes the drop-down calendar without committing a change.
  if de.fPopup != nil: closePopup(de.fPopup)

proc pickFromPopup(de: DateEdit, cal: CalendarView) =
  if de.fPopup == nil or de.fCal != cal: return
  de.fPicked = true
  de.fPickY = cal.year
  de.fPickM = cal.month
  de.fPickD = cal.day
  closePopup(de.fPopup)

method doKeyDown*(p: DateDropPanel, key: var Key, shift: ShiftState) =
  let de = p.ownerEdit
  if de == nil or de.fCal == nil: return
  let cal = de.fCal
  if key == keyEscape: return           # the popup system closes it
  if key == keyF4 or (key in [keyUp, keyDown] and ssAlt in shift):
    key = Key(0)
    de.closeUp()
    return
  if key == keyEnter and shift * {ssCtrl, ssAlt} == {}:
    key = Key(0)
    if inDateRange(cal.minDate, cal.maxDate, cal.year, cal.month, cal.day):
      de.pickFromPopup(cal)
    else:
      de.closeUp()
    return
  if ssAlt in shift: return
  cal.doKeyDown(key, shift)
  if key != Key(0) and key != keyEscape:
    procCall doKeyDown(Container(p), key, shift)

proc dropDown*(de: DateEdit) =
  ## Opens the drop-down calendar popup (no-op when open, disabled or not shown).
  if de.fCal != nil or not de.isEnabled or de.edit.readOnly: return
  let r = de.root
  if not (r of Form): return
  let f = Form(r)
  if not f.hasWindow or not f.visible: return
  de.commitText()
  let hDrop = de.onDropDown
  if hDrop != nil: hDrop(de)
  if de.fCal != nil or not de.isEnabled: return
  let cal = newCalendarView()
  cal.tabStop = false
  cal.firstDayOfWeek = de.fFirstDay
  cal.minDate = de.fMinDate
  cal.maxDate = de.fMaxDate
  if de.isEmpty:
    let t = now()
    cal.setDate(t.year, ord(t.month), t.monthday)
  else:
    cal.setDate(de.fYear, de.fMonth, de.fDay)
  const PopW = 240'f32
  const PopH = 210'f32
  cal.align = alClient
  cal.setBounds(0, 0, PopW, PopH)
  cal.onPick = proc(s: Control) =
    if de.fCal == cal: de.pickFromPopup(cal)
  let panel = DateDropPanel(ownerEdit: de)
  panel.initContainer()
  panel.setBounds(0, 0, PopW, PopH)
  panel.insertControl cal
  let anchor = de.clientToForm(de.clientRect)
  de.fCal = cal
  de.fPicked = false
  let p = showPopup(f, panel, anchor, plBelow, pkMenu)
  de.fPopup = p
  p.onClosed = proc(q: PopupWindow) =
    de.fCal = nil
    de.fPopup = nil
    panel.removeControl cal
    cal.free()
    let picked = de.fPicked
    de.fPicked = false
    if picked:
      de.setDate(de.fPickY, de.fPickM, de.fPickD)
    de.invalidate()
    let hClose = de.onCloseUp
    if hClose != nil: hClose(de)
  p.ui.focusControl(cal)
  de.invalidate()

proc toggleDropDown(de: DateEdit) =
  if de.fCal != nil: de.closeUp() else: de.dropDown()

method onEditKeyDown*(de: DateEdit, key: var Key, shift: ShiftState) =
  if key == keyF4 or (key == keyDown and ssAlt in shift):
    key = Key(0)
    de.toggleDropDown()

method visibilityChanged*(de: DateEdit) =
  procCall visibilityChanged(Container(de))
  if not de.isShowing: de.closeUp()

method enabledChanged*(de: DateEdit) =
  procCall enabledChanged(Container(de))
  if not de.enabled or de.inputBlocked: de.closeUp()

method releaseResources*(de: DateEdit) =
  de.closeUp()
  procCall releaseResources(Container(de))

method paint*(b: DateDropButton, c: Canvas) =
  procCall paint(Button(b), c)
  let t = b.theme
  let r = b.clientRect
  let ctr = pointF(r.w / 2'f32, r.h / 2'f32)
  c.drawArrow(ctr, 3.5'f32, adDown, if b.isEnabled: t.text else: t.textMuted)

proc initDateEdit*(de: DateEdit, owner: Component = nil) =
  de.initEditBase(owner)
  de.fYear = 2026
  de.fMonth = 1
  de.fDay = 1
  de.fDateFormat = "yyyy-mm-dd"
  let b = DateDropButton()
  b.initButton(de)
  b.caption = ""
  b.setBounds(0, 0, 24'f32, de.height)
  b.align = alRight
  b.tabStop = false
  b.onClick = proc(s: Control) = de.toggleDropDown()
  de.insertControl b
  de.button = b
  de.syncDateText()

proc newDateEdit*(parent: Container = nil, dateIso = "2026-01-01",
                  left = 0'f32, top = 0'f32, width = 150'f32, height = 28'f32): DateEdit {.discardable.} =
  new result
  result.initDateEdit(parent)
  result.dateIso = dateIso
  result.placeControl(parent, left, top, width, height)

# ------------------------------------------------------------------- TimeEdit

type
  TimePart = enum tpHour, tpMinute, tpSecond, tpAmPm

  TimeEdit* = ref object of EditBase
    buttons*: SpinButtons
    fHour, fMinute, fSecond: int
    fEmpty: bool
    fAllowEmpty: bool
    fShowSeconds: bool
    fTimeFormat: string
    fMinTime, fMaxTime: string
    repeat: Timer
    repeatDir: int

func hour*(te: TimeEdit): int = (if te.fEmpty: 0 else: te.fHour)
func minute*(te: TimeEdit): int = (if te.fEmpty: 0 else: te.fMinute)
func second*(te: TimeEdit): int = (if te.fEmpty: 0 else: te.fSecond)
func isEmpty*(te: TimeEdit): bool = te.fEmpty
func allowEmpty*(te: TimeEdit): bool = te.fAllowEmpty
func showSeconds*(te: TimeEdit): bool = te.fShowSeconds
func timeFormat*(te: TimeEdit): string = te.fTimeFormat
func minTime*(te: TimeEdit): string = te.fMinTime
func maxTime*(te: TimeEdit): string = te.fMaxTime

func timeIso*(te: TimeEdit): string =
  if te.fEmpty: ""
  else: formatIsoTime(te.fHour, te.fMinute, te.fSecond,
                      te.fShowSeconds or te.fSecond != 0)

proc clampTimeToRange(minIso, maxIso: string, h, m, s: int): tuple[h, m, s: int] =
  var total = timeToSeconds(h, m, s)
  if minIso.len > 0:
    let p = parseIsoTime(minIso)
    if p.ok:
      let lo = timeToSeconds(p.h, p.m, p.sec)
      if total < lo: total = lo
  if maxIso.len > 0:
    let p = parseIsoTime(maxIso)
    if p.ok:
      let hi = timeToSeconds(p.h, p.m, p.sec)
      if total > hi: total = hi
  secondsToTime(total)

proc formatDisplayTime(te: TimeEdit): string =
  if te.fEmpty: ""
  else: formatTime(te.fHour, te.fMinute, te.fSecond, te.fTimeFormat,
                   dateSettings, te.fShowSeconds)

proc syncTimeText(te: TimeEdit) =
  if te.edit != nil: te.edit.text = te.formatDisplayTime()

proc stopRepeat(te: TimeEdit) =
  te.repeatDir = 0
  if te.repeat != nil: te.repeat.enabled = false

proc setTime*(te: TimeEdit, h, m, s: int) =
  let (nh, nm, ns) = clampTimeToRange(te.fMinTime, te.fMaxTime, h, m, s)
  let changed = te.fEmpty or nh != te.fHour or nm != te.fMinute or ns != te.fSecond
  te.fEmpty = false
  te.fHour = nh
  te.fMinute = nm
  te.fSecond = ns
  te.syncTimeText()
  if changed:
    te.notifyValue()
    let cb = te.onChange
    if cb != nil: cb(te)

proc `hour=`*(te: TimeEdit, h: int) = te.setTime(h, te.minute, te.second)
proc `minute=`*(te: TimeEdit, m: int) = te.setTime(te.hour, m, te.second)
proc `second=`*(te: TimeEdit, s: int) = te.setTime(te.hour, te.minute, s)

method clearValue*(te: TimeEdit) =
  ## Empty even without `allowEmpty`, which is about what the user may do.
  if te.fEmpty: return
  te.fEmpty = true
  te.fHour = 0
  te.fMinute = 0
  te.fSecond = 0
  te.syncTimeText()
  te.notifyValue()
  let cb = te.onChange
  if cb != nil: cb(te)

proc clear*(te: TimeEdit) =
  ## Makes the time empty. Does nothing unless `allowEmpty` is set.
  if te.fAllowEmpty: te.clearValue()

proc `allowEmpty=`*(te: TimeEdit, v: bool) =
  if v == te.fAllowEmpty: return
  te.fAllowEmpty = v
  if not v and te.fEmpty:
    te.setTime(0, 0, 0)

proc `showSeconds=`*(te: TimeEdit, v: bool) =
  if v == te.fShowSeconds: return
  te.fShowSeconds = v
  te.syncTimeText()

proc `timeFormat=`*(te: TimeEdit, fmt: string) =
  if fmt == te.fTimeFormat: return
  te.fTimeFormat = fmt
  te.syncTimeText()

proc `minTime=`*(te: TimeEdit, s: string) =
  let trimmed = s.strip()
  if trimmed.len == 0:
    te.fMinTime = ""
    return
  let p = parseIsoTime(trimmed)
  if not p.ok: return
  let norm = formatIsoTime(p.h, p.m, p.sec, showSeconds = true)
  te.fMinTime = norm
  if te.fMaxTime.len > 0:
    let mp = parseIsoTime(te.fMaxTime)
    if mp.ok and timeToSeconds(p.h, p.m, p.sec) > timeToSeconds(mp.h, mp.m, mp.sec):
      te.fMaxTime = norm
  if not te.fEmpty:
    te.setTime(te.fHour, te.fMinute, te.fSecond)

proc `maxTime=`*(te: TimeEdit, s: string) =
  let trimmed = s.strip()
  if trimmed.len == 0:
    te.fMaxTime = ""
    return
  let p = parseIsoTime(trimmed)
  if not p.ok: return
  let norm = formatIsoTime(p.h, p.m, p.sec, showSeconds = true)
  te.fMaxTime = norm
  if te.fMinTime.len > 0:
    let mp = parseIsoTime(te.fMinTime)
    if mp.ok and timeToSeconds(p.h, p.m, p.sec) < timeToSeconds(mp.h, mp.m, mp.sec):
      te.fMinTime = norm
  if not te.fEmpty:
    te.setTime(te.fHour, te.fMinute, te.fSecond)

proc `timeIso=`*(te: TimeEdit, s: string) =
  let trimmed = s.strip()
  if trimmed.len == 0:
    if te.fAllowEmpty: te.clear()
    else: te.syncTimeText()
    return
  let p = parseTime(trimmed)
  if p.ok: te.setTime(p.h, p.m, p.sec)
  else: te.syncTimeText()

method hasValue*(te: TimeEdit): bool = true
method valueText*(te: TimeEdit): string = te.timeIso
method setValueText*(te: TimeEdit, s: string): bool =
  if s.len == 0:
    if te.fAllowEmpty:
      te.clear()
      return true
    return false
  let p = parseIsoTime(s)
  if p.ok:
    te.setTime(p.h, p.m, p.sec)
    return true
  false

method commitText*(te: TimeEdit) =
  if te.edit == nil: return
  if te.edit.text == te.formatDisplayTime(): return   # may hide the seconds
  let txt = te.edit.text.strip()
  if txt.len == 0:
    if te.fAllowEmpty: te.clear()
    else: te.syncTimeText()
    return
  let p = parseTime(txt)
  if p.ok: te.setTime(p.h, p.m, p.sec)
  else: te.syncTimeText()

proc partSpan(txt: string, part: TimePart): tuple[start, length: int] =
  let c1 = txt.find(':')
  if c1 < 0: return (0, txt.len)
  let c2 = txt.find(':', c1 + 1)
  let sp = txt.find(' ')
  case part
  of tpHour:
    (0, c1)
  of tpMinute:
    let finish = if c2 >= 0: c2 elif sp >= 0: sp else: txt.len
    (c1 + 1, max(0, finish - c1 - 1))
  of tpSecond:
    if c2 >= 0:
      let finish = if sp >= 0: sp else: txt.len
      (c2 + 1, max(0, finish - c2 - 1))
    else:
      let finish = if sp >= 0: sp else: txt.len
      (c1 + 1, max(0, finish - c1 - 1))
  of tpAmPm:
    if sp >= 0: (sp + 1, max(0, txt.len - sp - 1))
    else: (0, c1)

proc partAtCaret(te: TimeEdit): TimePart =
  if te.edit == nil: return tpHour
  let txt = te.edit.text
  let pos = te.edit.caretPos
  let sp = txt.find(' ')
  if sp >= 0 and pos > sp: return tpAmPm
  let c1 = txt.find(':')
  if c1 < 0 or pos <= c1: return tpHour
  let c2 = txt.find(':', c1 + 1)
  if c2 >= 0 and pos > c2: return tpSecond
  tpMinute

method canStep*(te: TimeEdit): bool = true

proc stepTime*(te: TimeEdit, dir: int, count = 1) =
  ## Steps the part holding the caret (`hour`, `minute`, `second`, `am/pm`)
  ## and keeps that part selected. Wraps within the day without a range.
  let part = te.partAtCaret()
  te.commitText()
  if te.fEmpty:
    te.setTime(0, 0, 0)
  else:
    const day = 24 * 3600
    let hasRange = te.fMinTime.len > 0 or te.fMaxTime.len > 0
    let step = if hasRange: boundedSteps(dir, count, day)
               else: int((int64(dir mod day) * (count mod day)) mod day)
    var total = timeToSeconds(te.fHour, te.fMinute, te.fSecond)
    case part
    of tpHour: total += step * 3600
    of tpMinute: total += step * 60
    of tpSecond: total += step
    of tpAmPm:
      if dir mod 2 != 0 and count mod 2 != 0:
        total += (if te.fHour < 12: 12 * 3600 else: -12 * 3600)
    if hasRange: total = clamp(total, 0, day - 1)
    let (nh, nm, ns) = secondsToTime(total)
    te.setTime(nh, nm, ns)
  if te.edit != nil:
    let span = partSpan(te.edit.text, part)
    te.edit.select(span.start, span.length)

method stepValue*(te: TimeEdit, dir: int, count = 1) =
  te.stepTime(dir, count)

proc repeatTick*(te: TimeEdit) =
  if te.repeatDir == 0: return
  if not te.buttons.isPressed or te.edit.readOnly or not te.isEnabled:
    te.stopRepeat()
    return
  te.stepTime(te.repeatDir)
  if te.repeat.interval != RepeatRateMs: te.repeat.interval = RepeatRateMs

method onEditExit*(te: TimeEdit) =
  te.stopRepeat()
  te.commitText()

method onEditEnter*(te: TimeEdit) =
  te.invalidate()

method doExit*(te: TimeEdit) =
  te.stopRepeat()
  procCall doExit(Control(te))

method releaseResources*(te: TimeEdit) =
  te.repeatDir = 0
  if te.repeat != nil: te.repeat.free()
  procCall releaseResources(Container(te))

method paint*(te: TimeEdit, c: Canvas) =
  let t = te.theme
  let enabled = te.isEnabled
  let r = te.clientRect
  let foc = te.edit.focused and enabled
  c.fillRoundRect(r, t.radius, te.fieldFill(t, enabled))
  c.strokeRoundRect(r, t.radius,
                    if not enabled: t.border elif foc: t.accent else: t.borderStrong,
                    t.borderWidth)
  if foc: drawFocusRing(c, r, t)
  procCall paint(Control(te), c)

proc initTimeEdit*(te: TimeEdit, owner: Component = nil) =
  te.initEditBase(owner, borderless = true)
  te.fHour = 0
  te.fMinute = 0
  te.fSecond = 0
  te.fTimeFormat = "hh:nn"
  te.setBounds(0, 0, 110, currentTheme().controlHeight)
  te.padding = spacing(2)
  te.repeat = newTimer(nil, RepeatDelayMs)
  te.repeat.onTimer = proc(t: Timer) = te.repeatTick()
  let b = SpinButtons()
  b.initControl(te)
  b.setBounds(0, 0, 20'f32, te.height)
  b.align = alRight
  b.onPress = proc(dir: int) =
    te.edit.setFocus()
    if te.edit.readOnly: return
    te.repeatDir = dir
    te.repeat.interval = RepeatDelayMs
    te.repeat.enabled = true
    te.stepTime(dir)               # last: `onChange` may end the press
  b.onRelease = proc() = te.stopRepeat()
  te.insertControl b
  te.buttons = b
  te.syncTimeText()

proc newTimeEdit*(parent: Container = nil, timeIso = "00:00",
                  left = 0'f32, top = 0'f32, width = 110'f32, height = 28'f32): TimeEdit {.discardable.} =
  new result
  result.initTimeEdit(parent)
  result.timeIso = timeIso
  result.placeControl(parent, left, top, width, height)
