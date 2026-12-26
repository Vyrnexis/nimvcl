# VCL component audit

> This is the comparison made before 0.11.0. Many gaps below were addressed in the [six implementation stages](component-plan.md#progress). For current behaviour, use the [component guides](../README.md#components).

nimvcl 0.10.1 (`834e15f`) compared with the Delphi VCL, 25 December 2026. The work that follows from it is in the [component plan](component-plan.md).

## Summary

**nimvcl is already a good match for the VCL.** Layout, docking, actions, menus, virtual lists and grids, form files and theming are at or above VCL level, and `CodeEdit` goes well beyond it. The gaps are concentrated in a few places:

1. **`RichView` is a document viewer, not a log.** It has no append, line limit, run colours, selection or copy, and without links it cannot be scrolled from the keyboard.
2. **Text controls lack the standard context menu** (Cut, Copy, Paste, Select All), and there are no ready-made edit actions.
3. **Existing events are missing from the designer.** `ListBox.onDrawItem`, `ListView.onData`, `Form.onDropFiles` and others work in code but are not registered.
4. **Database entry is thin.** Grids edit with a plain text box only, `DateEdit` cannot be empty, and `FloatSpinEdit` stores `float32`, so 1234567.89 becomes 1234567.88.
5. **Small app services are missing:** opening a URL, asking for attention, and an error box for an exception in a handler, which currently ends the program.

**Recommendation:** extend `RichView` in the style of TRichView instead of adding a `ChatView` ([reasons](#richview-or-a-separate-chatview)). This is now agreed.

## How to read this

- **Must:** an ordinary app would hit it. **Nice:** useful, with an easy workaround. **Skip:** not worth adding.
- **S:** one small change. **M:** a feature with some design. **L:** several changes or a new subsystem.
- **Apps:** IRC client, text editor (Editor), database front end (DB), file manager (Files), settings-heavy utility (Settings).
- **Planned** means it is already in the [nimvcl roadmap](roadmap.md) or NimRAD's; it is rated here, not proposed again.
- Evidence paths are below `src/nimvcl/`. "No X" means I searched the source for it and checked inherited members.

## Shared gaps

These affect several controls, so they are listed first.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| F1 | Selecting and copying read-only text. Only the editors have it | Must | M | IRC | `controls/richview.nim`, `controls/diffview.nim`: no selection or clipboard code |
| F2 | Default edit context menu, and ready-made Cut/Copy/Paste/Undo/Select All actions (VCL `TEditCopy` etc.) | Must | M | all | `controls/menus.nim` `serveContextMenus` shows only attached menus; no standard actions in `controls/actions.nim` |
| F3 | A context-menu event with position, and which control opened a shared menu (`OnContextPopup`, `PopupComponent`) | Must | S | IRC, Files | `controls/menus.nim` `PopupEvent` passes only the menu |
| F4 | Working events missing from the designer ([list](#designer-support)) | Must | M | all | `dsl/props_std.nim` |
| F5 | Drag and drop between controls | Must, planned | M | Files | no `beginDrag` or `onDragOver` in `core/control.nim` |
| F6 | Caret and Backspace move by code point, so they split joined emoji | Nice | M | IRC | `controls/editmodel.nim`: TODO in the header; `prevRune`, `nextRune` |
| F7 | Clipped-text hints for `TreeView` and grids, as `ListView` has | Nice | S | Files, DB | `clippedHint` overridden only in `listbox`, `listview`, `inspector` |
| F8 | Middle-click paste (primary selection) on Linux | Nice | S | IRC, Editor | no `primarySelection`; the sdl3 binding has `setPrimarySelectionText` |

## 1. Text

### RichView

Counterpart: `TRichEdit` (read-only), TRichView. **Good:** headings, lists, code blocks, links with keyboard access, Markdown input, re-wrap on resize.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| R1 | Append without a full layout, keep the scroll position, follow the end when already there | Must | M | IRC | `document=` calls `scrollTo(0, 0)`; `rebuildLayout` redoes every block |
| R2 | Line limit that trims the oldest blocks without moving the view | Must | S, after R1 | IRC | no block-level API; only `document` |
| R3 | Text and background colour per run | Must | S | IRC | `RichRun` has `text`, `styles`, `href`; `paint` uses one `textCol` |
| R4 | Selection, copy, Select All | Must | M, uses F1 | IRC | `doMouseDown` handles links only |
| R5 | Focus and PageUp/PageDown/Home/End without links | Must | S | IRC, Settings | `canFocus` needs a link; `doKeyDown` handles only link keys |
| R6 | Underline and strikeout runs | Nice | S | IRC | `RichRunStyle` |
| R7 | Hanging indent (time and nick column) and an unread marker line | Nice | S | IRC | `RichBlock` has no indent; `LaidBoxKind` |
| R8 | Find with highlighted matches | Nice | M | IRC | no search; `FindTargetLink` in `controls/findbar.nim` is reusable |
| R9 | Link hover event, to show the address | Nice | S | IRC | `fHoverHref` is private; `linkAt` is a workaround |
| R10 | Inline images | Nice | M | IRC | `RichRun` is text only |
| R11 | Content in the designer (a Markdown property) | Nice | S | Settings | only `onLinkClick` is registered |

Measured with one-line paragraphs, release build, software rendering:

| Blocks | Add one block (full layout) | Repaint |
|---|---|---|
| 500 | 4 ms | 1.2 ms |
| 2,000 | 15 ms | 1.3 ms |
| 10,000 | 90 ms | 2.3 ms |

Rebuilding is tolerable for a short log and too slow for a busy channel. The scroll jump is a problem at any size.

**Skip:** editing, tables and RTF. No target app needs a word processor.

#### RichView or a separate ChatView?

| | Extend `RichView` | Separate `ChatView` |
|---|---|---|
| For | One layout, link, selection and accessibility path; logs, help and NimRAD's planned AI panel gain too; already on the palette | Could assume simple lines; no risk to `RichView` |
| Against | Layout must become per block | Repeats wrapping, links and selection; a second control to maintain and register |

**Extend `RichView`.** Every chat need is also useful in a general viewer. TRichView took this route: `FormatTail` lays out only what was appended and `DeleteParas` trims old text.

Keep each block's layout and height, so adding a block lays out one block. `VirtualExtentIndex` (`controls/virtualization.nim`) already handles variable heights and no control uses it yet. It can only grow or shrink at the end, so R2 needs a way to remove items from the front.

### Memo

Counterpart: `TMemo`. **Good:** undo and redo, IME, placeholder, batched appends, and huge texts. Adding a line and repainting takes about 1.1 ms with 10,000 wrapped lines.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| M1 | Insert or replace at the selection from code (`SelText :=`); `Edit` has it | Must | S | Editor | `selText` has no setter; no `insertText` or `replaceRange` |
| M2 | Event when the caret or selection moves | Must | S | Editor | only `onChange`; `MemoModel.onSelection` is private to the control |
| M3 | Find and replace through `FindBar` | Nice | M | Editor | `FindBar.editor` takes only a `CodeEdit` |
| M4 | Follow the end when lines are added | Nice | S | IRC | `lines.add` leaves the scroll position alone (tested) |
| M5 | Text alignment | Nice | S | Settings | no `alignment` |

### Edit

Counterpart: `TEdit`, `TButtonedEdit`. **Good:** undo, IME, password, case and number filters, placeholder, byte-exact replace. Tab, Up and Down reach `onKeyDown` first, so nick completion and input history work today.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| E1 | Paste event that sees the original text. Line breaks silently become spaces | Must | S | IRC | `pasteFromClipboard` |
| E2 | Text alignment (right-aligned numbers) | Nice | S | DB | no `alignment` |
| E3 | Suggestions while typing | Nice | M | Files, IRC | no completion; `showPopup(takesFocus = false)` is the base for it |
| E4 | `modified` flag, also for `Memo` (`TCustomEdit.Modified`) | Must | S | Editor, Settings | no `modified` in `edit`, `memo` or their models |
| E5 | `hideSelection`, also for `Memo` | Nice | S | Editor | `Edit` always hides an unfocused selection, `Memo` always shows it |

### Label

Counterpart: `TLabel`. **Good:** mnemonics, focus control, wrapping and theme colour roles beyond the VCL.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| L1 | Ellipsis for text that does not fit (`EllipsisPosition`) | Nice | S | Files | `paint` uses `drawMnemonic`; `Canvas.textRect` can already do it |
| L2 | Turn off `&` handling (`ShowAccelChar`) for user text | Nice | S | IRC, Files | `parseMnemonic` always runs; workaround is `&&` |

### CodeEdit

Counterpart: SynEdit (the VCL has none). **Good:** folding, several carets, minimap, decorations, sticky scroll, regex search, very large files. Ahead of SynEdit in most areas.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| C1 | Word wrap | Must | L | Editor | the header says "NOT supported yet"; not on the roadmap |
| C2 | Load and save encodings other than UTF-8 | Nice | M | Editor | `encoding` always returns "UTF-8" |
| C3 | Built-in completion list | Nice | M | Editor | none; NimRAD has its own |
| C4 | `showMinimap`, `stickyScroll`, hover and Ctrl+click events in the designer | Nice | S | Editor | not in `dsl/props_std.nim` |

**Skip:** column selection (several carets cover it) and macros.

### DiffView

No VCL counterpart. **Good:** scrolling, word-level changes, syntax colours, keyboard navigation.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| D1 | Select and copy text | Nice | S, after F1 | Editor | no selection or clipboard code |

### Spin, path and date edits

Counterparts: `TSpinEdit`, `TNumberBox`, `TDateTimePicker`, `TMonthCalendar`, JVCL path edits. **Good:** ranges, key repeat, keyboard stepping, native browse dialogs.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| N1 | `FloatSpinEdit` needs `float64` | Must | S | DB | `fValue: float32`; tested: 1234567.89 shows 1234567.88 |
| N2 | An empty date | Must | S | DB | `DateEdit` always holds year, month and day |
| N3 | Drop-down calendar for `DateEdit` | Must, planned | S–M | DB | the button has no popup |
| N4 | Local date format, first weekday and month names, minimum and maximum | Nice | M | DB | `parseIsoDate`; `MonthNames`, `WeekdayAbbr` are constants |
| N5 | Time entry (`Kind = dtkTime`) | Nice | M | DB | no time support in `controls/calendar.nim` |

`SpinEdit`, `FileNameEdit` and `DirectoryEdit` need nothing more. Fix N1 before the shared-base refactoring on the roadmap, because it changes the public type.

## 2. Lists and grids

### ListBox and CheckListBox

Counterparts: `TListBox`, `TCheckListBox`. **Good:** a million virtual rows, type-ahead, `onSelect` for user changes only, clipped-text hints.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| B1 | Data attached to each item (`Items.Objects`) | Nice | S | DB | `fItems: seq[string]`; workaround is a parallel list |
| B2 | Rows of different heights (`lbOwnerDrawVariable`) | Nice | M | IRC | one `itemHeight` |

**Skip:** newspaper-style columns; `ListView` in `vsList` does that.

### ComboBox

Counterpart: `TComboBox`. **Good:** a real `Edit` inside, auto-complete, owner-drawn list.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| O1 | Item data, as B1 (a database key behind the name) | Nice | S | DB | `fItems: seq[string]` |
| O2 | Placeholder and maximum length in the designer | Nice | S | Settings | reachable only through `combo.edit` |

### ListView

Counterpart: `TListView`. **Good:** four view styles, virtual mode, batched selection events, checkboxes, in-place editing, custom drawing.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| V1 | Fit a column to its content (double-click the border, or from code) and stretch a column | Must | S | Files, DB | `doMouseDown` only resizes; grids have `autoFitColumn` |
| V2 | Reorder columns by dragging | Nice | S | Files, DB | `ListColumns.move` exists; no drag for it |
| V3 | Groups with headers (`GroupView`) | Nice | M | Files | no group support |
| V4 | Rubber-band selection | Nice | M | Files | the header says "not implemented" |

### TreeView

Counterparts: `TTreeView`, TVirtualStringTree. **Good:** lazy children, three-state checks that propagate, multi-selection, fast expand and collapse.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| T1 | Sort nodes and move a node (`CustomSort`, `MoveTo`) | Must | M | Files | no sort or move; the only way is delete and re-add |
| T2 | Bold and text colour per node | Nice | S | IRC | only `onCustomDrawItem`, which redraws the whole label |
| T3 | Columns with a header (TVirtualStringTree) | Nice | L | Files, DB | one label per node |

**Skip:** fully virtual nodes. The source documents 100,000 nodes as fine, and lazy children cover large trees.

### DrawGrid and StringGrid

Counterparts: `TDrawGrid`, `TStringGrid`. **Good:** a million rows, sorting, column moving, auto-fit, copy and paste to spreadsheets. Better than the VCL's.

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| G1 | Drop-down, checkbox and "..." cell editors (`TInplaceEditList`) | Must | M | DB, Settings | the only editor is `InPlaceEditor`, an `Edit` |
| G2 | Reject a value when a cell edit ends | Nice | S | DB | `SetEditTextEvent` has no way to refuse |
| G3 | Column alignment in the designer | Nice | S | DB | `colAlignments` is not registered |
| G4 | Data binding | Must, planned | M | DB | nothing in the source yet |

**Skip:** `TDBGrid` and `TDataSet`. The planned light binding suits Nim better.

## 3. Containers and layout

| Component | Counterpart | State |
|---|---|---|
| Panel, GroupBox, Bevel | same | Complete |
| FlowPanel, GridPanel, anchor sides | `TFlowPanel`, `TGridPanel`, `TRelativePanel` | Complete, including designer support |
| Frame, DataModule | same | Complete; live-linked frames |
| CollapsiblePanel, Accordion | `TCategoryPanelGroup` | Complete |
| DockSite, DockPanel | VCL docking | Better: guides, tabs, floating windows, saved layouts |
| ScrollBar | `TScrollBar` | Complete |

| ID | Component | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|---|
| P1 | PageControl, TabControl | Tab icons (`Images`) and an unread or modified mark | Nice | S | IRC, Editor | `StripMetrics` measures text only; `DockPanel` has icons |
| P2 | PageControl, TabControl | Reorder tabs by dragging | Nice | M | IRC, Editor | `doMouseMove` handles hover only |
| P3 | Splitter | Collapse and restore on double-click | Nice | S | IRC, Files | `controls/splitter.nim` |
| P4 | ScrollBox | Scroll from the keyboard | Nice | S | Settings | no `doKeyDown` in `scrollbox` or `scrolling` |

**Skip:** several rows of tabs (scrolling tabs are better), tabs on the left or right (a list does it), `TCardPanel` (`showTabs = false`), `TControlBar` and `TCoolBar` (docking).

## 4. Buttons, toolbars, menus and graphics

`Button`, `CheckBox`, `RadioButton`, `RadioGroup`, `CheckGroup`, `ToggleSwitch`, `SegmentedControl`, `TrackBar`, `Shape`, `PaintBox`, `ImageControl`, `ColorPicker`, `ColorSwatchGrid`, `FindBar`, `ObjectInspector` and hints have no gap of their own that matters to the five apps. Menus and toolbars handle overflow better than the VCL.

| ID | Component | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|---|
| A1 | BusyIndicator | It does not animate: `active = true` only draws | Must | S | IRC, DB | `controls/feedback.nim`: nothing calls `step`; tested, `phase` stayed 0 |
| A2 | Toast | Close by itself | Nice, planned | S | IRC | `controls/feedback.nim` |
| A3 | ToolButton | Drop-down arrow with a menu (`tbsDropDown`) | Nice | S | Editor, Files | `ToolButtonKind`; workaround is `popupAt` in `onClick` |
| A4 | StatusBar | Panel click event and icon | Nice | S | IRC, Editor | `StatusPanel`; `panelAt` is the workaround |
| A5 | MenuItem | Hint shown in the status bar | Nice | S | Editor | no `hint` in `MenuItem` |
| A6 | ProgressBar | Progress on the taskbar button | Nice | S | Files | the sdl3 binding has `setWindowProgressValue` |
| A7 | Image | Save to a file or memory | Nice | S | Files | `graphics/image.nim` only loads |
| A8 | Canvas | Paths, gradients, transforms, printing | Nice, planned | L | Editor | `graphics/canvas.nim` |
| A9 | SimpleChart | Pie series | Nice, planned | S | DB | `ChartKind` |

**Skip:** Ribbon, `TButtonGroup`, `TCategoryButtons`, owner-drawn menus.

### Fonts and emoji

| ID | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|
| X1 | Colour emoji at text size | Must | M, uncertain | IRC | `graphics/font.nim`, comment on `NotoColorEmoji.ttf` |

Confirmed with SDL_ttf 3.2.2 and the installed Noto Color Emoji: labels containing emoji came out 128 px high at font sizes 12, 16, 24 and 40. Without that font, 😀 falls back to a readable monochrome glyph. Newer emoji may show as boxes (not tested).

Two ways forward: scale emoji images inside nimvcl, or bundle a scalable emoji font. SDL_ttf gained support for SVG colour fonts, but the installed build does not link the library it needs. This needs a short experiment first.

## 5. Dialogs, application and non-visual

`Timer`, `ImageList`, `ActionList`, `ColorDialog` and `FontDialog` are complete. `TrayIcon` and `Notifier` cover the IRC client on Linux.

| ID | Component | Gap | Rating | Size | Apps | Evidence |
|---|---|---|---|---|---|---|
| S1 | Application | Open a URL or file in its default app | Must | S | IRC, Files | no `openUrl`; the sdl3 binding has `openURL` |
| S2 | Form | Ask for attention (flash the taskbar button) | Must | S | IRC | no wrapper; the sdl3 binding has `flashWindow` |
| S3 | Application | Show a message box for an unhandled exception, as the VCL does | Must | M | all | `handleError` re-raises, which ends the loop |
| S4 | Clipboard | Images, HTML and file lists | Must, planned | M | Files | text only in `platform/sdlutil.nim` |
| S5 | Form | `keyPreview` and `onDropFiles` in the designer; drop position | Must | S | Files, Editor | part of F4; `FormDropFilesEvent` has no position |
| S6 | Form | Save and restore size, state and splitters | Nice | M | Settings | `windowState` and `win.position` exist; no helper |
| S7 | Application | Wait cursor for the whole app (`Screen.Cursor`) | Nice | S | DB | `cursor` is per control |
| S8 | Application | Events when the app gains or loses focus | Nice | S | IRC | only `Form.onActivate` and `onDeactivate` |
| S9 | Form | Hide the minimise or maximise button; opacity; full screen | Nice | S | Editor | none in `core/form.nim` |
| S10 | Form | Accept dropped text | Nice | S | IRC, Editor | `platform/events.nim` handles files only |
| S11 | SaveDialog | Default extension and selected filter | Nice | S | Editor | no `defaultExt` or `filterIndex` |
| S12 | Dialogs | Own button captions and "Don't ask again" (`TTaskDialog`) | Nice | M | Settings, Files | `messageDlg` has fixed buttons |
| S13 | Dialogs | Password and several fields in `inputQuery` | Nice | S | IRC, DB | one plain `string` value |
| S14 | Notifier | Make it a component for the palette | Nice | S | IRC | `Notifier` is not a `Component` |
| S15 | Notifier | Windows and macOS | Nice, planned | L | IRC | `platform/dbus.nim` loads D-Bus on Linux only |
| S16 | Application | Run `asyncdispatch` inside the event loop | Nice | M | IRC | no hook; workaround is a network thread and `runOnUi` |

**Skip:** MDI (docking and tabs), `TIniFile` and `TRegistry` (Nim's `json` and `parsecfg`), sockets (Nim's standard library), OLE, DDE, help files, gestures.

## Designer support

Every public visual control a user would place is registered and on NimRAD's palette. The exceptions are deliberate: columns, status panels, tab sheets, menu items, actions and tool buttons are made by their parents.

**F4, events and properties that work only in code:**

| Class | Not registered |
|---|---|
| Form | `onDropFiles`, `keyPreview` (NimRAD already lists this one) |
| ListBox | `onDrawItem`, `onData`, `count`, `onSelect`, `showClippedHints` |
| ComboBox | `onDrawItem`, `dropStyle` |
| ListView | `ownerData`, `itemsCount`, `onData`, `onEditing`, `onEdited`, `onSelectionChanged`, `onCustomDrawItem`, `onCustomDrawSubItem`, `showClippedHints` |
| TreeView | `onEditing`, `onEdited`, `onCustomDrawItem` |
| FileNameEdit, DirectoryEdit | `onBrowse`; `onValidationError` on FileNameEdit |

`ListBox.style = lbOwnerDraw` can already be picked in the inspector, but the event it needs cannot.

**Project-local classes:** confirmed. NimRAD's user guide lists it as a known limit, and "Custom controls in the designer" is on NimRAD's roadmap. Extending `RichView` means the IRC client does not depend on it.

## 6. Missing components

| ID | Component | Counterpart | Rating | Size | Apps | Note |
|---|---|---|---|---|---|---|
| K1 | LinkLabel | `TLinkLabel` | Nice | S | Settings | Workaround: `Label` with a hand cursor, or `RichView` |
| K2 | SearchEdit | `TButtonedEdit`, `TSearchBox` | Nice | S | Files, IRC | `Edit` with an icon and clear button |
| K3 | ShortcutEdit | `THotKey` | Nice | S | Settings, Editor | `parseShortcut` and `shortcutprofiles` exist |
| K4 | ValueListEditor | `TValueListEditor` | Nice | M | Settings, DB | After G1; `ObjectInspector` needs registered classes |
| K5 | Folder tree and file list | `TShellTreeView`, `TShellListView` | Nice | L | Files | After T1, V1, F5 and S4 |
| K6 | MaskEdit | `TMaskEdit` | Nice, planned | S–M | DB | On the roadmap |
| K7 | RangeSlider | none in the VCL | Nice, planned | S | Settings | On the roadmap |
| K8 | Form validators | none in the VCL | Nice, planned | S–M | DB, Settings | On the roadmap |

**Skip:** `TWebBrowser`, `TMediaPlayer`, `TAnimate` (heavy or obsolete), `TUpDown` and `THeaderControl` (built into other controls), `TLabeledEdit` (label plus edit), `TSplitView` (docking or a collapsible panel), `TColorBox` and font combos (existing pickers), an editable `TRichEdit`.

## Roadmap

The order of work, releases and decisions are in the [component plan](component-plan.md).

## Not confirmed

- `TControl.OnContextPopup`, `TScreen.Cursor`, `THotKey`, `TLabel.EllipsisPosition`, `ShowAccelChar`, `lbOwnerDrawVariable`, `TCategoryPanelGroup` and the components under Skip are from memory; I did not find or look up their documentation pages.
- SynEdit was compared from general knowledge, not its source.
- Nothing was tried on a real desktop. Tests ran headless on Linux, so S2, F8 and A6 may behave differently between Wayland, X11, Windows and macOS.

## Sources

- Delphi: [TPageControl](https://docwiki.embarcadero.com/Libraries/Athens//en/Vcl.ComCtrls.TPageControl_Properties), [TListView.GroupView](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.ComCtrls.TCustomListView.GroupView), [TListColumn.AutoSize](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.ComCtrls.TListColumn.AutoSize), [TTreeNode.MoveTo](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.ComCtrls.TTreeNode.MoveTo), [TTreeView.CustomSort](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.ComCtrls.TCustomTreeView.CustomSort), [Vcl.Grids](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.Grids), [TValueListEditor](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.ValEdit.TValueListEditor), [TDateTimePicker.Kind](https://docwiki.embarcadero.com/Libraries/Athens/en/Vcl.ComCtrls.TDateTimePicker.Kind), [TButtonedEdit](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.ExtCtrls.TButtonedEdit), [TLinkLabel](https://docwiki.embarcadero.com/Libraries/XE6/en/Vcl.ExtCtrls.TLinkLabel), [TToolButton.DropdownMenu](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.ComCtrls.TToolButton.DropdownMenu), [TTaskDialog.VerificationText](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.Dialogs.TTaskDialog.VerificationText), [TOpenDialog.DefaultExt](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.Dialogs.TOpenDialog.DefaultExt), [TPopupMenu.PopupComponent](https://docwiki.embarcadero.com/Libraries/Athens/en/Vcl.Menus.TPopupMenu.PopupComponent), [TEditCopy](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.StdActns.TEditCopy), [TApplication.HandleException](https://docwiki.embarcadero.com/Libraries/Sydney/en/Vcl.Forms.TApplication.HandleException), [TApplication events](https://docwiki.embarcadero.com/Libraries/Athens/en/Vcl.Forms.TApplication_Events)
- TRichView: [FormatTail](https://trichview.com/help/idh_trichview_formattail.html), [DeleteParas](https://mail.trichview.com/help/idh_trichview_deleteparas.html)
- Virtual TreeView: [features](https://www.jam-software.com/virtual-treeview/features.shtml)
- SDL_ttf: [SVG colour fonts](https://discourse.libsdl.org/t/sdl-ttf-added-support-for-ot-svg-fonts-like-noto-color-emoji/57357)
