## VCL-style layout (AlignControls). Pure math over the control tree; no SDL.
##
## `layout(container)` positions the container's visible children:
##
## 1. available = client rect deflated by `padding`.
## 2. `autoSize` children take `preferredSize()` in the dimension(s) their
##    `align` lets them own (alNone/alCustom: both, alTop/alBottom: height,
##    alLeft/alRight: width, alClient: none). `constraints` clamp every size
##    (via `setBounds`), before stacking for the main axis.
## 3. alTop children stack downward from the top, then alBottom upward from the
##    bottom (each using the full remaining width minus margins), then alLeft
##    from the left and alRight from the right (using the remaining height),
##    then alClient takes what is left. Margins always apply; invisible
##    children are skipped. Several alClient children all get the same rect.
##    NOTE: VCL orders same-align siblings by their position (Top/Left); we use
##    CHILD ORDER (z-order), which is deterministic and needs no sorting.
## 4. alNone children are positioned by `anchors` relative to the DESIGN size
##    (VCL): every child remembers its `designRect` (its rect when it was last
##    placed explicitly: `setBounds`/`left=`/... outside a layout, or when it was
##    inserted) and the parent size that rect belongs to. A container's design
##    size (`designSize`) is its own explicitly set size until its first layout
##    (window-manager resizes, `setHostSize`, do not count); a container never
##    explicitly sized uses its size at its first layout (the constructors' own
##    default size is not an explicit size: `placeControl`/`initTabSheet` clear
##    `designSet`, so an `alClient` panel is designed against what `align` gives
##    it, not against 200x100). Children placed before
##    the container's first layout follow `designSize`; children added/placed
##    after it are relative to the size at that moment. At layout, with
##    dw/dh = current size - base size, from the DESIGN rect: left+right
##    anchored => width += dw; right only => left += dw; neither => left += dw/2
##    (keeps its proportional centre); left only => unchanged. Vertical
##    likewise. Positions come from baseline + TOTAL delta (never incremental),
##    so any sequence of resizes is drift-free and returning to the design size
##    restores the design positions exactly. Children with the default anchors
##    {akLeft, akTop} are never touched. autoSize children keep their size.
## 5. alCustom children are handed to `customAlign` with the remaining rect.
## 6. A container whose `arrangeChildren(area)` returns true positioned its
##    children itself: steps 3-5 are skipped (children keep their `align`).
##    Step 2 (`autoSize` sizing) still runs first, so the container sees the
##    preferred sizes of its auto-sized children.
## 7. Child containers whose size changed (or that are flagged) are laid out
##    recursively.
##
## Scrolling: aligned children (anything but alNone) are laid out against the
## container's own client area (padding deflated) and are NOT scrolled, so a
## scrolling container's scrollbars (alRight/alBottom) and alClient content stay
## on screen while alNone children, which live in content coordinates, move
## with `Container.scrollOffset`. Layout itself never reads the scroll offset
## (scrolling needs no relayout). `beforeLayout` / `afterLayout` are hooks for
## containers that track a content size (ScrollingControl).
##
## Rounding policy: values stay float32, but every position and size that
## layout computes is snapped to a WHOLE logical pixel (`round`, half away from
## zero) before it is stored, and following siblings stack from the snapped
## result, so no gaps or overlaps appear. Min/max constraint values are
## applied as given (not snapped).

import std/math
import ../graphics/geometry
import ./types, ./control

proc snap(v: float32): float32 {.inline.} = round(v)

proc place(ch: Control, x, y, w, h: float32) =
  ch.setBounds(snap(x), snap(y), snap(w), snap(h))

proc applyAnchors(ch: Control, base: SizeF, cw, chh: float32,
                  doX = true, doY = true) =
  ## Positions `ch` from its DESIGN rect plus the total size change since
  ## `base` (never incrementally: no rounding drift). Each axis can be updated
  ## independently so an explicit `AnchorSide` on one axis preserves ordinary
  ## anchoring on the other.
  let dw = cw - base.w
  let dh = chh - base.h
  var
    l = ch.left
    t = ch.top
    w = ch.width
    h = ch.height
  let a = ch.anchors
  if doX:
    l = ch.designRect.x
    w = if ch.autoSize: ch.width else: ch.designRect.w
    if akLeft in a and akRight in a:
      if not ch.autoSize: w += dw
    elif akRight in a: l += dw
    elif akLeft notin a: l += dw / 2
  if doY:
    t = ch.designRect.y
    h = if ch.autoSize: ch.height else: ch.designRect.h
    if akTop in a and akBottom in a:
      if not ch.autoSize: h += dh
    elif akBottom in a: t += dh
    elif akTop notin a: t += dh / 2
  ch.place(l, t, w, h)

proc hasHorizontalAnchorSides(ch: Control): bool {.inline.} =
  let a = ch.anchors
  (akLeft in a and ch.anchorSide(akLeft).control != nil) or
  (akRight in a and ch.anchorSide(akRight).control != nil)

proc hasVerticalAnchorSides(ch: Control): bool {.inline.} =
  let a = ch.anchors
  (akTop in a and ch.anchorSide(akTop).control != nil) or
  (akBottom in a and ch.anchorSide(akBottom).control != nil)

proc resolveAnchorSides(c: Container, kids: seq[Control], pad: Spacing) =
  ## Resolves Lazarus-style side-to-side `AnchorSides` for `alNone` children
  ## independently per axis in topological dependency order (with cycle guard).
  var hasAnyX = false
  var hasAnyY = false
  for ch in kids:
    if ch.visible and ch.align == alNone:
      if not hasAnyX and ch.hasHorizontalAnchorSides: hasAnyX = true
      if not hasAnyY and ch.hasVerticalAnchorSides: hasAnyY = true
      if hasAnyX and hasAnyY: break
  if not hasAnyX and not hasAnyY: return

  proc indexOf(ctrl: Control): int =
    for i, k in kids:
      if k == ctrl: return i
    -1

  proc targetX(s: AnchorSide): float32 =
    if s.control == Control(c):
      case s.side
      of asrTop: pad.left
      of asrBottom: c.width - pad.right
      of asrCenter: pad.left + max(c.width - pad.horizontal, 0'f32) / 2'f32
    else:
      case s.side
      of asrTop: s.control.left
      of asrBottom: s.control.left + s.control.width
      of asrCenter: s.control.left + s.control.width / 2'f32

  proc targetY(s: AnchorSide): float32 =
    if s.control == Control(c):
      case s.side
      of asrTop: pad.top
      of asrBottom: c.height - pad.bottom
      of asrCenter: pad.top + max(c.height - pad.vertical, 0'f32) / 2'f32
    else:
      case s.side
      of asrTop: s.control.top
      of asrBottom: s.control.top + s.control.height
      of asrCenter: s.control.top + s.control.height / 2'f32

  if hasAnyX:
    var stateX = newSeq[uint8](kids.len)   # 0 = unvisited, 1 = visiting, 2 = done

    proc resolveX(idx: int) =
      if stateX[idx] != 0'u8: return
      stateX[idx] = 1'u8
      let ch = kids[idx]
      if not ch.visible or ch.align != alNone:
        stateX[idx] = 2'u8
        return
      let a = ch.anchors
      let sL = ch.anchorSide(akLeft)
      let sR = ch.anchorSide(akRight)
      let useL = akLeft in a and sL.control != nil
      let useR = akRight in a and sR.control != nil
      if not useL and not useR:
        stateX[idx] = 2'u8
        return

      for pair in [(useL, sL.control), (useR, sR.control)]:
        if pair[0] and pair[1] != Control(c):
          let ti = indexOf(pair[1])
          if ti >= 0 and stateX[ti] == 0'u8:
            resolveX(ti)

      var l = ch.left
      var w = ch.width
      let k = ch.constraints
      if useL and useR:
        l = targetX(sL) + sL.space
        let rEdge = targetX(sR) - sR.space
        if not ch.autoSize:
          w = k.clampWidth(max(0'f32, rEdge - l))
      elif useL:
        if sL.side == asrCenter: l = targetX(sL) - w / 2'f32 + sL.space
        else: l = targetX(sL) + sL.space
      elif useR:
        if sR.side == asrCenter: l = targetX(sR) - w / 2'f32 - sR.space
        else: l = targetX(sR) - w - sR.space

      ch.place(l, ch.top, w, ch.height)
      stateX[idx] = 2'u8

    for i in 0 ..< kids.len:
      if stateX[i] == 0'u8: resolveX(i)

  if hasAnyY:
    var stateY = newSeq[uint8](kids.len)   # 0 = unvisited, 1 = visiting, 2 = done

    proc resolveY(idx: int) =
      if stateY[idx] != 0'u8: return
      stateY[idx] = 1'u8
      let ch = kids[idx]
      if not ch.visible or ch.align != alNone:
        stateY[idx] = 2'u8
        return
      let a = ch.anchors
      let sT = ch.anchorSide(akTop)
      let sB = ch.anchorSide(akBottom)
      let useT = akTop in a and sT.control != nil
      let useB = akBottom in a and sB.control != nil
      if not useT and not useB:
        stateY[idx] = 2'u8
        return

      for pair in [(useT, sT.control), (useB, sB.control)]:
        if pair[0] and pair[1] != Control(c):
          let ti = indexOf(pair[1])
          if ti >= 0 and stateY[ti] == 0'u8:
            resolveY(ti)

      var t = ch.top
      var h = ch.height
      let k = ch.constraints
      if useT and useB:
        t = targetY(sT) + sT.space
        let bEdge = targetY(sB) - sB.space
        if not ch.autoSize:
          h = k.clampHeight(max(0'f32, bEdge - t))
      elif useT:
        if sT.side == asrCenter: t = targetY(sT) - h / 2'f32 + sT.space
        else: t = targetY(sT) + sT.space
      elif useB:
        if sB.side == asrCenter: t = targetY(sB) - h / 2'f32 - sB.space
        else: t = targetY(sB) - h - sB.space

      ch.place(ch.left, t, ch.width, h)
      stateY[idx] = 2'u8

    for i in 0 ..< kids.len:
      if stateY[i] == 0'u8: resolveY(i)

proc needsPass(cc: Container): bool =
  cc.needsLayout or cc.childNeedsLayout or not cc.layoutInitialized or
    cc.width != cc.lastLayoutSize.w or cc.height != cc.lastLayoutSize.h

proc layout*(c: Container) =
  ## Aligns the children of `c` (see the module docs), then recurses into child
  ## containers that need it. Clears `needsLayout`/`childNeedsLayout` (a child
  ## that was flagged while this pass ran keeps `childNeedsLayout` set when the
  ## bounded re-run could not settle it). If a child raises, `layouting` is
  ## reset and the flags stay set, so the next layout retries.
  if c.layouting: return
  c.beforeLayout()
  c.layouting = true
  # Consume the old request before taking the snapshot. A resize handler can
  # change the tree and request another pass while we place these children.
  c.needsLayout = false
  try:
    if not c.designSet:            # never explicitly sized: first layout is the design
      c.designSize = sizeF(c.width, c.height)
      c.designSet = true
    let kids = c.children          # copy: handlers may touch the tree
    let pad = c.padding
    var r = rectF(pad.left, pad.top, max(c.width - pad.horizontal, 0),
                  max(c.height - pad.vertical, 0))

    # autoSize first (sizes only; positions come from the passes below). Also
    # for the children of a layout owner (FlowPanel, GridPanel).
    for ch in kids:
      if not ch.visible or not ch.autoSize: continue
      let ps = ch.preferredSize()
      case ch.align
      of alNone, alCustom:
        ch.place(ch.left, ch.top, ps.w, ps.h)
        ch.designRect.w = ch.width
        ch.designRect.h = ch.height
      of alTop, alBottom: ch.place(ch.left, ch.top, ch.width, ps.h)
      of alLeft, alRight: ch.place(ch.left, ch.top, ps.w, ch.height)
      of alClient: discard

    let owned = c.arrangeChildren(r)   # layout owner: skips the align passes

    for pass in [alTop, alBottom, alLeft, alRight]:
      for ch in kids:
        if owned: break
        if not ch.visible or ch.align != pass: continue
        let m = ch.margins
        let k = ch.constraints
        case pass
        of alTop:
          ch.place(r.x + m.left, r.y + m.top, max(r.w - m.horizontal, 0),
                   k.clampHeight(snap(ch.height)))
          let used = ch.top + ch.height + m.bottom - r.y
          r.y += used
          r.h = max(r.h - used, 0)
        of alBottom:
          let h = k.clampHeight(snap(ch.height))
          ch.place(r.x + m.left, r.bottom - m.bottom - h,
                   max(r.w - m.horizontal, 0), h)
          r.h = max(ch.top - m.top - r.y, 0)
        of alLeft:
          ch.place(r.x + m.left, r.y + m.top, k.clampWidth(snap(ch.width)),
                   max(r.h - m.vertical, 0))
          let used = ch.left + ch.width + m.right - r.x
          r.x += used
          r.w = max(r.w - used, 0)
        of alRight:
          let w = k.clampWidth(snap(ch.width))
          ch.place(r.right - m.right - w, r.y + m.top, w,
                   max(r.h - m.vertical, 0))
          r.w = max(ch.left - m.left - r.x, 0)
        else: discard

    for ch in kids:
      if owned: break
      if not ch.visible: continue
      let m = ch.margins
      case ch.align
      of alClient:
        ch.place(r.x + m.left, r.y + m.top, max(r.w - m.horizontal, 0),
                 max(r.h - m.vertical, 0))
      of alNone:
        let a = ch.anchors
        let doX = not ch.hasHorizontalAnchorSides and (a * {akLeft, akRight} != {akLeft})
        let doY = not ch.hasVerticalAnchorSides and (a * {akTop, akBottom} != {akTop})
        if doX or doY:
          let base = if ch.designBaseSet: ch.designBase else: c.designSize
          ch.applyAnchors(base, c.width, c.height, doX = doX, doY = doY)
      of alCustom:
        c.customAlign(ch, r)
      else: discard

    if not owned:
      c.resolveAnchorSides(kids, pad)

    c.lastLayoutSize = sizeF(c.width, c.height)
    c.layoutInitialized = true

    # Child containers. A child (or one of its descendants) can be flagged while
    # this pass runs, after it was visited: go over the children again, a
    # bounded number of times, so the flag is not lost.
    var stillFlagged = false
    for round in 0 ..< 4:
      var did = false
      for ch in kids:
        if not ch.visible or not (ch of Container): continue
        let cc = Container(ch)
        if cc.needsPass:
          layout(cc)
          did = true
      if not did: break
      stillFlagged = round == 3
    c.childNeedsLayout = false
    if stillFlagged:
      for ch in kids:
        if ch.visible and ch of Container and
           (Container(ch).needsLayout or Container(ch).childNeedsLayout):
          c.childNeedsLayout = true     # the next frame runs the leftover pass
  except:
    c.needsLayout = true
    raise
  finally:
    c.layouting = false
  c.afterLayout()                  # what moved was invalidated by `setBounds`

proc layoutIfNeeded*(c: Container) =
  ## `layout(c)` only when `c` or a descendant is flagged. The form calls this
  ## before painting (after the host's `requestLayout`).
  if c.layouting: return
  for round in 0 ..< 4:
    if not (c.needsLayout or c.childNeedsLayout): break
    layout(c)
    if not c.needsLayout: break  # layout already retries flagged descendants
