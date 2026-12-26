# Virtual scrolling

`nimvcl/controls/virtualization` (part of `import nimvcl`) is the planning part
of virtual scrolling for very long lists. It has no dependency on the rest of the
library and creates no controls: it works out which items are visible and which
to build, and you create, recycle and paint them. Use it for a custom control
over millions of items; `ListBox`, `ListView` and `TreeView` have their own
virtual modes.

## The idea

A `VirtualExtentIndex` describes `itemCount` items that all have the same
*estimated* extent (height, or width in a horizontal list), except those you have
measured. Only the measured ones are stored, so millions of unmeasured items cost
nothing. Finding the offset of an item, or the item at an offset, takes O(log M)
for M measurements; changing a measurement takes O(M).

```nim
var scrollY = 240'f32
let viewHeight = 480'f32
var idx = initVirtualExtentIndex(10_000_000, 24)    # count, estimated extent
idx.setMeasurement(5, 80)                           # item 5 turned out taller

let plan = planVirtualRange(idx,
  VirtualViewport(offset: scrollY, extent: viewHeight),
  VirtualizationConfig(overscanBefore: 100, overscanAfter: 100,
                       maxMaterializedItems: 200))
for item in plan.items:                             # only the items to build
  echo item.index, " at ", item.offset, " size ", item.extent,
       (if item.measured: "" else: " (estimated)")
echo plan.totalExtent                               # for the scroll bar
```

`plan.visible` and `plan.materialized` are `VirtualRange`s (`first`,
`lastExclusive`); `materialized` is the visible range plus the overscan, capped by
`maxMaterializedItems` (zero or less: no cap). `plan.leadingExtent`,
`materializedExtent` and `trailingExtent` give the space before, inside and after
it, and `plan.viewportOffset` is the requested offset clamped to the content.

## Keeping the content still

When items above the viewport are measured and turn out to differ from the
estimate, the content would jump. Continue with the index and scroll offset above.
Capture an anchor before updating the measurements and resolve it afterwards.

```nim
let anchor = idx.captureAnchor(scrollY)             # which item is at the top, and how far in
idx.setMeasurement(3, 120)                          # measured while painting
scrollY = idx.resolveAnchorOffset(anchor)           # the offset that shows the same spot
```

## Reference

| Name | Description |
|---|---|
| `initVirtualExtentIndex(itemCount, estimatedItemExtent, measurements = [])` | Build an index; raises `ValueError` unless the estimate is positive and finite. For a repeated index in `measurements` the last one wins |
| `setMeasurement(index, extent)`, `clearMeasurement(index)` | Record or forget the real extent of an item |
| `setItemCount(count)` | Change the number of items |
| `itemCount`, `estimatedItemExtent`, `measurementCount`, `totalExtent` | Properties of the index |
| `itemExtent(i)`, `itemOffset(i)` | Size and start of an item |
| `indexAtOffset(offset)` | The item at an offset (clamped; -1 when there are no items) |
| `planVirtualRange(idx, viewport, config)` | Returns a `VirtualRangePlan` |
| `captureAnchor(idx, viewportOffset)`, `resolveAnchorOffset(idx, anchor)` | Remember and restore the top of the viewport (`VirtualAnchor`: `index`, `offsetWithinItem`) |

`scripts/bench.nim` measures planning over 10 million items.

[Back to the index](../README.md)
