# Popups, menus and hints

Modules: `core/popup.nim` (popup windows), `controls/menus.nim`
(`MenuItem`, `PopupMenu`, `MainMenu`), `controls/hint.nim` (tooltips). The
umbrella must import `menus` and `hint` for shortcuts and hints to be active
(they register themselves with `Application.addEventObserver`).

## PopupWindow

`showPopup(owner, content, anchorRectInForm, placement, kind, parent)` opens a
borderless window next to an anchor rectangle (owner logical px). `content` is
a `Container` sized by the caller. It has its own `UiRoot` and `RenderContext`.
The owner must be shown, otherwise it raises `ValueError`.

```nim
let pick = newButton(form, "Pick...", 16, 16)
pick.onClick = proc(sender: Control) =
  let list = newListBox(nil, 0, 0, 160, 120)
  list.items = @["Red", "Green", "Blue"]
  let content = newPanel(nil, "", 0, 0, 160, 120)
  list.parent = content
  let popup = showPopup(form, content, sender.clientToForm(sender.clientRect))
  list.onClick = proc(s: Control) =
    if list.itemIndex >= 0: pick.caption = list.items[list.itemIndex]
    closePopup(popup)
```

`popup.onClosed` runs when it closes, however that happens. For a list that only
shows while the user goes on typing in the owner, pass `takesFocus = false` and set
`popup.inputToOwner = true`: keys, text and the mouse input meant for the owner then go there.

* Created with `SDL_CreatePopupWindow` (`WINDOW_POPUP_MENU` for menus,
  `WINDOW_TOOLTIP` for hints), offset relative to the owner window, so it
  works with `xdg_popup` on Wayland. A submenu is created as a child of the
  popup below it (offset relative to that popup), as `xdg_popup` grabs require.
* Placement flips to the other side when the preferred one does not fit in the
  display's usable bounds, then slides (`placePopup`). On Wayland clients do
  not know window positions, so only the anchor-relative position is used and
  the compositor constrains the popup.
* Offsets are in the parent's logical coordinates (scaled by the parent's
  `coordScale`), while popup dimensions use the popup's own effective scale
  (inheriting the parent's `forcedScale` unless overridden, and `userZoom`).
  See the [HiDPI and scaling contract](guide/theming.md#hidpi-and-scaling-contract).
* Where the driver cannot create popups (SDL `offscreen`: "not supported") the
  platform layer creates a borderless always-on-top utility window at the same
  place (`PlatformWindow.popupFallback`). The logic is identical; this is what
  the tests run on.
* Menu popups form a chain per owner. A press anywhere else closes the chain
  and is swallowed (the release still arrives, so no capture is left behind);
  keys go to the topmost popup (`content.doKeyDown`) whichever window SDL says
  has the focus; Esc closes the topmost; the owner losing the focus to a
  window outside the group closes all. Hiding/freeing the owner, starting a
  modal form and `Application.shutdown` close popups too.
* Popups of the modal form work; popups of gated forms ignore input.
* Tooltips are outside the chain and take no input.

| | Wayland | X11 | offscreen |
|---|---|---|---|
| window | xdg_popup (grabbing for menus) | override-redirect popup | fallback top-level window |
| keyboard focus | the popup | the owner | the fallback window |
| position/flip | compositor | our flip, owner position from SDL | our flip |

## Key handlers

One chain per `UiRoot` (forms and hosts share it): `ui.addKeyHandler(id, hook)`
(`Form.addKeyHandler` forwards to it), `removeKeyHandler`, `hasKeyHandler`.
A focused control whose `wantsKey` returns true gets a key before everything else.
Keys the focused control did not use go through, in this order: Tab focus
traversal, the application's own `ui.onUnhandledKey` hook, the handlers in
registration order (default/cancel buttons "dialog", menu shortcuts "menus",
PageControl Ctrl+Tab "pages"), then Alt+letter control mnemonics. Registration
order therefore only matters between handlers that claim the same key.

## Mnemonics

`&` in a caption underlines the next character while Alt is held (`&&` is a
literal `&`; any script works, case-insensitively, as the mnemonic is a
lowercased `Rune`). `parseMnemonic`, `displayText`, `mnemonicOf` and
`drawMnemonic` are in `controls/common.nim`. The Alt state lives on `UiRoot`
(`altHeld`; `control.altHeld`). Alt+letter calls the method
`activateMnemonic(ch: Rune)` of the first visible, enabled control (tree order) that
claims it, unless a menu bar item took the key first: Button clicks,
CheckBox/RadioButton focus and toggle, Label focuses its `focusControl`,
TabSheet captions select the page, GroupBox focuses its first control.

## Modal forms

`showModal` makes the form owned by the active form (else the innermost modal,
else the main form): it is centred on it (unless `position = poDesigned`; the
centring is redone after `onShow`, which may resize), set as an SDL modal
child, and all other forms ignore input (`acceptsInput`). `form.modalOwner`.
For waiting on something without a form use
`runModalLoop(until: proc(): bool)` (application.nim; gates every form, closes
popups); `beginModalState` / `endModalState` are the underlying pair. The file
dialogs' `executeModal` uses it.

## Menus

See the module comment of `controls/menus.nim`. `form.menu = mainMenu` (or
`newMainMenu(form)`) puts the bar at the top; `control.popupMenu = menu` (or
`attachPopupMenu(control, menu)`) gives right-click / Shift+F10 / Menu key.
From the control up to the form, `onContextPopup` is asked first and then the menu;
a text control that nobody answered for shows its edit menu. One menu can serve
several controls: `popupComponent` is the one it opened for. Radio items: `radioItem` plus
`groupIndex` (clicking unchecks the others of the group in the same parent).

## Menu icons and actions

`MainMenu.images` / `PopupMenu.images` (an `ImageList`) plus `MenuItem.imageIndex`
add an icon column to the dropdowns (disabled items are drawn faded; a checked
item with an icon gets a sunken frame instead of a check mark). `ToolBar.images`
with `ToolButton.imageIndex` does the same for toolbars (`glyph` and `image` keep
working and win). `item.action = a` links a menu item to an `Action`
(controls/actions.nim): the item mirrors its caption, shortcut, icon, enabled and
checked state, clicking it runs the action, and the action list (not the item)
fires the shortcut. `menus.menuOpening` is called just before a dropdown is
built (actions refresh their `onUpdate` there).

## Hints

`Application.showHint`, `Application.hintPause` (600 ms), 100 ms within
1000 ms of the last hint (`gHintShortPause`, `gHintRecentWindow`). Hides on leave,
click, wheel, key, focus loss; never while a menu is open. The text is the `errorText`
or else the `hint` of the control, or of the nearest parent that has one. Lists, trees
and grids also show the full text of a clipped item (`showClippedHints`); a control of
your own does so by overriding `clippedHint`. A `StatusBar` with `autoHint` shows the
hints, those of highlighted menu items too.

## Focus requests

`setFocus(c)`, `form.activeControl = c`, a Label's `focusControl` and mnemonics
all go through `Control.focusTarget`: a composite that is not focusable itself
forwards to its inner edit (an editable `ComboBox`, `SpinEdit`), so
`label.focusControl = combo` works for every combo style. `ListBox.showFocusRect`
(default true) turns the accent focus ring off for lists embedded in another
control (the combo's drop-down).


## Shortcut profiles

Keep a table of factory bindings and resolve each profile against that table.
The first shortcut is the one shown in menus. Assign any remaining keys to the
action's `secondaryShortcuts`. An empty replacement removes all keys for that
action. Resolve with no overrides to restore the defaults.

```nim
import nimvcl

let defaults: seq[ShortcutBinding] = @[
  ("save", @[shortcut("Ctrl+S")]),
  ("open", @[shortcut("Ctrl+O")])]
let bindings = resolveShortcuts(defaults, [
  ("save", @["Primary+O", "F2"]),
  ("open", @["Primary+S"])])
doAssert bindings[0].keys[1] == shortcut("F2")
```

Resolve the entire table before updating any actions. Swaps work in either
order. Unknown or repeated command IDs, malformed keys and collisions (including
alternatives) raise `ValueError`. Command IDs are case-sensitive. Key names
ignore case. Use one key after the modifiers, for example `Alternate+Shift+F3`.
`Primary`, `Control` and `Ctrl` map to the same control state, which also
includes Command on macOS. `Alternate` means Alt. Spell a literal plus as
`Plus`. Multi-step chords are outside this API.
