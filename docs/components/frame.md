# Frame

A reusable group of controls (Delphi `TFrame`). Declare it once with the
`frame` macro, then drop as many instances as you like into forms or panels.

## Quick example

```nim
frame AddressFrame:
  width = 220; height = 70
  Edit street:
    placeholder = "Street"
    align = alTop
  Edit city:
    placeholder = "City"
    top = 34

let billing = newAddressFrame(form, 16, 16)
let shipping = newAddressFrame(form, 16, 100)
billing.street.text = "Main St"            # typed fields, per instance
```

It works the same inside a `form` block:

```nim
form Order:
  AddressFrame billing:
    top = 10
  AddressFrame shipping:
    top = 90
```

## Common properties

| Name | Type | Description |
|---|---|---|
| Named children | typed fields | `billing.street` is an `Edit` |
| `var x: T` | field | Extra fields declared in the `frame` block |
| `align`, `anchors`, `width`, `height` | | Like any control |

## Events

Whatever the children expose. Add your own procs inside the `frame` block:

```nim
frame Counter:
  var count: int
  Button plus:
    caption = "+"
    onClick: inc self.count
```

## Methods

The macro generates `type X* = ref object of Frame`, `initX` and
`newX(parent, left, top, width, height)`. Plain `newFrame(parent, ...)` makes an
empty transparent frame.

## Live-linked frames (`frameSource` and `override`)

Instead of copying a frame's layout into every host form, a `.nif` host can link
to a `.nif`-backed `Frame` unit with `(frameSource "...")`. Changes to the
source frame apply to every host the next time it is loaded or compiled, while
per-instance differences are stored in `(override ...)` blocks.

`card.nif` (the source frame):

```
(.nif27)
(form :Card Frame
  (width 240)
  (height 120)
  (object :TitleLabel Label (caption "Source"))
  (object :ApplyButton Button (onClick applyClick)))
```

`host.nif` (two live instances, one with an overridden caption):

```
(.nif27)
(form :CardHost Form
  (object :FirstCard Frame (frameSource "card.nif")
    (left 12)
    (override :TitleLabel Label (caption "First")))
  (object :SecondCard Frame (frameSource "card.nif") (left 270)))
```

Compile both with `loadForm` (`nimvcl/dsl/formload`, re-exported by
`nimvcl/dsl/nfm`):

```nim
import nimvcl
import nimvcl/dsl/nfm

loadForm Card, "card.nif"
proc applyClick(self: Card, sender: Control) =
  self.TitleLabel.caption = "Clicked"

loadForm CardHost, "host.nif"

let host = newCardHost()
echo host.FirstCard.TitleLabel.caption   # "First"
echo host.SecondCard.TitleLabel.caption  # "Source"
host.SecondCard.ApplyButton.click()
echo host.SecondCard.TitleLabel.caption  # "Clicked"
echo host.FirstCard.TitleLabel.caption   # "First" (unchanged)
host.free()
```

At run time, `loadNfm` resolves `frameSource` relative to the host file, marks
inherited children with `inherited = true`, and keeps a source snapshot so
`formToNfm(host)` emits only changed properties as `(override ...)` nodes.
Use `loadLinkedFrame(frameSource, hostPath, name, ...)` to instantiate a live
linked frame programmatically for a designer surface.

**Name scope and limits.**

* Each linked instance has its own scoped children: in generated code they are
  accessed through the instance field (`host.FirstCard.TitleLabel`,
  `host.SecondCard.TitleLabel`).
* Event handlers declared inside `card.nif` (such as `applyClick`) belong to
  the `Card` type and receive that frame instance as `self`.
* `frameSource` must be a relative `.nif` path. Missing files, unknown
  override targets, class mismatches, and recursive `frameSource` cycles raise
  `NfmError` (or fail compilation under `loadForm`).

## Tips

* A `Frame` is a transparent `Panel` that draws nothing. Its children inherit the
  parent's color.
* The `init:` block runs after all children are built, like `FormCreate`.
* See [Forms and frames](../forms.md) for the full macro syntax and
  [Form files](../guide/form-files.md) for `.nif` loading and saving.

[Back to the index](../README.md)
