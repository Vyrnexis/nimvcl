import std/[math, monotimes, random, times, unittest]
import ../src/nimvcl/controls/virtualization

proc m(index: int, extent: float32): VirtualMeasurement =
  VirtualMeasurement(index: index, extent: extent)

proc r(first, lastExclusive: int): VirtualRange =
  VirtualRange(first: first, lastExclusive: lastExclusive)

proc view(offset, extent: float32): VirtualViewport =
  VirtualViewport(offset: offset, extent: extent)

proc cfg(before = 0'f32, after = 0'f32, cap = 0): VirtualizationConfig =
  VirtualizationConfig(estimatedItemExtent: 20, overscanBefore: before,
    overscanAfter: after, maxMaterializedItems: cap)

suite "virtualization":
  test "empty list":
    let idx = initVirtualExtentIndex(0, 20)
    check idx.totalExtent == 0
    check idx.indexAtOffset(50) == -1
    check idx.itemOffset(3) == 0
    check idx.itemExtent(0) == 0
    let p = idx.planVirtualRange(view(100, 200), cfg(40, 40, 10))
    check p.viewportOffset == 0
    check p.visible == r(0, 0)
    check p.materialized == r(0, 0)
    check p.items.len == 0
    let a = idx.captureAnchor(10)
    check a.index == -1
    check idx.resolveAnchorOffset(a) == 0
    # a default object is an empty list too
    check VirtualExtentIndex().totalExtent == 0

  test "bad estimate":
    for bad in [0'f32, -1'f32, float32(NaN), float32(Inf)]:
      expect ValueError: discard initVirtualExtentIndex(1, bad)

  test "uniform items":
    let idx = initVirtualExtentIndex(100, 20)
    check idx.totalExtent == 2000
    check idx.itemOffset(10) == 200
    check idx.itemOffset(100) == 2000
    check idx.indexAtOffset(-5) == 0
    check idx.indexAtOffset(199.5) == 9
    check idx.indexAtOffset(200) == 10
    check idx.indexAtOffset(99999) == 99
    let p = idx.planVirtualRange(view(200, 100), cfg(40, 20))
    check p.visible == r(10, 15)
    check p.materialized == r(8, 16)
    check p.leadingExtent == 160
    check p.materializedExtent == 160
    check p.trailingExtent == 1680
    check p.items.len == 8
    check p.items[0] == VirtualItemGeometry(index: 8, offset: 160, extent: 20)

  test "offset is clamped":
    let idx = initVirtualExtentIndex(10, 20)
    check idx.planVirtualRange(view(-50, 60), cfg()).viewportOffset == 0
    let p = idx.planVirtualRange(view(5000, 60), cfg())
    check p.requestedOffset == 5000
    check p.viewportOffset == 140
    check p.visible == r(7, 10)
    check idx.planVirtualRange(view(5000, 500), cfg()).visible == r(0, 10)

  test "sparse variable heights":
    # given out of order, with a repeat and two indices out of range
    let idx = initVirtualExtentIndex(10, 20,
      [m(5, 100), m(2, 999), m(2, 50), m(-1, 7), m(10, 7)])
    check idx.measurementCount == 2
    check idx.totalExtent == 310
    check idx.itemOffset(2) == 40
    check idx.itemOffset(3) == 90
    check idx.itemOffset(6) == 230
    check idx.itemExtent(2) == 50
    check idx.indexAtOffset(89) == 2
    check idx.indexAtOffset(90) == 3
    check idx.indexAtOffset(229) == 5
    check idx.indexAtOffset(230) == 6
    let p = idx.planVirtualRange(view(60, 80), cfg())
    check p.visible == r(2, 6)
    check p.items[0].measured
    check not p.items[1].measured
    check p.items[^1] ==
      VirtualItemGeometry(index: 5, offset: 130, extent: 100, measured: true)

  test "zero extent items take no space":
    let idx = initVirtualExtentIndex(5, 20, [m(0, 0), m(2, -3)])
    check idx.totalExtent == 60
    check idx.indexAtOffset(0) == 1
    check idx.indexAtOffset(20) == 3

  test "update, clear and resize":
    var idx = initVirtualExtentIndex(10, 20)
    idx.setMeasurement(3, 50)
    idx.setMeasurement(8, 40)
    idx.setMeasurement(1, 10)
    check idx.totalExtent == 240
    idx.setMeasurement(3, 30)
    check idx.totalExtent == 220
    check idx.itemOffset(4) == 80
    idx.clearMeasurement(3)
    idx.clearMeasurement(4)          # not measured
    idx.setMeasurement(10, 99)       # out of range
    check idx.totalExtent == 210
    idx.setItemCount(5)
    check idx.measurementCount == 1
    check idx.totalExtent == 90
    idx.setItemCount(20)
    check idx.totalExtent == 390
    idx.setItemCount(-1)
    check idx.totalExtent == 0

  test "anchor survives changes above the viewport":
    var idx = initVirtualExtentIndex(1000, 20)
    let a = idx.captureAnchor(2007)
    check a == VirtualAnchor(index: 100, offsetWithinItem: 7)
    idx.setMeasurement(10, 120)
    idx.setMeasurement(50, 5)
    let offset = idx.resolveAnchorOffset(a)
    check offset == 2092
    check idx.captureAnchor(offset) == a
    # the anchored item itself got shorter than the position inside it
    idx.setMeasurement(100, 4)
    check idx.resolveAnchorOffset(a) == idx.itemOffset(100) + 4
    idx.setItemCount(3)
    check idx.resolveAnchorOffset(a) == idx.itemOffset(2) + 7

  test "materialized cap":
    let idx = initVirtualExtentIndex(100, 20)
    proc plan(offset: float32, cap: int): VirtualRangePlan =
      idx.planVirtualRange(view(offset, 100), cfg(200, 200, cap))
    check plan(400, 0).materialized == r(10, 35)
    check plan(400, 9).materialized == r(18, 27)
    check plan(400, 9).items.len == 9
    check plan(400, 3).materialized == r(20, 23)   # visible does not fit
    check plan(0, 9).materialized == r(0, 9)       # nothing before: all after
    check plan(1900, 9).materialized == r(91, 100) # nothing after: all before

  test "matches a plain walk":
    var rng = initRand(7)
    var idx = initVirtualExtentIndex(200, 16)
    var extents: seq[float32]
    for i in 0 ..< 200: extents.add 16
    for step in 0 ..< 300:
      let i = rng.rand(199)
      if rng.rand(3) == 0:
        idx.clearMeasurement(i)
        extents[i] = 16
      else:
        extents[i] = float32(rng.rand(40))
        idx.setMeasurement(i, extents[i])
    var at = 0'f32
    for i, e in extents:
      check idx.itemOffset(i) == at
      if e > 0:
        check idx.indexAtOffset(at) == i
        check idx.indexAtOffset(at + e - 0.5) == i
      at += e
    check idx.totalExtent == at

  test "ten million items":
    const n = 10_000_000
    let started = getMonoTime()
    var measurements: seq[VirtualMeasurement]
    for i in 0 ..< 1000: measurements.add m(i * 10_000, 28)
    var idx = initVirtualExtentIndex(n, 20, measurements)
    check idx.totalExtent == float32(n * 20 + 8000)
    for i in 0 ..< 10_000:
      let at = idx.indexAtOffset(float32(i) * 20_000'f32)
      check at >= 0 and at < n
    let p = idx.planVirtualRange(view(1e8, 600), cfg(100, 100, 64))
    check p.items.len > 0 and p.items.len <= 64
    check p.visible.first > 4_900_000
    idx.setMeasurement(5, 40)
    check idx.totalExtent == float32(n * 20 + 8020)
    check getMonoTime() - started < initDuration(seconds = 1)
