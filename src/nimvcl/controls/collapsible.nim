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

  Accordion* = ref object of Container
    fAllowMultiple: bool
    fSyncing: bool

func expanded*(p: CollapsiblePanel): bool = p.fExpanded
func headerHeight*(p: CollapsiblePanel): float32 = p.fHeaderHeight
func expandedHeight*(p: CollapsiblePanel): float32 = p.fExpandedHeight

proc applyCollapseState(p: CollapsiblePanel) =
  if p.fExpanded:
    if p.fExpandedHeight > p.fHeaderHeight:
      p.height = p.fExpandedHeight
  else:
    if p.height > p.fHeaderHeight:
      p.fExpandedHeight = p.height
    p.height = p.fHeaderHeight
  p.requestLayout()
  p.invalidate()

proc `expanded=`*(p: CollapsiblePanel, v: bool)

proc enforceExclusivity(a: Accordion, keep: CollapsiblePanel = nil) =
  if a.fAllowMultiple or a.fSyncing: return
  a.fSyncing = true
  defer: a.fSyncing = false
  var winner = keep
  for ch in a.children:
    if ch of CollapsiblePanel:
      let sec = CollapsiblePanel(ch)
      if sec.fExpanded:
        if winner == nil:
          winner = sec
        elif sec != winner:
          sec.expanded = false

method viewportRect*(p: CollapsiblePanel): RectF =
  if p.fExpanded: p.clientRect else: rectF(0, 0, 0, 0)

method doResize*(p: CollapsiblePanel) =
  procCall doResize(Container(p))
  if p.fExpanded and p.height > p.fHeaderHeight:
    p.fExpandedHeight = p.height

method parentChanged*(p: CollapsiblePanel) =
  procCall parentChanged(Container(p))
  if p.fExpanded and p.parent != nil and p.parent of Accordion:
    Accordion(p.parent).enforceExclusivity(p)
    p.parent.requestLayout()

proc `expanded=`*(p: CollapsiblePanel, v: bool) =
  if v == p.fExpanded: return
  p.fExpanded = v
  p.setChildrenHidden(not v)
  p.applyCollapseState()
  if p.parent != nil and p.parent of Accordion:
    if v: Accordion(p.parent).enforceExclusivity(p)
    p.parent.requestLayout()
  if p.onToggle != nil: p.onToggle(p)

proc `expandedHeight=`*(p: CollapsiblePanel, v: float32) =
  let h = max(p.fHeaderHeight, v)
  if h == p.fExpandedHeight: return
  p.fExpandedHeight = h
  if p.fExpanded:
    p.height = h
  p.requestLayout()
  p.invalidate()

proc `headerHeight=`*(p: CollapsiblePanel, v: float32) =
  let h = max(20'f32, v)
  if h == p.fHeaderHeight: return
  p.fHeaderHeight = h
  p.padding = spacing(6, h + 4, 6, 6)
  if not p.fExpanded: p.height = h
  elif p.fExpandedHeight < h: p.fExpandedHeight = h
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
  let head = rectF(1, 1, max(0'f32, r.w - 2), p.fHeaderHeight - 1)
  canvas.textRect(glyph & p.caption, p.effectiveFont,
                  rectF(8, 0, max(0'f32, r.w - 16), p.fHeaderHeight),
                  if p.isEnabled: th.text else: th.textDisabled, taLeft, vaCenter)
  if p.focusVisible: canvas.drawFocusRing(head, th, th.radius)
  procCall paint(Control(p), canvas)

method canFocus*(p: CollapsiblePanel): bool = p.isVisible and p.isEnabled

method doKeyDown*(p: CollapsiblePanel, key: var Key, sh: ShiftState) =
  procCall doKeyDown(Container(p), key, sh)
  if not p.isEnabled or sh * {ssShift, ssCtrl, ssAlt, ssSuper} != {}: return
  if key == keySpace or key == keyEnter:
    key = Key(0)
    p.toggle()

method doMouseDown*(p: CollapsiblePanel, b: MouseButton, sh: ShiftState, x, y: float32) =
  procCall doMouseDown(Control(p), b, sh, x, y)
  if b == mbLeft and p.isEnabled and y <= p.fHeaderHeight:
    p.toggle()

method revealChild*(p: CollapsiblePanel, child: Control, show: bool): bool =
  if show and child.visible: p.expanded = true
  child.visible

proc initCollapsiblePanel*(p: CollapsiblePanel, owner: Component = nil) =
  p.initContainer(owner)
  p.tabStop = true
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
  result.fExpanded = expanded
  result.setChildrenHidden(not expanded)
  let initH = if expanded: height else: result.fHeaderHeight
  result.placeControl(parent, left, top, width, initH)

# ------------------------------------------------------------------ Accordion

func allowMultiple*(a: Accordion): bool = a.fAllowMultiple
proc `allowMultiple=`*(a: Accordion, v: bool) =
  if v == a.fAllowMultiple: return
  a.fAllowMultiple = v
  if not v:
    a.enforceExclusivity()
    a.requestLayout()

proc sections*(a: Accordion): seq[CollapsiblePanel] =
  result = @[]
  for ch in a.children:
    if ch of CollapsiblePanel: result.add CollapsiblePanel(ch)

proc expandSection*(a: Accordion, index: int) =
  let secs = a.sections
  if index < 0 or index >= secs.len: return
  a.fSyncing = true
  defer: a.fSyncing = false
  for i, s in secs:
    if i == index: s.expanded = true
    elif not a.fAllowMultiple: s.expanded = false
  a.requestLayout()

proc addSection*(a: Accordion, caption: string, expanded = false): CollapsiblePanel {.discardable.} =
  result = newCollapsiblePanel(a, caption, expanded = expanded)
  result.align = alTop

proc initAccordion*(a: Accordion, owner: Component = nil) =
  a.initContainer(owner)
  a.fAllowMultiple = false

proc newAccordion*(parent: Container = nil, left = 0'f32, top = 0'f32,
                   width = 260'f32, height = 240'f32): Accordion {.discardable.} =
  new result
  result.initAccordion(parent)
  result.placeControl(parent, left, top, width, height)
