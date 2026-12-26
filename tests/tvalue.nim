## The value of a control as text and the links that follow it: the base of
## data binding and validators.

import std/unittest
import nimvcl

type Log = ref object of ValueLink
  seen: seq[string]

method controlFreed(l: Log, c: Control) = l.seen.add "freed"

method valueChanged(l: Log, c: Control, done: bool) =
  l.seen.add c.valueText & (if done: "!" else: "")

suite "value of a control":
  let f = newForm(nil, 400, 400)
  f.show()

  test "a control without a value":
    let p = newPanel(f)
    check not p.hasValue and p.valueText == "" and not p.setValueText("x")

  test "values round-trip as text and wrong ones are refused":
    let combo = newComboBox(f)
    combo.items = @["red", "green"]
    combo.style = csDropDownList
    let list = newListBox(f)
    list.items = @["a", "b"]
    let radio = newRadioGroup(f)
    radio.items = @["x", "y"]
    let seg = newSegmentedControl(f)
    seg.items = @["one", "two"]
    let cases: seq[(Control, string, string)] = @[
      (Control(newEdit(f)), "text", ""), (newMemo(f), "two\nlines", ""),
      (newCheckBox(f), "true", "yes"), (newRadioButton(f), "true", "1"),
      (newToggleSwitch(f), "true", ""), (newTrackBar(f), "7", "7x"),
      (combo, "green", "blue"), (list, "b", "c"), (radio, "y", "z"),
      (seg, "two", "three"), (newColorPicker(f), "#102030", "blue-ish")]
    for (c, good, bad) in cases:
      checkpoint good & " / " & bad
      check c.hasValue
      let log = Log()
      c.addValueLink(log)
      check c.setValueText(good)
      check c.valueText == good
      check log.seen.len > 0 and log.seen[^1] == good & "!"
      if bad.len > 0:
        check not c.setValueText(bad)
        check c.valueText == good

  test "typing is not done until the focus leaves":
    let e = newEdit(f)
    let other = newEdit(f)
    let log = Log()
    e.addValueLink(log)
    e.setFocus()
    e.insertText("ab")
    check log.seen == @["ab"]
    e.onExit = proc(s: Control) = e.text = "AB"
    other.setFocus()
    check log.seen == @["ab", "AB!", "AB!"]
    e.removeValueLink(log)
    e.text = "c"
    check log.seen.len == 3
    e.addValueLink(log)
    e.free()
    check log.seen[^1] == "freed"
