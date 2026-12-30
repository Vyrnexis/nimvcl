import std/unittest
import nimvcl
import nimvcl/dsl/[props_std, nfm]

suite "Validator":
  test "built-in rules: required, length (UTF-8), integer, number, range, email, pattern, date":
    let f = newForm(nil, 400, 300)
    let e = newEdit(f, "", 10, 10, 200, 28)
    let v = newValidator(f, e)

    # Empty and not required is valid
    e.text = ""
    check v.validate() and v.isValid and e.errorText == ""

    # Required
    v.required = true
    check not v.validate() and not v.isValid and e.errorText.len > 0
    v.message = "Please fill in"
    check not v.validate() and e.errorText == "Please fill in"
    v.message = ""

    # UTF-8 length
    v.required = false
    v.minLength = 3
    v.maxLength = 4
    e.text = "hé"
    check not v.validate()
    e.text = "héllo"
    check not v.validate()
    e.text = "héll"
    check v.validate()
    v.minLength = 0
    v.maxLength = 0

    # Integer + range
    v.kind = vkInteger
    v.useRange = true
    v.minValue = 10
    v.maxValue = 20
    e.text = "12.5"
    check not v.validate()
    e.text = "5"
    check not v.validate()
    e.text = "15"
    check v.validate()

    # Limits in wrong order fail cleanly
    v.minValue = 30
    v.maxValue = 10
    check not v.validate()

    # Number
    v.kind = vkNumber
    v.useRange = true
    v.minValue = -1.5
    v.maxValue = 2.5
    e.text = "NaN"
    check not v.validate()
    e.text = "1.25"
    check v.validate()
    v.useRange = false

    # Email
    v.kind = vkEmail
    e.text = "bad@"
    check not v.validate()
    e.text = "a@b..com"
    check not v.validate()
    e.text = "a b@c.com"
    check not v.validate()
    e.text = "user@example.com"
    check v.validate()

    # Pattern matches whole text
    v.kind = vkPattern
    v.pattern = "[A-Z]{2}\\d{3}"
    e.text = "AB123x"
    check not v.validate()
    e.text = "AB123"
    check v.validate()
    v.pattern = "[unclosed"
    check not v.validate()

    # Date
    v.kind = vkDate
    e.text = "2024-02-29"
    check v.validate()
    e.text = "2023-02-29"
    check not v.validate()
    e.text = "2024-13-01"
    check not v.validate()

  test "validateOn, live clear while typing, custom onValidate and exception safety":
    let f = newForm(nil, 400, 300)
    let e = newEdit(f, "", 10, 10, 200, 28)
    let other = newEdit(f, "", 10, 50, 200, 28)
    let v = newValidator(f, e)
    v.required = true
    f.show()

    # voExit validates when focus leaves
    e.setFocus()
    e.insertText("")
    check v.isValid
    other.setFocus()
    check not v.isValid and e.errorText.len > 0

    # Once an error shows, typing clears it immediately
    e.setFocus()
    e.insertText("ok")
    check v.isValid and e.errorText == ""

    # onValidate runs after built-in rules
    v.validateOn = voManual
    v.clearError()
    var calls = 0
    v.onValidate = proc(sender: Validator, val: string, msg: var string) =
      inc calls
      if val == "bad": msg = "custom nope"
    e.text = ""
    check not v.validate() and calls == 0
    v.clearError()
    e.text = "bad"
    check not v.validate() and calls == 1 and v.errorMessage == "custom nope"
    v.clearError()
    e.text = "good"
    check v.validate() and calls == 2

    # Exception in onValidate keeps state consistent
    v.onValidate = proc(sender: Validator, val: string, msg: var string) =
      raise newException(ValueError, "boom")
    expect(ValueError):
      discard v.validate()
    check not v.isValid and e.errorText.len > 0

  test "shared control: first failing decides, clearing one keeps the other":
    let f = newForm(nil, 400, 300)
    let e = newEdit(f, "", 10, 10, 200, 28)
    let v1 = newValidator(f, e)
    let v2 = newValidator(f, e)
    v1.required = true
    v1.message = "err1"
    v2.minLength = 5
    v2.message = "err2"

    e.text = "hi"
    check v1.validate()
    check not v2.validate()
    check e.errorText == "err2"

    v2.required = true
    e.text = ""
    check not v1.validate()
    check not v2.validate()
    check e.errorText == "err1"

    # Clearing v1 promotes v2's error
    v1.clearError()
    check e.errorText == "err2"

    # Clearing v2 clears errorText
    v2.clearError()
    check e.errorText == ""

  test "validateAll, tab order focus, nested frames, hidden/disabled skipped":
    let f = newForm(nil, 400, 300)
    let eHidden = newEdit(f, "", 10, 10, 100, 28)
    eHidden.visible = false
    eHidden.tabOrder = 0
    let vHidden = newValidator(f, eHidden)
    vHidden.required = true

    let eDisabled = newEdit(f, "", 10, 40, 100, 28)
    eDisabled.enabled = false
    eDisabled.tabOrder = 1
    let vDisabled = newValidator(f, eDisabled)
    vDisabled.required = true

    let eSecond = newEdit(f, "", 10, 80, 100, 28)
    eSecond.tabOrder = 3
    let vSecond = newValidator(f, eSecond)
    vSecond.required = true

    let fr = newFrame(f, 10, 120, 200, 60)
    let eFirst = newEdit(fr, "", 0, 0, 100, 28)
    fr.tabOrder = 2
    let vFirst = newValidator(fr, eFirst)
    vFirst.required = true

    f.show()
    check not validateAll(f)
    check eHidden.errorText == ""
    check eDisabled.errorText == ""
    check eFirst.errorText.len > 0
    check eSecond.errorText.len > 0
    check f.activeControl == eFirst

    eFirst.text = "a"
    eSecond.text = "b"
    check validateAll(f)

  test "hint, accessibility, painting frame, controlFreed, releaseResources":
    let f = newForm(nil, 400, 300)
    let spin = newSpinEdit(f, 10, 10, 120, 28)
    spin.name = "age"
    spin.hint = "normal hint"
    let v = newValidator(f, spin)
    v.name = "ageVal"
    v.message = "bad age"
    spin.errorText = "bad age"

    check hintFor(spin) == "bad age"
    let snap = buildA11ySnapshot(f)
    var found = false
    for n in snap.nodes:
      if n.control == spin:
        found = true
        check n.description == "bad age"
        check asInvalid in n.states
    check found

    # Paint in light and dark themes
    f.show()
    for th in [themeLight(), themeDark()]:
      f.theme = th
      spin.invalidate()
      discard f.paintIfDirty()

    # Roundtrip preserves component link
    let g = loadNfm(formToNfm(f))
    let gv = Validator(g.findComponent("ageVal"))
    let gs = SpinEdit(g.findComponent("age"))
    check gv != nil and gs != nil and gv.control == gs

    # Freeing validator removes its error and link
    v.required = true
    spin.errorText = ""
    v.message = "boom"
    v.onValidate = proc(s: Validator, val: string, m: var string) = m = "boom"
    check not v.validate()
    check spin.errorText == "boom"
    v.releaseResources()
    check spin.errorText == "" and v.control == nil

    # Freeing control unlinks validator via controlFreed
    let e = newEdit(f, "", 10, 60, 100, 28)
    let ve = newValidator(f, e)
    e.free()
    check ve.control == nil and ve.isValid

  test "a callback cannot leave an error on a different or disabled control":
    let f = newForm()
    defer: f.free()
    let first = newEdit(f, "first")
    let other = newEdit(f, "other")
    let v = newValidator(f, first)
    v.onValidate = proc(sender: Validator, value: string, msg: var string) =
      sender.control = other
      msg = "error for first"
    check v.validate()
    check v.isValid and other.errorText == "" and first.errorText == ""
    v.onValidate = proc(sender: Validator, value: string, msg: var string) =
      sender.enabled = false
      raise newException(ValueError, "interrupted")
    expect ValueError:
      discard v.validate()
    check v.isValid and other.errorText == ""

  test "design mode checks nothing":
    let f = newForm(nil, 400, 300)
    let e = newEdit(f, "", 10, 10, 100, 28)
    let v = newValidator(f, e)
    v.required = true
    v.prepareForDesign()
    check v.validate()
    check validateAll(f)
    check e.errorText == ""

  test "review cases: pages, huge numbers, alternation, values set by code":
    let f = newForm(nil, 400, 300)
    let pages = newPageControl(f)
    let p1 = newTabSheet(pages, "one")
    let p2 = newTabSheet(pages, "two")
    let first = newEdit(p1)
    let e = newEdit(p2)
    let v = newValidator(f, e)
    f.show()
    pages.activePage = p1
    v.required = true
    e.text = "x"
    e.text = ""
    check v.isValid                       # emptied by code: no error yet
    check not validateAll(f)              # on a page that is not shown
    check pages.activePage == p2 and e.focused
    p2.tabVisible = false
    pages.activePage = p1
    check validateAll(f)                  # the user cannot get there
    p2.tabVisible = true
    v.kind = vkInteger
    e.text = "99999999999999999999999"
    check not v.validate()
    e.text = $low(int)
    check v.validate()
    v.kind = vkPattern
    v.pattern = "a|ab"
    e.text = "ab"
    check v.validate()
    discard first
    v.pattern = "a)|(b"                   # not saved by the group around it
    e.text = "b"
    check not v.validate()
