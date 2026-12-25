## `RangeSlider`: a slider with two thumbs for an integer range
## (`min <= lowValue <= highValue <= max`) with an optional minimum gap
## (`minGap >= 0`).
##
## Mouse: dragging either thumb moves that bound (the pointer is captured);
## dragging the filled section between the thumbs moves the whole range while
## keeping its span; clicking outside the thumbs moves the nearer thumb by
## `pageSize` towards the pointer. When both thumbs overlap, the drag direction
## chooses which thumb moves.
##
## Keys (focused): Space switches `activeThumb`; Left/Up -line, Right/Down
## +line, PageUp/PageDown +-page, Home/End move the active thumb. Ctrl+Tab is
## left to the form. `onChange` fires once per change of either value;
## `setRange` changes both with a single event.

import std/strutils
import ./[common, rangevalue]

type
  ActiveThumb* = enum
    atLow, atHigh

  DragMode = enum
    dmNone, dmLow, dmHigh, dmRange, dmDecide

  RangeSlider* = ref object of Control
    fMin, fMax: int
    fLow, fHigh: int
    fMinGap: int
    fFreq, fLine, fPage: int
    fOrient: Orientation
    fActive: ActiveThumb
    fDragMode: DragMode
    fHotLow, fHotHigh, fHotRange: bool
    fGrab: float32        # pointer offset inside thumb / range along axis
    fGrabAxis: float32    # initial pointer axis when deciding overlapping thumb
    fDragSpan: uint64     # preserved span while dragging the filled range
    onChange*: NotifyEvent

const
  ThumbSize = 16'f32
  MinTickGap = 4'f32      ## ticks closer than this (px) are thinned out
  GrooveThick = 4'f32

# ------------------------------------------------------- overflow-safe math

func spanU64(lo, hi: int): uint64 =
  ## Exact distance `hi - lo` for any `lo <= hi`, including `low(int)..high(int)`.
  if hi <= lo: 0'u64
  else: cast[uint64](hi) - cast[uint64](lo)

func addOffset(lo: int, offset: uint64): int =
  cast[int](cast[uint64](lo) + offset)

func subOffset(hi: int, offset: uint64): int =
  cast[int](cast[uint64](hi) - offset)

func satAdd(pos, delta, lo, hi: int): int =
  if delta >= 0:
    let room = spanU64(pos, hi)
    let d = cast[uint64](delta)
    if d >= room: hi else: addOffset(pos, d)
  else:
    let room = spanU64(lo, pos)
    let d = 0'u64 - cast[uint64](delta)
    if d >= room: lo else: subOffset(pos, d)

func effectiveGap(lo, hi, minGap: int): uint64 =
  let total = spanU64(lo, hi)
  let g = if minGap > 0: uint64(minGap) else: 0'u64
  if g < total: g else: total

proc enforceGap(lo, hi: var int, minB, maxB, minGap: int) =
  ## Ensures `minB <= lo <= hi <= maxB` and keeps `minGap` as far as the range
  ## allows, moving the values as little as possible.
  lo = clamp(lo, minB, maxB)
  hi = clamp(hi, minB, maxB)
  if lo > hi:
    let tmp = lo
    lo = hi
    hi = tmp
  let gap = effectiveGap(minB, maxB, minGap)
  let cur = spanU64(lo, hi)
  if cur >= gap: return
  let need = gap - cur
  let roomHi = spanU64(hi, maxB)
  let pushHi = if need < roomHi: need else: roomHi
  hi = addOffset(hi, pushHi)
  let pullLo = need - pushHi
  lo = subOffset(lo, pullLo)

# ------------------------------------------------------------------ getters

func min*(r: RangeSlider): int = r.fMin
func max*(r: RangeSlider): int = r.fMax
func lowValue*(r: RangeSlider): int = r.fLow
func highValue*(r: RangeSlider): int = r.fHigh
func minGap*(r: RangeSlider): int = r.fMinGap
func frequency*(r: RangeSlider): int = r.fFreq
func lineSize*(r: RangeSlider): int = r.fLine
func pageSize*(r: RangeSlider): int = r.fPage
func orientation*(r: RangeSlider): Orientation = r.fOrient
func activeThumb*(r: RangeSlider): ActiveThumb = r.fActive
func isDragging*(r: RangeSlider): bool = r.fDragMode != dmNone

proc changed(r: RangeSlider) =
  r.invalidate()
  r.notifyValue()
  let h = r.onChange        # copy: the handler may clear or replace itself
  if h != nil: h(r)

# ------------------------------------------------------------------ setters

proc setRange*(r: RangeSlider, lo, hi: int) =
  ## Sets both `lowValue` and `highValue`, clamping and keeping `minGap`, and
  ## firing `onChange` once if either value changed.
  var nLo = lo
  var nHi = hi
  enforceGap(nLo, nHi, r.fMin, r.fMax, r.fMinGap)
  if nLo == r.fLow and nHi == r.fHigh: return
  r.fLow = nLo
  r.fHigh = nHi
  r.changed()

proc `lowValue=`*(r: RangeSlider, v: int) =
  var nLo = clamp(v, r.fMin, r.fMax)
  var nHi = r.fHigh
  let gap = effectiveGap(r.fMin, r.fMax, r.fMinGap)
  if nLo > nHi or spanU64(nLo, nHi) < gap:
    if spanU64(nLo, r.fMax) >= gap:
      nHi = addOffset(nLo, gap)
    else:
      nHi = r.fMax
      nLo = subOffset(r.fMax, gap)
  if nLo == r.fLow and nHi == r.fHigh: return
  r.fLow = nLo
  r.fHigh = nHi
  r.changed()

proc `highValue=`*(r: RangeSlider, v: int) =
  var nLo = r.fLow
  var nHi = clamp(v, r.fMin, r.fMax)
  let gap = effectiveGap(r.fMin, r.fMax, r.fMinGap)
  if nLo > nHi or spanU64(nLo, nHi) < gap:
    if spanU64(r.fMin, nHi) >= gap:
      nLo = subOffset(nHi, gap)
    else:
      nLo = r.fMin
      nHi = addOffset(r.fMin, gap)
  if nLo == r.fLow and nHi == r.fHigh: return
  r.fLow = nLo
  r.fHigh = nHi
  r.changed()

proc `min=`*(r: RangeSlider, v: int) =
  if v == r.fMin: return
  r.fMin = v
  if r.fMax < v: r.fMax = v
  var nLo = r.fLow
  var nHi = r.fHigh
  enforceGap(nLo, nHi, r.fMin, r.fMax, r.fMinGap)
  let moved = nLo != r.fLow or nHi != r.fHigh
  r.fLow = nLo
  r.fHigh = nHi
  r.invalidate()
  if moved: r.changed()

proc `max=`*(r: RangeSlider, v: int) =
  if v == r.fMax: return
  r.fMax = v
  if r.fMin > v: r.fMin = v
  var nLo = r.fLow
  var nHi = r.fHigh
  enforceGap(nLo, nHi, r.fMin, r.fMax, r.fMinGap)
  let moved = nLo != r.fLow or nHi != r.fHigh
  r.fLow = nLo
  r.fHigh = nHi
  r.invalidate()
  if moved: r.changed()

proc `minGap=`*(r: RangeSlider, v: int) =
  let g = system.max(v, 0)
  if g == r.fMinGap: return
  r.fMinGap = g
  var nLo = r.fLow
  var nHi = r.fHigh
  enforceGap(nLo, nHi, r.fMin, r.fMax, r.fMinGap)
  let moved = nLo != r.fLow or nHi != r.fHigh
  r.fLow = nLo
  r.fHigh = nHi
  r.invalidate()
  if moved: r.changed()

proc `frequency=`*(r: RangeSlider, v: int) =
  r.fFreq = system.max(v, 0)
  r.invalidate()

proc `lineSize=`*(r: RangeSlider, v: int) =
  r.fLine = system.max(v, 1)

proc `pageSize=`*(r: RangeSlider, v: int) =
  r.fPage = system.max(v, 1)

proc `orientation=`*(r: RangeSlider, v: Orientation) =
  if v == r.fOrient: return
  r.fOrient = v
  if (v == orVertical) != (r.height > r.width):
    r.setBounds(r.left, r.top, r.height, r.width)
  r.invalidate()

proc `activeThumb=`*(r: RangeSlider, v: ActiveThumb) =
  if v == r.fActive: return
  r.fActive = v
  r.invalidate()

method hasValue*(r: RangeSlider): bool = true
method valueText*(r: RangeSlider): string = $r.fLow & ".." & $r.fHigh
method setValueText*(r: RangeSlider, s: string): bool =
  let sep = s.find("..")
  if sep <= 0 or sep + 2 >= s.len: return false
  let aStr = s[0 ..< sep]
  let bStr = s[sep + 2 .. ^1]
  var lo, hi = 0
  if not aStr.parseWhole(lo) or not bStr.parseWhole(hi):
    return false
  r.setRange(lo, hi)
  true

# ---------------------------------------------------------------- geometry

func horiz(r: RangeSlider): bool = r.fOrient == orHorizontal
func axisLen(r: RangeSlider): float32 = (if r.horiz: r.width else: r.height)

func travel(r: RangeSlider): float32 =
  system.max(r.axisLen - ThumbSize, 1'f32)

func posToAxis*(r: RangeSlider, pos: int): float32 =
  let span = spanU64(r.fMin, r.fMax)
  let f = if span == 0'u64: 0'f64
          else: float64(spanU64(r.fMin, clamp(pos, r.fMin, r.fMax))) / float64(span)
  ThumbSize / 2 + float32(f * float64(r.travel))

func axisToPos(r: RangeSlider, a: float32): int =
  let span = spanU64(r.fMin, r.fMax)
  if span == 0'u64: return r.fMin
  let f = clamp((float64(a) - float64(ThumbSize / 2)) / float64(r.travel), 0'f64, 1'f64)
  if f >= 1'f64: return r.fMax
  let prod = f * float64(span)
  # Avoid float64 -> uint64 overflow when span is near high(uint64).
  if prod >= 18446744073709550592.0 or prod >= float64(span): return r.fMax
  let off = uint64(round(prod))
  if off >= span: r.fMax else: addOffset(r.fMin, off)

func lineCoord(r: RangeSlider): float32 =
  if r.horiz: (if r.fFreq > 0: r.height * 0.4 else: r.height / 2)
  else: (if r.fFreq > 0: r.width * 0.4 else: r.width / 2)

func thumbRectAt(r: RangeSlider, pos: int): RectF =
  let a = r.posToAxis(pos)
  let l = r.lineCoord
  if r.horiz: rectF(a - ThumbSize / 2, l - ThumbSize / 2, ThumbSize, ThumbSize)
  else: rectF(l - ThumbSize / 2, a - ThumbSize / 2, ThumbSize, ThumbSize)

func lowThumbRect*(r: RangeSlider): RectF = r.thumbRectAt(r.fLow)
func highThumbRect*(r: RangeSlider): RectF = r.thumbRectAt(r.fHigh)

func axisOf(r: RangeSlider, x, y: float32): float32 = (if r.horiz: x else: y)

proc moveThumb(r: RangeSlider, t: ActiveThumb, v: int) =
  ## The user moves one thumb: it stops at the other one instead of pushing it.
  let gap = effectiveGap(r.fMin, r.fMax, r.fMinGap)
  if t == atLow: r.lowValue = min(v, subOffset(r.fHigh, gap))
  else: r.highValue = max(v, addOffset(r.fLow, gap))

proc moveActiveBy(r: RangeSlider, delta: int) =
  let cur = if r.fActive == atLow: r.fLow else: r.fHigh
  r.moveThumb(r.fActive, satAdd(cur, delta, r.fMin, r.fMax))

proc updateHot(r: RangeSlider, x, y: float32) =
  let p = pointF(x, y)
  let loHit = r.lowThumbRect.contains(p)
  let hiHit = r.highThumbRect.contains(p)
  let a = r.axisOf(x, y)
  let loA = r.posToAxis(r.fLow)
  let hiA = r.posToAxis(r.fHigh)
  let rngHit = not loHit and not hiHit and a > loA and a < hiA
  if loHit != r.fHotLow or hiHit != r.fHotHigh or rngHit != r.fHotRange:
    r.fHotLow = loHit
    r.fHotHigh = hiHit
    r.fHotRange = rngHit
    r.invalidate()

# ---------------------------------------------------------------- behaviour

method canFocus*(r: RangeSlider): bool = r.isVisible and r.isEnabled

method enabledChanged*(r: RangeSlider) =
  if not r.isEnabled and r.fDragMode != dmNone:
    r.fDragMode = dmNone
    r.fHotLow = false
    r.fHotHigh = false
    r.fHotRange = false
    r.invalidate()
  procCall enabledChanged(Control(r))

method doMouseLeave*(r: RangeSlider) =
  if r.fHotLow or r.fHotHigh or r.fHotRange:
    r.fHotLow = false
    r.fHotHigh = false
    r.fHotRange = false
    r.invalidate()
  procCall doMouseLeave(Control(r))

method doMouseDown*(r: RangeSlider, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and r.isEnabled:
    let p = pointF(x, y)
    let a = r.axisOf(x, y)
    let loR = r.lowThumbRect
    let hiR = r.highThumbRect
    let loHit = loR.contains(p)
    let hiHit = hiR.contains(p)
    let loA = r.posToAxis(r.fLow)
    let hiA = r.posToAxis(r.fHigh)
    if r.fLow == r.fHigh and (loHit or hiHit):
      r.fDragMode = dmDecide
      r.fGrabAxis = a
      r.fGrab = a - loA
    elif loHit and hiHit:
      let dLo = abs(a - loA)
      let dHi = abs(a - hiA)
      if dLo < dHi or (dLo == dHi and r.fActive == atLow):
        r.fActive = atLow
        r.fDragMode = dmLow
        r.fGrab = a - loA
      else:
        r.fActive = atHigh
        r.fDragMode = dmHigh
        r.fGrab = a - hiA
    elif loHit:
      r.fActive = atLow
      r.fDragMode = dmLow
      r.fGrab = a - loA
    elif hiHit:
      r.fActive = atHigh
      r.fDragMode = dmHigh
      r.fGrab = a - hiA
    elif a > loA and a < hiA:
      r.fDragMode = dmRange
      r.fDragSpan = spanU64(r.fLow, r.fHigh)
      r.fGrab = a - loA
    elif a <= loA:
      r.fActive = atLow
      r.moveActiveBy(-r.fPage)
    else:
      r.fActive = atHigh
      r.moveActiveBy(r.fPage)
    r.invalidate()
  procCall doMouseDown(Control(r), button, shift, x, y)

method doMouseMove*(r: RangeSlider, shift: ShiftState, x, y: float32) =
  if r.fDragMode != dmNone:
    if ssLeft notin shift or not r.isEnabled:
      r.fDragMode = dmNone
      r.invalidate()
    else:
      let a = r.axisOf(x, y)
      if r.fDragMode == dmDecide:
        if a < r.fGrabAxis:
          r.fDragMode = dmLow
          r.fActive = atLow
        elif a > r.fGrabAxis:
          r.fDragMode = dmHigh
          r.fActive = atHigh
        else:
          procCall doMouseMove(Control(r), shift, x, y)
          return
      case r.fDragMode
      of dmLow:
        r.moveThumb(atLow, r.axisToPos(a - r.fGrab))
      of dmHigh:
        r.moveThumb(atHigh, r.axisToPos(a - r.fGrab))
      of dmRange:
        # a handler may have made the range smaller than the span
        let span = min(r.fDragSpan, spanU64(r.fMin, r.fMax))
        let maxLo = subOffset(r.fMax, span)
        let nLo = clamp(r.axisToPos(a - r.fGrab), r.fMin, maxLo)
        let nHi = addOffset(nLo, span)
        r.setRange(nLo, nHi)
      of dmNone, dmDecide:
        discard
  else:
    r.updateHot(x, y)
  procCall doMouseMove(Control(r), shift, x, y)

method doMouseUp*(r: RangeSlider, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft and r.fDragMode != dmNone:
    r.fDragMode = dmNone
    r.updateHot(x, y)
    r.invalidate()
  procCall doMouseUp(Control(r), button, shift, x, y)

method doKeyDown*(r: RangeSlider, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(r), key, shift)
  if key == Key(0) or shift * {ssCtrl, ssAlt, ssSuper} != {}: return
  var handled = true
  if key == keySpace:
    r.fActive = if r.fActive == atLow: atHigh else: atLow
    r.invalidate()
  elif key == keyLeft or key == keyUp:
    r.moveActiveBy(-r.fLine)
  elif key == keyRight or key == keyDown:
    r.moveActiveBy(r.fLine)
  elif key == keyPageUp:
    r.moveActiveBy(-r.fPage)
  elif key == keyPageDown:
    r.moveActiveBy(r.fPage)
  elif key == keyHome:
    r.moveThumb(r.fActive, r.fMin)
  elif key == keyEnd:
    r.moveThumb(r.fActive, r.fMax)
  else:
    handled = false
  if handled: key = Key(0)

method doMouseWheel*(r: RangeSlider, shift: ShiftState, dx, dy: float32,
                    handled: var bool) =
  if not handled and dy != 0 and r.focused and r.isEnabled:
    let n = system.max(int(abs(dy)), 1)
    let dir = if dy > 0: 1 else: -1
    for _ in 0 ..< n:
      r.moveActiveBy(dir * r.fLine)
    handled = true
  procCall doMouseWheel(Control(r), shift, dx, dy, handled)

method doExit*(r: RangeSlider) =
  r.fDragMode = dmNone
  r.invalidate()
  procCall doExit(Control(r))

method captureLost*(r: RangeSlider) =
  if r.fDragMode != dmNone:
    r.fDragMode = dmNone
    r.invalidate()
  procCall captureLost(Control(r))

method preferredSize*(r: RangeSlider): SizeF =
  if r.horiz: sizeF(r.width, 32) else: sizeF(32, r.height)

# ------------------------------------------------------------------- paint

proc paintThumb(r: RangeSlider, c: Canvas, rect: RectF,
                hot, down, active: bool) =
  let th = r.theme
  let en = r.isEnabled
  let st = r.visualState(hot, down)
  let fill = if st == vsDisabled: th.surfaceAlt
             elif down: th.pressed
             elif hot: th.hover
             else: th.surface
  c.fillEllipse(rect, fill)
  c.strokeEllipse(rect, if en: th.accent else: th.border, 2)
  if active and r.focused:
    c.strokeEllipse(rect.inflate(2), th.focusRing, th.focusRingWidth)

method paint*(r: RangeSlider, c: Canvas) =
  let th = r.theme
  let en = r.isEnabled
  let l = r.lineCoord
  let len = r.axisLen
  let g = GrooveThick
  let groove =
    if r.horiz: rectF(ThumbSize / 2, l - g / 2, system.max(len - ThumbSize, 0), g)
    else: rectF(l - g / 2, ThumbSize / 2, g, system.max(len - ThumbSize, 0))
  if r.ownColor: c.fillRect(r.clientRect, r.color)
  c.fillRoundRect(groove, g / 2, if r.ownColor: shade(r.color, 0.12'f32) else: th.surfaceAlt)
  c.strokeRoundRect(groove, g / 2, th.border, 1)

  # filled range between the two thumbs
  let loA = r.posToAxis(r.fLow)
  let hiA = r.posToAxis(r.fHigh)
  let part =
    if r.horiz: rectF(loA, groove.y, system.max(hiA - loA, 0), g)
    else: rectF(groove.x, loA, g, system.max(hiA - loA, 0))
  if part.w > 0 and part.h > 0:
    let col = if not en: th.textDisabled
              elif r.fDragMode == dmRange: th.pressed
              elif r.fHotRange: shade(th.accent, -0.08'f32)
              else: th.accent
    c.fillRoundRect(part, g / 2, col)

  # ticks (overflow-safe for large ranges)
  let span = spanU64(r.fMin, r.fMax)
  if r.fFreq > 0 and span > 0'u64:
    let f = uint64(r.fFreq)
    let tickCol = if en: th.borderStrong else: th.border
    let offCoord = if r.horiz: r.height * 0.4 else: r.width * 0.4
    let travelPx = system.max(len - ThumbSize, 1'f32)
    let estTicks = float64(span div f) + 1.0
    let skipF = system.max(1.0, ceil(float64(MinTickGap) * estTicks / float64(travelPx)))
    let stepF = float64(f) * skipF
    let step = if stepF >= float64(span): span else: uint64(stepF)
    var off = 0'u64
    while off <= span:
      let p = r.posToAxis(addOffset(r.fMin, off))
      if r.horiz:
        c.line(p, offCoord + ThumbSize / 2 + 3, p, offCoord + ThumbSize / 2 + 8, tickCol, 1)
      else:
        c.line(offCoord + ThumbSize / 2 + 3, p, offCoord + ThumbSize / 2 + 8, p, tickCol, 1)
      if span - off < step: break
      off += step

  # draw inactive thumb first so the active thumb (and its focus ring) stays on top
  if r.fActive == atLow:
    r.paintThumb(c, r.highThumbRect, r.fHotHigh, r.fDragMode == dmHigh, false)
    r.paintThumb(c, r.lowThumbRect, r.fHotLow, r.fDragMode == dmLow, true)
  else:
    r.paintThumb(c, r.lowThumbRect, r.fHotLow, r.fDragMode == dmLow, false)
    r.paintThumb(c, r.highThumbRect, r.fHotHigh, r.fDragMode == dmHigh, true)
  procCall paint(Control(r), c)

proc initRangeSlider*(r: RangeSlider, owner: Component = nil) =
  r.initControl(owner)
  r.fMin = 0
  r.fMax = 100
  r.fLow = 20
  r.fHigh = 80
  r.fMinGap = 0
  r.fFreq = 10
  r.fLine = 1
  r.fPage = 10
  r.fActive = atLow
  r.tabStop = true
  r.setBounds(0, 0, 150, 32)

proc newRangeSlider*(parent: Container = nil, left = 0'f32, top = 0'f32,
                     width = -1'f32, height = -1'f32): RangeSlider {.discardable.} =
  new result
  result.initRangeSlider(parent)
  result.placeControl(parent, left, top, width, height)
