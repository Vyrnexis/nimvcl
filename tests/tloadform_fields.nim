## Fields declared in Nim on a file-backed form and its descendant.
import std/assertions
import nimvcl
import nimvcl/dsl/formload
import nfm/inherit/fieldbase

loadForm Over, "nfm/inherit/over.nif":
  var first, second*: int
  var history: seq[Customer]
  var Base, Over: int  # Root names do not generate control fields.

proc okClick(self: Over, sender: Control) =
  okClick(Base(self), sender)
  self.history.add self.customer

static:
  doAssert not compiles(Base(nil).counter)
  doAssert compiles(Base(nil).customer)
  doAssert not compiles(Over(nil).counter)
  doAssert not compiles(Base(nil).history)

block independentInstances:
  let a = newBase()
  let b = newBase()
  doAssert a.clicks == 0 and a.customer == Customer() and a.items.len == 0
  a.customer.id = 42
  a.okButton.onClick(a.okButton)
  a.okButton.onClick(a.okButton)
  doAssert a.clicks == 2 and a.items == @["1", "2"]
  doAssert b.clicks == 0 and b.customer.id == 0 and b.items.len == 0

block inheritedFieldsAndHandler:
  let f = newOver()
  doAssert f.first == 0 and f.second == 0 and f.history.len == 0
  f.customer = Customer(id: 7)
  f.okButton.onClick(f.okButton)
  doAssert f.clicks == 1 and f.items == @["1"]
  doAssert f.history == @[Customer(id: 7)]
