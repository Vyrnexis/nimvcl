## Values and objects kept with the items of ListBox and ComboBox (B1, O1).

import std/unittest
import nimvcl
import nimvcl/dsl/nfm

type Row = ref object of RootObj
  id: int

template common(make: untyped) =
  let c {.inject.} = make
  c.addItem("Cy", "3", Row(id: 3))
  c.add "Bo"
  check c.addItem("Al", "1", Row(id: 1)) == 2
  check c.itemValues == @["3", "", "1"]
  check c.itemData(1) == nil and Row(c.itemData(2)).id == 1
  c.selectedValue = "1"
  check c.itemIndex == 2 and c.valueText == "1"
  c.sorted = true                               # Al Bo Cy
  check c.itemValues == @["1", "", "3"] and c.selectedValue == "1"
  check Row(c.itemData(2)).id == 3
  check c.addItem("Bz", "4") == 2               # Al Bo Bz Cy
  check c.itemValues == @["1", "", "4", "3"]
  c.delete(0)
  check c.itemValues == @["", "4", "3"] and c.selectedValue == ""
  check c.setValueText("3") and c.itemIndex == 2
  c.setItemValue(99, "x")
  c.setItemData(-1, Row())
  c.items = @["p", "q"]
  check c.itemValues.len == 0
  c.itemValues = @["10", "20", "30"]            # one too many
  check c.itemValues == @["10", "20"]
  c.selectedValue = "none"
  check c.itemIndex == -1
  c.clear()
  check c.itemValues.len == 0

suite "item data":
  let f = newForm(nil, 300, 300)
  test "list box": common(newListBox(f))
  test "combo box": common(newComboBox(f))
  test "drop-down list": common(newComboBox(f, csDropDownList))

  test "a list without values uses its texts, a virtual one has no data":
    let lb = newListBox(f)
    lb.items = @["a", "b"]
    check lb.setValueText("b") and lb.valueText == "b"
    lb.onData = proc(s: Control, i: int): string = "row " & $i
    lb.count = 5
    lb.itemIndex = 1
    check lb.addItem("x", "1") == -1 and lb.valueText == "row 1"

  test "free text of a combo stays the value":
    let cb = newComboBox(f)
    cb.addItem("Ada", "17")
    check cb.setValueText("someone") and cb.valueText == "someone"
    let fixed = newComboBox(f, csDropDownList)
    fixed.addItem("Ada", "17")
    check not fixed.setValueText("Ada")
    check fixed.setValueText("17") and fixed.text == "Ada"

  test "form file":
    let g = newForm(nil, 200, 200)
    let cb = newComboBox(g, csDropDownList)
    cb.name = "combo"
    cb.sorted = true
    cb.addItem("b", "2")
    cb.addItem("a", "1")
    let h = loadNfm(formToNfm(g))
    let copy = ComboBox(h.findComponent("combo"))
    check copy.itemValues == @["1", "2"]
