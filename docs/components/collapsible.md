# CollapsiblePanel and Accordion

Expandable disclosure panels and stacked accordion containers
(`nimvcl/controls/collapsible`).

In the NimRAD Tool Palette, both live under **Containers**.

## Quick example

```nim
let acc = newAccordion(form, 12, 12, 260, 260)
acc.allowMultiple = false

let general = acc.addSection("General", expanded = true)
discard newLabel(general, "Theme and startup", 8, 40)

let advanced = acc.addSection("Advanced", expanded = false)
discard newCheckBox(advanced, "Verbose logging", false, 8, 40)

general.onToggle = proc(s: Control) =
  echo "general expanded: ", CollapsiblePanel(s).expanded
```

## CollapsiblePanel

Inherits `Container`. Clicking the header bar, or `Space` or `Enter`
while the panel has the focus, toggles `expanded`. Set `tabStop = false` to leave
it out of the Tab order.

| Persisted property | Type | Description |
|---|---|---|
| `caption` | `string` | Header text (shown with `v ` / `> ` indicator) |
| `expanded` | `bool` | Whether the panel body is open (default `true`) |
| `expandedHeight` | `float32` | Preserved height when expanded |
| `headerHeight` | `float32` | Header height in logical pixels (minimum `20`, default `28`) |
| `onToggle` | `NotifyEvent` | Fired when `expanded` changes |

Methods: `toggle()`.

## Accordion

Inherits `Container`. Manages child `CollapsiblePanel` sections added with
`addSection`.

| Persisted property | Type | Description |
|---|---|---|
| `allowMultiple` | `bool` | Allow more than one section expanded at once (default `false`) |

Methods: `sections`, `addSection(caption, expanded = false)`,
`expandSection(index)`.

## Tips

* When `allowMultiple = false`, `Accordion` enforces single-section expansion
  independently of `onToggle`, so attaching your own `onToggle` handler or
  loading sections from `.nif` preserves exclusivity.
* See [Panel and GroupBox](panel.md) for non-collapsible containers.

[Back to the index](../README.md)
