# Full review, December 2026

A review of all of nimvcl after component stage 6, made before the port to Nimony is
planned. Every finding was checked with a program, a test or a trace through the code.
What was wrong is fixed, each with a test (see "Fixed" in the changelog). This page
keeps what is left: decisions, notes for the port, and what was not covered.

## Decisions to make

These change behaviour or the public API, so nothing was done yet.

| # | Now | Recommendation |
|---|---|---|
| 1 | `PrintDialog` and `Printer` overwrite an existing PDF without a question when its name was typed | Ask first in the dialog; leave `Printer` as it is |
| 2 | A `Notifier` stops listening after five minutes for a notification without a time limit | Listen until it is closed, at a slower pace after five minutes |
| 3 | A `Splitter` cannot be moved with the keyboard | Make it a tab stop on request: arrows move it, Escape goes back |
| 4 | `FloatSpinEdit` ignores the mouse wheel, PageUp and PageDown; `SpinEdit` does not | Do the same as `SpinEdit` |
| 5 | Screen readers get no role or name for dock tabs, `ColorSwatchGrid`, `Splitter` and the panels of a `StatusBar`, and do not see the single links of a `LinkLabel` or `RichView` | Add a link role and virtual items, together with the roadmap item "Controls describe their own accessibility role" |
| 6 | `RadioGroup.items =` moves the choice to the last item without an event when the list gets shorter | Set `itemIndex` to -1, as `ComboBox` does |
| 7 | `CodeEdit` has no way to delete the selection or paste a text without the clipboard. NimRAD swaps `editClipboardSet` and `editClipboardGet` for a moment to do it | Add `CodeEdit.deleteSelection` and `CodeEdit.pasteText`, as `Edit` has |
| 8 | A saved window position is checked against the screens by NimRAD itself (`onSomeDisplay`), with a copy of nimvcl's scaling rules | Offer that check in nimvcl; `FormStorage` needs the same |
| 9 | NimRAD sends screen readers a whole new picture of its windows ten times a second | Report changes from the controls, with the roadmap item of row 5 |

## New public names

Small additions the fixes needed: `FoldMap.swapLines`, `LinkLabel.displayText`,
`PropInfo.takesFloat`, `setActivationToken` (`platform/window`), the helpers for
large ranges in `controls/rangevalue`, and the parameter `evenReadOnly` of
`EditModel.clear`.

## For the Nimony port

Counts for `src/nimvcl` without the vendored NIF reader.

| What | Where | What it means |
|---|---|---|
| Exceptions with a type and a message | `raise` 218 times in 44 files, `except X as e` 44 in 17, `try` 228 in 60 | The largest part of the work. Nimony has `ErrorCode` and `{.raises.}`. Most messages come from the form loader, dialogs, files and property setters |
| Catching `Exception` or Defects | 28 in 10 files | An index error ends a Nimony program. The error box for unhandled errors stays a Nim 2 feature, see [component-plan.md](component-plan.md) |
| Setters that raise `ValueError` | grids, docking, property registry | Every caller must be marked `{.raises.}`, handlers too. Prefer refusing or limiting the value in new code |
| Macros | 7, in `dsl/formload`, `dsl/formmacro`, `dsl/props` | To be plugins. `form`, `loadForm` and the property registry are the hard ones; `loadNfm` at run time needs none |
| Methods | 1003 in 81 files | Supported, but all of them need the same signature and no hidden raises |
| Global variables | 49 blocks in 36 files | Theme, fonts, application, popups. Fine on one thread; `{.cast(gcsafe).}` (14) has to go |
| Untyped templates and `when compiles` | 40 in 22 files, 8 in 2 | `when compiles` in the registry decides what can be a property; needs an explicit list |
| `lent` results | 20 in 13 files | Change to a copy or an accessor |
| Closures without a name | 376 in 68 files | Work; those handed to C or another thread need a look (see `GC_ref` below) |
| `GC_ref` and `GC_unref` | 14 in 6 files | Clipboard, timers and async hand objects to SDL |
| `addr s[0]` and `.cstring` | 20 in 7 files, 74 in 15 | Strings are different inside; use `toCString` and the proper accessors |
| `=destroy` hooks | 15 in 10 files | Same idea, other signature for some |
| `asyncdispatch` | only `nimvcl/asyncloop` | Optional module; leave it out of the port |
| nil | everywhere a `ref` is optional | Nimony wants `nil ref` in the type. Start with `Control.parent`, `popupMenu`, `images` |

`strformat` is not used. Order that costs least: graphics and platform first, then
`core`, then controls, the form macros last.

## Not covered

- macOS: read only, there is no Mac to try it on.
- Real printers, notifications and the clipboard of the desktop were left alone; their
  code was checked with stand-ins and on a separate session bus.
- `nimvcl/private/nif` is vendored and was only checked from the outside.
