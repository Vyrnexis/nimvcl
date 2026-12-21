## GridPanel explicit child cell/span properties (`gridRow`, `gridColumn`,
## `gridRowSpan`, `gridColumnSpan`), sequential assignment, partial placement,
## spans and reparenting.

import std/[unittest, importutils]
import nimvcl

privateAccess(GridPanel)

type
  Box = ref object of Control
    pw, ph: float32

method preferredSize(c: Box): SizeF = sizeF(c.pw, c.ph)

proc newBox(parent: Container = nil, pw = 20'f32, ph = 20'f32): Box =
  result = Box(pw: pw, ph: ph)
  result.initControl(parent)
  result.setBounds(0, 0, pw, ph)
  if parent != nil: result.parent = parent

proc makeGrid(w, h: float32, cols, rows: seq[GridSize]): GridPanel =
  result = newGridPanel(nil, 0, 0, w, h)
  result.columns = cols
  result.rows = rows

suite "GridPanel child placement properties":
  test "defaults for detached, non-grid, nil and auto grid children":
    var nilCtrl: Control = nil
    check nilCtrl.gridRow == -1
    check nilCtrl.gridColumn == -1
    check nilCtrl.gridRowSpan == 1
    check nilCtrl.gridColumnSpan == 1
    nilCtrl.gridRow = 2
    nilCtrl.gridColumn = 1
    nilCtrl.gridRowSpan = 3
    nilCtrl.gridColumnSpan = 4

    let detached = newBox()
    check detached.gridRow == -1
    check detached.gridColumn == -1
    check detached.gridRowSpan == 1
    check detached.gridColumnSpan == 1
    detached.gridRow = 1
    detached.gridColumn = 2
    detached.gridRowSpan = 2
    detached.gridColumnSpan = 3
    check detached.gridRow == -1
    check detached.gridColumn == -1
    check detached.gridRowSpan == 1
    check detached.gridColumnSpan == 1

    let p = newPanel(nil, "", 0, 0, 200, 100)
    let inPanel = newBox(p)
    inPanel.gridRow = 0
    inPanel.gridColumn = 0
    inPanel.gridRowSpan = 2
    inPanel.gridColumnSpan = 2
    check inPanel.gridRow == -1
    check inPanel.gridColumn == -1
    check inPanel.gridRowSpan == 1
    check inPanel.gridColumnSpan == 1

    let g = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                     @[gsPercent(50), gsPercent(50)])
    let k = newBox(g)
    check k.gridRow == -1
    check k.gridColumn == -1
    check k.gridRowSpan == 1
    check k.gridColumnSpan == 1
    check g.fCells.len == 0

  test "sequential assignment preserves unset axes and spans in any order":
    let g = makeGrid(300, 180, @[gsPercent(33), gsPercent(33), gsPercent(34)],
                     @[gsPercent(33), gsPercent(33), gsPercent(34)])
    let a = newBox(g)
    let b = newBox(g)

    # Row -> Column -> RowSpan -> ColumnSpan (generated-form style)
    a.gridRow = 1
    check a.gridRow == 1
    check a.gridColumn == -1
    check a.gridRowSpan == 1
    check a.gridColumnSpan == 1

    a.gridColumn = 2
    check a.gridRow == 1
    check a.gridColumn == 2
    check a.gridRowSpan == 1
    check a.gridColumnSpan == 1

    a.gridRowSpan = 2
    check a.gridRow == 1
    check a.gridColumn == 2
    check a.gridRowSpan == 2
    check a.gridColumnSpan == 1

    a.gridColumnSpan = 1
    check a.gridRow == 1 and a.gridColumn == 2 and a.gridRowSpan == 2 and a.gridColumnSpan == 1

    # Spans first, then column, then row
    b.gridColumnSpan = 2
    check b.gridRow == -1
    check b.gridColumn == -1
    check b.gridRowSpan == 1
    check b.gridColumnSpan == 2

    b.gridRowSpan = 2
    check b.gridRow == -1 and b.gridColumn == -1
    check b.gridRowSpan == 2 and b.gridColumnSpan == 2

    b.gridColumn = 0
    check b.gridRow == -1 and b.gridColumn == 0
    check b.gridRowSpan == 2 and b.gridColumnSpan == 2

    b.gridRow = 0
    check b.gridRow == 0 and b.gridColumn == 0
    check b.gridRowSpan == 2 and b.gridColumnSpan == 2

    layout g
    check a.boundsRect == g.cellRect(1, 2, rowSpan = 2, colSpan = 1)
    check b.boundsRect == g.cellRect(0, 0, rowSpan = 2, colSpan = 2)

  test "works on concrete Control subclasses via UFCS":
    let g = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                     @[gsPercent(50), gsPercent(50)])
    let btn = newButton(g, "OK")
    let lbl = newLabel(g, "Name")
    btn.gridRow = 1
    btn.gridColumn = 1
    lbl.gridRow = 0
    lbl.gridColumn = 0
    lbl.gridColumnSpan = 2
    layout g
    check btn.gridRow == 1 and btn.gridColumn == 1
    check lbl.gridRow == 0 and lbl.gridColumn == 0 and lbl.gridColumnSpan == 2
    check btn.boundsRect == rectF(100, 50, 100, 50)
    check lbl.boundsRect == rectF(0, 0, 200, 50)

  test "normalization, reset to default clears fCells, and no-op setters avoid relayout":
    let g = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                     @[gsPercent(50), gsPercent(50)])
    let k = newBox(g)
    layout g
    check not g.needsLayout

    # Setting default values on an auto child is a no-op
    k.gridRow = -1
    k.gridColumn = -5
    k.gridRowSpan = 0
    k.gridColumnSpan = -3
    check not g.needsLayout
    check g.fCells.len == 0

    k.gridRow = 1
    check g.needsLayout
    layout g
    check not g.needsLayout

    # Repeating the same value does not trigger relayout
    k.gridRow = 1
    check not g.needsLayout

    # Negative row/col normalizes to -1; non-positive spans normalize to 1
    k.gridColumn = 0
    k.gridRowSpan = 2
    k.gridColumnSpan = 2
    k.gridRow = -10
    check k.gridRow == -1
    k.gridColumn = -2
    check k.gridColumn == -1
    k.gridRowSpan = 0
    check k.gridRowSpan == 1
    k.gridColumnSpan = -7
    check k.gridColumnSpan == 1
    check g.fCells.len == 0

  test "interoperability with setCell and clearCell":
    let g = makeGrid(300, 120, @[gsPercent(33), gsPercent(33), gsPercent(34)],
                     @[gsPercent(50), gsPercent(50)])
    let k = newBox(g)
    g.setCell(k, 1, 1, rowSpan = 2, colSpan = 2)
    check k.gridRow == 1
    check k.gridColumn == 1
    check k.gridRowSpan == 2
    check k.gridColumnSpan == 2

    k.gridColumn = 0
    check k.gridRow == 1 and k.gridColumn == 0 and k.gridRowSpan == 2 and k.gridColumnSpan == 2
    layout g
    # row 1 with rowSpan 2 clamps to 1 row in a 2-row grid
    check k.boundsRect == g.cellRect(1, 0, rowSpan = 1, colSpan = 2)

    g.clearCell(k)
    check k.gridRow == -1 and k.gridColumn == -1
    check k.gridRowSpan == 1 and k.gridColumnSpan == 1
    check g.fCells.len == 0

    # setCell with all defaults clears the entry
    g.setCell(k, 0, 1)
    check g.fCells.len == 1
    g.setCell(k, -1, -1, 1, 1)
    check g.fCells.len == 0

  test "out-of-bounds indices and huge spans clamp safely without overflow":
    let g = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                     @[gsPercent(50), gsPercent(50)])
    let k = newBox(g)
    k.gridRow = 99
    k.gridColumn = 99
    k.gridRowSpan = high(int)
    k.gridColumnSpan = high(int)
    layout g
    check k.boundsRect == rectF(100, 50, 100, 50)
    check g.cellRect(0, 0, rowSpan = high(int), colSpan = high(int)) == rectF(0, 0, 200, 100)

  test "partial row-pinned and column-pinned placement":
    let g = makeGrid(300, 100, @[gsAbsolute(100), gsAbsolute(100), gsAbsolute(100)],
                     @[gsAbsolute(50), gsAbsolute(50)])
    let auto1 = newBox(g)
    let explicit = newBox(g)
    let rowPinned = newBox(g)
    let colPinned = newBox(g)
    let auto2 = newBox(g)

    explicit.gridRow = 0
    explicit.gridColumn = 1
    rowPinned.gridRow = 0          # col auto -> (0, 0), before auto1!
    colPinned.gridColumn = 1       # row auto -> (1, 1), skipping taken (0, 1)!

    layout g
    check explicit.boundsRect == rectF(100, 0, 100, 50)   # (0, 1)
    check rowPinned.boundsRect == rectF(0, 0, 100, 50)    # (0, 0)
    check colPinned.boundsRect == rectF(100, 50, 100, 50) # (1, 1)
    check auto1.boundsRect == rectF(200, 0, 100, 50)      # (0, 2)
    check auto2.boundsRect == rectF(0, 50, 100, 50)       # (1, 0)

  test "auto placement respects custom spans and packs free cells":
    let g = makeGrid(200, 150, @[gsAbsolute(100), gsAbsolute(100)],
                     @[gsAbsolute(50), gsAbsolute(50), gsAbsolute(50)])
    let pinned = newBox(g)
    let wide = newBox(g)
    let single = newBox(g)
    let tall = newBox(g)

    pinned.gridRow = 0
    pinned.gridColumn = 0
    # wide has auto row/col, colSpan 2: (0, 1) is too narrow, so it goes to (1, 0)..(1, 1)
    wide.gridColumnSpan = 2
    # single is 1x1 auto: fills the free (0, 1)
    # tall has auto row/col, rowSpan 2: only row 2 is free, falls back to shrunk (2, 0) 1x1
    tall.gridRowSpan = 2

    layout g
    check pinned.boundsRect == rectF(0, 0, 100, 50)
    check wide.boundsRect == rectF(0, 50, 200, 50)
    check single.boundsRect == rectF(100, 0, 100, 50)
    check tall.boundsRect == rectF(0, 100, 100, 50)

  test "pinned row with span falls back to non-overlapping free cell or leaves unplaced if full":
    let g = makeGrid(300, 100, @[gsAbsolute(100), gsAbsolute(100), gsAbsolute(100)],
                     @[gsAbsolute(50), gsAbsolute(50)])
    let mid = newBox(g)
    let pWide = newBox(g)
    let leftFill = newBox(g)
    let rightFill = newBox(g)
    let overflow = newBox(g, 13, 17)

    mid.gridRow = 0
    mid.gridColumn = 1
    pWide.gridRow = 0
    pWide.gridColumnSpan = 2       # row 0 has (0,0) and (0,2) split by mid -> shrinks to (0,0) 1x1
    leftFill.gridRow = 0           # takes remaining (0,2)
    rightFill.gridRow = 1
    rightFill.gridColumn = 0
    rightFill.gridColumnSpan = 3
    overflow.gridRow = 0           # row 0 is completely full -> unplaced

    layout g
    check mid.boundsRect == rectF(100, 0, 100, 50)
    check pWide.boundsRect == rectF(0, 0, 100, 50)
    check leftFill.boundsRect == rectF(200, 0, 100, 50)
    check rightFill.boundsRect == rectF(0, 50, 300, 50)
    check overflow.boundsRect == rectF(0, 0, 13, 17)

  test "margins and gsAuto tracks with property-placed children":
    let g = makeGrid(300, 120, @[gsAuto(), gsPercent(100)],
                     @[gsAuto(), gsPercent(100)])
    let a = newBox(g, 60, 24)
    let b = newBox(g, 10, 10)
    let span = newBox(g, 200, 200)
    a.gridRow = 0
    a.gridColumn = 0
    a.margins = spacing(4, 6)
    b.gridRow = 0
    b.gridColumn = 1
    span.gridRow = 1
    span.gridColumn = 0
    span.gridColumnSpan = 2
    span.margins = spacing(5)

    layout g
    # auto col 0 = 60 + 8 = 68; auto row 0 = 24 + 12 = 36 (multi-col span does not widen col 0)
    check a.boundsRect == rectF(4, 6, 60, 24)
    check b.boundsRect == rectF(68, 0, 232, 36)
    check span.boundsRect == rectF(5, 41, 290, 74)

  test "visibility toggle preserves placement properties while freeing the cell":
    let g = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                     @[gsPercent(50), gsPercent(50)])
    let a = newBox(g)
    let b = newBox(g)
    a.gridRow = 0
    a.gridColumn = 0
    layout g
    check a.boundsRect == rectF(0, 0, 100, 50)
    check b.boundsRect == rectF(100, 0, 100, 50)

    a.visible = false
    check a.gridRow == 0 and a.gridColumn == 0
    layout g
    check b.boundsRect == rectF(0, 0, 100, 50)

    a.visible = true
    layout g
    check a.boundsRect == rectF(0, 0, 100, 50)
    check b.boundsRect == rectF(100, 0, 100, 50)

  test "z-order bringToFront preserves explicit cell":
    let g = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                     @[gsPercent(50), gsPercent(50)])
    let a = newBox(g)
    let b = newBox(g)
    let c = newBox(g)
    a.gridRow = 1
    a.gridColumn = 1
    layout g
    check a.boundsRect == rectF(100, 50, 100, 50)
    check b.boundsRect == rectF(0, 0, 100, 50)
    check c.boundsRect == rectF(100, 0, 100, 50)

    a.bringToFront()
    b.bringToFront()
    layout g
    check a.gridRow == 1 and a.gridColumn == 1
    check a.boundsRect == rectF(100, 50, 100, 50)
    check c.boundsRect == rectF(0, 0, 100, 50)
    check b.boundsRect == rectF(100, 0, 100, 50)

  test "reparenting between GridPanels, non-grid containers, and nil":
    let g1 = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                      @[gsPercent(50), gsPercent(50)])
    let g2 = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                      @[gsPercent(50), gsPercent(50)])
    let plain = newPanel(nil, "", 0, 0, 200, 100)

    let a = newBox(g1)
    let b = newBox(g1)
    a.gridRow = 0
    a.gridColumn = 0
    a.gridRowSpan = 2
    layout g1
    check g1.fCells.len == 1
    check b.boundsRect == rectF(100, 0, 100, 50)

    # Move a from g1 to g2: g1 drops a's cell and reflows b into (0, 0); a starts clean in g2
    a.parent = g2
    check g1.fCells.len == 0
    check g2.fCells.len == 0
    check a.gridRow == -1 and a.gridColumn == -1
    check a.gridRowSpan == 1 and a.gridColumnSpan == 1
    layout g1
    layout g2
    check b.boundsRect == rectF(0, 0, 100, 50)
    check a.boundsRect == rectF(0, 0, 100, 50)

    # Configure a in g2, then move to plain Panel, then back to g2
    a.gridRow = 1
    a.gridColumn = 1
    check g2.fCells.len == 1
    check g1.fCells.len == 0

    a.parent = plain
    check g2.fCells.len == 0
    check a.gridRow == -1 and a.gridColumn == -1
    a.gridRow = 0
    check a.gridRow == -1

    a.parent = g2
    check g2.fCells.len == 0
    check a.gridRow == -1 and a.gridColumn == -1

    # Detach to nil drops placement too
    a.gridRow = 1
    a.gridColumn = 0
    check g2.fCells.len == 1
    a.parent = nil
    check g2.fCells.len == 0
    check a.gridRow == -1 and a.gridColumn == -1

  test "nested GridPanels keep independent child placements":
    let outer = makeGrid(400, 200, @[gsPercent(50), gsPercent(50)],
                         @[gsPercent(50), gsPercent(50)])
    let inner = newGridPanel(outer)
    inner.columns = @[gsPercent(50), gsPercent(50)]
    inner.rows = @[gsPercent(50), gsPercent(50)]
    let leaf = newBox(inner)

    inner.gridRow = 1
    inner.gridColumn = 1
    leaf.gridRow = 0
    leaf.gridColumn = 1

    layout outer
    check inner.boundsRect == rectF(200, 100, 200, 100)
    check leaf.boundsRect == rectF(100, 0, 100, 50)

    # Reparent leaf from inner to outer: inner forgets leaf, outer keeps inner's placement
    leaf.parent = outer
    check inner.fCells.len == 0
    check outer.fCells.len == 1
    check inner.gridRow == 1 and inner.gridColumn == 1
    check leaf.gridRow == -1 and leaf.gridColumn == -1
    layout outer
    check leaf.boundsRect == rectF(0, 0, 200, 100)

  test "setCell before parenting and free cleanup":
    let g = makeGrid(200, 100, @[gsPercent(50), gsPercent(50)],
                     @[gsPercent(50), gsPercent(50)])
    let a = newBox()
    g.setCell(a, 1, 1)
    check a.gridRow == -1 and a.gridColumn == -1   # not parented to g yet
    a.parent = g
    check a.gridRow == 1 and a.gridColumn == 1
    layout g
    check a.boundsRect == rectF(100, 50, 100, 50)

    a.free()
    check g.fCells.len == 0

    let b = newBox(g)
    b.gridRow = 0
    b.gridColumn = 1
    check g.fCells.len == 1
    g.free()
    check g.fCells.len == 0
