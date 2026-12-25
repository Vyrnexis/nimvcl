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

import std/unicode
import ./[common, edit, maskmodel]
export maskmodel.MaskModel, maskmodel.DefaultBlankChar

type
  MaskEdit* = ref object of Edit
    fMask: MaskModel
    fHasMask: bool
    fInSync: bool
    fMaskUndo: seq[string]
    fMaskRedo: seq[string]

# ---------------------------------------------------------------- helpers

proc hasActiveMask(e: MaskEdit): bool = e.fHasMask and e.fMask.valid and e.fMask.slots.len > 0

proc syncDisplay(e: MaskEdit, slot: int, notify = false, done = true) =
  let disp = e.fMask.displayText
  e.fInSync = true
  let prev = Edit(e).text
  if prev != disp:
    Edit(e).text = disp
  let bPos = e.fMask.byteIndexOfSlot(clamp(slot, 0, e.fMask.slots.len))
  e.caretPos = bPos
  e.fInSync = false
  if notify and prev != disp:
    e.notifyValue(done = done)
    let h = e.onChange
    if h != nil: h(e)

proc pushMaskUndo(e: MaskEdit, prevDisp: string) =
  e.fMaskUndo.add prevDisp
  if e.fMaskUndo.len > 200: e.fMaskUndo.delete(0)
  e.fMaskRedo.setLen(0)

# ---------------------------------------------------------------- properties

func editMask*(e: MaskEdit): string = e.fMask.spec
func maskError*(e: MaskEdit): string = e.fMask.error
func isComplete*(e: MaskEdit): bool =
  if e.hasActiveMask: e.fMask.isComplete else: true
func blankChar*(e: MaskEdit): Rune =
  if e.hasActiveMask: e.fMask.blankChar else: DefaultBlankChar
func blankCharText*(e: MaskEdit): string = $e.blankChar

proc editText*(e: MaskEdit): string = Edit(e).text

proc `editMask=`*(e: MaskEdit, spec: string) =
  if spec.len == 0:
    e.fHasMask = false
    e.fMask = MaskModel()
    e.fMaskUndo.setLen(0)
    e.fMaskRedo.setLen(0)
    return
  let parsed = parseMask(spec)
  e.fMask = parsed
  e.fHasMask = parsed.valid
  e.fMaskUndo.setLen(0)
  e.fMaskRedo.setLen(0)
  if e.hasActiveMask:
    e.syncDisplay(e.fMask.firstEditable, notify = false)

proc text*(e: MaskEdit): string =
  if e.hasActiveMask: e.fMask.storedText else: Edit(e).text

proc `text=`*(e: MaskEdit, v: string) =
  if e.hasActiveMask:
    e.fMaskUndo.setLen(0)
    e.fMaskRedo.setLen(0)
    e.fMask.setText(v)
    e.syncDisplay(e.fMask.firstEditable, notify = true, done = true)
  else:
    Edit(e).text = v

method hasValue*(e: MaskEdit): bool = true
method valueText*(e: MaskEdit): string = e.text
method setValueText*(e: MaskEdit, s: string): bool =
  e.text = s
  true

# ------------------------------------------------------------------ editing

method pasteText*(e: MaskEdit, s: string) =
  if not e.hasActiveMask:
    procCall pasteText(Edit(e), s)
    return
  if e.readOnly or s.len == 0: return
  var src = s
  if e.onPaste != nil:
    var allow = true
    e.onPaste(e, src, allow)
    if not allow or src.len == 0: return
  var clean = newStringOfCap(src.len)
  var i = 0
  while i < src.len:
    if src[i] in {'\r', '\n', '\t'}:
      if src[i] == '\r' and i + 1 < src.len and src[i + 1] == '\n': inc i
      clean.add ' '
    else: clean.add src[i]
    inc i
  let prev = e.fMask.snapshot
  var startSlot = e.fMask.slotOfByteIndex(e.selStart)
  let endSlot = e.fMask.slotOfByteIndex(e.selStart + e.selLength)
  if endSlot > startSlot:
    discard e.fMask.blankRange(startSlot, endSlot)
  let res = e.fMask.insertAt(startSlot, clean)
  if e.fMask.snapshot != prev:
    e.pushMaskUndo(prev)
    e.syncDisplay(res.newSlot, notify = true, done = false)
  else:
    e.caretPos = e.fMask.byteIndexOfSlot(res.newSlot)

method doKeyPress*(e: MaskEdit, text: var string) =
  if not e.hasActiveMask:
    procCall doKeyPress(Edit(e), text)
    return
  if e.readOnly or text.len == 0:
    text = ""
    return
  let prev = e.fMask.snapshot
  let startSlot = e.fMask.slotOfByteIndex(e.selStart)
  let endSlot = e.fMask.slotOfByteIndex(e.selStart + e.selLength)
  if endSlot > startSlot:
    discard e.fMask.blankRange(startSlot, endSlot)
  let res = e.fMask.insertAt(startSlot, text)
  text = ""
  if e.fMask.snapshot != prev:
    e.pushMaskUndo(prev)
    e.syncDisplay(res.newSlot, notify = true, done = false)
  else:
    e.caretPos = e.fMask.byteIndexOfSlot(res.newSlot)

method doKeyDown*(e: MaskEdit, key: var Key, shift: ShiftState) =
  if not e.hasActiveMask:
    procCall doKeyDown(Edit(e), key, shift)
    return
  let ctrl = ssCtrl in shift
  let shf = ssShift in shift
  if ssAlt in shift or ssSuper in shift:
    procCall doKeyDown(Edit(e), key, shift)
    return

  if ctrl and key == 'z'.key and not shf:
    if not e.readOnly and e.fMaskUndo.len > 0:
      e.fMaskRedo.add e.fMask.snapshot
      e.fMask.restore(e.fMaskUndo.pop())
      e.syncDisplay(e.fMask.firstEditable, notify = true, done = false)
    key = Key(0)
    return
  if ctrl and (key == 'y'.key or (key == 'z'.key and shf)):
    if not e.readOnly and e.fMaskRedo.len > 0:
      e.fMaskUndo.add e.fMask.snapshot
      e.fMask.restore(e.fMaskRedo.pop())
      e.syncDisplay(e.fMask.firstEditable, notify = true, done = false)
    key = Key(0)
    return
  if ctrl and key == 'x'.key:
    if not e.readOnly and e.selLength > 0:
      e.copyToClipboard()
      let prev = e.fMask.snapshot
      let a = e.fMask.slotOfByteIndex(e.selStart)
      let b = e.fMask.slotOfByteIndex(e.selStart + e.selLength)
      if e.fMask.blankRange(a, b):
        e.pushMaskUndo(prev)
        e.syncDisplay(e.fMask.nextEditable(a), notify = true, done = false)
    key = Key(0)
    return
  if key == keyBackspace:
    if not e.readOnly:
      let prev = e.fMask.snapshot
      if e.selLength > 0:
        let a = e.fMask.slotOfByteIndex(e.selStart)
        let b = e.fMask.slotOfByteIndex(e.selStart + e.selLength)
        if e.fMask.blankRange(a, b):
          e.pushMaskUndo(prev)
        e.syncDisplay(e.fMask.nextEditable(a), notify = true, done = false)
      else:
        let cur = e.fMask.slotOfByteIndex(e.caretPos)
        let res = e.fMask.deleteBack(cur)
        if res.changed:
          e.pushMaskUndo(prev)
        e.syncDisplay(res.newSlot, notify = true, done = false)
    key = Key(0)
    return
  if key == keyDelete:
    if not e.readOnly:
      let prev = e.fMask.snapshot
      if e.selLength > 0:
        let a = e.fMask.slotOfByteIndex(e.selStart)
        let b = e.fMask.slotOfByteIndex(e.selStart + e.selLength)
        if e.fMask.blankRange(a, b):
          e.pushMaskUndo(prev)
        e.syncDisplay(e.fMask.nextEditable(a), notify = true, done = false)
      else:
        let cur = e.fMask.slotOfByteIndex(e.caretPos)
        if e.fMask.deleteFwd(cur):
          e.pushMaskUndo(prev)
        e.syncDisplay(e.fMask.nextEditable(cur), notify = true, done = false)
    key = Key(0)
    return
  if key == keyLeft and not shf and not ctrl:
    let cur = e.fMask.slotOfByteIndex(e.caretPos)
    let prev = e.fMask.prevEditable(cur)
    if prev >= 0: e.caretPos = e.fMask.byteIndexOfSlot(prev)
    key = Key(0)
    return
  if key == keyRight and not shf and not ctrl:
    let cur = e.fMask.slotOfByteIndex(e.caretPos)
    let nxt = e.fMask.nextEditable(cur + 1)
    e.caretPos = e.fMask.byteIndexOfSlot(nxt)
    key = Key(0)
    return
  if key == keyHome and not shf:
    e.caretPos = e.fMask.byteIndexOfSlot(e.fMask.firstEditable)
    key = Key(0)
    return
  if key == keyEnd and not shf:
    let last = e.fMask.lastEditable
    e.caretPos = e.fMask.byteIndexOfSlot(if last >= 0: last + 1 else: e.fMask.slots.len)
    key = Key(0)
    return

  procCall doKeyDown(Edit(e), key, shift)

method editChanged*(e: MaskEdit, byCode: bool) =
  if e.fInSync: return
  procCall editChanged(Edit(e), byCode)

# -------------------------------------------------------------- construction

proc initMaskEdit*(e: MaskEdit, owner: Component = nil) =
  e.initEdit(owner)

proc newMaskEdit*(parent: Container = nil, editMask = "",
                  left = 0'f32, top = 0'f32,
                  width = 160'f32, height = -1'f32): MaskEdit {.discardable.} =
  new result
  result.initMaskEdit(parent)
  if editMask.len > 0:
    result.editMask = editMask
  placeControl(result, parent, left, top, width, height)
