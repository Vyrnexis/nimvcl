## `SegmentedControl`: horizontal mutually-exclusive segmented selector.
##
## Clicking a segment or navigating with Left / Right / Home / End updates
## `itemIndex` and fires `onChange`.

import ./common

type
  SegmentedControl* = ref object of Control
    fItems: seq[string]
    fItemIndex: int
    fHoverIndex: int
    fPressedIndex: int
    onChange*: NotifyEvent

const
  SegOuterRadius = 8'f32
  SegInnerRadius = 6'f32
  SegInset = 2'f32
  SegItemPadX = 12'f32

func items*(s: SegmentedControl): seq[string] = s.fItems
proc `items=`*(s: SegmentedControl, v: seq[string]) =
  s.fItems = v
  if s.fItems.len == 0:
    s.fItemIndex = -1
  elif s.fItemIndex < 0:
    s.fItemIndex = 0
  elif s.fItemIndex >= s.fItems.len:
    s.fItemIndex = s.fItems.high
  s.fHoverIndex = -1
  s.fPressedIndex = -1
  s.invalidate()
  if s.autoSize: s.requestLayout()

func itemIndex*(s: SegmentedControl): int = s.fItemIndex
proc `itemIndex=`*(s: SegmentedControl, v: int) =
  let clamped =
    if s.fItems.len == 0: -1
    elif v < -1: -1
    elif v >= s.fItems.len: s.fItems.high
    else: v
  if clamped == s.fItemIndex: return
  s.fItemIndex = clamped
  s.invalidate()
  s.notifyValue()
  let h = s.onChange
  if h != nil: h(s)

method hasValue*(s: SegmentedControl): bool = true
method valueText*(s: SegmentedControl): string =
  if s.fItemIndex in 0 ..< s.fItems.len: s.fItems[s.fItemIndex] else: ""
method setValueText*(s: SegmentedControl, v: string): bool =
  let i = s.fItems.find(v)
  result = i >= 0 or v.len == 0
  if result: s.itemIndex = i

func segmentRect*(s: SegmentedControl, index: int): RectF =
  ## Bounding rect of segment `index` in client coordinates.
  if index < 0 or index >= s.fItems.len: return rectF(0, 0, 0, 0)
  let r = s.clientRect
  let innerW = max(r.w - 2 * SegInset, 0)
  let innerH = max(r.h - 2 * SegInset, 0)
  let segW = innerW / float32(s.fItems.len)
  rectF(r.x + SegInset + float32(index) * segW, r.y + SegInset, segW, innerH)

func segmentAt*(s: SegmentedControl, x, y: float32): int =
  ## Index of the segment under `(x, y)` in client coordinates, or -1.
  if s.fItems.len == 0 or not s.clientRect.contains(pointF(x, y)): return -1
  let innerW = max(s.width - 2 * SegInset, 0)
  if innerW <= 0: return -1
  let segW = innerW / float32(s.fItems.len)
  let idx = int(floor((x - SegInset) / segW))
  clamp(idx, 0, s.fItems.high)

method canFocus*(s: SegmentedControl): bool = s.isVisible and s.isEnabled

method preferredSize*(s: SegmentedControl): SizeF =
  let t = s.theme
  if s.fItems.len == 0:
    return sizeF(s.width, max(t.controlHeight, s.height))
  var maxW = 0'f32
  let boldFont = s.font.bold
  for item in s.fItems:
    maxW = max(maxW, s.textWidth(item, boldFont) + 2 * SegItemPadX)
  let th = s.textHeight(boldFont)
  sizeF(maxW * float32(s.fItems.len) + 2 * SegInset,
        max(t.controlHeight, th + 8))

method doMouseMove*(s: SegmentedControl, shift: ShiftState, x, y: float32) =
  let h = s.segmentAt(x, y)
  if h != s.fHoverIndex:
    s.fHoverIndex = h
    s.invalidate()
  procCall doMouseMove(Control(s), shift, x, y)

method doMouseLeave*(s: SegmentedControl) =
  if s.fHoverIndex != -1:
    s.fHoverIndex = -1
    s.invalidate()
  procCall doMouseLeave(Control(s))

method doMouseDown*(s: SegmentedControl, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and s.isEnabled:
    s.fPressedIndex = s.segmentAt(x, y)
    s.invalidate()
  procCall doMouseDown(Control(s), button, shift, x, y)

method doMouseUp*(s: SegmentedControl, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft:
    let idx = s.segmentAt(x, y)
    let pressed = s.fPressedIndex
    s.fPressedIndex = -1
    if s.isEnabled and pressed >= 0 and idx == pressed:
      s.itemIndex = idx
    s.invalidate()
  procCall doMouseUp(Control(s), button, shift, x, y)

method captureLost*(s: SegmentedControl) =
  if s.fPressedIndex != -1:
    s.fPressedIndex = -1
    s.invalidate()
  procCall captureLost(Control(s))

method doKeyDown*(s: SegmentedControl, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(s), key, shift)
  if s.fItems.len == 0 or shift * {ssCtrl, ssAlt, ssSuper} != {}: return
  case key
  of keyLeft:
    key = Key(0)
    if s.fItemIndex < 0: s.itemIndex = 0
    elif s.fItemIndex > 0: s.itemIndex = s.fItemIndex - 1
  of keyRight:
    key = Key(0)
    if s.fItemIndex < 0: s.itemIndex = 0
    elif s.fItemIndex < s.fItems.high: s.itemIndex = s.fItemIndex + 1
  of keyHome:
    key = Key(0)
    s.itemIndex = 0
  of keyEnd:
    key = Key(0)
    s.itemIndex = s.fItems.high
  else: discard

method paint*(s: SegmentedControl, c: Canvas) =
  let t = s.theme
  let en = s.isEnabled
  let r = s.clientRect
  let bg = if en: t.surface else: t.surfaceAlt
  c.fillRoundRect(r, SegOuterRadius, bg)
  c.strokeRoundRect(r, SegOuterRadius, t.border, t.borderWidth)

  let n = s.fItems.len
  for i in 0 ..< n:
    let sr = s.segmentRect(i)
    let active = i == s.fItemIndex
    let hovered = en and i == s.fHoverIndex and not active
    let pressed = en and i == s.fPressedIndex and not active
    var segFill = bg
    if active:
      segFill = if en: mix(t.accent, t.surface, 0.80) else: t.surfaceAlt
      c.fillRoundRect(sr, SegInnerRadius, segFill)
      if en:
        c.strokeRoundRect(sr, SegInnerRadius, mix(t.accent, t.border, 0.5), 1'f32)
    elif pressed:
      segFill = t.pressed
      c.fillRoundRect(sr, SegInnerRadius, segFill)
    elif hovered:
      segFill = t.hover
      c.fillRoundRect(sr, SegInnerRadius, segFill)

    let f = if active: s.font.bold else: s.font
    let tc =
      if not en: t.textDisabled
      else: s.ink(t, segFill, true)
    c.textRect(s.fItems[i], f, sr.inflate(-4, 0), tc, taCenter, vaCenter)

  if s.focusVisible:
    drawFocusRing(c, r, t, SegOuterRadius)
  procCall paint(Control(s), c)

proc initSegmentedControl*(s: SegmentedControl, owner: Component = nil) =
  s.initControl(owner)
  s.fItemIndex = -1
  s.fHoverIndex = -1
  s.fPressedIndex = -1
  s.tabStop = true
  s.setBounds(0, 0, 200, currentTheme().controlHeight)

proc newSegmentedControl*(parent: Container = nil, items: seq[string] = @[],
                          itemIndex = 0, left = 0'f32, top = 0'f32,
                          width = -1'f32, height = -1'f32): SegmentedControl {.discardable.} =
  new result
  result.initSegmentedControl(parent)
  if items.len > 0:
    result.fItems = items
    result.fItemIndex = clamp(itemIndex, -1, items.high)
  result.placeControl(parent, left, top, width, height)
