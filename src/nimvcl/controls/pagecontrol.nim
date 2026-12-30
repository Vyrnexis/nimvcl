## `PageControl` + `TabSheet` and `TabControl` (VCL TPageControl / TTabControl).
##
## Both draw the same tab strip (`TabBase`): tabs across the top, the selected
## one joined to the body below (`tabPosition = tpBottom` puts the strip under
## the body, tabs hanging down, like the message view of an IDE). `tabIndex` is the selected tab; changing it
## (click, keys or code) first asks `onChanging(sender, allowChange)` (set
## `allowChange = false` to veto), then fires `onChange`.
##
## Keyboard (the strip focused): Left/Right/Home/End select a tab, Ctrl+Tab /
## Ctrl+PageDown go to the next, Ctrl+Shift+Tab / Ctrl+PageUp to the previous
## (wrapping). A PageControl also registers a handler (id "pages") in the
## `UiRoot` key-handler chain when it is inserted into a form or host, so the
## Ctrl+Tab / Ctrl+PageUp/Down shortcuts work while focus is inside the active
## page, whatever the registration order of other handlers (menus, dialog keys).
##
## Disabled sheets and sheets with `tabVisible = false` (no tab shown, like VCL)
## cannot be selected by click, arrows, Home/End or Ctrl+Tab; code may still
## select a disabled sheet through `tabIndex`/`activePage`. Hiding the active
## sheet's tab moves the selection to the next selectable sheet.
##
## `showTabs = false` hides the strip (pages are then switched by code only:
## no click, arrow keys, Ctrl+Tab or Alt+letter, and the control takes no focus).
##
## Mnemonics: `&` in a sheet caption is underlined while Alt is held;
## Alt+letter selects that page (when the sheet is enabled).
##
## Closable tabs: `closeButtons = true` draws a small cross at the right end of
## every tab (highlighted under the pointer) and makes a middle click on a tab
## close it too. A click on the cross (or the middle click) calls
## `onTabClose(sender, index, allow)`; with `allow` left true the tab is then
## removed (a PageControl frees the sheet, a TabControl drops the tab), with
## `allow = false` nothing happens (or the handler removes the tab itself, for
## instance after asking to save). The tab is wider by the button, so a
## `sheetTabText` override needs no padding. `closeTab(i)` does the same from code.
##
## Overflow: when the tabs do not fit, two small arrow buttons appear at the
## right end of the strip and scroll it (selecting does not need them: the
## selected tab is always scrolled into view).
##
## PageControl: its children are the `TabSheet` pages, in tab order (child
## order). A sheet is an alClient Container; only the active one is visible
## (inactive sheets are hidden, so their controls are out of the tab order).
## The first sheet created becomes active. When the active page changes while
## focus was inside the old sheet, focus moves to the first focusable control of
## the new sheet (or to the strip when it has none). The active sheet is tracked
## by identity: removing or inserting other sheets keeps it active; removing the
## active sheet itself activates its neighbour and fires `onChange`. `activePage`,
## `activePageIndex` and `tabIndex` are the same selection.
##
## TabControl: only tabs (`tabs`, `tabIndex`); the body is a plain frame that
## children can be placed in, below the strip.

import ../core/[input, form]
import ./common, ./imagelist
export imagelist

type
  TabPosition* = enum
    tpTop, tpBottom          ## where the tab strip sits

  TabChangingEvent* = proc(sender: Control, allowChange: var bool)
  TabCloseEvent* = proc(sender: Control, index: int, allow: var bool)
  TabMovedEvent* = proc(sender: Control, fromIndex, toIndex: int)

  StripMetrics = object
    ## Widths of the tab strip, kept until the captions, visibility, font or
    ## measuring ability change (checked when the strip is used).
    texts: seq[string]
    shown: seq[bool]
    images: seq[int]
    marks: seq[bool]
    xs: seq[float32]            # xs[i]: left edge of tab i from StripLeft; xs[n]: end
    font: FontSpec
    imgW, imgH: float32
    measured: bool
    close: bool                 # the tabs were measured with a close button
    valid: bool

  TabBase* = ref object of Container
    fMetrics: StripMetrics
    fMetricsDirty: bool         # a tab was added, removed, renamed or hidden: re-measure
    fImages: ImageListRef
    fIndex: int
    fFirst: int                 # first tab shown (strip scroll position)
    fHotTab: int                # -1 none, tab index, or -2/-3 scroll arrows
    fHotClose: int              # tab whose close button is under the pointer, -1 none
    fCloseBtn: bool
    fAllowReorder: bool
    fDraggingTab: bool
    fDragStart, fDragIndex: int
    fDragOriginX: float32
    fFillBody: bool
    fHideTabs: bool             # no strip: pages are switched by code only
    fPos: TabPosition
    fEnsure: bool               # scroll the selected tab into view on next paint
    onChange*: NotifyEvent
    onChanging*: TabChangingEvent
    onTabClose*: TabCloseEvent   ## a close button or a middle click asked to close tab `index`
    onTabMoved*: TabMovedEvent   ## a tab was reordered by drag or Ctrl+Shift+PageUp/Down

  TabControl* = ref object of TabBase
    fTabs: seq[string]
    fTabImages: seq[int]
    fTabMarked: seq[bool]

  TabSheet* = ref object of Container
    fTabHidden: bool
    fImageIndex: int
    fMarked: bool

  PageControl* = ref object of TabBase
    fActive: TabSheet           # the active sheet (tracked by identity)
    fSyncing: bool

const
  TabPad = 14'f32
  MinTabW = 44'f32
  ArrowW = 20'f32
  StripLeft = 2'f32
  CloseBox = 16'f32           # width of the close button area of a tab
  IconGap = 4'f32
  MarkW = 10'f32              # width reserved for the modified/unread dot
  MarkRadius = 3'f32

# --------------------------------------------------------------- base API

method tabCount*(t: TabBase): int {.base.} = 0
method tabText*(t: TabBase, i: int): string {.base.} = ""
method tabChanged*(t: TabBase, oldIndex, newIndex: int) {.base.} =
  ## Called after the index changed (before `onChange`).
  discard
method removeTab*(t: TabBase, i: int) {.base.} =
  ## Removes tab `i` once `onTabClose` allowed it (`closeTab`).
  discard
method moveTab*(t: TabBase, fromIndex, toIndex: int) {.base.} =
  ## Moves tab `fromIndex` to `toIndex`, keeping the active tab active.
  discard
method tabPage*(t: TabBase, i: int): Control {.base.} =
  ## The page behind tab `i`; nil for tabs without one.
  result = nil
method tabEnabled*(t: TabBase, i: int): bool {.base.} = true
method tabVisible*(t: TabBase, i: int): bool {.base.} = true
  ## Whether tab `i` is shown in the strip.
method tabImageIndex*(t: TabBase, i: int): int {.base.} = -1
  ## Image index into `images` for tab `i`, or -1 for none.
method tabMarked*(t: TabBase, i: int): bool {.base.} = false
  ## Whether tab `i` shows the modified/unread dot.
method collectTabs*(t: TabBase, texts: var seq[string], shown: var seq[bool]) {.base.} =
  ## The caption and strip visibility of every tab, in one pass.
  for i in 0 ..< t.tabCount:
    texts.add t.tabText(i)
    shown.add t.tabVisible(i)

func images*(t: TabBase): ImageList = t.fImages.list
proc `images=`*(t: TabBase, v: ImageList) =
  t.fImages.attach(v, proc() =
    t.fMetricsDirty = true
    t.invalidate())
  t.fMetricsDirty = true
  t.invalidate()

method releaseResources*(t: TabBase) =
  t.images = nil
  procCall releaseResources(Container(t))

func tabIndex*(t: TabBase): int = t.fIndex

proc cancelTabReorder(t: TabBase)
proc resetTabReorder(t: TabBase)

func showTabs*(t: TabBase): bool = not t.fHideTabs
proc `showTabs=`*(t: TabBase, v: bool) =
  ## `false` hides the tab strip: the control is just a bordered page area and
  ## the user cannot switch pages (no click, arrows, Ctrl+Tab or Alt+letter);
  ## code still can (`tabIndex`, `activePage`, `cycle`). Default `true`.
  if v == not t.fHideTabs: return
  t.fHideTabs = not v
  if not v: t.cancelTabReorder()
  t.fMetricsDirty = true
  t.fFirst = 0
  t.fHotTab = -1
  t.needsLayout = true      # the padding (strip height) changed
  t.requestLayout()
  t.invalidate()

func allowTabReorder*(t: TabBase): bool = t.fAllowReorder
proc `allowTabReorder=`*(t: TabBase, v: bool) =
  if v == t.fAllowReorder: return
  t.fAllowReorder = v
  if not v: t.cancelTabReorder()

func closeButtons*(t: TabBase): bool = t.fCloseBtn
proc `closeButtons=`*(t: TabBase, v: bool) =
  ## Draws a close cross on every tab and lets a middle click close a tab
  ## (see the unit comment). Default `false`.
  if v == t.fCloseBtn: return
  t.fCloseBtn = v
  t.fMetricsDirty = true
  t.fHotClose = -1
  t.invalidate()

proc closeTab*(t: TabBase, i: int) =
  ## Asks `onTabClose(t, i, allow)` and removes the tab unless `allow` was set
  ## to false. Works with or without `closeButtons`. The handler may remove the
  ## tab itself.
  let n = t.tabCount
  if i < 0 or i >= n: return
  let page = t.tabPage(i)
  var allow = true
  if t.onTabClose != nil: t.onTabClose(t, i, allow)
  if not allow: return
  if page == nil:
    if t.tabCount >= n: t.removeTab(i)
  else:
    for k in 0 ..< t.tabCount:
      if t.tabPage(k) == page:
        t.removeTab(k)
        break

func tabPosition*(t: TabBase): TabPosition = t.fPos
proc `tabPosition=`*(t: TabBase, v: TabPosition) =
  ## `tpTop` (default) or `tpBottom`: the strip under the body, the selected
  ## tab joined to the body above it. Pages and children move to fit.
  if v == t.fPos: return
  t.fPos = v
  t.fHotTab = -1
  t.needsLayout = true      # the padding moved from the top to the bottom
  t.requestLayout()
  t.invalidate()

proc stripHeight*(t: TabBase): float32 =
  ## Height of the tab strip (derived from the theme, no window needed); 0
  ## when `showTabs` is false.
  if t.fHideTabs: 0'f32 else: t.theme.controlHeight

proc place(t: TabBase, r: RectF): RectF =
  ## A rectangle laid out for a strip along the top edge (y from the strip's
  ## top), in client coordinates: mirrored for `tpBottom`.
  if t.fPos == tpTop: r else: rectF(r.x, t.height - r.y - r.h, r.w, r.h)

proc refreshMetrics(t: TabBase, force = false) =
  ## Re-measures the strip when something it depends on changed. Paint
  ## (`force`) compares every tab text, so a text an override of `tabText`
  ## computes is always current; hit tests and the like reuse the cached prefix
  ## sums unless a tab was added, removed, renamed or hidden (`fMetricsDirty`)
  ## or the font changed.
  let f = t.font
  let measured = t.canMeasure
  let m = addr t.fMetrics
  let close = t.fCloseBtn
  let imgW = if t.fImages.list != nil: t.fImages.list.width else: 0'f32
  let imgH = if t.fImages.list != nil: t.fImages.list.height else: 0'f32
  if not force and not t.fMetricsDirty and m.valid and m.measured == measured and
     m.font == f and m.close == close and m.imgW == imgW and m.imgH == imgH: return
  var texts: seq[string]
  var shown: seq[bool]
  t.collectTabs(texts, shown)
  var imgs: seq[int] = @[]
  var marks: seq[bool] = @[]
  imgs.setLen(texts.len)
  marks.setLen(texts.len)
  for i in 0 ..< texts.len:
    imgs[i] = t.tabImageIndex(i)
    marks[i] = t.tabMarked(i)
  t.fMetricsDirty = false
  if m.valid and m.measured == measured and m.font == f and m.texts == texts and
     m.shown == shown and m.images == imgs and m.marks == marks and
     m.close == close and m.imgW == imgW and m.imgH == imgH: return
  m.xs.setLen(texts.len + 1)
  m.xs[0] = 0
  for i in 0 ..< texts.len:
    let extraImg = if imgW > 0 and imgs[i] >= 0: imgW + IconGap else: 0'f32
    let extraMark = if marks[i]: MarkW else: 0'f32
    let w = if shown[i]: max(t.textWidth(displayText(texts[i]), f) + 2 * TabPad +
                             extraImg + extraMark +
                             (if close: CloseBox else: 0'f32), MinTabW)
            else: 0'f32
    m.xs[i + 1] = m.xs[i] + w
  m.texts = texts
  m.shown = shown
  m.images = imgs
  m.marks = marks
  m.font = f
  m.imgW = imgW
  m.imgH = imgH
  m.measured = measured
  m.close = close
  m.valid = true

func tabWidth(t: TabBase, i: int): float32 =
  if i < 0 or i >= t.fMetrics.xs.len - 1: 0'f32
  else: t.fMetrics.xs[i + 1] - t.fMetrics.xs[i]

func stripTabs(t: TabBase): int = max(t.fMetrics.xs.len - 1, 0)

func isOverflowing(t: TabBase): bool =
  t.fMetrics.xs.len > 0 and StripLeft + t.fMetrics.xs[t.fMetrics.xs.high] > t.width - 2

proc overflowing*(t: TabBase): bool =
  t.refreshMetrics()
  t.isOverflowing

func stripRight(t: TabBase): float32 =
  ## Right edge available to tabs.
  t.width - 2 - (if t.isOverflowing: 2 * ArrowW else: 0'f32)

proc rectOf(t: TabBase, i: int): RectF =
  if i < t.fFirst or i >= t.stripTabs: return rectF(0, 0, 0, 0)
  let w = t.tabWidth(i)
  if w <= 0: return rectF(0, 0, 0, 0)
  let x = StripLeft + t.fMetrics.xs[i] - t.fMetrics.xs[min(t.fFirst, t.stripTabs)]
  let h = t.stripHeight
  if i == t.fIndex: rectF(x, 1, w, h - 1)
  else: rectF(x, 3, w, h - 3)

proc normalizeFirst(t: TabBase) =
  ## The strip is only scrolled while the tabs overflow.
  if t.fFirst != 0 and not t.isOverflowing: t.fFirst = 0

proc tabRect*(t: TabBase, i: int): RectF =
  ## Tab `i` in client coordinates; empty when scrolled out to the left or
  ## hidden.
  t.refreshMetrics()
  t.normalizeFirst()
  t.place(t.rectOf(i))

proc tabsRight(t: TabBase): float32 =
  ## Right edge of the last tab as currently scrolled.
  StripLeft + t.fMetrics.xs[^1] - t.fMetrics.xs[min(t.fFirst, t.stripTabs)]

proc arrowRect(t: TabBase, left: bool): RectF =
  let h = t.stripHeight
  let x = t.width - 2 * ArrowW - 2 + (if left: 0'f32 else: ArrowW)
  rectF(x, 3, ArrowW, h - 5)

proc closeRect(t: TabBase, i: int): RectF =
  ## The close button of tab `i` in client coordinates (empty without
  ## `closeButtons` or when the tab is not shown).
  let r = t.rectOf(i)
  if not t.fCloseBtn or r.w <= 0: return rectF(0, 0, 0, 0)
  let side = CloseBox - 2
  t.place(rectF(r.x + r.w - CloseBox - 3, r.y + (r.h - side) / 2 + 1, side, side))

proc tabAt*(t: TabBase, x, y: float32): int =
  ## Tab under the point, -1 none, -2 / -3 the left / right scroll arrow.
  let y = if t.fPos == tpTop: y else: t.height - y    # strip-local, from its outer edge
  if y < 0 or y >= t.stripHeight: return -1
  t.refreshMetrics()
  t.normalizeFirst()
  if t.isOverflowing:
    if t.arrowRect(true).contains(pointF(x, y)): return -2
    if t.arrowRect(false).contains(pointF(x, y)): return -3
  if x >= t.stripRight: return -1
  # the first tab whose right edge lies beyond x (binary search on the prefix sums)
  let xs = t.fMetrics.xs
  let target = x - StripLeft + xs[min(t.fFirst, t.stripTabs)]
  var lo = t.fFirst
  var hi = t.stripTabs
  while lo < hi:
    let mid = (lo + hi) div 2
    if xs[mid + 1] > target: hi = mid else: lo = mid + 1
  if lo < t.stripTabs and x >= StripLeft and t.tabWidth(lo) > 0: lo else: -1

proc closeAt(t: TabBase, i: int, x, y: float32): bool =
  ## The point is on the close button of tab `i`.
  i >= 0 and t.fCloseBtn and x < t.stripRight and t.closeRect(i).contains(pointF(x, y))

proc ensureVisible(t: TabBase, i: int) =
  t.refreshMetrics()
  if i < 0 or i >= t.stripTabs or t.tabWidth(i) <= 0: return
  if not t.isOverflowing:
    t.fFirst = 0
    return
  if i < t.fFirst: t.fFirst = i
  while t.fFirst < i and t.rectOf(i).right > t.stripRight:
    inc t.fFirst

proc `tabIndex=`*(t: TabBase, v: int) =
  ## Selects a tab (asks `onChanging`, then fires `onChange`).
  if v == t.fIndex or v < 0 or v >= t.tabCount: return
  var allow = true
  if t.onChanging != nil: t.onChanging(t, allow)
  if not allow: return
  let old = t.fIndex
  t.fIndex = v
  t.tabChanged(old, v)
  t.ensureVisible(v)
  t.fEnsure = true          # the width may still be a stale default: redo at paint
  t.invalidate()
  if t.onChange != nil: t.onChange(t)

proc selectable(t: TabBase, i: int): bool =
  i >= 0 and i < t.tabCount and t.tabVisible(i) and t.tabEnabled(i)

proc nextSelectable(t: TabBase, start, dir: int): int =
  ## First selectable tab from `start` (exclusive) going `dir`; -1 none.
  var i = start + dir
  while i >= 0 and i < t.tabCount:
    if t.selectable(i): return i
    i += dir
  -1

proc cycle*(t: TabBase, dir: int) =
  ## Next / previous selectable tab, wrapping.
  let n = t.tabCount
  if n < 2: return
  for k in 1 ..< n:
    let i = ((t.fIndex + dir * k) mod n + n) mod n
    if t.selectable(i):
      t.tabIndex = i
      return

proc firstVisibleTab*(t: TabBase): int =
  t.refreshMetrics()
  t.normalizeFirst()
  t.fFirst

# ---------------------------------------------------------- base behaviour

method canFocus*(t: TabBase): bool = t.isVisible and t.isEnabled and not t.fHideTabs

proc resetTabReorder(t: TabBase) =
  t.fDragStart = -1
  t.fDragIndex = -1
  t.fDraggingTab = false

proc cancelTabReorder(t: TabBase) =
  if t.fDragStart < 0: return
  let startIdx = t.fDragStart
  let curIdx = t.fDragIndex
  t.resetTabReorder()
  if curIdx != startIdx and curIdx < t.tabCount and startIdx < t.tabCount:
    t.moveTab(curIdx, startIdx)
    t.ensureVisible(startIdx)
  t.invalidate()

proc finishTabReorder(t: TabBase) =
  if t.fDragStart < 0: return
  let fromIdx = t.fDragStart
  let toIdx = t.fDragIndex
  let wasDrag = t.fDraggingTab
  t.resetTabReorder()
  if wasDrag and fromIdx != toIdx and fromIdx < t.tabCount and toIdx < t.tabCount and
     t.onTabMoved != nil:
    t.onTabMoved(t, fromIdx, toIdx)

proc reorderTargetAt(t: TabBase, x: float32): int =
  t.refreshMetrics()
  t.normalizeFirst()
  let n = t.stripTabs
  if n == 0: return -1
  if x < StripLeft:
    for i in t.fFirst ..< n:
      if t.tabWidth(i) > 0: return i
    return -1
  let right = t.stripRight
  if x >= right:
    for i in countdown(n - 1, t.fFirst):
      if t.tabWidth(i) > 0: return i
    return -1
  let xs = t.fMetrics.xs
  let target = x - StripLeft + xs[min(t.fFirst, n)]
  var lo = t.fFirst
  var hi = n
  while lo < hi:
    let mid = (lo + hi) div 2
    if xs[mid + 1] > target: hi = mid else: lo = mid + 1
  if lo < n and t.tabWidth(lo) > 0: lo else: -1

proc canSwapTab(t: TabBase, cur, dst: int, x: float32): bool =
  ## True when moving `cur` to `dst` puts the dragged tab under (or beyond) the
  ## pointer, so unequal-width tabs cannot flip-flop across consecutive pixels.
  if dst == cur or dst < 0 or not t.tabVisible(dst): return false
  if x < StripLeft: return dst < cur
  if x >= t.stripRight: return dst > cur
  let n = t.stripTabs
  let xs = t.fMetrics.xs
  let target = x - StripLeft + xs[min(t.fFirst, n)]
  let wCur = t.tabWidth(cur)
  if dst > cur:
    target >= xs[dst + 1] - wCur
  else:
    target < xs[dst] + wCur

method doMouseDown*(t: TabBase, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbMiddle and t.fCloseBtn:
    let i = t.tabAt(x, y)
    if i >= 0:
      t.resetTabReorder()
      procCall doMouseDown(Control(t), button, shift, x, y)
      t.closeTab(i)
      return
  if button == mbLeft:
    let i = t.tabAt(x, y)
    if t.closeAt(i, x, y):
      t.resetTabReorder()
      procCall doMouseDown(Control(t), button, shift, x, y)
      t.closeTab(i)
      return
    if i >= 0:
      if t.selectable(i): t.tabIndex = i
      if i < t.tabCount and t.fAllowReorder and t.isEnabled and not t.fHideTabs and
         t.tabVisible(i):
        t.fDragStart = i
        t.fDragIndex = i
        t.fDragOriginX = x
        t.fDraggingTab = false
    elif i == -2 and t.fFirst > 0:
      dec t.fFirst
      t.invalidate()
    elif i == -3 and t.fFirst < t.stripTabs - 1 and t.tabsRight > t.stripRight:
      inc t.fFirst
      t.invalidate()
  procCall doMouseDown(Control(t), button, shift, x, y)

method doMouseMove*(t: TabBase, shift: ShiftState, x, y: float32) =
  if t.fDragStart >= 0:
    if ssLeft notin shift:
      t.finishTabReorder()
    else:
      if not t.fDraggingTab and abs(x - t.fDragOriginX) >= 5'f32:
        t.fDraggingTab = true
      if t.fDraggingTab:
        t.refreshMetrics()
        t.normalizeFirst()
        if t.isOverflowing:
          if x < StripLeft + 18 and t.fFirst > 0:
            dec t.fFirst
            t.invalidate()
          elif x > t.stripRight - 18 and t.fFirst < t.stripTabs - 1 and
               t.tabsRight > t.stripRight:
            inc t.fFirst
            t.invalidate()
        let dst = t.reorderTargetAt(x)
        if t.canSwapTab(t.fDragIndex, dst, x):
          t.moveTab(t.fDragIndex, dst)
          t.fDragIndex = dst
          t.ensureVisible(dst)
          t.invalidate()
      procCall doMouseMove(Control(t), shift, x, y)
      return
  let h = t.tabAt(x, y)
  let hc = if t.closeAt(h, x, y): h else: -1
  if h != t.fHotTab or hc != t.fHotClose:
    t.fHotTab = h
    t.fHotClose = hc
    t.invalidate()
  procCall doMouseMove(Control(t), shift, x, y)

method doMouseUp*(t: TabBase, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft and t.fDragStart >= 0:
    t.finishTabReorder()
  procCall doMouseUp(Control(t), button, shift, x, y)

method captureLost*(t: TabBase) =
  t.cancelTabReorder()
  procCall captureLost(Control(t))

method doMouseLeave*(t: TabBase) =
  t.fHotTab = -1
  t.fHotClose = -1
  t.invalidate()
  procCall doMouseLeave(Control(t))

proc nextVisibleTab(t: TabBase, start, dir: int): int =
  var i = start + dir
  while i >= 0 and i < t.tabCount:
    if t.tabVisible(i): return i
    i += dir
  -1

proc handleTabKey(t: TabBase, key: var Key, shift: ShiftState): bool =
  ## Shortcuts shared by the focused strip and the form-level hook.
  if t.fHideTabs or ssAlt in shift or ssSuper in shift: return false
  if ssCtrl in shift:
    if key == keyTab: t.cycle(if ssShift in shift: -1 else: 1)
    elif key == keyPageDown and ssShift notin shift: t.cycle(1)
    elif key == keyPageUp and ssShift notin shift: t.cycle(-1)
    elif t.fAllowReorder and ssShift in shift and (key == keyPageUp or key == keyPageDown):
      let cur = t.fIndex
      let dir = if key == keyPageDown: 1 else: -1
      let dst = t.nextVisibleTab(cur, dir)
      if cur >= 0 and dst >= 0 and dst != cur:
        t.moveTab(cur, dst)
        t.ensureVisible(dst)
        t.invalidate()
        if t.onTabMoved != nil: t.onTabMoved(t, cur, dst)
    else: return false
    key = Key(0)
    return true
  false

method activateMnemonic*(t: TabBase, ch: Rune): bool =
  ## Alt+letter selects the tab whose caption has that mnemonic.
  if t.fHideTabs: return false
  for i in 0 ..< t.tabCount:
    if t.selectable(i) and mnemonicOf(t.tabText(i)) == ch:
      t.tabIndex = i
      return true

method doKeyDown*(t: TabBase, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(t), key, shift)
  if key == Key(0): return
  if key == keyEscape and t.fDragStart >= 0:
    t.cancelTabReorder()
    key = Key(0)
    return
  if t.handleTabKey(key, shift): return
  if t.fHideTabs: return
  if shift * {ssCtrl, ssAlt, ssSuper} != {}: return
  var handled = true
  template go(i: int) =
    let target = i
    if target >= 0: t.tabIndex = target
  if key == keyLeft: go t.nextSelectable(t.fIndex, -1)
  elif key == keyRight: go t.nextSelectable(t.fIndex, 1)
  elif key == keyHome: go t.nextSelectable(-1, 1)
  elif key == keyEnd: go t.nextSelectable(t.tabCount, -1)
  else: handled = false
  if handled: key = Key(0)

method doMouseWheel*(t: TabBase, shift: ShiftState, dx, dy: float32,
                     handled: var bool) =
  ## Over the strip, the wheel scrolls tabs that do not fit.
  procCall doMouseWheel(Control(t), shift, dx, dy, handled)
  if handled or t.fHotTab == -1 or t.fHideTabs: return
  t.refreshMetrics()
  t.normalizeFirst()
  if not t.isOverflowing: return
  let d = if dy != 0: dy else: dx
  if d > 0 and t.fFirst > 0: dec t.fFirst
  elif d < 0 and t.fFirst < t.stripTabs - 1 and t.tabsRight > t.stripRight: inc t.fFirst
  else: return
  t.invalidate()
  handled = true

method inheritedColor*(t: TabBase): Color =
  if t.fFillBody: t.theme.surface else: procCall inheritedColor(Control(t))

proc drawTabClose(t: TabBase, c: Canvas, i: int, bg, ink: Color) =
  let r = t.closeRect(i)
  if r.w <= 0: return
  let th = t.theme
  if t.fHotClose == i and t.isEnabled:
    c.fillRoundRect(r, th.radius, t.rowHover(th, bg))
  let cx = r.x + r.w / 2
  let cy = r.y + r.h / 2
  let col = if t.isEnabled: ink else: th.textDisabled
  c.line(cx - 3, cy - 3, cx + 3, cy + 3, col, 1.3)
  c.line(cx - 3, cy + 3, cx + 3, cy - 3, col, 1.3)

proc drawTabContent(t: TabBase, c: Canvas, i: int, r: RectF, ink: Color,
                    en: bool, textDrop: float32) =
  let th = t.theme
  let availW = r.w - (if t.fCloseBtn: CloseBox else: 0'f32)
  let imgIdx = if i in 0 ..< t.fMetrics.images.len: t.fMetrics.images[i] else: -1
  let hasImg = t.fImages.list != nil and imgIdx >= 0 and t.fMetrics.imgW > 0
  let hasMark = i in 0 ..< t.fMetrics.marks.len and t.fMetrics.marks[i]
  var textLeft = r.x + 4
  if hasImg:
    let ix = r.x + 8
    let iy = r.y + floor((r.h - t.fMetrics.imgH) / 2)
    let dst = t.place(rectF(ix, iy, t.fMetrics.imgW, t.fMetrics.imgH))
    t.fImages.list.draw(c, imgIdx, dst.x, dst.y, en)
    textLeft = ix + t.fMetrics.imgW + IconGap
  var textRight = r.x + availW - 4
  if hasMark:
    let mx = r.x + availW - MarkW / 2 - 2
    let my = r.y + r.h / 2
    let dot = t.place(rectF(mx - MarkRadius, my - MarkRadius,
                            MarkRadius * 2, MarkRadius * 2))
    c.fillEllipse(dot, if en: th.accent else: th.textDisabled)
    textRight = r.x + availW - MarkW - 2
  let tr = t.place(rectF(textLeft, r.y, max(textRight - textLeft, 0), r.h - textDrop))
  c.drawMnemonic(t.fMetrics.texts[i], t.font, tr, ink, t.altHeld, taCenter, vaCenter)

method paint*(t: TabBase, c: Canvas) =
  let th = t.theme
  let en = t.isEnabled
  let h = t.stripHeight
  let w = t.width
  t.refreshMetrics()
  t.normalizeFirst()
  if t.fEnsure:
    t.fEnsure = false
    t.ensureVisible(t.fIndex)
  # body
  let bodyH = max(t.height - max(h - 1, 0), 0)
  let body = rectF(0, if t.fPos == tpTop: max(h - 1, 0) else: 0, w, bodyH)
  let own = t.ownColor
  let bodyBg = if own: t.color elif t.fFillBody: th.surface else: th.window
  let tabBg = if own: t.headerFill(th, bodyBg) else: th.surfaceAlt
  if own or t.fFillBody: c.fillRoundRect(body, th.radius, bodyBg)
  c.strokeRoundRect(body, th.radius, th.border, th.borderWidth)
  if t.fHideTabs:
    procCall paint(Control(t), c)
    return
  let right = t.stripRight
  c.pushClip(t.place(rectF(0, 0, right + 2, h)))
  var selR = rectF(0, 0, 0, 0)
  for i in t.fFirst ..< t.stripTabs:
    let r = t.rectOf(i)
    if r.x > right: break
    if r.w <= 0: continue
    if i == t.fIndex:
      selR = r
      continue
    c.pushClip(t.place(rectF(r.x - 1, 0, r.w + 2, h)))
    let tabEn = en and t.tabEnabled(i)
    let fill = if t.fHotTab == i and tabEn: t.rowHover(th, tabBg) else: tabBg
    c.fillRoundRect(t.place(rectF(r.x, r.y, r.w, r.h + 6)), th.radius, fill)
    c.strokeRoundRect(t.place(rectF(r.x, r.y, r.w, r.h + 6)), th.radius, th.border, 1)
    c.popClip()
    let ink = if t.hasFontColor: t.ink(th, fill, tabEn)
              elif tabEn: legible(th.textMuted, fill) else: th.textDisabled
    t.drawTabContent(c, i, r, ink, tabEn, 1)
    c.pushClip(t.place(rectF(r.x - 1, 0, r.w + 2, h)))
    t.drawTabClose(c, i, fill, ink)
    c.popClip()
  if selR.w > 0:
    c.pushClip(t.place(rectF(selR.x - 1, 0, selR.w + 2, h)))
    let full = t.place(rectF(selR.x, selR.y, selR.w, selR.h + 6))
    c.fillRoundRect(full, th.radius, bodyBg)
    c.strokeRoundRect(full, th.radius, th.borderStrong, 1)
    c.popClip()
    let selEn = en and t.tabEnabled(t.fIndex)
    let selInk = t.ink(th, bodyBg, selEn)
    t.drawTabContent(c, t.fIndex, selR, selInk, selEn, 0)
    t.drawTabClose(c, t.fIndex, bodyBg, selInk)
    if t.focused:
      drawFocusRing(c, t.place(rectF(selR.x, selR.y, selR.w, selR.h)), th)
  c.popClip()
  if t.isOverflowing:
    for left in [true, false]:
      let r = t.place(t.arrowRect(left))
      let canGo =
        if left: t.fFirst > 0
        else: t.fFirst < t.stripTabs - 1 and t.tabsRight > right
      let hot = t.fHotTab == (if left: -2 else: -3) and canGo and en
      c.fillRoundRect(r, th.radius, if hot: t.rowHover(th, bodyBg) else: (if own: bodyBg else: th.surface))
      c.strokeRoundRect(r, th.radius, th.border, 1)
      c.drawArrow(pointF(r.x + r.w / 2, r.y + r.h / 2), 3.5,
                  if left: adLeft else: adRight,
                  if canGo and en: t.ink(th, bodyBg) else: th.textDisabled)
  procCall paint(Control(t), c)

method padding*(t: TabBase): Spacing =
  if t.fPos == tpTop: spacing(1, max(t.stripHeight, 1), 1, 1)
  else: spacing(1, 1, 1, max(t.stripHeight, 1))

proc initTabBase(t: TabBase, owner: Component) =
  t.initContainer(owner)
  t.fIndex = -1
  t.fHotTab = -1
  t.fHotClose = -1
  t.fDragStart = -1
  t.fDragIndex = -1
  t.tabStop = true
  t.setBounds(0, 0, 289, 193)

# -------------------------------------------------------------- TabControl

method tabCount*(t: TabControl): int = t.fTabs.len
method tabText*(t: TabControl, i: int): string = t.fTabs[i]
method tabImageIndex*(t: TabControl, i: int): int =
  if i in 0 ..< t.fTabImages.len: t.fTabImages[i] else: -1
method tabMarked*(t: TabControl, i: int): bool =
  if i in 0 ..< t.fTabMarked.len: t.fTabMarked[i] else: false

func tabImage*(t: TabControl, i: int): int =
  if i in 0 ..< t.fTabImages.len: t.fTabImages[i] else: -1

proc setTabImage*(t: TabControl, i: int, imageIndex: int) =
  if i notin 0 ..< t.fTabs.len: return
  if t.fTabImages.len < t.fTabs.len:
    let old = t.fTabImages.len
    t.fTabImages.setLen(t.fTabs.len)
    for k in old ..< t.fTabs.len: t.fTabImages[k] = -1
  if t.fTabImages[i] == imageIndex: return
  t.fTabImages[i] = imageIndex
  t.fMetricsDirty = true
  t.invalidate()

func isTabMarked*(t: TabControl, i: int): bool =
  if i in 0 ..< t.fTabMarked.len: t.fTabMarked[i] else: false

proc setTabMarked*(t: TabControl, i: int, v: bool) =
  if i notin 0 ..< t.fTabs.len: return
  if t.fTabMarked.len < t.fTabs.len:
    t.fTabMarked.setLen(t.fTabs.len)
  if t.fTabMarked[i] == v: return
  t.fTabMarked[i] = v
  t.fMetricsDirty = true
  t.invalidate()

func tabs*(t: TabControl): seq[string] = t.fTabs
proc `tabs=`*(t: TabControl, v: seq[string]) =
  t.resetTabReorder()
  t.fTabs = v
  let oldImgs = t.fTabImages.len
  t.fTabImages.setLen(v.len)
  for k in oldImgs ..< v.len: t.fTabImages[k] = -1
  t.fTabMarked.setLen(v.len)
  t.fMetricsDirty = true
  if t.fIndex >= v.len: t.fIndex = v.high
  if t.fIndex < 0 and v.len > 0: t.fIndex = 0
  t.fFirst = 0
  t.invalidate()

method removeTab*(t: TabControl, i: int) =
  if i < 0 or i >= t.fTabs.len: return
  t.resetTabReorder()
  t.fTabs.delete i
  if i < t.fTabImages.len: t.fTabImages.delete i
  if i < t.fTabMarked.len: t.fTabMarked.delete i
  t.fMetricsDirty = true
  let old = t.fIndex
  if i < t.fIndex: dec t.fIndex
  if t.fIndex >= t.fTabs.len: t.fIndex = t.fTabs.high
  t.fFirst = min(t.fFirst, max(t.fTabs.high, 0))
  t.invalidate()
  if i == old and t.fIndex >= 0 and t.onChange != nil: t.onChange(t)

proc addTab*(t: TabControl, caption: string, imageIndex = -1): int {.discardable.} =
  t.fTabs.add caption
  t.fTabImages.add imageIndex
  t.fTabMarked.add false
  t.fMetricsDirty = true
  if t.fIndex < 0: t.fIndex = 0
  t.invalidate()
  t.fTabs.high

method moveTab*(t: TabControl, fromIndex, toIndex: int) =
  if fromIndex notin 0 ..< t.fTabs.len or toIndex notin 0 ..< t.fTabs.len: return
  if fromIndex == toIndex: return
  let cap = t.fTabs[fromIndex]
  let img = if fromIndex < t.fTabImages.len: t.fTabImages[fromIndex] else: -1
  let mrk = if fromIndex < t.fTabMarked.len: t.fTabMarked[fromIndex] else: false
  t.fTabs.delete(fromIndex)
  t.fTabs.insert(cap, toIndex)
  if t.fTabImages.len > fromIndex:
    t.fTabImages.delete(fromIndex)
    t.fTabImages.insert(img, min(toIndex, t.fTabImages.len))
  if t.fTabMarked.len > fromIndex:
    t.fTabMarked.delete(fromIndex)
    t.fTabMarked.insert(mrk, min(toIndex, t.fTabMarked.len))
  if t.fIndex == fromIndex: t.fIndex = toIndex
  elif fromIndex < t.fIndex and toIndex >= t.fIndex: dec t.fIndex
  elif fromIndex > t.fIndex and toIndex <= t.fIndex: inc t.fIndex
  t.fMetricsDirty = true
  t.invalidate()

proc initTabControl*(t: TabControl, owner: Component = nil) =
  t.initTabBase(owner)

proc newTabControl*(parent: Container = nil, tabs: seq[string] = @[],
                    left = 0'f32, top = 0'f32, width = -1'f32,
                    height = -1'f32): TabControl {.discardable.} =
  new result
  result.initTabControl(parent)
  result.tabs = tabs
  result.placeControl(parent, left, top, width, height)

# ---------------------------------------------------------------- TabSheet

method inheritedColor*(s: TabSheet): Color =
  if s.parent != nil: s.parent.color else: s.theme.surface

method paint*(s: TabSheet, c: Canvas) =
  if s.ownColor: c.fillRect(s.clientRect, s.color)
  procCall paint(Control(s), c)

proc `caption=`*(s: TabSheet, v: string) =
  ## Sets the tab text (and repaints the strip of the owning PageControl).
  `caption=`(Control(s), v)
  if s.parent != nil:
    if s.parent of PageControl: PageControl(s.parent).fMetricsDirty = true
    s.parent.invalidate()

func caption*(s: TabSheet): string = Control(s).caption

func tabVisible*(s: TabSheet): bool = not s.fTabHidden
func imageIndex*(s: TabSheet): int = s.fImageIndex
func marked*(s: TabSheet): bool = s.fMarked

proc `imageIndex=`*(s: TabSheet, v: int) =
  if s.fImageIndex == v: return
  s.fImageIndex = v
  if s.parent != nil:
    if s.parent of PageControl: PageControl(s.parent).fMetricsDirty = true
    s.parent.invalidate()

proc `marked=`*(s: TabSheet, v: bool) =
  if s.fMarked == v: return
  s.fMarked = v
  if s.parent != nil:
    if s.parent of PageControl: PageControl(s.parent).fMetricsDirty = true
    s.parent.invalidate()

proc initTabSheet*(s: TabSheet, owner: Component = nil) =
  s.initContainer(owner)
  s.fImageIndex = -1
  s.setBounds(0, 0, 200, 100)
  s.designSet = false      # sized by the page control: its first layout is the design
  s.align = alClient

# -------------------------------------------------------------- PageControl

proc sheets*(p: PageControl): seq[TabSheet] =
  result = @[]
  for c in p.children:
    if c of TabSheet: result.add TabSheet(c)

method tabCount*(p: PageControl): int =
  for c in p.children:
    if c of TabSheet: inc result

proc sheetAt(p: PageControl, i: int): TabSheet =
  ## The `i`-th sheet (no allocation); nil when out of range.
  if i < 0: return nil
  var k = 0
  for c in p.children:
    if c of TabSheet:
      if k == i: return TabSheet(c)
      inc k

proc sheetIndex(p: PageControl, s: TabSheet): int =
  result = -1
  if s == nil: return
  var k = 0
  for c in p.children:
    if c of TabSheet:
      if c == Control(s): return k
      inc k

method sheetTabText*(p: PageControl, s: TabSheet): string {.base.} =
  ## The text shown on the tab of `s`: its caption. Override this, not
  ## `tabText`, to change what a PageControl's tabs show: the strip measures
  ## and draws every tab through it. An override builds on `s.caption`
  ## (`procCall` of a base method re-dispatches).
  s.caption

method tabText*(p: PageControl, i: int): string =
  let s = p.sheetAt(i)
  if s == nil: "" else: p.sheetTabText(s)

method removeTab*(p: PageControl, i: int) =
  let s = p.sheetAt(i)
  if s != nil: s.free()

method moveTab*(p: PageControl, fromIndex, toIndex: int) =
  let src = p.sheetAt(fromIndex)
  let dst = p.sheetAt(toIndex)
  if src == nil or dst == nil or src == dst: return
  let dstChildIdx = p.children.find(Control(dst))
  if dstChildIdx < 0: return
  p.moveChildTo(Control(src), dstChildIdx)
  p.fMetricsDirty = true
  if p.fActive != nil:
    p.fIndex = p.sheetIndex(p.fActive)
  p.invalidate()

method tabPage*(p: PageControl, i: int): Control = p.sheetAt(i)

method tabEnabled*(p: PageControl, i: int): bool =
  let s = p.sheetAt(i)
  s != nil and s.enabled

method tabVisible*(p: PageControl, i: int): bool =
  let s = p.sheetAt(i)
  s != nil and s.tabVisible

method tabImageIndex*(p: PageControl, i: int): int =
  let s = p.sheetAt(i)
  if s == nil: -1 else: s.fImageIndex

method tabMarked*(p: PageControl, i: int): bool =
  let s = p.sheetAt(i)
  s != nil and s.fMarked

method collectTabs*(p: PageControl, texts: var seq[string], shown: var seq[bool]) =
  for c in p.children:
    if c of TabSheet:
      texts.add p.sheetTabText(TabSheet(c))
      shown.add TabSheet(c).tabVisible

proc showActive(p: PageControl) =
  var k = 0
  for c in p.children:
    if c of TabSheet:
      let want = k == p.fIndex
      if c.visible != want: c.visible = want
      inc k

proc syncPages(p: PageControl) =
  ## Keeps the index on the active sheet (tracked by identity) and shows only
  ## that sheet. When the active sheet itself is gone its neighbour becomes
  ## active and `onChange` fires.
  if p.fSyncing: return
  p.resetTabReorder()
  p.fSyncing = true
  var lost = false
  try:
    let n = p.tabCount
    if n == 0:
      lost = p.fActive != nil
      p.fIndex = -1
      p.fActive = nil
    else:
      let at = p.sheetIndex(p.fActive)
      if at >= 0: p.fIndex = at
      else:
        lost = p.fActive != nil
        var nextIdx = clamp(p.fIndex, 0, n - 1)
        if not p.selectable(nextIdx):
          var cand = p.nextSelectable(nextIdx, 1)
          if cand < 0: cand = p.nextSelectable(nextIdx, -1)
          if cand >= 0: nextIdx = cand
        p.fIndex = nextIdx
        p.fActive = p.sheetAt(p.fIndex)
    p.showActive()
  finally:
    p.fSyncing = false
  if lost:
    p.fEnsure = true
    p.invalidate()
    p.tabChanged(-1, p.fIndex)
    if p.onChange != nil: p.onChange(p)

func activePageIndex*(p: PageControl): int = p.fIndex
proc `activePageIndex=`*(p: PageControl, v: int) = p.tabIndex = v

proc activePage*(p: PageControl): TabSheet =
  p.sheetAt(p.fIndex)
proc `activePage=`*(p: PageControl, s: TabSheet) =
  let i = p.sheetIndex(s)
  if i >= 0: p.tabIndex = i

method revealChild*(p: PageControl, child: Control, show: bool): bool =
  if not (child of TabSheet): return procCall revealChild(Container(p), child, show)
  let s = TabSheet(child)
  if s == p.activePage: return s.visible
  result = p.showTabs and s.tabVisible and s.isEnabled
  if result and show: p.activePage = s

proc pageCount*(p: PageControl): int = p.tabCount

method tabChanged*(p: PageControl, oldIndex, newIndex: int) =
  var hadFocus = false
  let h = p.host
  var ui: UiRoot
  if h of UiRoot:
    ui = UiRoot(h)
    let f = ui.focusedControl
    let os = p.sheetAt(oldIndex)
    hadFocus = f != nil and os != nil and
               (f == Control(os) or os.isAncestorOf(f))
  p.fActive = p.sheetAt(newIndex)
  p.syncPages()
  if hadFocus:
    let ns = p.sheetAt(newIndex)
    if ns != nil:
      let stops = tabStops(ns)
      if stops.len > 0: ui.focusControl(stops[0])
      else: ui.focusControl(p)

proc `tabVisible=`*(s: TabSheet, v: bool) =
  ## Shows / hides the sheet's tab (the sheet itself stays a page; hiding the
  ## active sheet's tab selects the next selectable sheet).
  if v == not s.fTabHidden: return
  s.fTabHidden = not v
  if s.parent != nil:
    s.parent.invalidate()
    if s.parent of PageControl:
      let p = PageControl(s.parent)
      p.fMetricsDirty = true
      if not v:
        p.resetTabReorder()
        if p.fActive == s:
          var n = p.nextSelectable(p.fIndex, 1)
          if n < 0: n = p.nextSelectable(p.fIndex, -1)
          if n >= 0: p.tabIndex = n

proc pageKey(ui: UiRoot, key: var Key, shift: ShiftState) =
  var c = ui.focusedControl
  while c != nil and not (c of PageControl): c = Control(c.parent)
  if c != nil: discard PageControl(c).handleTabKey(key, shift)

proc ensureHook(p: PageControl) =
  ## Registers the shared "pages" handler in the key-handler chain of the
  ## form/host the page control is in (once per UiRoot).
  let h = p.host
  if not (h of UiRoot): return
  let ui = UiRoot(h)
  if ui.hasKeyHandler("pages"): return
  ui.addKeyHandler("pages", proc(key: var Key, shift: ShiftState) =
    pageKey(ui, key, shift))

method childBoundsChanged*(p: PageControl, child: Control) =
  procCall childBoundsChanged(Container(p), child)
  if child of TabSheet:
    p.fMetricsDirty = true
    p.syncPages()   # a sheet was added / removed
    p.fEnsure = true    # the strip scroll may now be past the last tab
    p.invalidate()

method visibilityChanged*(p: PageControl) =
  p.ensureHook()                    # fires when inserted into a form/host tree

method paint*(p: PageControl, c: Canvas) =
  p.ensureHook()
  procCall paint(TabBase(p), c)

proc initPageControl*(p: PageControl, owner: Component = nil) =
  p.initTabBase(owner)
  p.fFillBody = true

proc newPageControl*(parent: Container = nil, left = 0'f32, top = 0'f32,
                     width = -1'f32, height = -1'f32): PageControl {.discardable.} =
  new result
  result.initPageControl(parent)
  result.placeControl(parent, left, top, width, height)

proc newTabSheet*(pc: PageControl, caption = ""): TabSheet {.discardable.} =
  ## Adds a page. The first one becomes active; the others start hidden.
  new result
  result.initTabSheet(pc)
  result.caption = caption
  if pc != nil:
    pc.insertControl result
    if pc.fIndex < 0: pc.fIndex = 0
    pc.syncPages()
    pc.invalidate()

proc newTabSheet*(parent: Container, caption = ""): TabSheet {.discardable.} =
  ## Container-typed overload (the `form` macro creates children through it):
  ## a PageControl parent gets a page like above, any other parent a plain sheet.
  if parent of PageControl:
    result = newTabSheet(PageControl(parent), caption)
  else:
    new result
    result.initTabSheet(parent)
    result.caption = caption
    if parent != nil: parent.insertControl result
