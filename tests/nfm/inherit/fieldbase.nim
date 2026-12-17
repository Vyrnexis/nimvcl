import nimvcl
import nimvcl/dsl/formload

type Customer* = object
  id*: int

loadForm Base, "base.nif":
  var
    ## Number of clicks on this instance.
    counter: int
    customer*: Customer
    items*: seq[string]

proc okClick*(self: Base, sender: Control) =
  inc self.counter
  self.items.add $self.counter

proc clicks*(self: Base): int = self.counter
