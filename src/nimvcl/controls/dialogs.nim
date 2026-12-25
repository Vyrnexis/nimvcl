## Standard dialogs.
##
## Message dialogs (drawn by us, built with the `form` macro, shown with
## `showModal` and centred on the active form):
##
## * `showMessage(text)`: OK only, no icon.
## * `messageDlg(text, dlgType, buttons, defaultButton, title)`: returns the
##   `ModalResult` of the pressed button (`mrYes mrNo mrOk mrCancel mrAbort
##   mrRetry mrIgnore`). The icon (a coloured circle + glyph) follows
##   `dlgType`; the text wraps and the dialog sizes itself to it within a
##   maximum width. Buttons are shown in the order Yes, No, OK, Abort, Retry,
##   Ignore, Cancel. `defaultButton` (when not in `buttons`: the first one) is
##   focused and answers Enter. Esc / the window close button give the "escape"
##   answer: Cancel, else No, else the only button, else Abort, else
##   `mrCancel`.
## * `inputQuery(caption, prompt, value: var string): bool` (true = OK, `value`
##   updated), `inputQuery(caption, fields: var seq[InputField], validate): bool`
##   for several fields with optional validation, `inputPassword(caption, prompt,
##   value: var string): bool`, and `inputBox(caption, prompt, default): string`
##   (the default when cancelled).
##
## File dialogs use SDL's native ones (platform/dialogs.nim), which are
## asynchronous and report from any thread; results are marshalled to the UI
## thread through `runOnUi`.
##
## * `OpenDialog`, `SaveDialog`, `SelectFolderDialog` components with `title`,
##   `initialDir`, `filters` (`@[("Images", "png;jpg"), ("All", "*")]`) and
##   `multiSelect`.
## * `execute(onDone)`: starts the dialog and returns at once; `onDone(ok,
##   files)` runs later on the UI thread. `files` / `fileName` are set too.
## * `executeModal(): bool`: runs a nested modal loop (`runModalLoop`: the
##   input of the application's forms is gated) until the dialog reports, then
##   returns ok.
##
## An error inside a handler of a modal dialog is handled like any other (see
## `Application.onException`): it is shown and the dialog carries on, so tests
## that drive dialogs should set `Application.reraiseErrors = true`.

import std/[tables, os, strutils]
import ../core/[form, application]
import ../platform/dialogs
from ../platform/window import displayUsableBounds, coordScale
import ../dsl/formmacro
import ./[common, label, button, edit, paintbox, scrollbox]

export dialogs.FileDialogRequest, dialogs.FileDialogKind

type
  MsgDlgType* = enum mtInformation, mtWarning, mtError, mtConfirmation
  MsgDlgBtn* = enum mbYes, mbNo, mbOK, mbCancel, mbAbort, mbRetry, mbIgnore
  MsgDlgButtons* = set[MsgDlgBtn]

const
  DlgPad* = 20'f32
  IconSize* = 40'f32
  MaxTextWidth* = 360'f32
  BtnGap* = 8'f32
  BtnHeight* = 28'f32

# ------------------------------------------------------------- helpers

func dlgResult*(b: MsgDlgBtn): ModalResult =
  case b
  of mbYes: mrYes
  of mbNo: mrNo
  of mbOK: mrOk
  of mbCancel: mrCancel
  of mbAbort: mrAbort
  of mbRetry: mrRetry
  of mbIgnore: mrIgnore

func btnCaption*(b: MsgDlgBtn): string =
  case b
  of mbYes: "Yes"
  of mbNo: "No"
  of mbOK: "OK"
  of mbCancel: "Cancel"
  of mbAbort: "Abort"
  of mbRetry: "Retry"
  of mbIgnore: "Ignore"

func orderedButtons*(bs: MsgDlgButtons): seq[MsgDlgBtn] =
  result = @[]
  for b in [mbYes, mbNo, mbOK, mbAbort, mbRetry, mbIgnore, mbCancel]:
    if b in bs: result.add b

func escapeButton*(bs: MsgDlgButtons): MsgDlgBtn =
  ## The button Esc (and closing the window) answers for; see the module doc.
  if mbCancel in bs: mbCancel
  elif mbNo in bs: mbNo
  elif bs.card == 1: orderedButtons(bs)[0]
  elif mbAbort in bs: mbAbort
  else: mbCancel

func defaultCaption*(t: MsgDlgType): string =
  case t
  of mtInformation: "Information"
  of mtWarning: "Warning"
  of mtError: "Error"
  of mtConfirmation: "Confirm"

proc drawDlgIcon*(c: Canvas, r: RectF, t: Theme, kind: MsgDlgType) =
  ## The message icon: a coloured disc with a white glyph.
  let col =
    case kind
    of mtInformation: t.accent
    of mtWarning: hex"#e8a317"
    of mtError: t.danger
    of mtConfirmation: hex"#16a34a"
  c.fillEllipse(r, col)
  let white = clWhite
  case kind
  of mtError:
    let m = r.w * 0.3
    c.line(r.x + m, r.y + m, r.right - m, r.bottom - m, white, 3)
    c.line(r.right - m, r.y + m, r.x + m, r.bottom - m, white, 3)
  else:
    let g = case kind
            of mtInformation: "i"
            of mtWarning: "!"
            else: "?"
    c.textRect(g, font(size = r.h * 0.6, style = {fsBold}), r, white, taCenter, vaCenter)

# ------------------------------------------------------------ message form

proc maxFormHeight*(f: Form): float32 =
  ## The height a dialog may take on its display, room for the title bar left.
  if f.win != nil:
    let d = f.win.displayUsableBounds
    if d.ok and d.h > 0: return max(floor(d.h / f.win.coordScale * 0.9), 200)
  600

form MsgDlgForm:
  borderStyle = bsSingle
  position = poScreenCenter
  var kind: MsgDlgType
  var showIcon: bool
  var buttonSet: MsgDlgButtons
  var buttonList: seq[Button]
  var textBox: ScrollBox            # holds `msg` when it is too tall for the display
  PaintBox iconBox:
    width = IconSize; height = IconSize
    onPaint = proc(sender: Control, canvas: Canvas) =
      let d = MsgDlgForm(sender.parent)
      canvas.drawDlgIcon(sender.clientRect, sender.theme, d.kind)
  Label msg:
    autoSize = false
    wordWrap = true
    layout = vaTop
  proc setup(self: MsgDlgForm, text: string, kind: MsgDlgType, showIcon: bool,
             buttons: MsgDlgButtons, default: MsgDlgBtn) =
    self.kind = kind
    self.showIcon = showIcon
    self.buttonSet = buttons
    self.msg.caption = text
    self.iconBox.visible = showIcon
    let list = orderedButtons(buttons)
    let defBtn = if default in buttons: default else: list[0]
    let escBtn = escapeButton(buttons)
    for b in list:
      let btn = newButton(self, btnCaption(b))
      btn.modalResult = dlgResult(b)
      btn.isDefault = b == defBtn
      btn.isCancel = b == escBtn
      btn.tag = ord(b)
      self.buttonList.add btn
      if b == defBtn: self.activeControl = btn
  proc fit(self: MsgDlgForm) =
    ## Sizes and arranges everything (needs the window, so it runs on show).
    var rowW = 0'f32
    for b in self.buttonList:
      b.width = max(88'f32, self.textWidth(b.caption, b.font) + 32)
      b.height = BtnHeight
      rowW += b.width
    rowW += BtnGap * float32(max(self.buttonList.len - 1, 0))
    let iconW = if self.showIcon: IconSize + 16 else: 0'f32
    var textW = MaxTextWidth
    var textH = 0'f32
    if self.canMeasure:
      let sz = self.msg.measure(self.msg.caption, self.msg.font, MaxTextWidth)
      textW = min(ceil(sz.w) + 2, MaxTextWidth)
      textH = ceil(sz.h)
    else:
      textH = 20
    textW = max(textW, 80'f32)
    let maxTextH = self.maxFormHeight - 2 * DlgPad - 24 - BtnHeight
    let scrolls = textH > maxTextH
    let fullH = textH
    if scrolls:
      textH = maxTextH
      if self.textBox == nil:
        self.textBox = newScrollBox(self)
        self.msg.parent = self.textBox
        self.keyPreview = true
        self.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
          let b = MsgDlgForm(s).textBox
          let page = b.viewport.h - 24
          let by =
            if key == keyUp: -24'f32
            elif key == keyDown: 24'f32
            elif key == keyPageUp: -page
            elif key == keyPageDown: page
            else: return
          b.scrollBy(0, by)
          key = Key(0)
    let boxW = if scrolls: textW + DefaultScrollBarSize else: textW
    let contentW = max(iconW + boxW, rowW)
    let w = max(contentW + 2 * DlgPad, 280'f32)
    let topH = max(if self.showIcon: IconSize else: 0'f32, textH)
    self.iconBox.setBounds(DlgPad, DlgPad, IconSize, IconSize)
    let textRect = rectF(DlgPad + iconW, DlgPad + floor((topH - textH) / 2), boxW, textH)
    if scrolls:
      self.textBox.setBounds(textRect.x, textRect.y, textRect.w, textRect.h)
      self.msg.setBounds(0, 0, textW, fullH)
    else:
      self.msg.setBounds(textRect.x, textRect.y, textRect.w, textRect.h)
    let by = DlgPad + topH + 24
    var x = w - DlgPad - rowW
    for b in self.buttonList:
      b.setBounds(x, by, b.width, BtnHeight)
      x += b.width + BtnGap
    self.setBounds(self.left, self.top, w, by + BtnHeight + DlgPad - 4)
  onShow: MsgDlgForm(sender).fit()

proc runMessageDlg(text: string, kind: MsgDlgType, showIcon: bool,
                   buttons: MsgDlgButtons, default: MsgDlgBtn,
                   title: string): ModalResult =
  let bs = if buttons == {}: {mbOK} else: buttons
  let d = newMsgDlgForm()
  d.caption = if title.len > 0: title else: defaultCaption(kind)
  d.setup(text, kind, showIcon, bs, default)
  try:
    result = d.showModal()
  finally:
    d.freeWindow()
  if result == mrCancel: result = dlgResult(escapeButton(bs))

proc messageDlg*(text: string, dlgType = mtInformation, buttons: MsgDlgButtons = {mbOK},
                 defaultButton = mbOK, title = ""): ModalResult {.discardable.} =
  ## Modal message box; see the module comment.
  runMessageDlg(text, dlgType, true, buttons, defaultButton, title)

proc showMessage*(text: string) =
  ## OK-only message without an icon.
  discard runMessageDlg(text, mtInformation, false, {mbOK}, mbOK, "Message")

proc newMessageDlg*(text: string, dlgType = mtInformation,
                    buttons: MsgDlgButtons = {mbOK}, defaultButton = mbOK,
                    title = ""): MsgDlgForm =
  ## The dialog form without showing it (headless screenshots, tests).
  let bs = if buttons == {}: {mbOK} else: buttons
  result = newMsgDlgForm()
  result.caption = if title.len > 0: title else: defaultCaption(dlgType)
  result.setup(text, dlgType, true, bs, defaultButton)

# --------------------------------------------------------------- input form

form InputDlgForm:
  borderStyle = bsSingle
  position = poScreenCenter
  Label promptLbl:
    autoSize = false
    wordWrap = true
  Edit input:
    autoSelect = true
  Button okBtn:
    caption = "OK"
    isDefault = true
    modalResult = mrOk
  Button cancelBtn:
    caption = "Cancel"
    isCancel = true
    modalResult = mrCancel
  proc fit(self: InputDlgForm) =
    let w = 380'f32
    let innerW = w - 2 * DlgPad
    var ph = 20'f32
    if self.canMeasure:
      ph = ceil(self.promptLbl.measure(self.promptLbl.caption, self.promptLbl.font, innerW).h)
      ph = min(ph, self.maxFormHeight - 2 * DlgPad - 30 - 28 - BtnHeight)
    self.promptLbl.setBounds(DlgPad, DlgPad, innerW, ph)
    let ey = DlgPad + ph + 10
    self.input.setBounds(DlgPad, ey, innerW, 28)
    let by = ey + 28 + 20
    self.cancelBtn.setBounds(w - DlgPad - 88, by, 88, BtnHeight)
    self.okBtn.setBounds(w - DlgPad - 88 * 2 - BtnGap, by, 88, BtnHeight)
    self.setBounds(self.left, self.top, w, by + BtnHeight + DlgPad - 4)
    self.activeControl = self.input
    self.input.selectAll()
  onShow: InputDlgForm(sender).fit()

proc newInputDlg*(caption, prompt, value: string): InputDlgForm =
  ## The input dialog form without showing it.
  result = newInputDlgForm()
  result.caption = caption
  result.promptLbl.caption = prompt
  result.input.text = value

proc inputQuery*(caption, prompt: string, value: var string): bool =
  ## Asks for a line of text; true (and `value` updated) when OK was pressed.
  let d = newInputDlg(caption, prompt, value)
  try:
    if d.showModal() == mrOk:
      value = d.input.text
      result = true
  finally:
    d.freeWindow()

proc inputBox*(caption, prompt, default: string): string =
  ## Like `inputQuery` but returns the text, or `default` when cancelled.
  var v = default
  if inputQuery(caption, prompt, v): v else: default

type
  InputField* = object
    prompt*, value*: string
    password*: bool

  InputValidateProc* = proc(fields: seq[InputField]): string

const
  InputDlgWidth = 380'f32
  InputEditHeight = 28'f32
  InputPromptGap = 6'f32
  InputFieldGap = 12'f32
  InputBtnWidth = 88'f32

form MultiInputDlgForm:
  borderStyle = bsSingle
  position = poScreenCenter
  var fieldSpecs: seq[InputField]
  var promptLbls*: seq[Label]
  var edits*: seq[Edit]
  var errorLbl*: Label
  var okBtn*: Button
  var cancelBtn*: Button
  var validateProc: InputValidateProc
  var initialFocusSet: bool
  var fieldsBox: ScrollBox
  proc fit(self: MultiInputDlgForm) =
    let w = InputDlgWidth
    let innerW = w - 2 * DlgPad
    var fy = if self.fieldsBox != nil: 0'f32 else: DlgPad
    for i in 0 ..< self.edits.len:
      let p = self.promptLbls[i]
      let e = self.edits[i]
      var ph = 20'f32
      if self.canMeasure:
        ph = ceil(p.measure(p.caption, p.font, innerW).h)
      p.setBounds(if self.fieldsBox != nil: 0'f32 else: DlgPad, fy, innerW, ph)
      fy += ph + InputPromptGap
      e.setBounds(if self.fieldsBox != nil: 0'f32 else: DlgPad, fy, innerW, InputEditHeight)
      fy += InputEditHeight
      if i < self.edits.high:
        fy += InputFieldGap
    let fieldsContentH = fy - (if self.fieldsBox != nil: 0'f32 else: DlgPad)
    var errH = 0'f32
    if self.errorLbl != nil and self.errorLbl.visible:
      self.errorLbl.fontColor = self.theme.danger
      if self.canMeasure:
        errH = ceil(self.errorLbl.measure(self.errorLbl.caption, self.errorLbl.font, innerW).h)
      else:
        errH = 20'f32
      errH = clamp(errH, 18'f32, max(self.maxFormHeight / 3, 18'f32))
    let errExtra = if errH > 0: 10'f32 + errH else: 0'f32
    let maxFieldsH = max(self.maxFormHeight - 2 * DlgPad - errExtra - 20'f32 - BtnHeight, 60'f32)
    let needsScroll = fieldsContentH > maxFieldsH and self.edits.len > 0
    var bottomY = DlgPad + fieldsContentH
    if needsScroll:
      if self.fieldsBox == nil:
        self.fieldsBox = newScrollBox(self)
        for i in 0 ..< self.edits.len:
          self.promptLbls[i].parent = self.fieldsBox
          self.edits[i].parent = self.fieldsBox
      let boxW = innerW + DefaultScrollBarSize
      self.fieldsBox.setBounds(DlgPad, DlgPad, boxW, maxFieldsH)
      var sy = 0'f32
      for i in 0 ..< self.edits.len:
        let p = self.promptLbls[i]
        let e = self.edits[i]
        var ph = 20'f32
        if self.canMeasure:
          ph = ceil(p.measure(p.caption, p.font, innerW).h)
        p.setBounds(0, sy, innerW, ph)
        sy += ph + InputPromptGap
        e.setBounds(0, sy, innerW, InputEditHeight)
        sy += InputEditHeight
        if i < self.edits.high:
          sy += InputFieldGap
      bottomY = DlgPad + maxFieldsH
    elif self.fieldsBox != nil:
      self.fieldsBox.setBounds(DlgPad, DlgPad, innerW, fieldsContentH)
      bottomY = DlgPad + fieldsContentH
    if self.errorLbl != nil and self.errorLbl.visible:
      self.errorLbl.setBounds(DlgPad, bottomY + 10'f32, innerW, errH)
      bottomY += 10'f32 + errH
    let by = bottomY + 20'f32
    let formW = if needsScroll: w + DefaultScrollBarSize else: w
    self.cancelBtn.setBounds(formW - DlgPad - InputBtnWidth, by, InputBtnWidth, BtnHeight)
    self.okBtn.setBounds(formW - DlgPad - InputBtnWidth * 2 - BtnGap, by, InputBtnWidth, BtnHeight)
    self.setBounds(self.left, self.top, formW, by + BtnHeight + DlgPad - 4)
    if not self.initialFocusSet:
      self.initialFocusSet = true
      if self.edits.len > 0:
        self.activeControl = self.edits[0]
        self.edits[0].selectAll()
      else:
        self.activeControl = self.okBtn
  proc setup(self: MultiInputDlgForm, fields: seq[InputField],
             validate: InputValidateProc) =
    self.fieldSpecs = fields
    self.validateProc = validate
    self.promptLbls = @[]
    self.edits = @[]
    for f in fields:
      let p = newLabel(self, f.prompt)
      p.autoSize = false
      p.wordWrap = true
      self.promptLbls.add p
      let e = newEdit(self, f.value)
      e.autoSelect = true
      e.password = f.password
      self.edits.add e
    self.errorLbl = newLabel(self, "")
    self.errorLbl.autoSize = false
    self.errorLbl.wordWrap = true
    self.errorLbl.visible = false
    # Created after the edits so Tab walks the fields first, then OK, then Cancel.
    self.okBtn = newButton(self, "OK")
    self.okBtn.isDefault = true
    self.okBtn.modalResult = mrNone
    self.okBtn.onClick = proc(sender: Control) =
      let d = MultiInputDlgForm(sender.parent)
      if d == nil: return
      var candidate = d.fieldSpecs
      for i in 0 ..< min(candidate.len, d.edits.len):
        candidate[i].value = d.edits[i].text
      let vp = d.validateProc
      var err = ""
      if vp != nil:
        err = vp(candidate)
        if not d.visible or d.modalResult != mrNone: return   # it closed the dialog
      if err.len > 0:
        d.errorLbl.caption = err
        d.errorLbl.visible = true
        d.errorLbl.fontColor = d.theme.danger
        d.fit()
        d.modalResult = mrNone
      else:
        d.errorLbl.caption = ""
        d.errorLbl.visible = false
        d.fieldSpecs = candidate
        d.modalResult = mrOk
    self.cancelBtn = newButton(self, "Cancel")
    self.cancelBtn.isCancel = true
    self.cancelBtn.modalResult = mrCancel
  onShow: MultiInputDlgForm(sender).fit()

proc newMultiInputDlg*(caption: string, fields: seq[InputField],
                       validate: InputValidateProc = nil): MultiInputDlgForm =
  ## The multi-field input dialog form without showing it.
  result = newMultiInputDlgForm()
  result.caption = caption
  result.setup(fields, validate)

proc inputQuery*(caption: string, fields: var seq[InputField],
                 validate: InputValidateProc = nil): bool =
  ## Asks for several lines of text (with optional password masking and
  ## validation). `validate` returns an error message to keep the dialog open,
  ## or "" to accept. On Cancel `fields` is untouched.
  result = false
  let d = newMultiInputDlg(caption, fields, validate)
  try:
    if d.showModal() == mrOk:
      for i in 0 ..< min(fields.len, d.fieldSpecs.len):
        fields[i].value = d.fieldSpecs[i].value
      result = true
  finally:
    d.freeWindow()

proc inputPassword*(caption, prompt: string, value: var string): bool =
  ## Asks for a masked password; true (and `value` updated) when OK was pressed.
  result = false
  var fields = @[InputField(prompt: prompt, value: value, password: true)]
  if inputQuery(caption, fields):
    value = fields[0].value
    result = true

# -------------------------------------------------------------- file dialogs

type
  FileDialogDoneProc* = proc(ok: bool, files: seq[string])

  FileDialogBase* = ref object of Component
    title*, initialDir*: string
    filters*: seq[(string, string)]
    multiSelect*: bool
    files*: seq[string]          ## the selection of the last successful run
    fFilterIndex: int
    running: bool

  OpenDialog* = ref object of FileDialogBase
  SaveDialog* = ref object of FileDialogBase
    defaultExt*: string
      ## Added to a chosen name without an extension ("txt" or ".txt"). When the
      ## system tells which file type was selected, that type's own extension is
      ## added instead. Empty (the default): the name stays as typed.
  SelectFolderDialog* = ref object of FileDialogBase

  DoneMsg = object
    token: int
    ok: bool
    files: seq[string]
    filter: int

var
  pending: Table[int, proc(ok: bool, files: seq[string], filter: int)]   # UI thread only
  pendingOwner: Table[int, FileDialogBase]  # the dialog behind each pending token
  nextToken = 1

proc deliver(msg: DoneMsg) {.nimcall.} =
  ## UI thread: hands a result to its waiting callback.
  var cb: proc(ok: bool, files: seq[string], filter: int)
  pendingOwner.del msg.token
  if pending.pop(msg.token, cb) and cb != nil: cb(msg.ok, msg.files, msg.filter)

proc platformDone(token: int, ok: bool, files: seq[string],
                  filter = -1) {.nimcall, gcsafe.} =
  ## Called by the platform layer from ANY thread.
  runOnUi(DoneMsg(token: token, ok: ok, files: files, filter: filter), deliver)

proc retirePending() =
  ## Application shutdown: the queued replies are dropped with the UI queue, so
  ## forget every outstanding token (a late or re-initialised reply finds none),
  ## release the callbacks and let the dialogs run again.
  discardFileDialogReplies()
  for _, d in pendingOwner.pairs: d.running = false
  pendingOwner.clear()
  pending.clear()

addQueuedHook(drainFileDialogReplies)
addShutdownHook(retirePending)

func fileName*(d: FileDialogBase): string =
  if d.files.len > 0: d.files[0] else: ""

func filterIndex*(d: FileDialogBase): int = d.fFilterIndex - 1
  ## Which of `filters` the user had selected in the last successful run, from
  ## 0; -1 when the system does not tell.

func isRunning*(d: FileDialogBase): bool = d.running

proc request(d: FileDialogBase, kind: FileDialogKind): FileDialogRequest =
  result = FileDialogRequest(kind: kind, title: d.title, initialDir: d.initialDir,
                             filters: d.filters, multiSelect: d.multiSelect)
  let a = activeForm()
  if a != nil and a.hasWindow: result.parent = a.win

method accept(d: FileDialogBase, files: var seq[string]): bool {.base.} = true
  ## Last changes to a chosen selection; false turns it into a cancel.

func extensionOf(d: SaveDialog): string =
  ## The extension to add, without the dot.
  let i = d.filterIndex
  if i in 0 ..< d.filters.len:
    for ext in d.filters[i][1].split(';'):
      if ext.len > 0 and '*' notin ext: return ext.strip(trailing = false, chars = {'.'})
  d.defaultExt.strip(trailing = false, chars = {'.'})

method accept(d: SaveDialog, files: var seq[string]): bool =
  let ext = d.extensionOf
  if d.defaultExt.len == 0 or ext.len == 0 or files.len == 0: return true
  let name = extractFilename(files[0])
  if name.len == 0 or name[0] == '.' or splitFile(name).ext.len > 0: return true
  files[0] = files[0] & "." & ext
  # the system asked about the name without the extension, not about this one
  not fileExists(files[0]) or
    messageDlg(extractFilename(files[0]) & " already exists. Replace it?",
               mtConfirmation, {mbYes, mbNo}) == mrYes

proc start(d: FileDialogBase, kind: FileDialogKind, onDone: FileDialogDoneProc) =
  if d.running: return
  d.running = true
  let token = nextToken
  inc nextToken
  pendingOwner[token] = d
  pending[token] = proc(ok: bool, files: seq[string], filter: int) =
    var ok = ok
    var files = files
    try:
      if ok:
        let before = d.fFilterIndex
        d.fFilterIndex = if filter in 0 ..< d.filters.len: filter + 1 else: 0
        ok = d.accept(files)
        if not ok:
          files.setLen 0
          d.fFilterIndex = before
    finally: d.running = false
    if ok: d.files = files
    if onDone != nil: onDone(ok, files)
  try:
    showFileDialog(d.request(kind), token, platformDone)
  except Exception:
    # the platform never took the request: no callback will come
    pending.del token
    pendingOwner.del token
    d.running = false
    raise

method kind(d: FileDialogBase): FileDialogKind {.base.} = fdkOpen
method kind(d: OpenDialog): FileDialogKind = fdkOpen
method kind(d: SaveDialog): FileDialogKind = fdkSave
method kind(d: SelectFolderDialog): FileDialogKind = fdkFolder

proc execute*(d: FileDialogBase, onDone: FileDialogDoneProc = nil) =
  ## Starts the dialog (ignored while it is already running). `onDone(ok,
  ## files)` runs later on the UI thread; `ok` is false when cancelled.
  d.start(d.kind, onDone)

proc executeModal*(d: FileDialogBase): bool =
  ## Starts the dialog and runs a nested event loop until it reports.
  if d.running: return false
  var finished, accepted = false
  let token = nextToken
  d.start(d.kind, proc(ok: bool, files: seq[string]) =
    finished = true
    accepted = ok)
  try:
    runModalLoop(proc(): bool = finished)
  finally:
    if not finished:                   # the application ended (or the loop raised) first
      pending.del token                # a late answer must not reach this call
      pendingOwner.del token
      d.running = false
  result = accepted

proc newOpenDialog*(owner: Component = nil): OpenDialog {.discardable.} =
  new result
  result.initComponent(owner)
proc newSaveDialog*(owner: Component = nil): SaveDialog {.discardable.} =
  new result
  result.initComponent(owner)
proc newSelectFolderDialog*(owner: Component = nil): SelectFolderDialog {.discardable.} =
  new result
  result.initComponent(owner)

proc filterItems*(d: OpenDialog | SaveDialog): seq[string] =
  ## Lines in the form "Images|png;jpg", using SDL file filter patterns.
  result = @[]
  for (label, pattern) in d.filters: result.add label & "|" & pattern

proc `filterItems=`*(d: OpenDialog | SaveDialog, values: seq[string]) =
  var filters: seq[(string, string)]
  for line in values:
    let sep = line.find('|')
    if sep <= 0 or sep == line.high:
      raise newException(ValueError, "Expected a label and pattern, e.g. Images|png;jpg")
    filters.add (line[0 ..< sep], line[sep + 1 .. ^1])
  d.filters = filters
