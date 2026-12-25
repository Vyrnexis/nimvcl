# nimvcl Roadmap

Active roadmap for `nimvcl` (post-0.10.1 / Milestone 5 planning).

Items marked **↔** have companion IDE work in [NimRAD](https://github.com/Vyrnexis/NimRAD) (`docs/dev/roadmap.md`). Ship `nimvcl` changes first so NimRAD and CI can depend on a released `nimvcl` version.

**Licensing note:** [nimui](https://github.com/ghazalialshafi/nimui) (MIT, HaxeUI port), [matter](https://github.com/elcritch/matter) (MIT), [Merenda](https://github.com/elcritch/merenda) (BSD-3-Clause), and [terminex](https://github.com/elcritch/terminex) (BSD-3-Clause) may be ported or adapted with attribution and preserved copyright notices. [Kosmo](https://github.com/elcritch/kosmo) (GPL-3.0) and [drift](https://github.com/drift-editor/drift) (AGPL-3.0) must not be copied into `nimvcl` (MIT); use them for ideas only.

---

## Core RAD & Architecture

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Next | Control-to-control Drag & Drop | General `onDragOver` / `onDragDrop` / `beginDrag` framework on `Control` (dragging items within/between `ListBox`, `ListView`, `TreeView`, etc.). | Medium |
| Next | Multi-format Clipboard | Extend `Application.clipboard` beyond plain text to support images, HTML, and custom MIME formats. | Small–medium |
| Next | Lightweight Data Binding | Observable model/binding helpers for `Edit`, `CheckBox`, `ComboBox`, `ListView`, and `StringGrid` (simpler and lighter than Delphi's `TDataSet`). | Medium |
| Later | Database access | After data binding. Research first which databases and Nim libraries suit best, possibly more than one (for example SQLite and a server database). Each as an optional module behind `DataRows`. | Large |
| Next | Form Validation Framework | Composable field validators (`Required`, `Number`, `NumberRange`, `Email`, `Pattern`) and a `ValidatorManager` for VCL forms. Port/adapt reference: `nimui/validators/` (MIT). | Small–medium |

## Remaining Wishlist Controls

Each control should be registered in `props_std` (with design-time editors where needed) and covered by headless tests and `gendocs` previews so NimRAD can expose it on the Tool Palette.

| Priority | Group | Controls | Effort |
|---|---|---|---|
| Next | Masked & range inputs | `MaskEdit`, dual-thumb `RangeSlider` (port/adapt reference: `nimui`, MIT) | Small–medium |
| Next | Charting extensions | Pie series on `SimpleChart` (alongside existing line and bar series) | Small |

## Existing Control Improvements

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Next | Drop-down calendar for `DateEdit` | Open a `CalendarView` popup from the edit's button. | Small–medium |
| Next | Self-closing `Toast` | Optional timeout after which the toast closes itself. | Small |
| Next | Month paging in `CalendarView` | Move by month from the keyboard (PageUp / PageDown). | Small |

## Refactoring

Internal clean-up with no intended change in behaviour. Paths are below `src/nimvcl/`.

| Priority | Refactoring | Scope and notes | Effort |
|---|---|---|---|
| Next (1st) | Shared libdbus module | `platform/dbus.nim`, `sni.nim` and `atspi.nim` each load libdbus and declare their own bindings; keep one loader and one set of bindings. FFI code, so review the diff with extra care. | Medium |
| Next (2nd) | Slimmer `CodeEdit` | In `controls/codeedit.nim`, merge `moveHoriz` / `moveHorizSel` and `moveRows` / `moveRowsSel`, then move painting to its own module. | Medium |
| Next (3rd) | Shared base for edit-with-button controls | `DateEdit`, `SpinEdit`, `FloatSpinEdit`, `FileNameEdit` and `DirectoryEdit` repeat the same key, commit and focus code. | Medium |
| Later | Shared `RadioGroup` / `CheckGroup` code | They already share the grid layout; share the item rebuild code in `controls/checklistbox.nim` too. | Small |
| Later | Controls describe their own accessibility role | Replace the `if` chain in `core/accessibility.nim` with a per-control override, so a new control brings its own role. | Medium |
| Optional | Axis-generic layout | `resolveX` / `resolveY` in `core/layout.nim` and the anchor accessors in `core/control.nim` are near-copies. Only worth it if the result stays as readable. | Small–medium |
| Optional | One dirty-rectangle helper | Share the logic between `core/input.nim` and the raster surface. | Small |
| Optional | Faster `groupIds` in `platform/sni.nim` | Quadratic in menu size: 0.1 ms for 100 items, 125 ms for 2,000 (debug build). Only matters for huge tray menus. | Small |

## Platform & Graphics Polish (Later / Post-1.0)

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Later | Windows & macOS parity | Physical desktop verification and polish for native dialogs, IME, HiDPI, popups, native tray/notification backends, macOS global menu bar, and Windows UIA / macOS NSAccessibility bridges. | Large |
| Later | Calibration-normalized perf budgets & damage self-check | Headless render/CPU regression suite normalized by a calibration loop (pattern from `nimui/tools/perf/`, MIT), frame-timing stats toggle, and a debug pixel-diff self-check for `RasterSurface` dirty-rect uploads. | Small–medium |
| Later | Canvas vector APIs & Printing | Vector paths, gradients, and transforms on `Canvas`, plus a basic `Printer` / `PrintDialog` subsystem. | Large |
| Later | BiDi / RTL text layout | Full right-to-left shaping and layout support beyond current CJK fallback and IME composition. | Large |
