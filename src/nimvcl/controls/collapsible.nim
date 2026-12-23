## `CollapsiblePanel` and `Accordion`: expandable disclosure panels and
## stacked accordion containers.

import ./common

# ----------------------------------------------------------- CollapsiblePanel

type
  CollapsiblePanel* = ref object of Container
    fExpanded: bool
    fHeaderHeight: float32
    fExpandedHeight: float32
    onToggle*: NotifyEvent

func expanded*(p: CollapsiblePanel): bool = p.fExpanded
func headerHeight*(p: CollapsiblePanel): float32 = p.fHeaderHeight

proc applyCollapseState(p: CollapsiblePanel) =
  for ch in p.children:
    ch.visible = p.fExpanded
  if p.fExpanded:
    if p.fExpandedHeight > p.fHeaderHeight:
      p.height = p.fExpandedHeight
  else:
    if p.height > p.fHeaderHeight:
      p.fExpandedHeight = p.height
    p.height = p.fHeaderHeight
  p.requestLayout()
  p.invalidate()

proc `expanded=`*(p: CollapsiblePanel, v: bool) =
  if v == p.fExpanded: return
  p.fExpanded = v
  p.applyCollapseState()
  if p.onToggle != nil: p.onToggle(p)

proc `headerHeight=`*(p: CollapsiblePanel, v: float32) =
  let h = max(20'f32, v)
  if h == p.fHeaderHeight: return
  p.fHeaderHeight = h
  p.padding = spacing(6, h + 4, 6, 6)
  if not p.fExpanded: p.height = h
  p.requestLayout()
  p.invalidate()

proc toggle*(p: CollapsiblePanel) =
  p.expanded = not p.fExpanded

method paint*(p: CollapsiblePanel, canvas: Canvas) =
  let th = p.theme
  let r = p.clientRect
  canvas.fillRect(r, if p.ownColor: p.color else: th.surface)
  canvas.fillRect(rectF(1, 1, max(0'f32, r.w - 2), p.fHeaderHeight), th.surfaceAlt)
  canvas.frameRect(r, th.border)
  let glyph = if p.fExpanded: "v " else: "> "
  canvas.drawText(glyph & p.caption, p.effectiveFont, 8'f32, 6'f32, th.text)

method doMouseDown*(p: CollapsiblePanel, b: MouseButton, sh: ShiftState, x, y: float32) =
  procCall doMouseDown(Control(p), b, sh, x, y)
  if b == mbLeft and p.enabled and y <= p.fHeaderHeight:
    p.toggle()

proc initCollapsiblePanel*(p: CollapsiblePanel, owner: Component = nil) =
  p.initContainer(owner)
  p.fExpanded = true
  p.fHeaderHeight = 28'f32
  p.fExpandedHeight = 140'f32
  p.padding = spacing(6, 32, 6, 6)

proc newCollapsiblePanel*(parent: Container = nil, caption = "Section",
                          expanded = true, left = 0'f32, top = 0'f32,
                          width = 240'f32, height = 140'f32): CollapsiblePanel {.discardable.} =
  new result
  result.initCollapsiblePanel(parent)
  result.caption = caption
  result.fExpandedHeight = max(height, result.fHeaderHeight + 24'f32)
  result.placeControl(parent, left, top, width, height)
  result.expanded = expanded

# ------------------------------------------------------------------ Accordion

type
  Accordion* = ref object of Container
    fAllowMultiple: bool
    fSyncing: bool

func allowMultiple*(a: Accordion): bool = a.fAllowMultiple
proc `allowMultiple=`*(a: Accordion, v: bool) = a.fAllowMultiple = v

proc sections*(a: Accordion): seq[CollapsiblePanel] =
  result = @[]
  for ch in a.children:
    if ch of CollapsiblePanel: result.add CollapsiblePanel(ch)

proc expandSection*(a: Accordion, index: int) =
  let secs = a.sections
  if index < 0 or index >= secs.len: return
  a.fSyncing = true
  for i, s in secs:
    if i == index: s.expanded = true
    elif not a.fAllowMultiple: s.expanded = false
  a.fSyncing = false
  a.requestLayout()

proc addSection*(a: Accordion, caption: string, expanded = false): CollapsiblePanel {.discardable.} =
  result = newCollapsiblePanel(a, caption, expanded = expanded)
  result.align = alTop
  let sec = result
  sec.onToggle = proc(s: Control) =
    if a.fSyncing: return
    if sec.expanded and not a.fAllowMultiple:
      a.fSyncing = true
      for other in a.sections:
        if other != sec: other.expanded = false
      a.fSyncing = false
    a.requestLayout()

proc initAccordion*(a: Accordion, owner: Component = nil) =
  a.initContainer(owner)
  a.fAllowMultiple = false

proc newAccordion*(parent: Container = nil, left = 0'f32, top = 0'f32,
                   width = 260'f32, height = 240'f32): Accordion {.discardable.} =
  new result
  result.initAccordion(parent)
  result.placeControl(parent, left, top, width, height)
