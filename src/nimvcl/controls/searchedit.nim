## `SearchEdit` (VCL `TSearchBox`): a single-line search input with a
## magnifier icon at the left, an optional clear (`×`) button at the right,
## and debounced `onSearch` notification.
##
## `onSearch` fires:
## * after `searchDelay` ms of inactivity (default 300; `0` = on every change),
## * immediately when the text becomes empty,
## * immediately on pressing Enter (even for the same text again),
## * immediately when clicking the clear button or pressing Escape on non-empty text.
##
## For any trigger other than Enter, `onSearch` never fires twice for the same
## text. Suggestion properties of the inner `Edit` are forwarded directly.

import std/math
import ../core/[layout, timer]
import ./[common, edit, editbase, suggest]
export edit.SuggestMode, edit.GetSuggestionsEvent, edit.SuggestionPickedEvent

type
  SearchIcon = ref object of Control
    ## Non-interactive magnifier icon at the left of `SearchEdit`.

  SearchClearButton = ref object of Control
    ## Clear (`×`) button at the right of `SearchEdit`, visible when non-empty.
    hot, pressed: bool
    onClear*: proc()

  SearchEdit* = ref object of EditBase
    fIcon: SearchIcon
    fClearBtn: SearchClearButton
    fSearchDelay: int
    fLastSearched: string
    fHasSearched: bool
    fTimer: Timer
    onSearch*: NotifyEvent

const
  DefaultSearchDelayMs* = 300
  SearchIconW = 26'f32
  SearchClearW = 24'f32

# ---------------------------------------------------------- SearchIcon

method paint*(ic: SearchIcon, c: Canvas) =
  let t = ic.theme
  let owner = if ic.parent != nil: Control(ic.parent) else: Control(ic)
  let bg = owner.fieldFill(t, ic.isEnabled)
  let col = if ic.isEnabled: legible(t.textMuted, bg) else: t.textDisabled
  let r = ic.clientRect
  let cx = r.w * 0.46'f32
  let cy = r.h * 0.46'f32
  let rad = min(r.w, r.h) * 0.21'f32
  let sw = max(1.3'f32, t.borderWidth)
  c.strokeRoundRect(rectF(cx - rad, cy - rad, rad * 2, rad * 2), rad, col, sw)
  let d = rad * 0.72'f32
  c.line(cx + d, cy + d, cx + d + rad * 0.85'f32, cy + d + rad * 0.85'f32, col, sw)
  procCall paint(Control(ic), c)

# ---------------------------------------------------------- SearchClearButton

method doMouseMove*(b: SearchClearButton, shift: ShiftState, x, y: float32) =
  let inside = x >= 0 and x < b.width and y >= 0 and y < b.height
  if inside != b.hot:
    b.hot = inside
    b.invalidate()
  procCall doMouseMove(Control(b), shift, x, y)

method doMouseLeave*(b: SearchClearButton) =
  if b.hot:
    b.hot = false
    b.invalidate()
  procCall doMouseLeave(Control(b))

method doMouseDown*(b: SearchClearButton, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and b.isEnabled:
    b.pressed = true
    b.invalidate()
  procCall doMouseDown(Control(b), button, shift, x, y)

method doMouseUp*(b: SearchClearButton, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft and b.pressed:
    b.pressed = false
    let inside = x >= 0 and x < b.width and y >= 0 and y < b.height
    b.invalidate()
    if inside and b.isEnabled:
      let h = b.onClear
      if h != nil: h()
  procCall doMouseUp(Control(b), button, shift, x, y)

method captureLost*(b: SearchClearButton) =
  if b.pressed:
    b.pressed = false
    b.invalidate()
  procCall captureLost(Control(b))

method paint*(b: SearchClearButton, c: Canvas) =
  let t = b.theme
  let owner = if b.parent != nil: Control(b.parent) else: Control(b)
  let bg = owner.fieldFill(t, b.isEnabled)
  let r = b.clientRect
  if b.isEnabled and (b.hot or b.pressed):
    let fill = if b.pressed: (if owner.ownColor: shade(bg, 0.18'f32) else: t.pressed)
               else: owner.rowHover(t, bg)
    c.fillRoundRect(r.inflate(-3), t.radius, fill)
  let col = if b.isEnabled: legible(t.textMuted, bg) else: t.textDisabled
  let cx = r.w / 2
  let cy = r.h / 2
  let d = 3.8'f32
  let sw = max(1.3'f32, t.borderWidth)
  c.line(cx - d, cy - d, cx + d, cy + d, col, sw)
  c.line(cx - d, cy + d, cx + d, cy - d, col, sw)
  procCall paint(Control(b), c)

# ---------------------------------------------------------- SearchEdit

proc stopTimer(s: SearchEdit) =
  if s.fTimer != nil: s.fTimer.enabled = false

proc updateClearVisibility(s: SearchEdit) =
  let show = s.edit.text.len > 0 and not s.edit.readOnly
  if s.fClearBtn != nil and s.fClearBtn.visible != show:
    s.fClearBtn.visible = show
    # now: the edit closes its suggestions when a later layout resizes it
    s.layoutIfNeeded()

proc fireSearch(s: SearchEdit, force = false) =
  s.stopTimer()
  let txt = s.edit.text
  if not force and s.fHasSearched and txt == s.fLastSearched:
    return
  s.fLastSearched = txt
  s.fHasSearched = true
  let h = s.onSearch
  if h != nil: h(s)

proc scheduleSearch(s: SearchEdit) =
  let txt = s.edit.text
  if txt.len == 0:
    s.fireSearch(force = false)
  elif s.fSearchDelay <= 0:
    s.fireSearch(force = false)
  else:
    if s.fTimer == nil:
      s.fTimer = newTimer(nil, s.fSearchDelay)
      s.fTimer.onTimer = proc(t: Timer) =
        t.enabled = false
        s.fireSearch(force = false)
    else:
      s.fTimer.interval = s.fSearchDelay
    s.fTimer.enabled = false
    s.fTimer.enabled = true

proc searchNow*(s: SearchEdit) =
  ## Fires `onSearch` immediately for the current text (like pressing Enter).
  s.fireSearch(force = true)

proc clear*(s: SearchEdit) =
  ## Clears the text (unless read-only) and fires `onSearch` immediately.
  if s.edit.readOnly: return
  if s.edit.text.len > 0:
    s.edit.text = ""
  s.updateClearVisibility()
  s.fireSearch(force = false)

proc text*(s: SearchEdit): string = s.edit.text
proc `text=`*(s: SearchEdit, v: string) =
  s.stopTimer()
  s.edit.text = v
  s.updateClearVisibility()

proc placeholder*(s: SearchEdit): string = s.edit.placeholder
proc `placeholder=`*(s: SearchEdit, v: string) = s.edit.placeholder = v

proc readOnly*(s: SearchEdit): bool = s.edit.readOnly
proc `readOnly=`*(s: SearchEdit, v: bool) =
  s.edit.readOnly = v
  s.updateClearVisibility()

func searchDelay*(s: SearchEdit): int = s.fSearchDelay
proc `searchDelay=`*(s: SearchEdit, v: int) =
  s.fSearchDelay = max(v, 0)
  if s.fTimer != nil and s.fSearchDelay > 0:
    s.fTimer.interval = s.fSearchDelay

func suggestions*(s: SearchEdit): seq[string] = s.edit.suggestions
proc `suggestions=`*(s: SearchEdit, v: seq[string]) = s.edit.suggestions = v
func suggestMinChars*(s: SearchEdit): int = s.edit.suggestMinChars
proc `suggestMinChars=`*(s: SearchEdit, v: int) = s.edit.suggestMinChars = v
func suggestMode*(s: SearchEdit): SuggestMode = s.edit.suggestMode
proc `suggestMode=`*(s: SearchEdit, v: SuggestMode) = s.edit.suggestMode = v
func maxSuggestions*(s: SearchEdit): int = s.edit.maxSuggestions
proc `maxSuggestions=`*(s: SearchEdit, v: int) = s.edit.maxSuggestions = v
proc onGetSuggestions*(s: SearchEdit): GetSuggestionsEvent = s.edit.onGetSuggestions
proc `onGetSuggestions=`*(s: SearchEdit, v: GetSuggestionsEvent) = s.edit.onGetSuggestions = v
proc onSuggestionPicked*(s: SearchEdit): SuggestionPickedEvent = s.edit.onSuggestionPicked
proc `onSuggestionPicked=`*(s: SearchEdit, v: SuggestionPickedEvent) = s.edit.onSuggestionPicked = v

method hasValue*(s: SearchEdit): bool = true
method valueText*(s: SearchEdit): string = s.edit.text
method setValueText*(s: SearchEdit, v: string): bool =
  if v != s.edit.text: s.text = v
  true

method onEditEnter*(s: SearchEdit) =
  s.invalidate()

method onEditExit*(s: SearchEdit) =
  s.invalidate()

method onEditChanged*(s: SearchEdit, byCode: bool) =
  s.updateClearVisibility()
  s.notifyValue(done = byCode)
  if byCode: s.stopTimer()               # typed before; this text is not searched
  else: s.scheduleSearch()
  let h = s.onChange
  if h != nil: h(s)

method onEditKeyDown*(s: SearchEdit, key: var Key, shift: ShiftState) =
  let plain = shift * {ssCtrl, ssAlt, ssSuper, ssShift} == {}
  if not plain: return
  if key == keyEscape:
    if not s.edit.suggestionsOpen and not s.edit.readOnly and s.edit.text.len > 0:
      s.clear()
      key = Key(0)
  elif key == keyEnter:
    if not s.edit.suggestionsOpen or
       s.edit.suggestList == nil or s.edit.suggestList.selected < 0:
      s.fireSearch(force = true)

method visibilityChanged*(s: SearchEdit) =
  procCall visibilityChanged(Container(s))
  if not s.isShowing: s.stopTimer()

method enabledChanged*(s: SearchEdit) =
  procCall enabledChanged(Container(s))
  if not s.isEnabled: s.stopTimer()

method releaseResources*(s: SearchEdit) =
  s.stopTimer()
  if s.fTimer != nil: s.fTimer.free()
  procCall releaseResources(Container(s))

method paint*(s: SearchEdit, c: Canvas) =
  let t = s.theme
  let enabled = s.isEnabled
  let r = s.clientRect
  let foc = s.edit.focused and enabled
  c.fillRoundRect(r, t.radius, s.fieldFill(t, enabled))
  c.strokeRoundRect(r, t.radius,
                    if not enabled: t.border elif foc: t.accent else: t.borderStrong,
                    t.borderWidth)
  if foc: drawFocusRing(c, r, t)
  procCall paint(Control(s), c)

proc initSearchEdit*(s: SearchEdit, owner: Component = nil) =
  s.initEditBase(owner, borderless = true)
  s.fSearchDelay = DefaultSearchDelayMs
  s.edit.placeholder = "Search"
  s.setBounds(0, 0, 200, currentTheme().controlHeight)
  s.padding = spacing(2)                # the frame is this control's

  let ic = SearchIcon()
  ic.initControl(s)
  ic.align = alLeft
  ic.width = SearchIconW
  s.insertControl(ic)
  s.fIcon = ic

  let cb = SearchClearButton()
  cb.initControl(s)
  cb.align = alRight
  cb.width = SearchClearW
  cb.visible = false
  cb.cursor = crArrow
  cb.onClear = proc() = s.clear()
  s.insertControl(cb)
  s.fClearBtn = cb

proc newSearchEdit*(parent: Container = nil, placeholder = "Search",
                    left = 0'f32, top = 0'f32,
                    width = 200'f32, height = -1'f32): SearchEdit {.discardable.} =
  new result
  result.initSearchEdit(parent)
  result.placeholder = placeholder
  placeControl(result, parent, left, top, width, height)
