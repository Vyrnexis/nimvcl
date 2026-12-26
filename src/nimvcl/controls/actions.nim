## `Action` and `ActionList` (VCL TAction, TActionList): one command, shared by
## menu items, toolbar buttons, buttons, check boxes, radio buttons, toggle
## switches and keyboard shortcuts.
##
## ```nim
## let acts = newActionList(form)
## acts.images = icons
## let wrap = acts.add newAction(acts, "&Word wrap", shortcut = shortcut("Ctrl+W"))
## wrap.autoCheck = true
## wrap.hint = "Wrap long lines"
## wrap.imageIndex = 2
## wrap.onExecute = proc(a: Action) = memo.wordWrap = a.checked
## menuItem.action = wrap          # MenuItem
## toolButton.action = wrap        # ToolButton (kind becomes tbsCheck)
## checkBox.action = wrap          # CheckBox, RadioButton, ToggleSwitch, Button, ...
## ```
##
## Action properties: `caption` (with `&` mnemonic), `hint`, `enabled`,
## `visible`, `checked`, `autoCheck` (executing toggles `checked` when a handler runs), `groupIndex`
## (> 0: radio group within the ActionList; executing checks the action and
## unchecks the others), `shortcut`, `imageIndex` (into `ActionList.images`),
## `category`, and the events `onExecute(sender)` and `onUpdate(sender)`.
## `execute(a)` runs the action (false when disabled or nobody handled it);
## `ActionList.onExecute(a, handled)` sees it first and can set `handled`.
##
## Linking: `client.action = a` (MenuItem, or any Control; nil unlinks). The
## client mirrors caption, hint, enabled, visible, checked (CheckBox,
## RadioButton, ToggleSwitch, ToolButton, MenuItem), imageIndex (Button,
## ToolButton, MenuItem) and shortcut (shown in menus) immediately and again
## whenever that property of the action changes; unrelated action changes leave
## hand-set client overrides alone. A click on the client runs the action (after
## the client's own `onClick`). Check-style clients that toggle themselves
## (check box, radio button, toggle switch, check tool button, auto-check menu
## item) report their new state to the action, so every other client follows.
## ToolButtons of a `tbsButton` kind become `tbsCheck` when the action is
## `autoCheck` or grouped; buttons, toolbars and menus without their own
## `images` adopt the list's (a button's adopted list follows `ActionList.images`
## changes and clears on unlink, while an explicit `Button.images` is preserved).
## ToolButton captions drop the `&`.
##
## Shortcuts: each ActionList whose owner (or an ancestor owner) is a Form
## installs ONE key handler in that form (`Form.addKeyHandler`), so shortcuts
## work without any menu item; linked menu items only DISPLAY the shortcut.
## Actions of a list without a form owner keep firing through their menu items.
##
## `onUpdate`: the application calls `updateActions()` from an idle hook (once
## after each batch of events) and right before a menu opens, never
## continuously. It updates every `ActionList` owned by an open form, plus any
## standalone list (such as one inside a `DataModule` without a form owner)
## that has a live control client on an open form or a form-owned menu client
## on an open form. Before a menu opens, standalone lists with any linked menu
## item client also update. Standalone lists without an active client do not
## update automatically; call `list.update()` or `action.update()` explicitly
## when needed. Setting a property to its current value costs nothing, so an
## `onUpdate` can assign unconditionally.
##
## Lifetime: links are strong references (action <-> client). Unlink with
## `client.action = nil`, or `free(action)` (unlinks all clients and removes it
## from its list), or `free(list)`.

import std/[monotimes, times]
import ../core/[form, application, timer]
import ./common, ./menus, ./toolbar, ./checkbox, ./button, ./radiobutton,
       ./toggleswitch, ./imagelist

export menus, imagelist

type
  ActionChange = enum
    acCaption, acHint, acEnabled, acVisible, acChecked,
    acAutoCheck, acGroupIndex, acImageIndex, acShortcut, acImages

  ActionEvent* = proc(sender: Action)
  ActionListEvent* = proc(sender: Action, handled: var bool)

  Action* = ref object of Component
    fCaption, fHint, fCategory: string
    fHidden, fDisabled, fChecked, fAutoCheck: bool
    fGroup, fImageIndex: int
    fShortcut: Shortcut
    fSecondary: seq[Shortcut]
    fCommand: EditCommand
    fList: ActionList
    fLinks: seq[ActionLink]
    onExecute*, onUpdate*: ActionEvent

  ActionList* = ref object of Component
    fActions: seq[Action]
    fImages: ImageList
    fHooked: bool
    fHookForm: Form            # the form whose key chain holds the handler
    fKeyId: string             # id of this list's key handler in its form
    onExecute*, onUpdate*: ActionListEvent

  ActionLink = ref object of ActionLinkBase
    action: Action
    item: MenuItem
    ctl: Control
    origKind: ToolButtonKind   # a ToolButton's style before the action upgraded it
    upgraded: bool
    syncImages: bool           # Button tracks ActionList.images until user overrides it
    adoptedImages: ImageList   # ImageList this link adopted onto a Button

const AllActionChanges = {low(ActionChange) .. high(ActionChange)}

# ------------------------------------------------------------------ links

proc apply(l: ActionLink, changes: set[ActionChange])

proc notify(a: Action, changes: set[ActionChange] = AllActionChanges) =
  let links = a.fLinks   # callbacks may link/unlink while we iterate
  for l in links:
    if l.action == a: l.apply(changes)    # an earlier client's handler may have unlinked it

proc images(a: Action): ImageList =
  if a.fList != nil: a.fList.fImages else: nil

proc apply(l: ActionLink, changes: set[ActionChange]) =
  let a = l.action
  if l.item != nil:
    let m = l.item
    if acHint in changes: m.hint = a.fHint
    if acCaption in changes: m.caption = a.fCaption
    if acEnabled in changes: m.enabled = not a.fDisabled
    if acVisible in changes: m.visible = not a.fHidden
    if acShortcut in changes: m.shortcut = a.fShortcut
    if acImageIndex in changes: m.imageIndex = a.fImageIndex
    if acGroupIndex in changes:
      m.radioItem = a.fGroup > 0
      m.groupIndex = a.fGroup
    if acAutoCheck in changes or acGroupIndex in changes:
      m.autoCheck = a.fAutoCheck and a.fGroup == 0
    if acChecked in changes: m.checked = a.fChecked
    if acImages in changes:
      var top = m
      while top.parent != nil: top = top.parent
      if top.images == nil and a.images != nil: top.images = a.images
  elif l.ctl != nil:
    let c = l.ctl
    if acHint in changes: c.hint = a.fHint
    if acEnabled in changes: c.enabled = not a.fDisabled
    if acVisible in changes: c.visible = not a.fHidden
    if c of ToolButton:
      let b = ToolButton(c)
      if acCaption in changes: b.caption = parseMnemonic(a.fCaption).text
      if acAutoCheck in changes or acGroupIndex in changes:
        let wantsCheck = a.fAutoCheck or a.fGroup > 0
        if wantsCheck and b.kind == tbsButton:
          l.origKind = b.kind
          l.upgraded = true
          b.kind = tbsCheck
        elif not wantsCheck and l.upgraded:
          b.down = false
          b.kind = l.origKind
          l.upgraded = false
      if b.kind == tbsCheck:
        if acGroupIndex in changes or acAutoCheck in changes:
          b.groupIndex = a.fGroup
        if acChecked in changes or acAutoCheck in changes or acGroupIndex in changes:
          b.down = a.fChecked
      if acImageIndex in changes: b.imageIndex = a.fImageIndex
      if acImages in changes:
        if b.parent != nil and b.parent of ToolBar:
          let bar = ToolBar(b.parent)
          if bar.images == nil and a.images != nil: bar.images = a.images
    else:
      if acCaption in changes: c.caption = a.fCaption
      if c of Button:
        let b = Button(c)
        if acImages in changes and l.syncImages:
          if b.images != l.adoptedImages:
            l.syncImages = false
            l.adoptedImages = nil
          else:
            let ai = a.images
            if b.images != ai: b.images = ai
            l.adoptedImages = ai
        if acImageIndex in changes:
          if a.fImageIndex >= 0 or (l.syncImages and b.images == l.adoptedImages) or
             changes == {acImageIndex}:
            b.imageIndex = a.fImageIndex
      elif c of CheckBox:
        if acChecked in changes: CheckBox(c).checked = a.fChecked
      elif c of RadioButton:
        if acChecked in changes: RadioButton(c).checked = a.fChecked
      elif c of ToggleSwitch:
        if acChecked in changes: ToggleSwitch(c).checked = a.fChecked

# ----------------------------------------------------------------- Action

proc initAction*(a: Action, owner: Component = nil) =
  a.initComponent(owner)
  a.fImageIndex = -1

func caption*(a: Action): string = a.fCaption
proc `caption=`*(a: Action, v: string) =
  if v == a.fCaption: return
  a.fCaption = v
  a.notify({acCaption})

func hint*(a: Action): string = a.fHint
proc `hint=`*(a: Action, v: string) =
  if v == a.fHint: return
  a.fHint = v
  a.notify({acHint})

func category*(a: Action): string = a.fCategory
proc `category=`*(a: Action, v: string) = a.fCategory = v

func enabled*(a: Action): bool = not a.fDisabled
proc `enabled=`*(a: Action, v: bool) =
  if v == not a.fDisabled: return
  a.fDisabled = not v
  a.notify({acEnabled})

func visible*(a: Action): bool = not a.fHidden
proc `visible=`*(a: Action, v: bool) =
  if v == not a.fHidden: return
  a.fHidden = not v
  a.notify({acVisible})

func imageIndex*(a: Action): int = a.fImageIndex
proc `imageIndex=`*(a: Action, v: int) =
  if v == a.fImageIndex: return
  a.fImageIndex = v
  a.notify({acImageIndex})

func shortcut*(a: Action): Shortcut = a.fShortcut
proc `shortcut=`*(a: Action, v: Shortcut) =
  if v == a.fShortcut: return
  a.fShortcut = v
  a.notify({acShortcut})

func editCommand*(a: Action): EditCommand = a.fCommand
proc `editCommand=`*(a: Action, v: EditCommand) =
  ## Makes this a ready-made Cut, Copy, Paste, ... action (VCL `TEditCut` etc.):
  ## it acts on the text control that has the focus and, in an `ActionList`, is
  ## enabled only while that control can do it. Also gives the usual caption and
  ## shortcut unless you set your own. `onExecute` and `onUpdate`, when set,
  ## replace the built-in behaviour.
  if v == a.fCommand: return
  let old = a.fCommand
  a.fCommand = v
  if a.fCaption.len == 0 or a.fCaption == editMenuCaptions[old]:
    a.caption = editMenuCaptions[v]
  if a.fShortcut == noShortcut or a.fShortcut == editShortcut(old):
    a.shortcut = editShortcut(v)

func secondaryShortcuts*(a: Action): seq[Shortcut] = a.fSecondary
proc `secondaryShortcuts=`*(a: Action, v: seq[Shortcut]) =
  ## Further shortcuts that run the action like `shortcut` does (Delphi's
  ## SecondaryShortCuts). Menu items and buttons show only the primary one.
  if v == a.fSecondary: return
  a.fSecondary = v

func hasShortcut*(a: Action, sc: Shortcut): bool =
  ## True when `sc` is the primary or one of the secondary shortcuts.
  sc.isSet and (a.fShortcut == sc or sc in a.fSecondary)

func autoCheck*(a: Action): bool = a.fAutoCheck
proc `autoCheck=`*(a: Action, v: bool) =
  if v == a.fAutoCheck: return
  a.fAutoCheck = v
  a.notify({acAutoCheck})

func groupIndex*(a: Action): int = a.fGroup
proc `groupIndex=`*(a: Action, v: int) =
  if v == a.fGroup: return
  a.fGroup = v
  a.notify({acGroupIndex})

func checked*(a: Action): bool = a.fChecked
proc `checked=`*(a: Action, v: bool) =
  ## Checking a grouped action unchecks the others of its list's group.
  if v == a.fChecked: return
  a.fChecked = v
  if v and a.fGroup > 0 and a.fList != nil:
    let others = a.fList.fActions
    for o in others:
      if o != a and o.fGroup == a.fGroup and o.fChecked:
        o.fChecked = false
        o.notify({acChecked})
  a.notify({acChecked})

func list*(a: Action): ActionList = a.fList
func clientCount*(a: Action): int = a.fLinks.len

proc formOf(c: Component): Form =
  result = nil
  var x = c
  while x != nil:
    if x of Form: return Form(x)
    x = x.owner

proc editTarget(a: Action): Control =
  ## The focused control an `editCommand` action would act on now, else nil.
  result = nil
  if a.fCommand == cmdNone: return
  let f = if Application.activeForm != nil: Application.activeForm else: formOf(a)
  if f == nil or f.activeControl == nil: return
  if a.fCommand in f.activeControl.editCommands: result = f.activeControl

proc run(a: Action): bool =
  ## The event chain (no auto-check): list hook, `onExecute`, `editCommand`.
  var handled = false
  if a.fList != nil and a.fList.onExecute != nil: a.fList.onExecute(a, handled)
  if not handled and a.onExecute != nil:
    a.onExecute(a)
    handled = true
  if not handled:
    let c = a.editTarget
    if c != nil:
      c.runEditCommand(a.fCommand)
      handled = true
  handled

proc execute*(a: Action): bool {.discardable.} =
  ## Runs the action: ignored (false) while disabled; an `autoCheck` action
  ## toggles `checked` first (so the handler sees the new state) and puts it
  ## back when nothing handled the action; a grouped one (autoCheck or not)
  ## becomes checked. True when a handler ran.
  if a.fDisabled: return false
  let before = a.fChecked
  if a.fAutoCheck or a.fGroup > 0:
    a.checked = if a.fGroup > 0: true else: not a.fChecked
  result = a.run()
  if not result and a.fGroup == 0 and a.fAutoCheck: a.checked = before

proc update*(a: Action) =
  ## Runs the list's and the action's `onUpdate` (done by the idle hook).
  var handled = false
  if a.fList != nil and a.fList.onUpdate != nil: a.fList.onUpdate(a, handled)
  if handled: return
  if a.onUpdate != nil: a.onUpdate(a)
  elif a.fCommand != cmdNone and a.onExecute == nil: a.enabled = a.editTarget != nil

# ------------------------------------------------------------- the links

method clientClicked(l: ActionLink) =
  let a = l.action
  if a == nil or a.fDisabled: return
  var checkable = false
  var state = false
  if l.item != nil:
    checkable = l.item.autoCheck or l.item.radioItem
    state = l.item.checked
  elif l.ctl of CheckBox:
    checkable = true
    state = CheckBox(l.ctl).checked or a.fGroup > 0   # a group member never unchecks itself
  elif l.ctl of RadioButton:
    checkable = true
    state = RadioButton(l.ctl).checked or a.fGroup > 0
  elif l.ctl of ToggleSwitch:
    checkable = true
    state = ToggleSwitch(l.ctl).checked or a.fGroup > 0
  elif l.ctl of ToolButton and ToolButton(l.ctl).kind == tbsCheck:
    checkable = true
    state = ToolButton(l.ctl).down
  if checkable:          # the client toggled itself: the action follows
    let before = a.fChecked
    a.checked = state
    if l.action == a: l.apply({acChecked})   # resync a client that toggled against the action's state
    if not a.run() and a.fGroup == 0:        # nothing handled it: the check goes back
      a.checked = before
      if l.action == a: l.apply({acChecked})
  else:
    discard a.execute()

method shortcutHandled(l: ActionLink): bool =
  ## Also for an edit command outside a list: the text control has the key.
  let a = l.action
  a != nil and ((a.fList != nil and a.fList.fHooked) or
                (a.fCommand != cmdNone and a.fShortcut == editShortcut(a.fCommand)))

proc detach(l: ActionLink) =
  if l.item != nil and l.item.actionLink == ActionLinkBase(l): l.item.actionLink = nil
  if l.ctl != nil and l.ctl.actionLink == ActionLinkBase(l): l.ctl.actionLink = nil

proc unlink(a: Action, l: ActionLink) =
  let i = a.fLinks.find(l)
  if i >= 0: a.fLinks.delete(i)

proc link(a: Action, l: ActionLink) =
  l.action = a
  if l.ctl != nil and l.ctl of Button:
    l.syncImages = Button(l.ctl).images == nil
  a.fLinks.add l
  l.apply(AllActionChanges)

method release(l: ActionLink) =
  if l.ctl != nil:
    if l.upgraded and l.ctl of ToolButton:
      ToolButton(l.ctl).down = false
      ToolButton(l.ctl).kind = l.origKind
      l.upgraded = false
    elif l.syncImages and l.ctl of Button:
      let b = Button(l.ctl)
      if l.adoptedImages != nil and b.images == l.adoptedImages: b.images = nil
  l.syncImages = false
  l.adoptedImages = nil
  l.detach()
  let a = l.action
  l.action = nil
  if a != nil: a.unlink(l)     # may drop the last reference to `l`: keep it last

proc releaseClient(c: Component) =
  if c.actionLink != nil: c.actionLink.release()

proc `action=`*(m: MenuItem, a: Action) =
  ## Links the item to `a` (nil unlinks; a previous link is replaced).
  if a != nil and m.actionLink != nil and m.actionLink of ActionLink and
     ActionLink(m.actionLink).action == a: return
  releaseClient(m)
  if a == nil: return
  let l = ActionLink(item: m)
  m.actionLink = l
  a.link l

proc `action=`*(c: Control, a: Action) =
  ## Links any control (Button, CheckBox, RadioButton, ToggleSwitch, ToolButton, ...);
  ## see the module docs.
  if a != nil and c.actionLink != nil and c.actionLink of ActionLink and
     ActionLink(c.actionLink).action == a: return
  releaseClient(c)
  if a == nil: return
  let l = ActionLink(ctl: c)
  c.actionLink = l
  a.link l

proc action*(m: MenuItem): Action =
  if m.actionLink != nil and m.actionLink of ActionLink:
    result = ActionLink(m.actionLink).action

proc action*(c: Control): Action =
  if c.actionLink != nil and c.actionLink of ActionLink:
    result = ActionLink(c.actionLink).action

func hasAdoptedImages*(c: Control): bool =
  ## True when `c` is a `Button` whose `images` came from its linked `Action`'s
  ## `ActionList` rather than being assigned directly on the button.
  if c != nil and c of Button and c.actionLink != nil and c.actionLink of ActionLink:
    let l = ActionLink(c.actionLink)
    return l.syncImages and l.adoptedImages != nil and Button(c).images == l.adoptedImages

proc free*(a: Action) =
  ## Unlinks every client (restoring tool buttons the action turned into check
  ## buttons) and removes the action from its list and owner.
  let links = a.fLinks   # `release` takes each link out of `fLinks`
  for l in links: l.release()
  if a.fList != nil:
    let i = a.fList.fActions.find(a)
    if i >= 0: a.fList.fActions.delete(i)
    a.fList = nil
  if a.owner != nil: a.owner.removeComponent(a)

# --------------------------------------------------------------- ActionList

func images*(l: ActionList): ImageList = l.fImages
proc `images=`*(l: ActionList, v: ImageList) =
  if v == l.fImages: return
  l.fImages = v
  let actions = l.fActions
  for a in actions: a.notify({acImages})

func count*(l: ActionList): int = l.fActions.len
func `[]`*(l: ActionList, i: int): Action = l.fActions[i]
iterator items*(l: ActionList): Action =
  for a in l.fActions: yield a

proc find*(l: ActionList, name: string): Action =
  ## The action with this component `name`, else nil.
  for a in l.fActions:
    if a.name == name: return a

proc ensureHook(l: ActionList) =
  ## One key handler per list in the owner form (idempotent).
  if l.fHooked: return
  let f = formOf(l)
  if f == nil: return
  l.fHooked = true
  l.fHookForm = f
  let list = l
  f.addKeyHandler(l.fKeyId, proc(key: var Key, shift: ShiftState) =
    if key == Key(0) or ssSuper in shift: return
    let mods = shift * {ssShift, ssCtrl, ssAlt}
    let k = normalizeKey(key)
    let ac = f.activeControl
    if mods * {ssCtrl, ssAlt} == {} and uint32(k) >= 0x20 and uint32(k) <= 0x7e and
       ac != nil and ac.wantsTextInput():
      return   # plain typing in an Edit/Memo is never a shortcut
    if mods == {} and (uint32(k) < 0x20 or uint32(k) > 0x7e) and k notin [
        keyF1, keyF2, keyF3, keyF4, keyF5, keyF6, keyF7, keyF8, keyF9, keyF10,
        keyF11, keyF12, keyDelete, keyInsert, keyHome, keyEnd, keyPageUp,
        keyPageDown]:
      return
    let sc = shortcut(k, mods)
    let actions = list.fActions   # an action may edit the list when it runs
    for a in actions:
      if a.hasShortcut(sc) and not a.fDisabled and not a.fHidden:
        if a.fCommand != cmdNone and a.onExecute == nil and a.fList != nil and
           a.fList.onExecute == nil and a.editTarget == nil:
          continue         # not a text control: a grid may want Ctrl+C itself
        key = Key(0)
        a.execute()
        return)

proc add*(l: ActionList, a: Action): Action {.discardable.} =
  ## Adds `a` (moving it from another list).
  if a.fList == l: return a
  if a.fList != nil:
    let i = a.fList.fActions.find(a)
    if i >= 0: a.fList.fActions.delete(i)
  a.fList = l
  l.fActions.add a
  l.ensureHook()
  a.notify({acImages})
  a

var gLists: seq[ActionList]   ## every live list: the idle update visits only these
var gListCount: int

proc initActionList*(l: ActionList, owner: Component = nil) =
  l.initComponent(owner)
  inc gListCount
  l.fKeyId = "actions:" & $gListCount
  gLists.add l
  l.ensureHook()

proc newActionList*(owner: Component = nil): ActionList {.discardable.} =
  new result
  result.initActionList(owner)

proc newAction*(owner: Component = nil, caption = "", onExecute: ActionEvent = nil,
                shortcut = noShortcut): Action {.discardable.} =
  ## A standalone action (not in a list; no list-level shortcut handling).
  new result
  result.initAction(owner)
  result.fCaption = caption
  result.onExecute = onExecute
  result.fShortcut = shortcut

proc newAction*(list: ActionList, caption = "", onExecute: ActionEvent = nil,
                shortcut = noShortcut): Action {.discardable.} =
  ## Creates an action owned by `list` and adds it.
  new result
  result.initAction(list)
  result.fCaption = caption
  result.onExecute = onExecute
  result.fShortcut = shortcut
  list.add result

proc update*(l: ActionList) =
  let actions = l.fActions   # an `onUpdate` may add or free actions
  for a in actions:
    if a.fList == l: a.update()

proc free*(l: ActionList) =
  ## Frees the list's actions (unlinking their clients) and removes the list's
  ## key handler.
  let actions = l.fActions
  for a in actions: a.free()
  if l.fHooked:
    l.fHookForm.removeKeyHandler(l.fKeyId)
    l.fHookForm = nil
    l.fHooked = false
  let i = gLists.find(l)
  if i >= 0: gLists.delete(i)
  if l.owner != nil: l.owner.removeComponent(l)

method releaseResources*(l: ActionList) =
  ## Freeing the owner of a list (`Control.free`) frees the list too: it leaves
  ## the idle update and the form's key chain.
  l.free()

# --------------------------------------------------------------- idle update

proc hasUpdateHandler(l: ActionList): bool =
  if l.onUpdate != nil: return true
  for a in l.fActions:
    if a.onUpdate != nil or a.fCommand != cmdNone: return true

var
  actionUpdateIntervalMs* = 100
    ## The idle hook runs `updateActions` at most this often (ms; 0: after every
    ## batch of input events). A menu opening always updates.
  gLastUpdate: MonoTime
  gHasUpdated: bool
  gWake: Timer

proc controlHasOpenForm(c: Control): bool =
  var x = c
  while x != nil:
    if x of Form:
      return Form(x).hasWindow
    x = x.parent
  false

proc anyOpenForm(): bool =
  for f in openForms():
    if f.hasWindow: return true
  false

proc hasActiveClient(l: ActionList, includeUnownedMenus: bool): bool =
  var openKnown = false
  var hasOpen = false
  for a in l.fActions:
    for lk in a.fLinks:
      if lk.ctl != nil and controlHasOpenForm(lk.ctl):
        return true
      if lk.item != nil:
        let f = formOf(lk.item)
        if f != nil and f.hasWindow:
          return true
        if includeUnownedMenus:
          if not openKnown:
            openKnown = true
            hasOpen = anyOpenForm()
          if hasOpen:
            return true
  false

proc updateActionsImpl(includeUnownedMenus: bool) =
  gLastUpdate = getMonoTime()
  gHasUpdated = true
  let lists = gLists          # a handler may create or free lists
  for l in lists:
    if not l.hasUpdateHandler: continue
    let f = formOf(l)
    if (f != nil and f.hasWindow) or l.hasActiveClient(includeUnownedMenus):
      l.update()

proc updateActions*() =
  ## Runs `onUpdate` of every action of every ActionList owned by an open form,
  ## and of standalone lists (e.g. on a `DataModule` without a form owner) that
  ## have an active control or form-owned menu client on an open form.
  ## Called by the application's idle hook (at most every
  ## `actionUpdateIntervalMs`) and before menus open (which also updates
  ## standalone lists linked to unowned menu items). Lists with nothing to run
  ## are skipped, so a form without update handlers costs a few comparisons,
  ## not a walk over its components.
  updateActionsImpl(includeUnownedMenus = false)

proc idleUpdate() =
  ## Throttled `updateActions`: mouse moves and key batches arrive many times a
  ## second. When a call is skipped a timer wakes the loop when the interval is
  ## over, so the last change is never left unshown.
  if actionUpdateIntervalMs > 0 and gHasUpdated:
    let since = int((getMonoTime() - gLastUpdate).inMilliseconds)
    if since < actionUpdateIntervalMs:
      if gWake == nil:
        gWake = newTimer(nil, actionUpdateIntervalMs)
        gWake.onTimer = proc(t: Timer) = t.enabled = false
      gWake.interval = max(actionUpdateIntervalMs - since, 1) + 1
      gWake.enabled = false
      gWake.enabled = true
      return
  updateActions()

Application.addIdleHook("actions", idleUpdate)
block:
  let prev = menus.menuOpening
  menus.menuOpening = proc() =
    if prev != nil: prev()
    updateActionsImpl(includeUnownedMenus = true)

# `loadForm` (dsl/formload) builds objects that are not `newT(parent: Container)`
# controls with `nfmMake(T, parent)`, found in the scope of the calling module.

proc nfmMake*(T: typedesc[Action], parent: ActionList): Action =
  newAction(parent)
