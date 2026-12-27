# Accessibility

nimvcl can describe a running UI to assistive technology such as the Orca screen
reader. It works in two layers: a toolkit-neutral **snapshot** of the controls,
and, on Linux, an **AT-SPI bridge** that publishes the snapshot on the
accessibility bus. Both are part of `import nimvcl`.

## The snapshot

`buildA11ySnapshot(form, appName = "nimvcl")` walks a form and returns an
`A11ySnapshot`: a flat list of `A11yNode`s with a role (`A11yRole`: `arButton`,
`arTextField`, `arList`, ...), name, description, value, states (`A11yState`:
`asVisible`, `asFocused`, `asSelected`, ...), screen bounds and parent and child
links. It is plain data and never calls a platform API, so you can build one in a
test and look at it. Roles, names (a `Label` that targets a control names it) and
values are inferred from the standard controls.

```nim
let saveBtn = newButton(form, "&Save", 16, 16)
saveBtn.onClick = proc(sender: Control) = echo "Save requested"
form.show()
let snap = buildA11ySnapshot(form, "MyApp")
for node in snap.nodes:
  if node.control == saveBtn and node.isActionable():
    echo node.role, " ", node.name
    discard snap.activateNode(node.id)
    break
```

`buildA11ySnapshot(builder, [form1, form2], appName)` covers several forms; each
becomes a window under one application node (`A11yRootId`).

Node ids are numbers from an `A11yBuilder`. They stay the same for as long as a
control stays in its form, so a screen reader that holds a reference keeps
reaching the same control. The functions without a builder argument use
`defaultA11yBuilder()`.

Queries on a snapshot: `findNode`, `isActionable`, `acceptsInput` (false for a
form blocked by a modal dialog), `activateNode`, `focusNode`, `indexInParent` and
`nodeAtPoint`.

Segmented controls expose one tab per choice with a selected state and a
default action. Importing the Object Inspector also registers its header,
sort button and visible tree rows. Activating an expandable row toggles it.
The snapshot omits password values and in-place inspector editor buffers.

For virtual rows that move when sorted, use a stable, nonempty `keyName`
instead of the row index. A builder-specific provider runs before providers
registered with `registerA11yProvider`. Remove temporary registrations with
`unregisterA11yProvider`. The AT-SPI bridge uses the same snapshot actions.

### Correcting what is inferred

Use the button from the example above. The builder stores the overrides,
so build a fresh snapshot after setting them.

```nim
setA11yMeta(saveBtn, A11yOverride(
  name: some("Save the document"),
  description: some("Writes the file to disk")))
```

`A11yOverride` can also change the role, value, `activatable` or states
(`addStates`, `removeStates`), hide a control and its subtree (`hidden`), or
supply the items of a list that draws its rows itself (`virtualItems`, an
`A11yVirtualItem` carries its `positionInSet` and `setSize`; the `virtualItems`
helper builds them from names). `clearA11yMeta(c)` removes a correction. For a
custom control, `builder.addProvider(proc(c, node, items): bool)` lets it describe
itself. Lists expose at most `builder.maxVirtualItems` items (default 500), and
`setSize` stays exact.

### Closing forms

The builder keeps an id for each control. When a form closes and you build
snapshots of a subset of forms, call `retireA11yForm(form)` (or
`builder.retireA11yForm(form)`) so its ids are forgotten.

## Linux AT-SPI bridge

`AtspiBridge` (`nimvcl/platform/atspi`) is **opt-in**: nothing is published
unless your program creates a bridge. There is no compile-time flag. It loads
`libdbus-1` at run time, so there is no link dependency on D-Bus, GLib or at-spi2.
It implements the `Accessible`, `Application`, `Component` and `Action`
interfaces. A successful reply to `DoAction(0)` or `GrabFocus` means the bridge
accepted the request. After sending the reply, `pump` runs the handler outside
D-Bus dispatch. An activation calls `onActivate` or, by default, `activateNode`.
If the handler opens a modal dialog, its event loop can keep answering queries.

```nim
let bridge = newAtspiBridge("MyApp")
if bridge.isAvailable:
  Application.onIdle = proc() =
    bridge.update(buildA11ySnapshot(form, "MyApp"))   # when the UI changed
    bridge.pump()                                     # answers pending queries
Application.run(form)
bridge.close()
```

The bridge does nothing, and `isAvailable` is false, when `libdbus-1` is missing,
when no accessibility bus can be found (`AT_SPI_BUS_ADDRESS`, or
`org.a11y.Bus.GetAddress` on the session bus), when `NO_AT_BRIDGE=1` is set, and
on other platforms, so it is safe to create unconditionally. `newAtspiBridge(appName,
connect = false)` builds one that never connects.

| Name | Description |
|---|---|
| `newAtspiBridge(appName = "nimvcl", connect = true)` | Create the bridge; never raises |
| `update(snapshot)` | Publish a new snapshot; queries are answered from it |
| `pump()` | Non-blocking: answer pending queries. Call it from `Application.onIdle`, a `Timer`, or a `watchFd` handler |
| `pollFd()` / `hasPending()` | The connection's descriptor (-1 without one) and whether read requests still wait, for `watchFd` |
| `isAvailable` | Connected to an accessibility bus |
| `onActivate` | `proc(snap: A11ySnapshot, id: uint64): bool` run by `DoAction`; nil uses `activateNode` |
| `close()` | Leave the registry and close the connection; safe to call twice |

On Linux [`watchFd`](threads-and-timers.md#watch-a-file-descriptor) answers as soon
as a query arrives and costs nothing between queries:

```nim
let watch = watchFd(bridge.pollFd, proc() =
  bridge.update(buildA11ySnapshot(form, "MyApp"))
  bridge.pump(),
  proc(): bool = bridge.hasPending)     # nil where unsupported: use a `Timer`
```

Assistive technology cannot activate or focus controls of a form that a modal
dialog blocks.

[Back to the index](../README.md)
