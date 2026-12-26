# Component plan

> This plan records the work shipped together in [nimvcl 0.11.0](../../CHANGELOG.md#0110---2026-12-26). The numbers 0.11 to 0.16 below are stage labels. See [Progress](#progress) for the outcome of each stage and the [roadmap](roadmap.md) for remaining work.

The work behind the [component audit](vcl-audit.md): all 94 gaps found there, plus the items already on the [nimvcl roadmap](roadmap.md). IDs such as R1 are defined in the audit. Agreed on 25 December 2026.

**Goal:** every component on the NimRAD palette does what a Delphi user expects, with its properties and events in the Object Inspector.

## Decisions

| Topic | Decision |
|---|---|
| Rich text | Extend `RichView`; no separate `ChatView` |
| `FloatSpinEdit` | Changes to `float64` |
| Scope | Everything rated Must or Nice. Items under **Skip** in the audit stay out |
| Priorities | General usefulness of the library. The IRC client was only a test case |
| Unhandled errors | As [below](#errors-in-handlers-and-nimony) |
| Publishing | Everything stays local until all stages are done: no push, no version change. One release at the end |

## Stages

Six stages, each finished and usable before the next starts. They were first drafted as releases and keep those numbers; none is published on its own. Changes that break code come first, so NimRAD adapts once.

| Stage | Theme | Size | Why here |
|---|---|---|---|
| 0.11 | Everyday behaviour | Many S, few M | Touches every control; holds the known breaking changes |
| 0.12 | Rich text and selection | M | One connected piece of work |
| 0.13 | Lists, trees, drag and drop | M | Drag and drop is shared by lists, trees and tabs |
| 0.14 | Data entry | M | Cell editors before binding |
| 0.15 | Editor and settings | L | Word wrap is the largest single change |
| 0.16 | Graphics, files and platforms | L | Largest pieces, least needed day to day |

0.13 and 0.14 can swap. 0.16 can be split if it grows.

### 0.11: everyday behaviour

| Package | Items | Notes |
|---|---|---|
| 11a Designer registration | F4, S5, G3, C4, O2 | Starts with the registration test described under [Done means](#done-means) |
| 11b Values | N1, N2 | N1 breaks code using `float32` variables |
| 11c Errors | S3 | Changes the default; see below |
| 11d Context menus | F3, then F2 | New properties and events only; `onPopup` keeps its signature, which NimRAD uses in many places |
| 11e Text controls | M1, M2, M4, M5, E1, E2, E4, E5, L1, L2 | |
| 11f Application and form | S1, S2, S7, S8, S9, S10, S11 | Also the drop position from S5, as a new property so the event keeps its signature. S2 and S9 need a desktop check |
| 11g Feedback and bars | A1, A2, A3, A4, A5 | A1 is a bug: the indicator never animates |

### 0.12: rich text and selection

| Package | Items | Notes |
|---|---|---|
| 12a Layout per block | R1, then R2 | Highest risk of the release; settle it first |
| 12b Runs and keyboard | R3, R5, R6, R7, R9, R11 | |
| 12c Selection | F1, R4, D1, F8 | One shared selection helper for `RichView` and `DiffView` |
| 12d Find and images | R8, R10 | |
| 12e Emoji | F6, X1 | X1 starts with an experiment and may be dropped |
| 12f LinkLabel | K1 | |

### 0.13: lists, trees, drag and drop

| Package | Items | Notes |
|---|---|---|
| 13a Drag and drop | F5 | Design first; used by 13b, 13c and 13d |
| 13b Trees | T1, T2 | |
| 13c Lists | V1, V2, V3, V4, B2, F7 | V3 and V4 last |
| 13d Tabs and containers | P1, P2, P3, P4 | |
| 13e Clipboard formats | A7, then S4 | Copying an image needs A7. `Application.clipboard` stays a `string`; other formats get their own procs. FFI code: extra review |

### 0.14: data entry

| Package | Items | Notes |
|---|---|---|
| 14a Shared base for edits with a button | roadmap refactoring | Before 14b and 14c |
| 14b Dates | N3, N4, N5, month paging | |
| 14c New edits | K2, K3, K6, E3 | |
| 14d Grid editors | G1, G2, then K4 | K4 reuses the cell editors. G2 adds a new event and G1 a new property, so `SetEditTextEvent` and `editor` keep their types |
| 14e Validation and ranges | K7, K8 | |
| 14f Data binding | B1, O1, then G4 | Design first; needs G1 |

### 0.15: editor and settings

| Package | Items | Notes |
|---|---|---|
| 15a Slimmer `CodeEdit` | roadmap refactoring | Before word wrap |
| 15b Word wrap | C1 | Folding already maps lines to rows, but one line is always one row; wrapping changes that everywhere |
| 15c Editor features | C2, C3, M3 | |
| 15d Dialogs and settings | S6, S12, S13 | |
| 15e Services | S14, S16 | S16 is tied to `asyncdispatch`, which Nimony does not have; keep it a small optional module |

### 0.16: graphics, files and platforms

| Package | Items | Notes |
|---|---|---|
| 16a Small additions | A6, A9 | |
| 16b Shared D-Bus module | roadmap refactoring | FFI code: extra review |
| 16c Drawing | A8 | Paths and gradients first, printing separately |
| 16d Tree columns and file views | T3, then K5 | K5 needs T1, V1, F5 and S4 |
| 16e Other platforms | S15 | Needs real Windows and macOS machines |

Other roadmap items (right-to-left text, performance budgets, the remaining refactorings) stay on the roadmap.

## Errors in handlers and Nimony

**Today:** an exception that leaves a handler ends the program. A Defect, such as an index error, is only logged. NimRAD already replaces this with its own message box.

I tested the equivalent with Nimony 0.6.4:

| Case | Result |
|---|---|
| Handler without `{.raises.}` calls something that can fail | Does not compile until the error is caught |
| Event type declared `{.raises.}` | Works, but every handler must then be marked `{.raises.}` too; a plain one is rejected |
| Index out of range | Ends the program, even inside `try` |
| Error objects with a message (`{.raises: MyErr.}`) | Work |

So under Nimony an ordinary handler cannot leak an error, and a bug such as an index error cannot be turned into a message box. The Delphi safety net exists only on Nim 2. What carries over is a simple way to show an error the handler has caught.

**Design for S3:**

1. **Add `Application.showError(message, details = "")`.** It takes strings, not an exception, so it works the same on both compilers. This becomes the documented way to report a caught error.
2. **On Nim 2, unhandled exceptions and Defects call it and the loop continues.** `onException` still overrides this.
3. **Keep event types plain**, without `{.raises.}`, so handlers stay simple after the port.
4. **Use SDL's own message box,** which does not depend on nimvcl's state being intact. Close popups and release the mouse first. Show one box at a time; an error raised meanwhile goes to stderr.
5. **Show a repeating paint error once per window.** A failed paint always asks for a repaint, so without this the box would return forever. A successful paint resets it.
6. **Only log during shutdown.** `shutdown` reports its first error after SDL has closed, when no box can be shown.
7. **UI thread only.** A call from another thread is passed on through `runOnUi`.
8. **One switch to re-raise everything,** replacing `reraiseDefects`. The tests turn it on, and it needs changes in `tcore`, `tform` and the eleven files that use the current switches. Without a real display, errors are logged and no box opens. Tests can also replace the box.

A Defect can leave data half changed, so its box should advise saving and restarting.

**New code in general:** keep errors as return values or strings at the public edge, avoid `strformat`, macros and new global variables where practical, and follow the Nimony-ready rules in `AGENTS.md`.

## Design notes for the risky parts

- **R1:** keep a layout and height for each block. `document=` still replaces everything; `appendBlock` lays out one block, and a width change marks blocks for a new layout. Target: adding one block at 10,000 blocks takes under 1 ms (90 ms today), with the visible text not moving. Trim old blocks in batches, so the cost of moving the rest is spread out.
- **F1:** a position is block, run offset; the helper handles mouse, keyboard and copy, and each control supplies hit testing and text. It must not depend on `RichView`.
- **F5:** VCL names: `beginDrag`, `onDragOver` with an accept flag, `onDragDrop`, `onEndDrag`. Payload is the source control. It works between forms, scrolls at the edges, and Escape cancels.
- **G1:** the grid asks for an editor kind per column or cell (text, list, checkbox, button). Drop-down editing reuses `ComboBox`.
- **G4:** plain Nim objects and sequences with change notification, not a `TDataSet`. A short design needs your approval before code.
- **C1:** a row index that allows several rows per line, combined with folding. Must stay fast in the huge-file tests, and cost nothing when wrap is off.

## Design for data binding (14f)

Approved on 25 December 2026, with databases to be kept in mind (see below). The model is ordinary Nim data. There is no `TDataSet`, no connection and no table class.

```nim
type Person = object
  name: string
  age: int
  active: bool

let people = newDataList(@[Person(name: "Ada", age: 36, active: true)])
form.peopleSource.data = people          # a DataSource placed on the form

# in the designer, or in code:
nameEdit.dataSource = form.peopleSource
nameEdit.dataField = "name"
grid.dataSource = form.peopleSource      # shows every row
```

| Part | What it is |
|---|---|
| `DataList[T]` | Holds a `seq[T]` of objects or ref objects and tells who listens about changes: `add`, `insert`, `delete`, `list[i] = x`, `changeRow(i, proc)`, `rowChanged(i)` after changing a ref object directly, `objects = @[...]` |
| `DataSource` | Non-visual component on the palette. Has the list, the current row (`index`), `first`, `prior`, `next`, `last`, `append`, `delete`, `isEmpty`. Events: `onIndexChange`, `onDataChange`, `onValidate` (may refuse a value) |
| `dataSource`, `dataField` | Two properties of every control that has a value: the edits, `Memo`, `CheckBox`, `ComboBox`, `ListBox`, dates, sliders and so on. `Label` shows a field without changing it |
| Grid | `StringGrid.dataSource` shows all rows, `dataFields` picks the columns (empty: all). It reads the list directly, so 100,000 rows cost nothing extra. The selected row and `index` follow each other. Cell editors and `onValidateCell` work as usual |
| `ListView` | Same as the grid, but for showing only |
| Lookup | `ComboBox` and `ListBox` get `itemValues` beside `items`: the list shows a name, the field stores the key |

How it behaves:

1. **Fields** are found by name at compile time (`fieldPairs`), not with run-time type information or a macro. Strings, integers, floats, `bool` and enums work, and `distinct` or nested types are left out. Values cross as text, with dates as `YYYY-MM-DD`.
2. **Writing** happens when the user leaves an edit or picks something, not for each key. The application's own `onChange` and `onExit` stay free. `source.commit()` writes the edit that has the focus, for a Save button.
3. **A value that does not fit** (such as "abc" for an `int`) or that `onValidate` refuses is not stored. The control keeps its text and shows the reason with the red frame of the validators.
4. **No edit mode, no Post or Cancel.** To allow Cancel, bind a copy of the object and store it on OK.
5. **No current row** (an empty list): bound controls are empty and disabled for input.
6. **Wrong field names** are reported once, with the names that exist. In the designer nothing is bound; it only stores the two properties.

Left out: filtering, sorting inside the source, master-detail and databases. A query result is just a `seq` of objects.

**Databases come later,** possibly more than one kind; which ones suit nimvcl needs research first. So this package must leave room for them:

- `DataSource`, the controls and the grid use only a small base type, `DataRows` (row count, field names, read and write a field as text, insert and delete a row, change notices). `DataList[T]` is the first kind; a database table or query becomes another, without changes to the controls.
- `DataRows` is told when a changed row is left or `commit()` is called, and may refuse. A database then saves a whole row at once instead of each field.
- Rows are read when needed, so a large table does not have to be in memory. An empty value and a database `NULL` must stay distinguishable in `DataRows`.
- Nothing from a database library is imported by nimvcl itself; each one goes in an optional module.

## Design for word wrap (15b)

A **line** is what the text has between line breaks. A **row** is what is drawn at one height. Everything in `CodeEdit` that turns a height into text, or back, goes through two procs, `rowSpan(row)` (line, part of the line, indentation) and `posRow(pos)`, whether wrap is on or not.

- **`controls/wrapmap.nim`**, without SDL: `wrapLine` finds the breaks of one line, and `WrapMap` keeps the number of rows of each line, with a Fenwick tree over the lines that are not folded. A lookup or a changed line costs O(log n); a new line or a fold rebuilds the tree, which is a few milliseconds for a million lines. The breaks are not stored; they are worked out again for the lines in view.
- **Exact, not estimated.** All lines are counted when the width, the font or the tab width changes. A line that is surely short enough is recognised from its length, so this stays fast: 28 ms for 500,000 lines.
- **Where a line breaks:** after a blank, next to a CJK character, or anywhere in a word longer than a row. One blank may stick out at the right. Further rows start at the indentation of the line, at most half a row.
- **Caret:** a position between two rows belongs to the lower one. Up and Down go by rows and keep their x. End goes to the end of the row, before its last blank, and pressed again to the end of the line; Home works the same way. A selection made with the mouse may include the last character of a row.
- **Scrolling:** no horizontal scrolling. When the breaks change, the row at the top of the view stays there.
- **Gutter, folding, pinned headers:** number, markers and fold arrow are on the first row of a line, the "..." of a folded header on its last. The current line is marked over all its rows. A pinned header shows its first row.
- **Search marks, decorations, selections, brackets** are cut at the rows. The **minimap** shows rows.
- **IME:** the line being composed is wrapped with the composition in it.
- **Off costs nothing:** without wrap there is no map, and `rowSpan` is the old calculation.

## Done means

An item is finished when:

- it works by mouse and keyboard, disabled and in light and dark themes, where these apply;
- properties and events are registered and work in the Object Inspector and form files;
- it has a headless test for behaviour, and the documentation and changelog are updated;
- it can be tried in the showcase example;
- it is Nimony-ready (see [above](#errors-in-handlers-and-nimony));
- a new component also has its own NimRAD icon, palette entry, search words and import entry.

**Icon test (first NimRAD change):** NimRAD shows nothing at all when a component has no icon. A test will require an icon for every class on the palette, and fail when a new one reuses another's shape. All 66 have an icon today, but 12 shapes are shared, such as `DiffView` with `Splitter`; drawing separate ones is optional. New icons are needed for K1 to K7 and S14 (K5 is two components).

**Registration test (11a, first):** a test compares each component's public properties and events with the registry. A missing one must be registered or listed as a deliberate exception with a reason. This stops F4 from coming back.

**Desktop check:** the audit was headless only. Each stage ends with a short checklist for you to try on your desktop, since headless tests cannot judge things like attention flashing, dragging or emoji.

## How the work runs

- One local branch in each repository, one commit per item, packages in the order shown. Packages run in parallel only when they touch different files.
- Targeted tests while working. After each stage: the full debug and release suites, the warning check, NimRAD's tests, the Windows run, a review, a local tag and a backup (`git bundle`) for another drive.
- The changelog is written as items are finished. All stages were released together as 0.11.0.
- At the end: push, open the pull requests, fix what CI finds, set the version once, and release nimvcl before NimRAD.

### Trying it on Linux

The installed `nimrad` stays as it is, so there is always a stable one. `nimble install` is not used for development: both the released and the unfinished nimvcl would be 0.10.1.

A script builds a separate `nimrad-dev` from the two local branches. NimRAD builds projects with the nimvcl it was compiled against, unless the project names its own, so apps made in `nimrad-dev` use the new components. The two branches live in one folder as `nimvcl` and `NimRAD`, which NimRAD's `config.nims` already expects.

### Trying it on Windows

The `win11` virtual machine on this computer can replace the Windows CI job and do more, because it has a real desktop.

1. **Once (done):** SSH access with a key made for this machine. Nim 2.4.4, its C compiler and Git were already installed. Everything else lives in `C:\nimvcl-test`: the SDL files CI uses, Graphviz, the Nim packages and copies of the projects.
2. **After each stage:** `scripts/test_windows.sh` sends the current nimvcl commit over the virtual network, runs the test suite headless and brings the logs back. It takes about ten minutes; give test names to run only those. NimRAD still has to be added.
3. **On the desktop:** a script, still to be written, builds the showcase and `nimrad-dev`, to be tried by hand. Screenshots can be taken from Linux.

**Baseline, 25 December 2026:** all 103 test files of 0.10.1 pass there, and the showcase opens and draws correctly on the desktop. A failure from now on comes from new work. To open a window from SSH, start the program from a scheduled task of the signed-in user; `virsh screenshot win11` then shows it.

macOS stays untested until the final CI run.

| Work | Who |
|---|---|
| Design, 11c, 12a, 13a, 14f, 15b, final decisions | Opus |
| Well-defined packages | Gemini Helium, medium |
| Repetitive registration and documentation edits | GPT-6 Luna, medium |
| Review of Opus's code and of each stage | Gemini Neon, medium; high for risky parts |
| Second review of FFI code (13e, 16b, 16e) | GPT-6.3 Astra, low |

Opus reviews Helium's work, so nobody reviews their own code.

## Keeping token use low

The work runs on subscription limits, so context size matters as much as the amount of code.

- **A new main thread for each stage,** and sooner if it grows long or has been idle for hours. It starts from this file, `AGENTS.md` and the git log, never from the old conversation.
- **This file is the handover.** After each package, update [Progress](#progress) with what is done, decisions made and what is next.
- **Package size decides who works.** A helper starts cold and reads the code again, so small items are done directly or grouped into one brief. One helper does a whole package, not one item.
- **Complete briefs:** goal, files, limits and the tests to run, so a helper does not have to search.
- **Short reports:** helpers return the outcome, `git diff --stat` and failures, not code or logs.
- **Quiet output:** test runs print only a summary and failing lines; full logs stay in files.
- **Read parts, not whole files.** `codeedit.nim` alone is nearly 4,000 lines. Use symbol search first.
- **Review diffs once per package,** at the effort in the table above. A second review is only for the risky parts.
- **Full suites once per stage;** targeted tests in between. Running tests costs few tokens, reading their output does.
- **Spread the load:** Helium and Luna do most of the building, so the Claude limit is kept for design and decisions. If a provider runs out, stop and say so instead of switching silently.

## Progress

| Stage | State | Notes |
|---|---|---|
| Planning | Done | Windows baseline is clean |
| 1 (0.11) | Done, desktop check passed on Linux | All packages, 11a to 11g. Debug, release and Windows: 104 tests each; NimRAD's tests and the warning check are clean; reviewed |
| 2 (0.12) | Done, desktop check passed on Linux | All packages, 12a to 12f. Tests pass on Linux (debug, release) and Windows; NimRAD's too. The review's 16 findings are fixed |
| 3 (0.13) | Done, desktop check passed on Linux | 13a to 13e, except ListView groups (V3). Tests pass on Linux (debug, release) and Windows; NimRAD's too. The findings of three reviews are fixed |
| 4 (0.14) | Done, desktop check passed on Linux | 14a to 14f, except ListView groups (V3). Tests pass on Linux (debug, release) and Windows; NimRAD's too. The 13 findings of the last review are fixed |
| 5 (0.15) | Done | Passed the desktop check, which found that the status bar's size grip was only drawn; it works now |
| 6 (0.16) | Done | 16a to 16e; `Notifier` on macOS is untested, as there is no Mac. Tests pass on Linux (debug, release) and Windows; NimRAD's too. The findings of the reviews are fixed |

### Decisions made in stage 1

- **Registration test:** `tests/tregistration.nim` fails for any public property or event that is neither registered nor listed there with a reason. Every later stage gets it for free.
- **Errors (S3):** as designed. The same error repeated within a second is not shown again. Tests are compiled with `-d:nimvclReraiseErrors` (`tests/nim.cfg`).
- **Edit menu (F2):** a menu of a parent control goes before the standard edit menu, as it did before. Paste is only disabled for an empty clipboard when the menu opens; an `Action` does not ask the clipboard, which can be slow on X11.
- **Edit actions:** one property, `Action.editCommand`, instead of a class per command as in the VCL. The collection editor then needs no second kind of action.
- **`borderIcons` (S9):** works on Windows only. SDL has no call for it, and Wayland has no protocol.
- **`SaveDialog.defaultExt` (S11):** the system's dialog asks about overwriting the name as typed, so nimvcl asks again when the completed name exists.
- **Design mode:** `prepareForDesign` is a method of `Component`. A component with a timer or a native resource overrides it; NimRAD needs no change for a new one.
- **Fixed in stage 2:** a `FloatSpinEdit` with `minValue` above `maxValue` loaded with another value. The other limit now moves along, as in `SpinEdit`.
- **Trying it:** `examples/window_demo.nim` for errors, application and form; the showcase for the rest.

### Decisions made in stage 2

- **Layout (R1, R2):** blocks are in a queue and each is laid out relative to its own top, so nothing is trimmed in batches: `maxBlocks` is exact and costs nothing extra. Adding a block at 10,000 blocks takes 0.1 ms. On a new width, blocks whose lines still fit are not laid out again.
- **Selection (F1):** `TextView`, a base class of `RichView` and `DiffView`, instead of a separate helper. A descendant overrides four methods. A position is a block and a byte index in its plain text. Find is in the same class, so `DiffView` has it too.
- **Unread marker (R7):** one marker line that belongs to the view (`setMarker`), not a kind of block, so an application does not have to follow its index while old blocks go.
- **Keyboard (R5):** Up and Down scroll and stop at links on the way; Left and Right go from link to link. The view takes the focus whenever it has text.
- **Colour emoji (X1):** the experiment worked, in `RichView` only. SDL_ttf cannot scale the font's bitmaps, so `graphics/emoji.nim` scales them and `RichView` places them like images. `Edit`, `Memo` and `Label` would need the text engine to mix images into a line; they keep the plain symbols.
- **LinkLabel (K1):** its text uses `<a href="...">`, as the VCL's does.
- **Index in code (F6):** caret moves go by whole characters as seen; `setCaret` and `select` in code can still point inside one.
- **Trying it:** the showcase, page Rich document, tab Chat log.

### Decisions made in stage 3

- **Drag and drop (F5):** one manager in `core/dragdrop.nim` behind the input router; the events are fields of `Control`. A control without `onDragOver` is passed over and its parent asked, unlike in the VCL, because controls such as `SpinEdit` have inner controls.
- **Other forms on Wayland:** a program does not know where its windows are, so a drop outside is completed when another form sees the mouse right after the release. There is no `onDragOver` before that.
- **Clipboard (S4):** on Windows SDL takes only text here, so HTML, files and pictures (PNG and a plain bitmap) go through the Win32 API. Checked against `wl-copy` and `wl-paste` on Wayland and X11, and against .NET on Windows. macOS relies on SDL and is untested.
- **Image files (A7):** PNG, JPEG and BMP. WebP needs SDL_image 3.4, which not every supported system has.

- **ListView groups (V3):** not built. Group headers would change every place that maps rows to pixels, so it is a package of its own.
- **Trying it:** the showcase, page Lists & trees; its last tab has dragging between lists and windows, and pictures on the clipboard.
- **From the desktop check:** the line between the Object Inspector's columns is easier to grab, and NimRAD remembers the width. A picture *file* copied in a file manager is not a picture on the clipboard: `clipboardImage` is nil and `clipboardFiles` has its path. The showcase pastes both.

### Decisions made in stage 4

- **`EditBase`:** the common part of the edits with a button or a mask. A composite control tells its links about lost focus itself (`notifyLeft`).
- **Dates (K4, K5):** typing is lenient (dots, month names, two-digit years), and text the user did not touch never changes the value, so hidden seconds stay. The first day of the week comes from the system; the macOS code for it is untested.
- **MaskEdit (K6):** the VCL's mask letters. Every change reports once, and paste, cut and undo keep the mask.
- **Suggestions:** the list closes on Enter, and Enter still reaches the default button when nothing was chosen.
- **Data binding (14f):** as designed: every change is saved when its field is left, with no Post or Cancel. `DataRows` is the only thing `DataSource` knows about the data; `DataList` keeps objects in memory.
- **Databases, later:** wanted, perhaps more than one kind, after research. A database becomes another `DataRows` descendant in a module of its own, so nimvcl itself gets no database dependency. Reading rows only when shown, and transactions, are to be settled then.
- **Popups without focus:** they still get the keys, as code completion needs. The suggestion list sets `PopupWindow.inputToOwner`, so the edit keeps them.
- **`tcrud`:** its time limits can fail when several suites run at once; run it alone before looking for a slowdown.
- **Design mode:** a bound control keeps its own text and the grid its columns in the designer; nothing is bound there.
- **Trying it:** the showcase, page Data entry, tabs Fields, Grids and Data binding.

### Decisions made in stage 5

- **Word wrap (C1):** as designed above. Without a window glyphs are estimated, so the rows are counted again once they can be measured.
- **Encodings (C2):** an 8-bit encoding is never guessed; the program names it (`loadFromFile(path, encoding)`). UTF-16 always ends up recognizable: a file that would not be without its mark is saved with one. `text=` means UTF-8.
- **Completion (C3):** one list for a handler, late answers and words nearby. Late answers count only for the word last asked about. NimRAD keeps its own completion for now.
- **Memo find (M3):** Replace All changes nothing when the result would pass `maxLength`.
- **`FormStorage` (S6):** a file it cannot read is never written over. It rewrites the INI file without its comments, so it should have a file of its own.
- **`TaskDialog` (S12):** own buttons give `mrOk` and `buttonIndex`; Escape always cancels.
- **`Notifier` (S14):** connects at the first notification; Linux only.
- **`asyncloop` (S16):** a module of its own that `import nimvcl` leaves out. On Linux and macOS a thread watches the dispatcher; Windows looks every 15 ms while something is pending.
- **Trying it:** the showcase, page Editor & dialogs; the window itself uses `FormStorage`.

### Decisions made in stage 6

- **Taskbar progress (A6):** the SDL functions are looked up at run time, because SDL before 3.4 lacks them. Whether the button shows it is up to the desktop.
- **D-Bus:** `platform/libdbus.nim` is the only binding; notifications, tray and accessibility use it, each with a connection of its own.
- **Paths (A8):** filled on the CPU, so they look the same with every renderer; plain shapes keep the faster way they had. Text that is turned goes the same way.
- **Pie (A9):** built after the paths, which draw it.
- **Printing:** a page is a picture, in the PDF file too, so its text cannot be selected. `lp` prints on Linux and macOS, GDI on Windows. Tests use a stand-in for `lp`, and "Microsoft Print to PDF" into a file; nothing was printed on paper.
- **PDF on Windows:** the SDL_image there writes PNG files with transparency only, which a PDF file cannot take over, so `pdf.nim` compresses those pages itself.
- **Tree columns (T3):** the names of `ListView`. There is no `stretch` and no moving of columns with the mouse. In `nodeLines` and form files a tab now starts a sub-item.
- **Folder views (K5):** `ShellTreeView` and `ShellListView` only read the disk. Opening, renaming and dropping files is left to the program. Folders are read on the UI thread and not watched. In the designer they do not publish the items and columns of `TreeView` and `ListView`.
- **Notifier on Windows (S15, 16e):** WinRT toasts, called without headers. The handlers run on threads of Windows, so they only fill a mailbox that `poll` empties. Tried on the desktop of the Windows 11 machine: button, click on the toast, time limit, replacing and closing.
- **Notifier on macOS (S15, 16e):** no Mac was available. It uses `osascript`: no buttons, and `onClosed` goes by time. `UNUserNotificationCenter` needs a signed bundle and stops other programs, so it waits until somebody can try it on a Mac.
- **Trying it:** the showcase: page Painting, tab Paths, charts and printing; page Lists & trees, tabs TreeView and Files; page Ranges for the taskbar button.
