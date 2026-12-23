import std/[assertions, strutils]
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

block collapsibleAndAccordion:
  let f = newForm(width = 400, height = 400)
  defer: f.free()
  let acc = newAccordion(f, 10, 10, 260, 300)
  acc.name = "Acc1"
  let s1 = acc.addSection("General", expanded = true)
  let s2 = acc.addSection("Advanced", expanded = false)
  doAssert s1.expanded and not s2.expanded
  s2.toggle()
  doAssert s2.expanded and not s1.expanded
  acc.allowMultiple = true
  s1.toggle()
  doAssert s1.expanded and s2.expanded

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

  # NIF serialization round-trip
  let saved = formToNfm(f)
  doAssert "(object :Busy1 BusyIndicator" in saved
  doAssert "(object :Toast1 Toast" in saved
  doAssert "(object :Dot1 Shape" in saved
  doAssert "(object :Chart1 SimpleChart" in saved
  let loaded = loadNfm(saved)
  defer: loaded.free()
  doAssert Shape(loaded.findComponent("Dot1")).shape == skCircle
  doAssert SimpleChart(loaded.findComponent("Chart1")).title == "Sales"
