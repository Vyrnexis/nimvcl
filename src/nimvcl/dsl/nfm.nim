## NIF form files (the Delphi `.dfm` analogue). A form file
## describes a tree of objects and their non-default properties; the designer
## writes it, `loadForm` turns it into a typed form at compile time, and
## `loadNfm` builds the same tree at run time from the property registry
## (`props.nim`). See docs/guide/form-files.md for the reference.
##
## ```
## (.nif27)
## (form :MainForm Form
##   (caption "Sign in")
##   (width 420)
##   (object :okButton Button
##     (caption "OK")
##     (anchors (set akRight akBottom))
##     (font (size 16))
##     (onClick okClick)))
## ```
##
## This is the full module (IDE, tools, run-time loading). It re-exports
## lighter ones:
##
## * `nfmsyntax`: the syntax tree and `parseNfm`, the importer for legacy `.nfm`
##   files (no dependencies beyond `std`, so it also runs inside macros);
## * `nifform`: the NIF reader and writer (`parseNifForm`, `writeNifForm`), which
##   this module re-exports;
## * `formload`: the `loadForm` macro, which needs no registry. An application
##   that only uses `loadForm` should import `nimvcl/dsl/formload` and the
##   modules of its controls instead of this one.
##
## What is defined here is the run-time use of the registry: `loadNfm`,
## `formToNfm`, `nfmToFormMacro`.

import std/syncio
import std/[strutils, tables, os, sets, hashes, math, sequtils]
import ../graphics/[color, image]
import ../core/[component, control, form, timer, datamodule]
import ../controls/[common, codeedit, frame, menus, listview, actions, flowpanel, docking, inspector, toolbar, checkbox, button, radiobutton, toggleswitch, trayicon]
import ./props_std
import ./nfmsyntax {.all.}
import ./[formload, nifform]
import ./propdeps
export nfmsyntax, formload, nifform
export flowpanel.parseGridSizes, flowpanel.gridSizesToText

# ===================================================================== runtime

proc toNfmValue*(info: PropInfo, v: PropValue): NfmValue =
  ## The text-form value of a property value; raises `PropError` for values with
  ## no text form (images, composite kinds, unnamed objects).
  case v.kind
  of pkBool: nfmBool(v.b)
  of pkInt: nfmInt(v.i)
  of pkFloat:
    if classify(v.f) in {fcNan, fcInf, fcNegInf}:
      raise newException(PropError, "property `" & info.name &
                         "` is not a finite number (nothing to save)")
    let t = formatNumber(v.f)
    NfmValue(kind: (if '.' in t or 'e' in t: nvFloat else: nvInt), text: t)
  of pkString: nfmString(v.s)
  of pkEnum: nfmIdent(info.enumName(v.i))
  of pkSet:
    var r = NfmValue(kind: nvSet)
    for i, en in info.enumNames:
      if hasBit(v.bits, i): r.items.add en
    r
  of pkColor: NfmValue(kind: nvColor, text: v.color.toHex)
  of pkObject:
    if v.obj == nil: nfmIdent("nil")
    elif objectName(v.obj).len == 0:
      raise newException(PropError, "a referenced object needs a name")
    else: nfmIdent(objectName(v.obj))
  of pkStrings: NfmValue(kind: nvList, items: v.strs)
  of pkEvent: nfmIdent(v.handler)
  of pkImage:
    if v.image == nil or v.image.source.len == 0:
      raise newException(PropError, "property `" & info.name &
                         "` has an image without a file path (nothing to save)")
    nfmString(v.image.source)
  of pkImages:
    var r = NfmValue(kind: nvList)
    for i, img in v.imgs:
      if img == nil or img.source.len == 0:
        # Dropping a slot changes every following imageIndex reference.
        raise newException(PropError, "property `" & info.name & "` image at index " &
                           $i & " has no file path")
      r.items.add img.source
    r
  of pkFont, pkSpacing, pkConstraints, pkCollection:
    raise newException(PropError, "property `" & info.name & "` has no text form")

type
  NfmOptions* = ref object
    ## How `loadNfm` treats problems and handlers.
    frameStack: seq[string]
    snapshot: bool
    standIns: Table[string, ClassInfo]   ## classes of live objects, ahead of the registry
    strict*: bool                 ## true: unknown classes/properties/handlers raise `NfmError`; false: they are skipped and listed in `warnings`
    baseDir*: string              ## image paths of the file (`picture = 'images/a.png'`) are relative to this folder; "" = the folder of the form file (or the current one)
    overrideHandlers*: HandlerResolver
      ## Inherited forms: asked, after the ancestor is built, for the descendant's
      ## version of every handler the ancestor chain bound (by the same name; the
      ## usual `Button1Click` in both forms). A box it returns replaces the
      ## ancestor's binding of that event; nil keeps the ancestor's.
    handlers*: HandlerResolver    ## binds `onXxx = name` to code; nil: names are only recorded
    designMode*: bool             ## Editable dock panels and inert timers.
    referenceObjects*: Table[string, Obj]  ## Existing objects for pasted fragments. Local names win.
    warnings*: seq[string]        ## problems found while `strict` is false; also images that could not be loaded (a missing image never raises: a blank 1x1 image that keeps the path stands in, so saving the form does not lose it)

proc newNfmOptions*(strict = true, handlers: HandlerResolver = nil): NfmOptions =
  NfmOptions(strict: strict, handlers: handlers)

proc notifyHandlers*(table: Table[string, NotifyEvent]): HandlerResolver =
  ## A resolver for events of type `NotifyEvent` that looks names up in `table`.
  result = proc(handler, eventType: string): RootRef =
    if eventType == "NotifyEvent" and table.hasKey(handler):
      HandlerBox[NotifyEvent](fn: table[handler])
    else: nil

proc findClass(opt: NfmOptions, name: string): ClassInfo =
  result = opt.standIns.getOrDefault(name)
  if result == nil: result = classByName(name)

proc problem(opt: NfmOptions, file: string, line, col: int, msg: string) =
  if opt.strict: raise nfmError(file, line, col, msg)
  opt.warnings.add (if file.len > 0: file & ":" else: "") & $line & ":" & $col & ": " & msg

proc enumList(info: PropInfo): string =
  var parts: seq[string]
  for n in info.enumNames: parts.add n
  parts.join(", ")

type AncestorEntry = object
  source: string
  root: NfmNode

const ancestorCacheLimit = 64
var ancestorCache: OrderedTable[string, AncestorEntry]

proc parseCached(path: string): NfmNode =
  ## Reuse the parsed and legacy-renamed tree while the file contents match.
  ## Reading the source also detects edits that leave file metadata unchanged.
  let key = absolutePath(path)
  let source = readFile(path)
  if ancestorCache.hasKey(key):
    let e = ancestorCache[key]
    if e.source == source: return e.root
  result = parseFormText(source, path)
  legacyNames(result)
  if ancestorCache.len >= ancestorCacheLimit and not ancestorCache.hasKey(key):
    for oldest in ancestorCache.keys:
      ancestorCache.del(oldest)
      break
  ancestorCache[key] = AncestorEntry(source: source, root: result)

proc loadPicture(opt: NfmOptions, baseDir, file: string, v: NfmValue,
                 path: string): Image =
  ## The image of a form file path; a blank stand-in (with the path) and a
  ## warning when the file cannot be read.
  let full = if path.isAbsolute: path else: baseDir / path
  try:
    result = loadImage(full)
  except CatchableError as e:
    result = newImage(1, 1)
    opt.warnings.add (if file.len > 0: file & ":" else: "") & $v.line & ":" & $v.col &
                     ": cannot load image `" & path & "`: " & e.msg
  result.source = path

proc parseNfmInt(s: string): int =
  ## Parses a decimal or NIF base-prefixed integer (`0x`, `0o`, `0b`, optional
  ## leading `+`/`-`). Raises `ValueError` on invalid or out-of-range input.
  if s.len == 0: raise newException(ValueError, "empty integer")
  var neg = false
  var i = 0
  if s[0] == '-': neg = true; i = 1
  elif s[0] == '+': i = 1
  if i + 2 <= s.len and s[i] == '0' and s[i + 1] in {'x', 'X', 'o', 'O', 'b', 'B'}:
    let radix = case s[i + 1]
      of 'x', 'X': 16'u64
      of 'o', 'O': 8'u64
      else: 2'u64
    var u = 0'u64
    var digits = 0
    for ch in s[i + 2 .. ^1]:
      if ch == '_': continue
      let d = case ch
        of '0'..'9': uint64(ord(ch) - ord('0'))
        of 'a'..'f': uint64(ord(ch) - ord('a') + 10)
        of 'A'..'F': uint64(ord(ch) - ord('A') + 10)
        else: 99'u64
      if d >= radix: raise newException(ValueError, "invalid digit `" & ch & "`")
      # checked accumulation: `u * radix + d` must fit 64 bits, for every radix
      if u > (high(uint64) - d) div radix: raise newException(ValueError, "integer overflow")
      u = u * radix + d
      inc digits
    if digits == 0: raise newException(ValueError, "no digits")
    if neg:
      if u > uint64(high(int)) + 1'u64: raise newException(ValueError, "integer overflow")
      if u == uint64(high(int)) + 1'u64: return low(int)
      return -int(u)
    else:
      if u > uint64(high(int)): raise newException(ValueError, "integer overflow")
      return int(u)
  parseInt(s)

proc convertValue(info: PropInfo, v: NfmValue, file: string,
                  byName: Table[string, Obj], opt: NfmOptions,
                  baseDir: string): PropValue =
  ## Raises `NfmError` (at the value's position) when `v` does not fit `info`.
  template bad(msg: string) = raise nfmError(file, v.line, v.col, msg)
  case info.kind
  of pkBool:
    if v.kind != nvBool: bad("`" & info.name & "` expects true or false")
    pvBool(v.text == "true")
  of pkInt:
    if v.kind != nvInt: bad("`" & info.name & "` expects a whole number")
    try: pvInt(parseNfmInt(v.text))
    except ValueError: bad("`" & info.name & "`: `" & v.text & "` is not a valid whole number")
  of pkFloat:
    if v.kind notin {nvInt, nvFloat}: bad("`" & info.name & "` expects a number")
    var f: float
    try:
      if v.kind == nvInt: f = float(parseNfmInt(v.text))
      else: f = parseFloat(v.text)
    except ValueError:
      bad("`" & info.name & "`: `" & v.text & "` is not a valid number")
    if not info.takesFloat(f):
      bad("`" & info.name & "`: `" & v.text & "` is not a finite number")
    pvFloat(f)
  of pkString:
    if v.kind != nvString: bad("`" & info.name & "` expects a 'string'")
    pvString(v.text)
  of pkEnum:
    if v.kind != nvIdent: bad("`" & info.name & "` expects one of: " & enumList(info))
    let i = info.enumValue(v.text)
    if i < 0:
      bad("`" & v.text & "` is not a value of " & info.typeName & " (property `" &
          info.name & "`); use one of: " & enumList(info))
    pvEnum(i)
  of pkSet:
    if v.kind != nvSet:
      bad("`" & info.name & "` expects a set like [" & info.enumNames[0] & "]; elements: " &
          enumList(info))
    var bits = 0'i64
    for it in v.items:
      let i = info.enumValue(it)
      if i < 0:
        bad("`" & it & "` is not an element of " & info.typeName & " (property `" &
            info.name & "`); use: " & enumList(info))
      bits = withBit(bits, i, true)
    pvSet(bits)
  of pkColor:
    if v.kind != nvColor: bad("`" & info.name & "` expects a colour like #336699")
    try: pvColor(parseColor(v.text))
    except ValueError: bad("`" & info.name & "`: `" & v.text & "` is not a valid colour")
  of pkStrings:
    if v.kind != nvList: bad("`" & info.name & "` expects a list like ( 'a' 'b' )")
    pvStrings(v.items)
  of pkObject:
    if v.kind != nvIdent: bad("`" & info.name & "` expects the name of an object (or nil)")
    if v.text == "nil": pvObject(nil)
    elif byName.hasKey(v.text): pvObject(byName[v.text], v.text)
    elif opt.referenceObjects.hasKey(v.text): pvObject(opt.referenceObjects[v.text], v.text)
    else: bad("`" & v.text & "` (value of `" & info.name & "`) is not an object of this form")
  of pkEvent:
    if v.kind != nvIdent or not validHandlerName(v.text):
      bad("`" & info.name & "` expects a handler name (letters, digits and `_`)")
    pvEvent(v.text)
  of pkImage:
    if v.kind != nvString: bad("`" & info.name & "` expects the path of an image file, like 'images/logo.png'")
    if v.text.len == 0: PropValue(kind: pkImage, image: nil)
    else: PropValue(kind: pkImage, image: loadPicture(opt, baseDir, file, v, v.text))
  of pkImages:
    if v.kind != nvList: bad("`" & info.name & "` expects a list of image paths like ( 'a.png' 'b.png' )")
    var imgs: seq[Image]
    for p in v.items: imgs.add loadPicture(opt, baseDir, file, v, p)
    PropValue(kind: pkImages, imgs: imgs)
  of pkCollection:
    bad("`" & info.name & "` is made of child objects (`object name: Class ... end`)")
  of pkFont, pkSpacing, pkConstraints:
    bad("`" & info.name & "` is set through its parts, e.g. `" & info.name & "." &
        subNames(info.kind)[0] & " = ...`")

type
  Built = object
    node: NfmNode
    obj: Obj
    ci: ClassInfo

  PendingOverride = object
    frame: Frame
    node: NfmNode
    local: Table[string, Obj]
    file: string
    baseDir: string

proc releaseBuiltObj(o: Obj) =
  ## Releases a partially built or rejected object tree and detaches it from
  ## any owner or parent so timers, action lists, and frame snapshots never leak.
  if o == nil: return
  if o of Control:
    Control(o).free()
  elif o of DataModule:
    let dm = DataModule(o)
    dm.onCreate = nil
    dm.onDestroy = nil
    dm.free()
  elif o of Component:
    let c = Component(o)
    if c.owner != nil: c.owner.removeComponent(c)
    var i = c.components.len - 1
    while i >= 0:
      if i < c.components.len:
        let child = c.components[i]
        c.removeComponent(child)
        releaseBuiltObj(Obj(child))
      dec i
    c.releaseResources()

proc linkedFrameImpl(node: NfmNode, parent, rootOwner: Obj, file: string,
                     opt: NfmOptions, local: var Table[string, Obj]): Frame

proc buildTree(node: NfmNode, parent, rootOwner: Obj, file: string, opt: NfmOptions,
               byName: var Table[string, Obj], built: var seq[Built],
               pendingOverrides: var seq[PendingOverride], partialRoot: var Obj) =
  if node.inherited:
    raise nfmError(file, node.line, node.col,
                   "`inherited " & node.name & "` can only stand directly in an " &
                   "`inherited` object of the form (it names an object of the ancestor " &
                   "form, which cannot be moved into a new container)")
  if node.frameSource.len > 0:
    if node.name in byName:
      raise nfmError(file, node.line, node.col, "duplicate frame instance " & node.name)
    var local = initTable[string, Obj]()
    let instance = linkedFrameImpl(node, parent, rootOwner, file, opt, local)
    if partialRoot == nil: partialRoot = Obj(instance)
    byName[node.name] = Obj(instance)
    built.add Built(node: node, obj: Obj(instance), ci: classOf(Obj(instance)))
    if node.overrides.len > 0:
      let host = if file.len == 0: opt.baseDir / "host.nif" else: file
      pendingOverrides.add PendingOverride(frame: instance, node: node, local: local,
                                           file: file, baseDir: host.parentDir())
    return
  var ci = opt.findClass(node.className)
  if ci == nil:
    opt.problem(file, node.line, node.col,
                "unknown class `" & node.className & "` (not registered with registerClass)")
    return
  var obj: Obj
  try:
    let owner = if parent != nil and parent of Component: Component(parent)
                elif rootOwner != nil and rootOwner of Component: Component(rootOwner)
                else: nil
    obj = ci.createObject(owner, parent)
    if partialRoot == nil: partialRoot = obj
    if parent != nil and parent of DataModule and obj of Control:
      Control(obj).free()
      raise nfmError(file, node.line, node.col,
                     "DataModule cannot hold visual control `" & node.className & "`")
    if opt.designMode and obj of Component: Component(obj).prepareForDesign()
  except PropError as e:
    raise nfmError(file, node.line, node.col, e.msg)
  if node.name.len > 0:
    if byName.hasKey(node.name):
      raise nfmError(file, node.line, node.col,
                     "duplicate object name `" & node.name & "`")
    byName[node.name] = obj
    if obj of Component: Component(obj).name = node.name
  built.add Built(node: node, obj: obj, ci: ci)
  for c in node.children:
    buildTree(c, obj, rootOwner, file, opt, byName, built, pendingOverrides, partialRoot)

proc took(info: PropInfo, o: Obj, given: PropValue): bool =
  ## Whether `o` has the value it was just given. The base of a stand-in may
  ## limit it (`position` 500 under its own `max` of 100) where the real class
  ## would not.
  let now = info.get(o)
  case info.kind
  of pkImage, pkImages: true                    # a path is never changed
  of pkFloat: float32(now.f) == float32(given.f)     # most are stored as float32
  else: now == given

proc applyProps(b: Built, file: string, opt: NfmOptions,
                byName: Table[string, Obj], baseDir: string) =
  # a file written before a property depended on another (`tabIndex` ahead of
  # `tabs`) is applied in the order the registry would write it
  var propNames: seq[string] = @[]
  for p in b.node.props: propNames.add p.name
  for pi in applyOrder(propNames):
    let p = b.node.props[pi]
    if p.name == "designLeft" or p.name == "designTop":
      # the design position of a non-visual component (Component.designLeft/Top)
      if not (b.obj of Component) or p.value.kind != nvInt:
        opt.problem(file, p.line, p.col, "`" & p.name & "` takes a whole number")
        continue
      let v = try: parseNfmInt(p.value.text)
              except ValueError:
                opt.problem(file, p.line, p.col, "`" & p.name & "`: `" & p.value.text &
                            "` is not a valid whole number")
                continue
      if p.name == "designLeft": Component(b.obj).designLeft = v
      else: Component(b.obj).designTop = v
      continue
    let info = b.ci.findProp(p.name)
    # what a stand-in's base cannot take is kept for saving, not reported
    template keep() =
      keepProp(b.obj, p)
      if b.node.inherited and p.name.isEventProp and
         p.name notin Component(b.obj).handlerOverrides:
        Component(b.obj).handlerOverrides.add p.name
    if info == nil and b.ci.isStandIn:
      keep()
      continue
    if info == nil:
      opt.problem(file, p.line, p.col,
                  "class `" & b.ci.name & "` has no property `" & p.name & "`")
      continue
    if info.name == "name":
      opt.problem(file, p.line, p.col,
                  "the name of an object is given in its `object name: Class` line")
      continue
    try:
      if info.kind == pkEvent:
        # the same check as every other value: a handler name is a plain name
        info.set(b.obj, convertValue(info, p.value, file, byName, opt, baseDir))
        if b.node.inherited and b.obj of Component and
           p.name notin Component(b.obj).handlerOverrides:
          Component(b.obj).handlerOverrides.add p.name
        if opt.handlers != nil:
          let box = opt.handlers(p.value.text, info.typeName)
          if box == nil or not info.bindHandler(b.obj, box):
            opt.problem(file, p.value.line, p.value.col,
                        "no handler `" & p.value.text & "` for the event `" & p.name &
                        "` (" & info.typeName & ")")
      else:
        let given = convertValue(info, p.value, file, byName, opt, baseDir)
        info.set(b.obj, given)
        if b.ci.isStandIn and not info.took(b.obj, given): keep()
        else: dropKept(b.obj, p.name)
      noteStored(b.obj, p.name)
    except NfmError as e:
      # a value of the wrong type: skipped with a warning unless strict
      if b.ci.isStandIn and info.kind != pkEvent: keep()
      elif opt.strict: raise
      else: opt.warnings.add e.msg
    except PropError, ValueError:
      let e = getCurrentException()
      if b.ci.isStandIn and info.kind != pkEvent: keep()
      else: opt.problem(file, p.line, p.col, "property `" & p.name & "`: " & e.msg)

  # Loading a saved file format establishes the initial document state.
  if b.obj of CodeEdit and ("encoding" in propNames or "lineEnding" in propNames):
    CodeEdit(b.obj).modified = false

proc markInherited(o: Obj, seen: var HashSet[Obj]) =
  if seen.containsOrIncl(o): return
  if o of Component:
    Component(o).inherited = true
    Component(o).handlerOverrides.setLen 0    # the ancestor's own re-bindings are its business
  for k in kidsOf(o): markInherited(k, seen)
  if o of Component:
    for x in Component(o).components: markInherited(Obj(x), seen)

proc overlay(n: NfmNode, o: Obj, fileName: string, owner: Component, opt: NfmOptions,
             baseDir: string, byName: var Table[string, Obj], built: var seq[Built],
             pendingOverrides: var seq[PendingOverride], partialRoot: var Obj) =
  ## Inherited blocks select an existing object (their properties are applied
  ## later); `object` blocks create new ones.
  for c in n.children:
    if c.inherited:
      if not byName.hasKey(c.name):
        opt.problem(fileName, c.line, c.col,
                    "`inherited " & c.name & "`: the ancestor form has no object of that name")
        continue
      let co = byName[c.name]
      let ci = classOf(co)
      let want = opt.findClass(c.className)
      if ci == nil or want == nil or ci != want:
        opt.problem(fileName, c.line, c.col,
                    "`" & c.name & "` is a `" & (if ci == nil: "?" else: ci.name) &
                    "` in the ancestor, not a `" & c.className & "`")
        continue
      built.add Built(node: c, obj: co, ci: ci)
      if c.overrides.len > 0:
        if not (co of Frame) or Frame(co).sourceDefaults == nil:
          opt.problem(fileName, c.line, c.col, "`" & c.name & "` is not a linked Frame")
        else:
          let fr = Frame(co)
          var local = initTable[string, Obj]()
          if fr.sourceDefaults.name.len > 0:
            local[fr.sourceDefaults.name] = co
          for (child, original) in fr.sourceChildren:
            if original.name.len > 0:
              local[original.name] = Obj(child)
          pendingOverrides.add PendingOverride(frame: fr, node: c, local: local,
                                               file: fileName, baseDir: baseDir)
      overlay(c, co, fileName, owner, opt, baseDir, byName, built, pendingOverrides, partialRoot)
    else:
      buildTree(c, o, Obj(owner), fileName, opt, byName, built, pendingOverrides, partialRoot)

proc applyOverrides(pendingOverrides: seq[PendingOverride], opt: NfmOptions,
                    hostByName: Table[string, Obj]) =
  for po in pendingOverrides:
    var scoped = hostByName
    if po.node.name.len > 0 and not po.local.hasKey(po.node.name):
      scoped[po.node.name] = Obj(po.frame)
    for k, v in po.local:
      scoped[k] = v
    var targets: seq[Built] = @[]
    for item in po.node.overrides:
      let target = po.local.getOrDefault(item.name)
      if target == nil or target == Obj(po.frame):
        opt.problem(po.file, item.line, item.col, "missing frame child " & item.name)
        continue
      let ci = classOf(target)
      let want = opt.findClass(item.className)
      if ci == nil or want == nil or ci != want:
        opt.problem(po.file, item.line, item.col,
                    "`" & item.name & "` is a `" & (if ci == nil: "?" else: ci.name) &
                    "` in the frame, not a `" & item.className & "`")
        continue
      targets.add Built(node: item, obj: target, ci: ci)
    for actionsFirst in [true, false]:
      for b in targets:
        if (b.obj of ActionList or b.obj of Action) == actionsFirst:
          applyProps(b, po.file, opt, scoped, po.baseDir)

proc applyTree(built: seq[Built], pendingOverrides: seq[PendingOverride],
               file: string, opt: NfmOptions,
               byName: Table[string, Obj], baseDir: string) =
  # Match loadForm even when an action is declared after its clients.
  for actionsFirst in [true, false]:
    for b in built:
      if (b.obj of ActionList or b.obj of Action) == actionsFirst:
        applyProps(b, file, opt, byName, baseDir)
  applyOverrides(pendingOverrides, opt, byName)

proc linkedFrameImpl(node: NfmNode, parent, rootOwner: Obj, file: string,
                     opt: NfmOptions, local: var Table[string, Obj]): Frame =
  let host = if file.len == 0: opt.baseDir / "host.nif" else: file
  let (path, source) = frameDefinition(node, host, strict = opt.strict)
  let key = absolutePath(path)
  if key in opt.frameStack or opt.frameStack.len >= 16:
    raise nfmError(file, node.line, node.col, "recursive or too deeply nested frame " & path)
  opt.frameStack.add(key)
  defer: opt.frameStack.setLen(opt.frameStack.len - 1)
  var localRoot: Obj = nil
  var defaultsRoot: Obj = nil
  try:
    var parts: seq[Built] = @[]
    var localOverrides: seq[PendingOverride] = @[]
    buildTree(source, parent, rootOwner, path, opt, local, parts, localOverrides, localRoot)
    if parts.len == 0 or not (parts[0].obj of Frame):
      raise nfmError(file, node.line, node.col, "cannot construct frame " & path)
    result = Frame(parts[0].obj)
    if localRoot == nil: localRoot = Obj(result)
    applyTree(parts, localOverrides, path, opt, local, path.parentDir())
    result.name = node.name
    result.sourceNif = node.frameSource
    if not opt.snapshot:
      # Compare against the source as loaded, so an external edit cannot turn
      # unchanged properties into overrides when a host is saved.
      let inert = newNfmOptions(strict = opt.strict)
      inert.designMode = true
      inert.snapshot = true
      inert.standIns = opt.standIns
      inert.frameStack = opt.frameStack
      var originals = initTable[string, Obj]()
      var defaults: seq[Built] = @[]
      var defaultOverrides: seq[PendingOverride] = @[]
      buildTree(source, nil, nil, path, inert, originals, defaults, defaultOverrides, defaultsRoot)
      result.sourceDefaults = Frame(defaults[0].obj)
      applyTree(defaults, defaultOverrides, path, inert, originals, path.parentDir())
      for part in parts:
        if part.node != source and part.node.name.len > 0 and part.obj of Component:
          let original = originals.getOrDefault(part.node.name)
          if original of Component:
            result.sourceChildren.add((Component(part.obj), Component(original)))
    var seen = initHashSet[Obj]()
    for child in kidsOf(Obj(result)): markInherited(child, seen)
    for child in result.components: markInherited(Obj(child), seen)
  except CatchableError:
    if defaultsRoot != nil and (result == nil or Obj(result.sourceDefaults) != defaultsRoot):
      releaseBuiltObj(defaultsRoot)
    releaseBuiltObj(localRoot)
    raise

proc buildNfmImpl(root: NfmNode, owner: Component, opt: NfmOptions,
                  fileName: string, byName: var Table[string, Obj],
                  chain: seq[string], partialRoot: var Obj): Obj =
  let baseDir = if opt.baseDir.len > 0: opt.baseDir
                elif fileName.len > 0: fileName.parentDir
                else: ""
  var built: seq[Built]
  var pendingOverrides: seq[PendingOverride]
  if not root.inherited:
    buildTree(root, nil, Obj(owner), fileName, opt, byName, built, pendingOverrides, partialRoot)
    if built.len == 0: return nil
    applyTree(built, pendingOverrides, fileName, opt, byName, baseDir)
    return built[0].obj
  # an inherited form: build the ancestor first, then lay the differences over it
  let dir = if fileName.len > 0: fileName.parentDir else: baseDir
  let apath = if root.ancestor.isAbsolute: root.ancestor
              elif dir.len > 0: dir / root.ancestor
              else: root.ancestor
  let key = absolutePath(apath)
  if key in chain:
    raise nfmError(fileName, root.line, root.col,
                   "the ancestor chain of `" & root.name & "` loops back to `" & root.ancestor & "`")
  if chain.len > 16:
    raise nfmError(fileName, root.line, root.col,
                   "the ancestor chain of `" & root.name & "` is too deep (more than 16 ancestors)")
  if isNfmFile(root.ancestor):
    raise nfmError(fileName, root.line, root.col, root.ancestor & ": " & nfmRetiredMsg)
  if not fileExists(apath):
    raise nfmError(fileName, root.line, root.col,
                   "the ancestor form file `" & apath & "` does not exist")
  let aroot = parseCached(apath)
  let aobj = buildNfmImpl(aroot, owner, opt, apath, byName, chain & @[key], partialRoot)
  if aobj == nil:
    raise nfmError(fileName, root.line, root.col, "the ancestor `" & root.ancestor &
                   "` did not build a form")
  var seen = initHashSet[Obj]()
  markInherited(aobj, seen)
  if aobj of Component:
    let c = Component(aobj)
    c.ancestorFile = root.ancestor
    c.ancestorPath = apath
    if root.name.len > 0:
      byName.del c.name
      c.name = root.name
      byName[root.name] = aobj
  if opt.overrideHandlers != nil:
    var seenO = initHashSet[Obj]()
    var todo = @[aobj]
    while todo.len > 0:
      let o = todo.pop()
      if seenO.containsOrIncl(o): continue
      for k in kidsOf(o): todo.add k
      if o of Component:
        for x in Component(o).components: todo.add Obj(x)
        let ci = classOf(o)
        if ci == nil: continue
        for (ev, h) in Component(o).handlerNames:
          let info = ci.findProp(ev)
          if info == nil or info.kind != pkEvent: continue
          let box = opt.overrideHandlers(h, info.typeName)
          if box != nil: discard info.bindHandler(o, box)
  built.add Built(node: root, obj: aobj, ci: classOf(aobj))
  overlay(root, aobj, fileName, owner, opt, baseDir, byName, built, pendingOverrides, partialRoot)
  applyTree(built, pendingOverrides, fileName, opt, byName, baseDir)
  aobj

proc buildNfm*(root: NfmNode, owner: Component = nil, options: NfmOptions = nil,
               fileName = ""): Obj =
  ## Builds the object tree described by `root` through the registry and
  ## returns the root object. Children are created first (top-down), then the
  ## properties are applied in file order (so a property may refer to any named
  ## object of the file), exactly like the `form` macro.
  ##
  ## For an inherited form (`inherited Form2: Form2` with an `ancestor`), the
  ## ancestor file (relative to `fileName`) is built first and the descendant's
  ## `inherited` blocks and new objects are applied on top; the objects that
  ## come from the ancestor have `inherited` set.
  let opt = if options == nil: newNfmOptions() else: options
  var byName: Table[string, Obj]
  let ownedBefore = if owner != nil: owner.components.len else: 0
  var partialRoot: Obj = nil
  try:
    let initChain = if fileName.len > 0: @[absolutePath(fileName)] else: @[]
    result = buildNfmImpl(root, owner, opt, fileName, byName, initChain, partialRoot)
    if result of Form:
      var panels: seq[DockPanel]           # docking one moves it
      proc collect(c: Control) =
        if c of Container:
          for k in Container(c).children: collect(k)
        if c of DockPanel and DockPanel(c).dockSite == nil: panels.add DockPanel(c)
      collect(Control(result))
      for p in panels:
        template bad(msg: string) =
          raise nfmError(fileName, root.line, root.col, msg)
        if not (p.parent of DockSite):
          bad("DockPanel " & p.name & " must be placed directly inside a DockSite")
        if not opt.designMode:
          if p.name.len == 0: bad("a DockPanel needs a name")
          p.dockFormPanel()
  except CatchableError:
    # A failed load releases the partial tree regardless of whether `owner` was supplied.
    releaseBuiltObj(partialRoot)
    if owner != nil:
      while owner.components.len > ownedBefore:
        let comp = owner.components[^1]
        releaseBuiltObj(Obj(comp))
    raise

proc loadRoot(root: NfmNode, owner: Component, options: NfmOptions,
              fileName: string): Form =
  ## `loadNfm` for a tree that is parsed already (and legacy-renamed).
  let o = buildNfm(root, owner, options, fileName)
  if o == nil or not (o of Form):
    releaseBuiltObj(o)
    raise nfmError(fileName, root.line, root.col,
                   "the root object `" & root.className & "` is not a Form")
  try:
    Form(o).notifyCreated()
  except CatchableError:
    releaseBuiltObj(o)
    raise
  Form(o)

proc loadDataModule*(text: string, owner: Component = nil,
                     options: NfmOptions = nil, fileName = ""): DataModule =
  ## Parses `text` and builds a `DataModule` root through the registry.
  let root = parseFormText(text, fileName)
  legacyNames(root)
  let o = buildNfm(root, owner, options, fileName)
  if o == nil or not (o of DataModule):
    releaseBuiltObj(o)
    raise nfmError(fileName, root.line, root.col,
                   "the root object `" & root.className & "` is not a DataModule")
  try:
    DataModule(o).notifyCreated()
  except CatchableError:
    releaseBuiltObj(o)
    raise
  DataModule(o)

proc loadNfmDesignRoot*(text: string, owner: Component = nil,
                        options: NfmOptions = nil, fileName = ""): Component =
  ## Parses `text` and builds a `Form`, `Frame`, or `DataModule` root.
  let root = parseFormText(text, fileName)
  legacyNames(root)
  let o = buildNfm(root, owner, options, fileName)
  if o == nil or not (o of Form or o of Frame or o of DataModule):
    releaseBuiltObj(o)
    raise nfmError(fileName, root.line, root.col,
                   "the root object `" & root.className & "` is not a Form, Frame, or DataModule")
  try:
    if o of Form: Form(o).notifyCreated()
    elif o of DataModule: DataModule(o).notifyCreated()
  except CatchableError:
    releaseBuiltObj(o)
    raise
  Component(o)

proc loadNfmRoot*(text: string, owner: Component = nil, options: NfmOptions = nil,
                  fileName = ""): Container =
  ## Parses `text` and builds a `Form` or `Frame` root through the registry.
  let root = parseFormText(text, fileName)
  legacyNames(root)
  let o = buildNfm(root, owner, options, fileName)
  if o == nil or not (o of Form or o of Frame):
    releaseBuiltObj(o)
    raise nfmError(fileName, root.line, root.col,
                   "the root object `" & root.className & "` is neither a Form nor a Frame")
  try:
    if o of Form: Form(o).notifyCreated()
  except CatchableError:
    releaseBuiltObj(o)
    raise
  Container(o)

proc loadLinkedFrame*(frameSource, hostPath, name: string,
                      parent: Obj = nil, owner: Component = nil,
                      options: NfmOptions = nil): Frame =
  ## Instantiates a live-linked `Frame` from `frameSource` (relative to
  ## `hostPath`) with its `sourceDefaults` and `sourceChildren` snapshot ready
  ## for designer editing and serialization.
  let rel = frameSource.replace('\\', '/')
  if rel.len == 0 or rel.isAbsolute or not rel.toLowerAscii().endsWith(".nif"):
    raise nfmError(hostPath, 1, 1, "frameSource expects a relative .nif path")
  let opt = if options == nil: newNfmOptions(strict = true) else: options
  let node = NfmNode(name: name, className: "Frame", frameSource: rel)
  var local = initTable[string, Obj]()
  linkedFrameImpl(node, parent, Obj(owner), hostPath, opt, local)

proc loadNfm*(text: string, owner: Component = nil, options: NfmOptions = nil,
              fileName = ""): Form =
  ## Parses `text` and builds the form it describes. The root object must be a
  ## `Form` (or a registered subclass). Raises `NfmError` with `file:line:col`.
  let root = parseFormText(text, fileName)
  legacyNames(root)
  loadRoot(root, owner, options, fileName)

proc loadNfm*(text: string, handlers: Table[string, NotifyEvent],
              owner: Component = nil): Form =
  ## Like `loadNfm` with `NotifyEvent` handlers looked up by name.
  loadNfm(text, owner, newNfmOptions(true, notifyHandlers(handlers)))

proc loadNfmFile*(path: string, owner: Component = nil,
                  options: NfmOptions = nil): Form =
  loadNfm(readFile(path), owner, options, path)

# ------------------------------------------------------------------ saving

type SaveCtx = object
  nested: HashSet[Obj]    ## objects that are written as the child of another one
  ancestors: Table[string, Obj]  ## inherited form: the named objects of a fresh ancestor
  inheriting: bool
  scope: HashSet[Obj]     ## every object the save writes; a reference to anything else is dropped
  scoped: bool
  aliases: Table[Obj, string]    ## object -> serialized identifier override (linked root, designer body)
  ancAliases: Table[Obj, string] ## ancestor-side object -> logical serialized identifier for diffing

proc needsParent(ci: ClassInfo): bool =
  ## Classes created through `attach` (menu items) cannot stand alone.
  var c = ci
  while c != nil:
    if c.attach != nil: return true
    c = c.parent

proc isStandalone(x: Component): bool =
  ## A non-visual component (a timer, an image list, a popup menu...) that a
  ## form file writes as an object of its owner.
  if x of Control: return false
  let ci = classOf(x)
  ci != nil and not ci.needsParent

proc gatherAll(o: Obj, all: var seq[Obj], seen: var HashSet[Obj]) =
  if seen.containsOrIncl(o): return
  all.add o
  if o of Frame and Frame(o).sourceDefaults != nil: return
  for k in kidsOf(o): gatherAll(k, all, seen)
  if o of Component:
    for x in Component(o).components:
      if x.isStandalone: gatherAll(x, all, seen)

proc newSaveCtx(root: Obj): SaveCtx =
  ## Finds everything that appears as a child of something (menu items in a
  ## menu, actions in a list...), so a component owned by the form that is
  ## also such a child is not written twice.
  var all: seq[Obj]
  var seen: HashSet[Obj]
  gatherAll(root, all, seen)
  for o in all:
    result.scope.incl o
    if o of Frame and Frame(o).sourceDefaults != nil: continue
    for k in kidsOf(o): result.nested.incl k
  result.scoped = true

proc sameValue(a, b: NfmValue): bool =
  a.kind == b.kind and a.text == b.text and a.items == b.items

type ActionSource = enum independent, inheritedValue, clientOverride

proc actionSource(o: Obj, p: PropInfo, ctx: SaveCtx): ActionSource =
  ## A client override must be written even if it equals the class default.
  let a = if o of Control: Control(o).action
          elif o of MenuItem: MenuItem(o).action
          else: nil
  if a == nil or a.name.len == 0 or (ctx.scoped and Obj(a) notin ctx.scope): return
  template compare(matches: bool) =
    return (if matches: inheritedValue else: clientOverride)
  case p.name
  of "caption":
    let caption = if o of ToolButton: parseMnemonic(a.caption).text else: a.caption
    if p.kind == pkString: compare(p.get(o).s == caption)
  of "hint":
    if o of Control: compare(Control(o).hint == a.hint)
  of "enabled": compare(p.get(o).b == a.enabled)
  of "visible": compare(p.get(o).b == a.visible)
  of "images":
    if o of Button and a.list != nil and a.list.images != nil:
      compare(Control(o).hasAdoptedImages)
  of "imageIndex":
    if o of Button or o of ToolButton or o of MenuItem: compare(p.get(o).i == a.imageIndex)
  of "shortcut":
    if o of MenuItem: compare(MenuItem(o).shortcut == a.shortcut)
  of "checked":
    if o of MenuItem or o of RadioButton or o of ToggleSwitch: compare(p.get(o).b == a.checked)
  of "state":
    if o of CheckBox: compare(CheckBox(o).state != cbGrayed and CheckBox(o).checked == a.checked)
  of "down":
    if o of ToolButton and ToolButton(o).kind == tbsCheck: compare(ToolButton(o).down == a.checked)
  else: discard

proc ownProps(o: Obj, ctx: SaveCtx): seq[NfmProp] =
  ## The properties of `o` that differ from a fresh instance, in registry order.
  ## An object reference is written only when its target is part of the saved
  ## tree (`ctx.scope`, when set): a deleted component another one still points
  ## at would make a file that cannot be loaded.
  result = @[]
  let ci = classOf(o)
  if o of Component:
    let c = Component(o)
    if c.designLeft != 0 or c.designTop != 0:
      result.add NfmProp(name: "designLeft", value: nfmInt(c.designLeft))
      result.add NfmProp(name: "designTop", value: nfmInt(c.designTop))
  var ordered: seq[PropInfo]
  for p in ci.propsOf:
    if p.kind != pkEvent: ordered.add p
  for p in ci.propsOf:
    if p.kind == pkEvent: ordered.add p
  # a stand-in also writes what it was told to store at the default, unless
  # another property decides the value
  proc pinned(q: PropInfo, base: PropInfo): bool =
    if not isNotedStored(o, q.name): return false
    if base.skipWhen != nil and base.skipWhen(o): return false
    if base.defaultWhen.len > 0:
      let flag = ci.findProp(base.defaultWhen)
      if flag != nil and flag.get(o).b: return false
    true
  let kept = keptProps(o)           # none for an ordinary object
  template takeKept(prop: string) =
    ## writes the entry read from the file in the place of the property
    var taken = false
    for k in kept:
      if k.name == prop:
        result.add k
        taken = true
    if taken: continue
  for p in ordered:
    takeKept(p.name)
    let explicit = pinned(p, p)
    if p.name == "name" or not (p.stored or explicit): continue
    let source = actionSource(o, p, ctx)
    if source == inheritedValue and not explicit: continue
    case p.kind
    of pkCollection: continue
    of pkImage:
      let v = p.get(o)
      if v.image != nil and v.image.source.len > 0:
        result.add NfmProp(name: p.name, value: toNfmValue(p, v))
      elif explicit:
        result.add NfmProp(name: p.name, value: nfmString(""))
    of pkImages:
      let v = p.get(o)
      if v.imgs.len > 0 or explicit:
        result.add NfmProp(name: p.name, value: toNfmValue(p, v))
    of pkFont, pkSpacing, pkConstraints:
      for s in subProps(p):
        takeKept(s.name)
        if not isDefault(o, s) or pinned(s, p):
          result.add NfmProp(name: s.name, value: toNfmValue(s, s.get(o)))
    of pkEvent:
      let h = handlerNameOf(o, p.name)
      if h.len > 0: result.add NfmProp(name: p.name, value: nfmIdent(h))
    of pkObject:
      if source == clientOverride or explicit or not isDefault(o, p):
        let v = p.get(o)
        if v.obj == nil:
          result.add NfmProp(name: p.name, value: nfmIdent("nil"))
        elif ctx.aliases.hasKey(v.obj):
          let aliasName = ctx.aliases[v.obj]
          if aliasName.len > 0 and (not ctx.scoped or v.obj in ctx.scope):
            result.add NfmProp(name: p.name, value: nfmIdent(aliasName))
        elif objectName(v.obj).len > 0 and (not ctx.scoped or v.obj in ctx.scope):
          result.add NfmProp(name: p.name, value: toNfmValue(p, v))
    else:
      if source == clientOverride or explicit or not isDefault(o, p):
        result.add NfmProp(name: p.name, value: toNfmValue(p, p.get(o)))
  if ci.isStandIn:
    # once written, kept written: changing back to the base's default stays
    for r in result:
      if not kept.anyIt(it.name == r.name): noteStored(o, r.name)
    for k in kept:                    # unknown ones last, as read
      if not result.anyIt(it.name == k.name): result.add k

proc diffProps(o, anc: Obj, ctx: SaveCtx): seq[NfmProp] =
  ## What `o` sets differently from its ancestor's counterpart `anc`: changed or
  ## new values, plus the default value of a property the ancestor sets and `o`
  ## does not (an event cannot be unset, so it is skipped).
  let mine = ownProps(o, ctx)
  var plain = ctx
  plain.scoped = false             # the ancestor's references are its own
  plain.aliases = ctx.ancAliases
  let theirs = ownProps(anc, plain)
  var theirIdx = initTable[string, int]()
  for i, p in theirs: theirIdx[p.name] = i
  var mineNames = initHashSet[string]()
  for p in mine:
    mineNames.incl p.name
    if theirIdx.hasKey(p.name) and sameValue(theirs[theirIdx[p.name]].value, p.value) and
       not (o of Component and p.name in Component(o).handlerOverrides): continue
    result.add p
  let ci = classOf(o)
  for p in theirs:
    if p.name in mineNames: continue
    if p.name == "designLeft" or p.name == "designTop":
      result.add NfmProp(name: p.name, value: nfmInt(0))
      continue
    let info = ci.findProp(p.name)
    if info == nil or info.kind == pkEvent: continue
    case info.kind
    of pkImage: result.add NfmProp(name: p.name, value: nfmString(""))
    of pkImages: result.add NfmProp(name: p.name, value: NfmValue(kind: nvList))
    else:
      try: result.add NfmProp(name: p.name, value: toNfmValue(info, ci.defaultOf(info)))
      except PropError: discard

proc frameSaveCtx(ctx: SaveCtx, instance: Frame): SaveCtx =
  result = ctx
  result.scope.incl Obj(instance)
  for (child, _) in instance.sourceChildren:
    result.scope.incl Obj(child)

proc nodeOf(o: Obj, ctx: SaveCtx, nameOverride = "", anc: Obj = nil,
            kidList: seq[Obj] = @[], useKidList = false): NfmNode =
  let ci = classOf(o)
  if ci == nil: return nil
  result = NfmNode(className: ci.name,
                   name: if nameOverride.len > 0: nameOverride else: objectName(o))
  if o of Frame and Frame(o).sourceDefaults != nil:
    let instance = Frame(o)
    let instCtx = frameSaveCtx(ctx, instance)
    var overrideCtx = instCtx
    if instance.sourceDefaults.name.len > 0:
      overrideCtx.aliases[Obj(instance)] = instance.sourceDefaults.name
    if anc != nil:
      result.inherited = true
      result.props = diffProps(o, anc, instCtx)
      if anc of Frame and Frame(anc).sourceDefaults != nil:
        let ancFrame = Frame(anc)
        if ancFrame.sourceDefaults.name.len > 0:
          overrideCtx.ancAliases[anc] = ancFrame.sourceDefaults.name
        var ancByName = initTable[string, Component]()
        for (ancChild, ancOrig) in ancFrame.sourceChildren:
          if ancOrig.name.len > 0: ancByName[ancOrig.name] = ancChild
        for (child, original) in instance.sourceChildren:
          let baseObj =
            if original.name.len > 0 and ancByName.hasKey(original.name):
              Obj(ancByName[original.name])
            else:
              Obj(original)
          let changes = diffProps(Obj(child), baseObj, overrideCtx)
          if changes.len > 0:
            result.overrides.add NfmNode(name: original.name,
              className: classOf(Obj(original)).name, props: changes, inherited: true)
      return
    result.frameSource = instance.sourceNif
    result.props = diffProps(o, Obj(instance.sourceDefaults), instCtx)
    for (child, original) in instance.sourceChildren:
      let changes = diffProps(Obj(child), Obj(original), overrideCtx)
      if changes.len > 0:
        result.overrides.add NfmNode(name: original.name,
          className: classOf(Obj(original)).name, props: changes, inherited: true)
    return
  if anc != nil:
    result.inherited = true
    result.props = diffProps(o, anc, ctx)
  else:
    result.props = ownProps(o, ctx)
  var kids = if useKidList: kidList else: kidsOf(o)
  if o of Component and not useKidList:
    # non-visual components owned by this one, as Delphi writes them
    for x in Component(o).components:
      if x.isStandalone and Obj(x) notin ctx.nested: kids.add Obj(x)
  for k in kids:
    var a: Obj
    if ctx.inheriting:
      let nm = objectName(k)
      if nm.len > 0: a = ctx.ancestors.getOrDefault(nm)
    let n = nodeOf(k, ctx, "", a)
    # an inherited object nothing changed in is not written
    if n != nil and not (n.inherited and n.props.len == 0 and n.children.len == 0 and n.overrides.len == 0):
      result.children.add n

proc objectToNfmNode*(o: Obj, rootName = "", references: openArray[Obj] = []): NfmNode =
  ## The syntax tree of an object and its children: only properties that
  ## differ from a fresh instance, in registry order. Events appear when a
  ## handler name was recorded for them (by `loadNfm` or `setProp`).
  var ctx = newSaveCtx(o)
  for other in references: ctx.scope.incl other
  nodeOf(o, ctx, rootName)

proc objectToNfm*(o: Obj, rootName = ""): string =
  let n = objectToNfmNode(o, rootName)
  if n == nil: raise newException(PropError, "object is not of a registered class")
  writeNifForm(n)

proc gatherStandIns(o: Obj, into: var Table[string, ClassInfo],
                    seen: var HashSet[Obj]) =
  if seen.containsOrIncl(o): return
  let ci = classOf(o)
  if ci.isStandIn: into[ci.name] = ci
  for k in kidsOf(o): gatherStandIns(k, into, seen)
  if o of Component:
    for x in Component(o).components: gatherStandIns(Obj(x), into, seen)

proc formToNfmNode*(f: Component, kids: openArray[Obj], rootName = "",
                    rootAlias: Obj = nil): NfmNode =
  ## The syntax tree `formToNfm` writes, for a form whose children are not
  ## where the form keeps them (a designer that shows them in a panel of its
  ## own): the root's own properties are the form's, its children are `kids`
  ## (controls and non-visual components, in file order). Pass `rootAlias`
  ## when a designer reparents root children into a body panel and rewrites
  ## parent references (such as `anchor*Control`) to point at that body, so
  ## references to `rootAlias` serialize and diff as the logical root. For an
  ## inherited form (`ancestorPath` is set) the tree holds only the differences
  ## from a freshly built ancestor, see `formToNfm`.
  let n = f.name
  let nm = if n.len > 0: n else: (if rootName.len > 0: rootName else: "Form1")
  var ctx: SaveCtx
  ctx.scoped = true
  ctx.scope.incl Obj(f)
  if n.len == 0:
    ctx.aliases[Obj(f)] = nm
  if rootAlias != nil:
    ctx.scope.incl rootAlias
    ctx.aliases[rootAlias] = nm
  for k in kids:
    let kc = newSaveCtx(k)
    for x in kc.nested: ctx.nested.incl x
    for x in kc.scope: ctx.scope.incl x
  var anc: Obj
  defer: releaseBuiltObj(anc)
  if f.ancestorPath.len > 0:
    let ancOpt = newNfmOptions(strict = false)
    ancOpt.designMode = true
    # the ancestor must build the same stand-ins even after `removeStandIns`
    var seenStandIns = initHashSet[Obj]()
    gatherStandIns(Obj(f), ancOpt.standIns, seenStandIns)
    for k in kids: gatherStandIns(k, ancOpt.standIns, seenStandIns)
    anc = loadRoot(parseCached(f.ancestorPath), nil, ancOpt, f.ancestorPath)
    ctx.inheriting = true
    ctx.ancAliases[anc] = nm
    var all: seq[Obj]
    var seen: HashSet[Obj]
    gatherAll(anc, all, seen)
    for o in all:
      let nmo = objectName(o)
      if nmo.len > 0: ctx.ancestors[nmo] = o
  result = nodeOf(f, ctx, nm, anc, @kids, true)
  if anc != nil:
    result.inherited = true
    result.className = nm
    result.ancestor = f.ancestorFile

proc formToNfm*(f: Form, rootName = ""): string =
  ## Serialises a live form through the registry; this is what a designer
  ## saves. `rootName` names the root when the form has no `name`.
  ##
  ## An inherited form (one `loadNfm` built from a file that starts with
  ## `inherited`; `ancestorPath` is set) is written as the difference from a
  ## freshly built ancestor: `inherited` blocks with only the changed
  ## properties, `object` blocks for new components, and nothing for ancestor
  ## components that were left alone.
  if f.ancestorPath.len == 0:
    let n = f.name
    return objectToNfm(f, if n.len > 0: "" else: (if rootName.len > 0: rootName else: "Form1"))
  var kids: seq[Obj]
  var ctxAll = newSaveCtx(f)
  for k in kidsOf(f): kids.add k
  for x in f.components:
    if x.isStandalone and Obj(x) notin ctxAll.nested: kids.add Obj(x)
  writeNifForm(formToNfmNode(f, kids, rootName))

# --------------------------------------------------------- form-macro source

proc nfmToFormMacro*(text: string, fileName = ""): string =
  ## The `form` macro source equivalent to a form file. Handlers become
  ## `onXxx: name(self, sender)` plus an empty `proc name(self: Form, sender: Control)`
  ## stub inside the block for `NotifyEvent` events; other event types are
  ## written as comments (the shorthand only exists for `NotifyEvent`).
  ## Parts of composite properties stay `font.size = 12` (the `form` macro
  ## supports that form).
  let root = parseFormText(text, fileName)
  legacyNames(root)
  if root.inherited:
    raise nfmError(fileName, root.line, root.col,
                   "the `form` macro has no inherited forms; use `loadForm` with the file")
  var rootNames = initHashSet[string]()
  if root.name.len > 0: rootNames.incl root.name
  var names = initHashSet[string]()
  for n in walk(root):
    if n != root and n.name.len > 0: names.incl n.name
  let scope = NimNameScope(selfExpr: "self", rootNames: rootNames, localNames: names)
  var o = ""
  var stubs: seq[string]
  var seenStub = initHashSet[string]()
  let formName = if root.name.len > 0: root.name else: "Form1"
  proc emit(n: NfmNode, level: int) =
    let ind = "  ".repeat(level)
    for i, p in n.props:
      if p.name.isEventProp:
        let ev = classByName(n.className)
        var typ = "NotifyEvent"
        if ev != nil:
          let info = ev.findProp(p.name)
          if info != nil: typ = info.typeName
        if typ == "NotifyEvent":
          o.add ind & p.name & ": " & p.value.text & "(self, sender)\n"
          if p.value.text notin seenStub:
            seenStub.incl p.value.text
            stubs.add "  proc " & p.value.text & "(self: " & formName &
                      ", sender: Control) = discard\n"
        else:
          o.add ind & "# " & p.name & " = " & p.value.text & "  (" & typ &
                ": assign a proc with this event's parameters)\n"
      elif '.' in p.name:
        let dot = p.name.find('.')
        let (_, e) = nimExpr(n.className, p.name[dot + 1 .. ^1], p.value, scope)
        o.add ind & p.name & " = " & e & "\n"
      else:
        var (pn, e) = nimExpr(n.className, p.name, p.value, scope)
        let ci = classByName(n.className)
        let info = if ci != nil: ci.findProp(p.name) else: nil
        if info != nil and info.kind == pkImage and p.value.kind == nvString:
          e = if p.value.text.len == 0: "nil" else: "loadImage(" & nimStr(p.value.text) & ")"
        elif info != nil and info.kind == pkImages and p.value.kind == nvList:
          var parts: seq[string]
          for it in p.value.items: parts.add "loadImage(" & nimStr(it) & ")"
          e = "@[" & parts.join(", ") & "]"
        o.add ind & pn & " = " & e & "\n"
    for c in n.children:
      if c.name.len > 0: o.add ind & c.className & " " & c.name & ":\n"
      else: o.add ind & c.className & ":\n"
      emit(c, level + 1)
  let head =
    if root.className == "Frame": "frame " & formName & ":\n"
    elif root.className == "Form": "form " & formName & ":\n"
    else: "form " & formName & " of " & root.className & ":\n"
  o.add head
  if root.name.len > 0: o.add "  name = " & nimStr(root.name) & "\n"
  emit(root, 1)
  for s in stubs: o.add s
  o
