# nimvcl Roadmap

Active roadmap for `nimvcl` (post-0.10.0 / Milestone 5 planning).

Items marked **↔** have companion IDE work in [NimRAD](https://github.com/Vyrnexis/NimRAD) (`docs/dev/roadmap.md`). Ship `nimvcl` changes first so NimRAD and CI can depend on a released `nimvcl` version.

**Licensing note:** [nimui](https://github.com/ghazalialshafi/nimui) (MIT, HaxeUI port), [matter](https://github.com/elcritch/matter) (MIT), [Merenda](https://github.com/elcritch/merenda) (BSD-3-Clause), and [terminex](https://github.com/elcritch/terminex) (BSD-3-Clause) may be ported or adapted with attribution and preserved copyright notices. [Kosmo](https://github.com/elcritch/kosmo) (GPL-3.0) and [drift](https://github.com/drift-editor/drift) (AGPL-3.0) must not be copied into `nimvcl` (MIT); use them for ideas only.

---

## Core RAD & Architecture

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Next | Control-to-control Drag & Drop | General `onDragOver` / `onDragDrop` / `beginDrag` framework on `Control` (dragging items within/between `ListBox`, `ListView`, `TreeView`, etc.). | Medium |
| Next | Multi-format Clipboard | Extend `Application.clipboard` beyond plain text to support images, HTML, and custom MIME formats. | Small–medium |
| Next | Lightweight Data Binding | Observable model/binding helpers for `Edit`, `CheckBox`, `ComboBox`, `ListView`, and `StringGrid` (simpler and lighter than Delphi's `TDataSet`). | Medium |
| Next | Form Validation Framework | Composable field validators (`Required`, `Number`, `NumberRange`, `Email`, `Pattern`) and a `ValidatorManager` for VCL forms. Port/adapt reference: `nimui/validators/` (MIT). | Small–medium |

## Remaining Wishlist Controls

Each control should be registered in `props_std` (with design-time editors where needed) and covered by headless tests and `gendocs` previews so NimRAD can expose it on the Tool Palette.

| Priority | Group | Controls | Effort |
|---|---|---|---|
| Next | Masked & range inputs | `MaskEdit`, dual-thumb `RangeSlider` (port/adapt reference: `nimui`, MIT) | Small–medium |
| Next | Charting extensions | Pie series on `SimpleChart` (alongside existing line and bar series) | Small |

## Platform & Graphics Polish (Later / Post-1.0)

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Later | Windows & macOS parity | Physical desktop verification and polish for native dialogs, IME, HiDPI, popups, native tray/notification backends, macOS global menu bar, and Windows UIA / macOS NSAccessibility bridges. | Large |
| Later | Calibration-normalized perf budgets & damage self-check | Headless render/CPU regression suite normalized by a calibration loop (pattern from `nimui/tools/perf/`, MIT), frame-timing stats toggle, and a debug pixel-diff self-check for `RasterSurface` dirty-rect uploads. | Small–medium |
| Later | Canvas vector APIs & Printing | Vector paths, gradients, and transforms on `Canvas`, plus a basic `Printer` / `PrintDialog` subsystem. | Large |
| Later | BiDi / RTL text layout | Full right-to-left shaping and layout support beyond current CJK fallback and IME composition. | Large |
