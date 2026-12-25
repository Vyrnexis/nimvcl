# MainMenu, PopupMenu and MenuItem

The menu bar and context menus (Delphi `TMainMenu`, `TPopupMenu`,
`TMenuItem`). Menus open as real popup windows.

## Quick example

```nim
let menu = newMainMenu(form)                  # becomes form.menu
let file = menu.addItem("&File")
file.addItem("&Open...", proc(s: MenuItem) = echo "open", shortcut("Ctrl+O"))
file.addSeparator()
file.addItem("E&xit", proc(s: MenuItem) = form.close(), shortcut("Alt+F4"))

let ctx = newPopupMenu(form)                  # right click menu
ctx.addItem("Copy", proc(s: MenuItem) = echo "copy")
ctx.addItem("Paste")
let area = newPanel(form, "Right-click me", 16, 16, 240, 120)
attachPopupMenu(area, ctx)                    # right click, Shift+F10, Menu key
```

## MenuItem properties

| Name | Type | Description |
|---|---|---|
| `caption` | string | `&` mnemonic, `&&` is a literal `&`, `"-"` is a separator |
| `hint` | string | Shown in a `StatusBar` with `autoHint` while the item is highlighted |
| `shortcut` | `Shortcut` | Shown right-aligned and fires the item anywhere in the form |
| `checked` | bool | Check mark |
| `autoCheck` | bool | A click toggles `checked` |
| `radioItem`, `groupIndex` | bool, int | Radio items: a click unchecks the others in the group |
| `enabled`, `visible` | bool | State |
| `imageIndex` | int | Icon from the menu's `images` ([ImageList](imagelist.md)) |
| `action` | Action | Link to an [Action](../guide/actions.md) |
| `count`, `item[i]`, `parent` | | Sub-items |

## Events

| Event | Description |
|---|---|
| `MenuItem.onClick(sender: MenuItem)` | The item was chosen |
| `PopupMenu.onPopup(sender)` | Just before the popup opens: enable, hide and fill items here. `sender.popupComponent` is the control it opens for, so controls can share a menu |
| `Control.onContextPopup(sender, pos, handled)` | A context menu is asked for. `pos` is in the control's coordinates, `(-1, -1)` from the keyboard. Set `handled = true` to show your own or none; otherwise the control's menu opens, then the parents are asked |

## Methods

| Method | Description |
|---|---|
| `item.addItem(caption, onClick, shortcut)` | Add a sub-item and return it |
| `item.addSeparator()`, `add(item)`, `insert`, `delete`, `clear` | Edit the tree |
| `item.click()` | Run the item |
| `menu.images = list` | Icon column (MainMenu and PopupMenu) |
| `parseShortcut("Ctrl+S")` / `shortcut(...)` | Build a `Shortcut` |
| `attachPopupMenu(control, menu)` | Bind a popup menu to a control |
| `popup.popup(form, x, y)` / `popupAt(control)` | Open it by hand |
| `popup.popupComponent` | The control (or tray icon) it last opened for |
| `form.menu`, `form.menu = menu` | Get or set the form's main menu |

## The menu of text controls

`Edit`, `Memo`, `CodeEdit` and the edits inside other controls show Undo, Redo,
Cut, Copy, Paste, Delete and Select All on a right click, when neither they nor
their parents have a `popupMenu`. To show nothing, set `handled = true` in
`onContextPopup`. For the same commands in your own menus use
[`Action.editCommand`](../guide/actions.md).

## Tips

* Menu items are components, not controls. Create loose ones with
  `newMenuItem(caption, onClick, shortcut)` and `add` them.
* Shortcuts, F10, Alt+letter and the context-menu keys run through the form's
  key-handler chain, so they only fire for keys the focused control did not use.
* Menu bar mnemonics win over control mnemonics.
* Keyboard: Up/Down, Left/Right for submenus, Enter or Space, Esc, letters.
* Clicking outside closes the menu and the click is swallowed.

More details: [Popups and menus](../popups-menus.md).

## At design time

The Object Inspector's `items` property of a `MainMenu`, a `PopupMenu` or a
`MenuItem` opens the collection editor (Add, Delete, Up, Down and an inspector
for the selected item; sub-items open another editor). `Control.popupMenu` (`c.popupMenu = pm`, nil
removes it) is the property form of `attachPopupMenu` and is saved in the form
file as `popupMenu = pm`. Context menus are handled by the library itself (the
nearest control up the parent chain with a menu serves the right click, Shift+F10 and
the Menu key), so the control's own `onMouseUp`, `onKeyDown`... stay yours. `MenuItem.action`
and `Control.action` link an `Action` by name.

[Back to the index](../README.md)
