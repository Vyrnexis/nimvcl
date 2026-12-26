## Small drawing / input helpers shared by `TreeView` and `ListView`.

import std/strutils
import ./common, ./checkbox, ./listbox, ./rowview
export checkbox.CheckBoxState, listbox.ItemState, listbox.ItemStates,
       rowview.nowMs, rowview.prefixIC, rowview.typeAheadChar

const
  CheckSize* = 14'f32      ## side of the check boxes drawn inside the views
  BorderGrab* = 4'f32      ## a column border in a header can be grabbed this far on each side
  SortArrowRoom* = 14'f32  ## what a sort arrow takes from the caption
  HeaderPad = 6'f32

type
  SortOrder* = enum soNone, soAscending, soDescending
  HeaderCellState* = enum hcNormal, hcHot, hcPressed

proc drawHeaderCell*(c: Canvas, control: Control, cell: RectF, caption: string,
                     align: HAlign, fill: Color, state: HeaderCellState, order: SortOrder) =
  ## One column of a header that is painted in `fill` already.
  let t = control.theme
  case state
  of hcNormal: discard
  of hcHot: c.fillRect(cell, if control.ownColor: shade(fill, 0.08'f32) else: t.hover)
  of hcPressed: c.fillRect(cell, if control.ownColor: shade(fill, 0.14'f32) else: t.pressed)
  var tr = rectF(cell.x + HeaderPad, cell.y, max(cell.w - 2 * HeaderPad, 0), cell.h)
  if order != soNone: tr.w = max(tr.w - SortArrowRoom, 0)
  c.pushClip(cell)
  c.textRect(caption, control.font.bold, tr, control.ink(t, fill), align, vaCenter)
  if order != soNone:
    drawArrow(c, pointF(cell.right - 11, cell.y + cell.h / 2), 3.5,
              if order == soAscending: adUp else: adDown, legible(t.textMuted, fill))
  c.popClip()
  c.fillRect(rectF(cell.right - 1, cell.y + 4, 1, cell.h - 8), t.border)

proc drawCheckGlyph*(c: Canvas, box: RectF, state: CheckBoxState, t: Theme,
                     enabled = true) =
  ## A small check box (same look as `CheckBox`) filling `box`.
  let rad = 3'f32
  if state != cbUnchecked:
    c.fillRoundRect(box, rad, if enabled: t.accent else: mix(t.accent, t.surface, 0.6))
    let mark = t.accentText
    let w = 1.7'f32
    let s = box.w / 16
    template dot(px, py: float32) =
      c.fillEllipse(rectF(box.x + px * s - w / 2, box.y + py * s - w / 2, w, w), mark)
    if state == cbChecked:
      c.line(box.x + 3.6 * s, box.y + 7.6 * s, box.x + 6.4 * s, box.y + 10.2 * s, mark, w)
      c.line(box.x + 6.4 * s, box.y + 10.2 * s, box.x + 11.2 * s, box.y + 4.8 * s, mark, w)
      dot(3.6, 7.6); dot(6.4, 10.2); dot(11.2, 4.8)
    else:
      c.line(box.x + 4 * s, box.y + 7.5 * s, box.x + 10.5 * s, box.y + 7.5 * s, mark, w)
      dot(4, 7.5); dot(10.5, 7.5)
  else:
    c.fillRoundRect(box, rad, if enabled: t.surface else: t.surfaceAlt)
    c.strokeRoundRect(box, rad, if enabled: t.borderStrong else: t.border, 1)

proc drawChevron*(c: Canvas, center: PointF, expanded: bool, color: Color) =
  ## The expander glyph: ">" collapsed, "v" expanded.
  let w = 1.5'f32
  if expanded:
    c.line(center.x - 3.5, center.y - 1.8, center.x, center.y + 1.8, color, w)
    c.line(center.x, center.y + 1.8, center.x + 3.5, center.y - 1.8, color, w)
  else:
    c.line(center.x - 1.8, center.y - 3.5, center.x + 1.8, center.y, color, w)
    c.line(center.x + 1.8, center.y, center.x - 1.8, center.y + 3.5, color, w)

# ------------------------------------------- design-time text forms (form files)

func imageIndexLines*(v: openArray[int]): seq[string] =
  ## Image indexes as a form file stores them, one entry per item; trailing
  ## "no image" (-1) entries are left out.
  result = @[]
  var n = v.len
  while n > 0 and v[n - 1] < 0: dec n
  for i in 0 ..< n: result.add $max(v[i], -1)

func parseImageIndexLines*(v: openArray[string], count: int): seq[int] =
  ## The inverse: `count` indexes, -1 for a missing or unreadable entry.
  result = newSeq[int](count)
  for i in 0 ..< count:
    result[i] = -1
    if i < v.len:
      try: result[i] = max(parseInt(v[i].strip), -1)
      except ValueError: discard

func indexLines*(v: openArray[int]): seq[string] =
  ## Item indexes (the checked items) as text.
  result = @[]
  for i in v: result.add $i

func parseIndexLines*(v: openArray[string], count: int): seq[int] =
  ## The inverse: the valid, distinct indexes (below `count`), in order.
  result = @[]
  for s in v:
    try:
      let i = parseInt(s.strip)
      if i in 0 ..< count and i notin result: result.add i
    except ValueError: discard
