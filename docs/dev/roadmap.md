# nimvcl Roadmap

Active roadmap for `nimvcl` (post-0.11.0 / Milestone 5 planning).

Items marked **↔** have companion IDE work in [NimRAD](https://github.com/Vyrnexis/NimRAD) (`docs/dev/roadmap.md`). Ship `nimvcl` changes first so NimRAD and CI can depend on a released `nimvcl` version.

**Licensing note:** [nimui](https://github.com/ghazalialshafi/nimui) (MIT, HaxeUI port), [matter](https://github.com/elcritch/matter) (MIT), [Merenda](https://github.com/elcritch/merenda) (BSD-3-Clause), and [terminex](https://github.com/elcritch/terminex) (BSD-3-Clause) may be ported or adapted with attribution and preserved copyright notices. [Kosmo](https://github.com/elcritch/kosmo) (GPL-3.0) and [drift](https://github.com/drift-editor/drift) (AGPL-3.0) must not be copied into `nimvcl` (MIT); use them for ideas only.

---

## Core RAD & Architecture

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Later | Database access | After data binding. Research first which databases and Nim libraries suit best, possibly more than one (for example SQLite and a server database). Each as an optional module behind `DataRows`. | Large |

## Refactoring

Internal clean-up with no intended change in behaviour. Paths are below `src/nimvcl/`.

| Priority | Refactoring | Scope and notes | Effort |
|---|---|---|---|
| Later | Shared `RadioGroup` / `CheckGroup` code | They already share the grid layout; share the item rebuild code in `controls/checklistbox.nim` too. | Small |
| Later | Controls describe their own accessibility role | Replace the `if` chain in `core/accessibility.nim` with a per-control override, so a new control brings its own role. | Medium |
| Optional | Axis-generic layout | `resolveX` / `resolveY` in `core/layout.nim` and the anchor accessors in `core/control.nim` are near-copies. Only worth it if the result stays as readable. | Small–medium |
| Optional | One dirty-rectangle helper | Share the logic between `core/input.nim` and the raster surface. | Small |

## Platform & Graphics Polish (Later / Post-1.0)

| Priority | Feature | Scope and notes | Effort |
|---|---|---|---|
| Later | Windows & macOS parity | Physical desktop verification and polish for native dialogs, IME, HiDPI, popups, native tray backends, buttons for macOS notifications (signed bundles only), macOS global menu bar, and Windows UIA / macOS NSAccessibility bridges. | Large |
| Later | Calibration-normalized perf budgets & damage self-check | Headless render/CPU regression suite normalized by a calibration loop (pattern from `nimui/tools/perf/`, MIT), frame-timing stats toggle, and a debug pixel-diff self-check for `RasterSurface` dirty-rect uploads. | Small–medium |
| Later | BiDi / RTL text layout | Full right-to-left shaping and layout support beyond current CJK fallback and IME composition. | Large |
