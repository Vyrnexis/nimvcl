# Drag and drop

Drag an item from one control to another, in the same form or another one. What
is dragged is always a control, the *source*. The handlers ask the source for the
item, such as its `itemIndex`. For files dropped by another program see
`Form.onDropFiles` in [Application and forms](application-and-forms.md).

```nim
let names = newListBox(form, 10, 10, 150, 200)
let team = newListBox(form, 180, 10, 150, 200)
names.dragMode = dmAutomatic

team.onDragOver = proc(sender, source: Control, x, y: float32,
                       state: DragState, accept: var bool) =
  accept = source == names and names.itemIndex >= 0

team.onDragDrop = proc(sender, source: Control, x, y: float32) =
  team.items.add names.items[names.itemIndex]
```

## Starting

| | |
|---|---|
| `dragMode = dmAutomatic` | Pressing and moving the left button drags the control |
| `beginDrag(immediate = false, threshold = 5)` | From code, in `onMouseDown`: only for some items, for example |

The drag begins once the mouse has moved `threshold` px, so a click stays a click.
`beginDrag` does nothing when the left button is not down.

## Events

| Event | On | When |
|---|---|---|
| `onStartDrag(sender)` | source | The mouse has moved far enough |
| `onDragOver(sender, source, x, y, state, accept)` | target | Enter, move and leave (`state`). `accept` is true at first; set it to false to refuse |
| `onDragDrop(sender, source, x, y)` | target | Dropped on a control that accepted. No `dsDragLeave` comes before it |
| `onEndDrag(sender, target, x, y)` | source | Always last. `target` is nil when nothing took the drop |

A control without `onDragOver` is passed over: its parent is asked instead.

`dragSource()` is the control being dragged, or nil. `dragShift()` tells which
modifier keys are held, for example Ctrl to copy instead of move. `endDrag(false)`
cancels from code, and Escape does so for the user. `dragCursor` is the mouse
cursor over a control that accepts.

Holding the mouse near an edge scrolls a list, tree, grid or `ScrollBox`.

## Between forms on Wayland

Wayland does not tell a program where its windows are. Another form therefore
learns of the drag only when it is dropped: its `onDragOver` and `onDragDrop` come
right after each other, without marking the place beforehand. Dragging inside one
form works as everywhere else.

## Your own controls

Return true from `acceptsDrag` to be a target without an `onDragOver` handler.
Override `dragOver` and `dragDrop` to mark the item under the mouse, `dragStartsAt`
to refuse a start in some places, and `dragScroll` to scroll.
