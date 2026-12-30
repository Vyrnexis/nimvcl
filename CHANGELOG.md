# Changelog

All notable changes to nimvcl are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/). Before 1.0 the API can still change
between minor versions.

## [Unreleased]

## [0.11.5] - 2026-12-31

### Added

- Left mouse-down events now carry `ssTriple` on the third and subsequent
  presses ([#43](https://github.com/Vyrnexis/nimvcl/issues/43)). Only the
  second press triggers `onDblClick`. Handler signatures are unchanged.
  Recompile binary consumers because `ShiftState` now occupies two bytes.

### Fixed

- Cutting a folded block keeps its hidden lines on the clipboard. Copying
  a selection resets whole-line paste mode. Search stops if a callback
  changes the document.
- Menus, tabs and toolbars respect disabled states. Lists, trees and grids
  handle selection, double clicks and cancelled drags more consistently.
- Designer operations preserve selection and mouse capture across callbacks.
  Component ownership rejects cycles. Timer and window cleanup handle
  failed starts, modal resets and closed windows.
- Form files retain editor language, encoding, line endings and value-list
  column widths. The NIF writer preserves dotted names and digit separators
  and reports invalid values, inheritance and linked frames before saving.
- Property lookup and default values stay current after registration changes.
- Rendering validates pixel buffers and refreshes cached textures after
  image edits or surface resizes.
- `Image.saveToFile` now reports delayed write failures and replaces regular
  files atomically. This requires write access to the containing directory.
  Other hard links keep the previous contents.

### Performance

- Search scans lines without copying them. Regex compilation avoids repeatedly
  copying earlier alternatives.

## [0.11.4] - 2026-12-27

- `registerStandIn` / `removeStandIns` / `isStandIn` (`dsl/props`): a designer
  can load a form with classes only its program has, as their registered base,
  and save it without losing anything; `unknownProps` lists what the base cannot
  take.
- `FormDesigner.locked`: Lock Controls.
- `FormDesigner.tabOrderMode`: badges with the tab order, numbered by clicking;
  `onTabOrderModeChanged`.
- `Component.designClass` marks a stand-in object.

## [0.11.3] - 2026-12-27

### Fixed

- Printing on Windows: when the printer's driver does not take the orientation,
  paper or number of copies, `Printer.endDoc` raises "The printer does not accept
  these settings". The document was printed with other settings before. A printer
  without settings still prints one portrait copy on the paper that is in it.
- `CodeEdit`: a click, or the mouse over a word, in a line with emoji, combining
  accents and wide characters side by side hits the character under it, not a
  neighbour.
- `RadioGroup`: a shorter list of `items` without the chosen row chooses nothing,
  as in a `ComboBox`, instead of its last item.

## [0.11.2] - 2026-12-27

- `core/fdwatch`: `watchFd(fd, onReady)` runs a handler on the UI thread when a
  descriptor can be read, without a polling timer (Linux; nil elsewhere).
- On Linux `TrayIcon` and `Notifier` answer the desktop as soon as it asks instead
  of ten and five times a second. A tray icon with a `popupMenu` still compares
  the menu ten times a second.
- `AtspiBridge`, `Sni`, `DbusNotifier` and `NotifierBackend` have `pollFd` and
  `hasPending` for `watchFd`. A screen reader reads a window about sixty times
  faster than with a 100 ms timer.
- An application without windows, such as one started in the tray, no longer wakes
  every millisecond (Linux and BSD).
- Tray menu icons are read from their file again only when it has changed, and
  setting a caption, state or icon an entry already has does nothing.

## [0.11.1] - 2026-12-27

- `RichView.selectedLinkBounds()` gives the vertical bounds of the link Enter
  would open, so a scrolling page can keep that link visible.

## [0.11.0] - 2026-12-26

### Breaking changes

- `CodeEdit.encoding` is now a writable property of type `TextEncoding`
  (`teUtf8`, `teUtf16LE`, `teUtf16BE`, `teWindows1252`, `teLatin1`, `teLatin9`)
  instead of a read-only `string`. Use `encodingName(ed.encoding)` for the
  display name.

- `FloatSpinEdit`: `value`, `minValue`, `maxValue` and `increment` are `float64`
  instead of `float32`, so 1234567.89 keeps its cents. Change variables declared
  as `float32`, or convert with `float32(edit.value)`.
- An exception that leaves an event handler no longer ends the program. Its
  message is shown in a box and the program goes on, as in the VCL; a Defect,
  which was only logged, is shown too. Set `Application.reraiseErrors = true`, or
  compile with `-d:nimvclReraiseErrors`, for the old behaviour, for example in
  tests that expect a failed assertion in a handler to fail the test. It replaces
  `reraiseDefects`, which still works but is deprecated and now covers all errors.
  `Application.onException` works as before.
- Text controls (`Edit`, `Memo`, `CodeEdit` and the edits inside other controls)
  show an edit menu on a right click when neither they nor their parents have a
  `popupMenu`. `onContextPopup` with `handled = true` turns it off.
- `RichView` takes the focus whenever it has text, not only when it has links, and
  the paging keys, Home and End scroll it. Up and Down scroll and stop at links on
  the way; Left and Right go from link to link.

### Application and forms

- Optional `nimvcl/asyncloop` module (`useAsyncDispatch`, `stopAsyncDispatch`,
  `spawnAsync`) to run `std/asyncdispatch` sockets and timers on the UI thread
  inside the main loop and modal dialogs without spinning while idle.
- `Notifier` works on Windows and macOS. Windows 10 and 11 show toasts with
  buttons, an icon and both events (`platform/wintoast`); macOS shows a plain
  banner through `osascript` (`platform/macnotify`), written without a Mac to try
  it on. `nrExpired`, `nrDismissed`, `nrClosed` and `nrUndefined` name the reasons
  of `onClosed`. Closing the notifier inside its own callback is safe.
- `Notifier` is now a non-visual `Component` for the palette
  (`controls/notifier.nim`), wrapping `DbusNotifier` (`platform/dbus.nim`). It
  connects lazily on the first `notify`, polls automatically only while a
  notification is open (zero cost when idle), and adds `newNotifier(owner)` and
  `available()`. Existing `newNotifier(appName, appIcon)` code keeps compiling.

- Drag and drop between controls, also in different forms: `dragMode`, `beginDrag`,
  `onStartDrag`, `onDragOver`, `onDragDrop`, `onEndDrag`, `dragCursor`. Escape
  cancels, and holding near an edge scrolls. `Form.windowOrigin`.
- The clipboard holds more than text: `Application.clipboardImage`,
  `clipboardFiles`, `clipboardHtml` and `clipboardHas`, and `setClipboard` for one
  thing in several forms.
- `Application.showError(message, details)` shows an error you have caught, from
  any thread. `Application.onShowError` replaces its box.
- `Application.openUrl` and `openFile` open the user's default application.
- `Application.cursor` sets the mouse cursor for the whole application, and
  `Application.withWaitCursor: ...` shows the wait cursor while code runs.
- `Application.onActivate`, `onDeactivate` and `active`: the whole application
  got or lost the focus.
- `Form.flash` asks for attention by marking the taskbar button.
- `Form.opacity`, `Form.fullScreen`, and `Form.borderIcons` to take the minimise
  or maximise button off the title bar (Windows).
- `Form.onDropText` for dropped text, and `Form.dropPos`: where files or text
  were dropped.
- `SaveDialog.defaultExt` completes a name typed without an extension.
  `filterIndex` of the file dialogs tells which file type was selected.
- `inputQuery` gained a multi-field overload with `InputField` (including
  password masking and a `validate` callback) and `inputPassword`.
- `TaskDialog` component and `taskDlg` helper for rich modal dialogs with a
  main instruction, custom buttons (`&` mnemonics), common buttons, expandable
  details, and a verification checkbox.
- `FormStorage` component to persist form normal bounds, maximized state,
  splitters, and custom key/value pairs in an INI file with atomic writes and
  display clamping.

### Menus and actions

- `Control.onContextPopup`: a context menu is asked for, with the position; show
  your own, or none.
- `PopupMenu.popupComponent`: the control a shared menu opened for.
- `Action.editCommand` makes a ready-made Undo, Redo, Cut, Copy, Paste, Delete or
  Select All action for the text control that has the focus.
- `MenuItem.hint`, shown by a `StatusBar` with `autoHint` while the item is
  highlighted. A linked action passes its hint on.

### Drawing

- `Image.saveToFile` and `encode` write PNG, JPEG and BMP; `copy` and `flattened`.
- `Canvas.fillPath` and `strokePath` draw any shape (`PathData`): lines, Bezier
  curves, arcs, holes; lines with round or square ends, corners and dashes.
- Gradients: `linearGradient` and `radialGradient` for paths and as the fill of
  `fillRect`, `fillRoundRect` and `fillEllipse`.
- `Canvas.pushTransform` turns and scales everything drawn, text and images included.
- `Image.drawOn` draws on an image with a `Canvas`, without a window.

- `Printer` draws pages with a `Canvas` and prints them, or saves them as a PDF
  file. `PrintDialog` asks for the printer, paper, copies and pages.

### Controls

- `CodeEdit` built-in completion list (`controls/completion.nim`):
  `CompletionItem` (`text`, `insertText`, `detail`, `kind`), `onCompletion`,
  `onCompletionAccept`, `showCompletion()` / `showCompletion(items)` for async
  delivery, `hideCompletion()`, `completionVisible`, `autoComplete`,
  `autoCompleteMin`, `completionTriggers`, and bounded `wordCompletion` from
  nearby document identifiers. Word-wrap safe placement, keyboard and mouse
  navigation, single-step undo on accept, and Ctrl+Space left alone when no
  handler or `wordCompletion` is enabled.

- `CodeEdit` / `CodeModel` text encodings (`controls/textencoding.nim`):
  UTF-8, UTF-16 LE/BE, Windows-1252, ISO-8859-1 (Latin-1) and ISO-8859-15
  (Latin-9). `loadFromFile(path)` detects BOM and clear UTF-16 zero-byte
  patterns (never guessing an 8-bit encoding); `loadFromFile(path, encoding)`
  forces one; `LoadReport.encoding` reports it. Setting `encoding` marks the
  text modified without changing it. `saveToFile` and `saveCopyTo` write in
  `encoding` with a BOM when `hasBom` is set, and raise `IOError` naming line
  and column before writing or marking saved when a character cannot be
  encoded.

- `Memo`: find and replace (`find`, `findNext`, `findText`, `replaceCurrent`,
  `replaceAll` as one undo step with capture groups, `readOnly` and `maxLength`
  support), match highlighting (including matches spanning wrapped rows), F3 /
  Shift+F3 navigation, and `FindBar.memo` linking.
- `SimpleChart` draws pies with a legend (`chartKind = ckPie`), and `pointColors`
  gives each bar, dot or slice its own color.
- `ProgressBar.showInTaskbar` shows the progress on the form's taskbar button as
  well (SDL 3.4; Windows, macOS, and Linux desktops that support it).
  `Form.setTaskbarProgress` does it without a bar, also for paused and failed tasks.
- `ListView` and `ListBox`: drag-and-drop support with `dragStartsAt` (items only, excluding headers, check boxes, and empty space), `dragOver`, `dragDrop`, `dropTarget` (painted distinctly in light and dark themes and cleared on leave, refusal, and after drop), and deferred deselection for `dmAutomatic` multi-select.
- `DrawGrid` / `StringGrid`: `showClippedHints` (default true) and `clippedHint` show the full text of clipped cells in a tooltip on hover and keyboard focus.
- `ListBox`: `onMeasureItem(sender, index, height)` supports variable row heights cached in a prefix-sum index (works with virtual `count`/`onData` lists and 100,000 rows without linear scans); `remeasureItems()` discards the cache and asks again.
- `ListView`: `autoFitColumn(index)` sizes a column to its header and cells, and double-clicking the border at the right of a header does the same (with `ownerData` or more than 500 rows it samples around the visible rows). `ListColumn.stretch` shares the leftover report-view width among stretched columns, respecting `minWidth` and updating on resize and scrollbar changes. `allowColumnReorder` lets users drag report headers to reorder columns visually with an insertion mark, edge scrolling, Escape/capture-loss cancel, and `onColumnMoved`. Rubber-band selection works in multi-select mode when dragging from empty space (Ctrl toggles, Shift adds, Escape restores, scrolls at edges).

- `ListBox` and `ComboBox` keep a value (`itemValues`, `selectedValue`, such as a
  database key) and an object (`itemData`) with each item; `addItem` adds all three.
- `Control.valueText`, `setValueText` and `hasValue` read and set the value of any
  input control as text; a `ValueLink` follows it without using the events.
- `RangeSlider`: a slider with two thumbs for a range, with a smallest distance
  (`minGap`); the part between the thumbs can be dragged.
- `Validator` checks the value of a control (required, length, number, e-mail,
  date, pattern or your own rule in `onValidate`) and `validateAll(form)` all of
  them. `Control.errorText` shows a problem: a red frame, and the text as a hint.
- `DrawGrid` and `StringGrid`: cells can be edited with a drop-down list, a check
  box or a "..." button: `colEditors`, `colPickLists`, `onGetEditorKind`,
  `onGetPickList`, `onEditButtonClick`. `onValidateCell` corrects or refuses a
  value before it is stored; `endEdit` tells whether the edit ended.
- `TimeEdit`: a time field with up and down buttons that step the hour, minute,
  second or AM/PM at the caret; 12 or 24 hours, seconds, limits, and lenient typing
  ("930", "9:30 pm").
- `DateEdit` drops down a calendar (the button, Alt+Down or F4), and has
  `dateFormat`, `firstDayOfWeek`, `minDate` and `maxDate`. Typing accepts other
  separators, month names and two-digit years.
- `CalendarView` uses the month and day names and the first weekday of the system,
  and has `firstDayOfWeek`, `minDate`, `maxDate` and `onPick`. Today is outlined,
  and Page Up and Page Down change the month, with Ctrl the year.
- `dateSettings` holds the date and time names and formats of the system, and
  `formatDate`, `parseDate`, `formatTime` and `parseTime` use them.
- Data binding: a `DataSource` connects controls to a `DataList` of ordinary Nim
  objects. Every control with a value has `dataSource` and `dataField`, a `Label`
  shows a field, and `StringGrid` and `ListView` show all rows. Values are stored
  when a field is left; one that does not fit stays in the control with the reason.
  `DataRows` is the small interface behind it, for other storage such as databases.
- `Edit`: suggestions while typing, with `suggestions`, `suggestMode`,
  `suggestMinChars`, `maxSuggestions`, `onGetSuggestions` and `onSuggestionPicked`.
- `SearchEdit`: a search field with a clear button that searches after a pause.
- `ShortcutEdit`: records a key combination, also one that a menu would run.
- `MaskEdit`: an edit with a VCL input mask, such as `(000) 000-0000`.
- `Control.wantsKey` lets the focused control have a key before menus and actions,
  and `Control.inputBlocked` disables a control beside its `enabled`.
- `EditBase`: the shared base of `SpinEdit`, `FloatSpinEdit`, `DateEdit`,
  `TimeEdit`, `FileNameEdit` and `DirectoryEdit`, for edits of your own with buttons.
- `ValueListEditor`: a table of names and values, with an editor per name.
- `ComboBox.borderStyle`; `ComboBox.onKeyDown` now also gets the keys typed in
  its edit.
- `LinkLabel`: static text with clickable inline `<a>` links, keyboard navigation
  and `onLinkClick`.
- `Edit`, `Memo` and `CodeEdit`: primary selection support on Linux/BSD (X11,
  Wayland); selecting text publishes it and a middle click inserts it at the
  click without touching the clipboard.
- `Edit`, `Memo` and `CodeEdit`: caret movement, Shift selection, Delete,
  Backspace and mouse hits treat grapheme clusters (combining marks, variation
  selectors, skin tones, ZWJ sequences, flags, keycaps, tag sequences) as one.
- `Edit` and `Memo`: `alignment`; `modified`, true once the user has edited the
  text; and `hideSelection`, whether the selection is hidden without the focus.
- `Edit.onPaste` sees the clipboard text first and can change or refuse it.
- `Memo`: `insertText`, `replaceRange` and `selText=` change text from code as one
  undo step; `onSelectionChange`; `followEnd` stays at the end while text is
  appended, as in a log.
- `RichView` as a log or chat: `appendBlock` and `appendBlocks` add text without a
  new layout of the rest and without moving the view, `followEnd` stays at the
  end, and `maxBlocks` drops the oldest blocks. A new width keeps the first
  visible block in place.
- `RichView` text: colour and background per run, underline and strikeout, a
  hanging indent with a column for a time or a name, a marker line for new
  messages (`setMarker`, `markerText`), and `onLinkHover`. `markdown` sets the
  text, also in the designer.
- `RichView` and `DiffView`: text can be selected with the mouse and the keyboard,
  and copied. `selText`, `select`, `selectAll`, `onSelectionChange`.
- `RichView` and `DiffView`: `find` marks all matches and `findNext` goes through
  them. `FindBar.textView` links a find bar, also in the designer.
- `RichRun.image`: pictures between the text of a `RichView`.
- `RichView` shows emoji in colour, with the system's emoji font. `setEmojiFont`
  chooses another font or none.
- `Label`: `ellipsisPosition` shortens text at the end or in the middle of a path;
  `showAccelChar = false` shows `&` as it is.
- `DateEdit.allowEmpty`: the date can be left empty, with `clear` and `isEmpty`.
- `ToolButton` kind `tbsDropDown` with `dropDownMenu`: a button with an arrow part
  that opens a menu.
- `StatusBar`: `onPanelClick`, `onPanelDblClick`, and icons with `images` and
  `StatusPanel.imageIndex`.
- `Toast.duration` closes a toast by itself; it waits while the mouse is over it.
- `TreeView`: `TreeNode.moveTo`, `customSort`, `alphaSort`, `dropTarget`, drag
  overrides (`dragOver`, `dragDrop`, `dragStartsAt`) and deferred deselect with
  `dmAutomatic` and multi-selection.
- `ShellTreeView` and `ShellListView`, the folders of the computer and the files
  in one of them. `tree.fileList = list` makes them follow each other.
- `TreeView` columns with a header: `columns.add(caption, width, alignment)`,
  `TreeNode.subItems`, `columnText` and `setColumnText`, `showHeader`,
  `gridLines`, `sortColumn`, `sortOrder`, `sortByColumn`, `autoFitColumn`,
  `onColumnClick`, `onColumnResize` and `onCustomDrawSubItem`. In `nodeLines` and
  form files a tab now starts a sub-item; before, it was part of the label.
- `TreeView`: `TreeNode.bold` and `TreeNode.textColor`.
- `TreeView`: `showClippedHints` (default true) and `clippedHint` show the full
  text of a clipped label as a hint.
- `PageControl` and `TabControl`: `images`, `TabSheet.imageIndex` / `marked`,
  and per-tab `tabImage` / `setTabImage` / `isTabMarked` / `setTabMarked`.
- `PageControl` and `TabControl`: `allowTabReorder` and `onTabMoved` for live
  drag reordering and Ctrl+Shift+PageUp/PageDown.
- `Splitter`: `collapsible`, `collapsed` and `onCollapsedChange` (double-click,
  Enter when focusable, or drag from collapsed).
- `Splitter`: with `tabStop = true` the arrow keys move it (with Ctrl by one pixel)
  and Escape goes back.
- `FloatSpinEdit`: the mouse wheel, Page Up and Page Down step the value, as in
  `SpinEdit`.
- `CodeEdit.deleteSelection` and `pasteText` delete and paste without the clipboard.
- `ScrollBox`: with `tabStop = true`, takes focus by Tab or click on empty area
  and scrolls with arrows, PageUp, PageDown, Home and End (Ctrl for horizontal ends).
- `CodeEdit.wordWrap`: long lines go on in further rows, indented like the line,
  instead of scrolling horizontally. Up, Down, Home and End go by rows.

### Designer

- These work in the Object Inspector and in form files now, not only in code:
  - `Form.keyPreview` and `onDropFiles`.
  - `ListBox`: `count`, `onData`, `onSelect`, `onDrawItem`, `showClippedHints`,
    `horizontalExtent`.
  - `ListView`: `ownerData`, `itemsCount`, `onData`, `onEditing`, `onEdited`,
    `onSelectionChanged`, `onCustomDrawItem`, `onCustomDrawSubItem`,
    `showClippedHints`; `ListColumn.tag`.
  - `TreeView`: `onEditing`, `onEdited`, `onCustomDrawItem`.
  - `ComboBox`: `dropStyle` and `onDrawItem`.
  - `CodeEdit`: `showMinimap`, `stickyScroll`, `stickyMaxLines`, `hoverDelay`,
    `onHover`, `onHoverEnd`, `onCtrlClick`, `onLinesMove`, `onOverwriteChange`.
  - `FileNameEdit.onBrowse` and `onValidationError`, `DirectoryEdit.onBrowse`,
    `ToolBar.onBuildOverflowMenu`, `Container.onPaintOver`,
    `ScrollBar.wheelLines`, `DrawGrid.minColWidth` and `minRowHeight`, and
    `typeAheadTimeout` and `slowClickDelay` of the lists.
- `StringGrid.colAlignments` can be set in the designer; in code the text form is
  `colAlignmentsText`.
- `ComboBox.placeholder` and `maxLength`, also in the designer.

### Fixed

- `nfm2nif` rejects conflicting output paths even with `--force`. Failed
  writes keep the previous file and prevent `--delete` from removing inputs.
  Saving an image list with a missing source path reports the entry instead
  of shifting image indices. A single unsourced picture is still omitted.
- A quit request checks visible documents even when the main form is hidden.
  A failed modal close query reports the exception and leaves the dialog open.
  A modal dialog opened during a focus change cancels the pending mouse press.
- Freeing a container removes its descendants from their component owners.
  Freeing the menu bar unregisters its shortcuts. Menu and action shortcuts
  ignore Super combinations. Layout includes children added during resize.
- On Linux, AT-SPI replies to activation and focus requests before running
  the handler. The reply indicates acceptance. A modal handler can continue
  answering accessibility queries.
- `FormStorage` keeps comments, unrelated settings and the UTF-8 byte order
  mark in shared INI files. UTF-16 files are left alone. INI and PDF saves
  check writes before replacing files. Failed print jobs no longer send
  incomplete PDFs to `lp`.
- The StringGrid editor preserves column widths through deletion. Grid size
  setters ignore non-finite dimensions. Virtual ListView selection handlers
  see the new item count and can safely change the selection during a shrink.
- CodeEdit counts lone carriage returns once when choosing the dominant line
  ending. `RasterSurface.blitRgba` safely copies overlapping rows and columns
  and clips extreme coordinates without integer overflow.
- Forms and popups repaint after SDL render target resets and rebuild cached
  textures after device resets. A lost renderer is recreated for windows
  owned by nimvcl. If that fails, each later paint tries again.
- The component reference includes light and dark previews for 20 more
  controls, complete module imports and runnable examples in both styles.
  Both examples are visible without JavaScript. The generator refuses an
  unrelated nonempty output directory.
- `PrintDialog` asks before it saves over a PDF file whose name was typed.
- `StatusBar.sizeGrip` can be dragged to resize the form; it was only drawn.
- `CodeEdit`: a click in a long run of CJK characters no longer lands a few
  characters off, and an editor filled before its form is shown uses the measured
  font afterwards.
- `DateEdit`, `FloatSpinEdit`, `FileNameEdit` and `DirectoryEdit` keep working when
  the application sets `onExit`, `onKeyDown` or `onChange` of their inner edit.
- `SpinEdit` and `FloatSpinEdit` no longer step with the keys or the wheel when
  their edit is read-only.
- A dialog opened while a native file dialog is pending can be used; it ignored
  all input before.
- The line between the columns of the Object Inspector is easier to grab, the
  mouse pointer shows it, and a double click fits the longest name
  (`fitNameColumn`). A narrow inspector no longer forgets `splitX`.
- Form files and the Object Inspector keep all digits of `float64` properties.
- `BusyIndicator` animates on its own while `active` and showing, and stops
  its timer when deactivated, hidden, freed or in design mode.
- A `FindBar` in replace mode, an unselected `ComboBox` with an empty item and a
  collapsed `CollapsiblePanel` load from a form file as they were saved.
- A handler that raises while the mouse is down, or while a popup, drag or modal
  form is closing, no longer leaves the control with the mouse.
- `Form.bringToFront` uses the activation token of a notification or a second start
  on Wayland, so the window really comes to the front.
- `Notifier` listens for the answer to a notification with a long timeout until it ends.
- A `runOnUi` job queued before `Application.init` runs without waiting for an event.
- `asyncloop` reports the error of a future once.
- `CodeEdit`: folds move with their lines, and the find bar says why nothing was
  replaced (read-only text, or a pattern that is invalid or too complex).
- `ListBox`, `ComboBox`, `CheckListBox`, `ListView` and grids: the selection, sorting
  and check marks stay right when a handler changes the list, and when a bound
  source changes.
- `TrackBar`, `RangeSlider`, `ProgressBar` and `SpinEdit` work over the whole range
  of an `int`. One turn of the wheel on a `RangeSlider` is one `onChange`.
- The browse and arrow buttons of read-only path and number fields do nothing.
- `MaskEdit` keeps its old value when a new one does not fit the mask.
- Dragging in an `Edit` selects whole characters, also emoji and accents made of
  several parts.
- Docking: `onClose` of a floating panel and Ctrl+F4 with a `PageControl` inside work,
  and the line between panels can be dragged at its edge.
- Form files: `colEditors` and `colPickLists` work with `loadForm` as with `loadNfm`,
  a panel without a name in a `DockSite` is an error instead of an invisible panel,
  and a number out of range gives an error with its position instead of ending the
  program.
- The form designer keeps the order of controls dragged together along a `FlowPanel`
  or `GridPanel`. The inspector takes any finite number for `float64` properties.
- Screen readers: names and values for link labels, text views, code editors and
  masked edits, role names for calendars, charts and notifications.
- Text drawn under a very small zoom is left out instead of raising `IOError`.
- A tray icon and a notifier notice when the session bus is gone.

## [0.10.1] - 2026-12-24

- Forms without their own icon, including `messageDlg`, `inputQuery` and the
  other built-in dialogs, use the main form's icon. Open windows follow when the
  main form or its icon changes, and when their own icon is set back to nil.
  `Form.icon` still reads nil and form files do not save the inherited icon.
- Notifications, tray menus and the AT-SPI bridge replace invalid UTF-8 instead
  of letting libdbus abort the application.
- Saving a form whose tool bar overflows no longer stores `tabStop = false` for
  the controls in the overflow menu.
- Horizontal scroll bars, and track and progress bars whose size does not match
  their orientation, load from a form file with the size they were saved with.
- The Object Inspector shows the line breaks of a multi-line string as `\n`
  while it is edited, instead of dropping them.
- Removing a focused control whose `onExit` handler removes or moves siblings no
  longer detaches the wrong control.
- An exception in an `onExit` or `onClosed` handler no longer keeps a closing
  form's window alive or stops `Application.shutdown` halfway.
- `CodeEdit`: typing or pasting text equal to the selection, or overwriting a
  character with itself, moves the caret behind it.
- `CheckListBox` is now a `ListBox`: the arrow keys scroll, Page Up/Down and
  type-ahead work, a scroll bar shows, and rows follow the font size.
- Assigning `items` of a `CheckListBox` or `CheckGroup` keeps each check on its
  text instead of its row number.
- `RichView` lays its text out again when its font or the theme changes.
- Opening a popup whose predecessor closes the owner form from `onClosed` raises
  `ValueError` instead of crashing.
- `FloatSpinEdit` no longer rounds past `minValue` or `maxValue`, and setting
  `decimals` rounds the value as well as the text.
- `FloatSpinEdit`: a `minValue` above `maxValue` moves `maxValue` along, and the
  other way round, as in `SpinEdit`.
- `messageDlg` scrolls a message that is taller than the display, so its buttons
  stay reachable.
- Closing a tab whose `onTabClose` handler frees the page itself no longer closes
  the next page too.
- `parseGridSizes` rejects negative and non-finite sizes with `ValueError`.
- A `SegmentedControl` without a selection stays that way when its form is saved
  and loaded.
- Markdown: underscores inside words, backslashes before letters, code spans with
  several backticks and links with parentheses are read as CommonMark does, in the
  viewer and in the highlighter.
- `CodeEdit` paints a very long line with many search matches in one pass over
  the line instead of one per match.
- `CodeEdit` can scroll to the end of lines that are wide because of tabs or CJK
  text.
- `CollapsiblePanel` headers take the keyboard focus: Tab reaches them, Space and
  Enter toggle them, and a disabled form or container disables them.
- `CalendarView`: Up and Down move by a week across the month. Enter in a
  `DateEdit` or `FloatSpinEdit` also presses the default button, as in `SpinEdit`.
- Property editors: a string list keeps an empty last entry, and deleting a grid
  column takes its width along.
- A long `Toast` message is cut with an ellipsis before its close mark and is
  centred at any font size.
- `SimpleChart` draws negative values below a base line, fills the plot for values
  below 1, and rejects NaN and infinities in `values` and `addPoint`.
- A control whose click hides or closes its form no longer gets `onMouseEnter`
  again afterwards.
- Freeing a `DockPanel` directly removes it from its dock site.
- A form with a visible `TrayIcon` that is never shown is no longer kept in
  memory.
- Screen readers get roles, values and states for `CheckListBox`, `CalendarView`,
  `DateEdit`, `FloatSpinEdit`, the path edits, `CollapsiblePanel`, `Toast` and
  `SimpleChart`; list rows can be checked and panels opened through them.
- A `ckLine` `SimpleChart` joins its points with lines instead of drawing only
  dots.

## [0.10.0] - 2026-12-23

- Compound controls save their public state without duplicating private children.
  Checked rows, chart data, numeric precision and expanded panel heights survive
  form round trips.
- Anchor dependencies resolve independently on each axis. Detaching a control
  clears sibling references and designer undo restores them.
- DataModules finish teardown even if a destroy handler raises. Shared action
  lists update when their clients are active.
- Markdown rendering handles mismatched fences, malformed links and image
  descriptions. Native dialogs reject incomplete SDL property setup, and Linux
  notification clients can detect failed signal subscriptions.

- Live-linked reusable `Frame`s: embed a `.nif`-backed `Frame` unit in a host
  form with compile-time `loadForm`, scoped child names, and inheritance-style
  property overrides.
- Non-visual `DataModule` container for shared `ActionList`, `ImageList`,
  `Timer`, and services, supported by `loadForm`, `loadDataModule`,
  `loadNfmDesignRoot`, and the designer.
- Lazarus-style `AnchorSides` (`anchorLeft`/`Top`/`Right`/`Bottom` with
  sibling/parent target, edge, and spacing), cycle detection, topological
  layout solver, and NIF persistence.
- 14 new controls registered in `props_std`: `CheckListBox`, `RadioGroup`,
  `CheckGroup`, `FileNameEdit`, `DirectoryEdit`, `FloatSpinEdit`,
  `CalendarView`, `DateEdit`, `CollapsiblePanel`, `Accordion`, `BusyIndicator`,
  `Toast`, `Shape`, and `SimpleChart`.
- `CodeEdit` highlights JSON, XML, HTML, CSS, and Markdown by file extension,
  and `parseMarkdown` converts Markdown into a `RichDocument` for `RichView`.

- Shortcut profiles validate command overrides, aliases and conflicting keys before applying changes.
- CI checks compiler warnings, generated examples and Linux D-Bus integration.
  Weekly and manual Linux runs also exercise release builds.
- The designer, toolbar and scaling guides describe container rules, overflow
  menus and popup coordinates.

- Raster surfaces retain CPU pixels when their renderer closes. The next draw
  rebuilds the texture. A failed backbuffer allocation gets one retry per size.
- The benchmark reports median and tail timings after warmup. It compares
  changing partial uploads with a full redraw outside the timed section.

- Shutdown waits for active SDL posts. Late queued work and native dialog
  replies no longer carry over into the next session.

- Timer callbacks use distinct registrations so a delayed tick cannot block
  or rearm a replacement timer.

- Native file dialogs report a single failure if request or path allocation
  fails, without delivering a partial selection.

- Accessibility snapshots include selectable segmented controls and visible
  Object Inspector rows, with named actions and stable row identities.
- Clipped list and inspector text can be read on hover or keyboard focus.
- Opt-in stronger theme boundaries via `withStrongBorders`,
  `themeLightHighContrast`, and `themeDarkHighContrast`.
- Showcase pages scroll cleanly at the 860×600 minimum window size without
  clipping controls.

## [0.9.4] - 2026-12-22

### Fixed

- Sorting in a narrow Object Inspector no longer switches the active tab.
- A segmented selector in toolbar overflow now offers a checked menu choice
  for each segment. Custom controls can supply their own overflow entries.
- A popup with its own scale keeps the requested logical size.
- Converting a cleared picture to a form macro emits `nil`.

### Changed

- CodeEdit highlights lines up to 32 KiB by default. Longer lines stay
  editable as plain text. Adjust `Highlighter.maxLineBytes` or set it to zero
  to disable this limit.

## [0.9.3] - 2026-12-21

### Added

- **RichView keyboard link access (`nimvcl/controls/richview`):** `RichView` now participates in Tab focus when it contains links, lets arrow keys navigate link runs (with auto-scroll and per-line focus rings), and activates links with `Enter` or `Space`.

### Fixed

- **Windows native file dialogs (`nimvcl/platform/dialogs`, `nimvcl/core/application`, `nimvcl/controls/dialogs`):** Avoid Nim heap/GC allocations inside SDL3's foreign-thread file dialog callback (`SDL_Windows_ShowFileDialog`) by marshalling replies on the C heap and draining them on the UI thread via `addQueuedHook`.
- **HiDPI window clamping (`nimvcl/platform/window`, `nimvcl/core/form`):** Clamp resizable non-maximized windows (including title bar and frame borders) to the display's usable bounds on `show()` and scale changes so HiDPI scaling (e.g. 150% on Windows) cannot push windows off-screen.
- **DiffView long-line repaint (`nimvcl/controls/diffview`):** Cache UTF-8 column offsets and syntax tokens for lines over 4 KB and clip rendering to the visible horizontal viewport.
- **minire pre-scan bound (`nimvcl/controls/minire`):** Cap `requiredLiteral` at 1,024 bytecode instructions so very large regexes skip quadratic pre-scanning.
- **Ancestor form cache (`nimvcl/dsl/nfm`):** Bound `ancestorCache` to 64 entries with FIFO eviction and validate hits against file contents so same-size, same-mtime edits are never served stale.
- **Accessibility menu IDs (`nimvcl/core/accessibility`):** Prune `MenuItem` IDs as soon as they leave the live snapshot instead of retaining closed-form entries up to 4,096.

## [0.9.2] - 2026-12-21

### Added

- TrayIcon can share an ImageList and PopupMenu. A valid imageIndex takes priority over picture, then iconPath. Image controls also support shared images.
- Actions supply button icons and synchronise radio buttons and toggle switches. FindBar can drive a CodeEdit and StatusBar can display hints.
- Forms can store grid cells and spans, file filters, colour presets, focus targets and component links. Timers and tray icons stay inactive during design.
- The designer handles active pages, docking rules, layout-managed children and splitters. The inspector filters reference choices, previews image indexes and accepts a target component.

## [0.9.1] - 2026-12-21

### Added

- Form designer support for colour controls, colour and font dialogs, file and folder dialogs, TrayIcon, DiffView, FindBar, ObjectInspector, DockSite and DockPanel. Named panels placed directly inside a site become tabs at runtime. Runtime layout changes still use `saveLayout`.

## [0.9.0] - 2026-12-20

### Added

- **Colour and font picker dialogs (`nimvcl/controls/colordialog`, `nimvcl/controls/fontdialog`, `nimvcl/controls/inspector`, `nimvcl/controls/propeditors`):**
  - Reusable `ColorPicker` control, `ColorDialogForm`, `ColorDialog` component, and `pickColor` modal helper with live preview (alpha checkerboard + original-colour reset strip), validated hex input (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`), RGBA channel spin edits (`0..255`), alpha preservation, and a keyboard-accessible preset swatch grid.
  - Reusable `FontDialogForm`, `FontDialog` component, and `pickFont` modal helper sharing grouped font family discovery (`collectFontFamilies`) with `ObjectInspector`, with family filtering, logical size spin/presets, `fsBold`/`fsItalic`/`fsUnderline`/`fsStrikeOut` toggles, preserved `FontSpec.color`, and live preview.
  - Discoverable `...` buttons and `Ctrl+Enter` keyboard shortcut on `ObjectInspector` colour (`color`, `font.color`) and font (`font`) rows, keeping existing inline hex/palette editing and font expansion intact; wired into `propeditors.attachEditors` and `ObjectInspector`'s validation, multi-selection, and `FormDesigner` single-step undo pipeline, with optional `onEditColor` / `onEditFont` hooks and standalone fallback dialogs.

- **Per-instance fields on `loadForm` ([#4](https://github.com/Vyrnexis/nimvcl/issues/4)).** An optional `var` block adds typed fields with Nim's default values to a form or descendant. Fields are private unless marked with `*`. Existing calls, NIF files and constructors stay unchanged.

- **Side-by-side comparison.** `DiffView` shows two read-only texts with shared scrolling, syntax colours, line numbers and highlighted word changes. Use the buttons or F7 and Shift+F7 to move between changes. The pure `lineDiff` API also works without SDL.

- **Editor APIs for hosts (`nimvcl/controls/codeedit`, `codemodel`, `search`, `minire`):** `cancelChord` clears a pending key chord; `setExtraCarets` sets many secondary carets in one pass; `DefaultMaxUndo` and the `maxUndoSteps` getter expose the undo step limit; `RegexMatch.aborted`, `Searcher.aborted` and `CodeEdit.searchAborted` report a regex run that gave up on a very long line, and Replace All makes no edit when one did; while `onSplice` runs, `spliceKind`, `spliceStepId`, `spliceOpIndex` and `isLiveStep` say which history operation causes the change.
- **Smaller additions:** `retireA11yForm` (`core/accessibility`), `tryPushTimerEvent` (`platform/events`), `addShutdownHook` and `modalActive` (`core/application`, `core/form`).

- **Sticky scroll (`nimvcl/controls/codeedit`):** with `stickyScroll` the header lines of the blocks enclosing the top of the view stay pinned there (nested ones stacked, at most `stickyMaxLines`, default 5); clicking one goes to it, and a followed caret is scrolled clear of them. `stickyHeaders` returns the pinned lines. It is built on the fold regions (`FoldMap.revision` is new), so it needs `folding`. The pinned rows are tinted toward the text colour and cast a short shadow, so they stand apart from the code under them.

### Fixed

These come from the full pre-release review of nimvcl.

- **Security and untrusted input:**
  - `.nif` form files: object, class, property, value, set-item and handler names must be valid Nim identifiers (Unicode letters allowed), so an escaped name can no longer inject code into the source `loadForm` generates. Nesting is limited to 256 levels instead of overflowing the stack, and `0x`/`0o`/`0b` integers that do not fit 64 bits are rejected instead of wrapping. Reader and writer accept the same names, and every form written by earlier releases still loads.
  - D-Bus: the tray menu bounds and deduplicates `GetGroupProperties` requests and handles any negative `GetLayout` depth; notification signals are accepted only from the current owner of `org.freedesktop.Notifications` (tracked through `NameOwnerChanged`); AT-SPI checks exact call signatures and argument ranges before replying.
- **Data integrity:**
  - Saving: a short temporary name lets files with very long names save; on POSIX an unexpected `stat` error fails the save instead of resetting permissions, set-ID bits are dropped, the group is kept and `fchmod` is checked; on Windows `_commit` is checked and the CRT descriptor closed correctly.
  - Undo: `dropRedoTop` also discards the redo steps that depend on the dropped one; coalesced typing enforces the undo byte limit.
  - Breakpoints and other markers are restored from the history operation actually undone or redone, not inferred from the text, and are no longer limited to 64 snapshots.
  - `ListView` keeps subitems beyond the visible columns when a column moves; restoring a dock layout rejects non-finite or out-of-range sizes first.
- **Memory and lifetimes:** `RenderContext`, `Image`, the tray and the notifier freed their native handle but leaked their other fields (a custom `=destroy` stops Nim from destroying the rest of the object); a freed `CodeEdit` stayed reachable through its model's listeners; closed forms stayed in the accessibility id tables.
- **Quit and modal state:** a quit request while a modal form or native dialog is open waits until it closes and then runs the main form's close query once, instead of shutting down without asking. Several quit requests produce one query.
- **Exception safety:** a raising handler no longer leaves the modal input gate closed, a popup window alive, a `TreeView` batch update open or a `StringGrid` editor half-shown; shutdown retires pending native dialog replies.
- **Bounds:** `findAt` rejects offsets outside the string or inside a character, and `firstInvalidUtf8` clamps its range.
- **Accessibility:** assistive technology can no longer activate or focus controls of a form blocked by a modal dialog; `ListBox` reports its real multi-selection.
- **Smaller fixes:** in the Object Inspector, Ctrl+Enter commits rows without a picker button again, and `openExtra` reports whether the dialog was accepted. The colour dialog scrolls palettes larger than its grid. The font dialog keeps the initial size and presets within custom limits. Inserting a menu item below itself or a descendant raises an error. A timer no longer goes silent when its event cannot be queued. A failed texture upload is retried. Duplicate object names are compared the way Nim compares identifiers.

## [0.8.5] - 2026-12-17

### Fixed

- **Missing symbol glyphs outside Arch (`nimvcl/graphics/font`):** the Noto symbol fonts were looked up only in `/usr/share/fonts/noto` (Arch, openSUSE), so on Fedora and Debian/Ubuntu symbols such as ✓ ▶ ◇ ↑ ⚠ rendered as boxes. The fallback probe now also checks `/usr/share/fonts/google-noto` and `/usr/share/fonts/truetype/noto`, and on Linux/BSD asks fontconfig (`fc-match -s`) for a regular upright font that covers each symbol, because Noto Sans Symbols 2 has no arrows. Without fontconfig nothing changes. Thanks to @Zuko ([#5](https://github.com/Vyrnexis/nimvcl/pull/5)).

## [0.8.4] - 2026-12-16

### Changed

- **sdl3 1.2 (`nimvcl/graphics/image`, `platform/window`, `platform/sni`, `controls/trayicon`):** nimvcl now requires `https://github.com/nim-lang/sdl3 >= 1.2` and uses its `sdl3_image` module; the private copy of the four SDL3_image functions (`nimvcl/private/sdlimage`) is gone. As with SDL3 and SDL3_ttf, Linux now needs `libSDL3_image.so` (the development package) rather than only `libSDL3_image.so.0`.

## [0.8.3] - 2026-12-16

### Fixed

- **Keys dropped after a focus change (`nimvcl/core/input`):** SDL3 on Wayland with an input method can give every key event the same frozen timestamp, so after a focus change made outside an event (a timer, for example) the stale-event guard dropped every key press: Enter, Backspace and the arrows stopped working while typed text still arrived. A key/text/IME timestamp that does not advance past the previous event of its kind is now ignored by the guard, and a focus change caused by such an event is stamped with the current time.

## [0.8.2] - 2026-12-16

### Fixed

- **Form timer cleanup on nested containers (`nimvcl/core/form`):** `stopTimers` now tracks visited components instead of traversing shared ownership and child edges exponentially (`O(2^D)`).
- **Modal parent visibility (`nimvcl/core/form`):** closing a modal form no longer re-shows a parent form that is hidden.
- **Popup IME isolation & paint cleanup (`nimvcl/core/popup`):** open menu popups now swallow `ekTextEditing` IME events so composition does not leak to the owner form, and `showPopup` cleans up its window if the first paint raises a `Defect`.
- **NIF form loading (`nimvcl/dsl/nfm`):** supports base-prefixed NIF integers (`0x`/`0o`/`0b`), accepts integer literals for float/color properties, wraps `ValueError` as `NfmError`, and rejects non-finite or `float32`-overflowing floats.
- **Platform timer thread safety (`nimvcl/platform/timers`):** `TimerSlot.id` is now atomic and stopped slots are quarantined before reuse so an in-flight SDL timer callback cannot deliver a spurious tick to a newly started timer.
- **Editors & drag capture (`nimvcl/controls/edit`, `memo`, `codeedit`, `listbox`, `listview`, `grids`):**
  - `CodeEdit` `Alt+Backspace` now synchronises state and fires `onChange`, `onCaretMove`, and `onModifiedChanged`.
  - `Edit`, `Memo`, `CodeEdit`, `ListBox`, `ListView`, and `DrawGrid` stop drag-scroll timers and reset drag/resize state on `captureLost`.
  - `Memo` and `CodeEdit` pause blink and background timers while hidden, and `CodeEdit.releaseResources` frees its internal timers.
  - `Edit.text=` and `Memo.text=` clear active IME composition and drag state; `Edit.clear()` restores `readOnly` in `try/finally`.
  - `Memo` omits the focus ring when `borderStyle == bsNone`.
  - `codecommands` guards negative `first` and inverted line ranges.
- **Menus, actions, lists, trees & docking (`nimvcl/controls/menus`, `actions`, `listbox`, `listview`, `treeview`, `docking`):**
  - Menu shortcuts ignore plain single-key shortcuts while a text-input control is focused, `newPanel` guards small `menuMaxHeight`, and `MainMenu` clears pressed state on `captureLost`.
  - `ActionLink.clientClicked` guards against handlers that unlink the client during execution.
  - `ListBox` `Ctrl+A` in multi-select mode fires `onSelect` as well as `onChange`.
  - `ListView.viewStyle=` cancels any active in-place edit, and `ListView.doMouseLeave` resets the column-resize cursor.
  - `TreeView.multiSelect = false` aligns selection to the focused node and fires `onChange`; `refresh` repositions active in-place edits.
  - `DockTabs` frees its context `PopupMenu` when groups collapse or layouts reload, and `loadLayout` clamps loaded hidden `DockPlace.frac` values to prevent division by zero on `dockBack`.
- **ObjectInspector & property editors (`nimvcl/controls/inspector`, `propeditors`):** picture/image-list import catches `OSError` in addition to `IOError`, `pkFloat` rejects values that overflow `float32`, and `rebuild()`/`selectRow()` no longer steal focus back when called during a focus-loss commit.
- **Graphics, fonts, accessibility & Linux packaging (`nimvcl/graphics/image`, `canvas`, `font`, `core/accessibility`, `private/sdlimage`):**
  - `newImage` and `imageFromRgba` reject non-positive dimensions with `ImageError`; `Canvas.drawImage` ignores `nil` images; `Canvas.measureText` keeps wrapping for tiny positive `maxWidth`; `resolveFont` trims whitespace-only family names.
  - `focusNode` checks `focusTarget`, `host`, and `canTakeFocus` before moving focus.
  - Linux `sdlimage` binding accepts `libSDL3_image.so.0` as well as `libSDL3_image.so`.

## [0.8.1] - 2026-12-15

### Fixed

- **Build with older sdl3 1.1 copies (`nimvcl/private/sdlimage`):** nim-lang/sdl3 added its `sdl3_image` module after setting its version to 1.1, so an sdl3 1.1 installed before that failed with "cannot open file: sdl3_image". nimvcl now declares the four SDL3_image functions it calls (`IMG_Load`, `IMG_Load_IO`, `IMG_SavePNG`, `IMG_SavePNG_IO`) itself. The native SDL3_image library is still required.

## [0.8.0] - 2026-12-14

### Added

- **Perceptual color helpers (`nimvcl/graphics/color`):** `Oklab`, `Oklch`, `toOklab`, `toOklch`, `toColor`, `oklch`, `mixOklch` (shortest-arc hue interpolation with graceful achromatic handling), `adjustLightness`, `scaleChroma`, and WCAG contrast helpers (`relativeLuminance`, `contrastRatio`, `bestContrast`).
- **Sparse variable-height virtualization (`nimvcl/controls/virtualization`):** `VirtualExtentIndex`, `planVirtualRange`, `captureAnchor`, and `resolveAnchorOffset` for O(log M) scroll/offset planning across millions of logical items with sparse measured extent overrides.
- **Dirty-rect `RasterSurface` (`nimvcl/graphics/rastersurface`):** CPU-side RGBA8 pixel surface with coalesced dirty rectangles (`MaxDirtyRects = 32`), monotonic revision tracking, partial `SDL_UpdateTexture` sub-rect uploads (`syncTexture`), and `Canvas.draw` overloads.
- **Accessibility snapshot & opt-in Linux AT-SPI bridge (`nimvcl/core/accessibility`, `nimvcl/platform/atspi`):** toolkit-neutral `A11ySnapshot` / `buildA11ySnapshot` with roles, states, bounds, `activateNode`, strict AT-SPI interface advertising, and virtual `positionInSet`/`setSize`, plus an opt-in Linux `AtspiBridge` over dynamically loaded `libdbus-1` (graceful no-op off Linux or when no accessibility bus is running).
- **Headless performance benchmark script (`scripts/bench.nim`):** measures layout, headless paint, 10M-item virtualization, `RasterSurface` dirty-rect uploads, and OKLCH mixing with optional `--check` budget verification.

### Fixed

- **SDL3 stale text & IME event guard (`nimvcl/platform/events`, `nimvcl/core/input`):** preserves SDL3 nanosecond event timestamps on `PlatformEvent`, records `focusChangedAt` on focus transitions, and drops queued key/text/IME events (`timestamp <= focusChangedAt`) so they cannot leak into a newly focused control.

## [0.7.1] - 2026-12-13

### Added

- **NIF form files (`.nif`):** form files are written in [NIF](https://github.com/nim-lang/nifspec/blob/master/doc/nif-spec.md), the format of the Nimony compiler. `loadForm`, `loadNfm`/`loadNfmFile` and inherited forms read `.nif` files. New module `nimvcl/dsl/nifform` with `parseNifForm`, `writeNifForm`, `parseFormText`/`parseFormFile` and `nfmToNif`; the NIF reader runs inside the compiler's VM. `formToNfm` and `objectToNfm` write NIF. `tools/nfm2nif.nim` converts old `.nfm` files. Nimony's NIF libraries are vendored in `src/nimvcl/private/nif` (MIT, `tools/vendor_nif.sh` re-vendors them). Colours are NIF hex literals, `(rgb 0x336699)` and `(rgba 0x336699CC)`. See the form files guide, and `examples/nif_demo.nim` for the login demo with its form in NIF.

- `convertNfmFiles(paths)` and `NfmConversion` (in `nimvcl/dsl/nifform`): converts a set of `.nfm` files, rewriting ancestors that are in the set, checking each result reads back, and writing nothing. `tools/nfm2nif.nim` uses it: it now refuses to overwrite an existing `.nif` unless `--force` is given, and `--delete` deletes nothing when any file had an error.

### Changed

- **Requires Nim 2.4 or newer** (was 2.2). `loadForm` reads NIF form files with Nimony's reader in the compiler's VM, which Nim 2.2 cannot run (no pointer comparisons or dereferences at compile time). On an older Nim, importing `nimvcl/dsl/nifform` stops with a clear message.
- **Breaking: `.nfm` form files are no longer read or written.** Convert them with `tools/nfm2nif.nim` (see "Converting old `.nfm` files" in the form files guide). `loadForm` fails to compile on a `.nfm` file or ancestor, and `loadNfm`/`loadNfmFile`, `parseFormText`/`parseFormFile` and inherited-form ancestors raise `NfmError`, with the message ".nfm form files are no longer supported; convert it to NIF with tools/nfm2nif.nim from the nimvcl repository (or NimRAD's Project > Convert Forms to NIF...)". `formToNfm`, `objectToNfm` and `formToNfmNode` produce NIF text. The type and proc names (`NfmNode`, `loadNfm`, `formToNfm`, `NfmOptions`, ...) are unchanged.
- Form text is written readably: only `"`, `\`, control bytes and 0x7F are escaped in a string, so `"Don't (beta)"` stays as it is instead of `"Don\27t \28beta\29"`. Older files with the escapes still load.

- `nimvcl/dsl/formload` no longer re-exports `nimvcl/dsl/nifform` (an app that only uses `loadForm` does not get the whole reader/writer API); `nimvcl/dsl/nfm` re-exports it instead. `reservedValueTags` is private.

### Removed

- `writeNfm`, `quoteNfm` and `$` of `NfmNode` (the `.nfm` writer); use `writeNifForm`. `parseNfm` stays as the importer of legacy `.nfm` files, for converting them (`nfmToNif`). `examples/nfm_demo` (`nif_demo` is the same form in NIF).

### Fixed

- The NIF reader reports a name ending in `.` (`(caption foo.)`), a lower-case hex escape (`\2e`) and a free-standing `#...#` comment as `NfmError` with a position, instead of crashing or reading a wrong byte. A group (`(ancestor (x 1))`) or a second `ancestor` in a form is an error when read, not a form that fails later when written. A float whose text has no `.` (`1`) is written `(float "1")`, so it no longer reads back as an integer.

## [0.6.6] - 2026-12-12

### Added

- **`Application.onClipboardChange`:** fires with the new text when the system clipboard text changes, whether this app or another one copied it (new `ekClipboardUpdate` platform event). It is checked on SDL's clipboard update, when a window gains focus and after `Application.clipboard = ...`; it never fires for empty text or text equal to the last one seen, and nothing is read until a handler is set. Enough to build a clipboard history.

## [0.6.5] - 2026-12-11

### Added

- **`showPopup(..., takesFocus = false)`:** a menu popup can leave the keyboard focus (and the input method) with its owner form; keys and text are still routed to the popup's content. Use it for lists that narrow while the user types in the owner, such as code completion.

### Fixed

- **Typing into completion lists on Wayland:** a focused `xdg_popup` received key presses but no text from the input method, so type-to-narrow popups swallowed every character. Non-focusable popups (`takesFocus = false`) avoid this.

## [0.6.4] - 2026-12-11

### Added

- **Multi-cursor editing in `CodeEdit`:** Sublime-style multi-cursor support (`Ctrl+D` select next occurrence, `Shift+Ctrl+L` split selection into lines, `Alt+Click` add/remove extra caret, `Esc` collapse, single undo step across all carets; duplicate line moved to `Ctrl+Shift+D`).
- **Optional minimap in `CodeEdit`:** `showMinimap` property (off by default) reserving a right-edge overview strip with click-and-drag scrolling.
- **`CodeEdit.onCtrlClick` & `Ctrl+Hover`:** `crHand` hover cursor over identifiers when holding `Ctrl` and `onCtrlClick(line, col)` callback.
- **`StatusBar.panelAt*(x)`:** hit-testing helper for clickable status bar segments (returns `-1` when `simplePanel` is active or `x` is out of bounds).

### Fixed

- **Standard Nim compatibility:** fixed `parseColor` / `hex"..."` so `const c = hex"#ff5500"` evaluates cleanly at compile time, and fixed `loadForm` / macro compatibility issues with standard Nim constructs.
- **`FormDesigner` full-edge resizing:** the design root can now be resized from anywhere along its empty right or bottom border (not only the 6×6 midpoint handles), while keeping docked edge children clickable and locking `d.cursor` during drags.
- **`DockSplit` cursor leak:** reset `s.cursor = crDefault` in `doMouseLeave`, `doMouseUp`, and `captureLost` so crossing a dock splitter no longer leaves resize cursors stuck over child tabs, panels, or menus.

## [0.6.3] - 2026-12-11

### Fixed

- `Form.show()` now calls `updateTextInput()` so controls focused via `activeControl` before `show()`/`showModal()` start SDL text input automatically.
- Cross-thread `CallbackBox` heap safety in native file dialogs (`allocShared0`/`deallocShared`), `SniObj` destructor & D-Bus container guard, shorter `dbus.notify` timeout (1s), `SDL_ttf` cleanup on `initPlatform` failure, `closePopup` clearing `content.host`, `paintFrame` catching `Exception`, and Windows font-cache replacement.
- `loadForm` now fires `notifyCreated()` (`onCreate`), supports inherited forms clearing `Image` properties (`''` -> `nil`), preserves absolute image paths, guards non-`Component` `name` assignments, fixes root event `declHandler` type checks, and prevents nested procs from emitting bogus forward declarations; `nfm.formToNfmNode` frees temporary ancestor forms.
- Eliminated timer, floating-window, and undo-eviction leaks in `Edit`, `Memo`, `SpinEdit`, `ProgressBar`, `SlowClick`/`DragScroll` (`ListBox`/`ListView`/`TreeView`), `DockSite`, and `DesignSurface`.
- Fixed `ComboBox.delete(i)` off-by-one selection clearing, `ListView` delete/clear callback order, `TreeView` right-click multi-selection, `MainMenu`/`ToolBar`/`PageControl`/`Hint` edge cases, `DockPanel.setSize` clamp crash, `DesignSurface.removeNonVisual` selection notification, `ObjectInspector` error/viewport/undo grouping, `CollectionDlgForm` re-entrancy, `CodeEdit` plain-text/IME tab expansion & `font.family` style key, `RichView` UTF-8 code-block wrapping, and `minire` parser edge cases.
- Performance & hygiene: fixed `folding.nim` per-row `seq` copies, `aa.nim` per-draw copies, `RenderContext` cache lookups, `Application.queued` `Deque`, `TrayIcon` dirty-flag menu sync, `ScrollBar.setRange64` invalidation churn, `DockTabs`/`TabBase` paint cache bypasses, and eliminated all remaining compiler warnings.

## [0.6.2] - 2026-12-10

### Added

- `CodeEdit.setSyntaxStyles`, `clearSyntaxStyles`, `hasCustomSyntaxStyles`, and `syntaxStyles` (re-exporting `TokenStyle`, `SyntaxStyles`, and `syntaxStylesFor`) for custom syntax highlighting palettes that persist across theme changes until cleared.
- Design-time right-click `popupMenu` support in `input.nim`: right-clicking a `FormDesigner` surface invokes the designed container's own `popupMenu` at the click point while keeping runtime menus of designed controls inert.

## [0.6.1] - 2026-12-08

### Fixed

- `loadForm` now resets its compile-time handler forward-declaration deduplication set (`resetDeclSeen`) before each expansion, preventing false `undeclared identifier` diagnostics during incremental `nimsuggest` / `nimlangserver` re-checks.

## [0.6.0] - 2026-12-08

### Added

- `CodeEdit` range decorations (`DecorationKind`, `Decoration`, `setDecorations`, `clearDecorations`, `decorations`, `decorationsAt`) supporting error/warning/info wavy squiggles, underlines, and background highlights, with edit/undo range tracking.
- `CodeEdit` mouse hover callbacks (`HoverArea`, `onHover`, `onHoverEnd`, `hoverDelay`, `checkHover`, `endHover`, `isHovering`, `hoverPos`) with automatic timer cleanup in `releaseResources`.

## [0.5.1] - 2026-12-06

### Added

- `Application.userZoom` (`0.5`–`3.0`) to zoom the interface on top of the display scale while keeping logical window sizes, and `primaryScreenArea()` returning the primary display's usable bounds in logical pixels.

### Fixed

- Follow `SDL_GetWindowDisplayScale()` and separate window coordinate scaling (`coordScale`) from pixel density, fixing tiny 1x rendering on X11 HiDPI and fractional-scaling desktops as well as popups, menus, docking, `poDesigned` positions and fractional-scale resize rounding.
- A quit request (SIGTERM, SIGINT) now ends an app that uses `Application.stayAliveWhenHidden`; before, it only hid the main form, as the close box does. `onCloseQuery` can still refuse it, and `onClose` still runs.
- `TrayIcon.poll`, `Sni.poll` and `Notifier.poll` keep their object alive while callbacks run, so a menu or notification callback that destroys it (such as a tray "Quit" item) no longer reads freed memory.

## [0.5.0] - 2026-12-01

### Added

- `ToggleSwitch`: pill-shaped on/off switch with optional mnemonic caption, keyboard Space/Enter toggle, `onChange` and `autoSize`.
- `SegmentedControl`: horizontal mutually-exclusive segmented selector with keyboard Left/Right/Home/End navigation and `onChange`.
- `RichView`: read-only scrollable rich document viewer (`RichDocument`, `RichBlock`, `RichRun`) supporting headings, paragraphs, bulleted lists, fenced code blocks, bold, italic, inline code chips and clickable links (`onLinkClick`).
- Design-time property registry (`props_std`) registration for `ToggleSwitch`, `SegmentedControl`, and `RichView` (including default events).
- `TrayIcon`: system tray icon and context menu component with UI-thread callback dispatch. On Linux, uses a native D-Bus StatusNotifierItem and `com.canonical.dbusmenu` backend (`platform/sni`) supporting left-click (`onClick`), submenus (`addSubmenu`, `addItem(parent, ...)`, `clearChildren`), smooth 48 px icon scaling, and optional per-item menu icons (`iconPath` / `setIcon`), falling back to SDL3's tray API when unavailable.
- `Notifier` (`platform/dbus`): dynamic `libdbus-1` binding and `org.freedesktop.Notifications` desktop notification client with action/closed callbacks (`notify`, `poll`, `close`, `dbusAvailable`) that degrades gracefully without D-Bus.
- `Application.appId` (`SDL_APP_ID` hint) and `Application.stayAliveWhenHidden` (keeps `Application.run` alive when all forms are hidden, including on main form `caHide`, until `Application.terminate()`).
- `Form.bringToFront(activationToken)`: shows the form if hidden and raises it, optionally setting `XDG_ACTIVATION_TOKEN` temporarily around show/raise.
- `scaledImage(img, maxDim)` and `loadImageScaled(path, maxDim)` in `graphics/image`: premultiplied-alpha halving downscale so large icons do not alias when drawn small.
- `Control.focusVisible`: focus rings now appear on keyboard navigation rather than mouse clicks for buttons, check boxes, toggle switches and segmented controls (text inputs continue to show focus on click).
- Base `Control.paint` now invokes `Control.onPaint` when set, allowing `onPaint` overlays on controls such as `Button`.

## [0.4.1] - 2026-11-21

### Fixed

- `nimble install` of nimvcl (or of a package that needs it) failed with "cannot open file: sdl3" when the SDL3 binding was already installed: the binding is now required by version range (`>= 1.1`) instead of a pinned commit, which nimble left off the compiler path.

## [0.4.0] - 2026-11-21

### Added

- `MainMenu` overflow: when the top items do not fit the form width, the ones that do not fit move behind a » button at the right end of the bar; it opens a popup listing them, each a submenu with its own items. Alt+letter, F10 and Left/Right on the bar reach hidden items, the layout follows the form width, and an open overflow popup closes on resize. `overflowing`, `overflowItems`, `overflowRect` and `openOverflow` expose it.
- A menu popup taller than the display shows scroll arrows at its top and bottom (shown only where there is more): a press scrolls a row, resting the pointer on one scrolls continuously; the wheel and Up/Down/Home/End/accelerators keep the selected row clear of the arrows, and a submenu opens beside the visible part of its row. `scrollBy`, `menuScrollOffset` and `menuScrollArrow` expose the state of a menu `PopupWindow`.
- `ToolBar` overflow: buttons that do not fit the width are hidden (separators at the boundary too) and a chevron (>>) at the right end opens a popup menu with them (caption, else hint; icon from the bar's `images`, enabled and checked state); choosing an entry clicks the button, so `onClick` and linked actions run as for a click. The set follows resizes and button changes. `ToolBar.overflowMenu` (default on, registered in `props_std`) turns it off (buttons are clipped as before); `overflowCount`, `showOverflowMenu` and `overflowPopup` for code.

## [0.3.0] - 2026-11-21

### Added

- `Label.textRole` and `Panel.textRole` are registered in `props_std`, so they stream in form files and show in the inspector (a muted label is still written as `muted`).
- `CodeEdit.modified=` (`false` is `markSaved`, `true` flags the text as modified without a change); `saveCopyTo` stays.
- `withModal(form): body` and `executeModalForm(form)`: show a form modally, free its window in a `finally`, give the `ModalResult` (`dlgResult` in the body).
- `ClassInfo.defaultEvent` and `defaultEventOf(obj)` (Delphi's default event: `onClick`, `onChange` for the edit-like controls, `onTimer`, `onCreate` for a form), registered in `props_std`.
- `FormDesigner.setProps` / `setProp` (undoable property changes with old and new values, `onPropertyChanged`), `beginGroup` / `endGroup`, `sizeSelection(width, height)` and `setTabOrder(controls)` (one undo step each); `ObjectInspector.designer` routes inspector edits through the designer, and `onPropertyChangedEx` reports the old value.
- `DockSite.onPanelStateChanged(site, panel)`: a panel became hidden, docked or floating, once per action (a move is no change; `loadLayout` fires it once per changed panel at the end); `loadLayoutEx(text)` returns `(ok, reason)` (`loadLayout` is its wrapper); `removePanel(panel)` frees a panel and its name.
- `PageControl` / `TabControl` closable tabs: `closeButtons` draws a close cross on every tab (hover state, tab width includes it, so `sheetTabText` overrides need no padding), a middle click closes too; `onTabClose(sender, index, allow: var bool)` can veto, otherwise the sheet is freed (the tab dropped); `closeTab(i)` from code.
- `Action.secondaryShortcuts` (Delphi's SecondaryShortCuts): more shortcuts that run the action like `shortcut`; menus and buttons show only the primary one. Streamed as a string list.
- `ListView.beginUpdate` / `endUpdate` and `ListBox.beginUpdate` / `endUpdate` (nestable): item changes in between do not relayout or repaint, one refresh at the end. `ListView` looks the text line height up once per font and render scale instead of several times per row and paint. (Q3)
- `Memo.beginUpdate` / `endUpdate` (nestable: no layout, repaint or `onChange` in between, one refresh at the end) and `Memo.lines.addStrings` (several lines as one change; the caret, selection and undo history stay).
- `ListBox.onSelect`: fires only when the user changed the selection (click, drag, keys, type-ahead), after `onChange`, which keeps firing for code changes too. `ListBox.items=` keeps the scroll position. (N35)
- Window state: `Form.windowState` (`wsNormal`, `wsMinimized`, `wsMaximized`, a
  property the designer lists), `maximize`, `minimize`, `restore`,
  `isMaximized`, `isMinimized` (also on `PlatformWindow`). The state is kept
  while the window does not exist and applied when the form is shown.
- `Form.onCreate`: fires once when a form is constructed (the `form` macro,
  `loadForm`, `loadNfm`), before the window exists and so before `onShow`;
  `notifyCreated` fires it for hand-built forms.

### Fixed

- Memo performance: appending lines to a word-wrapped memo is no longer quadratic (the row index is extended in O(log n), rebuilt once per batch after other inserts/deletes; 50,000 appended lines 7.7 s to 0.9 s), a wrap break no longer copies the rest of the line, and `text=` tests emptiness without joining the text. (Q1, Q2)
- `FileDialog.executeModal` resets `isRunning` (and drops its pending callback) when the application ends or the loop raises before the dialog reports. (N42)
- `PageControl` / `TabControl`: the tab strip is re-clamped when a sheet is added or removed (a scroll past the last tab showed no tabs), and the mouse wheel over the strip scrolls tabs that do not fit. (N41)
- A disabled `ToolButton` with an `image` is dimmed like one with an image list icon. (N40)
- `Action.execute` of an `autoCheck` action (and a click on a checkable client) keeps the toggled `checked` only when a handler ran; the handler still sees the new state. Grouped actions are unchanged. (N39)
- Menus: a popup menu taller than the display is capped to it and scrolls (mouse wheel, arrow keys reveal the hot row); press on a menu bar item, drag to a row and release there activates the row. (N38)
- Docking: Ctrl+Tab and Ctrl+F4 act on the active panel only when the focus is inside a panel or nowhere (not while an outside control has it); tabs keep a minimum width and a strip with too many tabs scrolls (mouse wheel over it, the active tab is revealed); dragging a split that has no room no longer writes NaN weights (and a saved layout never holds non-finite weights). (N37)
- Small controls: a `RadioButton` checked before it had a parent unchecks its new group mates when inserted; `Edit.clear` works on a read-only edit (as in Delphi); a csDropDown `ComboBox` recomputes `itemIndex` from its text after `items=`, `add`, `insert`; its popup closes when the combo is hidden or disabled (new `Control.parentChanged` and `enabledChanged` hooks). (N36)
- `Memo.lines.add "a\nb"` on a pristine memo makes two lines like it does later (it made one line with a space). (N34)
- `SpinEdit`: `value` takes typed text into account (it was stale until Enter or focus loss), a paste keeps only the digits (and a leading minus), a number too large for an `int` clamps to the range instead of reverting, and the commit on focus loss no longer depends on the edit's `onExit`, which the application may replace. (N33)
- Grids: when the current cell moves on its own (`rowCount` / `colCount` shrink, `insertRow`, `deleteRow`) `onSelectCell` and `onSelectionChanged` fire. A sort leaves the cell in place, so it fires nothing. (N31)
- ListView: a right click selects the item under the pointer when it is not selected (N30). The in-place editor of ListView and TreeView is clipped to the viewport (parked off screen when its row is hidden) and ListView re-lays it out after `sortItems`. (N32)
- `ListColumns.move` moves the cells of the stored items with the header (they stayed in place, so the text sat under the wrong header). (N29)
- The numpad Enter key arrives as Enter (default buttons, Edit, CodeEdit, grids
  handled only the main Enter key). (N19)
- The first use of a system font family no longer waits for a listing of every installed font: on Linux/BSD `fc-list` is asked for that family only; the Windows/macOS font folder scan is cached in the user's cache folder (`nimvcl/fontscan.tsv`). Replaced `registerFontFamilyData` bytes are freed once no rendering context can read them (they were kept forever). (Q7)
- `Application.shutdown` frees the windows modal forms first, then the others in reverse order of creation. (N22)
- Closing the main form first closes the other open forms (`onCloseQuery`, `onClose`); one that stays open cancels the close. A form closed with `caFree` fires `onHide`. (N21)
- A form released with `caFree` stops the `Timer`s it owns (they kept firing after the window was gone). (N23)
- A form's `constraints` reach the OS window (`PlatformWindow.setMinSize` / `setMaxSize`), so the window manager no longer lets the user resize below the minimum and the form does not fight back. (N20)
- Compiling with `--mm:refc` or `--mm:markAndSweep` is now a compile-time error where `runOnUi` / the file dialog callbacks are used (they are only safe under ORC/ARC). (N44)
- A Defect (index error, assertion) in an event handler, queued job, idle
  hook or paint no longer ends the application: it goes to `onException`, or
  without one it is logged to stderr and the loop continues. Set
  `Application.reraiseDefects = true` for the old behaviour. (N1)
- A queued job that opens a modal dialog no longer holds back the jobs queued
  after it (worker results stalled behind a message box). (N8)
- Saving a form writes an object reference (`focusControl`, `popupMenu`, `images`,
  `action`, `menu`...) only when its target is in the saved tree; a deleted
  component no longer makes a file that fails to load. (N2)
- `CodeEdit.saveToFile` / `CodeModel.saveFile` write to a temporary file with
  checked writes and replace the target only on success; a failure raises
  IOError and the text stays modified. `saveToFile(path)` now renames through
  `fileName=` (the language follows). New `saveCopyTo(path)` and
  `CodeModel.saveCopy` write a copy without renaming or marking saved. (N3)
- `CodeEdit.loadFromFile` reads the file before it changes the name or the
  highlighter, so an unreadable file leaves the editor as it was. (N4)
- The designer's `uniqueName` also looks at components owned by other
  components (menu items, a timer in a panel) and compares names like Nim
  identifiers (`Button_1` is `Button1`), so new names cannot collide. (N6)
- The inspector no longer lists `name` when several objects are selected
  (they would all get the same name and the form file would not load). (N5)
- The inspector refuses a component name or a handler name the form file cannot
  hold (`end`, `object`, `inherited`, `true`, `false`, spaces, a leading digit;
  an empty component name). New `validNfmName` in `nimvcl/dsl/nfmsyntax`. (N7)
- `DockSite.loadLayout` checks the whole text first (version, shape, at least
  one known panel) and cancels a tab drag in progress; if the rebuild still
  fails half way, the previous layout is put back and it returns false. (N9)
- Floating dock windows are moved onto a display when restored (a saved place
  may be off every display after a monitor change), and `saveLayout` leaves
  out window positions where the origin is unknown (Wayland). New
  `PlatformWindow.clampToDisplay`. (N10)
- A `PopupMenu` is released with its owner: `Control.free` of the owner takes
  it out of the form's popup menus (its shortcuts no longer fire) and unlinks
  its actions. (N11)
- The Nim highlighter closes a pragma on a bare `}` too (`{.inline}`), no longer
  colouring the following lines as pragma. (N12)
- CodeEdit markers: those on lines deleted as a whole (selection delete, cut,
  Delete Line) are dropped instead of piling onto the next line, a line joined
  into the previous one loses its markers, Alt+Up/Down carry the markers of the
  moved lines, and undo/redo put the markers of the edit back. New
  `CodeModel.onSplice` hook (called before every raw replacement). (N13)
- Replace All edits line by line from the bottom up in one undo step, so
  markers and collapsed folds of the lines between the matches survive (and
  undo no longer keeps one huge span). Very large replacements still use one
  edit. (N14)
- Indent folds (Nim, Python...) ignore comment-only lines and the lines inside
  multi-line strings and comments when a highlighter is attached, so a
  column-0 comment no longer ends the open regions. (N15)
- Enter after `if x:  # comment` indents like `if x:` (the last code token
  decides, a comment behind the caret is looked through). (N16)
- CodeModel / CodeEdit keep a UTF-8 BOM (`hasBom`, `LoadReport.bom`) and write it
  again on save; a lone `\r` is a line break on load (`LoadReport.loneCr`),
  like other editors; Delete Line and Alt+Up/Down leave the empty line after
  the last line break alone, so the trailing newline of the file stays. (N17)
- CodeEdit: Alt+Backspace deletes the word before the caret. (N18)
- CodeEdit paint no longer copies the text of every visible line, the find
  bar matches of the visible lines are cached until the text, the lines shown
  or the search change, and a mouse drag that does not change the selection no
  longer runs the whole `touched` update (find recount, IME, events) per mouse
  move. (Q4)
- The undo history of CodeModel and MemoModel is also capped by stored text
  (64 MB, `maxUndoBytes=`) and drops its oldest steps without moving the whole
  history on every edit. (Q8)
- A font or colour set explicitly to the class default is saved when the parent's value differs (the reload inherited the parent's instead). (N24)
- `loadForm`: an enum value written like a component name (`align = alClient` with a component called `alClient`) stays the enum value; an identifier becomes a component reference only where the property takes an object. (N26)
- The reserved component names of `form`/`loadForm` now cover every property and public proc of Component, Control and Form (`icon`, `menu`, `text`, `show`, `close`, `popupMenu`...). New `isReservedFieldName` in `nimvcl/dsl/nfmsyntax`; the designer's `uniqueName` skips them and the inspector refuses such a component name. (N25)
- Loading a form file with `strict = false` skips a property whose value has the wrong type (with a warning) instead of failing the whole load; a root object that is not a Form is detached from the owner on error; `parseNfm` skips a UTF-8 byte order mark. (N27)
- Design surface: the rubber band no longer mixes controls and non-visual tiles in one selection; the tile of an inherited component cannot be moved; `onDeleted` receives the controls before they are released; undo/redo of a move or resize leaves a control whose bounds were changed since (inspector) as it is. (N28)
- Property registry: `classOf` is looked up once per run-time type and `findProp` (dotted names included) once per class and name, instead of scanning every class / property per call (object inspector rows, saving). (Q6)
- Saving an inherited form no longer re-reads and re-parses the ancestor file each time: the parsed tree is cached by path, modification time and size (also for the ancestor chain of a load). (Q9)

### Changed

- Idle work: the action `onUpdate` pass after input batches runs at most every `actionUpdateIntervalMs` (default 100 ms; 0 restores every batch; a timer wakes the loop so the last change is still shown; opening a menu always updates). The hint skips its second hit test when the hovered leaf control has a hint. PageControl / TabControl and DockTabs re-measure their tab strips only when a tab, the font or the width changed, or on paint (they did on every mouse move). (Q5)


## [0.2.1] - 2026-11-20

### Fixed

- PageControl measured its tabs from the sheet captions and ignored a
  subclass's `tabText`, so extra tab text (NimRAD's room for a close button)
  was drawn over. The new `sheetTabText` method is the one place a
  PageControl's tab text comes from.

## [0.2.0] - 2026-11-20

### Added

- `ObjectInspector`: a right click selects the row under the cursor, and
  `onContextMenu(prop, point)` lets the host show its popup for that row;
  `isOverridden(prop)` (host predicate, cached per row) draws properties that
  differ from the ancestor's value with a bold name.
- `unregisterFontFamily(name)` drops a registered family and flushes the cached
  fonts and texts that used it (a replaced bundled family comes back).
- Design-time gaps closed (Object Inspector, form files, `loadForm`):
  `StringGrid.cells` with a cell editor dialog, `colWidths` / `rowHeights`;
  `Edit.passwordChar`; `Button.images`, `imageIndex` and `imageAlignment`
  (an icon next to the caption); `Form.menu` and `Form.icon` (window icon);
  per-item images and check boxes for `ListView` and `TreeView`
  (`itemImages`, `itemSelectedImages`, `checkedItems`) with an items editor
  dialog (Add, Add child, Indent, Outdent, Up, Down).
- Property registry: `hide a, b` keeps a stored property out of the inspector.
- `ObjectInspector.setValue` also sets properties the inspector does not list.
- `propdeps`: one table of property dependencies (`tabIndex` after `tabs`,
  `cells` after `colCount` ...) shared by the registry, `loadNfm` and the
  compile-time `loadForm`, so a form file loads the same in any property order.
- `TrackBar` handles the mouse wheel when focused.

### Changed

- A disabled control (or one inside a disabled container) swallows mouse input
  instead of passing it to what lies below it, as in the VCL.
- `ComboBox` owns its items and its committed index (`items` is a
  `ComboItems`); the drop-down list is a view made for each opening.
- `ListBox`, `ListView`, `TreeView` and `DrawGrid` share row navigation,
  selection updates and the in-place editor (`rowview`), and the first three
  share type-ahead; the drag auto-scroll is shared too.
- System fonts are listed by one `fc-list` run (was `fc-match` per family).
- `StatusBar.simpleText` keeps the panels, and the size grip only takes room
  with `sizeGrip`; `FlowPanel` and `ToolBar` skip layout for unchanged values.

## [0.1.4] - 2026-11-19

Fixes from a full code review: logic first, then structure and speed.

### Fixed

- Regex search: patterns with nested repetition (`(a|aa)+$`) no longer take
  seconds or minutes; groups that can match empty (`(a*)*b`) now match.
  Whole word works with patterns that start or end with punctuation.
- Find: F3 and Replace move past an empty match; Find Previous no longer skips
  positions.
- Undo past a save point followed by a new edit no longer reports the text as
  unmodified.
- Object Inspector: leaving an unchanged editor no longer writes it back (a
  mixed multi-selection value was wiped), and committing on blur no longer
  steals focus from the clicked control.
- Form files: `TabControl.tabIndex` and other properties that depend on
  others survive save and load (properties can declare `after` dependencies);
  NaN/inf and out-of-range integers are rejected with a clear error; an
  inherited control under a non-inherited parent is rejected.
- Designer: Esc during a rubber band restores the selection; a second button
  during a drag no longer corrupts it; undo after restoring a deleted
  container works; pictures are copied into the project only on OK.
- A modal opened from a mouse handler no longer leaves capture stuck; a click
  is not delivered to a control the mouse-up handler removed.
- Freeing a control stops the timers it owns; SDL timer events are coalesced.
- `Button.modalResult` is set before `onClick`, so a handler can veto it.
- Actions: freeing an Action or ActionList restores upgraded tool buttons;
  `onUpdate` handlers may change the lists safely.
- Docking: Ctrl+Tab reaches a PageControl inside a dock panel; appending to a
  group lands last; an emptied floating window is freed after its event.
- A freed PopupMenu no longer keeps firing its shortcuts.
- StringGrid: row heights follow insert, delete and sort.
- TreeView: `selectNode` respects a refused expansion; paint no longer
  changes layout.
- ListView: deleting an unselected, unfocused item no longer fires onChange.

### Changed

- Replace all builds the new text once: one edit and one undo step (40k
  lines: 29 s to under 0.1 s).
- Layout no longer repaints the whole form; font resolution is cached and
  fallback fonts open only for non-ASCII text.
- Action updates run from a registry of action lists instead of walking every
  form after each event batch.
- Tab strips, grid sorting, multi-selection and the Object Inspector paint
  path avoid repeated work.
- Shared code: `textutil` (UTF-8 and word helpers), `ClickableControl`
  (hover/press/activation for Button, CheckBox, RadioButton, ToolButton),
  `ImageListRef` (one image-list subscription for all controls),
  `indexset` (selection as sorted runs).

## [0.1.3] - 2026-11-19

### Added

- Windows and macOS support (experimental), with CI jobs for both. System
  fonts are found by scanning the platform font folders and reading each
  file's name table; the bundled Noto fonts work everywhere.
- On macOS the Command key acts as Ctrl for shortcuts.
- macOS builds link SDL3, SDL3_ttf and SDL3_image at build time (`nim.cfg`),
  since dyld does not find Homebrew's libraries by bare name.

### Fixed

- `importPicture` stored an absolute path for a file on another drive.
- An `.nfm` `ancestor` path written with `\` is read as `/`.
- `.gitattributes` keeps LF line endings in checkouts on Windows.

## [0.1.2] - 2026-11-19

### Added

- `nimvcl/prelude`: the modules handler code needs without importing a
  component (core control/form/application, `controls/common`, the standard
  dialogs, `core/timer`, colours and fonts). `scripts/prelude_cost.sh` measures
  its compile cost.

## [0.1.1] - 2026-11-18

### Fixed

- The bundled fonts now ship inside the nimble package (`src/nimvcl/assets`),
  so a project that installs nimvcl with nimble compiles.

## [0.1.0] - 2026-11-18

First release. There are no earlier versions.

### Added

- **Core.** A control tree with VCL-style properties and events (`align`,
  `anchors`, `margins`, `padding`, `constraints`, `autoSize`, `onClick` and
  friends); one SDL3 window per `Form`, modal forms and multiple windows; keyboard
  focus, `&` mnemonics and shortcuts; `Timer`; a thread-safe `Application.queue`
  and `runOnUi`; host mode to embed the UI in an existing SDL3 application.
- **Controls.** Label, Button, CheckBox, RadioButton, Panel, GroupBox, Edit, Memo,
  SpinEdit, ComboBox, ListBox, ListView, TreeView, DrawGrid, StringGrid,
  TrackBar, ProgressBar, ScrollBar, ScrollBox, Splitter, StatusBar, ToolBar,
  PageControl, TabControl, PaintBox, Image, Bevel and Frame. ListBox, ListView and
  grids have a virtual mode for millions of rows.
- **Layout.** VCL layout with `Align` and `Anchors` measured against the design
  size, plus `FlowPanel` and `GridPanel`.
- **Menus, hints and actions.** Main menu, popup menus, hints, `ActionList` and
  `Action` shared by menu items, tool buttons, buttons, check boxes and
  shortcuts, and `ImageList`.
- **Dialogs.** `showMessage`, `messageDlg`, `inputQuery` and native Open, Save and
  folder dialogs.
- **Forms.** The `form` and `frame` macros, which declare a form with typed fields
  for its controls and check every property at compile time.
- **Form files.** `.nfm` text forms. `loadForm` builds a typed form at compile time
  and needs only the light `nimvcl/dsl/formload` module (no property registry);
  `loadNfm` and `formToNfm` load and save at run time. Visual form inheritance
  with `inherited` blocks and handler overrides.
- **Property registry, inspector and designer.** A registry that plays the part of
  Delphi's RTTI; `ObjectInspector` with editors for colours, fonts, references,
  events, pictures, image lists, string lists and collections; `FormDesigner`
  (select, move, resize, snap, reparent, create, undo) and the editor and
  designer APIs the IDE needs.
- **Docking.** `DockSite` and `DockPanel` with split, tab and floating panels,
  drop guides, and saving and loading of layouts.
- **CodeEdit.** A source code editor with gutter (line numbers, fold markers,
  breakpoint and bookmark icons), incremental Nim syntax highlighting, code
  folding, bracket matching, find and replace with a built-in regex engine, line
  commands and markers; it opens a 100 MB file in about a second and handles
  files of 2 million lines.
- **Theming and colour.** Flat light and dark themes with HiDPI and fractional
  scaling. Delphi colour semantics: `color` is a control's background and
  `font.color` its text, both inherited through `parentColor` and `parentFont`;
  `Button` derives its face, hover and pressed shades from its own color. Text
  colours can follow the theme by role (`textRole`, `muted`).
- **Fonts.** Noto Sans and Noto Sans Mono embedded in the executable (opt out with
  `-d:nimvclNoEmbedFonts`); system font families through fontconfig;
  `registerFontFamily` and `registerFontFamilyData` for project fonts; an
  automatic CJK fallback font.
- **Painting.** `Canvas` with partial repainting through a per-form backbuffer and
  dirty rectangles, and PNG and BMP screenshots that need no visible window.
- **Documentation and tests.** A getting-started page, guide pages, one page for
  each component, a gallery and demo programs, and a headless test suite
  (`nimble test`).

[0.1.2]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.1.2
[0.1.1]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.1.1
[0.1.0]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.1.0
[0.1.3]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.1.3
[0.1.4]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.1.4
[0.2.0]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.2.0
[0.2.1]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.2.1
[0.3.0]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.3.0
[0.4.0]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.4.0
[0.4.1]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.4.1
[0.5.0]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.5.0
[0.5.1]: https://github.com/Vyrnexis/nimvcl/releases/tag/v0.5.1
