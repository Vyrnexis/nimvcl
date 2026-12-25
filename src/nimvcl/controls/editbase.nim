## `EditBase`: shared base for composite controls pairing an `Edit` with one
## or more action/step buttons (`SpinEdit`, `FloatSpinEdit`, `DateEdit`,
## `TimeEdit`, `FileNameEdit`, `DirectoryEdit`, etc.).
##
## Built-in commit, stepping and filtering live in virtual methods on
## `EditBaseField` rather than in `edit.onExit` / `edit.onKeyDown` /
## `edit.onChange`, so an application replacing those event fields never breaks
## the control's own behaviour.

import ./[common, edit]

type
  EditBase* = ref object of Container
    ## Composite input base; not registered as a palette class.
    edit*: Edit
    onChange*: NotifyEvent

  EditBaseField* = ref object of Edit
    ## Inner `Edit` wired to its owning `EditBase`.
    base*: EditBase

# --------------------------------------------------------- overridable hooks

method commitText*(c: EditBase) {.base.} =
  ## Parses and applies pending text from `c.edit`.
  discard

method commitValue*(c: EditBase) = c.commitText()

method canStep*(c: EditBase): bool {.base.} =
  ## Whether Up/Down arrow keys step the value.
  false

method canStepPages*(c: EditBase): bool {.base.} =
  ## Whether PageUp/PageDown keys step by 10.
  false

method selectAllAfterStep*(c: EditBase): bool {.base.} =
  ## Whether stepping via a key selects all text in `c.edit`.
  false

method stepValue*(c: EditBase, dir: int, count = 1) {.base.} =
  ## Moves the value by `dir` (`+1` or `-1`) times `count` steps.
  discard

method editFilter*(c: EditBase, text: string): string {.base.} =
  ## Filters typed or pasted text before insertion.
  text

method onEditExit*(c: EditBase) {.base.} =
  ## Called when the inner edit loses focus, before `notifyLeft`.
  c.commitText()

method onEditEnter*(c: EditBase) {.base.} =
  ## Called when the inner edit gains focus.
  discard

method onEditKeyDown*(c: EditBase, key: var Key, shift: ShiftState) {.base.} =
  ## Subclass-specific key handling before Up/Down/PageUp/PageDown/Enter.
  discard

method onEditChanged*(c: EditBase, byCode: bool) {.base.} =
  ## Called when the inner edit's text changes. Tells the value links that the
  ## user is typing, so that new data does not replace the text.
  if not byCode: c.notifyValue(done = false)

# --------------------------------------------------------- EditBaseField

method colorOwner*(e: EditBaseField): Control = e.base

method doExit*(e: EditBaseField) =
  let b = e.base
  if b != nil: b.onEditExit()
  procCall doExit(Edit(e))
  if b != nil:
    b.notifyLeft()
    b.invalidate()

method doEnter*(e: EditBaseField) =
  procCall doEnter(Edit(e))
  let b = e.base
  if b != nil: b.onEditEnter()

method doKeyDown*(e: EditBaseField, key: var Key, shift: ShiftState) =
  let b = e.base
  if b != nil:
    b.onEditKeyDown(key, shift)
    if key == Key(0): return
    if shift * {ssCtrl, ssAlt, ssSuper} == {} and not e.readOnly:
      if key == keyUp and b.canStep():
        b.stepValue(1, 1)
        if b.selectAllAfterStep(): e.selectAll()
        key = Key(0)
        return
      elif key == keyDown and b.canStep():
        b.stepValue(-1, 1)
        if b.selectAllAfterStep(): e.selectAll()
        key = Key(0)
        return
      elif key == keyPageUp and b.canStepPages():
        b.stepValue(1, 10)
        if b.selectAllAfterStep(): e.selectAll()
        key = Key(0)
        return
      elif key == keyPageDown and b.canStepPages():
        b.stepValue(-1, 10)
        if b.selectAllAfterStep(): e.selectAll()
        key = Key(0)
        return
      elif key == keyEnter:
        b.commitText()
        e.selectAll()
        # Enter stays available to a default button.
  procCall doKeyDown(Edit(e), key, shift)

method doKeyPress*(e: EditBaseField, text: var string) =
  let b = e.base
  if b != nil and text.len > 0:
    text = b.editFilter(text)
  procCall doKeyPress(Edit(e), text)

method pasteText*(e: EditBaseField, s: string) =
  let b = e.base
  procCall pasteText(Edit(e), if b != nil and s.len > 0: b.editFilter(s) else: s)

method editChanged*(e: EditBaseField, byCode: bool) =
  let b = e.base
  if b != nil: b.onEditChanged(byCode)

# --------------------------------------------------------- EditBase

method focusTarget*(c: EditBase): Control = c.edit

proc initEditBase*(c: EditBase, owner: Component = nil, borderless = false) =
  ## Initializes `c` as a container holding an `alClient` `EditBaseField`.
  c.initContainer(owner)
  let e = EditBaseField(base: c)
  e.initEdit(c)
  c.insertControl e
  if borderless: e.borderStyle = ebNone
  e.align = alClient
  c.edit = e
