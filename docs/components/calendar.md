# CalendarView and DateEdit

Month-grid calendar and ISO date input (`nimvcl/controls/calendar`) using
`YYYY-MM-DD` strings with leap-year validation and keyboard navigation.

In the NimRAD Tool Palette, both live under **Additional**.

## Quick example

```nim
let cal = newCalendarView(form, 2026, 5, 14, 12, 12, 240, 210)
let de = newDateEdit(form, "2026-05-14", 264, 12, 150, 28)

cal.onChange = proc(s: Control) =
  de.dateIso = CalendarView(s).dateIso

de.onChange = proc(s: Control) =
  cal.dateIso = DateEdit(s).dateIso
  echo "date: ", DateEdit(s).dateIso
```

## CalendarView

Inherits `Control`. Displays a clickable month grid with `<` / `>` month
buttons and keyboard navigation (`Left`/`Right` by day across months,
`Up`/`Down` by week). Dates are clamped to years `1..9999`.

| Persisted property | Type | Description |
|---|---|---|
| `year` | `int` | Selected year (`1..9999`, default `2026`) |
| `month` | `int` | Selected month (`1..12`, default `1`) |
| `day` | `int` | Selected day (clamped to the month, default `1`) |
| `dateIso` | `string` | `YYYY-MM-DD` representation |
| `onChange` | `NotifyEvent` | Fired when the selected date changes |

Methods: `setDate(y, m, d)`, `prevMonth()`, `nextMonth()`.

## DateEdit

Inherits `Container`. Contains public `edit: Edit` and `button: Button` (`+`).
Press `Up` / `Down` in the edit to step by one day, or `Enter` / focus exit to
commit typed `YYYY-MM-DD` text.

The `+` button calls `stepDay(1)` to increment the date by one day; it does
not open a popup calendar. Pair `DateEdit` with a `CalendarView` when you want
a visual month picker.

| Persisted property | Type | Description |
|---|---|---|
| `dateIso` | `string` | `YYYY-MM-DD` value (invalid input restores the previous text); "" when empty |
| `allowEmpty` | `bool` | The date can be empty: the user deletes the text, code calls `clear()` or sets `dateIso = ""`. Default `false` |
| `onChange` | `NotifyEvent` | Fired when the date changes |

Methods: `year`, `month`, `day` (all 0 when empty), `isEmpty`, `clear()`,
`setDate(y, m, d)`, `commitText()`, `stepDay(delta: int)` (an empty date becomes
today).

## Helpers

`calendar.nim` also exports `isLeapYear(y)`, `daysInMonth(y, m)`,
`dayOfWeek(y, m, d)` (0 = Sunday), `formatIsoDate(y, m, d)` and
`parseIsoDate(s)`.

[Back to the index](../README.md)
