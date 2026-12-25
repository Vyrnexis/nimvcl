## Multi-field and password inputQuery dialogs (headless).

import std/[unittest, strutils]
import nimvcl/core/[types, control, form, application, theme]
import nimvcl/platform/[events, window]
import nimvcl/controls/[common, button, edit, label, dialogs]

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

suite "multi-field inputQuery and inputPassword":
  setup:
    Application.init()
    Application.forceScale = 0
    savedReraise = Application.reraiseErrors
    Application.reraiseErrors = true
  teardown:
    Application.reraiseErrors = savedReraise
    setTheme(themeLight())
    for f in openForms(): f.freeWindow()

  test "multi-field OK updates all values, first field focused, Tab walks fields":
    var fields = @[
      InputField(prompt: "User:", value: "alice", password: false),
      InputField(prompt: "Password:", value: "old", password: true),
      InputField(prompt: "Host:", value: "localhost", password: false)
    ]
    whileModal:
      let d = MultiInputDlgForm(dlg)
      check d.edits.len == 3
      check d.activeControl == Control(d.edits[0])
      check d.edits[0].selLength == 5
      check not d.edits[0].password
      check d.edits[1].password
      check not d.edits[2].password
      dlg.key(keyTab)
      check d.activeControl == Control(d.edits[1])
      dlg.key(keyTab)
      check d.activeControl == Control(d.edits[2])
      dlg.key(keyTab)
      check d.activeControl == Control(d.okBtn)
      d.edits[0].text = "bob"
      d.edits[1].text = "secret"
      d.edits[2].text = "example.org"
      dlg.key(keyEnter)
    check inputQuery("Login", fields)
    check fields[0].value == "bob"
    check fields[1].value == "secret"
    check fields[2].value == "example.org"

  test "Cancel and Escape leave caller values untouched":
    var fields = @[
      InputField(prompt: "A:", value: "keep1", password: false),
      InputField(prompt: "B:", value: "keep2", password: true)
    ]
    whileModal:
      let d = MultiInputDlgForm(dlg)
      d.edits[0].text = "changed1"
      d.edits[1].text = "changed2"
      dlg.key(keyEscape)
    check not inputQuery("Test", fields)
    check fields[0].value == "keep1"
    check fields[1].value == "keep2"

    whileModal:
      let d = MultiInputDlgForm(dlg)
      d.edits[0].text = "changed1"
      dlg.click(d.cancelBtn)
    check not inputQuery("Test", fields)
    check fields[0].value == "keep1"
    check fields[1].value == "keep2"

  test "validate keeps dialog open with error text until valid":
    var fields = @[
      InputField(prompt: "Name:", value: "", password: false),
      InputField(prompt: "Secret:", value: "short", password: true)
    ]
    var hBefore = 0'f32
    var hWithErr = 0'f32
    var calls = 0
    proc checkFields(fs: seq[InputField]): string =
      inc calls
      if fs[0].value.len == 0: return "Name is required"
      if fs[1].value.len < 6: return "Secret too short"
      ""
    whileModal:
      let d = MultiInputDlgForm(dlg)
      hBefore = d.height
      check not d.errorLbl.visible
      dlg.key(keyEnter)
      check modalForm() == dlg
      check d.errorLbl.visible
      check d.errorLbl.caption == "Name is required"
      hWithErr = d.height
      check hWithErr > hBefore
      d.edits[0].text = "ada"
      dlg.click(d.okBtn)
      check modalForm() == dlg
      check d.errorLbl.caption == "Secret too short"
      d.edits[1].text = "longenough"
      dlg.key(keyEnter)
    check inputQuery("Account", fields, checkFields)
    check calls == 3
    check fields[0].value == "ada"
    check fields[1].value == "longenough"

  test "inputPassword masks input and respects Cancel":
    var pw = "init"
    whileModal:
      let d = MultiInputDlgForm(dlg)
      check d.edits.len == 1
      check d.edits[0].password
      d.edits[0].text = "hunter2"
      dlg.key(keyEscape)
    check not inputPassword("Unlock", "Enter password:", pw)
    check pw == "init"

    whileModal:
      let d = MultiInputDlgForm(dlg)
      check d.edits[0].password
      d.edits[0].text = "hunter2"
      dlg.key(keyEnter)
    check inputPassword("Unlock", "Enter password:", pw)
    check pw == "hunter2"

  test "dark theme error color matches danger":
    setTheme(themeDark())
    var fields = @[InputField(prompt: "X:", value: "", password: false)]
    whileModal:
      let d = MultiInputDlgForm(dlg)
      dlg.key(keyEnter)
      check d.errorLbl.visible
      check d.errorLbl.fontColor == themeDark().danger
      dlg.key(keyEscape)
    check not inputQuery("Dark", fields,
      proc(fs: seq[InputField]): string = "Bad value")

  test "closing the dialog from the validation cancels it":
    var fields = @[InputField(prompt: "X:", value: "original")]
    whileModal:
      let d = MultiInputDlgForm(dlg)
      d.edits[0].text = "changed"
      dlg.click(d.okBtn)
    check not inputQuery("Close", fields, proc(fs: seq[InputField]): string =
      modalForm().close()
      "")
    check fields[0].value == "original"

  test "a very long message leaves the buttons on the screen":
    let d = newMultiInputDlg("Long", @[InputField(prompt: "X:")],
      proc(fs: seq[InputField]): string = repeat("bad\n", 200))
    d.show()
    d.okBtn.onClick(d.okBtn)
    check d.okBtn.top < 1200           # 200 lines would be 4000
    d.freeWindow()
