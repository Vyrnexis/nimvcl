## `MaskEdit` (VCL `TMaskEdit`): an `Edit` constrained by a VCL input mask.
##
## When `editMask` is empty, `MaskEdit` behaves as a plain `Edit`. When a
## valid mask is set:
## * typing overwrites the next editable place and jumps over literals;
## * typing a literal moves behind it;
## * Backspace / Delete blank places without shifting literals;
## * selections are blanked before inserting or deleting;
## * paste fills what fits via `pasteText` (calling inherited when unmasked);
## * invalid masks are ignored without raising, and `maskError` explains why;
## * `valueText` returns `""` when no editable place is filled, so
##   `Validator.required` treats an untouched mask as empty.

import std/[strutils, unicode]
import ./[common, edit, maskmodel]
export maskmodel.MaskModel, maskmodel.DefaultBlankChar

type
  MaskEdit* = ref object of Edit
    fMask: MaskModel
    fUndo, fRedo: seq[string]          # shown texts; the edit's own history is off

func hasMask(e: MaskEdit): bool = e.fMask.valid and e.fMask.slots.len > 0

func editMask*(e: MaskEdit): string = e.fMask.spec
func maskError*(e: MaskEdit): string = e.fMask.error
  ## Why the mask is ignored, "" when it is not.
func isComplete*(e: MaskEdit): bool = not e.hasMask or e.fMask.isComplete
  ## Every required place is filled.
func blankChar*(e: MaskEdit): Rune =
  if e.hasMask: e.fMask.blankChar else: DefaultBlankChar

proc editText*(e: MaskEdit): string = Edit(e).text
  ## The text as shown, with literals and blanks.
proc text*(e: MaskEdit): string =
  ## The value: with or without the literals, as the mask says. "" when nothing
  ## is filled in.
  if e.hasMask: e.fMask.storedText else: Edit(e).text

# ------------------------------------------------------------------- changes

proc show(e: MaskEdit, slot: int) =
  e.showText(e.fMask.displayText)
  e.caretPos = e.fMask.byteIndexOfSlot(slot)

proc tell(e: MaskEdit, done: bool) =
  e.notifyValue(done)
  let h = e.onChange
  if h != nil: h(e)

proc typed(e: MaskEdit, before: string, slot: int) =
  ## The user changed the mask, or tried to: shows it as one undo step.
  if e.fMask.displayText == before:
    e.caretPos = e.fMask.byteIndexOfSlot(slot)
    return
  e.fUndo.add before
  if e.fUndo.len > 200: e.fUndo.delete(0)
  e.fRedo.setLen(0)
  e.modified = true
  e.show(slot)
  e.tell(done = false)

proc selectedSlots(e: MaskEdit): tuple[first, last: int] =
  (e.fMask.slotOfByteIndex(e.selStart), e.fMask.slotOfByteIndex(e.selStart + e.selLength))

proc write(e: MaskEdit, text: string) =
  let before = e.fMask.displayText
  let (a, b) = e.selectedSlots
  discard e.fMask.blankRange(a, b)
  let res = e.fMask.insertAt(a, text)
  e.typed(before, res.newSlot)

proc blankSelection(e: MaskEdit) =
  let before = e.fMask.displayText
  let (a, b) = e.selectedSlots
  discard e.fMask.blankRange(a, b)
  e.typed(before, e.fMask.nextEditable(a))

proc travel(e: MaskEdit, back, forth: var seq[string]) =
  if e.readOnly or back.len == 0: return
  forth.add e.fMask.displayText
  e.fMask.restore(back.pop())
  e.show(e.fMask.firstEditable)
  e.tell(done = false)

proc `editMask=`*(e: MaskEdit, spec: string) =
  ## "" is a normal edit, and so is a mask with an error (see `maskError`). The
  ## characters of the text that fit are kept.
  if spec == e.fMask.spec: return
  let old = e.text
  e.fMask = parseMask(spec)
  e.fUndo.setLen(0)
  e.fRedo.setLen(0)
  if e.hasMask:
    e.fMask.setText(old)
    e.show(e.fMask.firstEditable)
  else: e.showText(old)
  if e.text != old: e.tell(done = true)

proc `text=`*(e: MaskEdit, v: string) =
  ## Characters that do not fit the mask are left out.
  if not e.hasMask:
    Edit(e).text = v
    return
  e.closeSuggestions()
  let old = e.text
  e.fUndo.setLen(0)
  e.fRedo.setLen(0)
  e.fMask.setText(v)
  e.modified = false
  e.show(e.fMask.firstEditable)
  if e.text != old: e.tell(done = true)

method valueText*(e: MaskEdit): string = e.text
method setValueText*(e: MaskEdit, s: string): bool =
  if e.hasMask and s.len > 0:
    var m = e.fMask
    m.setText(s)
    if m.storedText.len == 0: return false   # nothing of it fits the mask
  if s != e.text: e.text = s
  true

method editChanged*(e: MaskEdit, byCode: bool) =
  ## Something wrote into the edit itself, such as `Edit(e).text = ...`.
  if e.hasMask:
    e.fUndo.setLen(0)
    e.fRedo.setLen(0)
    e.fMask.setText(Edit(e).text)
    e.show(e.fMask.firstEditable)
  procCall editChanged(Edit(e), byCode)

# --------------------------------------------------------------------- input

method pasteText*(e: MaskEdit, s: string) =
  if not e.hasMask:
    procCall pasteText(Edit(e), s)
    return
  if e.readOnly or s.len == 0: return
  var src = s
  let h = e.onPaste
  if h != nil:
    var allow = true
    h(e, src, allow)
    if not allow or not e.hasMask: return
  e.write(src.multiReplace(("\r\n", " "), ("\r", " "), ("\n", " "), ("\t", " ")).strip())

method doKeyPress*(e: MaskEdit, text: var string) =
  if not e.hasMask:
    procCall doKeyPress(Edit(e), text)
    return
  procCall doKeyPress(Control(e), text)
  e.endComposition()
  if e.hasMask and not e.readOnly and text.len > 0: e.write(text)

method editCommands*(e: MaskEdit): set[EditCommand] =
  result = procCall editCommands(Edit(e))
  if e.hasMask and not e.readOnly:
    result = result - {cmdUndo, cmdRedo}
    if e.fUndo.len > 0: result.incl cmdUndo
    if e.fRedo.len > 0: result.incl cmdRedo

method runEditCommand*(e: MaskEdit, cmd: EditCommand) =
  if not e.hasMask:
    procCall runEditCommand(Edit(e), cmd)
    return
  case cmd
  of cmdUndo: e.travel(e.fUndo, e.fRedo)
  of cmdRedo: e.travel(e.fRedo, e.fUndo)
  of cmdCut:
    if not e.readOnly and e.selLength > 0:
      e.copyToClipboard()
      e.blankSelection()
  of cmdDelete:
    if not e.readOnly: e.blankSelection()
  else: procCall runEditCommand(Edit(e), cmd)

method editKey*(e: MaskEdit, key: var Key, shift: ShiftState) =
  if not e.hasMask: return
  let ctrl = ssCtrl in shift
  let shf = ssShift in shift
  let k = key
  key = Key(0)
  if ctrl and k == 'z'.key and not shf: e.runEditCommand(cmdUndo)
  elif ctrl and (k == 'y'.key or k == 'z'.key): e.runEditCommand(cmdRedo)
  elif (ctrl and k == 'x'.key) or (shf and k == keyDelete): e.runEditCommand(cmdCut)
  elif k == keyBackspace or k == keyDelete:
    if e.readOnly: return
    if e.selLength > 0:
      e.blankSelection()
      return
    let before = e.fMask.displayText
    let at = e.fMask.slotOfByteIndex(e.caretPos)
    if k == keyBackspace:
      let res = e.fMask.deleteBack(at)
      e.typed(before, res.newSlot)
    else:
      discard e.fMask.deleteFwd(at)
      e.typed(before, e.fMask.nextEditable(at))
  elif shf or ctrl: key = k              # selecting and copying as in any edit
  elif k == keyLeft:
    let at = e.fMask.prevEditable(e.fMask.slotOfByteIndex(e.caretPos))
    e.caretPos = e.fMask.byteIndexOfSlot(if at >= 0: at else: e.fMask.firstEditable)
  elif k == keyRight:
    e.caretPos = e.fMask.byteIndexOfSlot(
      e.fMask.nextEditable(e.fMask.slotOfByteIndex(e.caretPos) + 1))
  elif k == keyHome: e.caretPos = e.fMask.byteIndexOfSlot(e.fMask.firstEditable)
  elif k == keyEnd: e.caretPos = e.fMask.byteIndexOfSlot(e.fMask.lastEditable + 1)
  else: key = k

# -------------------------------------------------------------- construction

proc initMaskEdit*(e: MaskEdit, owner: Component = nil) =
  e.initEdit(owner)

proc newMaskEdit*(parent: Container = nil, editMask = "",
                  left = 0'f32, top = 0'f32,
                  width = 160'f32, height = -1'f32): MaskEdit {.discardable.} =
  new result
  result.initMaskEdit(parent)
  result.editMask = editMask
  placeControl(result, parent, left, top, width, height)
