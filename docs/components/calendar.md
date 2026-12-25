# CalendarView, DateEdit and TimeEdit

Month-grid calendar, ISO date input (`YYYY-MM-DD`) and time input (`HH:MM` /
`HH:MM:SS`) in `nimvcl/controls/calendar` with locale naming, leap-year
validation, range limits and keyboard navigation.

In the NimRAD Tool Palette, all three live under **Additional**.

## Quick example

```nim
let cal = newCalendarView(form, 2026, 5, 14, 12, 12, 240, 210)
let de = newDateEdit(form, "2026-05-14", 264, 12, 150, 28)
let te = newTimeEdit(form, "09:30", 264, 48, 110, 28)

cal.onChange = proc(s: Control) =
  de.dateIso = CalendarView(s).dateIso

de.onChange = proc(s: Control) =
  cal.dateIso = DateEdit(s).dateIso
  echo "date: ", DateEdit(s).dateIso
```

## CalendarView

Inherits `Control`. Displays a clickable month grid with arrow buttons,
localized month/weekday names (`dateSettings`), today outline, hot tracking,
and keyboard navigation (`Left`/`Right` by day across months, `Up`/`Down` by
week, `PageUp`/`PageDown` by month, `Ctrl+PageUp`/`Ctrl+PageDown` by year,
`Home`/`End` to first/last day of the month, `Enter` to fire `onPick`).
Dates are clamped to `1..9999` and optional `minDate`/`maxDate`.

| Persisted property | Type | Description |
|---|---|---|
| `year` | `int` | Selected year (`1..9999`, default `2026`) |
| `month` | `int` | Selected month (`1..12`, default `1`) |
| `day` | `int` | Selected day (clamped to the month, default `1`) |
| `dateIso` | `string` | `YYYY-MM-DD` representation |
| `firstDayOfWeek` | `FirstDayOfWeek` | `fdSystem` (default) or `fdSunday`..`fdSaturday` |
| `minDate` | `string` | Minimum ISO date, or `""` for no limit |
| `maxDate` | `string` | Maximum ISO date, or `""` for no limit |
| `onChange` | `NotifyEvent` | Fired when the selected date changes |
| `onPick` | `NotifyEvent` | Fired on day click or `Enter` |

Methods: `setDate(y, m, d)`, `prevMonth()`, `nextMonth()`, `prevYear()`,
`nextYear()`.

## DateEdit

Inherits `EditBase`. Contains public `edit: Edit` and drop-down `button: Button`
with an arrow glyph. Press `Alt+Down` / `F4` or click the button to open a
popup `CalendarView`. Press `Up` / `Down` in the edit to step by one day, or
`Enter` / focus exit to commit typed text (accepts ISO and `dateFormat`).

| Persisted property | Type | Description |
|---|---|---|
| `dateIso` | `string` | `YYYY-MM-DD` value (invalid input restores the previous text); `""` when empty |
| `dateFormat` | `string` | Display format (default `"yyyy-mm-dd"`; `""` uses system short date format) |
| `allowEmpty` | `bool` | Allow emptying the date (default `false`) |
| `firstDayOfWeek` | `FirstDayOfWeek` | First weekday in the drop-down calendar |
| `minDate` | `string` | Minimum ISO date, or `""` for no limit |
| `maxDate` | `string` | Maximum ISO date, or `""` for no limit |
| `onChange` | `NotifyEvent` | Fired when the date changes |
| `onDropDown` | `NotifyEvent` | Fired before the popup opens |
| `onCloseUp` | `NotifyEvent` | Fired after the popup closes |

Methods: `year`, `month`, `day` (all 0 when empty), `isEmpty`, `clear()`,
`setDate(y, m, d)`, `commitText()`, `stepDay(delta: int)`, `dropDown()`,
`closeUp()`, `droppedDown`, `calendar`.

## TimeEdit

Inherits `EditBase`. Contains public `edit: Edit` and `buttons: SpinButtons`
with auto-repeat. `Up` / `Down` and the buttons step the part holding the caret
(hour, minute, second, or AM/PM) and keep that part selected. Without a range,
stepping wraps within the day. Accepts lenient input such as `"9"`, `"930"`,
`"9:30"`, `"9.30"`, and `"9:30 pm"`.

| Persisted property | Type | Description |
|---|---|---|
| `timeIso` | `string` | `"HH:MM"` or `"HH:MM:SS"` value; `""` when empty |
| `timeFormat` | `string` | Default `"hh:nn"` (24-hour); `""` uses system 12/24-hour style |
| `showSeconds` | `bool` | Include seconds (default `false`) |
| `allowEmpty` | `bool` | Allow emptying the time (default `false`) |
| `minTime` | `string` | Minimum ISO time, or `""` for no limit |
| `maxTime` | `string` | Maximum ISO time, or `""` for no limit |
| `hour` | `int` | Hour (`0..23`) |
| `minute` | `int` | Minute (`0..59`) |
| `second` | `int` | Second (`0..59`) |
| `onChange` | `NotifyEvent` | Fired when the time changes |

Methods: `isEmpty`, `clear()`, `setTime(h, m, s)`, `commitText()`,
`stepTime(dir, count = 1)`.

## Helpers

`calendar.nim` re-exports `localedate` (`DateSettings`, `systemDateSettings`,
`dateSettings`, `englishDateSettings`) and `dateformat` (`isLeapYear`,
`daysInMonth`, `dayOfWeek`, `formatIsoDate`, `parseIsoDate`, `addDays`,
`formatDate`, `parseDate`, `formatIsoTime`, `parseIsoTime`, `parseTime`,
`formatTime`).

[Back to the index](../README.md)
