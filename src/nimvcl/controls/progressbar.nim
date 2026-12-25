## `ProgressBar` (VCL TProgressBar): `min`, `max`, `position`, `step` /
## `stepIt`, horizontal or vertical, smooth rounded look.
##
## `style = pbsMarquee` shows a block sliding back and forth; it is driven by
## a Timer that only runs while the bar is showing: it is started and stopped by
## `visibilityChanged` (the bar or an ancestor hidden/shown, the bar inserted
## into or removed from a tree, the form shown/hidden), with no polling.
## `advanceMarquee` moves it one step (also what the timer calls).

import ../core/[form, timer]
import ./[common, rangevalue]

type
  ProgressStyle* = enum pbsNormal, pbsMarquee

  ProgressBar* = ref object of Control
    fRng: RangeValue
    fStep: int
    fStyle: ProgressStyle
    fOrient: Orientation
    fPhase: float32           # marquee block position 0..1 (bouncing)
    fDir: float32
    fTimer: Timer
    fShowInTaskbar: bool
    fTaskForm: Form           # the form whose taskbar button shows this bar
    onChange*: NotifyEvent

const MarqueeMs = 30

func min*(p: ProgressBar): int = p.fRng.lo
func max*(p: ProgressBar): int = p.fRng.hi
func position*(p: ProgressBar): int = p.fRng.pos
func step*(p: ProgressBar): int = p.fStep
func style*(p: ProgressBar): ProgressStyle = p.fStyle
func orientation*(p: ProgressBar): Orientation = p.fOrient
func marqueePhase*(p: ProgressBar): float32 = p.fPhase

func fraction*(p: ProgressBar): float32 =
  ## 0..1 share of the range that is filled.
  if p.fRng.hi <= p.fRng.lo: 0'f32
  else: float32(p.fRng.pos - p.fRng.lo) / float32(p.fRng.hi - p.fRng.lo)

proc syncTaskbar(p: ProgressBar) =
  ## The taskbar shows the bar while it is on screen and the task is under way:
  ## not at `min`, where it has not begun, nor at `max`, where it is done.
  let busy = p.fShowInTaskbar and p.isShowing and (p.root of Form) and
             (p.fStyle == pbsMarquee or p.fRng.pos > p.fRng.lo and p.fRng.pos < p.fRng.hi)
  let f = if busy: Form(p.root) else: nil
  if p.fTaskForm != nil and p.fTaskForm != f: p.fTaskForm.setTaskbarProgress(tsNone)
  p.fTaskForm = f
  if f != nil:
    if p.fStyle == pbsMarquee: f.setTaskbarProgress(tsIndeterminate)
    else: f.setTaskbarProgress(tsNormal, p.fraction)

func showInTaskbar*(p: ProgressBar): bool = p.fShowInTaskbar
proc `showInTaskbar=`*(p: ProgressBar, v: bool) =
  ## The form's taskbar button shows the bar too, see `Form.setTaskbarProgress`.
  if v == p.fShowInTaskbar: return
  p.fShowInTaskbar = v
  p.syncTaskbar()

proc moved(p: ProgressBar) =
  p.invalidate()
  p.syncTaskbar()
  if p.onChange != nil: p.onChange(p)

proc `position=`*(p: ProgressBar, v: int) =
  if p.fRng.setPos(v): p.moved()

proc `min=`*(p: ProgressBar, v: int) =
  let m = p.fRng.setMin(v)     # clamps into the new range; onChange when it moved
  p.invalidate()
  if m: p.moved() else: p.syncTaskbar()

proc `max=`*(p: ProgressBar, v: int) =
  let m = p.fRng.setMax(v)
  p.invalidate()
  if m: p.moved() else: p.syncTaskbar()

proc `step=`*(p: ProgressBar, v: int) = p.fStep = v

proc stepIt*(p: ProgressBar) =
  ## Advances `position` by `step` (clamped).
  p.position = p.fRng.pos + p.fStep

proc stepBy*(p: ProgressBar, delta: int) = p.position = p.fRng.pos + delta

proc advanceMarquee*(p: ProgressBar, delta = 0.02'f32) =
  p.fPhase += p.fDir * delta
  if p.fPhase >= 1: p.fPhase = 1; p.fDir = -1
  elif p.fPhase <= 0: p.fPhase = 0; p.fDir = 1
  p.invalidate()

proc runsMarquee*(p: ProgressBar): bool =
  ## Whether the animation timer is currently running.
  p.fTimer != nil and p.fTimer.enabled

proc syncTimer(p: ProgressBar) =
  ## The timer runs while the style is marquee and the bar is showing.
  if p.fStyle == pbsMarquee and p.isShowing:
    if p.fTimer == nil:
      p.fTimer = newTimer(nil, MarqueeMs)
      p.fTimer.onTimer = proc(t: Timer) = p.advanceMarquee()
    p.fTimer.enabled = true
  elif p.fTimer != nil:
    p.fTimer.enabled = false

method visibilityChanged*(p: ProgressBar) =
  p.syncTimer()
  p.syncTaskbar()
  procCall visibilityChanged(Control(p))

method releaseResources*(p: ProgressBar) =
  if p.fTaskForm != nil:
    p.fTaskForm.setTaskbarProgress(tsNone)
    p.fTaskForm = nil
  if p.fTimer != nil:
    p.fTimer.free()
    p.fTimer = nil
  procCall releaseResources(Control(p))

proc `style=`*(p: ProgressBar, v: ProgressStyle) =
  if v == p.fStyle: return
  p.fStyle = v
  p.syncTimer()
  p.syncTaskbar()
  p.invalidate()

proc `orientation=`*(p: ProgressBar, v: Orientation) =
  if v == p.fOrient: return
  p.fOrient = v
  if (v == orVertical) != (p.height > p.width):
    p.setBounds(p.left, p.top, p.height, p.width)
  p.invalidate()

method paint*(p: ProgressBar, c: Canvas) =
  let t = p.theme
  let r = p.clientRect
  let horiz = p.fOrient == orHorizontal
  let thick = if horiz: r.h else: r.w
  let rad = min(thick / 2, t.radius + 2)
  let en = p.isEnabled
  c.fillRoundRect(r, rad, if p.ownColor: p.color else: t.surfaceAlt)   # the track
  c.strokeRoundRect(r, rad, t.border, t.borderWidth)
  let inner = r.inflate(-t.borderWidth - 1)
  let fill = if en: t.accent else: t.textDisabled
  let len = if horiz: inner.w else: inner.h
  var a, b: float32       # filled span along the main axis, from the start
  if p.fStyle == pbsMarquee:
    let bw = len * 0.3
    a = (len - bw) * p.fPhase
    b = a + bw
  else:
    a = 0
    b = len * p.fraction
  if b - a >= 1:
    let seg =
      if horiz: rectF(inner.x + a, inner.y, b - a, inner.h)
      else: rectF(inner.x, inner.bottom - b, inner.w, b - a)   # grows upwards
    c.fillRoundRect(seg, system.max(rad - 1, 0), fill)
  procCall paint(Control(p), c)

proc initProgressBar*(p: ProgressBar, owner: Component = nil) =
  p.initControl(owner)
  p.fRng.lo = 0
  p.fRng.hi = 100
  p.fStep = 10
  p.fDir = 1
  p.setBounds(0, 0, 150, 18)

proc newProgressBar*(parent: Container = nil, left = 0'f32, top = 0'f32,
                     width = -1'f32, height = -1'f32): ProgressBar {.discardable.} =
  new result
  result.initProgressBar(parent)
  result.placeControl(parent, left, top, width, height)
