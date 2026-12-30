## `Component`: the VCL TComponent analogue. A named object with an owner.
## Ownership is for lookup (and later streaming) only; memory is managed by ORC.

import std/hashes
export hashes.Hash

type
  ActionLinkBase* = ref object of RootObj
    ## Hook between a client (control or menu item) and an `Action`
    ## (controls/actions.nim). Clients just report clicks to it.

  Component* = ref object of RootObj
    name*: string
    tag*: int
    owner*: Component            ## read-only by convention; use `insertComponent`
    components*: seq[Component]  ## owned components; mutate via insert/remove
    actionLink*: ActionLinkBase  ## set by `client.action = a` (controls/actions.nim)
    handlerNames*: seq[(string, string)]
      ## (event name, handler name) pairs recorded when a form file binds an
      ## event by name (dsl/props.nim); lets a form be saved again.
    designLeft*, designTop*: int
      ## Where a non-visual component's tile sits on the design surface (like
      ## Delphi's `DesignInfo`). Ignored at run time. A form file stores the
      ## pair only when it is not (0, 0).
    inherited*: bool
      ## Set by the run-time form loader on a component that comes from the
      ## ancestor form of an inherited form (it cannot be deleted or renamed in
      ## the designer). Plain `loadForm` code never sets it.
    handlerOverrides*: seq[string]
      ## Events of an inherited component that the descendant's form file binds
      ## again, even to the same handler name as the ancestor (the descendant
      ## then means its own `proc name(self: Descendant, ...)`). Written back
      ## by `formToNfm`; run-time only.
    designClass*: RootRef
      ## Set only on a designer stand-in for a class the program does not know
      ## (dsl/props.nim `registerStandIn`); nil otherwise.
    ancestorFile*, ancestorPath*: string
      ## On the root of an inherited form loaded at run time: the `ancestor`
      ## path as the form file wrote it, and the resolved path it was read from.

proc hash*(c: Component): Hash =
  ## Identity hash, so `Table`/`HashSet` keyed by any component or control work.
  hash(cast[pointer](c))

method clientClicked*(l: ActionLinkBase) {.base.} =
  ## The linked client was clicked (after its own state change and `onClick`).
  discard

method release*(l: ActionLinkBase) {.base.} =
  ## Unlinks the client from its action (both strong references go away).
  ## Called when the client is freed (`Control.free`, deleted menu items).
  discard

method releaseResources*(c: Component) {.base.} =
  ## Called when the owner of `c` is freed (`Control.free`): drop whatever keeps
  ## `c` alive or active from the outside (a running timer, image list
  ## listeners). Overridden by components that make such links. Base: nothing.
  discard

method prepareForDesign*(c: Component) {.base.} =
  ## Called on a component created in a form designer: keep the property values
  ## but start nothing (no timer, no tray icon). Base: nothing.
  discard

method beforeFormShow*(c: Component) {.base.} =
  ## Called on components owned by a `Form` just before the form is shown for
  ## the first time (before the window is created). Base: nothing.
  discard

method beforeFormClose*(c: Component) {.base.} =
  ## Called on components owned by a `Form` when the form is closing (after
  ## `onCloseQuery` and `onClose` allowed the close). Base: nothing.
  discard

proc removeComponent*(owner, c: Component)

proc insertComponent*(owner, c: Component) =
  ## Makes `owner` the owner of `c` (removing it from a previous owner).
  ## Raises `ValueError` before moving `c` if this would create an ownership cycle.
  if c == nil or c.owner == owner: return
  var ancestor = owner
  while ancestor != nil:
    if ancestor == c:
      raise newException(ValueError, "insertComponent: would create an ownership cycle")
    ancestor = ancestor.owner
  if c.owner != nil: removeComponent(c.owner, c)
  c.owner = owner
  if owner != nil: owner.components.add c

proc removeComponent*(owner, c: Component) =
  if owner == nil or c == nil: return
  let i = owner.components.find(c)
  if i >= 0: owner.components.delete(i)
  if c.owner == owner: c.owner = nil

proc initComponent*(c: Component, owner: Component = nil) =
  ## For subclass constructors: `result = MyComp(); result.initComponent(owner)`.
  c.owner = nil
  if owner != nil: owner.insertComponent(c)

proc newComponent*(owner: Component = nil): Component {.discardable.} =
  new result
  result.initComponent(owner)

proc componentCount*(c: Component): int = c.components.len

proc findComponent*(c: Component, name: string): Component =
  ## Direct owned component with this name (case-sensitive), else nil.
  for x in c.components:
    if x.name == name: return x
