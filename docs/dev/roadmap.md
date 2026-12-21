# nimvcl Roadmap

Active roadmap for `nimvcl` (after 0.9.2).

Items marked **↔** have companion IDE work in [NimRAD](https://github.com/Vyrnexis/NimRAD) (`docs/dev/roadmap.md`). Ship `nimvcl` changes first so NimRAD and CI can depend on a released `nimvcl` version.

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

## New Controls

Each control should be registered in `props_std` (with design-time editors where needed) and covered by headless tests and `gendocs` previews so NimRAD can expose it on the Tool Palette.

| Priority | Group | Controls | Effort |
|---|---|---|---|
| Next | Date & numeric inputs | `DateTimePicker` / `Calendar`, `FloatSpinEdit`, `MaskEdit` | Medium |
| Next | Choice & path inputs | `CheckListBox`, `RadioGroup`, `CheckGroup`, `FileNameEdit`, `DirectoryEdit` | Small–medium |
| Next | Visuals & charting | `Chart` (basic line, bar, and pie series), `Shape` (simple geometric shapes) | Medium |

## Platform & Graphics Polish (Later / Post-1.0)

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Later | Windows & macOS parity | Verify and polish native dialogs, IME, HiDPI, popups, native tray/notification backends, macOS global menu bar, and Windows UIA / macOS NSAccessibility bridges. | Large |
| Later | Canvas vector APIs & Printing | Vector paths, gradients, and transforms on `Canvas`, plus a basic `Printer` / `PrintDialog` subsystem. | Large |
| Later | BiDi / RTL text layout | Full right-to-left shaping and layout support beyond current CJK fallback and IME composition. | Large |

---

## Deferred Follow-ups

Carried forward from the 0.9.0 codebase review:

- Optimize `DiffView` repaint cost on multi-megabyte lines.
- Bound `minire`'s required-literal pre-scan on very large patterns.
- Add keyboard access to `RichView` links.
- Add eviction / finer invalidation to the ancestor form cache.
- Reclaim closed-form menu IDs cleanly instead of holding up to 4,096 entries.
- Verify Linux D-Bus edge cases on a live bus (malformed requests, failed `NameOwnerChanged` subscription) and Windows atomic save (`_commit`) on a real Windows host.
