## `BusyIndicator` and `Toast`: lightweight activity and status notification
## feedback controls.

import std/[math, monotimes, times]
import ../core/timer
import ./common

# -------------------------------------------------------------- BusyIndicator

const BusyStepMs = 100

type
  BusyIndicator* = ref object of Control
    fActive: bool
    fPhase: int
    fTimer: Timer
    fDesignMode: bool

func active*(b: BusyIndicator): bool = b.fActive
func phase*(b: BusyIndicator): int = b.fPhase

func isAnimating*(b: BusyIndicator): bool =
  ## Whether the animation timer is currently running.
  b.fTimer != nil and b.fTimer.enabled

proc step*(b: BusyIndicator) =
  ## Advances the active dot by one position (0..7) and repaints the indicator.
  if not b.fActive: return
  b.fPhase = (b.fPhase + 1) mod 8
  b.invalidate()

proc syncTimer(b: BusyIndicator) =
  ## Run the step timer only while active, showing and outside design mode.
  if b.fActive and not b.fDesignMode and b.isShowing:
    if b.fTimer == nil:
      b.fTimer = newTimer(nil, BusyStepMs)
      b.fTimer.onTimer = proc(t: Timer) =
        if not b.fActive or b.fDesignMode or not b.isShowing:
          t.enabled = false
          return
        b.step()
    b.fTimer.enabled = true
  elif b.fTimer != nil:
    b.fTimer.enabled = false

method prepareForDesign*(b: BusyIndicator) =
  ## Keep the indicator still while it is shown in a form designer.
  b.fDesignMode = true
  if b.fTimer != nil: b.fTimer.enabled = false

proc `active=`*(b: BusyIndicator, v: bool) =
  if v == b.fActive: return
  b.fActive = v
  b.syncTimer()
  b.invalidate()

method visibilityChanged*(b: BusyIndicator) =
  b.syncTimer()
  procCall visibilityChanged(Control(b))

method releaseResources*(b: BusyIndicator) =
  if b.fTimer != nil:
    b.fTimer.free()
    b.fTimer = nil
  procCall releaseResources(Control(b))

method paint*(b: BusyIndicator, canvas: Canvas) =
  let th = b.theme
  let r = b.clientRect
  let radius = min(r.w, r.h) * 0.35'f32
  let cx = r.x + min(r.w, r.h) / 2'f32
  let cy = r.y + r.h / 2'f32
  for i in 0 ..< 8:
    let ang = float32(i) * (PI.float32 * 2'f32 / 8'f32)
    let dx = cx + cos(ang) * radius
    let dy = cy + sin(ang) * radius
    let activeDot = b.fActive and (i == b.fPhase)
    let dotR = if activeDot: 3.5'f32 else: 2.2'f32
    let col = if activeDot: th.accent else: th.borderStrong
    canvas.fillEllipse(rectF(dx - dotR, dy - dotR, dotR * 2, dotR * 2), col)
  if b.caption.len > 0:
    let x = min(r.w, r.h) + 6'f32
    canvas.textRect(b.caption, b.effectiveFont, rectF(x, 0, max(r.w - x, 0), r.h), th.text,
                    taLeft, vaCenter)
  procCall paint(Control(b), canvas)

proc initBusyIndicator*(b: BusyIndicator, owner: Component = nil) =
  b.initControl(owner)
  b.fActive = false

proc newBusyIndicator*(parent: Container = nil, caption = "", active = false,
                       left = 0'f32, top = 0'f32, width = 120'f32, height = 28'f32): BusyIndicator {.discardable.} =
  new result
  result.initBusyIndicator(parent)
  result.caption = caption
  result.fActive = active
  result.placeControl(parent, left, top, width, height)

# ---------------------------------------------------------------------- Toast

type
  ToastKind* = enum tkInfo, tkSuccess, tkWarning, tkError

  Toast* = ref object of Control
    fKind: ToastKind
    fMessage: string
    fDismissible: bool
    fDuration: int
    fRemaining: int
    fStartedAt: MonoTime
    fHovered: bool
    fDesignMode: bool
    fTimer: Timer
    onDismiss*: NotifyEvent

func kind*(t: Toast): ToastKind = t.fKind
proc `kind=`*(t: Toast, v: ToastKind) =
  if v == t.fKind: return
  t.fKind = v
  t.invalidate()

func duration*(t: Toast): int = t.fDuration
  ## Auto-dismiss delay in milliseconds (0: stays until dismissed).

func isCountdownRunning*(t: Toast): bool =
  ## Whether the auto-dismiss countdown timer is currently running.
  t.fTimer != nil and t.fTimer.enabled

proc stopTimer(t: Toast) =
  if t.fTimer != nil: t.fTimer.enabled = false

proc dismiss*(t: Toast)

proc startCountdown(t: Toast, ms: int) =
  if ms <= 0 or t.fDesignMode or not t.isShowing or t.fHovered:
    t.stopTimer()
    return
  let delay = max(ms, 1)
  if t.fTimer == nil:
    t.fTimer = newTimer(nil, delay)
    t.fTimer.onTimer = proc(s: Timer) =
      s.enabled = false
      if t.fDesignMode or not t.isShowing: return
      t.dismiss()
  t.fTimer.enabled = false
  t.fTimer.interval = delay
  t.fRemaining = delay
  t.fStartedAt = getMonoTime()
  t.fTimer.enabled = true

proc restartCountdown(t: Toast) =
  if t.fDuration > 0 and t.isShowing and not t.fDesignMode:
    t.fRemaining = t.fDuration
    if not t.fHovered:
      t.startCountdown(t.fDuration)
    else:
      t.stopTimer()
  else:
    t.fRemaining = 0
    t.stopTimer()

method prepareForDesign*(t: Toast) =
  ## Keep the toast from auto-dismissing while it is in a form designer.
  t.fDesignMode = true
  t.stopTimer()

func message*(t: Toast): string = t.fMessage
proc `message=`*(t: Toast, v: string) =
  if v == t.fMessage: return
  t.fMessage = v
  if t.visible: t.restartCountdown()
  t.invalidate()

proc `duration=`*(t: Toast, v: int) =
  let nv = max(v, 0)
  if nv == t.fDuration: return
  t.fDuration = nv
  if t.visible: t.restartCountdown()

func dismissible*(t: Toast): bool = t.fDismissible
proc `dismissible=`*(t: Toast, v: bool) =
  if v == t.fDismissible: return
  t.fDismissible = v
  t.invalidate()

proc show*(t: Toast, msg: string, kind = tkInfo) =
  let wasVisible = t.visible
  t.fMessage = msg
  t.fKind = kind
  if not wasVisible:
    t.visible = true
  if wasVisible or not t.isCountdownRunning:
    t.restartCountdown()
  t.invalidate()

proc dismiss*(t: Toast) =
  if not t.visible: return
  t.stopTimer()
  t.fRemaining = 0
  t.visible = false
  if t.onDismiss != nil: t.onDismiss(t)

method visibilityChanged*(t: Toast) =
  if t.isShowing and t.fDuration > 0 and not t.fDesignMode:
    t.restartCountdown()
  else:
    t.stopTimer()
    t.fRemaining = 0
    t.fHovered = false          # hidden under the mouse: no leave event comes
  procCall visibilityChanged(Control(t))

method releaseResources*(t: Toast) =
  if t.fTimer != nil:
    t.fTimer.free()
    t.fTimer = nil
  procCall releaseResources(Control(t))

method doMouseEnter*(t: Toast) =
  t.fHovered = true
  if t.fTimer != nil and t.fTimer.enabled:
    let elapsed = int((getMonoTime() - t.fStartedAt).inMilliseconds)
    t.fRemaining = max(t.fRemaining - max(elapsed, 0), 1)
    t.stopTimer()
  procCall doMouseEnter(Control(t))

method doMouseLeave*(t: Toast) =
  t.fHovered = false
  if t.fDuration > 0 and t.isShowing and not t.fDesignMode:
    let leftMs = if t.fRemaining > 0: t.fRemaining else: t.fDuration
    t.startCountdown(leftMs)
  procCall doMouseLeave(Control(t))

func closeRect*(t: Toast): RectF =
  ## The area of the "x"; empty when the toast is not `dismissible`.
  if t.fDismissible: rectF(max(t.width - 24, 0), 0, 24, t.height)
  else: rectF(t.width, 0, 0, t.height)

func messageRect*(t: Toast): RectF =
  ## Where the message is drawn; a longer one ends in "...".
  rectF(12, 0, max(t.closeRect.x - 12 - (if t.fDismissible: 0'f32 else: 8'f32), 0), t.height)

method paint*(t: Toast, canvas: Canvas) =
  let th = t.theme
  let r = t.clientRect
  let stripe = case t.fKind
    of tkInfo: th.accent
    of tkSuccess: rgb(46, 160, 67)
    of tkWarning: rgb(210, 153, 34)
    of tkError: th.danger
  canvas.fillRoundRect(r, 4'f32, th.surfaceAlt)
  canvas.fillRect(rectF(r.x, r.y, 4'f32, r.h), stripe)
  canvas.strokeRoundRect(r, 4'f32, th.border)
  canvas.textRect(t.fMessage, t.effectiveFont, t.messageRect, th.text, taLeft, vaCenter)
  if t.fDismissible:
    canvas.textRect("x", t.effectiveFont, t.closeRect, th.textMuted, taCenter, vaCenter)
  procCall paint(Control(t), canvas)

method doMouseDown*(t: Toast, b: MouseButton, sh: ShiftState, x, y: float32) =
  procCall doMouseDown(Control(t), b, sh, x, y)
  if b == mbLeft and t.closeRect.contains(pointF(x, y)):
    t.dismiss()

proc initToast*(t: Toast, owner: Component = nil) =
  t.initControl(owner)
  t.fKind = tkInfo
  t.fDismissible = true

proc newToast*(parent: Container = nil, message = "", kind = tkInfo,
               left = 0'f32, top = 0'f32, width = 280'f32, height = 36'f32): Toast {.discardable.} =
  new result
  result.initToast(parent)
  result.fMessage = message
  result.fKind = kind
  result.placeControl(parent, left, top, width, height)
