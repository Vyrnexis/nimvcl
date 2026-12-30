## Property registry: the Delphi RTTI analogue. Classes and their designer
## ("published") properties are registered from the outside, without touching
## the control modules; the form file loader (`nfm.nim`), the object inspector
## (`controls/inspector.nim`) and the designer all work through it.
##
## ```nim
## registerClass(Button, parent = Control):
##   category Behaviour:
##     isDefault: bool
##     modalResult: ModalResult
##   category Appearance:
##     caption: string
##   category Events:
##     onClick: NotifyEvent
## ```
##
## `registerClass(T, parent = P, abstract = false, create = <expr>, attach =
## <expr>, kids = <expr>, name = "Name")`:
##
## * `T` is the Nim type; the class name is `T` unless `name` is given.
## * the default factory is `newT(parent: Container)` for a `Control` type and
##   `newT(owner)` for any other `Component`. `create` replaces it (the names
##   `owner: Component` and `parent: RootRef` are in scope); `abstract = true`
##   registers a class that cannot be created (a base for inheritance).
## * `attach` (names `parent`, `child`) runs after `create` for classes that are
##   not attached by their constructor (menu items, list columns, panels).
## * `protoParent` an expression making a parent for the instance whose values
##   serve as defaults, for classes that cannot exist without one.
## * `kids` (name `self`) lists the owned children a class shows in the tree
##   (a `Container` lists its `children`; classes with internal controls
##   override it).
##
## Body statements:
##
## * `name: Type` a property; its value is read and written with `self.name`.
##   A property with a proc type whose name is `onXxx` is an event.
## * `prop name, Type, getter, setter` a property with explicit accessor procs
##   `proc(self: T): Type` and `proc(self: T, v: Type)`.
## * `category Layout|Appearance|Behaviour|Data|Events:` followed by an
##   indented block sets the category of the properties inside.
## * `nostore a, b` the properties are never written to a form file (they are
##   implied by others).
## * `hide a, b` the properties are stored in form files but not listed by the
##   object inspector (they are edited together with another property by its
##   dialog, e.g. the per-item images of `ListView.items`).
## * `keepWhen width, (self.kind == sbHorizontal)` the property is stored while
##   the condition holds, also with its default value.
## * `skipWhen text, (self.itemIndex >= 0)` the property is not stored while the
##   condition (over `self`) holds, because another property implies it.
## * `defaultWhen font, parentFont` the property counts as default while the
##   bool property `parentFont` is true.
## * Property order: a property whose setter only accepts a value that other
##   properties make valid (`tabIndex` after `tabs`) is listed by `propdeps`,
##   which the compile-time `loadForm` shares. `propsOf` lists the properties in
##   that order, so a saved form file and every loader that applies properties
##   in file order set them correctly.
##
## Defaults are measured, not declared: a property is "default" when it has the
## value a freshly created instance of the object's class has.

import std/[macros, tables, strutils, hashes]
import ../graphics/[color, font, image]
import ../core/[types, component, control]
import ./propdeps
from ./nfmsyntax import NfmProp

type
  Obj* = RootRef
    ## A registered object: a `Component`, or a plain `ref object of RootObj`
    ## (list columns, status panels).

  PropKind* = enum
    pkBool, pkInt, pkFloat, pkString, pkEnum, pkSet, pkColor, pkFont,
    pkSpacing, pkConstraints, pkObject, pkImage, pkImages, pkStrings,
    pkCollection, pkEvent

  PropCategory* = enum
    pcLayout, pcAppearance, pcBehaviour, pcData, pcEvents

  PropValue* = object
    case kind*: PropKind
    of pkBool: b*: bool
    of pkInt, pkEnum, pkCollection: i*: int   ## number, enum ordinal, or the item count of a collection
    of pkFloat: f*: float
    of pkString: s*: string
    of pkSet: bits*: int64               ## bit `ord(e)` set when `e` is in the set
    of pkColor: color*: Color
    of pkFont: font*: FontSpec
    of pkSpacing: spacing*: Spacing
    of pkConstraints: cons*: SizeConstraints
    of pkObject:
      obj*: Obj                          ## referenced object (nil: none)
      objName*: string                   ## its name when read from text
    of pkImage: image*: Image
    of pkImages: imgs*: seq[Image]
    of pkStrings: strs*: seq[string]
    of pkEvent: handler*: string         ## handler name ("" none)

  HandlerBox*[T] = ref object of RootObj
    ## A typed event handler handed to the loader by a `HandlerResolver`.
    fn*: T

  HandlerResolver* = proc(handler, eventType: string): RootRef {.closure.}
    ## Finds the handler named `handler` for an event of type `eventType`
    ## (`"NotifyEvent"`, ...) and returns it as a `HandlerBox[EventType]`, or
    ## nil when there is none.

  PropError* = object of CatchableError

  EventParam* = object
    ## One parameter of an event's proc type.
    name*: string                        ## `sender`
    typeName*: string                    ## `Control`, `var CloseAction`

  CollectionOps* = ref object
    ## How a `pkCollection` property (the owned children a designer lists in a
    ## collection editor: columns, panels, menu items, pages, tool buttons)
    ## is read and changed.
    childClass*: string                  ## class of the items (`"ListColumn"`)
    items*: proc(o: Obj): seq[Obj] {.closure.}
    add*: proc(o: Obj): Obj {.closure.}  ## creates, attaches and returns a new item
    remove*: proc(o: Obj, child: Obj) {.closure.}
    move*: proc(o: Obj, child: Obj, newIndex: int) {.closure.}   ## nil: items cannot be reordered

  PropInfo* = ref object
    name*: string                        ## `"caption"`; a sub-property is `"font.size"`
    kind*: PropKind
    category*: PropCategory
    typeName*: string                    ## the Nim type as written at registration
    params*: seq[EventParam]             ## events: the handler's parameters (not counting a form's `self`)
    returnType*: string                  ## events: the result type, "" for none
    enumNames*: seq[string]              ## pkEnum: values by ordinal; pkSet: elements by bit
    stored*: bool                        ## written to form files when not default
    available*: proc(o: Obj): bool {.closure.}  ## Optional per-instance inspector filter.
    hidden*: bool                        ## not listed by the object inspector (edited through another property's dialog)
    defaultWhen*: string                 ## default while this bool property is true
    inherited*: proc(o: Obj): PropValue {.closure.}   ## with `defaultWhen`: the value taken from the parent while the flag is true (an own value equal to the class default but not to this is stored)
    keepWhen*: proc(o: Obj): bool {.closure.}   ## stored even with the default value while this returns true
    skipWhen*: proc(o: Obj): bool {.closure.}   ## not stored while this returns true (value implied by another property)
    declaredIn*: ClassInfo
    get*: proc(o: Obj): PropValue {.closure.}
    set*: proc(o: Obj, v: PropValue) {.closure.}
    isAssigned*: proc(o: Obj): bool {.closure.}                  ## events: a handler is set
    bindHandler*: proc(o: Obj, h: RootRef): bool {.closure.}     ## events
    clearHandler*: proc(o: Obj) {.closure.}                      ## events
    coll*: CollectionOps                 ## pkCollection: the operations
    subs: seq[PropInfo]

  ClassInfo* = ref object
    name*: string                        ## class name used in form files
    nimType*: string                     ## name of the Nim type
    parent*: ClassInfo
    props*: seq[PropInfo]                ## own properties, in registration order
    abstract*: bool
    standIn: bool                        ## made by `registerStandIn`
    component: bool                      ## instances are `Component`s
    defaultEvent*: string                ## the event a double click on the object in a designer creates a handler for (`"onClick"`); "" inherits the parent's
    matches*: proc(o: Obj): bool {.closure.}
    create*: proc(owner: Component, parent: Obj): Obj {.closure.}
    attach*: proc(parent, child: Obj) {.closure.}
    kids*: proc(o: Obj): seq[Obj] {.closure.}
    protoParent*: proc(): Obj {.closure.}   ## parent for the default-measuring instance
    level: int                           ## 1 for a root class, parent's + 1 below
    defaultsStamp: int
    defaults: Table[string, PropValue]
    propIndex: Table[string, PropInfo]   ## `findProp` results by name (dotted ones too)
    indexStamp: int                      ## `registryStamp` the index was built for
    propsCache: seq[PropInfo]
    propsStamp: int                      ## `registryStamp` the cache was built for

  KeptProp = object
    prop: NfmProp
    info: PropInfo                      ## the property of the base that could not take the value; nil: unknown to it
    was: PropValue                      ## its value then; once it changes the new value is saved

  StandInTag = ref object of RootObj
    ## What one stand-in object carries in `Component.designClass`.
    cls: ClassInfo
    stored: seq[string]                 ## properties written even at the base class's default
    kept: seq[KeptProp]                 ## form file entries written back as read

var
  classTable: Table[string, ClassInfo]
  classList: seq[ClassInfo]
  aliasTable: Table[string, string]
  standInTable: Table[string, ClassInfo]    ## by name; not part of `classList`
  registryStamp = 1       ## bumped whenever a property list or an ordering changes
  classOfCache: Table[pointer, ClassInfo]   ## by the run-time type of the object

# ------------------------------------------------------------------ values

func pvBool*(b: bool): PropValue = PropValue(kind: pkBool, b: b)
func pvInt*(i: int): PropValue = PropValue(kind: pkInt, i: i)
func pvFloat*(f: float): PropValue = PropValue(kind: pkFloat, f: f)
func pvString*(s: string): PropValue = PropValue(kind: pkString, s: s)
func pvEnum*(i: int): PropValue = PropValue(kind: pkEnum, i: i)
func pvSet*(bits: int64): PropValue = PropValue(kind: pkSet, bits: bits)
func pvColor*(c: Color): PropValue = PropValue(kind: pkColor, color: c)
func pvFont*(f: FontSpec): PropValue = PropValue(kind: pkFont, font: f)
func pvSpacing*(s: Spacing): PropValue = PropValue(kind: pkSpacing, spacing: s)
func pvConstraints*(c: SizeConstraints): PropValue =
  PropValue(kind: pkConstraints, cons: c)
func pvObject*(o: Obj, name = ""): PropValue =
  PropValue(kind: pkObject, obj: o, objName: name)
func pvStrings*(s: seq[string]): PropValue = PropValue(kind: pkStrings, strs: s)
func pvEvent*(handler: string): PropValue = PropValue(kind: pkEvent, handler: handler)

func `==`*(a, b: PropValue): bool =
  if a.kind != b.kind: return false
  case a.kind
  of pkBool: a.b == b.b
  of pkInt, pkEnum, pkCollection: a.i == b.i
  of pkFloat: a.f == b.f
  of pkString: a.s == b.s
  of pkSet: a.bits == b.bits
  of pkColor: a.color == b.color
  of pkFont: a.font.family == b.font.family and a.font.size == b.font.size and
             a.font.style == b.font.style and a.font.color == b.font.color
  of pkSpacing: a.spacing == b.spacing
  of pkConstraints: a.cons == b.cons
  of pkObject: a.obj == b.obj
  of pkImage: a.image == b.image
  of pkImages: a.imgs == b.imgs
  of pkStrings: a.strs == b.strs
  of pkEvent: a.handler == b.handler

func hasBit*(bits: int64, i: int): bool =
  ## Out-of-range indices are never set.
  i >= 0 and i < 64 and (bits and (1'i64 shl i)) != 0
func withBit*(bits: int64, i: int, on: bool): int64 =
  ## Ignore indices outside the 64-bit set.
  if i < 0 or i >= 64: return bits
  if on: bits or (1'i64 shl i) else: bits and not (1'i64 shl i)

# -------------------------------------------------- type <-> PropValue glue

proc enumNamesOf*[E: enum](t: typedesc[E]): seq[string] =
  for e in E: result.add $e

proc enumNamesOf*[E: enum](t: typedesc[set[E]]): seq[string] =
  for e in E: result.add $e

proc enumOrdinals[E: enum](t: typedesc[E]): seq[int] =
  for e in E: result.add ord(e)

proc setToBits*[E: enum](s: set[E]): int64 =
  for e in s: result = result or (1'i64 shl ord(e))

proc bitsToSet*[E: enum](bits: int64): set[E] =
  for e in E:
    if hasBit(bits, ord(e)): result.incl e

proc setFromPV[E: enum](v: PropValue, t: typedesc[set[E]]): set[E] =
  if v.kind != pkSet: raise newException(PropError, "expected a set value")
  bitsToSet[E](v.bits)

template kindOfType*(T: typedesc): PropKind =
  when T is bool: pkBool
  elif T is Color: pkColor
  elif T is FontSpec: pkFont
  elif T is Spacing: pkSpacing
  elif T is SizeConstraints: pkConstraints
  elif T is string: pkString
  elif T is seq[string]: pkStrings
  elif T is Image: pkImage
  elif T is seq[Image]: pkImages
  elif T is enum: pkEnum
  elif T is set: pkSet
  elif T is SomeInteger: pkInt
  elif T is SomeFloat: pkFloat
  elif T is (proc): pkEvent
  elif T is ref: pkObject
  else: {.error: "registry: unsupported property type " & $T.}

proc hash*(o: Obj): Hash =
  ## Identity hash, so objects can be kept in sets and tables.
  hash(cast[pointer](o))

proc objectName*(o: Obj): string =
  if o != nil and o of Component: result = Component(o).name

proc toPV*[T](x: T): PropValue =
  when T is bool: pvBool(x)
  elif T is Color: pvColor(x)
  elif T is FontSpec: pvFont(x)
  elif T is Spacing: pvSpacing(x)
  elif T is SizeConstraints: pvConstraints(x)
  elif T is string: pvString(x)
  elif T is seq[string]: pvStrings(x)
  elif T is Image: PropValue(kind: pkImage, image: x)
  elif T is seq[Image]: PropValue(kind: pkImages, imgs: x)
  elif T is enum: pvEnum(ord(x))
  elif T is set: pvSet(setToBits(x))
  elif T is SomeInteger: pvInt(int(x))
  elif T is SomeFloat: pvFloat(float(x))
  elif T is ref: pvObject(Obj(x), objectName(Obj(x)))
  else: {.error: "registry: unsupported property type " & $T.}

proc kindError(want: string, v: PropValue): ref PropError =
  newException(PropError, "expected " & want & ", got " & $v.kind)

proc fromPV*[T](v: PropValue, t: typedesc[T]): T =
  when T is bool:
    if v.kind != pkBool: raise kindError("a bool", v)
    v.b
  elif T is Color:
    if v.kind != pkColor: raise kindError("a colour", v)
    v.color
  elif T is FontSpec:
    if v.kind != pkFont: raise kindError("a font", v)
    v.font
  elif T is Spacing:
    if v.kind != pkSpacing: raise kindError("a spacing", v)
    v.spacing
  elif T is SizeConstraints:
    if v.kind != pkConstraints: raise kindError("constraints", v)
    v.cons
  elif T is string:
    if v.kind != pkString: raise kindError("a string", v)
    v.s
  elif T is seq[string]:
    if v.kind != pkStrings: raise kindError("a string list", v)
    v.strs
  elif T is Image:
    if v.kind != pkImage: raise kindError("an image", v)
    v.image
  elif T is seq[Image]:
    if v.kind != pkImages: raise kindError("an image list", v)
    v.imgs
  elif T is enum:
    if v.kind != pkEnum: raise kindError("an enum value", v)
    if v.i < ord(low(T)) or v.i > ord(high(T)):
      raise newException(PropError, "enum value " & $v.i & " out of range for " & $T)
    T(v.i)
  elif T is set:
    setFromPV(v, T)
  elif T is SomeInteger:
    var n: int
    case v.kind
    of pkInt: n = v.i
    of pkFloat:
      if not (v.f > -9.2e18 and v.f < 9.2e18) or v.f != float(int(v.f)):
        raise kindError("an integer", v)
      n = int(v.f)
    else: raise kindError("an integer", v)
    when T is SomeUnsignedInt:
      if n < 0:
        raise newException(PropError, "whole number " & $n & " out of range for " & $T)
    when sizeof(T) < sizeof(int):
      if n < int(low(T)) or n > int(high(T)):
        raise newException(PropError, "whole number " & $n & " out of range for " & $T)
    T(n)
  elif T is SomeFloat:
    case v.kind
    of pkFloat: T(v.f)
    of pkInt: T(v.i)
    else: raise kindError("a number", v)
  elif T is ref:
    if v.kind != pkObject: raise kindError("an object reference", v)
    if v.obj == nil: T(nil)
    elif v.obj of T: T(v.obj)
    else: raise newException(PropError, "object of the wrong class for " & $T)
  else: {.error: "registry: unsupported property type " & $T.}

# ------------------------------------------------------------ handler names

proc handlerNameOf*(o: Obj, event: string): string =
  ## Name of the handler bound to `event` by a form file ("" none).
  if o != nil and o of Component:
    for (e, h) in Component(o).handlerNames:
      if e == event: return h

proc setHandlerName*(o: Obj, event, handler: string) =
  if o == nil or not (o of Component): return
  let c = Component(o)
  for i in 0 ..< c.handlerNames.len:
    if c.handlerNames[i][0] == event:
      if handler.len == 0: c.handlerNames.delete(i)
      else: c.handlerNames[i][1] = handler
      return
  if handler.len > 0: c.handlerNames.add (event, handler)

# ---------------------------------------------------------------- PropInfo

macro eventSignature(T: typedesc): untyped =
  ## `(params, returnType)` of a proc type, as literals.
  var impl = T.getTypeInst[1].getTypeImpl
  while impl.kind == nnkBracketExpr or impl.kind == nnkSym: impl = impl.getTypeImpl
  var params = newTree(nnkBracket)
  var ret = newLit("")
  if impl.kind == nnkProcTy:
    if impl[0][0].kind != nnkEmpty: ret = newLit(impl[0][0].repr)
    for d in impl[0][1 .. ^1]:
      for j in 0 ..< d.len - 2:
        params.add newTree(nnkObjConstr, bindSym"EventParam",
                           newTree(nnkExprColonExpr, ident"name", newLit(d[j].strVal)),
                           newTree(nnkExprColonExpr, ident"typeName", newLit(d[^2].repr)))
  let args = if params.len == 0: quote do: newSeq[EventParam]()
             else: prefix(params, "@")
  result = newTree(nnkTupleConstr, args, ret)

proc propInfo*[C, V](name: string, cat: PropCategory, typeName: string,
                     getter: proc(c: C): V, setter: proc(c: C, v: V)): PropInfo =
  ## One property of class `C` with value type `V`.
  result = PropInfo(name: name, category: cat, typeName: typeName,
                    kind: kindOfType(V), stored: true)
  when V is enum or V is set:
    result.enumNames = enumNamesOf(V)
  when V is (proc):
    result.category = pcEvents
    let sig = eventSignature(V)
    result.params = sig[0]
    result.returnType = sig[1]
    result.get = proc(o: Obj): PropValue = pvEvent(handlerNameOf(o, name))
    result.set = proc(o: Obj, v: PropValue) =
      if v.kind != pkEvent: raise kindError("a handler name", v)
      setHandlerName(o, name, v.handler)
      if v.handler.len == 0: setter(C(o), nil)
    result.isAssigned = proc(o: Obj): bool = getter(C(o)) != nil
    result.bindHandler = proc(o: Obj, h: RootRef): bool =
      if h != nil and h of HandlerBox[V]:
        setter(C(o), HandlerBox[V](h).fn)
        true
      else: false
    result.clearHandler = proc(o: Obj) =
      setter(C(o), nil)
      setHandlerName(o, name, "")
  else:
    result.get = proc(o: Obj): PropValue = toPV(getter(C(o)))
    result.set = proc(o: Obj, v: PropValue) = setter(C(o), fromPV(v, V))

func takesFloat*(p: PropInfo, f: float): bool =
  ## `f` is a finite number that the property's type can hold.
  let v = if p.typeName == "float32": float(float32(f)) else: f
  v == v and abs(v) < Inf

proc eventTypeOf*(p: PropInfo): string = p.typeName

proc collectionProp*(name, childClass: string, ops: CollectionOps,
                     cat = pcData): PropInfo =
  ## A read-only property standing for the owned items of an object: its value
  ## is the item count, it is never stored (the items are the object's child
  ## nodes in a form file) and the inspector offers a "..." button for it.
  ops.childClass = childClass
  result = PropInfo(name: name, category: cat, typeName: childClass,
                    kind: pkCollection, stored: false, coll: ops)
  result.get = proc(o: Obj): PropValue =
    PropValue(kind: pkCollection, i: ops.items(o).len)
  result.set = proc(o: Obj, v: PropValue) =
    ## the items are changed through `ops`; setting the count it already has is a no-op
    if v.kind != pkCollection:
      raise kindError("a collection", v)

# ---------------------------------------------------------------- registry

proc newClassInfo*(name, nimType: string, parent: ClassInfo): ClassInfo =
  ClassInfo(name: name, nimType: nimType, parent: parent,
            level: (if parent == nil: 1 else: parent.level + 1))

proc addProp*(ci: ClassInfo, p: PropInfo) =
  ## Re-registering a property replaces it in its original position.
  p.declaredIn = ci
  for i in 0 ..< ci.props.len:
    if ci.props[i].name == p.name:
      ci.props[i] = p
      inc registryStamp
      return
  ci.props.add p
  inc registryStamp

proc addAlias*(alias, className: string) =
  aliasTable[alias] = className

proc registerClassInfo*(ci: ClassInfo) =
  if classTable.hasKey(ci.name):
    raise newException(PropError, "class " & ci.name & " is already registered")
  classTable[ci.name] = ci
  classList.add ci
  standInTable.del(ci.name)               # the real class takes over
  classOfCache.clear()

proc classByName*(name: string): ClassInfo =
  ## The registered class `name` (an alias such as `Image` for `ImageControl`
  ## also works); nil when unknown.
  if classTable.hasKey(name): return classTable[name]
  if aliasTable.hasKey(name): return classTable.getOrDefault(aliasTable[name])
  return standInTable.getOrDefault(name)

proc registerStandIn*(name: string, base: ClassInfo): ClassInfo =
  ## A class called `name` that only a designer knows, such as a user's
  ## `Badge = ref object of Panel`: its objects are built and behave like
  ## `base` (the nearest creatable ancestor of an abstract one) and keep the
  ## name, and whatever a form file says about them that the base cannot take,
  ## so that saving loses nothing. A stand-in of the same name and base is
  ## returned as it is; one with another base is replaced. Raises `PropError`
  ## when `name` is a registered class, or `base` cannot stand in.
  if classTable.hasKey(name) or aliasTable.hasKey(name):
    raise newException(PropError, "class " & name & " is registered already")
  var b = base
  while b != nil and b.abstract: b = b.parent
  var maker = b
  while maker != nil and maker.create == nil: maker = maker.parent
  if maker == nil or not b.component:
    raise newException(PropError, "no creatable component class to stand in for " & name)
  let old = standInTable.getOrDefault(name)
  if old != nil and old.parent == b: return old
  let ci = newClassInfo(name, b.nimType, b)
  ci.standIn = true
  ci.component = true
  ci.protoParent = b.protoParent
  ci.matches = proc(o: Obj): bool =
    o of Component and Component(o).designClass != nil and
      StandInTag(Component(o).designClass).cls == ci
  let create = maker.create
  ci.create = proc(owner: Component, parent: Obj): Obj =
    result = create(owner, parent)
    Component(result).designClass = StandInTag(cls: ci)
  standInTable[name] = ci
  ci

proc removeStandIns*() =
  ## Forgets every stand-in class (another project is opened). Objects built
  ## from one keep their class.
  standInTable.clear()

func isStandIn*(ci: ClassInfo): bool = ci != nil and ci.standIn

proc addCollection*(ci: ClassInfo, name, childClass: string, ops: CollectionOps,
                    cat = pcData) =
  ci.addProp collectionProp(name, childClass, ops, cat)

proc allClasses*(): seq[ClassInfo] = classList

proc depth*(ci: ClassInfo): int = ci.level

proc isA*(ci, base: ClassInfo): bool =
  ## `ci` is `base` or inherits from it.
  var c = ci
  while c != nil:
    if c == base: return true
    c = c.parent

proc classOf*(o: Obj): ClassInfo =
  ## The most derived registered class `o` is an instance of (a user subclass
  ## of `Panel` answers `Panel`); nil when none matches.
  if o == nil: return nil
  # a stand-in has the run-time type of its base, so it is tagged per object
  if o of Component and Component(o).designClass != nil:
    return StandInTag(Component(o).designClass).cls
  # the first word of a ref object is its run-time type: the answer only
  # depends on it, so it is looked up once per type
  let key = cast[ptr pointer](o)[]
  if classOfCache.hasKey(key): return classOfCache[key]
  var best = 0
  for ci in classList:
    if ci.matches != nil and ci.matches(o):
      let d = ci.depth
      # equally deep: a class registered without its Nim base (`ShellListView`,
      # which does not publish the properties of `ListView`) comes after it
      if d >= best:
        best = d
        result = ci
  classOfCache[key] = result

proc inApplyOrder(props: seq[PropInfo]): seq[PropInfo] =
  ## `props` with every property after those it depends on (`propdeps`),
  ## otherwise in the given order.
  var names: seq[string]
  for p in props: names.add p.name
  for i in applyOrder(names): result.add props[i]

proc propsOf*(ci: ClassInfo): seq[PropInfo] =
  ## Every property of the class including inherited ones: ancestors' first,
  ## each in registration order, a property that depends on others (`propdeps`)
  ## behind them. A property redeclared in a subclass replaces the inherited
  ## one in place. This is the order a form file is written and applied in.
  if ci == nil: return @[]
  if ci.propsStamp == registryStamp: return ci.propsCache
  var chain: seq[ClassInfo]
  var c = ci
  while c != nil:
    chain.add c
    c = c.parent
  var all: seq[PropInfo]
  for i in countdown(chain.high, 0):
    for p in chain[i].props:
      var found = -1
      for j in 0 ..< all.len:
        if all[j].name == p.name: found = j
      if found >= 0: all[found] = p else: all.add p
  ci.propsCache = inApplyOrder(all)
  ci.propsStamp = registryStamp
  ci.propsCache

proc isDescendantOf*(o: Obj, className: string): bool =
  let ci = classOf(o)
  let base = classByName(className)
  ci != nil and base != nil and ci.isA(base)

# ------------------------------------------------------------ sub-properties

const
  SpacingSubs = ["left", "top", "right", "bottom"]
  ConstraintSubs = ["minWidth", "minHeight", "maxWidth", "maxHeight"]
  FontSubs = ["family", "size", "style", "color"]

proc fontStyleNames*(): seq[string] = enumNamesOf(FontStyle)

proc subNames*(kind: PropKind): seq[string] =
  ## Names of the sub-properties of a composite kind.
  case kind
  of pkFont: @FontSubs
  of pkSpacing: @SpacingSubs
  of pkConstraints: @ConstraintSubs
  else: @[]

proc getSub*(v: PropValue, sub: string): PropValue =
  ## The part `sub` of a composite value.
  case v.kind
  of pkFont:
    case sub
    of "family": return pvString(v.font.family)
    of "size": return pvFloat(float(v.font.size))
    of "style": return pvSet(setToBits(v.font.style))
    of "color": return pvColor(v.font.color)
    else: discard
  of pkSpacing:
    case sub
    of "left": return pvFloat(float(v.spacing.left))
    of "top": return pvFloat(float(v.spacing.top))
    of "right": return pvFloat(float(v.spacing.right))
    of "bottom": return pvFloat(float(v.spacing.bottom))
    else: discard
  of pkConstraints:
    case sub
    of "minWidth": return pvFloat(float(v.cons.minWidth))
    of "minHeight": return pvFloat(float(v.cons.minHeight))
    of "maxWidth": return pvFloat(float(v.cons.maxWidth))
    of "maxHeight": return pvFloat(float(v.cons.maxHeight))
    else: discard
  else: discard
  raise newException(PropError, "no sub-property `" & sub & "`")

proc num(x: PropValue): float =
  case x.kind
  of pkFloat: x.f
  of pkInt: float(x.i)
  else: raise kindError("a number", x)

proc withSub*(v: PropValue, sub: string, x: PropValue): PropValue =
  ## `v` with its part `sub` replaced by `x`.
  result = v
  case v.kind
  of pkFont:
    case sub
    of "family":
      if x.kind != pkString: raise kindError("a string", x)
      result.font.family = x.s
    of "size": result.font.size = float32(num(x))
    of "style":
      if x.kind != pkSet: raise kindError("a set", x)
      result.font.style = bitsToSet[FontStyle](x.bits)
    of "color":
      if x.kind != pkColor: raise kindError("a colour", x)
      result.font.color = x.color
    else: raise newException(PropError, "no sub-property `" & sub & "`")
  of pkSpacing:
    case sub
    of "left": result.spacing.left = float32(num(x))
    of "top": result.spacing.top = float32(num(x))
    of "right": result.spacing.right = float32(num(x))
    of "bottom": result.spacing.bottom = float32(num(x))
    else: raise newException(PropError, "no sub-property `" & sub & "`")
  of pkConstraints:
    case sub
    of "minWidth": result.cons.minWidth = float32(num(x))
    of "minHeight": result.cons.minHeight = float32(num(x))
    of "maxWidth": result.cons.maxWidth = float32(num(x))
    of "maxHeight": result.cons.maxHeight = float32(num(x))
    else: raise newException(PropError, "no sub-property `" & sub & "`")
  else: raise newException(PropError, "no sub-property `" & sub & "`")

proc subKindOf(kind: PropKind, sub: string): PropKind =
  case kind
  of pkFont:
    case sub
    of "family": pkString
    of "style": pkSet
    of "color": pkColor
    else: pkFloat
  else: pkFloat

proc makeBitSub(parent: PropInfo, bit: int, en: string): PropInfo =
  result = PropInfo(name: parent.name & "." & en, kind: pkBool,
                    category: parent.category, typeName: "bool", stored: false,
                    declaredIn: parent.declaredIn)
  result.get = proc(o: Obj): PropValue = pvBool(hasBit(parent.get(o).bits, bit))
  result.set = proc(o: Obj, v: PropValue) =
    if v.kind != pkBool: raise kindError("a bool", v)
    var cur = parent.get(o)
    cur.bits = withBit(cur.bits, bit, v.b)
    parent.set(o, cur)

proc makeSub(parent: PropInfo, sub: string): PropInfo =
  result = PropInfo(name: parent.name & "." & sub, kind: subKindOf(parent.kind, sub),
                    category: parent.category, typeName: "float32", stored: false,
                    declaredIn: parent.declaredIn)
  if result.kind == pkSet:
    result.enumNames = fontStyleNames()
    result.typeName = "set[FontStyle]"
  if result.kind == pkString: result.typeName = "string"
  if result.kind == pkColor: result.typeName = "Color"
  result.get = proc(o: Obj): PropValue = getSub(parent.get(o), sub)
  result.set = proc(o: Obj, v: PropValue) =
    parent.set(o, withSub(parent.get(o), sub, v))

proc subProps*(p: PropInfo): seq[PropInfo] =
  ## Expandable parts of a property as virtual properties named
  ## `"font.size"`, `"margins.left"`, `"anchors.akLeft"` (one bool per element
  ## of a set). Their getters and setters read and write through `p`.
  if p.subs.len > 0 or p.kind in {pkBool, pkInt, pkFloat, pkString, pkEnum, pkColor,
                                  pkObject, pkImage, pkImages, pkStrings,
                                  pkCollection, pkEvent}:
    return p.subs
  if p.kind == pkSet:
    for i, en in p.enumNames: p.subs.add makeBitSub(p, i, en)
  else:
    for sn in subNames(p.kind): p.subs.add makeSub(p, sn)
  p.subs

proc lookupProp(ci: ClassInfo, name: string): PropInfo =
  let parts = if '.' in name: name.split('.') else: @[name]
  var c = ci
  var cur: PropInfo = nil
  while c != nil and cur == nil:
    for p in c.props:
      if p.name == parts[0]:
        cur = p
        break
    c = c.parent
  if cur == nil: return nil
  var path = parts[0]
  for i in 1 ..< parts.len:
    path.add "." & parts[i]
    var next: PropInfo = nil
    for s in subProps(cur):
      if s.name == path:
        next = s
        break
    if next == nil: return nil
    cur = next
  cur

proc findProp*(ci: ClassInfo, name: string): PropInfo =
  ## Property `name` (inherited ones included); nil when there is none. A dotted
  ## name addresses a sub-property (`"font.size"`, `"anchors.akLeft"`,
  ## `"font.style.fsBold"`). Answers are cached per class until a property is
  ## added.
  if ci == nil: return nil
  if ci.indexStamp != registryStamp:
    ci.propIndex.clear()
    ci.indexStamp = registryStamp
  if ci.propIndex.hasKey(name): return ci.propIndex[name]
  result = ci.lookupProp(name)
  ci.propIndex[name] = result

proc modProp*(ci: ClassInfo, name: string): PropInfo =
  ## Finds `name` for a `registerClass` modifier; raises `PropError` if unknown
  ## or a sub-property, and shallow-copies an inherited `PropInfo` so subclasses
  ## do not mutate the parent's entry.
  if '.' in name:
    raise newException(PropError, "registerClass " & ci.name & ": cannot modify sub-property `" & name & "`")
  let p = ci.findProp(name)
  if p == nil:
    raise newException(PropError, "registerClass " & ci.name & ": unknown property `" & name & "`")
  if p.declaredIn == ci: return p
  result = PropInfo()
  result[] = p[]
  result.subs = @[]
  ci.addProp(result)

# ------------------------------------------------------- stand-in objects

func standInTag(o: Obj): StandInTag =
  result = nil
  if o != nil and o of Component and Component(o).designClass != nil:
    result = StandInTag(Component(o).designClass)

proc storedName(tag: StandInTag, name: string): string =
  ## One element of a set (`font.style.fsBold`) is saved as the whole set.
  let dot = name.rfind('.')
  if dot > 0:
    let parent = tag.cls.findProp(name[0 ..< dot])
    if parent != nil and parent.kind == pkSet: return name[0 ..< dot]
  name

proc isNotedStored*(o: Obj, name: string): bool =
  let tag = standInTag(o)
  tag != nil and tag.storedName(name) in tag.stored

proc noteStored*(o: Obj, name: string): bool {.discardable.} =
  ## A stand-in writes `name` from now on even at the base class's default,
  ## which the real class need not share. True when that was not so before;
  ## does nothing for other objects.
  let tag = standInTag(o)
  result = false
  if tag == nil: return
  let n = tag.storedName(name)
  if n notin tag.stored:
    tag.stored.add n
    result = true

proc forgetStored*(o: Obj, name: string) =
  ## Takes `name` of a stand-in back to "written when not default", for a
  ## "revert to default" command.
  let tag = standInTag(o)
  if tag == nil: return
  let i = tag.stored.find(tag.storedName(name))
  if i >= 0: tag.stored.delete i

proc dropKept*(o: Obj, name: string) =
  let tag = standInTag(o)
  if tag == nil: return
  for i in countdown(tag.kept.high, 0):
    if tag.kept[i].prop.name == name: tag.kept.delete i

proc keepProp*(o: Obj, p: NfmProp) =
  ## Keeps a form file entry that the base class of the stand-in `o` cannot
  ## take, replacing one of the same name; `keptProps` gives it back.
  let tag = standInTag(o)
  if tag == nil: return
  var k = KeptProp(prop: p, info: tag.cls.findProp(p.name))
  if k.info != nil: k.was = k.info.get(o)
  for x in tag.kept.mitems:
    if x.prop.name == p.name:
      x = k
      return
  tag.kept.add k

proc keptProps*(o: Obj): seq[NfmProp] =
  ## The entries to write back, in the order read; one whose property was
  ## changed since is left out.
  result = @[]
  let tag = standInTag(o)
  if tag == nil: return
  for k in tag.kept:
    if k.info == nil or k.info.get(o) == k.was: result.add k.prop

proc unknownProps*(o: Obj): seq[tuple[name, value: string]] =
  ## The properties and events of the stand-in `o` that its base class cannot
  ## take, as text (a handler name for an event, elements joined by ", " for a
  ## set or list).
  result = @[]
  for p in keptProps(o):
    let v = p.value
    result.add (p.name, if v.items.len > 0: v.items.join(", ") else: v.text)

# ------------------------------------------------------------ object access

proc defaultEventOf*(o: Obj): string =
  ## The event a double click on `o` in a designer creates a handler for
  ## (Delphi's default event): the `defaultEvent` of its class or of the
  ## nearest ancestor class that names an event the object has; failing that
  ## `onClick`, `onChange`, `onTimer`, `onExecute` or the first event, "" when
  ## it has none.
  let ci = classOf(o)
  if ci == nil: return ""
  var c = ci
  while c != nil:
    if c.defaultEvent.len > 0:
      let p = ci.findProp(c.defaultEvent)
      if p != nil and p.kind == pkEvent: return c.defaultEvent
    c = c.parent
  for ev in ["onClick", "onChange", "onTimer", "onExecute"]:
    let p = ci.findProp(ev)
    if p != nil and p.kind == pkEvent: return ev
  for p in ci.propsOf:
    if p.kind == pkEvent: return p.name

proc requireProp(o: Obj, name: string): PropInfo =
  let ci = classOf(o)
  if ci == nil:
    raise newException(PropError, "object is not of a registered class")
  result = ci.findProp(name)
  if result == nil:
    raise newException(PropError, "class " & ci.name & " has no property `" & name & "`")

proc getProp*(o: Obj, name: string): PropValue =
  requireProp(o, name).get(o)

proc setProp*(o: Obj, name: string, v: PropValue) =
  ## Sets a property by name (`"font.size"` works). Raises `PropError` for an
  ## unknown property or a value of the wrong kind.
  requireProp(o, name).set(o, v)
  noteStored(o, name)

proc enumValue*(p: PropInfo, name: string): int =
  ## Ordinal of the enum value (or set element) called `name`; -1 when unknown.
  p.enumNames.find(name)

proc enumName*(p: PropInfo, ordinal: int): string =
  if ordinal in 0 ..< p.enumNames.len: p.enumNames[ordinal] else: $ordinal

proc ensureDefaults(ci: ClassInfo) =
  if ci == nil: return
  if ci.defaultsStamp == registryStamp: return
  ci.defaultsStamp = registryStamp
  ci.defaults.clear()
  var cur = ci
  while cur != nil and cur.create == nil: cur = cur.parent
  if cur == nil: return
  var pp = ci
  while pp != nil and pp.protoParent == nil: pp = pp.parent
  var proto: Obj
  try: proto = cur.create(nil, (if pp != nil: pp.protoParent() else: nil))
  except CatchableError: proto = nil
  if proto == nil: return
  # An abstract subclass may only have an ancestor's constructor. Its
  # prototype cannot be passed to getters declared on the subclass.
  let measured = if ci.abstract: cur else: ci
  for p in measured.propsOf:
    if p.kind == pkEvent: ci.defaults[p.name] = pvEvent("")
    else:
      try: ci.defaults[p.name] = p.get(proto)
      except CatchableError: discard

proc defaultOf*(ci: ClassInfo, p: PropInfo): PropValue =
  ## Value of `p` in a freshly created instance of `ci` (the value is not
  ## stored when equal to it). Sub-properties work too.
  if ci == nil or p == nil:
    return PropValue(kind: (if p != nil: p.kind else: pkBool))
  ci.ensureDefaults()
  let parts = if '.' in p.name: p.name.split('.') else: @[p.name]
  if ci.defaults.hasKey(parts[0]):
    result = ci.defaults[parts[0]]
    var cur = ci.findProp(parts[0])
    for i in 1 ..< parts.len:
      if cur == nil: return PropValue(kind: p.kind)
      if cur.kind == pkSet:
        result = pvBool(hasBit(result.bits, cur.enumValue(parts[i])))
      else:
        result = getSub(result, parts[i])
      cur = ci.findProp(parts[0 .. i].join("."))
    return
  PropValue(kind: p.kind)

proc isDefault*(o: Obj, p: PropInfo): bool =
  ## True when `p` has the value of a fresh instance of the object's class.
  let ci = classOf(o)
  if ci == nil or p == nil: return false
  let base = if '.' in p.name: p.name[0 ..< p.name.find('.')] else: p.name
  let bp = ci.findProp(base)
  if bp != nil and bp.skipWhen != nil and bp.skipWhen(o): return true
  if bp != nil and bp.keepWhen != nil and bp.keepWhen(o): return false
  var inheritsFrom: PropValue
  var hasInherited = false
  if bp != nil and bp.defaultWhen.len > 0:
    let flag = ci.findProp(bp.defaultWhen)
    if flag != nil and flag.kind == pkBool:
      if flag.get(o).b: return true
      # only where a fresh instance inherits (a CodeEdit starts with its own font)
      if bp.inherited != nil and defaultOf(ci, flag).b:
        inheritsFrom = bp.inherited(o)
        hasInherited = true
  if p.kind == pkEvent:
    return handlerNameOf(o, p.name).len == 0 and not p.isAssigned(o)
  ci.ensureDefaults()
  if not ci.defaults.hasKey(base): return false
  let mine = p.get(o)
  if mine != defaultOf(ci, p): return false
  # an own value equal to the class default still has to be written when the
  # parent's differs: the reload would inherit the parent's
  if hasInherited:
    var v = inheritsFrom
    let parts = p.name.split('.')
    var cur = bp
    for i in 1 ..< parts.len:
      if cur == nil: break
      if cur.kind == pkSet: v = pvBool(hasBit(v.bits, cur.enumValue(parts[i])))
      else: v = getSub(v, parts[i])
      cur = ci.findProp(parts[0 .. i].join("."))
    if v != mine: return false
  true

proc isDefault*(o: Obj, name: string): bool =
  let p = requireProp(o, name)
  isDefault(o, p)

proc createObject*(ci: ClassInfo, owner: Component, parent: Obj): Obj =
  ## Creates an instance (and attaches it to `parent` when the class needs
  ## that done separately). Raises `PropError` for an abstract class.
  if ci == nil:
    raise newException(PropError, "class is nil")
  var c = ci
  while c != nil and c.create == nil: c = c.parent
  if c == nil or ci.abstract:
    raise newException(PropError, "class " & ci.name & " cannot be created")
  result = c.create(owner, parent)
  var a = ci
  while a != nil and a.attach == nil: a = a.parent
  if a != nil and parent != nil: a.attach(parent, result)

proc kidsOf*(o: Obj): seq[Obj] =
  ## The owned children `o` shows in a form tree.
  var c = classOf(o)
  while c != nil:
    if c.kids != nil: return c.kids(o)
    c = c.parent

# --------------------------------------------------------------- helpers

proc asContainer*(p: Obj): Container =
  if p == nil: return nil
  if p of Container: return Container(p)
  raise newException(PropError, "the parent is not a container")

proc asOwner*(owner: Component, parent: Obj): Component =
  if parent != nil and parent of Component: Component(parent) else: owner

proc toObjs*[T](xs: openArray[T]): seq[Obj] =
  for x in xs: result.add Obj(x)

proc noKids*(): seq[Obj] = @[]

# ------------------------------------------------------------------- macro

proc propStmt(cls, ci: NimNode, name: string, typ: NimNode, cat: string,
              getter, setter: NimNode): NimNode =
  let c = ident"c"
  let v = ident"v"
  var g, s: NimNode
  if getter == nil:
    let acc = newDotExpr(c, ident(name))
    g = quote do:
      proc(`c`: `cls`): `typ` = `acc`
    s = quote do:
      proc(`c`: `cls`, `v`: `typ`) = `acc` = `v`
  else:
    g = quote do:
      proc(`c`: `cls`): `typ` = `getter`(`c`)
    s = quote do:
      proc(`c`: `cls`, `v`: `typ`) = `setter`(`c`, `v`)
  let catId = ident("pc" & cat)
  let nameLit = newLit(name)
  let typeLit = newLit(typ.repr.replace("\n", " "))
  result = quote do:
    addProp(`ci`, propInfo[`cls`, `typ`](`nameLit`, `catId`, `typeLit`, `g`, `s`))

macro registerClass*(args: varargs[untyped]): untyped =
  ## Registers a class and its properties; see the module comment.
  if args.len < 1:
    error("registerClass: expected `registerClass(Type, parent = Base): <properties>`", args)
  let hasBody = args[^1].kind == nnkStmtList
  let lastOpt = if hasBody: args.len - 2 else: args.len - 1
  let cls = args[0]
  var tname = cls.repr
  var parentName = ""
  var abstract = false
  var createExpr, attachExpr, kidsExpr, protoExpr: NimNode = nil
  for i in 1 .. lastOpt:
    let a = args[i]
    if a.kind != nnkExprEqExpr:
      error("registerClass: expected `name = value`", a)
    let k = a[0].strVal
    case k
    of "parent":
      if not (a[1].kind == nnkNilLit): parentName = a[1].repr
    of "abstract": abstract = a[1].eqIdent("true")
    of "name": tname = a[1].strVal
    of "create": createExpr = a[1]
    of "attach": attachExpr = a[1]
    of "kids": kidsExpr = a[1]
    of "protoParent": protoExpr = a[1]
    else: error("registerClass: unknown option `" & k & "`", a)
  let ci = genSym(nskLet, "ci")
  var stmts = newStmtList()
  let nameLit = newLit(tname)
  let typeLit = newLit(cls.repr)
  let parentLit = newLit(parentName)
  stmts.add quote do:
    let `ci` = newClassInfo(`nameLit`, `typeLit`,
                            (if `parentLit`.len > 0: classByName(`parentLit`) else: nil))
    if `parentLit`.len > 0 and (`ci`.parent == nil or `ci`.parent.standIn):
      raise newException(PropError, "registerClass " & `nameLit` &
                         ": parent class " & `parentLit` & " is not registered")
  let o = ident"o"
  stmts.add quote do:
    `ci`.matches = proc(`o`: Obj): bool = `o` of `cls`
    `ci`.component = `cls` is Component
  if abstract:
    stmts.add quote do:
      `ci`.abstract = true
  elif createExpr != nil:
    let owner = ident"owner"
    let parent = ident"parent"
    stmts.add quote do:
      `ci`.create = proc(`owner`: Component, `parent`: Obj): Obj = Obj(`createExpr`)
  else:
    let ctor = ident("new" & cls.repr)
    let owner = ident"owner"
    let parent = ident"parent"
    stmts.add quote do:
      `ci`.create = proc(`owner`: Component, `parent`: Obj): Obj =
        when `cls` is Control: Obj(`ctor`(asContainer(`parent`)))
        else: Obj(`ctor`(asOwner(`owner`, `parent`)))
  if attachExpr != nil:
    let parent = ident"parent"
    let child = ident"child"
    stmts.add quote do:
      `ci`.attach = proc(`parent`, `child`: Obj) = `attachExpr`
  if protoExpr != nil:
    stmts.add quote do:
      `ci`.protoParent = proc(): Obj = Obj(`protoExpr`)
  if kidsExpr != nil:
    let selfId = ident"self"
    stmts.add quote do:
      `ci`.kids = proc(`o`: Obj): seq[Obj] =
        let `selfId` = `cls`(`o`)
        `kidsExpr`

  proc walk(stmts: var NimNode, body: NimNode, cat: string, cls, ci: NimNode) =
    for st in body:
      case st.kind
      of nnkCommentStmt: discard
      of nnkCommand, nnkCall:
        let head = st[0]
        if head.kind == nnkIdent and head.eqIdent("category") and st.len == 3 and
           st[^1].kind == nnkStmtList:
          walk(stmts, st[^1], st[1].strVal, cls, ci)
        elif head.kind == nnkIdent and head.eqIdent("prop") and st.len == 5:
          stmts.add propStmt(cls, ci, st[1].strVal, st[2], cat, st[3], st[4])
        elif head.kind == nnkIdent and head.eqIdent("nostore"):
          for j in 1 ..< st.len:
            let nm = newLit(st[j].strVal)
            stmts.add quote do:
              modProp(`ci`, `nm`).stored = false
        elif head.kind == nnkIdent and head.eqIdent("hide"):
          for j in 1 ..< st.len:
            let nm = newLit(st[j].strVal)
            stmts.add quote do:
              modProp(`ci`, `nm`).hidden = true
        elif head.kind == nnkIdent and (head.eqIdent("skipWhen") or head.eqIdent("keepWhen")) and
             st.len == 3:
          let nm = newLit(st[1].strVal)
          let field = ident(head.strVal)
          let cond = st[2]
          let selfId = ident"self"
          let o = ident"o"
          stmts.add quote do:
            modProp(`ci`, `nm`).`field` = proc(`o`: Obj): bool =
              let `selfId` = `cls`(`o`)
              `cond`
        elif head.kind == nnkIdent and head.eqIdent("defaultWhen") and st.len == 3:
          let nm = newLit(st[1].strVal)
          let flag = newLit(st[2].strVal)
          stmts.add quote do:
            modProp(`ci`, `nm`).defaultWhen = `flag`
        elif head.kind == nnkIdent and st.len == 2 and st[1].kind == nnkStmtList and
             st[1].len == 1:
          stmts.add propStmt(cls, ci, head.strVal, st[1][0], cat, nil, nil)
        else:
          error("registerClass: expected `name: Type`, `prop name, Type, get, set`, " &
                "`category X:`, `nostore a, b` or `defaultWhen a, b`", st)
      else:
        error("registerClass: unsupported statement", st)
  if hasBody: walk(stmts, args[^1], "Behaviour", cls, ci)
  stmts.add quote do:
    registerClassInfo(`ci`)
  result = newBlockStmt(stmts)

func categoryName*(c: PropCategory): string =
  case c
  of pcLayout: "Layout"
  of pcAppearance: "Appearance"
  of pcBehaviour: "Behaviour"
  of pcData: "Data"
  of pcEvents: "Events"
