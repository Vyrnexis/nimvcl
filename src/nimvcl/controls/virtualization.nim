## Sparse variable-height virtualization planning for very long lists.
##
## A `VirtualExtentIndex` describes `itemCount` logical items that all have the
## same *estimated* extent (height, or width for a horizontal list), except for
## the ones that have been measured. Only those M measured overrides are stored,
## together with the running sum of their differences from the estimate, so
## millions of items cost nothing until they are measured:
##
## * offset of an item and item at an offset: O(log M)
## * adding, changing or removing a measurement: O(M)
##
## `planVirtualRange` turns a scroll position into the items to create, and
## `captureAnchor` / `resolveAnchorOffset` keep the content still when items
## above the viewport turn out to have another size than estimated.
##
## The module has no dependency on the rest of the library. Sums are kept in
## `float64`; the `float32` results are only as fine as `float32` itself, which
## is about 16 px at 200 million px.

import std/[algorithm, math]

type
  VirtualViewport* = object
    offset*, extent*: float32       ## scroll position and visible size

  VirtualRange* = object
    first*, lastExclusive*: int     ## item indices; empty when they are equal

  VirtualMeasurement* = object
    index*: int
    extent*: float32

  VirtualizationConfig* = object
    estimatedItemExtent*: float32
      ## the estimate to build the index with; planning uses the index's own
    overscanBefore*, overscanAfter*: float32
      ## extra distance, in the same unit as the extents, to materialize
      ## before and after the viewport
    maxMaterializedItems*: int      ## upper bound on `items`; <= 0 means none

  VirtualItemGeometry* = object
    index*: int
    offset*, extent*: float32       ## position from the start of the content
    measured*: bool                 ## false while the estimate is used

  VirtualAnchor* = object
    index*: int                     ## -1 when there are no items
    offsetWithinItem*: float32

  VirtualRangePlan* = object
    itemCount*: int
    requestedOffset*, viewportOffset*, viewportExtent*, totalExtent*: float32
      ## `viewportOffset` is `requestedOffset` clamped to the content
    visible*, materialized*: VirtualRange
    leadingExtent*, materializedExtent*, trailingExtent*: float32
      ## space before, inside and after `materialized`
    items*: seq[VirtualItemGeometry]  ## one for each materialized index

  VirtualExtentIndex* = object
    itemCount: int
    estimatedItemExtent: float32
    measurements: seq[VirtualMeasurement]  ## sorted by index, unique
    deltas: seq[float64]
      ## `deltas[k]` is the sum of (extent - estimate) over the first `k`
      ## measurements, so it has one element more than `measurements`

func usable(extent: float32): float32 =
  ## Negative, infinite and NaN extents count as 0.
  if extent > 0 and extent < float32(Inf): extent else: 0'f32

func itemCount*(idx: VirtualExtentIndex): int = idx.itemCount

func estimatedItemExtent*(idx: VirtualExtentIndex): float32 =
  idx.estimatedItemExtent

func measurementCount*(idx: VirtualExtentIndex): int = idx.measurements.len

func find(idx: VirtualExtentIndex, index: int): int =
  ## Position of the first measurement with an index >= `index`.
  var lo = 0
  var hi = idx.measurements.len
  while lo < hi:
    let mid = (lo + hi) div 2
    if idx.measurements[mid].index < index: lo = mid + 1 else: hi = mid
  lo

func isMeasured(idx: VirtualExtentIndex, k, index: int): bool =
  k < idx.measurements.len and idx.measurements[k].index == index

proc rebuildDeltas(idx: var VirtualExtentIndex, start: int) =
  ## Recomputes the running sums from measurement `start` on.
  idx.deltas.setLen(idx.measurements.len + 1)
  for k in start ..< idx.measurements.len:
    idx.deltas[k + 1] = idx.deltas[k] +
      (float64(idx.measurements[k].extent) - float64(idx.estimatedItemExtent))

proc initVirtualExtentIndex*(itemCount: int, estimatedItemExtent: float32,
    measurements: openArray[VirtualMeasurement] = []): VirtualExtentIndex =
  ## Measurements may come in any order; for a repeated index the last one
  ## wins, and indices outside `0 ..< itemCount` are dropped. Raises
  ## `ValueError` unless the estimate is a positive finite number.
  if usable(estimatedItemExtent) == 0:
    raise newException(ValueError,
      "estimatedItemExtent must be a positive finite number")
  result = VirtualExtentIndex(itemCount: max(itemCount, 0),
    estimatedItemExtent: estimatedItemExtent)
  var sorted: seq[VirtualMeasurement]
  for m in measurements:
    if m.index >= 0 and m.index < result.itemCount:
      sorted.add VirtualMeasurement(index: m.index, extent: usable(m.extent))
  # a stable sort, so that "the last one wins" holds below
  sorted.sort(proc (a, b: VirtualMeasurement): int = cmp(a.index, b.index))
  for m in sorted:
    if result.measurements.len > 0 and result.measurements[^1].index == m.index:
      result.measurements[^1] = m
    else:
      result.measurements.add m
  result.deltas = @[0.0]
  result.rebuildDeltas(0)

proc setMeasurement*(idx: var VirtualExtentIndex, index: int, extent: float32) =
  ## Records the real extent of an item. An index out of range is ignored.
  if index < 0 or index >= idx.itemCount: return
  let k = idx.find(index)
  let m = VirtualMeasurement(index: index, extent: usable(extent))
  if idx.isMeasured(k, index):
    if idx.measurements[k].extent == m.extent: return
    idx.measurements[k] = m
  else:
    idx.measurements.insert(m, k)
  idx.rebuildDeltas(k)

proc clearMeasurement*(idx: var VirtualExtentIndex, index: int) =
  ## Puts an item back on the estimate.
  let k = idx.find(index)
  if not idx.isMeasured(k, index): return
  idx.measurements.delete(k)
  idx.rebuildDeltas(k)

proc setItemCount*(idx: var VirtualExtentIndex, count: int) =
  ## Grows or shrinks the list at its end; measurements past it are dropped.
  idx.itemCount = max(count, 0)
  let k = idx.find(idx.itemCount)
  if k < idx.measurements.len:
    idx.measurements.setLen(k)
    idx.deltas.setLen(k + 1)

func extentAt(idx: VirtualExtentIndex, index: int): float64 =
  let k = idx.find(index)
  if idx.isMeasured(k, index): float64(idx.measurements[k].extent)
  else: float64(idx.estimatedItemExtent)

func offsetAt(idx: VirtualExtentIndex, index: int): float64 =
  ## Start of item `index`; `itemCount` gives the end of the content.
  let i = clamp(index, 0, idx.itemCount)
  float64(i) * float64(idx.estimatedItemExtent) +
    (if idx.deltas.len > 0: idx.deltas[idx.find(i)] else: 0.0)

func indexAt(idx: VirtualExtentIndex, offset: float64): int =
  if idx.itemCount == 0: return -1
  let est = float64(idx.estimatedItemExtent)
  # count the measured items that start at or before `offset`
  var lo = 0
  var hi = idx.measurements.len
  while lo < hi:
    let mid = (lo + hi) div 2
    if float64(idx.measurements[mid].index) * est + idx.deltas[mid] <= offset:
      lo = mid + 1
    else:
      hi = mid
  # from there on, items are estimated until the next measured one
  var base = 0
  var baseOffset = 0.0
  if lo > 0:
    let m = idx.measurements[lo - 1]
    let start = float64(m.index) * est + idx.deltas[lo - 1]
    let stop = start + float64(m.extent)
    if offset < stop: return m.index
    base = m.index + 1
    baseOffset = stop
  let limit =
    if lo < idx.measurements.len: idx.measurements[lo].index
    else: idx.itemCount - 1
  let steps = floor(max(offset - baseOffset, 0.0) / est)
  if steps >= float64(limit - base): max(min(limit, idx.itemCount - 1), 0)
  else: base + int(steps)

func itemExtent*(idx: VirtualExtentIndex, index: int): float32 =
  ## 0 for an index out of range.
  if index < 0 or index >= idx.itemCount: 0'f32
  else: float32(idx.extentAt(index))

func itemOffset*(idx: VirtualExtentIndex, index: int): float32 =
  ## Distance from the start of the content to the item. The index is clamped
  ## to `0 .. itemCount`, the latter giving `totalExtent`.
  float32(idx.offsetAt(index))

func totalExtent*(idx: VirtualExtentIndex): float32 =
  float32(idx.offsetAt(idx.itemCount))

func indexAtOffset*(idx: VirtualExtentIndex, offset: float32): int =
  ## The item covering `offset`, clamped to the first and last item; -1 when
  ## there are none. An offset on a boundary belongs to the item starting there.
  idx.indexAt(if offset.isNaN: 0.0 else: float64(offset))

func captureAnchor*(idx: VirtualExtentIndex,
    viewportOffset: float32): VirtualAnchor =
  ## Remembers which item is at the top of the viewport, and how far into it.
  let offset =
    if viewportOffset > 0: min(float64(viewportOffset),
      idx.offsetAt(idx.itemCount))
    else: 0.0
  let i = idx.indexAt(offset)
  if i < 0: return VirtualAnchor(index: -1)
  VirtualAnchor(index: i,
    offsetWithinItem: float32(offset - idx.offsetAt(i)))

func resolveAnchorOffset*(idx: VirtualExtentIndex,
    anchor: VirtualAnchor): float32 =
  ## The viewport offset that shows the anchored spot again after measurements
  ## or the item count changed. It is not clamped to the viewport size, which
  ## `planVirtualRange` does.
  if idx.itemCount == 0 or anchor.index < 0: return 0
  let i = min(anchor.index, idx.itemCount - 1)
  let within = clamp(float64(anchor.offsetWithinItem), 0.0, idx.extentAt(i))
  float32(idx.offsetAt(i) + within)

func rangeBetween(idx: VirtualExtentIndex, start, stop: float64): VirtualRange =
  ## The items overlapping `[start, stop)`.
  if idx.itemCount == 0: return
  result.first = idx.indexAt(start)
  result.lastExclusive = result.first
  if stop > start:
    let last = idx.indexAt(stop)
    result.lastExclusive = if idx.offsetAt(last) < stop: last + 1 else: last
    result.lastExclusive = max(result.lastExclusive, result.first)

func capped(wanted, visible: VirtualRange, limit: int): VirtualRange =
  ## Shrinks `wanted` to `limit` items, keeping visible ones first and then
  ## sharing what is left between the two overscan sides.
  if limit <= 0 or wanted.lastExclusive - wanted.first <= limit: return wanted
  let shown = visible.lastExclusive - visible.first
  if shown >= limit:
    return VirtualRange(first: visible.first,
      lastExclusive: visible.first + limit)
  let spare = limit - shown
  let before = visible.first - wanted.first
  let after = wanted.lastExclusive - visible.lastExclusive
  # a side that needs less than its half leaves the rest to the other one
  let takeBefore = min(before, max(spare div 2, spare - after))
  result.first = visible.first - takeBefore
  result.lastExclusive = result.first + limit

proc planVirtualRange*(idx: VirtualExtentIndex, viewport: VirtualViewport,
    config: VirtualizationConfig): VirtualRangePlan =
  ## Works out what is visible at `viewport` and which items to materialize.
  let total = idx.offsetAt(idx.itemCount)
  let size = float64(usable(viewport.extent))
  let offset =
    if viewport.offset > 0:
      min(float64(viewport.offset), max(total - size, 0.0))
    else: 0.0
  result = VirtualRangePlan(itemCount: idx.itemCount,
    requestedOffset: viewport.offset, viewportOffset: float32(offset),
    viewportExtent: float32(size), totalExtent: float32(total))
  if idx.itemCount == 0: return
  result.visible = idx.rangeBetween(offset, offset + size)
  let wanted = idx.rangeBetween(
    max(offset - float64(usable(config.overscanBefore)), 0.0),
    offset + size + float64(usable(config.overscanAfter)))
  let m = capped(wanted, result.visible, config.maxMaterializedItems)
  result.materialized = m
  let start = idx.offsetAt(m.first)
  let stop = idx.offsetAt(m.lastExclusive)
  result.leadingExtent = float32(start)
  result.materializedExtent = float32(stop - start)
  result.trailingExtent = float32(total - stop)
  result.items = newSeqOfCap[VirtualItemGeometry](m.lastExclusive - m.first)
  var k = idx.find(m.first)
  var at = start
  for i in m.first ..< m.lastExclusive:
    let measured = idx.isMeasured(k, i)
    let extent =
      if measured: idx.measurements[k].extent else: idx.estimatedItemExtent
    result.items.add VirtualItemGeometry(index: i, offset: float32(at),
      extent: extent, measured: measured)
    at += float64(extent)
    if measured: inc k
