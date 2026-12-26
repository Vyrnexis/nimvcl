## What `ListBox` and `ComboBox` keep beside the text of an item: a value (such
## as a database key) and an object (the VCL's `Items.Objects`).
##
## The list is only as long as it has to be, so items without data cost
## nothing: an index behind its end has no data.

type
  ItemData = object
    value: string
    obj: RootRef
  ItemDataList* = object
    list: seq[ItemData]

func value*(d: ItemDataList, i: int): string =
  if i in 0 ..< d.list.len: d.list[i].value else: ""
func obj*(d: ItemDataList, i: int): RootRef =
  if i in 0 ..< d.list.len: d.list[i].obj else: nil

func hasValues*(d: ItemDataList): bool =
  for x in d.list:
    if x.value.len > 0: return true
  false

proc setValue*(d: var ItemDataList, i: int, v: string) =
  if i >= d.list.len:
    if v.len == 0: return
    d.list.setLen(i + 1)
  d.list[i].value = v
proc setObj*(d: var ItemDataList, i: int, v: RootRef) =
  if i >= d.list.len:
    if v == nil: return
    d.list.setLen(i + 1)
  d.list[i].obj = v

func values*(d: ItemDataList, count: int): seq[string] =
  ## The values of `count` items, or an empty list when none has one.
  result = @[]
  if not d.hasValues: return
  for i in 0 ..< count: result.add d.value(i)
proc setValues*(d: var ItemDataList, v: openArray[string], count: int) =
  for i in 0 ..< count: d.setValue(i, if i < v.len: v[i] else: "")

func find*(d: ItemDataList, v: string): int =
  for i, x in d.list:
    if x.value == v: return i
  -1

proc clear*(d: var ItemDataList) = d.list.setLen(0)
proc insert*(d: var ItemDataList, i: int) =
  ## An item without data was inserted at `i`.
  if i < d.list.len: d.list.insert(ItemData(), i)
proc delete*(d: var ItemDataList, i: int) =
  if i < d.list.len: d.list.delete(i)
proc reorder*(d: var ItemDataList, order: openArray[int]) =
  ## Item `n` is now the one that was at `order[n]`.
  if d.list.len == 0: return
  var old = move(d.list)
  old.setLen(order.len)
  d.list = newSeq[ItemData](order.len)
  for n, o in order: d.list[n] = old[o]
