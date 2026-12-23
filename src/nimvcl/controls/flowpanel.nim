## `FlowPanel` and `GridPanel` (VCL TFlowPanel / TGridPanel): panels that
## place their children themselves, through the layout `arrangeChildren` hook
## (core/control.nim). Every visible child is positioned by the panel whatever
## its `align` is (the property is left untouched); the align passes of the
## normal layout are skipped for these panels. Children's `margins` are
## honoured and are part of their cell/slot; hidden children are skipped.
##
## FlowPanel: children keep their own size and flow in child order.
## * `flowStyle = fsLeftRightTopBottom` (default): rows, wrapping when the next
##   child does not fit the width.
## * `fsTopBottomLeftRight`: columns, wrapping at the height.
## `hGap` / `vGap` add space between neighbours (0 by default).
##
## GridPanel: `columns` and `rows` are lists of tracks:
## * `gsAbsolute(n)`: n logical px,
## * `gsAuto()`: as large as the biggest child (preferred size + margins) that
##   sits in that track alone,
## * `gsPercent(p)`: share of the space left after absolute and auto tracks
##   (percentages that add up to more than 100 are normalised; less leaves the
##   rest empty).
## A panel without columns/rows behaves as one percent track on that axis.
## Children fill their cell (minus margins). `setCell(ctrl, row, col, rowSpan,
## colSpan)` or a child's `gridRow`, `gridColumn`, `gridRowSpan`,
## `gridColumnSpan` properties place one explicitly (`-1` means auto on that
## axis; spans default to `1`). Fully explicit cells are placed first, then
## row- or column-pinned children take the first free slot on their pinned
## track, and remaining children take the free cells in row-major order (those
## that do not fit any free cell are not placed). `cellRect` gives a cell's
## rectangle. Children of both panels keep their `autoSize` sizing (computed
## before the panel arranges them; a grid then stretches them to their cell).

when defined(nimPreviewSlimSystem):
  import std/formatfloat    # `$` of floats
import std/[tables, hashes, strutils]
import ./[common, panel]
export panel

type
  FlowStyle* = enum fsLeftRightTopBottom, fsTopBottomLeftRight

  FlowPanel* = ref object of Panel
    fStyle: FlowStyle
    fHGap, fVGap: float32

  GridSizeKind* = enum gkAbsolute, gkPercent, gkAuto
  GridSize* = object
    kind*: GridSizeKind
    value*: float32

  GridCell* = object
    row*, col*, rowSpan*, colSpan*: int

  GridPanel* = ref object of Panel
    fCols, fRows: seq[GridSize]
    fCells: Table[Control, GridCell]

func gsAbsolute*(v: float32): GridSize = GridSize(kind: gkAbsolute, value: v)
func gsPercent*(v: float32): GridSize = GridSize(kind: gkPercent, value: v)
func gsAuto*(): GridSize = GridSize(kind: gkAuto)

proc gridSizesToText*(v: seq[GridSize]): string =
  ## `"100, 50%, auto"`: absolute pixels, percent, or `auto`.
  var parts: seq[string]
  for g in v:
    case g.kind
    of gkAbsolute: parts.add $g.value
    of gkPercent: parts.add $g.value & "%"
    of gkAuto: parts.add "auto"
  parts.join(", ")

proc parseGridSizes*(s: string): seq[GridSize] =
  ## Inverse of `gridSizesToText`. Raises `ValueError` for a malformed,
  ## negative or non-finite entry.
  proc size(s: string): float32 =
    result = float32(parseFloat(s))
    if not (result >= 0 and result < Inf):
      raise newException(ValueError, "invalid grid size: " & s)
  result = @[]
  for part in s.split(','):
    let p = part.strip()
    if p.len == 0: continue
    if p == "auto": result.add gsAuto()
    elif p.endsWith("%"): result.add gsPercent(size(p[0 ..< ^1]))
    else: result.add gsAbsolute(size(p))

# --------------------------------------------------------------- FlowPanel

func flowStyle*(f: FlowPanel): FlowStyle = f.fStyle
proc `flowStyle=`*(f: FlowPanel, v: FlowStyle) =
  if v == f.fStyle: return
  f.fStyle = v
  f.relayout()
func hGap*(f: FlowPanel): float32 = f.fHGap
proc `hGap=`*(f: FlowPanel, v: float32) =
  if v == f.fHGap: return
  f.fHGap = v
  f.relayout()
func vGap*(f: FlowPanel): float32 = f.fVGap
proc `vGap=`*(f: FlowPanel, v: float32) =
  if v == f.fVGap: return
  f.fVGap = v
  f.relayout()

method arrangeChildren*(f: FlowPanel, avail: RectF): bool =
  var x = avail.x
  var y = avail.y
  var line = 0'f32            # extent of the current row/column across the flow
  for c in f.children:
    if not c.visible: continue
    let m = c.margins
    let w = c.width + m.horizontal
    let h = c.height + m.vertical
    case f.fStyle
    of fsLeftRightTopBottom:
      if x > avail.x and x + w > avail.right:
        x = avail.x
        y += line + f.fVGap
        line = 0
      c.setBounds(round(x + m.left), round(y + m.top), c.width, c.height)
      x += w + f.fHGap
      line = max(line, h)
    of fsTopBottomLeftRight:
      if y > avail.y and y + h > avail.bottom:
        y = avail.y
        x += line + f.fHGap
        line = 0
      c.setBounds(round(x + m.left), round(y + m.top), c.width, c.height)
      y += h + f.fVGap
      line = max(line, w)
  true

proc initFlowPanel*(f: FlowPanel, owner: Component = nil) =
  f.initPanel(owner)
  f.borderStyle = pbNone
  f.setBounds(0, 0, 200, 100)

proc newFlowPanel*(parent: Container = nil, left = 0'f32, top = 0'f32,
                   width = -1'f32, height = -1'f32): FlowPanel {.discardable.} =
  new result
  result.initFlowPanel(parent)
  result.placeControl(parent, left, top, width, height)

# --------------------------------------------------------------- GridPanel

func columns*(g: GridPanel): seq[GridSize] = g.fCols
proc `columns=`*(g: GridPanel, v: seq[GridSize]) =
  g.fCols = v
  g.relayout()
func rows*(g: GridPanel): seq[GridSize] = g.fRows
proc `rows=`*(g: GridPanel, v: seq[GridSize]) =
  g.fRows = v
  g.relayout()
proc addColumn*(g: GridPanel, s: GridSize) =
  g.fCols.add s
  g.relayout()
proc addRow*(g: GridPanel, s: GridSize) =
  g.fRows.add s
  g.relayout()

const AutoGridIndex = -1

func defaultGridCell(): GridCell =
  GridCell(row: AutoGridIndex, col: AutoGridIndex, rowSpan: 1, colSpan: 1)

func normalizeGridCell(cell: GridCell): GridCell =
  GridCell(
    row: (if cell.row < 0: AutoGridIndex else: cell.row),
    col: (if cell.col < 0: AutoGridIndex else: cell.col),
    rowSpan: max(cell.rowSpan, 1),
    colSpan: max(cell.colSpan, 1),
  )

func isDefaultGridCell(cell: GridCell): bool =
  cell.row < 0 and cell.col < 0 and cell.rowSpan <= 1 and cell.colSpan <= 1

func gridParent(c: Control): GridPanel =
  if c != nil and c.parent != nil and c.parent of GridPanel:
    GridPanel(c.parent)
  else:
    nil

func storedCell(g: GridPanel, c: Control): GridCell =
  if g != nil and c != nil and c in g.fCells:
    normalizeGridCell(g.fCells[c])
  else:
    defaultGridCell()

proc updateCell(g: GridPanel, c: Control, raw: GridCell) =
  if g == nil or c == nil: return
  let cell = normalizeGridCell(raw)
  let had = c in g.fCells
  if isDefaultGridCell(cell):
    if not had: return
    g.fCells.del c
  else:
    if had and g.fCells[c] == cell: return
    g.fCells[c] = cell
  g.relayout()

proc setCell*(g: GridPanel, c: Control, row, col: int, rowSpan = 1, colSpan = 1) =
  ## Places `c` explicitly (`row`/`col` < 0 means auto on that axis; spans are
  ## clamped to >= 1 and to the grid when laid out).
  g.updateCell(c, GridCell(row: row, col: col, rowSpan: rowSpan, colSpan: colSpan))

proc clearCell*(g: GridPanel, c: Control) =
  if g == nil or c == nil or c notin g.fCells: return
  g.fCells.del c
  g.relayout()

func gridRow*(c: Control): int =
  ## Explicit zero-based row inside a parent `GridPanel`, or `-1` for auto.
  let g = gridParent(c)
  if g == nil: AutoGridIndex else: g.storedCell(c).row

proc `gridRow=`*(c: Control, v: int) =
  ## Sets `c`'s row inside its parent `GridPanel` (`< 0` resets to auto `-1`).
  ## No-op when `c` is not a direct child of a `GridPanel`.
  let g = gridParent(c)
  if g == nil: return
  var cell = g.storedCell(c)
  cell.row = v
  g.updateCell(c, cell)

func gridColumn*(c: Control): int =
  ## Explicit zero-based column inside a parent `GridPanel`, or `-1` for auto.
  let g = gridParent(c)
  if g == nil: AutoGridIndex else: g.storedCell(c).col

proc `gridColumn=`*(c: Control, v: int) =
  ## Sets `c`'s column inside its parent `GridPanel` (`< 0` resets to auto `-1`).
  ## No-op when `c` is not a direct child of a `GridPanel`.
  let g = gridParent(c)
  if g == nil: return
  var cell = g.storedCell(c)
  cell.col = v
  g.updateCell(c, cell)

func gridRowSpan*(c: Control): int =
  ## Row span inside a parent `GridPanel` (default `1`).
  let g = gridParent(c)
  if g == nil: 1 else: g.storedCell(c).rowSpan

proc `gridRowSpan=`*(c: Control, v: int) =
  ## Sets `c`'s row span inside its parent `GridPanel` (clamped to `>= 1`).
  ## No-op when `c` is not a direct child of a `GridPanel`.
  let g = gridParent(c)
  if g == nil: return
  var cell = g.storedCell(c)
  cell.rowSpan = v
  g.updateCell(c, cell)

func gridColumnSpan*(c: Control): int =
  ## Column span inside a parent `GridPanel` (default `1`).
  let g = gridParent(c)
  if g == nil: 1 else: g.storedCell(c).colSpan

proc `gridColumnSpan=`*(c: Control, v: int) =
  ## Sets `c`'s column span inside its parent `GridPanel` (clamped to `>= 1`).
  ## No-op when `c` is not a direct child of a `GridPanel`.
  let g = gridParent(c)
  if g == nil: return
  var cell = g.storedCell(c)
  cell.colSpan = v
  g.updateCell(c, cell)

method childBoundsChanged*(g: GridPanel, child: Control) =
  ## A removed child (it has no parent now, or another one) loses its explicit cell.
  if child.parent != Container(g): g.fCells.del child
  procCall childBoundsChanged(Container(g), child)

method releaseResources*(g: GridPanel) =
  g.fCells.clear()
  procCall releaseResources(Panel(g))

func trackCount(tracks: seq[GridSize]): int = max(tracks.len, 1)

proc markTaken(taken: var seq[bool], nc: int, cell: GridCell) =
  for r in cell.row ..< cell.row + cell.rowSpan:
    for k in cell.col ..< cell.col + cell.colSpan:
      taken[r * nc + k] = true

func fitsFree(taken: seq[bool], nr, nc, r, k, rs, cs: int): bool =
  if r < 0 or k < 0 or r + rs > nr or k + cs > nc: return false
  for rr in r ..< r + rs:
    for kk in k ..< k + cs:
      if taken[rr * nc + kk]: return false
  true

func fitShrunkAt(taken: seq[bool], nr, nc, r, k, wantRs, wantCs: int): GridCell =
  ## Shrinks a desired span from free anchor `(r, k)` to the largest contiguous
  ## free rectangle within `(wantRs, wantCs)`.
  let maxCs = min(wantCs, nc - k)
  var cs = 1
  while cs < maxCs and not taken[r * nc + (k + cs)]:
    inc cs
  let maxRs = min(wantRs, nr - r)
  var rs = 1
  while rs < maxRs:
    var ok = true
    for kk in k ..< k + cs:
      if taken[(r + rs) * nc + kk]:
        ok = false
        break
    if not ok: break
    inc rs
  GridCell(row: r, col: k, rowSpan: rs, colSpan: cs)

proc placements(g: GridPanel): seq[(Control, GridCell)] =
  ## Every visible child with its resolved cell:
  ## 1. fully explicit (`row >= 0` and `col >= 0`),
  ## 2. row- or column-pinned (`row >= 0` or `col >= 0`),
  ## 3. fully auto (`row < 0` and `col < 0`) in row-major free cells.
  let nr = trackCount(g.fRows)
  let nc = trackCount(g.fCols)
  var taken = newSeq[bool](nr * nc)
  var kids: seq[Control]
  for c in g.children:
    if c.visible: kids.add c
  var res = initTable[Control, GridCell]()
  # Pass 1: fully explicit placements.
  for c in kids:
    if c notin g.fCells: continue
    let raw = normalizeGridCell(g.fCells[c])
    if raw.row >= 0 and raw.col >= 0:
      let r = clamp(raw.row, 0, nr - 1)
      let k = clamp(raw.col, 0, nc - 1)
      let rs = min(raw.rowSpan, nr - r)
      let cs = min(raw.colSpan, nc - k)
      let cell = GridCell(row: r, col: k, rowSpan: rs, colSpan: cs)
      markTaken(taken, nc, cell)
      res[c] = cell
  # Pass 2: single-axis explicit placements (row-pinned or column-pinned).
  for c in kids:
    if c in res or c notin g.fCells: continue
    let raw = normalizeGridCell(g.fCells[c])
    if raw.row >= 0:
      let r = clamp(raw.row, 0, nr - 1)
      let rs = min(raw.rowSpan, nr - r)
      let cs = min(raw.colSpan, nc)
      var placed = false
      for k in 0 ..< nc:
        if fitsFree(taken, nr, nc, r, k, rs, cs):
          let cell = GridCell(row: r, col: k, rowSpan: rs, colSpan: cs)
          markTaken(taken, nc, cell)
          res[c] = cell
          placed = true
          break
      if not placed:
        for k in 0 ..< nc:
          if not taken[r * nc + k]:
            let cell = fitShrunkAt(taken, nr, nc, r, k, rs, cs)
            markTaken(taken, nc, cell)
            res[c] = cell
            break
    elif raw.col >= 0:
      let k = clamp(raw.col, 0, nc - 1)
      let rs = min(raw.rowSpan, nr)
      let cs = min(raw.colSpan, nc - k)
      var placed = false
      for r in 0 ..< nr:
        if fitsFree(taken, nr, nc, r, k, rs, cs):
          let cell = GridCell(row: r, col: k, rowSpan: rs, colSpan: cs)
          markTaken(taken, nc, cell)
          res[c] = cell
          placed = true
          break
      if not placed:
        for r in 0 ..< nr:
          if not taken[r * nc + k]:
            let cell = fitShrunkAt(taken, nr, nc, r, k, rs, cs)
            markTaken(taken, nc, cell)
            res[c] = cell
            break
  # Pass 3: fully auto placements (honouring any custom spans).
  var firstFree = 0
  for c in kids:
    if c in res: continue
    let raw = if c in g.fCells: normalizeGridCell(g.fCells[c]) else: defaultGridCell()
    let rs = min(raw.rowSpan, nr)
    let cs = min(raw.colSpan, nc)
    while firstFree < taken.len and taken[firstFree]: inc firstFree
    if firstFree == taken.len: break
    var cell = defaultGridCell()
    for index in firstFree ..< taken.len:
      let r = index div nc
      let k = index mod nc
      if fitsFree(taken, nr, nc, r, k, rs, cs):
        cell = GridCell(row: r, col: k, rowSpan: rs, colSpan: cs)
        break
    if cell.row < 0:
      cell = fitShrunkAt(taken, nr, nc, firstFree div nc, firstFree mod nc, rs, cs)
    markTaken(taken, nc, cell)
    res[c] = cell
  for c in kids:
    if c in res: result.add (c, res[c])

proc trackSizes(g: GridPanel, tracks: seq[GridSize], total: float32,
                horizontal: bool, cells: seq[(Control, GridCell)]): seq[float32] =
  let n = trackCount(tracks)
  result = newSeq[float32](n)
  var used = 0'f32
  var pctSum = 0'f32
  for i in 0 ..< n:
    let t = if tracks.len == 0: gsPercent(100) else: tracks[i]
    case t.kind
    of gkAbsolute:
      result[i] = t.value
      used += t.value
    of gkAuto:
      for (c, cell) in cells:
        let (idx, span) = if horizontal: (cell.col, cell.colSpan) else: (cell.row, cell.rowSpan)
        if idx == i and span == 1:
          let ps = c.preferredSize()
          let m = c.margins
          result[i] = max(result[i], if horizontal: ps.w + m.horizontal else: ps.h + m.vertical)
      used += result[i]
    of gkPercent: pctSum += t.value
  let rest = max(total - used, 0)
  let norm = max(pctSum, 100'f32)
  for i in 0 ..< n:
    let t = if tracks.len == 0: gsPercent(100) else: tracks[i]
    if t.kind == gkPercent: result[i] = rest * t.value / norm

proc edges(sizes: seq[float32], origin: float32): seq[float32] =
  ## Rounded cumulative track edges (n + 1 values): no gaps, no overlaps.
  result = @[round(origin)]
  var acc = origin
  for s in sizes:
    acc += s
    result.add round(acc)

proc gridArea(g: GridPanel): RectF =
  let p = Container(g).padding
  rectF(p.left, p.top, max(g.width - p.horizontal, 0), max(g.height - p.vertical, 0))

proc layoutCells(g: GridPanel, area: RectF): (seq[float32], seq[float32],
                                              seq[(Control, GridCell)]) =
  let cells = g.placements
  let cx = edges(g.trackSizes(g.fCols, area.w, true, cells), area.x)
  let cy = edges(g.trackSizes(g.fRows, area.h, false, cells), area.y)
  (cx, cy, cells)

proc cellRect*(g: GridPanel, row, col: int, rowSpan = 1, colSpan = 1): RectF =
  ## Rectangle of a cell (client coordinates), margins not applied.
  let (cx, cy, _) = g.layoutCells(g.gridArea)
  let r0 = clamp(row, 0, cy.len - 2)
  let c0 = clamp(col, 0, cx.len - 2)
  let r1 = r0 + min(max(rowSpan, 1), cy.len - 1 - r0)
  let c1 = c0 + min(max(colSpan, 1), cx.len - 1 - c0)
  rectF(cx[c0], cy[r0], cx[c1] - cx[c0], cy[r1] - cy[r0])

method arrangeChildren*(g: GridPanel, avail: RectF): bool =
  let (cx, cy, cells) = g.layoutCells(avail)
  for (c, cell) in cells:
    let m = c.margins
    let x0 = cx[cell.col]
    let y0 = cy[cell.row]
    let x1 = cx[cell.col + cell.colSpan]
    let y1 = cy[cell.row + cell.rowSpan]
    c.setBounds(x0 + m.left, y0 + m.top, max(x1 - x0 - m.horizontal, 0),
                max(y1 - y0 - m.vertical, 0))
  true

proc initGridPanel*(g: GridPanel, owner: Component = nil) =
  g.initPanel(owner)
  g.borderStyle = pbNone
  g.setBounds(0, 0, 200, 100)

proc newGridPanel*(parent: Container = nil, left = 0'f32, top = 0'f32,
                   width = -1'f32, height = -1'f32): GridPanel {.discardable.} =
  new result
  result.initGridPanel(parent)
  result.placeControl(parent, left, top, width, height)
