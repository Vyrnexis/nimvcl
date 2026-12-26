## `ToggleSwitch`: pill-shaped on/off switch with optional caption.
##
## Clicking the switch or its caption, or pressing Space / Enter while focused,
## toggles `checked` and fires `onChange`. `autoSize` defaults to true (track +
## optional caption); it is turned off by `newToggleSwitch` when an explicit
## width or height is given.

import ./common

type
  ToggleSwitch* = ref object of ClickableControl
    fChecked: bool
    onChange*: NotifyEvent

const
  SwitchTrackW* = 40'f32
  SwitchTrackH* = 22'f32
  SwitchTrackRadius* = 11'f32
  SwitchThumbSize* = 16'f32
  SwitchThumbInset = (SwitchTrackH - SwitchThumbSize) / 2

func checked*(s: ToggleSwitch): bool = s.fChecked
proc `checked=`*(s: ToggleSwitch, v: bool) =
  if v == s.fChecked: return
  s.fChecked = v
  s.invalidate()
  s.notifyValue()
  let h = s.onChange
  if h != nil: h(s)

method hasValue*(s: ToggleSwitch): bool = true
method valueText*(s: ToggleSwitch): string = $s.checked
method setValueText*(s: ToggleSwitch, v: string): bool =
  result = v in ["true", "false"]
  if result: s.checked = v == "true"

proc toggle*(s: ToggleSwitch) =
  ## Toggles `checked` (fires `onChange`, not `onClick`).
  s.checked = not s.fChecked

func trackRect*(s: ToggleSwitch): RectF =
  ## The 40x22 pill track, left-aligned and vertically centred.
  rectF(0, floor((s.height - SwitchTrackH) / 2), SwitchTrackW, SwitchTrackH)

func captionRect(s: ToggleSwitch, t: Theme): RectF =
  let x = SwitchTrackW + t.spacing
  rectF(x, 0, max(s.width - x, 0), s.height)

method preferredSize*(s: ToggleSwitch): SizeF =
  if not s.canMeasure: return sizeF(s.width, s.height)
  let t = s.theme
  if s.caption.len == 0:
    return sizeF(SwitchTrackW, SwitchTrackH + 4)
  let sz = s.measure(displayText(s.caption), s.font)
  sizeF(SwitchTrackW + t.spacing + ceil(sz.w) + 1,
        max(SwitchTrackH + 4, ceil(sz.h)))

method doClick*(s: ToggleSwitch) =
  s.toggle()
  procCall doClick(Control(s))

method doKeyDown*(s: ToggleSwitch, key: var Key, shift: ShiftState) =
  procCall doKeyDown(ClickableControl(s), key, shift)
  if key == keyEnter and shift * {ssCtrl, ssAlt, ssSuper} == {}:
    key = Key(0)
    if not s.keyIsRepeat: s.activate()

method paint*(s: ToggleSwitch, c: Canvas) =
  let t = s.theme
  let st = s.visualState
  let track = s.trackRect
  if s.ownColor: c.fillRect(s.clientRect, s.color)
  if s.fChecked:
    c.fillRoundRect(track, SwitchTrackRadius, accentFaceColor(t, st))
  else:
    let bg =
      case st
      of vsNormal: t.surfaceAlt
      of vsHover: t.hover
      of vsPressed: t.pressed
      of vsDisabled: t.surfaceAlt
    c.fillRoundRect(track, SwitchTrackRadius, bg)
    c.strokeRoundRect(track, SwitchTrackRadius,
                      (if st == vsDisabled: t.border else: t.borderStrong),
                      t.borderWidth)
  let thumbX =
    if s.fChecked: track.right - SwitchThumbInset - SwitchThumbSize
    else: track.x + SwitchThumbInset
  let thumbRect = rectF(thumbX, track.y + SwitchThumbInset,
                        SwitchThumbSize, SwitchThumbSize)
  let thumbCol =
    if st == vsDisabled: t.textDisabled
    elif s.fChecked: t.accentText
    else: t.surface
  c.fillEllipse(thumbRect, thumbCol)
  if not s.fChecked and st != vsDisabled:
    c.strokeEllipse(thumbRect, t.border, 1'f32)
  if s.caption.len > 0:
    c.drawMnemonic(s.caption, s.font, s.captionRect(t),
                   s.ink(t, s.color, st != vsDisabled),
                   s.altHeld, taLeft, vaCenter)
  if s.focusVisible:
    drawFocusRing(c, track, t, SwitchTrackRadius, onFilled = s.fChecked)
  procCall paint(Control(s), c)

proc initToggleSwitch*(s: ToggleSwitch, owner: Component = nil) =
  s.initControl(owner)
  s.setBounds(0, 0, SwitchTrackW, SwitchTrackH + 4)
  s.tabStop = true
  s.autoSize = true

proc newToggleSwitch*(parent: Container = nil, caption = "", checked = false,
                      left = 0'f32, top = 0'f32,
                      width = -1'f32, height = -1'f32): ToggleSwitch {.discardable.} =
  new result
  result.initToggleSwitch(parent)
  result.caption = caption
  result.fChecked = checked
  if caption.len > 0 and width < 0:
    result.setBounds(0, 0, 120, SwitchTrackH + 4)
  if width >= 0 or height >= 0: result.autoSize = false
  result.placeControl(parent, left, top, width, height)
