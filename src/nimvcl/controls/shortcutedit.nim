## `ShortcutEdit` (VCL `THotKey`): records a keyboard shortcut.
##
## Focus the control and press a key combination: it captures shortcuts even
## when a menu, an `Action`, a mnemonic or a default button would otherwise run
## (via `Control.wantsKey`). While modifiers are held, they are displayed as a
## trailing `+` preview (e.g. `"Ctrl+Shift+"`) and dropped on release if no
## non-modifier key was pressed.
##
## * `Backspace` or `Delete` without modifiers clears the shortcut.
## * `Tab`, `Shift+Tab`, and `Escape` / `Enter` without modifiers keep their
##   normal form meaning.
## * `requireModifier` (default `true`): plain keys are rejected unless they are
##   function keys (`F1`..`F12`).
## * No text input, no IME, and no edit menu commands except Clear (`cmdDelete`).

import std/[math, strutils]
import ./[common, menus]
export menus.Shortcut, menus.noShortcut, menus.shortcut, menus.parseShortcut, menus.isSet

type
  ValidateShortcutEvent* = proc(sender: ShortcutEdit, shortcut: Shortcut, accept: var bool)
    ## Called before a newly recorded shortcut is accepted. Set `accept = false`
    ## to veto it and keep the previous shortcut.

  ShortcutEdit* = ref object of Control
    fShortcut: Shortcut
    fPendingMods: ShiftState
    fPlaceholder: string
    fRequireModifier: bool
    fReadOnly: bool
    onChange*: NotifyEvent
    onValidateShortcut*: ValidateShortcutEvent

const
  TextPad = 6'f32
  ModKeys = {ssCtrl, ssAlt, ssShift}

func isModifierKey(k: Key): bool =
  let v = uint32(k)
  v in [uint32(keyLCtrl), uint32(keyRCtrl),
        uint32(keyLShift), uint32(keyRShift),
        uint32(keyLAlt), uint32(keyRAlt),
        0x400000e3'u32, 0x400000e7'u32] # LGUI / RGUI

func isFunctionKey(k: Key): bool =
  let v = uint32(k)
  v >= uint32(keyF1) and v <= uint32(keyF12)

func formatMods(mods: ShiftState): string =
  result = ""
  if ssCtrl in mods: result.add "Ctrl+"
  if ssAlt in mods: result.add "Alt+"
  if ssShift in mods: result.add "Shift+"

func modOfKey(k: Key): ShiftState =
  let v = uint32(k)
  if v == uint32(keyLCtrl) or v == uint32(keyRCtrl): {ssCtrl}
  elif v == uint32(keyLAlt) or v == uint32(keyRAlt): {ssAlt}
  elif v == uint32(keyLShift) or v == uint32(keyRShift): {ssShift}
  else: {}

func isPassthroughKey(key: Key, shift: ShiftState): bool =
  let mods = shift * {ssCtrl, ssAlt, ssSuper}
  if key == keyTab and mods == {}: return true
  if (key == keyEscape or key == keyEnter) and (shift * {ssCtrl, ssAlt, ssSuper, ssShift}) == {}:
    return true
  false

# ---------------------------------------------------------------- properties

func shortcut*(c: ShortcutEdit): Shortcut = c.fShortcut

proc applyShortcut(c: ShortcutEdit, v: Shortcut, notify: bool) =
  let norm = if v.isSet: Shortcut(key: normalizeKey(v.key), shift: v.shift * ModKeys)
             else: noShortcut
  if norm == c.fShortcut: return
  c.fShortcut = norm
  c.invalidate()
  if notify:
    c.notifyValue(done = true)
    let h = c.onChange
    if h != nil: h(c)

proc `shortcut=`*(c: ShortcutEdit, v: Shortcut) =
  c.fPendingMods = {}
  c.applyShortcut(v, notify = true)

proc text*(c: ShortcutEdit): string = $c.fShortcut
proc `text=`*(c: ShortcutEdit, v: string) =
  let t = v.strip()
  c.shortcut = if t.len == 0: noShortcut else: parseShortcut(t)

func placeholder*(c: ShortcutEdit): string = c.fPlaceholder
proc `placeholder=`*(c: ShortcutEdit, v: string) =
  if v == c.fPlaceholder: return
  c.fPlaceholder = v
  c.invalidate()

func requireModifier*(c: ShortcutEdit): bool = c.fRequireModifier
proc `requireModifier=`*(c: ShortcutEdit, v: bool) = c.fRequireModifier = v

func readOnly*(c: ShortcutEdit): bool = c.fReadOnly
proc `readOnly=`*(c: ShortcutEdit, v: bool) =
  if v == c.fReadOnly: return
  c.fReadOnly = v
  if v: c.fPendingMods = {}
  c.invalidate()

proc clear*(c: ShortcutEdit) =
  ## Clears the recorded shortcut (unless read-only).
  if c.fReadOnly: return
  c.fPendingMods = {}
  c.applyShortcut(noShortcut, notify = true)

method hasValue*(c: ShortcutEdit): bool = true
method valueText*(c: ShortcutEdit): string = $c.fShortcut
method setValueText*(c: ShortcutEdit, s: string): bool =
  let t = s.strip()
  if t.len == 0:
    c.shortcut = noShortcut
    return true
  let sc = parseShortcut(t)
  if not sc.isSet: return false
  c.shortcut = sc
  true

# ------------------------------------------------------------------ behaviour

method canFocus*(c: ShortcutEdit): bool = c.isVisible and c.isEnabled
method wantsTextInput*(c: ShortcutEdit): bool = false

method wantsKey*(c: ShortcutEdit, key: Key, shift: ShiftState): bool =
  if not c.isEnabled or c.fReadOnly: return false
  not isPassthroughKey(key, shift)

method hasEditMenu*(c: ShortcutEdit): bool = true

method editCommands*(c: ShortcutEdit): set[EditCommand] =
  if not c.fReadOnly and c.fShortcut.isSet: {cmdDelete} else: {}

method runEditCommand*(c: ShortcutEdit, cmd: EditCommand) =
  if cmd == cmdDelete: c.clear()

method doExit*(c: ShortcutEdit) =
  c.fPendingMods = {}
  procCall doExit(Control(c))
  c.invalidate()

method doEnter*(c: ShortcutEdit) =
  procCall doEnter(Control(c))
  c.invalidate()

method doMouseEnter*(c: ShortcutEdit) =
  procCall doMouseEnter(Control(c))
  c.invalidate()

method doMouseLeave*(c: ShortcutEdit) =
  procCall doMouseLeave(Control(c))
  c.invalidate()

method doKeyPress*(c: ShortcutEdit, text: var string) =
  text = ""

method doTextEditing*(c: ShortcutEdit, text: string, cursor, selLen: int) =
  discard

method doKeyDown*(c: ShortcutEdit, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(c), key, shift)
  if key == Key(0): return
  if c.fReadOnly: return
  if isPassthroughKey(key, shift): return

  let mods = shift * ModKeys
  if isModifierKey(key):
    let next = mods + modOfKey(key)
    if next != c.fPendingMods:
      c.fPendingMods = next
      c.invalidate()
    key = Key(0)
    return

  if (key == keyBackspace or key == keyDelete) and mods == {}:
    c.clear()
    key = Key(0)
    return

  c.fPendingMods = {}
  # Shift with a letter is how one types a capital, no shortcut
  let plain = mods == {} or (mods == {ssShift} and uint32(key) in 32'u32 .. 0x3FFF_FFFF'u32 and
                             key != keyDelete)
  if ssSuper in shift or (c.fRequireModifier and plain and not isFunctionKey(key)):
    c.invalidate()
    key = Key(0)
    return

  let candidate = Shortcut(key: normalizeKey(key), shift: mods)
  var accept = true
  let v = c.onValidateShortcut
  if v != nil:
    v(c, candidate, accept)
  if accept:
    c.applyShortcut(candidate, notify = true)
  else:
    c.invalidate()
  key = Key(0)

method doKeyUp*(c: ShortcutEdit, key: var Key, shift: ShiftState) =
  if isModifierKey(key) and c.fPendingMods != {}:
    let next = shift * ModKeys
    if next != c.fPendingMods:
      c.fPendingMods = next
      c.invalidate()
  procCall doKeyUp(Control(c), key, shift)

# --------------------------------------------------------------------- paint

method paint*(c: ShortcutEdit, cv: Canvas) =
  let t = c.theme
  let enabled = c.isEnabled
  let foc = c.focused
  let r = c.clientRect
  let bg = c.fieldFill(t, enabled)
  let hot = c.host of UiRoot and UiRoot(c.host).hovered == Control(c)
  let bc =
    if not enabled: t.border
    elif foc: t.accent
    elif hot: t.borderStrong
    else: t.border
  cv.fillRoundRect(r, t.radius, bg)
  cv.strokeRoundRect(r, t.radius, bc, t.borderWidth)

  let bw = t.borderWidth
  let ta = rectF(bw + TextPad, bw, max(r.w - 2 * (bw + TextPad), 0), max(r.h - 2 * bw, 0))
  let font = c.font
  let lh = cv.fontMetrics(font).lineHeight
  let ty = ta.y + floor((ta.h - lh) / 2)
  let disp =
    if c.fPendingMods != {}: formatMods(c.fPendingMods)
    elif c.fShortcut.isSet: $c.fShortcut
    else: ""
  cv.pushClip(ta)
  if disp.len > 0:
    cv.drawText(disp, font, ta.x, ty, c.ink(t, bg, enabled))
  elif c.fPlaceholder.len > 0:
    cv.drawText(c.fPlaceholder, font, ta.x, ty,
                if enabled: legible(t.textMuted, bg) else: t.textDisabled)
  cv.popClip()
  if foc and enabled:
    drawFocusRing(cv, r, t)
  procCall paint(Control(c), cv)

# -------------------------------------------------------------- construction

proc initShortcutEdit*(c: ShortcutEdit, owner: Component = nil) =
  c.initControl(owner)
  c.fPlaceholder = "Press a shortcut"
  c.fRequireModifier = true
  c.tabStop = true
  c.setBounds(0, 0, 160, currentTheme().controlHeight)

proc newShortcutEdit*(parent: Container = nil, shortcut = noShortcut,
                      left = 0'f32, top = 0'f32,
                      width = 160'f32, height = -1'f32): ShortcutEdit {.discardable.} =
  new result
  result.initShortcutEdit(parent)
  result.applyShortcut(shortcut, notify = false)
  placeControl(result, parent, left, top, width, height)
