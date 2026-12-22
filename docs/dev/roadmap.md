# nimvcl Roadmap

Active roadmap for `nimvcl` (after 0.9.3).

Items marked **↔** have companion IDE work in [NimRAD](https://github.com/Vyrnexis/NimRAD) (`docs/dev/roadmap.md`). Ship `nimvcl` changes first so NimRAD and CI can depend on a released `nimvcl` version.

**Licensing note:** [nimui](https://github.com/ghazalialshafi/nimui) (MIT, HaxeUI port), [matter](https://github.com/elcritch/matter) (MIT), [Merenda](https://github.com/elcritch/merenda) (BSD-3-Clause), and [terminex](https://github.com/elcritch/terminex) (BSD-3-Clause) may be ported or adapted with attribution and preserved copyright notices. [Kosmo](https://github.com/elcritch/kosmo) (GPL-3.0) and [drift](https://github.com/drift-editor/drift) (AGPL-3.0) must not be copied into `nimvcl` (MIT); use them for ideas only.

---

## Core RAD & Architecture

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Next | ↔ Live-linked reusable Frames | Embed a `.nif`-backed `Frame` unit inside a form with compile-time `loadForm` and inheritance-style property overrides (instead of one-time copying). | Medium–large |
| Next | ↔ DataModule | Non-visual container (`DataModule`) for shared `ActionList`, `ImageList`, `Timer`, and app services, loadable via `loadForm` and referenceable across forms. | Medium |
| Next | ↔ Sibling anchoring (`AnchorSides`) | Lazarus-style edge-to-sibling anchoring with border spacing, alongside parent-edge `anchors`, `align`, `FlowPanel`, and `GridPanel`. | Medium–large |
| Next | Control-to-control Drag & Drop | General `onDragOver` / `onDragDrop` / `beginDrag` framework on `Control` (dragging items within/between `ListBox`, `ListView`, `TreeView`, etc.). | Medium |
| Next | Multi-format Clipboard | Extend `Application.clipboard` beyond plain text to support images, HTML, and custom MIME formats. | Small–medium |
| Next | Lightweight Data Binding | Observable model/binding helpers for `Edit`, `CheckBox`, `ComboBox`, `ListView`, and `StringGrid` (simpler and lighter than Delphi's `TDataSet`). | Medium |
| Next | Form Validation Framework | Composable field validators (`Required`, `Number`, `NumberRange`, `Email`, `Pattern`) and a `ValidatorManager` for VCL forms. Port/adapt reference: `nimui/validators/` (MIT). | Small–medium |
| Next | ↔ Multi-language `CodeEdit` lexers & line-length guard | Add dependency-free `Highlighter` subclasses for JSON, XML/HTML, and CSS (port/adapt reference: `nimui/util/syntax_highlight.nim`, MIT), plus a configurable max-line-bytes guard so minified/generated lines never stall highlighting (idea from Kosmo). Optionally evaluate `elcritch/matter` (MIT) later behind an opt-in `-d:` flag if full TextMate grammar support is needed, keeping core `nimvcl` dependency-minimal. | Small |
| Next | ↔ Shortcut profiles & conflict validation | Symbolic `primary`/`control`/`alternate` modifiers, overrideable keybinding tables, and load-time duplicate-binding validation (plus prefix-ambiguity checks if multi-key chord sequences are added; idea from Kosmo). | Small–medium |

## New Controls

Each control should be registered in `props_std` (with design-time editors where needed) and covered by headless tests and `gendocs` previews so NimRAD can expose it on the Tool Palette.

| Priority | Group | Controls | Effort |
|---|---|---|---|
| Next | Date & numeric inputs | `DateTimePicker` / `Calendar` (port/adapt reference: `nimui` `date_helpers.nim`, `calendar.nim`, `month_picker.nim`, MIT), `FloatSpinEdit`, `MaskEdit` | Medium |
| Next | Choice & path inputs | `CheckListBox`, `RadioGroup`, `CheckGroup`, `FileNameEdit`, `DirectoryEdit` | Small–medium |
| Next | Containers, feedback & indicators | `Accordion` / `Collapsible` panel, in-app `Toast` notification overlay manager, `Spinner` (busy indicator), dual-thumb `RangeSlider` (port/adapt reference: `nimui`, MIT) | Small–medium |
| Next | Visuals & charting | `Chart` (basic line, bar, and pie series), `Shape` (simple geometric shapes) | Medium |

## Platform & Graphics Polish (Later / Post-1.0)

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Later | Windows & macOS parity | Verify and polish native dialogs, IME, HiDPI, popups, native tray/notification backends, macOS global menu bar, and Windows UIA / macOS NSAccessibility bridges. | Large |
| Later | Calibration-normalized perf budgets & damage self-check | Headless render/CPU regression suite normalized by a calibration loop (pattern from `nimui/tools/perf/`, MIT), frame-timing stats toggle, and a debug pixel-diff self-check for `RasterSurface` dirty-rect uploads. | Small–medium |
| Later | Canvas vector APIs & Printing | Vector paths, gradients, and transforms on `Canvas`, plus a basic `Printer` / `PrintDialog` subsystem. | Large |
| Later | BiDi / RTL text layout | Full right-to-left shaping and layout support beyond current CJK fallback and IME composition. | Large |

---

## Deferred Follow-ups

Remaining manual verification from the 0.9.0 review (all code follow-ups shipped in 0.9.3):

- Verify Linux D-Bus edge cases on a live bus (malformed requests, failed `NameOwnerChanged` subscription).
