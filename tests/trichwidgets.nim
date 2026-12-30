import std/[assertions, os, strutils]
import nimvcl
import nimvcl/dsl/nfm

Application.init()

block calendarAndDateEdit:
  doAssert isLeapYear(2024)
  doAssert not isLeapYear(2025)
  doAssert daysInMonth(2024, 2) == 29
  doAssert daysInMonth(2025, 2) == 28

  let f = newForm(width = 400, height = 300)
  defer: f.free()
  let cal = newCalendarView(f, 2024, 2, 28, 10, 10)
  cal.name = "Cal1"
  var changes = 0
  cal.onChange = proc(s: Control) = inc changes
  var k = keyRight
  cal.doKeyDown(k, {})
  doAssert cal.dateIso == "2024-02-29"
  k = keyRight
  cal.doKeyDown(k, {})
  doAssert cal.dateIso == "2024-03-01"
  doAssert changes == 2

  let de = newDateEdit(f, "2026-12-31", 260, 10)
  de.name = "Date1"
  de.stepDay(1)
  doAssert de.dateIso == "2027-01-01"
  de.stepDay(-1)
  doAssert de.dateIso == "2026-12-31"

  # clamp at 0001-01-01 and 9999-12-31 without wrapping within the same year
  cal.setDate(9999, 12, 31)
  cal.nextMonth()
  doAssert cal.dateIso == "9999-12-31"
  k = keyRight
  cal.doKeyDown(k, {})
  doAssert cal.dateIso == "9999-12-31"
  cal.doMouseDown(mbLeft, {}, cal.width - 10, 10)
  doAssert cal.dateIso == "9999-12-31"
  cal.setDate(9999, 12, 15)
  cal.nextMonth()
  doAssert cal.dateIso == "9999-12-31"

  cal.setDate(1, 1, 1)
  cal.prevMonth()
  doAssert cal.dateIso == "0001-01-01"
  k = keyLeft
  cal.doKeyDown(k, {})
  doAssert cal.dateIso == "0001-01-01"
  cal.doMouseDown(mbLeft, {}, 10, 10)
  doAssert cal.dateIso == "0001-01-01"
  cal.setDate(1, 1, 15)
  cal.prevMonth()
  doAssert cal.dateIso == "0001-01-01"

  de.dateIso = "9999-12-31"
  de.stepDay(1)
  doAssert de.dateIso == "9999-12-31"
  de.stepDay(1000)
  doAssert de.dateIso == "9999-12-31"
  de.button.doClick()
  doAssert de.dateIso == "9999-12-31"
  de.dateIso = "0001-01-01"
  de.stepDay(-1)
  doAssert de.dateIso == "0001-01-01"
  de.stepDay(-1000)
  doAssert de.dateIso == "0001-01-01"
  k = keyDown
  de.edit.doKeyDown(k, {})
  doAssert de.dateIso == "0001-01-01"

  # DateEdit keeps exact child count across two save/load cycles
  var savedDate = formToNfm(f)
  for cycle in 1 .. 2:
    let loadedDate = loadNfm(savedDate)
    defer: loadedDate.free()
    let de2 = DateEdit(loadedDate.findComponent("Date1"))
    doAssert de2 != nil and de2.children.len == 2 and de2.dateIso == "0001-01-01"
    de2.stepDay(1)
    doAssert de2.dateIso == "0001-01-02"
    de2.stepDay(-1)
    savedDate = formToNfm(loadedDate)

block collapsibleAndAccordion:
  let f = newForm(width = 400, height = 400)
  defer: f.free()
  let acc = newAccordion(f, 10, 10, 260, 300)
  acc.name = "Acc1"
  let s1 = acc.addSection("General", expanded = true)
  s1.name = "SecGeneral"
  let s2 = acc.addSection("Advanced", expanded = false)
  s2.name = "SecAdvanced"
  doAssert s1.expanded and not s2.expanded
  s2.toggle()
  doAssert s2.expanded and not s1.expanded
  # replacing public onToggle must not break exclusivity
  var customToggles = 0
  s1.onToggle = proc(s: Control) = inc customToggles
  s2.onToggle = proc(s: Control) = inc customToggles
  s1.toggle()
  doAssert s1.expanded and not s2.expanded and customToggles >= 2
  acc.allowMultiple = true
  s2.toggle()
  doAssert s1.expanded and s2.expanded
  # switching allowMultiple false collapses extra open sections
  acc.allowMultiple = false
  doAssert (if s1.expanded: 1 else: 0) + (if s2.expanded: 1 else: 0) == 1

  # direct construction (and NIF load) with allowMultiple false enforces exclusivity
  let accDirect = newAccordion(f, 280, 10, 110, 200)
  accDirect.name = "AccDirect"
  let d1 = newCollapsiblePanel(accDirect, "One", expanded = true)
  d1.name = "Direct1"
  let d2 = newCollapsiblePanel(accDirect, "Two", expanded = true)
  d2.name = "Direct2"
  doAssert (if d1.expanded: 1 else: 0) + (if d2.expanded: 1 else: 0) == 1

  # collapsing preserves child visible flags and expandedHeight across save/reload
  let cp = newCollapsiblePanel(f, "Details", expanded = true, 10, 220, 240, 220)
  cp.name = "DetailsPanel"
  let visBtn = newButton(cp, "Shown", 10, 40, 80, 24)
  visBtn.name = "VisBtn"
  let hidBtn = newButton(cp, "Hidden", 10, 72, 80, 24)
  hidBtn.name = "HidBtn"
  hidBtn.visible = false
  let overlapBtn = newButton(cp, "Overlap", 10, 8, 80, 20)
  overlapBtn.name = "OverlapBtn"
  cp.expanded = false
  doAssert cp.height == cp.headerHeight
  doAssert cp.expandedHeight == 220'f32
  doAssert visBtn.visible and not hidBtn.visible
  doAssert cp.viewportRect().isEmpty
  doAssert cp.controlAtPoint(pointF(20, 14)) == nil
  cp.expanded = true
  doAssert cp.height == 220'f32
  doAssert visBtn.visible and not hidBtn.visible
  cp.expanded = false
  doAssert visBtn.visible and not hidBtn.visible

  let savedCp = formToNfm(f)
  let loadedCp = loadNfm(savedCp)
  defer: loadedCp.free()
  let cp2 = CollapsiblePanel(loadedCp.findComponent("DetailsPanel"))
  doAssert cp2 != nil and not cp2.expanded
  let vis2 = Button(cp2.findComponent("VisBtn"))
  let hid2 = Button(cp2.findComponent("HidBtn"))
  doAssert vis2 != nil and hid2 != nil
  doAssert cp2.height == cp2.headerHeight
  doAssert not vis2.isVisible and not vis2.canFocus()
  doAssert cp2.expandedHeight == 220'f32
  doAssert vis2.visible and not hid2.visible
  cp2.expanded = true
  doAssert vis2.isVisible and vis2.canFocus()
  doAssert cp2.height == 220'f32
  doAssert vis2.visible and not hid2.visible

  # NIF with two expanded sections under allowMultiple=false enforces exclusivity on load
  const twoExpandedNif = """
(form :Form1 Form
  (width 400.0)
  (height 400.0)
  (object :AccLoad Accordion
    (allowMultiple (false))
    (object :SecA CollapsiblePanel
      (align alTop)
      (expanded (true)))
    (object :SecB CollapsiblePanel
      (align alTop)
      (expanded (true)))))
"""
  let loadedAcc = loadNfm(twoExpandedNif)
  defer: loadedAcc.free()
  let accLoad = Accordion(loadedAcc.findComponent("AccLoad"))
  doAssert accLoad != nil
  let secA = CollapsiblePanel(accLoad.findComponent("SecA"))
  let secB = CollapsiblePanel(accLoad.findComponent("SecB"))
  doAssert secA != nil and secB != nil
  doAssert (if secA.expanded: 1 else: 0) + (if secB.expanded: 1 else: 0) == 1

block calendarWeeksAndDefaultButton:
  let f = newForm(width = 400, height = 300)
  let cal = newCalendarView(f, 2024, 2, 27, 10, 10)
  proc press(c: CalendarView, k: Key) =
    var key = k
    c.doKeyDown(key, {})
    doAssert key == Key(0)
  cal.press(keyDown)
  doAssert cal.dateIso == "2024-03-05"
  cal.press(keyUp)
  doAssert cal.dateIso == "2024-02-27"
  cal.setDate(1, 1, 3)
  cal.press(keyUp)
  doAssert cal.dateIso == "0001-01-01"
  doAssert addDays(2023, 12, 31, 366) == (2024, 12, 31)

  # Enter commits the text and still presses the default button
  let de = newDateEdit(f, "2026-01-01", 10, 230)
  let fs = newFloatSpinEdit(f, 1'f32, 170, 230)
  let ok = newButton(f, "OK", 300, 230)
  ok.isDefault = true
  var hits = 0
  ok.onClick = proc(s: Control) = inc hits
  f.show()
  proc enter() =
    Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: keyEnter))
  de.setFocus()
  doAssert f.activeControl == de.edit
  de.edit.text = "2026-02-03"
  enter()
  doAssert de.dateIso == "2026-02-03" and hits == 1
  fs.setFocus()
  fs.edit.text = "2.5"
  enter()
  doAssert fs.value == 2.5'f32 and hits == 2
  f.freeWindow()

block busyAnimation:
  var lastTag = 0
  let savedStart = startTimerImpl
  startTimerImpl = proc(intervalMs: uint32, tag: int): uint32 =
    lastTag = tag
    1'u32
  defer: startTimerImpl = savedStart
  let f = newForm(width = 300, height = 100)
  let p = newPanel(f, "", 0, 0, 200, 60)
  let b = newBusyIndicator(p, "Working", active = true, 0, 0, 140, 28)
  doAssert not b.isAnimating
  f.show()
  doAssert b.isAnimating and lastTag != 0
  let p0 = b.phase
  doAssert dispatchTimer(lastTag)
  doAssert b.phase == (p0 + 1) mod 8
  # hiding parent stops timer
  p.visible = false
  doAssert not b.isAnimating
  p.visible = true
  doAssert b.isAnimating
  # hiding control stops timer
  b.visible = false
  doAssert not b.isAnimating
  b.visible = true
  doAssert b.isAnimating
  # deactivating stops timer
  b.active = false
  doAssert not b.isAnimating
  b.active = true
  doAssert b.isAnimating
  # design mode keeps it still
  b.prepareForDesign()
  doAssert not b.isAnimating
  # freeing stops timer and releases registry entry
  let b2 = newBusyIndicator(p, "Two", active = true, 0, 30, 140, 28)
  doAssert b2.isAnimating
  let t2 = lastTag
  f.freeWindow()
  doAssert not b2.isAnimating
  doAssert not dispatchTimer(t2)

block toastAutoDismiss:
  var lastTag = 0
  var lastInterval = 0'u32
  var startCount = 0
  let savedStart = startTimerImpl
  startTimerImpl = proc(intervalMs: uint32, tag: int): uint32 =
    inc startCount
    lastInterval = intervalMs
    lastTag = tag
    1'u32
  defer: startTimerImpl = savedStart
  let f = newForm(width = 300, height = 100)
  let t = newToast(f, "Initial", tkInfo, 0, 0, 200, 36)
  var dismissed = 0
  t.onDismiss = proc(s: Control) = inc dismissed
  t.visible = false
  f.show()
  # default duration = 0: no timer
  t.show("Sticky", tkInfo)
  doAssert not t.isCountdownRunning and startCount == 0
  # duration > 0: starts countdown when shown
  t.duration = 500
  doAssert t.isCountdownRunning and lastInterval == 500'u32
  let c1 = startCount
  # changing message restarts countdown
  t.message = "Updated"
  doAssert startCount == c1 + 1 and t.isCountdownRunning
  # changing duration restarts countdown
  t.duration = 800
  doAssert startCount == c1 + 2 and lastInterval == 800'u32
  # hovering pauses, leaving resumes
  t.doMouseEnter()
  doAssert not t.isCountdownRunning
  t.doMouseLeave()
  doAssert t.isCountdownRunning
  # timer expiry dismisses once
  let fireTag = lastTag
  doAssert dispatchTimer(fireTag)
  doAssert not t.visible and dismissed == 1 and not t.isCountdownRunning
  # showing again restarts countdown
  let c2 = startCount
  t.show("Again", tkSuccess)
  doAssert startCount == c2 + 1 and t.isCountdownRunning
  # hidden while hovered, then shown again: it counts down
  t.doMouseEnter()
  t.visible = false
  t.show("Once more", tkInfo)
  doAssert t.isCountdownRunning
  # design mode disables countdown
  Component(t).prepareForDesign()
  doAssert not t.isCountdownRunning
  # freeing clears timer
  let t2 = newToast(f, "Two", tkInfo, 0, 40, 200, 36)
  t2.duration = 400
  doAssert t2.isCountdownRunning
  let tag2 = lastTag
  f.freeWindow()
  doAssert not t2.isCountdownRunning and not dispatchTimer(tag2)

block toastText:
  let f = newForm(width = 300, height = 100)
  let t = newToast(f, "a message that is much too long for the toast it is shown in", tkInfo,
                   0, 0, 150, 40)
  doAssert t.messageRect.right <= t.closeRect.x and t.closeRect.right == 150
  doAssert t.messageRect.h == 40
  t.dismissible = false
  doAssert t.closeRect.isEmpty and t.messageRect.right < 150
  t.doMouseDown(mbLeft, {}, 145, 20)
  doAssert t.visible
  t.dismissible = true
  f.show()
  Application.processMessages()
  t.doMouseDown(mbLeft, {}, 145, 20)
  doAssert not t.visible
  f.freeWindow()

block chartRange:
  let f = newForm(width = 300, height = 200)
  let ch = newSimpleChart(f, "", ckBar, 0, 0, 224, 134)      # the plot is 200 x 100
  ch.values = @[0.25'f32, 0.5'f32]
  doAssert abs(ch.pointRect(1).h - 100) < 0.01 and abs(ch.pointRect(0).h - 50) < 0.01
  # negative values hang from the base line
  ch.values = @[30'f32, -10'f32]
  let (a, b) = (ch.pointRect(0), ch.pointRect(1))
  doAssert abs(a.h - 75) < 0.01 and abs(b.h - 25) < 0.01 and abs(a.bottom - b.y) < 0.01
  for v in [@[-5'f32, -10'f32], @[0'f32, 0'f32], @[3e38'f32, -3e38'f32]]:
    ch.values = v
    for i in 0 .. 1:
      let r = ch.pointRect(i)
      doAssert r.y >= 9.9 and r.bottom <= 110.1
  let before = ch.values
  for bad in [NaN.float32, Inf.float32, -Inf.float32]:
    for how in 0 .. 1:
      var raised = false
      try:
        if how == 0: ch.values = @[1'f32, bad] else: ch.addPoint("x", bad)
      except ValueError: raised = true
      doAssert raised and ch.values == before and ch.labels.len == 0
  f.show()
  ch.chartKind = ckLine
  Application.processMessages()
  f.freeWindow()

block chartLine:
  # the picture must change half-way between two dots, where only a line is
  let f = newForm(width = 224, height = 134)
  let ch = newSimpleChart(f, "", ckLine, 0, 0, 224, 134)
  ch.barColor = rgb(255, 0, 0)
  ch.values = @[1'f32, 1'f32]
  f.show()
  let path = getTempDir() / "nimvcl_chart_line.bmp"
  doAssert f.screenshot(path, full = true)
  let bmp = readFile(path)
  removeFile path
  proc le(at, n: int): int =
    for i in countdown(n - 1, 0): result = result shl 8 or ord(bmp[at + i])
  let (data, w, h) = (le(10, 4), le(18, 4), int(cast[int32](le(22, 4))))
  let bytes = le(28, 2) div 8
  let stride = (w * bytes + 3) div 4 * 4
  let (a, b) = (ch.pointRect(0), ch.pointRect(1))
  let x = int((a.x + b.x + 6) / 2) * w div 224
  let y = int(a.y + 3) * abs(h) div 134
  let at = data + (if h > 0: h - 1 - y else: y) * stride + x * bytes
  # red on a white surface (the edge rows of the line are blended)
  doAssert ord(bmp[at + 2]) > 200 and ord(bmp[at]) < 200 and ord(bmp[at + 1]) < 200
  f.freeWindow()

block chartPie:
  let f = newForm(width = 320, height = 200)
  let ch = newSimpleChart(f, "", ckPie, 0, 0, 320, 200)
  ch.values = @[3'f32, 0, -2, 1]
  ch.labels = @["Three", "None", "Below", "One"]
  doAssert ch.pieAngles(0) == (-90'f32, 270'f32)
  doAssert ch.pieAngles(1).sweep == 0 and ch.pieAngles(2).sweep == 0
  doAssert abs(ch.pieAngles(3).start - 180) < 0.01 and abs(ch.pieAngles(3).sweep - 90) < 0.01
  doAssert ch.pieAngles(9).sweep == 0 and ch.pointRect(1).isEmpty
  let q = ch.pointRect(3)                          # the quarter at the top left
  doAssert abs(q.w - 90) < 0.5 and abs(q.h - 90) < 0.5 and abs(q.x - 12) < 0.5
  doAssert ch.colorOf(0) != ch.colorOf(3)
  ch.pointColors = @[rgb(200, 0, 0), Color(), Color(), rgb(0, 200, 0)]
  doAssert ch.pointColorLines == @["#c80000", "", "", "#00c800"]
  var raised = false
  try: ch.pointColorLines = @["#fff", "nonsense"]
  except ValueError: raised = true
  doAssert raised and ch.pointColors.len == 4
  f.show()
  let path = getTempDir() / "nimvcl_chart_pie.png"
  doAssert f.screenshot(path, full = true)
  let shot = loadImage(path)
  removeFile path
  let s = float32(shot.width) / 320
  proc at(x, y: float32): Color = shot.getPixel(int(x * s), int(y * s))
  doAssert at(60, 60) == rgb(0, 200, 0) and at(140, 140) == rgb(200, 0, 0)
  doAssert at(16, 14) == ch.theme.surface            # outside the circle
  for values in [@[], @[0'f32], @[-1'f32, -2], @[5'f32], @[3e38'f32, 3e38]]:
    ch.values = values
    doAssert f.screenshot(path, full = true)
  ch.values = newSeq[float32](500)
  ch.valueLines = block:
    var v: seq[string] = @[]
    for i in 1 .. 500: v.add $i
    v
  ch.setBounds(0, 0, 30, 12)
  doAssert f.screenshot(path, full = true)
  removeFile path
  f.freeWindow()

block collapsibleKeyboard:
  let f = newForm(width = 300, height = 300)
  let first = newButton(f, "First", 0, 200)
  let p = newCollapsiblePanel(f, "Details", true, 0, 0, 200, 120)
  let inner = newButton(p, "Inner", 10, 40)
  f.show()
  first.tabOrder = 0
  proc press(k: Key) =
    Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k))
  f.activeControl = first
  press(keyTab)
  doAssert f.activeControl == p
  press(keyTab)
  doAssert f.activeControl == inner
  p.setFocus()
  press(keySpace)
  doAssert not p.expanded and f.activeControl == p
  press(keyTab)
  doAssert f.activeControl == first              # the hidden body is passed over
  p.setFocus()
  press(keyEnter)
  doAssert p.expanded
  f.enabled = false
  p.doMouseDown(mbLeft, {}, 5, 5)
  doAssert p.expanded
  f.freeWindow()

block feedbackShapesAndCharts:
  let f = newForm(width = 500, height = 400)
  defer: f.free()
  let busy = newBusyIndicator(f, "Loading...", active = true, 10, 10)
  busy.name = "Busy1"
  doAssert busy.phase == 0
  busy.step()
  doAssert busy.phase == 1

  let toast = newToast(f, "", tkInfo, 10, 50)
  toast.name = "Toast1"
  var dismissed = 0
  toast.onDismiss = proc(s: Control) = inc dismissed
  toast.show("Saved!", tkSuccess)
  doAssert toast.visible and toast.message == "Saved!" and toast.kind == tkSuccess
  toast.dismiss()
  doAssert not toast.visible and dismissed == 1

  let sh = newShape(f, skCircle, 10, 100, 64, 64)
  sh.name = "Dot1"
  sh.fillColor = rgb(60, 130, 220)

  let ch = newSimpleChart(f, "Sales", ckBar, 100, 100, 240, 160)
  ch.name = "Chart1"
  ch.addPoint("Q1", 10'f32)
  ch.addPoint("Q2", 25'f32)
  doAssert ch.labels == @["Q1", "Q2"]
  doAssert ch.values == @[10'f32, 25'f32]
  # invalid/non-finite chart valueLines are rejected atomically
  var badChartVal = false
  try:
    ch.valueLines = @["12.5", "NaN"]
  except ValueError:
    badChartVal = true
  doAssert badChartVal and ch.values == @[10'f32, 25'f32]

  # NIF serialization round-trip
  let saved = formToNfm(f)
  doAssert "(object :Busy1 BusyIndicator" in saved
  doAssert "(object :Toast1 Toast" in saved
  doAssert "(object :Dot1 Shape" in saved
  doAssert "(object :Chart1 SimpleChart" in saved
  let loaded = loadNfm(saved)
  defer: loaded.free()
  doAssert Shape(loaded.findComponent("Dot1")).shape == skCircle
  let ch2 = SimpleChart(loaded.findComponent("Chart1"))
  doAssert ch2.title == "Sales"
  doAssert ch2.labels == @["Q1", "Q2"]
  doAssert ch2.values == @[10'f32, 25'f32]

block emptyDate:
  let f = newForm(width = 300, height = 100)
  defer: f.free()
  f.name = "Dates"
  let de = newDateEdit(f, "2026-05-14")
  de.name = "Due"
  var changes = 0
  de.onChange = proc(s: Control) = inc changes
  de.edit.text = ""
  de.commitText()
  de.clear()
  doAssert de.dateIso == "2026-05-14" and not de.isEmpty and changes == 0
  de.allowEmpty = true
  de.edit.text = " "
  de.commitText()
  doAssert de.isEmpty and de.dateIso == "" and de.edit.text == "" and changes == 1
  doAssert (de.year, de.month, de.day) == (0, 0, 0)
  de.edit.text = "nonsense"
  de.commitText()
  doAssert de.isEmpty and de.edit.text == "" and changes == 1
  let g = loadNfm(formToNfm(f))
  defer: g.free()
  doAssert DateEdit(g.findComponent("Due")).isEmpty
  de.stepDay(1)                          # from nothing: today
  doAssert not de.isEmpty and de.year >= 2026 and changes == 2
  de.clear()
  de.allowEmpty = false
  doAssert not de.isEmpty

type EditBaseValueLog = ref object of ValueLink
  seen: seq[string]

method valueChanged(l: EditBaseValueLog, c: Control, done: bool) =
  l.seen.add c.valueText & (if done: "!" else: "")

block editBaseValuesAndReplacedHandlers:
  let f = newForm(width = 400, height = 200)
  f.show()
  defer: f.freeWindow()
  let other = newEdit(f)

  # Replacing inner edit's onExit/onKeyDown/onChange must not break EditBase controls.
  let de = newDateEdit(f, "2026-03-10")
  de.edit.onExit = proc(s: Control) = discard
  de.edit.onKeyDown = proc(s: Control, k: var Key, sh: ShiftState) = discard
  let deLog = EditBaseValueLog()
  de.addValueLink(deLog)
  de.setFocus()
  de.edit.text = "2026-04-15"
  other.setFocus()
  doAssert de.dateIso == "2026-04-15"
  doAssert deLog.seen.len >= 1 and deLog.seen[^1] == "2026-04-15!"
  var k = keyUp
  de.edit.doKeyDown(k, {})
  doAssert k == Key(0) and de.dateIso == "2026-04-16"

  let fs = newFloatSpinEdit(f, 1.5)
  fs.edit.onExit = proc(s: Control) = discard
  fs.edit.onKeyDown = proc(s: Control, k: var Key, sh: ShiftState) = discard
  let fsLog = EditBaseValueLog()
  fs.addValueLink(fsLog)
  fs.setFocus()
  fs.edit.text = "3.25"
  other.setFocus()
  doAssert fs.value == 3.25
  doAssert fsLog.seen.len >= 1 and fsLog.seen[^1] == "3.25!"
  k = keyUp
  fs.edit.doKeyDown(k, {})
  doAssert k == Key(0) and abs(fs.value - 3.35) < 0.001

  let sp = newSpinEdit(f, 5)
  let spLog = EditBaseValueLog()
  sp.addValueLink(spLog)
  doAssert sp.hasValue and sp.valueText == "5"
  doAssert sp.setValueText("12") and sp.value == 12
  doAssert not sp.setValueText("abc") and sp.value == 12
  doAssert spLog.seen.len >= 1 and spLog.seen[^1] == "12!"

  let fe = newFileNameEdit(f, "")
  var feChanges = 0
  fe.onChange = proc(s: Control) = inc feChanges
  fe.edit.onChange = proc(s: Control) = discard
  let feLog = EditBaseValueLog()
  fe.addValueLink(feLog)
  doAssert fe.hasValue and fe.setValueText("/tmp/a.txt") and fe.valueText == "/tmp/a.txt"
  doAssert feChanges == 1 and feLog.seen[^1] == "/tmp/a.txt!"

  let dr = newDirectoryEdit(f, "")
  var drChanges = 0
  dr.onChange = proc(s: Control) = inc drChanges
  dr.edit.onChange = proc(s: Control) = discard
  let drLog = EditBaseValueLog()
  dr.addValueLink(drLog)
  doAssert dr.hasValue and dr.setValueText("/tmp") and dr.valueText == "/tmp"
  doAssert drChanges == 1 and drLog.seen[^1] == "/tmp!"

  let cal = newCalendarView(f, 2026, 5, 1)
  let calLog = EditBaseValueLog()
  cal.addValueLink(calLog)
  doAssert cal.hasValue and cal.valueText == "2026-05-01"
  doAssert cal.setValueText("2026-06-07") and cal.dateIso == "2026-06-07"
  doAssert not cal.setValueText("nope") and cal.dateIso == "2026-06-07"
  doAssert calLog.seen[^1] == "2026-06-07!"

block calendarRangeAndPaging:
  dateSettings = englishDateSettings()
  defer: resetDateSettings()
  let f = newForm(width = 300, height = 260)
  defer: f.free()
  let cal = newCalendarView(f, 2026, 5, 15, 10, 10, 240, 210)
  cal.firstDayOfWeek = fdMonday
  doAssert cal.firstDayOfWeek == fdMonday
  cal.minDate = "2026-05-10"
  cal.maxDate = "2026-05-20"
  # Setting min past max moves max along (like SpinEdit).
  cal.minDate = "2026-06-01"
  doAssert cal.maxDate == "2026-06-01" and cal.dateIso == "2026-06-01"
  # Reset to a wider range.
  cal.minDate = "2026-04-01"
  cal.maxDate = "2026-07-31"
  cal.setDate(2026, 5, 15)
  # Setting max below min moves min along.
  cal.maxDate = "2026-03-10"
  doAssert cal.minDate == "2026-03-10" and cal.dateIso == "2026-03-10"
  cal.minDate = ""
  cal.maxDate = ""
  cal.setDate(2026, 5, 15)

  var picks = 0
  cal.onPick = proc(s: Control) = inc picks
  var k = keyPageDown
  cal.doKeyDown(k, {})
  doAssert k == Key(0) and cal.dateIso == "2026-06-15"
  k = keyPageUp
  cal.doKeyDown(k, {})
  doAssert k == Key(0) and cal.dateIso == "2026-05-15"
  k = keyPageDown
  cal.doKeyDown(k, {ssCtrl})
  doAssert k == Key(0) and cal.dateIso == "2027-05-15"
  k = keyPageUp
  cal.doKeyDown(k, {ssCtrl})
  doAssert k == Key(0) and cal.dateIso == "2026-05-15"
  k = keyHome
  cal.doKeyDown(k, {})
  doAssert k == Key(0) and cal.dateIso == "2026-05-01"
  k = keyEnd
  cal.doKeyDown(k, {})
  doAssert k == Key(0) and cal.dateIso == "2026-05-31"
  k = keyEnter
  cal.doKeyDown(k, {})
  doAssert k == Key(0) and picks == 1
  # Outside range stays clamped on paging.
  cal.minDate = "2026-05-10"
  cal.maxDate = "2026-05-20"
  cal.setDate(2026, 5, 15)
  cal.nextMonth()
  doAssert cal.dateIso == "2026-05-20"
  cal.prevMonth()
  doAssert cal.dateIso == "2026-05-10"
  # Hover and leave do not crash.
  cal.doMouseMove({}, 120, 100)
  cal.doMouseLeave()

block dateEditDropDownAndFormat:
  var custom = englishDateSettings()
  custom.shortDateFormat = "dd.mm.yyyy"
  dateSettings = custom
  defer: resetDateSettings()
  let f = newForm(width = 400, height = 360)
  f.show()
  defer: f.freeWindow()
  let de = newDateEdit(f, "2026-05-14", 10, 10, 160, 28)
  de.name = "DropDate"
  var drops, closes, changes = 0
  de.onDropDown = proc(s: Control) = inc drops
  de.onCloseUp = proc(s: Control) = inc closes
  de.onChange = proc(s: Control) = inc changes

  # Default format is ISO.
  doAssert de.edit.text == "2026-05-14" and de.dateIso == "2026-05-14"
  # Empty format uses dateSettings.shortDateFormat while dateIso/valueText stay ISO.
  de.dateFormat = ""
  doAssert de.edit.text == "14.05.2026" and de.dateIso == "2026-05-14" and de.valueText == "2026-05-14"
  # Typing lenient date parses and clamps to minDate/maxDate.
  de.minDate = "2026-05-10"
  de.maxDate = "2026-05-20"
  de.edit.text = "25.05.2026"
  de.commitText()
  doAssert de.dateIso == "2026-05-20" and de.edit.text == "20.05.2026"
  de.edit.text = "1.5.2026"
  de.commitText()
  doAssert de.dateIso == "2026-05-10" and de.edit.text == "10.05.2026"
  # Reset range and open popup with Alt+Down.
  de.minDate = ""
  de.maxDate = ""
  de.dateIso = "2026-05-14"
  var k = keyDown
  de.edit.doKeyDown(k, {ssAlt})
  doAssert k == Key(0) and de.droppedDown and de.calendar != nil and drops == 1
  doAssert de.calendar.dateIso == "2026-05-14"
  # Moving in popup does not commit yet; header arrow paging does not close.
  let cal = de.calendar
  k = keyRight
  cal.doKeyDown(k, {})
  doAssert de.droppedDown and de.dateIso == "2026-05-14" and cal.dateIso == "2026-05-15"
  cal.doMouseDown(mbLeft, {}, cal.width - 10, 10)
  doAssert de.droppedDown and cal.dateIso == "2026-06-15"
  # Enter picks and closes.
  k = keyEnter
  cal.doKeyDown(k, {})
  doAssert not de.droppedDown and de.calendar == nil and closes == 1
  doAssert de.dateIso == "2026-06-15"
  # F4 opens and closes without changing date.
  k = keyF4
  de.edit.doKeyDown(k, {})
  doAssert de.droppedDown and drops == 2
  de.calendar.nextMonth()
  de.closeUp()
  doAssert not de.droppedDown and closes == 2 and de.dateIso == "2026-06-15"
  # Hiding or disabling closes the popup.
  de.dropDown()
  doAssert de.droppedDown
  de.enabled = false
  doAssert not de.droppedDown
  de.enabled = true
  de.dropDown()
  doAssert de.droppedDown
  de.visible = false
  doAssert not de.droppedDown
  de.visible = true
  # Round-trip keeps ISO date and format.
  de.dateFormat = "dd.mm.yyyy"
  de.minDate = "2026-01-01"
  de.maxDate = "2026-12-31"
  let saved = formToNfm(f)
  let loaded = loadNfm(saved)
  defer: loaded.free()
  let de2 = DateEdit(loaded.findComponent("DropDate"))
  doAssert de2 != nil and de2.dateIso == "2026-06-15" and de2.dateFormat == "dd.mm.yyyy"
  doAssert de2.minDate == "2026-01-01" and de2.maxDate == "2026-12-31"
  # Empty date with allowEmpty stays empty after commitText.
  de.allowEmpty = true
  de.edit.text = ""
  de.commitText()
  doAssert de.isEmpty and de.dateIso == "" and de.valueText == ""

block timeEditBehaviour:
  let eng = englishDateSettings()
  dateSettings = eng
  defer: resetDateSettings()
  let f = newForm(width = 360, height = 160)
  f.show()
  defer: f.freeWindow()
  let te = newTimeEdit(f, "09:30", 10, 10, 130, 28)
  te.name = "StartTime"
  let log = EditBaseValueLog()
  te.addValueLink(log)
  var changes = 0
  te.onChange = proc(s: Control) = inc changes

  doAssert te.hasValue and te.timeIso == "09:30" and te.valueText == "09:30"
  doAssert (te.hour, te.minute, te.second) == (9, 30, 0)
  # Lenient parsing via edit text + commitText.
  for (raw, expected) in [("9", "09:00"), ("930", "09:30"), ("9.45", "09:45"), ("9:30 pm", "21:30")]:
    te.edit.text = raw
    te.commitText()
    doAssert te.timeIso == expected
  # Stepping hour wraps within day without range.
  te.timeIso = "23:15"
  te.edit.caretPos = 1
  var k = keyUp
  te.edit.doKeyDown(k, {})
  doAssert k == Key(0) and te.timeIso == "00:15"
  doAssert te.edit.selStart == 0 and te.edit.selLength == 2
  # Stepping minute wraps within day.
  te.edit.caretPos = 4
  k = keyDown
  te.edit.doKeyDown(k, {})
  doAssert k == Key(0) and te.timeIso == "00:14"
  doAssert te.edit.selStart == 3 and te.edit.selLength == 2
  # showSeconds.
  te.showSeconds = true
  te.timeIso = "08:05:59"
  te.edit.caretPos = 7
  k = keyUp
  te.edit.doKeyDown(k, {})
  doAssert te.timeIso == "08:06:00"
  # 12-hour format and AM/PM stepping.
  te.showSeconds = false
  te.timeFormat = "hh:nn am/pm"
  te.timeIso = "09:15"
  doAssert te.edit.text == "09:15 AM" and te.timeIso == "09:15"
  te.edit.caretPos = te.edit.text.len
  k = keyUp
  te.edit.doKeyDown(k, {})
  doAssert te.timeIso == "21:15" and te.edit.text == "09:15 PM"
  # Range clamping.
  te.timeFormat = "hh:nn"
  te.minTime = "08:00"
  te.maxTime = "18:00"
  te.timeIso = "22:00"
  doAssert te.timeIso == "18:00"
  te.timeIso = "06:00"
  doAssert te.timeIso == "08:00"
  # allowEmpty.
  te.minTime = ""
  te.maxTime = ""
  te.allowEmpty = true
  te.edit.text = ""
  te.commitText()
  doAssert te.isEmpty and te.timeIso == "" and te.valueText == ""
  # Value link notified.
  doAssert log.seen.len > 0 and changes > 0
  # Round-trip.
  te.allowEmpty = false
  te.timeIso = "14:25"
  let saved = formToNfm(f)
  let loaded = loadNfm(saved)
  defer: loaded.free()
  let te2 = TimeEdit(loaded.findComponent("StartTime"))
  doAssert te2 != nil and te2.timeIso == "14:25"

block largeDateAndTimeSteps:
  let f = newForm()
  defer: f.free()
  let de = newDateEdit(f, "2026-01-01", 0, 0)
  de.stepValue(-1, low(int))
  doAssert de.dateIso == "9999-12-31"
  de.stepValue(-2, high(int))
  doAssert de.dateIso == "0001-01-01"
  let te = newTimeEdit(f, "09:30", 0, 40)
  te.edit.caretPos = 0
  te.stepTime(2, high(int))
  doAssert te.hour == (9 + 2 * (high(int) mod 24)) mod 24
  te.maxTime = "18:00"
  te.stepTime(-1, low(int))
  doAssert te.timeIso == "18:00"

block dateAndTimeKeepWhatTheFormatHides:
  dateSettings = englishDateSettings()
  defer: resetDateSettings()
  let f = newForm(width = 400, height = 300)
  f.show()
  defer: f.freeWindow()
  let de = newDateEdit(f, "1950-03-04", 10, 10, 160, 28)
  de.dateFormat = "mm/dd/yy"
  de.edit.setFocus()
  de.commitText()                          # 50 alone would mean 2050
  doAssert de.dateIso == "1950-03-04" and de.edit.text == "03/04/50"
  let te = newTimeEdit(f, "09:30:45", 10, 60, 130, 28)
  doAssert te.edit.text == "09:30" and te.timeIso == "09:30:45"
  te.edit.setFocus()
  te.commitText()
  doAssert te.second == 45
  # AM and PM swap within a range, too
  te.timeFormat = "hh:nn am/pm"
  te.minTime = "01:00"
  te.maxTime = "20:00"
  te.timeIso = "14:00"
  te.edit.caretPos = te.edit.text.len
  te.stepTime(1)
  doAssert te.timeIso == "02:00", te.timeIso
  te.stepTime(1)
  doAssert te.timeIso == "14:00", te.timeIso
  # a read-only edit neither steps nor opens
  de.edit.readOnly = true
  de.edit.setFocus()
  var k = keyUp
  de.edit.doKeyDown(k, {})
  de.dropDown()
  doAssert de.dateIso == "1950-03-04" and not de.droppedDown

block calendarPicksOnRelease:
  let f = newForm(width = 300, height = 260)
  defer: f.free()
  let cal = newCalendarView(f, 2026, 5, 15, 10, 10, 240, 210)
  cal.firstDayOfWeek = fdMonday            # 1 May 2026 is a Friday
  var k = keyEnter
  cal.doKeyDown(k, {})
  doAssert k == keyEnter                   # nothing to pick: left to a default button
  var picks = 0
  cal.onPick = proc(s: Control) = inc picks
  let cw = (240'f32 - 8) / 7
  let x = 4 + cw * 4.5'f32
  cal.doMouseDown(mbLeft, {}, x, 55)
  doAssert cal.day == 1 and picks == 0
  cal.doMouseUp(mbLeft, {}, x, 55)
  doAssert picks == 1
  cal.doMouseDown(mbLeft, {}, x, 55)
  cal.captureLost()
  cal.doMouseUp(mbLeft, {}, x, 55)
  doAssert picks == 1

block pathPasteKeepsOneLine:
  let f = newForm(width = 300, height = 100)
  defer: f.free()
  let fe = newFileNameEdit(f, "")
  fe.edit.pasteText("/tmp/a\n")
  doAssert '\n' notin fe.edit.text
  let sp = newSpinEdit(f, 5)
  doAssert not sp.setValueText("99999999999999999999") and sp.value == 5
