## TaskDialog component and taskDlg helper (headless).

import std/[unittest, strutils]
import nimvcl/core/[types, control, form, application, theme]
import nimvcl/platform/[events, window]
import nimvcl/controls/[common, button, checkbox, label, dialogs, taskdialog, scrolling]

var savedReraise: bool

proc key(f: Form, k: Key, shift: ShiftState = {}) =
  Application.dispatch(PlatformEvent(kind: ekKeyDown, windowId: f.win.id, key: k,
                                     shift: shift))
  Application.dispatch(PlatformEvent(kind: ekKeyUp, windowId: f.win.id, key: k,
                                     shift: shift))

proc click(f: Form, c: Control) =
  let o = c.formOrigin
  for kind in [ekMouseDown, ekMouseUp]:
    Application.dispatch(PlatformEvent(kind: kind, windowId: f.win.id,
      x: o.x + c.width / 2, y: o.y + c.height / 2, button: mbLeft, clicks: 1))

template whileModal(body: untyped) =
  Application.queue(proc() {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let dlg {.inject.} = modalForm()
      body)

suite "TaskDialog":
  setup:
    Application.init()
    Application.forceScale = 0
    savedReraise = Application.reraiseErrors
    Application.reraiseErrors = true
  teardown:
    Application.reraiseErrors = savedReraise
    setTheme(themeLight())
    for f in openForms(): f.freeWindow()

  test "custom buttons return buttonIndex and honor defaultButton":
    let td = newTaskDialog()
    td.caption = "Confirm"
    td.title = "Save changes?"
    td.text = "You have unsaved edits."
    td.mainIcon = tdiWarning
    td.buttons = @["&Save", "&Discard"]
    td.commonButtons = {mbCancel}
    td.defaultButton = 1
    whileModal:
      let f = TaskDlgForm(dlg)
      check f.caption == "Confirm"
      check f.customButtons.len == 2
      check f.customButtons[1].isDefault
      check f.activeControl == Control(f.customButtons[1])
      dlg.key(keyEnter)
    check td.execute()
    check td.buttonIndex == 1
    check td.modalResult == mrOk

  test "Escape and window close cancel":
    let td = newTaskDialog()
    td.title = "Close?"
    td.buttons = @["Keep", "Drop"]
    td.commonButtons = {mbCancel}
    whileModal:
      dlg.key(keyEscape)
    check not td.execute()
    check td.buttonIndex == -1
    check td.modalResult == mrCancel

    whileModal:
      dlg.close()
    check not td.execute()
    check td.buttonIndex == -1
    check td.modalResult == mrCancel

  test "verification checkbox toggles and fires onVerificationClick":
    let td = newTaskDialog()
    td.title = "Heads up"
    td.verificationText = "Don't ask again"
    var clicks = 0
    var seen = false
    td.onVerificationClick = proc(sender: TaskDialog) =
      inc clicks
      seen = td.verificationChecked
    whileModal:
      let f = TaskDlgForm(dlg)
      check f.verifyCheck.visible
      check not f.verifyCheck.checked
      dlg.click(f.verifyCheck)
      dlg.key(keyEnter)
    check td.execute()
    check td.verificationChecked
    check clicks == 1
    check seen

  test "hidden verification checkbox and details button when text is empty":
    let td = newTaskDialog()
    td.title = "Simple"
    td.verificationText = ""
    td.expandedText = ""
    whileModal:
      let f = TaskDlgForm(dlg)
      check not f.verifyCheck.visible
      check not f.detailsBtn.visible
      check not f.detailsLbl.visible
      dlg.key(keyEnter)
    check td.execute()

  test "expanded details toggle grows dialog height":
    let td = newTaskDialog()
    td.title = "Failed"
    td.text = "Could not connect."
    td.expandedText = "Error detail line 1\nError detail line 2\nError detail line 3"
    var hCollapsed = 0'f32
    var hExpanded = 0'f32
    whileModal:
      let f = TaskDlgForm(dlg)
      check f.detailsBtn.visible
      check not f.detailsLbl.visible
      hCollapsed = f.height
      dlg.click(f.detailsBtn)
      check f.detailsLbl.visible
      check f.detailsBtn.caption == "Hide details"
      hExpanded = f.height
      check hExpanded > hCollapsed
      dlg.click(f.detailsBtn)
      check not f.detailsLbl.visible
      dlg.click(f.commonButtonList[0])
    check td.execute()

  test "long body text scrolls and keeps buttons on screen":
    let td = newTaskDialog()
    td.title = "Report"
    td.text = "A very long line of details.\n".repeat(400)
    var fits, scrolled = false
    whileModal:
      let f = TaskDlgForm(dlg)
      let d = dlg.win.displayUsableBounds
      fits = d.ok and f.height <= d.h
      dlg.key(keyPageDown)
      scrolled = f.textBox != nil and f.textBox.scrollPos.y > 0
      dlg.key(keyEnter)
    check td.execute()
    check fits
    check scrolled

  test "tdiNone hides icon and dark theme applies":
    setTheme(themeDark())
    let td = newTaskDialog()
    td.title = "No icon"
    td.mainIcon = tdiNone
    whileModal:
      let f = TaskDlgForm(dlg)
      check not f.iconBox.visible
      check f.titleLbl.fontColor == themeDark().accent
      dlg.key(keyEnter)
    check td.execute()

  test "taskDlg short helper returns index or -1":
    whileModal:
      let f = TaskDlgForm(dlg)
      dlg.click(f.customButtons[0])
    check taskDlg("Pick", "Choose one", ["First", "Second"]) == 0
    whileModal:
      dlg.key(keyEscape)
    check taskDlg("Pick", "Choose one", ["First", "Second"]) == -1

  test "long details scroll, and hiding them again puts everything back":
    let td = newTaskDialog()
    td.title = "It failed"
    td.text = "line\n".repeat(80)
    td.expandedText = "detail\n".repeat(300)
    whileModal:
      let f = TaskDlgForm(dlg)
      let h0 = f.height
      dlg.click(f.detailsBtn)
      check f.detailsBox != nil and f.detailsBox.visible
      check f.height <= f.maxFormHeight + 1
      let b = f.commonButtonList[0]
      check b.top + b.height < f.height
      check f.detailsBox.top >= f.textBox.top + f.textBox.height
      dlg.click(f.detailsBtn)
      check not f.detailsBox.visible
      check f.height == h0
      check f.bodyLbl.left == 0             # inside its box
      dlg.key(keyEscape)
    discard td.execute()

  test "a body that only scrolls beside the details fits again without them":
    let td = newTaskDialog()
    td.text = "line\n".repeat(20)
    td.expandedText = "detail\n".repeat(300)
    whileModal:
      let f = TaskDlgForm(dlg)
      let h0 = f.height
      dlg.click(f.detailsBtn)
      check f.height <= f.maxFormHeight + 1
      dlg.click(f.detailsBtn)
      check f.height == h0
      if f.textBox != nil: check f.textBox.height >= f.bodyLbl.height
      dlg.key(keyEscape)
    discard td.execute()
