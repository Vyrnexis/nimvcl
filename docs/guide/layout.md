# Layout

Placement works like the VCL. Each control has `left`, `top`, `width`, `height`
(logical pixels, relative to its parent), plus `align`, `anchors`, `margins`,
`constraints` and `autoSize`. A container lays out its children whenever it or
a child changes.

## Align

`align` docks a control to a side of its parent.

| Value | Effect |
|---|---|
| `alNone` | Free placement with `left`/`top` (default), see anchors |
| `alTop`, `alBottom` | Full width, keeps its own `height` |
| `alLeft`, `alRight` | Full height, keeps its own `width` |
| `alClient` | Fills what is left |
| `alCustom` | The parent decides (`customAlign`, used by ToolBar) |

Order matters. Same-aligned siblings stack in child order (the order you
created them): top ones from the top down, bottom ones from the bottom up, then
left, right, and finally `alClient`.

```nim
let header = newPanel(form, "Header")
header.align = alTop
header.height = 40

let side = newPanel(form, "Sidebar")
side.align = alLeft
side.width = 160

let body = newPanel(form, "Body")
body.align = alClient
```

## Anchors

For `alNone` controls, `anchors` says which edges keep their distance when the
parent is resized. The default is `{akLeft, akTop}`.

```nim
let edit = newEdit(form, "", 16, 16, 300)
edit.anchors = {akLeft, akTop, akRight}      # grows with the window

let ok = newButton(form, "OK", 220, 250, 80, 28)
ok.anchors = {akRight, akBottom}             # sticks to the bottom-right corner
```

* left and right: the width grows,
* only right: the control moves right,
* neither: it keeps its proportional center.

### Side-to-side anchoring (`AnchorSides`)

For Lazarus-style layouts where edges attach directly to a sibling or the
parent container with a fixed gap, configure `AnchorSides` with
`setAnchorSide(kind, target, side = asrTop, space = 0'f32)` (or the individual
properties `anchorLeftControl`/`anchorLeftSide`/`anchorLeftSpace`, and matching
`Top`, `Right`, and `Bottom` properties):

| `AnchorSideRef` | Meaning on horizontal (`akLeft`/`akRight`) | Meaning on vertical (`akTop`/`akBottom`) |
|---|---|---|
| `asrTop` | Target's left edge | Target's top edge |
| `asrBottom` | Target's right edge | Target's bottom edge |
| `asrCenter` | Target's horizontal center | Target's vertical center |

```nim
let f = newForm(width = 400, height = 300)
f.name = "AnchorForm"

let lbl = newLabel(f, "Name:", 16, 20, 60, 24)
lbl.name = "NameLabel"
let ed = newEdit(f, "", 0, 0, 100, 24)
ed.name = "NameEdit"
let okBtn = newButton(f, "OK", 0, 0, 80, 28)
okBtn.name = "OkButton"
let cancelBtn = newButton(f, "Cancel", 0, 0, 80, 28)
cancelBtn.name = "CancelButton"

# Edit sits 8 px right of NameLabel, stretched to 16 px from Form right,
# and vertically centered on NameLabel.
ed.anchors = {akLeft, akTop, akRight}
doAssert ed.setAnchorSide(akLeft, lbl, asrBottom, 8)
doAssert ed.setAnchorSide(akRight, f, asrBottom, 16)
doAssert ed.setAnchorSide(akTop, lbl, asrCenter, 0)

# CancelButton sticks 16 px inside the bottom-right corner of Form.
cancelBtn.anchors = {akRight, akBottom}
doAssert cancelBtn.setAnchorSide(akRight, f, asrBottom, 16)
doAssert cancelBtn.setAnchorSide(akBottom, f, asrBottom, 16)

# OkButton sits 8 px left of CancelButton (declared before CancelButton;
# the topological solver resolves dependencies regardless of child order).
okBtn.anchors = {akRight, akTop}
doAssert okBtn.setAnchorSide(akRight, cancelBtn, asrTop, 8)
doAssert okBtn.setAnchorSide(akTop, cancelBtn, asrTop, 0)

f.layout()
# ed.left == 84, ed.width == 300, ed.top == 20
# cancelBtn.left == 304, cancelBtn.top == 256
# okBtn.left == 216, okBtn.top == 256
```

Use `anchorSide(kind)` to inspect an edge, `hasAnchorSides()` to check whether
any edge targets a control, and `clearAnchorSide(kind)` / `clearAnchorSides()`
to clear targets. `AnchorSides` persist in `.nif` files (`anchorLeftControl`,
`anchorLeftSide`, `anchorLeftSpace`, ...).

**Cycle and parent rules.** `setAnchorSide` returns `false` (leaving the edge
unchanged) and `wouldCreateAnchorCycle(kind, target)` returns `true` for:

* self-anchors (`a.setAnchorSide(akLeft, a)`),
* direct or indirect same-axis cycles (`b -> a` then `a -> b`, or
  `b -> a`, `c -> b` then `a -> c`),
* unrelated controls that are neither the control's parent nor a sibling in the
  same parent container.

Anchoring the orthogonal axis is allowed: if `c` already depends on `a`
horizontally (`akLeft`), `a.setAnchorSide(akTop, c, asrBottom, 4)` succeeds
because the axes are independent. Freeing a target clears references pointing
to it on siblings.

### The design-size baseline

As in Delphi, anchors work from the size the form was *designed* at. A control
remembers the rectangle you gave it and the parent size that went with it.
At layout time nimvcl adds the total size change since then. Two consequences:

* A tiling window manager may resize the window before your first frame. That
  does not count as a design change, so your layout is not distorted.
* Resizing is drift-free. Returning to the design size restores the exact
  original positions.

Set `left`, `top`, `width`, `height` (or call `setBounds`) when you place a
control. That is what records the baseline.

#### Containers that your layout sizes

A container that you never sized yourself has no design size of its own. It
starts at its constructor's default (a panel is 200x100) and is then stretched
by `align`, so its *first layout* size is its baseline. The natural code works:

```nim
let body = newPanel(page)            # no width/height given
body.align = alClient
let edit = newEdit(body, "", 10, 10, 100)
edit.anchors = {akLeft, akTop, akRight}
form.show()
# edit keeps left 10 and width 100 at the panel's first real size; from there
# it follows every resize (it grows when the panel grows).
```

The rule in one sentence: **a container's design size is the size you gave it
explicitly (`width = ...`, `setBounds`, or width/height passed to the
constructor); without one, it is its size at its first layout.** Children you
add before that first layout are placed against that size. Children you add
later are relative to the container's size at that moment.

If you do size a container explicitly, say `newPanel(page, "", 0, 0, 400, 300)`
and then `align = alClient`, the anchors are relative to 400x300 and the child
moves or stretches by however much bigger the panel turns out. Use this when you
laid your children out for a particular size. Containers that are hidden
(`visible = false`, like the inactive pages of a `PageControl`) get their first
layout when they are first shown.

## Margins and padding

`margins` (on a control) is the space around it. `padding` (on a container) is
the space kept free inside it. Both take a `Spacing`:

```nim
let a = spacing(8)             # all four sides
let b = spacing(12, 6)         # horizontal, vertical
let c = spacing(1, 2, 3, 4)    # left, top, right, bottom
```

```nim
let card = newPanel(form)
card.align = alClient
card.padding = spacing(12)           # children stay 12 px from the edges

let label = newLabel(card, "Name")
label.align = alTop
label.margins = spacing(0, 0, 0, 4)  # 4 px gap below
```

Padding only affects aligned children. `GroupBox` computes its own padding so
children sit below the caption; use its `clientArea` for `alNone` children.

## Constraints

`constraints` clamps the size. A value of 0 means "no limit".

```nim
form.constraints = constraints(minWidth = 400, minHeight = 300)
```

## autoSize

With `autoSize = true` a control takes its `preferredSize()` in the dimension its
`align` lets it own. Labels, check boxes and radio buttons are autoSize by
default (until you pass an explicit width or height to the constructor).

```nim
let lbl = newLabel(form, "Some text")   # sizes itself to the text
let btn = newButton(form, "Wide button")
btn.autoSize = true                     # width follows the caption
```

Measuring text needs a window, so a label keeps its size until its form is
shown.

## FlowPanel and GridPanel

Two panels position their children themselves and ignore their `align`:

* [FlowPanel](../components/flowpanel.md): children flow in rows and wrap.
* [GridPanel](../components/gridpanel.md): rows and columns with absolute,
  auto and percent tracks.

## Scrolling content

Children with `alNone` inside a [ScrollBox](../components/scrollbox.md) live in
content coordinates and scroll. Aligned children stay put.

## Rounding

Every position and size computed by layout is snapped to a whole logical pixel,
so there are no gaps or overlaps between neighbors.

[Back to the index](../README.md)
