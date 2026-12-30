## `loadForm`: turns a NIF (`.nif`) form file into a typed form at compile time.
##
## ```nim
## import nimvcl/core/[control, form, application]   # what the form uses,
## import nimvcl/controls/[button, edit]              # plus one module per class
## import nimvcl/dsl/formload
## loadForm MainForm, "MainForm.nif"
## ```
##
## This is the light half of the form file support: it needs only the form
## syntax (`nfmsyntax`, `nifform`) and emits plain assignments, so an application that
## uses `loadForm` does not compile the property registry (`props`,
## `props_std`), the object inspector or the run-time loader. Those live in
## `nimvcl/dsl/nfm` (which re-exports this module) and are for the IDE and for
## programs that load forms at run time with `loadNfm`.
##
## The calling module imports the modules of the classes the file names (the
## macro reports an unknown class otherwise), and the core modules the
## generated code uses (`core/control`, `core/form`; `controls/flowpanel` for a
## `GridPanel`'s `columns`, `controls/menus` for `shortcut`).

import std/syncio
import std/[macros, os, sets, strutils, tables]
import ../graphics/[color, font, image]
import ../core/component
import ./nfmsyntax {.all.}
import ./nifform
import ./propdeps
import ./formmacro {.all.}
## Re-exported: the generated code writes colours (`hex"#rrggbb"`) and font parts
## (`font.size = 12`), which need these modules in the caller's scope.
export color, font, formmacro.nfmSetSub


macro eventClosure*(evType: typedesc, selfExpr: typed, handler: untyped): untyped =
  ## A closure of the event type `evType` that calls `handler(selfExpr, params...)`.
  var impl = evType.getTypeInst[1].getTypeImpl
  while impl.kind == nnkBracketExpr or impl.kind == nnkSym: impl = impl.getTypeImpl
  if impl.kind != nnkProcTy:
    error("eventClosure: not a proc type", evType)
  var params = @[impl[0][0]]
  var call = newCall(handler, selfExpr)
  var i = 0
  for d in impl[0][1 .. ^1]:
    for j in 0 ..< d.len - 2:
      let n = ident("p" & $i)
      inc i
      params.add newIdentDefs(n, d[^2])
      call.add n
  result = newTree(nnkLambda, newEmptyNode(), newEmptyNode(), newEmptyNode(),
                   newTree(nnkFormalParams, params), newEmptyNode(), newEmptyNode(),
                   newStmtList(call))

var declSeen {.compileTime.}: HashSet[string]

proc resetDeclSeen*() {.compileTime.} =
  ## Clears per-form forward-declaration deduplication before a `loadForm`
  ## expansion, so incremental re-checks in `nimsuggest` never skip handlers.
  declSeen.clear()

macro declHandler*(evType: typedesc, formType: typed, handler: untyped,
                   exported: static[bool] = false): untyped =
  ## Forward-declares `proc handler(self: formType, <event parameters>)`; the
  ## calling module defines it later (`loadForm` uses this for every handler
  ## named in a form file; `exported` when the definition is `proc name*(...)`).
  var impl = evType.getTypeInst[1].getTypeImpl
  while impl.kind == nnkBracketExpr or impl.kind == nnkSym: impl = impl.getTypeImpl
  if impl.kind != nnkProcTy:
    error("declHandler: not a proc type", evType)
  var params = @[impl[0][0], newIdentDefs(ident"self", formType)]
  var sig = ""
  for d in impl[0][1 .. ^1]:
    for j in 0 ..< d.len - 2:
      params.add newIdentDefs(ident(d[j].strVal), d[^2])
      sig.add d[^2].repr & ","
  # per module: the same form type name in two modules needs a declaration in each
  let key = handler.lineInfoObj.filename & ":" & formType.repr & "." & handler.strVal & "." & sig
  if key in declSeen: return newStmtList()
  declSeen.incl key
  let nameNode = if exported: newTree(nnkPostfix, ident"*", handler) else: handler
  result = newTree(nnkProcDef, nameNode, newEmptyNode(), newEmptyNode(),
                   newTree(nnkFormalParams, params), newEmptyNode(), newEmptyNode(),
                   newEmptyNode())

proc nfmNote*(c: Component, event, handler: string) =
  ## Records the handler name of an event bound by `loadForm`, so that
  ## `formToNfm` writes it back.
  for i in 0 ..< c.handlerNames.len:
    if c.handlerNames[i][0] == event:
      c.handlerNames[i][1] = handler
      return
  c.handlerNames.add (event, handler)

proc setLineInfoRec(n, src: NimNode) =
  n.copyLineInfo(src)
  for c in n: setLineInfoRec(c, src)

proc nfmPos(file: string, line, col: int): string =
  file & ":" & $line & ":" & $col

template nfmIsImage*(T: typedesc): bool = T is Image
  ## `loadForm` uses these to tell an image property from a string one.
template nfmIsImages*(T: typedesc): bool = T is seq[Image]

template nfmEmbed*(path: static[string]): string =
  ## The bytes of a file, read at compile time (`loadForm` embeds pictures).
  const data = staticRead(path)
  data

proc nfmImage*(data, source: string): Image =
  ## An image decoded from the bytes `loadForm` embedded at compile time
  ## (`staticRead` of the file) with the path the form file named.
  imageFromMemory(data, source)

type AncestorInfo = object
  ## What a compile-time `loadForm` of an inherited form needs from the chain
  ## of ancestor files.
  typeName: string                    ## the Nim type of the direct ancestor (its root name)
  baseClass, baseName: string         ## class and name of the first non-inherited root
  rootNames: HashSet[string]          ## root names across the ancestor chain (resolve to `self`)
  classes: Table[string, string]      ## every named object of the ancestors -> class
  frameDefs: Table[string, tuple[path: string, root: NfmNode]]
    ## linked Frame instances in ancestors -> resolved definition
  files: seq[string]                  ## the ancestor files (for `staticRead`)
  events: seq[tuple[target, className, event, handler: string]]
    ## every event bound in the ancestor chain (the last binding of an event
    ## wins); `target` is `self` or `self.<name>`

proc collectAncestors(root: NfmNode, dir, shownFile: string, site: NimNode,
                      info: var AncestorInfo, depth = 0) =
  ## Reads the ancestor of the inherited form `root` (and its ancestors).
  if depth > 16:
    error("loadForm: the ancestor chain of `" & shownFile & "` is too deep (a cycle?)", site)
  let apath = normalizedPath(if root.ancestor.isAbsolute: root.ancestor else: dir / root.ancestor)
  if isNfmFile(root.ancestor):
    error("loadForm: " & root.ancestor & ": " & nfmRetiredMsg, site)
  if not fileExists(apath):
    error("loadForm: " & nfmPos(shownFile, root.line, root.col) & ": the ancestor form file `" &
          apath & "` does not exist", site)
  if apath in info.files:
    error("loadForm: the ancestor chain of `" & shownFile & "` loops back to `" & apath & "`", site)
  info.files.add apath
  var a: NfmNode
  try: a = parseFormText(readFile(apath), root.ancestor)
  except NfmError as e: error("loadForm: " & e.msg, site)
  legacyNames(a)
  if a.name.len == 0:
    error("loadForm: the root object of the ancestor `" & root.ancestor &
          "` has no name (its Nim type is named after it)", site)
  if depth == 0: info.typeName = a.name
  info.rootNames.incl a.name
  if a.inherited:
    collectAncestors(a, apath.parentDir, root.ancestor, site, info, depth + 1)
    for n in walk(a):
      if n.name.len > 0 and not n.inherited: info.classes[n.name] = n.className
  else:
    info.baseClass = a.className
    info.baseName = a.name
    for n in walk(a):
      if n.name.len > 0: info.classes[n.name] = n.className
  for n in walk(a):
    if n.frameSource.len > 0:
      var def: tuple[path: string, root: NfmNode] = ("", nil)
      try: def = frameDefinition(n, apath)
      except NfmError as err: error("loadForm: " & err.msg, site)
      if def.path notin info.files: info.files.add def.path
      info.frameDefs[n.name] = def
  # the events this file binds (a later binding of the same event replaces an earlier one)
  for n in walk(a):
    let isRoot = n == a
    if n.name.len == 0 and not isRoot: continue
    let target = if isRoot: "self" else: "self." & n.name
    let cls = if isRoot: info.baseClass else: n.className
    for p in n.props:
      if p.name.isEventProp and p.value.kind == nvIdent:
        var found = false
        for e in info.events.mitems:
          if e.target == target and e.event == p.name:
            e.handler = p.value.text
            found = true
        if not found:
          info.events.add (target: target, className: cls, event: p.name, handler: p.value.text)
    for item in n.overrides:
      if item.name.len == 0: continue
      let otarget = target & "." & item.name
      for p in item.props:
        if p.name.isEventProp and p.value.kind == nvIdent:
          var found = false
          for e in info.events.mitems:
            if e.target == otarget and e.event == p.name:
              e.handler = p.value.text
              found = true
          if not found:
            info.events.add (target: otarget, className: item.className, event: p.name, handler: p.value.text)

type
  HandlerDef = object
    exported: bool
    forward: bool     ## a forward declaration (no body) the user wrote
    line: int         ## 1-based line of the `proc`
    header: string    ## `proc name(...): T {.pragma.}` up to (not incl.) the `=`
  HandlerDefs = Table[string, seq[HandlerDef]]
    ## "name/FormType" -> every `proc`/`func` of that name taking the form first

proc squeeze(s: string): string =
  ## `s` with every run of whitespace turned into one space.
  var space = false
  for ch in s:
    if ch in {' ', '\t', '\n', '\r'}:
      space = true
    else:
      if space and result.len > 0: result.add ' '
      space = false
      result.add ch

proc scanHandlerDefs(src: string): HandlerDefs =
  ## One pass over `src`: every `proc name(self: T` / `func name*(x: T` at
  ## the start of a line, with its header text (from `proc`/`func` to the `=`
  ## that starts the body; a header without one is a forward declaration).
  ## Index based, so the VM stays cheap on big units.
  var i = 0
  var line = 1
  let n = src.len
  template skipWs() =
    while i < n and src[i] in {' ', '\t'}: inc i
  template expect(s: string): bool =
    (i + s.len <= n and src.continuesWith(s, i))
  while i < n:
    let lineEnd = block:
      var e = i
      while e < n and src[e] notin {'\n', '\r'}: inc e
      e
    if expect("proc ") or expect("func "):
      let start = i
      i += 5
      skipWs()
      let s0 = i
      while i < lineEnd and (isIdentChar(src[i]) or src[i] == '`'): inc i
      let name = src[s0 ..< i]
      var exp = false
      if i < lineEnd and src[i] == '*':
        exp = true
        inc i
      skipWs()
      if name.len > 0 and i < lineEnd and src[i] == '(':
        inc i
        skipWs()
        # the first parameter: any name, then `: FormType`
        let p0 = i
        while i < lineEnd and isIdentChar(src[i]): inc i
        if i > p0:
          skipWs()
          if i < lineEnd and src[i] == ':':
            inc i
            skipWs()
            let t0 = i
            while i < lineEnd and isIdentChar(src[i]): inc i
            if i > t0:
              let key = name & "/" & src[t0 ..< i]
              # the header: up to the `=` at nesting depth 0 (or the end of a
              # forward declaration)
              var j = t0
              var depth = 1                # inside the parameter list
              var hdrEnd = -1
              var forward = false
              var hasComment = false
              while j < n and hdrEnd < 0:
                let ch = src[j]
                case ch
                of '(', '[', '{': inc depth
                of ')', ']', '}': dec depth
                of '#':
                  if depth <= 0:
                    hdrEnd = j
                    forward = true
                  else: hasComment = true
                of '=':
                  if depth <= 0: hdrEnd = j
                of '\n', '\r':
                  if depth <= 0:
                    # a header goes on when the next line opens with `{` or `=`
                    var k = j
                    while k < n and src[k] in {' ', '\t', '\n', '\r'}: inc k
                    if k < n and src[k] in {'{', '='}: discard
                    else:
                      hdrEnd = j
                      forward = true
                else: discard
                inc j
              if hdrEnd < 0: hdrEnd = n
              var d = HandlerDef(exported: exp, forward: forward, line: line)
              if not hasComment: d.header = squeeze(src[start ..< hdrEnd])
              result.mgetOrPut(key, @[]).add d
    i = lineEnd
    while i < n and src[i] in {'\n', '\r'}:
      if src[i] == '\n': inc line
      inc i

proc handlerExported(defs: HandlerDefs, name, formType: string): bool =
  ## whether a `proc name*(self: formType, ...)` exists at the start of a line
  for d in defs.getOrDefault(name & "/" & formType):
    if d.exported: return true

proc handlerDefined(defs: HandlerDefs, name, formType: string): bool =
  ## whether there is a `proc name(self: formType, ...)` (or `func`) at the
  ## start of a line
  (name & "/" & formType) in defs

proc handlerHeaders(defs: HandlerDefs, name, formType: string, siteLine: int,
                    headers: var seq[string]): bool =
  ## Adds the headers of the definitions of the handler `name` that need a
  ## forward declaration (none for one the user forward-declared before the
  ## `loadForm` line, `siteLine`) to `headers`. False when a header could not
  ## be captured: the caller then declares by event type.
  let all = defs.getOrDefault(name & "/" & formType)
  var fwd: seq[string]
  for d in all:
    if d.header.len == 0: return false
    if d.forward and d.line < siteLine: fwd.add d.header
  for d in all:
    if d.header notin fwd and d.header notin headers:
      headers.add d.header
  true

proc addFormFields(obj, body: NimNode, objects: HashSet[string]) =
  ## Keep the caller's IdentDefs intact, including types, export markers and
  ## source positions. A form without new controls has no record list yet.
  if body.kind != nnkStmtList:
    error("loadForm: expected an indented block of `var` fields", body)
  if obj[2].kind == nnkEmpty:
    obj[2] = newNimNode(nnkRecList, body)
  var seen: seq[string]
  for section in body:
    if section.kind == nnkCommentStmt: continue
    if section.kind != nnkVarSection:
      error("loadForm: only `var` field declarations are allowed", section)
    for d in section:
      if d.kind == nnkCommentStmt: continue
      if d.kind != nnkIdentDefs:
        error("loadForm: expected `var field: Type`", d)
      if d[^2].kind == nnkEmpty:
        error("loadForm: a field needs an explicit type", d)
      if d[^1].kind != nnkEmpty:
        error("loadForm: fields cannot have initializers", d)
      for i in 0 ..< d.len - 2:
        var id = d[i]
        if id.kind == nnkPragmaExpr: id = id[0]
        if id.kind == nnkPostfix: id = id[1]
        let field = $id
        if isHardReservedName(field):
          error("loadForm: `" & field & "` is reserved by Component/Control/Form", id)
        elif isReservedFieldName(field):
          warning("loadForm: `" & field & "` shadows a member of Component/Control/Form", id)
        for name in objects:
          if field.eqIdent(name):
            error("loadForm: field `" & field & "` conflicts with form object `" & name & "`", id)
        for name in seen:
          if field.eqIdent(name):
            error("loadForm: duplicate field `" & field & "`", id)
        seen.add field
      obj[2].add d

macro loadForm*(name: untyped, path: static[string], body: untyped = nil): untyped =
  ## Reads the form file `path` (relative to the calling module) at compile time
  ## and declares the typed form `name`, like the `form` macro would for the
  ## same tree:
  ##
  ## ```nim
  ## loadForm MainForm, "MainForm.nif"
  ## proc okClick(self: MainForm, sender: Control) = ...   # one per `onXxx = okClick`
  ## Application.run(newMainForm())
  ## ```
  ##
  ## An optional indented body of `var` declarations adds per-instance fields
  ## with explicit types and Nim's default values. Mark a field with `*` to
  ## export it. Initializers belong in a handler such as `onCreate`.
  ##
  ## Generated (exported): `type MainForm* = ref object of Form` with a field for
  ## every named object, `initMainForm` and `newMainForm`. Handlers named in the
  ## file must be defined by the calling module, after the `loadForm` line, as
  ## `proc name(self: MainForm, <the event's parameters>)`; a missing one is a
  ## compile error. The calling module's source is scanned for each handler's
  ## header, which is forward-declared as written: parameters may be renamed,
  ## and `func` and pragmas (`{.gcsafe.}`) are fine. A forward declaration the
  ## module wrote itself before the `loadForm` line is not repeated. Parse errors are reported as `file:line:col: message` at the
  ## `loadForm` line.
  ##
  ## A form file that starts with `(form :Form2 Form2` and names its ancestor
  ## (`(ancestor "unit1.nif")`) declares `type Form2* = ref object of Form1`,
  ## where `Form1` is the root name of the ancestor file (the calling module
  ## imports the unit that declares it). The ancestor's fields and handlers are
  ## inherited; `initForm2` runs `initForm1`, then applies the `inherited`
  ## blocks (changed properties of ancestor objects, reached as `self.button1`)
  ## and creates the new objects. A handler named in the descendant is
  ## `proc name(self: Form2, ...)` and overrides the ancestor's for that event.
  ## So does a `proc name(self: Form2, ...)` in the calling module for a handler
  ## that the ancestor chain binds (the usual case: both forms have a
  ## `Button1Click`): `initForm2` re-binds those events to the descendant's proc
  ## after `initForm1`, like a Delphi override. Call the ancestor's version with
  ## `name(Form1(self), ...)` (it must be exported with `*` to be seen from
  ## another module). The calling module's source is scanned for the
  ## definitions, so they must be written out in that file (not `include`d or
  ## generated by a macro).
  let site = name        # carries the position of the `loadForm` line
  if name.kind != nnkIdent:
    error("loadForm: expected `loadForm Name, \"file.nif\"`", name)
  let formName = name.strVal
  let srcFile = site.lineInfoObj.filename
  let siteLine = site.lineInfoObj.line
  let formPath = normalizedPath(if path.isAbsolute: path else: srcFile.parentDir / path)
  let formDir = formPath.parentDir
  if isNfmFile(path):
    error("loadForm: " & path & ": " & nfmRetiredMsg, site)
  if not fileExists(formPath):
    error("loadForm: cannot read `" & formPath & "` (the path is relative to the calling module)", site)
  let text = readFile(formPath)
  var root: NfmNode
  try: root = parseFormText(text, path)
  except NfmError as e: error("loadForm: " & e.msg, site)
  legacyNames(root)
  let file = path
  # the calling module is scanned for handler definitions only when the form
  # binds events or inherits some (a byte loop in the VM on every expansion)
  var needDefs = root.inherited
  for n in walk(root):
    for item in n.overrides:
      for p in item.props:
        if p.name.isEventProp: needDefs = true
    for p in n.props:
      if p.name.isEventProp: needDefs = true
  let callerDefs = if needDefs and fileExists(srcFile): scanHandlerDefs(readFile(srcFile))
                   else: HandlerDefs()

  var anc: AncestorInfo
  if root.inherited:
    anc.files.add formPath
    collectAncestors(root, formDir, file, site, anc)

  proc checkInheritedNesting(n: NfmNode) =
    ## `inherited x` selects an object of the ancestor where the ancestor has
    ## it, so it can only stand in another `inherited` object.
    for c in n.children:
      if c.inherited and not n.inherited:
        error("loadForm: " & nfmPos(file, c.line, c.col) & ": `inherited " & c.name &
              "` can only stand directly in an `inherited` object of the form (it names " &
              "an object of the ancestor form, which cannot be moved into a new container)", site)
      checkInheritedNesting(c)
  checkInheritedNesting(root)

  var names = initHashSet[string]()
  # Nim fields are style-insensitive (`button_1` is `button1`): the clash is
  # reported here, at the .nif position, not as a redefinition at `loadForm`
  var norm = initHashSet[string]()
  proc nimStyleKey(s: string): string =
    result = s.substr(0, 0)
    for ch in s.toOpenArray(1, s.high):
      if ch != '_': result.add toLowerAscii(ch)
  for k in anc.classes.keys:
    names.incl k
    norm.incl nimStyleKey(k)
  for n in walk(root):
    if n.name.len == 0: continue
    if n.inherited and n != root:
      if n.name notin anc.classes:
        error("loadForm: " & nfmPos(file, n.line, n.col) & ": `inherited " & n.name &
              "`: the ancestor form has no object of that name", site)
      if anc.classes[n.name] != n.className:
        error("loadForm: " & nfmPos(file, n.line, n.col) & ": `" & n.name &
              "` is a `" & anc.classes[n.name] & "` in the ancestor, not a `" &
              n.className & "`", site)
      continue
    if isHardReservedName(n.name) and n != root:
      error("loadForm: " & nfmPos(file, n.line, n.col) & ": `" & n.name &
            "` is reserved in `" & formName & "`: it is a field or property of " &
            "Component/Control/Form, so an object cannot use that name", site)
    elif isReservedFieldName(n.name) and n != root:
      warning("loadForm: " & nfmPos(file, n.line, n.col) & ": `" & n.name &
              "` in `" & formName & "` shadows a member of Component/Control/Form; " &
              "consider another name", site)
    if n != root and (n.name in names or nimStyleKey(n.name) in norm):
      error("loadForm: " & nfmPos(file, n.line, n.col) & ": duplicate object name `" &
            n.name & "`" & (if n.name in names: "" else: " (names are style-insensitive)"), site)
    names.incl n.name
    norm.incl nimStyleKey(n.name)

  var fields, creates, actionProps, assigns, decls, classChecks, rebinds: seq[string]
  var counter = 0
  let baseKind = if root.inherited: anc.baseClass else: root.className
  let isFrame = baseKind == "Frame"
  let isDataModule = baseKind == "DataModule"

  proc errStmt(msg: string): string = "{.error: " & nimStr(msg) & ".}"

  var declaredHeaders = initHashSet[string]()
  proc declareHandler(evOwner, event, handler: string) =
    ## The forward declaration of `handler` for the form: the header of the
    ## calling module's own definition (so renamed parameters, `func`, and
    ## pragmas all match), or else a proc of the event's signature.
    var headers: seq[string]
    if handlerDefined(callerDefs, handler, formName) and
       handlerHeaders(callerDefs, handler, formName, siteLine, headers):
      for h in headers:
        if h notin declaredHeaders:
          declaredHeaders.incl h
          decls.add h
      return
    decls.add "when compiles(typeof(" & evOwner & "(nil)." & event & ")):\n" &
              "  declHandler(typeof(" & evOwner & "(nil)." & event & "), " &
              formName & ", " & handler & ", " &
              $handlerExported(callerDefs, handler, formName) & ")"

  var rootNames = anc.rootNames
  if root.name.len > 0: rootNames.incl root.name
  let hostScope = NimNameScope(selfExpr: "self", rootNames: rootNames, localNames: names)

  proc makeFrameScope(frameRoot: NfmNode, frameTarget, instanceName: string): NimNameScope =
    result = NimNameScope(
      selfExpr: frameTarget,
      hasFallback: true,
      fallbackSelf: "self",
      fallbackRoots: rootNames,
      fallbackNames: names)
    if frameRoot.name.len > 0:
      result.rootNames.incl frameRoot.name
    for ch in walk(frameRoot):
      if ch != frameRoot and ch.name.len > 0:
        result.localNames.incl ch.name
    if instanceName.len > 0 and instanceName notin result.localNames:
      result.rootNames.incl instanceName

  proc checkFrameOverrides(instance, frameRoot: NfmNode) =
    for item in instance.overrides:
      var found = false
      for ch in walk(frameRoot):
        if ch != frameRoot and ch.name == item.name:
          if ch.className != item.className:
            error("loadForm: " & nfmPos(file, item.line, item.col) &
                  ": wrong class for " & item.name, site)
          found = true
          break
      if not found:
        error("loadForm: " & nfmPos(file, item.line, item.col) &
              ": unknown frame child " & item.name, site)

  proc genProps(n: NfmNode, target: string, assigns: var seq[string], scope: NimNameScope) =
    # a file written before a property depended on another (`tabIndex` ahead of
    # `tabs`) is applied in the order the registry would write it
    var propNames: seq[string] = @[]
    for p in n.props: propNames.add p.name
    for pi in applyOrder(propNames):
      let p = n.props[pi]
      let pos = nfmPos(file, p.line, p.col)
      if p.name.isEventProp:
        if p.value.kind != nvIdent:
          error("loadForm: " & pos & ": `" & p.name & "` expects a handler name", site)
        let ev = target & "." & p.name
        let evTypeOwner = if n == root: formName else: n.className
        declareHandler(evTypeOwner, p.name, p.value.text)
        assigns.add "when compiles(typeof(" & ev & ")):\n  " & ev &
          " = eventClosure(typeof(" & ev & "), self, " & p.value.text & ")\n  nfmNote(" &
          target & ", " & nimStr(p.name) & ", " & nimStr(p.value.text) & ")\nelse:\n  " &
          errStmt(pos & ": `" & n.className & "` has no event `" & p.name & "`")
      elif '.' in p.name:
        let dot = p.name.find('.')
        let base = p.name[0 ..< dot]
        let sub = p.name[dot + 1 .. ^1]
        let (_, e) = nimExpr(n.className, sub, p.value, initHashSet[string]())
        let call = "nfmSetSub(" & target & ", " & base & ", " & sub & ", " & e & ")"
        assigns.add "when compiles(" & call & "):\n  " & call & "\nelse:\n  " &
          errStmt(pos & ": `" & n.className & "` has no property `" & p.name &
                  "`, or the value does not fit it")
      else:
        let (pn, e) = nimExpr(n.className, p.name, p.value, scope)
        let access = target & "." & pn
        # image properties: the file bytes are embedded in the program
        var imgBranch = ""
        proc embed(rel: string): string =
          let full = if rel.isAbsolute: rel else: formDir / rel
          "nfmImage(nfmEmbed(" & nimStr(full) & "), " & nimStr(rel) & ")"
        if p.value.kind == nvString:
          let rhs = if p.value.text.len > 0: embed(p.value.text) else: "nil"
          imgBranch = "  when nfmIsImage(typeof(" & access & ")):\n    " & access & " = " &
                      rhs & "\n  el"
        elif p.value.kind == nvList and p.value.items.len > 0:
          var parts: seq[string]
          for it in p.value.items: parts.add embed(it)
          imgBranch = "  when nfmIsImages(typeof(" & access & ")):\n    " & access &
                      " = @[" & parts.join(", ") & "]\n  el"
        # an identifier equal to a component name is that component only when
        # the property takes an object (`align = center` stays the enum value)
        var plainBranch = ""
        if p.value.kind == nvIdent and e != p.value.text:
          plainBranch = "\n  elif compiles((" & access & " = " & p.value.text &
                        ")):\n    " & access & " = " & p.value.text
        assigns.add "when compiles(" & access & "):\n" &
          (if imgBranch.len > 0: imgBranch & "if" else: "  when") &
          " compiles((" & access & " = " & e &
          ")):\n    " & access & " = " & e & plainBranch & "\n  else:\n    " &
          errStmt(pos & ": the value of `" & p.name & "` does not fit its type in `" &
                  n.className & "`") & "\nelse:\n  " &
          errStmt(pos & ": `" & n.className & "` has no property `" & p.name & "`")

    if n.className == "CodeEdit" and ("encoding" in propNames or "lineEnding" in propNames):
      assigns.add target & ".modified = false"

  proc genNode(n: NfmNode, target: string, isRoot: bool) =
    if isRoot and n.name.len > 0:
      assigns.add "self.name = " & nimStr(n.name)
    # Link clients only after the action list and its actions are configured.
    if n.className in ["ActionList", "Action"]: genProps(n, target, actionProps, hostScope)
    else: genProps(n, target, assigns, hostScope)
    for c in n.children:
      if c.inherited:
        # an object of the ancestor: a field the base type already has
        genNode(c, "self." & c.name, false)
        if c.overrides.len > 0:
          if not anc.frameDefs.hasKey(c.name):
            error("loadForm: " & nfmPos(file, c.line, c.col) & ": `" & c.name &
                  "` is not a linked Frame in the ancestor", site)
          let def = anc.frameDefs[c.name]
          checkFrameOverrides(c, def.root)
          let fScope = makeFrameScope(def.root, "self." & c.name, c.name)
          for item in c.overrides:
            if item.className in ["ActionList", "Action"]:
              genProps(item, "self." & c.name & "." & item.name, actionProps, fScope)
            else:
              genProps(item, "self." & c.name & "." & item.name, assigns, fScope)
        continue
      inc counter
      let sym = "ch" & $counter
      if c.frameSource.len > 0:
        try:
          let def = frameDefinition(c, formPath)
          let typ = def.root.name
          if def.path notin anc.files: anc.files.add(def.path)
          fields.add "  " & c.name & "*: " & typ
          creates.add "let " & sym & " = new" & typ & "(" & target & ")"
          creates.add "self." & c.name & " = " & sym
          creates.add sym & ".name = " & nimStr(c.name)
          genProps(c, sym, assigns, hostScope)
          let fScope = makeFrameScope(def.root, sym, c.name)
          for item in c.overrides:
            if item.className in ["ActionList", "Action"]:
              genProps(item, sym & "." & item.name, actionProps, fScope)
            else:
              genProps(item, sym & "." & item.name, assigns, fScope)
        except NfmError as err:
          error("loadForm: " & err.msg, site)
        continue
      let ctor = "new" & c.className
      let pos = nfmPos(file, c.line, c.col)
      classChecks.add "when not declared(" & c.className & "):\n  " &
        errStmt(pos & ": unknown class `" & c.className & "`: no type of that name is declared " &
                "(import its module; a custom class needs a `" & ctor & "` constructor)")
      creates.add "when not (declared(" & c.className & ") and (declared(" & ctor &
        ") or compiles(nfmMake(" & c.className & ", " & target & ")))):\n  " &
        errStmt(pos & ": unknown class `" & c.className & "`: no type `" & c.className &
                "` with a `" & ctor & "` constructor found")
      creates.add "let " & sym & " {.used.} = when compiles(nfmMake(" & c.className & ", " &
        target & ")): nfmMake(" & c.className & ", " & target & ")\n" &
        "  elif compiles(" & ctor & "(" & target & ")): " & ctor & "(" & target & ")\n" &
        "  else: " & ctor & "(owner = " & target & ")"
      if isDataModule:
        creates.add "when " & sym & " is Control:\n  " &
          errStmt(pos & ": DataModule cannot hold visual control `" & c.className & "`")
      if c.name.len > 0:
        fields.add "  " & c.name & "*: " & c.className
        creates.add "self." & c.name & " = " & sym
        creates.add "when " & sym & " is Component:\n  " & sym & ".name = " & nimStr(c.name)
      genNode(c, sym, false)
      if c.className == "DockPanel":
        creates.add "when not (" & target & " is DockSite):\n  " &
          errStmt(pos & ": DockPanel must be placed directly inside a DockSite")
        assigns.add "dockFormPanel(" & sym & ")"
  genNode(root, "self", true)
  if root.inherited:
    for e in anc.events:
      if not handlerDefined(callerDefs, e.handler, formName): continue
      let ev = e.target & "." & e.event
      declareHandler(e.className, e.event, e.handler)
      rebinds.add "when compiles(typeof(" & ev & ")):\n  " & ev &
        " = eventClosure(typeof(" & ev & "), self, " & e.handler & ")\n  nfmNote(" &
        e.target & ", " & nimStr(e.event) & ", " & nimStr(e.handler) & ")"
  # `genNode` appends a node's own properties before its children's: assigns are
  # in file order (properties of an object, then of its children), as in `form`.

  var src = ""
  for c in classChecks: src.add c & "\n"
  let baseType = if root.inherited: anc.typeName else: root.className
  src.add "type " & formName & "* = ref object of " & baseType & "\n"
  for f in fields: src.add f & "\n"
  src.add "\n"
  if decls.len > 0:
    src.add "static: resetDeclSeen()\n"
  for d in decls: src.add d & "\n"
  let baseInit = "init" & baseType
  src.add "proc init" & formName & "*(self: " & formName & ", owner: Component = nil) =\n"
  src.add "  when compiles(" & baseInit & "(self, owner)):\n    " & baseInit &
          "(self, owner)\n  else:\n    " & baseInit & "(self)\n"
  proc indentBlock(s: string): string =
    for line in s.splitLines: result.add "  " & line & "\n"
  for r in rebinds: src.add indentBlock(r)
  for c in creates: src.add indentBlock(c)
  for a in actionProps: src.add indentBlock(a)
  for a in assigns: src.add indentBlock(a)
  if isFrame:
    src.add "proc new" & formName & "*(parent: Container = nil, left = 0'f32, top = 0'f32,\n" &
            "                width = -1'f32, height = -1'f32): " & formName & " =\n" &
            "  new result\n  result.init" & formName & "(parent)\n" &
            "  result.placeControl(parent, left, top, width, height)\n"
  else:
    src.add "proc new" & formName & "*(owner: Component = nil): " & formName & " =\n" &
            "  new result\n  result.init" & formName & "(owner)\n" &
            "  result.notifyCreated()\n"
  src.add "static: discard staticRead(" & nimStr(formPath) & ")\n"
  for f in anc.files:
    if f != formPath: src.add "static: discard staticRead(" & nimStr(f) & ")\n"
  result = parseStmt(src)
  setLineInfoRec(result, site)
  if body.kind != nnkNilLit:
    # Roots participate in NIF references, but only children generate fields.
    if root.name notin anc.classes: names.excl root.name
    for rn in anc.rootNames: names.excl rn
    for stmt in result:
      if stmt.kind == nnkTypeSection:
        let obj = stmt[0][2][0]  # TypeDef -> RefTy -> ObjectTy
        addFormFields(obj, body, names)
        break
  when defined(nfmDump): echo (if body.kind == nnkNilLit: src else: result.repr)
