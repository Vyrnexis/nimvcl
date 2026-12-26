## Showcase page 11: data entry: the new edits, cell editors and data binding.

import std/strutils
import nimvcl
import ./showcase_common

type
  Plan = enum planFree = "Free", planTeam = "Team", planPro = "Pro"
  Customer = object
    name, email, phone, country, since: string
    plan: Plan
    seats: range[1 .. 500]
    active: bool

const
  Countries = ["Argentina", "Australia", "Austria", "Belgium", "Brazil", "Canada", "Chile",
               "Czechia", "Denmark", "Egypt", "Finland", "France", "Germany", "Greece",
               "Iceland", "India", "Ireland", "Italy", "Japan", "Kenya", "Malaysia", "Mexico",
               "Netherlands", "New Zealand", "Norway", "Poland", "Portugal", "Singapore",
               "Spain", "Sweden", "Switzerland", "Türkiye", "United Kingdom", "United States"]
  CountryCodes = ["DE", "FR", "JP", "MY", "GB", "US"]
  CountryNames = ["Germany", "France", "Japan", "Malaysia", "United Kingdom", "United States"]

proc field(ctx: Showcase, parent: Container, caption: string, x, y: float32) =
  discard ctx.mutedLabel(parent, caption, x, y)

proc buildEdits(ctx: Showcase, host: Container) =
  let a = card(host, "Type", 10, 10, 385, 430)
  ctx.field(a, "Suggestions while typing (try \"a\", then Down and Enter)", 16, 30)
  let country = newEdit(a, "", 16, 52, 350, 30)
  country.placeholder = "Country"
  country.suggestions = @Countries
  country.suggestMode = smContains
  country.onSuggestionPicked = proc(sender: Edit, index: int, text: string) =
    ctx.say "Picked " & text

  ctx.field(a, "Search box: searches after a short pause", 16, 94)
  let search = newSearchEdit(a, "Search countries", 16, 116, 350, 30)
  let found = ctx.mutedLabel(a, "", 16, 150)
  proc look(s: Control) =
    let q = search.text.toLowerAscii
    var names: seq[string]
    for c in Countries:
      if q in c.toLowerAscii: names.add c
    found.caption = $names.len & " found" &
      (if names.len in 1 .. 4: ": " & names.join(", ") else: "")
  search.onSearch = look
  look(nil)

  ctx.field(a, "Masks: phone, date and a licence key", 16, 182)
  discard newMaskEdit(a, "(000) 000-0000;1;_", 16, 204, 130, 30)
  discard newMaskEdit(a, "00/00/0000;1;_", 156, 204, 100, 30)
  discard newMaskEdit(a, ">AAAA-AAAA;1;_", 266, 204, 100, 30)

  ctx.field(a, "Shortcut: press a combination, such as Ctrl+D", 16, 248)
  let keys = newShortcutEdit(a, noShortcut, 16, 270, 200, 30)
  keys.onChange = proc(s: Control) = ctx.say "Shortcut: " & keys.valueText

  ctx.field(a, "Checked fields: leave them, or press the button", 16, 314)
  let email = newEdit(a, "", 16, 336, 170, 30)
  email.placeholder = "Email, required"
  let code = newEdit(a, "", 196, 336, 170, 30)
  code.placeholder = "Code, like AB-123"
  let v1 = newValidator(a, email)
  v1.required = true
  v1.kind = vkEmail
  let v2 = newValidator(a, code)
  v2.kind = vkPattern
  v2.pattern = "[A-Z]{2}-[0-9]{3}"
  v2.message = "Two capitals, a dash and three digits"
  let check = newButton(a, "Check all", 16, 380, 110, 32)
  check.onClick = proc(s: Control) =
    ctx.say(if validateAll(a): "All fields are fine" else: "Correct the red fields")

  let b = card(host, "Pick", 409, 10, 385, 430, {akLeft, akTop, akRight})
  ctx.field(b, "Date: the button, Alt+Down or F4 opens a calendar", 16, 30)
  let date = newDateEdit(b, "2026-12-25", 16, 52, 160, 30)
  date.dateFormat = ""                   # as the system writes it
  date.allowEmpty = true
  let time = newTimeEdit(b, "09:30", 190, 52, 110, 30)
  time.hint = "Up and Down step the part with the caret. 930 or 9:30 pm work too."
  ctx.field(b, "Calendar: Page Up and Page Down change the month", 16, 94)
  let cal = newCalendarView(b, 2026, 12, 25, 16, 116, 250, 200)
  cal.onPick = proc(s: Control) =
    date.dateIso = cal.dateIso
    ctx.say "Date " & cal.dateIso
  let range = newLabel(b, "", 16, 330)
  let rs = newRangeSlider(b, 16, 356, 350, 34)
  rs.minGap = 5
  proc showRange(s: Control) =
    range.caption = "Price from " & $rs.lowValue & " to " & $rs.highValue
  rs.onChange = showRange
  rs.setRange(20, 80)
  showRange(nil)

proc buildGrids(ctx: Showcase, host: Container) =
  let a = card(host, "Cell editors", 10, 10, 470, 430)
  let g = newStringGrid(a, 14, 30, 442, 350)
  g.fixedCols = 0
  g.colCount = 4
  g.rowCount = 6
  g.rows[0] = ["Task", "Priority", "Done", "File"]
  g.rows[1] = ["Write the text", "High", "true", "intro.md"]
  g.rows[2] = ["Draw the icons", "Normal", "false", "icons.svg"]
  g.rows[3] = ["Record a video", "Low", "false", ""]
  g.setColWidth(0, 150)
  g.setColWidth(1, 100)
  g.setColWidth(2, 60)
  g.setColWidth(3, 118)
  g.col = 0
  g.colEditors[1] = gekList
  g.colPickLists[1] = ["Low", "Normal", "High"]
  g.colEditors[2] = gekCheckBox
  g.colEditors[3] = gekButton
  g.onEditButtonClick = proc(sender: Control, col, row: int) =
    g.cells[col, row] = "file" & $row & ".txt"
    ctx.say "The button of row " & $row
  g.onValidateCell = proc(sender: Control, col, row: int, value: var string, accept: var bool) =
    if col == 0:
      value = value.strip()
      if value.len == 0:
        accept = false
        ctx.say "A task needs a name"
  discard ctx.mutedLabel(a, "Double-click, F2 or type to edit. An empty task name is refused.", 14, 392)

  let b = card(host, "ValueListEditor", 494, 10, 300, 430, {akLeft, akTop, akRight})
  let v = newValueListEditor(b, 14, 30, 272, 350)
  v.anchors = {akLeft, akTop, akRight}
  v.strings = @["Title=Report", "Paper=A4", "Copies=1", "Duplex=true"]
  v.itemPickLists["Paper"] = @["A4", "A5", "Letter"]
  v.itemEditors["Paper"] = gekList
  v.itemEditors["Duplex"] = gekCheckBox

proc buildBinding(ctx: Showcase, host: Container) =
  let list = newDataList(@[
    Customer(name: "Ada Lovelace", email: "ada@example.com", phone: "(555) 010-1815",
             country: "GB", since: "2024-12-10", plan: planPro, seats: 12, active: true),
    Customer(name: "Alan Turing", email: "alan@example.com", phone: "(555) 010-1912",
             country: "GB", since: "2025-06-23", plan: planTeam, seats: 5, active: true),
    Customer(name: "Grace Hopper", email: "grace@example.com", phone: "(555) 010-1906",
             country: "US", since: "2023-12-09", plan: planFree, seats: 1),
    Customer(name: "Yukihiro Matsumoto", email: "matz@example.com", phone: "(555) 010-1965",
             country: "JP", since: "2025-04-14", plan: planTeam, seats: 40, active: true)])
  let source = newDataSource(host)

  let a = card(host, "One list of objects: the grid and the fields follow each other",
               10, 10, 784, 200, {akLeft, akTop, akRight})
  let g = newStringGrid(a, 14, 30, 758, 156)
  g.anchors = {akLeft, akTop, akRight}
  g.fixedCols = 0
  g.dataFields = @["name", "country", "plan", "seats", "active", "since"]
  g.dataSource = source
  g.colEditors[2] = gekList
  g.colPickLists[2] = ["Free", "Team", "Pro"]
  g.setColWidth(0, 200)
  g.setColWidth(1, 80)
  g.setColWidth(5, 110)

  let b = card(host, "The current row", 10, 222, 784, 218, {akLeft, akTop, akRight})
  proc bindTo(c: Control, name: string) =
    c.dataSource = source
    c.dataField = name
  ctx.field(b, "Name", 16, 28)
  newEdit(b, "", 16, 48, 230, 30).bindTo("name")
  ctx.field(b, "Email", 260, 28)
  newEdit(b, "", 260, 48, 230, 30).bindTo("email")
  ctx.field(b, "Phone", 504, 28)
  newMaskEdit(b, "(000) 000-0000;1;_", 504, 48, 140, 30).bindTo("phone")
  ctx.field(b, "Country (stores the code)", 16, 86)
  let country = newComboBox(b, csDropDownList, 16, 106, 230, 30)
  country.items = CountryNames
  country.itemValues = @CountryCodes
  country.bindTo("country")
  ctx.field(b, "Plan", 260, 86)
  let plan = newComboBox(b, csDropDownList, 260, 106, 110, 30)
  plan.items = ["Free", "Team", "Pro"]
  plan.bindTo("plan")
  ctx.field(b, "Seats (1 to 500)", 380, 86)
  let seats = newSpinEdit(b, 0, 380, 106, 110, 30)
  seats.maxValue = 999                   # more than the object takes: shows a refusal
  seats.bindTo("seats")
  ctx.field(b, "Customer since", 504, 86)
  newDateEdit(b, "2026-01-01", 504, 106, 140, 30).bindTo("since")
  newCheckBox(b, "Active", false, 660, 110).bindTo("active")

  proc button(caption: string, x, w: float32, run: proc()) =
    let n = newButton(b, caption, x, 160, w, 32)
    n.onClick = proc(s: Control) = run()
  button("First", 16, 70, proc() = source.first())
  button("Prior", 92, 70, proc() = source.prior())
  button("Next", 168, 70, proc() = source.next())
  button("Last", 244, 70, proc() = source.last())
  button("Add", 330, 80, proc() = source.append())
  button("Delete", 416, 80, proc() = source.delete())
  let place = ctx.mutedLabel(b, "", 512, 168)
  let show = proc(s: DataSource) =
    place.caption = if s.isEmpty: "No rows" else: "Row " & $(s.index + 1) & " of " & $s.count
  source.onIndexChange = show
  source.onDataChange = show
  source.onValidate = proc(s: DataSource, field: string, value: var string, message: var string) =
    if field == "name" and value.strip().len == 0: message = "A customer needs a name"
  source.data = list
  g.col = 0

proc buildDataEntry*(ctx: Showcase, body: Container) =
  let pages = newPageControl(body)
  pages.align = alClient
  ctx.entryPages = pages
  let edits = newTabSheet(pages, "&Fields")
  let grids = newTabSheet(pages, "&Grids")
  let binding = newTabSheet(pages, "&Data binding")
  buildEdits(ctx, edits)
  buildGrids(ctx, grids)
  buildBinding(ctx, binding)
