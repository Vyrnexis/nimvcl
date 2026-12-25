## `TaskDialog` (Delphi's `TTaskDialog`): a non-visual component for rich modal
## confirmation and choice dialogs with a large main instruction, body text,
## optional custom buttons (`&` mnemonics supported), common buttons, an
## expandable details section, and a verification checkbox ("Don't ask again").
##
## Reuses the layout constants, icon painter, and common-button helpers from
## `controls/dialogs`.

import std/math
import ../core/[component, form]
import ../dsl/formmacro
import ../platform/window
import ./[common, label, button, checkbox, paintbox, scrollbox, dialogs]

type
  TaskDialogIcon* = enum
    tdiNone, tdiInformation, tdiWarning, tdiError, tdiConfirmation

  TaskDialogEvent* = proc(sender: TaskDialog)

  TaskDialog* = ref object of Component
    fCaption: string
    fTitle: string
    fText: string
    fMainIcon: TaskDialogIcon
    fCommonButtons: MsgDlgButtons
    fButtons: seq[string]
    fDefaultButton: int
    fVerificationText: string
    fVerificationChecked: bool
    fExpandedText: string
    fButtonIndex: int
    fModalResult: ModalResult
    onVerificationClick*: TaskDialogEvent

# ----------------------------------------------------------------- properties

func caption*(d: TaskDialog): string = d.fCaption
proc `caption=`*(d: TaskDialog, v: string) = d.fCaption = v

func title*(d: TaskDialog): string = d.fTitle
proc `title=`*(d: TaskDialog, v: string) = d.fTitle = v

func text*(d: TaskDialog): string = d.fText
proc `text=`*(d: TaskDialog, v: string) = d.fText = v

func mainIcon*(d: TaskDialog): TaskDialogIcon = d.fMainIcon
proc `mainIcon=`*(d: TaskDialog, v: TaskDialogIcon) = d.fMainIcon = v

func commonButtons*(d: TaskDialog): MsgDlgButtons = d.fCommonButtons
proc `commonButtons=`*(d: TaskDialog, v: MsgDlgButtons) = d.fCommonButtons = v

func buttons*(d: TaskDialog): seq[string] = d.fButtons
proc `buttons=`*(d: TaskDialog, v: seq[string]) = d.fButtons = v

func defaultButton*(d: TaskDialog): int = d.fDefaultButton
proc `defaultButton=`*(d: TaskDialog, v: int) = d.fDefaultButton = v

func verificationText*(d: TaskDialog): string = d.fVerificationText
proc `verificationText=`*(d: TaskDialog, v: string) = d.fVerificationText = v

func verificationChecked*(d: TaskDialog): bool = d.fVerificationChecked
proc `verificationChecked=`*(d: TaskDialog, v: bool) = d.fVerificationChecked = v

func expandedText*(d: TaskDialog): string = d.fExpandedText
proc `expandedText=`*(d: TaskDialog, v: string) = d.fExpandedText = v

func buttonIndex*(d: TaskDialog): int = d.fButtonIndex
  ## Index of the clicked custom button after `execute()`, or -1 otherwise.

func modalResult*(d: TaskDialog): ModalResult = d.fModalResult
  ## `ModalResult` produced by the last `execute()` call.

# ------------------------------------------------------------------- helpers

func toMsgDlgType(icon: TaskDialogIcon): MsgDlgType =
  case icon
  of tdiNone, tdiInformation: mtInformation
  of tdiWarning: mtWarning
  of tdiError: mtError
  of tdiConfirmation: mtConfirmation

# ----------------------------------------------------------------- dialog form

const
  MinTaskDlgWidth = 340'f32
  DetailsGap = 10'f32

form TaskDlgForm:
  borderStyle = bsSingle
  position = poScreenCenter
  var ownerDlg: TaskDialog
  var iconKind: TaskDialogIcon
  var hasDetails: bool
  var detailsExpanded: bool
  var chosenIndex*: int
  var customButtons*: seq[Button]
  var commonButtonList*: seq[Button]
  var textBox*, detailsBox*: ScrollBox    # made when the text is too tall for the display
  var initialFocusSet: bool
  PaintBox iconBox:
    width = IconSize; height = IconSize
    onPaint = proc(sender: Control, canvas: Canvas) =
      let d = TaskDlgForm(sender.parent)
      if d != nil and d.iconKind != tdiNone:
        canvas.drawDlgIcon(sender.clientRect, sender.theme, toMsgDlgType(d.iconKind))
  Label titleLbl:
    autoSize = false
    wordWrap = true
    layout = vaTop
  Label bodyLbl:
    autoSize = false
    wordWrap = true
    layout = vaTop
  Label detailsLbl:
    autoSize = false
    wordWrap = true
    layout = vaTop
    visible = false
  Button detailsBtn:
    caption = "Details"
    visible = false
  CheckBox verifyCheck:
    visible = false

  proc scrollKey(self: TaskDlgForm, key: var Key) =
    let b = if self.detailsExpanded and self.detailsBox != nil: self.detailsBox
            else: self.textBox
    if b == nil: return
    let page = b.viewport.h - 24
    let by =
      if key == keyUp: -24'f32
      elif key == keyDown: 24'f32
      elif key == keyPageUp: -page
      elif key == keyPageDown: page
      else: return
    b.scrollBy(0, by)
    key = Key(0)

  proc placeText(self: TaskDlgForm, box: var ScrollBox, lbl: Label,
                 x, y, w, h, full: float32) =
    ## Shows `h` of the `full` height of `lbl`, in a scroll box when that is less.
    if box == nil and h < full:
      box = newScrollBox(self)
      lbl.parent = box
      self.keyPreview = true
      self.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
        TaskDlgForm(s).scrollKey(key)
    if box == nil: lbl.setBounds(x, y, w, h)
    else:                             # stays once it is there
      box.visible = true
      box.setBounds(x, y, w + DefaultScrollBarSize, h)
      lbl.setBounds(0, 0, w, full)

  proc fit(self: TaskDlgForm) =
    let t = self.theme
    self.titleLbl.font = font(size = 15, style = {fsBold})
    self.titleLbl.fontColor = t.accent
    let showIcon = self.iconKind != tdiNone
    self.iconBox.visible = showIcon
    let iconW = if showIcon: IconSize + 16'f32 else: 0'f32

    var rowW = 0'f32
    for b in self.customButtons:
      b.width = max(88'f32, self.textWidth(b.caption, b.font) + 32)
      b.height = BtnHeight
      rowW += b.width
    for b in self.commonButtonList:
      b.width = max(88'f32, self.textWidth(b.caption, b.font) + 32)
      b.height = BtnHeight
      rowW += b.width
    let totalBtns = self.customButtons.len + self.commonButtonList.len
    rowW += BtnGap * float32(max(totalBtns - 1, 0))

    let detailsBtnW =
      if self.hasDetails:
        max(96'f32, self.textWidth(self.detailsBtn.caption, self.detailsBtn.font) + 28)
      else: 0'f32
    let footerLeftW = if self.hasDetails: detailsBtnW + 16'f32 else: 0'f32

    var textW = MaxTextWidth
    var titleH = 0'f32
    var bodyH = 0'f32
    var detailsH = 0'f32
    if self.canMeasure:
      if self.titleLbl.caption.len > 0:
        let ts = self.titleLbl.measure(self.titleLbl.caption, self.titleLbl.font, MaxTextWidth)
        textW = max(min(ceil(ts.w) + 2, MaxTextWidth), 80'f32)
        titleH = ceil(ts.h)
      if self.bodyLbl.caption.len > 0:
        let bs = self.bodyLbl.measure(self.bodyLbl.caption, self.bodyLbl.font, MaxTextWidth)
        textW = max(textW, min(ceil(bs.w) + 2, MaxTextWidth))
        bodyH = ceil(bs.h)
      if self.detailsExpanded and self.detailsLbl.caption.len > 0:
        let ds = self.detailsLbl.measure(self.detailsLbl.caption, self.detailsLbl.font, MaxTextWidth)
        textW = max(textW, min(ceil(ds.w) + 2, MaxTextWidth))
        detailsH = ceil(ds.h)
    else:
      if self.titleLbl.caption.len > 0: titleH = 24'f32
      if self.bodyLbl.caption.len > 0: bodyH = 20'f32
      if self.detailsExpanded and self.detailsLbl.caption.len > 0: detailsH = 20'f32
    textW = max(textW, 120'f32)

    let verifyH = if self.verifyCheck.visible: 24'f32 else: 0'f32
    let titleGap = if titleH > 0 and bodyH > 0: 8'f32 else: 0'f32
    let detailsExtra = if self.detailsExpanded and detailsH > 0: DetailsGap + detailsH else: 0'f32
    let verifyExtra = if verifyH > 0: 12'f32 + verifyH else: 0'f32
    let fullBodyH = bodyH
    let fullDetailsH = detailsH
    # what the body and the details may take together; the details give way first
    let room = max(self.maxFormHeight - 2 * DlgPad - titleH - titleGap - verifyExtra -
                   (if detailsExtra > 0: DetailsGap else: 0'f32) - 20'f32 - BtnHeight, 96'f32)
    if bodyH + detailsH > room:
      if detailsH > 0: bodyH = min(bodyH, max(room / 2, room - detailsH))
      else: bodyH = room
      detailsH = min(detailsH, room - bodyH)
    let scrolls = bodyH < fullBodyH or detailsH < fullDetailsH

    let boxW = if scrolls: textW + DefaultScrollBarSize else: textW
    let contentW = max(iconW + boxW, footerLeftW + rowW)
    let w = max(contentW + 2 * DlgPad, MinTaskDlgWidth)
    let availTextW = w - 2 * DlgPad - iconW - (if scrolls: DefaultScrollBarSize else: 0'f32)

    let tx = DlgPad + iconW
    var ty = DlgPad
    if showIcon:
      self.iconBox.setBounds(DlgPad, DlgPad, IconSize, IconSize)
    if titleH > 0:
      self.titleLbl.visible = true
      self.titleLbl.setBounds(tx, ty, max(availTextW, textW), titleH)
      ty += titleH + titleGap
    else:
      self.titleLbl.visible = false
    if bodyH > 0:
      self.bodyLbl.visible = true
      self.placeText(self.textBox, self.bodyLbl, tx, ty, max(availTextW, textW), bodyH, fullBodyH)
      ty += bodyH
    else:
      self.bodyLbl.visible = false

    let minContentBottom = if showIcon: DlgPad + IconSize else: ty
    var y = max(ty, minContentBottom)

    if self.detailsExpanded and detailsH > 0:
      y += DetailsGap
      self.detailsLbl.visible = true
      self.placeText(self.detailsBox, self.detailsLbl, tx, y, max(availTextW, textW),
                     detailsH, fullDetailsH)
      y += detailsH
    else:
      self.detailsLbl.visible = false
      if self.detailsBox != nil: self.detailsBox.visible = false

    if self.verifyCheck.visible:
      y += 12'f32
      self.verifyCheck.setBounds(DlgPad, y, w - 2 * DlgPad, verifyH)
      y += verifyH

    let by = y + 20'f32
    if self.hasDetails:
      self.detailsBtn.visible = true
      self.detailsBtn.setBounds(DlgPad, by, detailsBtnW, BtnHeight)
    else:
      self.detailsBtn.visible = false

    var bx = w - DlgPad - rowW
    for b in self.customButtons:
      b.setBounds(bx, by, b.width, BtnHeight)
      bx += b.width + BtnGap
    for b in self.commonButtonList:
      b.setBounds(bx, by, b.width, BtnHeight)
      bx += b.width + BtnGap

    self.setBounds(self.left, self.top, w, by + BtnHeight + DlgPad - 4)
    if self.win != nil and self.visible: discard self.win.clampToDisplay()

    if not self.initialFocusSet:
      self.initialFocusSet = true
      for b in self.customButtons:
        if b.isDefault:
          self.activeControl = b
          return
      for b in self.commonButtonList:
        if b.isDefault:
          self.activeControl = b
          return

  proc setup(self: TaskDlgForm, d: TaskDialog) =
    self.ownerDlg = d
    self.iconKind = d.fMainIcon
    self.chosenIndex = -1
    self.detailsExpanded = false
    self.hasDetails = d.fExpandedText.len > 0
    self.customButtons = @[]
    self.commonButtonList = @[]

    let cap =
      if d.fCaption.len > 0: d.fCaption
      elif d.fMainIcon != tdiNone: defaultCaption(toMsgDlgType(d.fMainIcon))
      else: "Message"
    self.caption = cap
    self.titleLbl.caption = d.fTitle
    self.bodyLbl.caption = d.fText
    self.detailsLbl.caption = d.fExpandedText
    self.detailsLbl.visible = false

    if self.hasDetails:
      self.detailsBtn.visible = true
      self.detailsBtn.caption = "Details"
      self.detailsBtn.onClick = proc(sender: Control) =
        let frm = TaskDlgForm(sender.parent)
        if frm == nil: return
        frm.detailsExpanded = not frm.detailsExpanded
        frm.detailsBtn.caption = if frm.detailsExpanded: "Hide details" else: "Details"
        frm.detailsLbl.visible = frm.detailsExpanded
        frm.fit()

    if d.fVerificationText.len > 0:
      self.verifyCheck.visible = true
      self.verifyCheck.caption = d.fVerificationText
      self.verifyCheck.checked = d.fVerificationChecked
      self.verifyCheck.onClick = proc(sender: Control) =
        let frm = TaskDlgForm(sender.parent)
        if frm == nil or frm.ownerDlg == nil: return
        let td = frm.ownerDlg
        td.fVerificationChecked = frm.verifyCheck.checked
        let h = td.onVerificationClick
        if h != nil: h(td)

    var defSet = false
    for i, label in d.fButtons:
      let btn = newButton(self, label)
      btn.tag = i
      btn.modalResult = mrNone
      if i == d.fDefaultButton:
        btn.isDefault = true
        defSet = true
      btn.onClick = proc(sender: Control) =
        let frm = TaskDlgForm(sender.parent)
        if frm == nil: return
        frm.chosenIndex = sender.tag
        frm.modalResult = mrOk
      self.customButtons.add btn

    if d.fCommonButtons != {}:
      let list = orderedButtons(d.fCommonButtons)
      let escBtn = escapeButton(d.fCommonButtons)
      for i, b in list:
        let btn = newButton(self, btnCaption(b))
        btn.modalResult = dlgResult(b)
        btn.tag = ord(b)
        if not defSet and i == 0:
          btn.isDefault = true
          defSet = true
        btn.isCancel = (b == escBtn)
        btn.onClick = proc(sender: Control) =
          let frm = TaskDlgForm(sender.parent)
          if frm != nil: frm.chosenIndex = -1
        self.commonButtonList.add btn
    elif self.customButtons.len == 0:
      # Fallback so the dialog always has an OK button.
      let btn = newButton(self, btnCaption(mbOK))
      btn.modalResult = mrOk
      btn.isDefault = true
      btn.isCancel = true
      btn.tag = ord(mbOK)
      self.commonButtonList.add btn

    # Ensure Escape cancels even when there are only custom buttons (no cancel button).
    var hasCancel = false
    for b in self.commonButtonList:
      if b.isCancel:
        hasCancel = true
        break
    if not hasCancel:
      let dlgForm = self
      self.addKeyHandler("taskdlg-escape", proc(key: var Key, shift: ShiftState) =
        if key == keyEscape and shift * {ssCtrl, ssAlt, ssSuper} == {}:
          key = Key(0)
          dlgForm.chosenIndex = -1
          dlgForm.modalResult = mrCancel
      , onRepeat = false)

  onShow: TaskDlgForm(sender).fit()

proc newTaskDialogForm*(d: TaskDialog): TaskDlgForm =
  ## Builds the `TaskDlgForm` without showing it (headless tests, screenshots).
  result = newTaskDlgForm()
  result.setup(d)

proc execute*(d: TaskDialog): bool =
  ## Shows the task dialog modally. Returns `false` when cancelled (Cancel
  ## button, Escape, or closing the window), `true` otherwise. Updates
  ## `buttonIndex` (custom button index, or -1) and `modalResult`.
  result = false
  if d == nil: return false
  d.fButtonIndex = -1
  d.fModalResult = mrNone
  let frm = newTaskDialogForm(d)
  try:
    let mr = frm.showModal()
    d.fModalResult = mr
    if d.fVerificationText.len > 0:
      d.fVerificationChecked = frm.verifyCheck.checked
    if mr == mrCancel or mr == mrNone:
      d.fButtonIndex = -1
      result = false
    else:
      d.fButtonIndex = frm.chosenIndex
      result = true
  finally:
    frm.removeKeyHandler("taskdlg-escape")
    frm.ownerDlg = nil
    frm.freeWindow()

proc initTaskDialog*(d: TaskDialog, owner: Component = nil) =
  d.initComponent(owner)
  d.fMainIcon = tdiInformation
  d.fCommonButtons = {mbOK}
  d.fButtons = @[]
  d.fDefaultButton = 0
  d.fButtonIndex = -1
  d.fModalResult = mrNone

proc newTaskDialog*(owner: Component = nil): TaskDialog {.discardable.} =
  new result
  result.initTaskDialog(owner)

proc taskDlg*(title, text: string, buttons: openArray[string],
              caption = "", mainIcon = tdiInformation,
              defaultButton = 0): int =
  ## Short helper: shows a task dialog with custom button captions and returns
  ## the clicked button's index, or -1 when cancelled.
  result = -1
  let d = newTaskDialog()
  d.caption = caption
  d.title = title
  d.text = text
  d.mainIcon = mainIcon
  d.commonButtons = {}
  d.buttons = @buttons
  d.defaultButton = defaultButton
  if d.execute():
    result = d.buttonIndex
