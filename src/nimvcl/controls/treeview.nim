## `TreeView` (VCL TTreeView): a scrolling tree of `TreeNode`s.
##
## Nodes
## -----
## Nodes are created through the tree: `tv.items.addChild(parent, "text")`
## (`parent` nil = top level), `tv.items.add(sibling, text)` (appended right
## after `sibling`, nil = last top-level node), `tv.items.insert(sibling, text)`
## (before `sibling`), or on the node itself: `n.addChild(text)`,
## `n.insert(index, text)`, `n.delete()`, `n.clear()` (children). `tv.items`
## also has `clear`, `delete(node)`, `count` (all nodes), `topCount`, `top(i)`,
## `find(text)`.
##
## A node has `text`, `data` (RootRef) and `tag` (int) for the application,
## `imageIndex` / `selectedIndex` (into `tv.images`, -1 = none; the selected
## one is used while the node is selected), `expanded`, `hasChildren`, `checked`,
## `parent`, `level` (0 = top level), `index` (among its siblings), `children`.
##
## Lazy children: `n.hasChildren = true` on a node without children shows an
## expander. `onExpanding(sender, node, allow)` fires on every expand (also
## for nodes that already have children, so check `node.childCount == 0`); the
## handler adds the children and may set `allow = false`. A node that still has
## no children afterwards stops being expandable.
##
## Display
## -------
## `indent` (19) is the width of one level; `showButtons` draws chevron
## expanders; `showLines` draws subtle connector lines; `showRoot = false`
## removes the expander column of the top-level nodes (they are not expandable
## with the mouse then; keys and double click still work). `rowSelect` highlights
## the whole row instead of icon + label. `hideSelection` (default false) hides
## the selection while the tree has no focus; otherwise `selectionInactive` is
## used. `itemHeight` 0 = automatic. `images` is an `ImageList` (space for the
## icon is reserved for every node while it is set).
##
## Performance
## -----------
## The tree keeps a flat list of the visible rows. `expand`/`collapse`, adding
## and deleting nodes update that list incrementally (cost proportional to the
## rows after the change, not to the tree); painting and hit-testing touch only
## the visible rows. Wrap bulk changes in `beginUpdate` / `endUpdate` (one
## rebuild at the end). 100,000 nodes with 10,000 expanded are fine. Pixel
## positions are float32 (precise up to ~700,000 rows).
##
## Selection
## ---------
## `selected` is the focused node (nil = none). Single mode: it is the
## selection. `multiSelect` (with `extendedSelect`, default): Ctrl+click
## toggles, Shift+click / Shift+arrows select the range of visible rows from
## the anchor, Ctrl+arrows move the focus only, Ctrl+Space toggles, Ctrl+A
## selects all visible rows. `isSelected(node)`, `selCount`, `selectedNodes`,
## `clearSelection`, `selectAll`. Setting `selected` expands the ancestors and
## scrolls the node into view. Collapsing a node deselects its hidden
## descendants and moves the focus to it when the focus was inside.
## `onChanging(sender, node, allow)` (veto) fires before the focus moves to
## `node`, `onChange(sender, node)` after the focus or the selection changed.
##
## Check boxes
## -----------
## `checkboxes = true` shows a box per node (`checked`: cbUnchecked / cbChecked /
## cbGrayed); click or Space toggles; `onChecked(sender, node)`. With
## `propagateChecks = true` a user toggle is applied to all descendants and the
## ancestors become checked / grayed / unchecked from their children.
##
## Columns
## -------
## `columns.add("Size", 80)` turns the tree into a tree with columns: column 0
## holds the tree, `node.subItems[k]` is the text of column k + 1. A header
## (`showHeader`) names them; dragging a border resizes a column, a double click
## on it fits the column to its content (`autoFitColumn`), a click fires
## `onColumnClick`. `sortColumn` and `sortOrder` show an arrow; `sortByColumn`
## sorts too. Rows are usually easier to follow with `rowSelect` or `gridLines`.
##
## Label editing
## -------------
## F2, or a second click on the label of the selected node after
## `slowClickDelay` ms (600; a click anywhere or a key cancels it), starts an
## in-place `Edit` (`beginEdit`). `readOnly` disables it. `onEditing(sender,
## node, allow)`, then Enter or focus loss commits (`onEdited(sender, node,
## text)` may change the text), Escape cancels. `endEdit(cancel)` ends it from
## code.
##
## Keys: Up/Down/Home/End/PgUp/PgDn, Left (collapse, else go to the parent),
## Right (expand, else go to the first child), `*` (expand everything below
## the node), `+` / `-` (expand / collapse), F2, Space, type-ahead on the
## labels of visible rows. Mouse: click an expander toggles, click on icon or
## label selects, double click toggles and fires `onDblClick`.
##
## `onCustomDrawItem(sender, canvas, node, rect, state, defaultDraw)` is called
## per painted row after the selection / hover background; `rect` is the row
## in client coordinates. Set `defaultDraw = false` to replace lines,
## expander, check box, icon and text. `tv.nodeRect(node)`, `tv.labelRect(node)`
## and `tv.hitTestAt(point)` help.

import std/[sets, hashes, strutils]
from std/algorithm import reversed, sort, sorted
import ../graphics/context
import ../core/dragdrop
import ./common, ./scrolling, ./edit, ./imagelist, ./viewsupport, ./rowview, ./hint
export scrolling, imagelist, viewsupport.CheckBoxState, viewsupport.ItemState,
       viewsupport.ItemStates, viewsupport.SortOrder

type
  NodeAttachMode* = enum
    naAdd, naAddFirst, naAddChild, naAddChildFirst, naInsert

  TreeNodeCompare* = proc(a, b: TreeNode): int

  TreeNode* = ref object
    fTree: TreeView
    fParent: TreeNode            ## the hidden root for top-level nodes
    fKids: seq[TreeNode]
    fText: string
    fSubs: seq[string]           ## the texts of columns 1 and up
    fIdx, fRow, fLevel: int      ## row: index in the visible list, -1 = hidden
    fExpanded, fLazy, fBold: bool
    fTextColor: Color
    fCheck: CheckBoxState
    fImage, fSelImage: int
    data*: RootRef
    tag*: int

  TreeColumn* = ref object of RootObj
    ## A column of a tree; made by `tree.columns.add`.
    fTree: TreeView
    fCaption: string
    fWidth: float32
    fAlignment: HAlign
    minWidth*, maxWidth*: float32   ## maxWidth 0 = unlimited
    resizable*: bool
    tag*: int

  TreeHit* = enum
    thNone, thRow, thButton, thCheck, thIcon, thLabel

  TreeNodeEvent* = proc(sender: Control, node: TreeNode)
  TreeAllowEvent* = proc(sender: Control, node: TreeNode, allow: var bool)
  TreeEditedEvent* = proc(sender: Control, node: TreeNode, text: var string)
  TreeDrawEvent* = proc(sender: Control, canvas: Canvas, node: TreeNode,
                        rect: RectF, state: ItemStates, defaultDraw: var bool)
  TreeColumnEvent* = proc(sender: Control, column: TreeColumn)
  TreeDrawSubItemEvent* = proc(sender: Control, canvas: Canvas, node: TreeNode,
                               column: int, rect: RectF, state: ItemStates,
                               defaultDraw: var bool)

  TreeView* = ref object of ScrollingControl
    fBorder: BorderStyle
    fRoot: TreeNode
    fRows: seq[TreeNode]
    fSel: HashSet[TreeNode]
    fFocus, fAnchor, fHot, fDownNode, fSlowNode, fEditNode: TreeNode
    fDropTarget, fDeferredSelect: TreeNode
    fDownPart: TreeHit
    fCount: int
    fVer: int
    fUpdating: int
    fRowsDirty: bool
    fPruneSel: bool              # a collapse was deferred: drop hidden selection
    fPendingChange: bool         # onChange due at the end of the update
    fExtentStale: bool           # the horizontal extent may be too wide: re-measure
    fRangeLo, fRangeHi: int      # rows: the selection is exactly this range (-1: unknown)
    fExtentFont: FontSpec        # the font the extent was measured with
    fAdv: seq[float32]           # advance of ' '..'~' in fAdvFont at fAdvScale
    fAdvFont: FontSpec
    fAdvScale: float32
    fSkipPress: bool             # doKeyDown already handled the + - * text
    fMulti, fExtended, fShowLines, fShowRoot, fShowButtons: bool
    fRowSelect, fHideSel, fReadOnly, fCheckboxes, fPropagate, fMouseIn: bool
    fShowClippedHints, fShowHeader, fGridLines: bool
    fColumns: seq[TreeColumn]    # empty: a plain tree
    fSortCol: int
    fSortOrder: SortOrder
    fHdrHot, fHdrDown, fResizeCol: int   # columns, -1 = none
    fResizeX0, fResizeW0: float32
    fOnBorder: bool              # the resize cursor is shown instead of `fOldCursor`
    fOldCursor: Cursor
    fIndent, fItemHeight, fLastIh, fExtent, fMouseY: float32
    fImages: ImageListRef
    fEditor: InPlaceEditor
    fSlow: SlowClick
    fType: TypeAhead
    slowClickDelay*: int         ## ms before a second click starts editing
    onChange*: TreeNodeEvent
    onChanging*: TreeAllowEvent
    onExpanding*, onCollapsing*: TreeAllowEvent
    onExpanded*, onCollapsed*: TreeNodeEvent
    onEditing*: TreeAllowEvent
    onEdited*: TreeEditedEvent
    onChecked*: TreeNodeEvent
    fOwnRows: HashSet[TreeNode]       ## painted by a handler without `defaultDraw`
    fOwnCells: HashSet[(TreeNode, int)]
    onCustomDrawItem*: TreeDrawEvent
    onCustomDrawSubItem*: TreeDrawSubItemEvent   ## a cell of column 1 and up
    onColumnClick*, onColumnResize*: TreeColumnEvent

  TreeItems* = object
    ## `tv.items`: creating and deleting nodes.
    tv: TreeView
  TreeColumns* = object
    ## `tv.columns`: the columns of the tree.
    tv: TreeView

  NodeGeom = object
    expander, check, icon: RectF   ## empty rect when not present
    labelX, labelW: float32        ## label area (text is inset by LabelPad)
    selX: float32                  ## left edge of the highlight

proc hash*(n: TreeNode): Hash = hash(cast[pointer](n))

const
  LeftPad = 2'f32
  LabelPad = 4'f32
  CellPad = 6'f32
  DefaultColumnWidth = 100'f32
  MinColumnWidth = 20'f32
  MaxAutoFitRows = 500          ## with more rows, only those around the view are measured
  KeyKpMultiply = Key(0x40000055)
  KeyKpMinus = Key(0x40000056)
  KeyKpPlus = Key(0x40000057)

# ------------------------------------------------------------- node basics

func tree*(n: TreeNode): TreeView = n.fTree
func text*(n: TreeNode): string = n.fText
func level*(n: TreeNode): int = n.fLevel
func index*(n: TreeNode): int = n.fIdx
func childCount*(n: TreeNode): int = n.fKids.len
func children*(n: TreeNode): lent seq[TreeNode] = n.fKids
func child*(n: TreeNode, i: int): TreeNode =
  if i in 0 ..< n.fKids.len: n.fKids[i] else: nil
func expanded*(n: TreeNode): bool = n.fExpanded
func hasChildren*(n: TreeNode): bool = n.fKids.len > 0 or n.fLazy
func checked*(n: TreeNode): CheckBoxState = n.fCheck
func imageIndex*(n: TreeNode): int = n.fImage
func selectedIndex*(n: TreeNode): int = n.fSelImage
func bold*(n: TreeNode): bool = n.fBold
func textColor*(n: TreeNode): Color = n.fTextColor
func rowIndex*(n: TreeNode): int = n.fRow
  ## Row in the visible list; -1 when hidden by a collapsed ancestor.
func isVisible*(n: TreeNode): bool = n.fRow >= 0
func isDetached*(n: TreeNode): bool = n.fTree == nil

func parent*(n: TreeNode): TreeNode =
  ## nil for a top-level node.
  if n.fTree == nil or n.fParent == n.fTree.fRoot: nil else: n.fParent

func isAncestorOf*(a, n: TreeNode): bool =
  var p = n.fParent
  while p != nil:
    if p == a: return true
    p = p.fParent

proc invalidateTree(n: TreeNode) =
  if n.fTree != nil: n.fTree.invalidate()

proc `imageIndex=`*(n: TreeNode, v: int) =
  n.fImage = v
  n.invalidateTree()
proc `selectedIndex=`*(n: TreeNode, v: int) =
  n.fSelImage = v
  n.invalidateTree()
proc `textColor=`*(n: TreeNode, v: Color) =
  if n.fTextColor == v: return
  n.fTextColor = v
  n.invalidateTree()

# -------------------------------------------------------------- tree basics

func items*(tv: TreeView): TreeItems = TreeItems(tv: tv)
func images*(tv: TreeView): ImageList = tv.fImages.list
func indent*(tv: TreeView): float32 = tv.fIndent
func multiSelect*(tv: TreeView): bool = tv.fMulti
func extendedSelect*(tv: TreeView): bool = tv.fExtended
func showLines*(tv: TreeView): bool = tv.fShowLines
func showRoot*(tv: TreeView): bool = tv.fShowRoot
func showButtons*(tv: TreeView): bool = tv.fShowButtons
func rowSelect*(tv: TreeView): bool = tv.fRowSelect
func hideSelection*(tv: TreeView): bool = tv.fHideSel
func readOnly*(tv: TreeView): bool = tv.fReadOnly
func checkboxes*(tv: TreeView): bool = tv.fCheckboxes
func propagateChecks*(tv: TreeView): bool = tv.fPropagate
func showClippedHints*(tv: TreeView): bool = tv.fShowClippedHints
func selected*(tv: TreeView): TreeNode = tv.fFocus
func dropTarget*(tv: TreeView): TreeNode = tv.fDropTarget
proc `dropTarget=`*(tv: TreeView, n: TreeNode) =
  if n != nil and n.fTree != tv: return
  if tv.fDropTarget == n: return
  tv.fDropTarget = n
  tv.invalidate()
func rowCount*(tv: TreeView): int = tv.fRows.len
  ## Number of visible rows.
func nodeCount*(tv: TreeView): int = tv.fCount
func isEditing*(tv: TreeView): bool = tv.fEditNode != nil
func editingNode*(tv: TreeView): TreeNode = tv.fEditNode
func editControl*(tv: TreeView): Edit = tv.fEditor.edit
func showHeader*(tv: TreeView): bool = tv.fShowHeader
func gridLines*(tv: TreeView): bool = tv.fGridLines
func sortColumn*(tv: TreeView): int = tv.fSortCol
func sortOrder*(tv: TreeView): SortOrder = tv.fSortOrder
func typeAheadTimeout*(tv: TreeView): int = tv.fType.timeout
proc `typeAheadTimeout=`*(tv: TreeView, ms: int) = tv.fType.timeout = ms
  ## The in-place editor (nil until the first edit).
func isUpdating*(tv: TreeView): bool = tv.fUpdating > 0

func nodeAtRow*(tv: TreeView, row: int): TreeNode =
  if row in 0 ..< tv.fRows.len: tv.fRows[row] else: nil

proc itemHeight*(tv: TreeView): float32 =
  ## Row height in logical pixels (the automatic one when not set).
  if tv.fItemHeight > 0: return tv.fItemHeight
  let icon = if tv.fImages.list != nil: tv.fImages.list.height + 4 else: 0'f32
  if tv.canMeasure:
    max(max(ceil(tv.renderCtx.fontMetrics(tv.font).lineHeight) + 6, 18), icon)
  else: max(22'f32, icon)

proc headerHeight*(tv: TreeView): float32 =
  ## Height of the column header (0 when there is none).
  if tv.fShowHeader and tv.fColumns.len > 0: max(tv.itemHeight + 2, 24) else: 0

method scrollLineSize*(tv: TreeView): SizeF = sizeF(24, tv.itemHeight)

proc measureExtent(tv: TreeView): float32
proc layoutEdit(tv: TreeView)

proc refresh(tv: TreeView) =
  if tv.fUpdating > 0: return
  tv.dismissHint()
  if tv.fExtentStale or tv.fExtentFont != tv.font:
    tv.fExtentFont = tv.font
    tv.fExtentStale = false
    tv.fExtent = tv.measureExtent()
  let ih = tv.itemHeight
  let pad = spacing(1, 1 + tv.headerHeight, 1, 1)
  if tv.padding != pad: tv.padding = pad
  var csW = float64(tv.fExtent)
  if tv.fColumns.len > 0:
    csW = 0
    for c in tv.fColumns: csW += float64(c.fWidth)
  let csH = float64(tv.fRows.len) * float64(ih)   # float64: exact for huge trees
  if tv.fLastIh > 0 and ih != tv.fLastIh:
    let old = tv.fLastIh
    let y = tv.scrollPosY / float64(old) * float64(ih)
    tv.fLastIh = ih
    if ih < old: tv.scrollTo(tv.scrollPosX, y)
    tv.setContentSize(csW, csH)
    if ih >= old: tv.scrollTo(tv.scrollPosX, y)
  else:
    tv.fLastIh = ih
    tv.setContentSize(csW, csH)
  tv.layoutEdit()
  tv.invalidate()

method beforeLayout*(tv: TreeView) =
  tv.refresh()
  procCall beforeLayout(ScrollingControl(tv))

proc touch(tv: TreeView) =
  ## Something selection-related changed.
  inc tv.fVer
  tv.fRangeLo = -1

method doChange*(tv: TreeView) {.base.} =
  ## The focus or the selection changed. Base: fires `onChange`.
  if tv.onChange != nil: tv.onChange(tv, tv.fFocus)

method doExpanding*(tv: TreeView, n: TreeNode, allow: var bool) {.base.} =
  ## `n` is about to be expanded; a descendant can add its children here. Base:
  ## fires `onExpanding`.
  if tv.onExpanding != nil: tv.onExpanding(tv, n, allow)

proc notifyChange(tv: TreeView, ver: int) =
  if tv.fVer != ver:
    tv.invalidate()
    if tv.fUpdating > 0:                 # one onChange at endUpdate
      tv.fPendingChange = true
      return
    tv.doChange()

# ------------------------------------------------------ the visible row list

proc renumber(tv: TreeView, from0: int) =
  tv.fRangeLo = -1                       # rows moved: a remembered range is void
  for i in max(from0, 0) ..< tv.fRows.len: tv.fRows[i].fRow = i

proc visibleBelow(tv: TreeView, n: TreeNode): int =
  ## Number of rows directly after `n`'s row that belong to its subtree.
  var j = n.fRow + 1
  while j < tv.fRows.len and tv.fRows[j].fLevel > n.fLevel: inc j
  j - n.fRow - 1

proc collectVisible(n: TreeNode, acc: var seq[TreeNode]) =
  ## Appends the visible descendants of `n` (expanded chains), `n` excluded.
  var stack = @[(n, 0)]
  while stack.len > 0:
    let (p, i) = stack[^1]
    if i >= p.fKids.len:
      stack.setLen(stack.len - 1)
      continue
    stack[^1][1] = i + 1
    let k = p.fKids[i]
    acc.add k
    if k.fExpanded and k.fKids.len > 0: stack.add (k, 0)

proc rebuildRows(tv: TreeView) =
  for n in tv.fRows: n.fRow = -1
  tv.fRows.setLen(0)
  collectVisible(tv.fRoot, tv.fRows)
  tv.renumber(0)
  tv.fRowsDirty = false
  tv.fExtentStale = true

proc insertRows(tv: TreeView, pos: int, acc: seq[TreeNode]) =
  let old = tv.fRows.len
  tv.fRows.setLen(old + acc.len)
  for i in countdown(old - 1, pos): tv.fRows[i + acc.len] = tv.fRows[i]
  for i in 0 ..< acc.len: tv.fRows[pos + i] = acc[i]

proc cutRows(tv: TreeView, a, count: int) =
  ## Removes `count` rows starting at `a` (their `fRow` is reset).
  if count <= 0: return
  for i in a ..< a + count: tv.fRows[i].fRow = -1
  let n = tv.fRows.len
  for i in a ..< n - count: tv.fRows[i] = tv.fRows[i + count]
  tv.fRows.setLen(n - count)
  tv.renumber(a)

proc hotUpdate(tv: TreeView)

# ----------------------------------------------------------------- scrolling

proc makeRowVisible*(tv: TreeView, row: int) =
  if row < 0 or row >= tv.fRows.len: return
  let ih = tv.itemHeight
  tv.scrollIntoView(tv.scrollPosX, float64(row) * float64(ih), 1, float64(ih))

proc endEdit*(tv: TreeView, cancel = false)

method contentScrolled*(tv: TreeView) =
  procCall contentScrolled(ScrollingControl(tv))
  tv.fSlowNode = nil
  tv.dismissHint()
  tv.hotUpdate()
  tv.layoutEdit()

method doResize*(tv: TreeView) =
  tv.dismissHint()
  procCall doResize(ScrollingControl(tv))

proc firstFullRow(tv: TreeView): int =
  int(ceil(tv.scrollPosY / float64(tv.itemHeight)))
proc lastFullRow(tv: TreeView): int =
  min(int(floor((tv.scrollPosY + float64(tv.viewport.h)) /
                float64(tv.itemHeight))) - 1, tv.fRows.len - 1)

# ----------------------------------------------------------------- geometry

func colOf(tv: TreeView, n: TreeNode): int =
  n.fLevel - (if tv.fShowRoot: 0 else: 1)

proc rowTop(tv: TreeView, i: int, ih: float32): float32 =
  tv.viewport.y + float32(float64(i) * float64(ih) - tv.scrollPosY)

proc nodeFont(tv: TreeView, n: TreeNode): FontSpec =
  if n.fBold: tv.font.bold else: tv.font

proc columnRect(tv: TreeView, k: int): RectF =
  ## Column `k` over the height of the rows, in client coordinates.
  let vp = tv.viewport
  var x = vp.x - tv.scrollPos.x
  for i in 0 ..< k: x += tv.fColumns[i].fWidth
  rectF(x, vp.y, tv.fColumns[k].fWidth, vp.h)

proc geom(tv: TreeView, n: TreeNode, y: float32, ih: float32): NodeGeom =
  let vp = tv.viewport
  let x0 = vp.x - tv.scrollPos.x + LeftPad
  let col = tv.colOf(n)
  var x = x0 + float32(max(col + 1, 0)) * tv.fIndent
  if col >= 0 and tv.fShowButtons and n.hasChildren:
    result.expander = rectF(x0 + float32(col) * tv.fIndent, y, tv.fIndent, ih)
  if tv.fCheckboxes:
    result.check = rectF(x, y + floor((ih - CheckSize) / 2), CheckSize, CheckSize)
    x += CheckSize + 4
  if tv.fImages.list != nil:
    result.icon = rectF(x, y + floor((ih - tv.fImages.list.height) / 2),
                        tv.fImages.list.width, tv.fImages.list.height)
    x += tv.fImages.list.width + 4
  result.labelX = x
  result.labelW = tv.textWidth(n.fText, tv.nodeFont(n)) + 2 * LabelPad
  if tv.fImages.list != nil: result.selX = result.icon.x - 2
  else: result.selX = result.labelX
  if tv.fColumns.len > 0:                # the tree ends where column 1 starts
    result.labelW = min(result.labelW, max(x0 - LeftPad + tv.fColumns[0].fWidth - x, 0))

proc prepareMeasure(tv: TreeView) =
  ## Builds the glyph-advance table of the current font (once per font and
  ## scale; `fAdv` stays empty when nothing can be measured).
  if not tv.canMeasure:
    tv.fAdv.setLen(0)
    tv.fAdvFont = tv.font
    return
  let ctx = tv.renderCtx
  let f = tv.font
  if tv.fAdv.len == 95 and tv.fAdvFont == f and tv.fAdvScale == ctx.scale: return
  tv.fAdvFont = f
  tv.fAdvScale = ctx.scale
  tv.fAdv.setLen(95)
  for i in 0 ..< 95:
    tv.fAdv[i] = ctx.measureWidthDevice($char(32 + i), f) / ctx.scale

proc labelWidthEstimate(tv: TreeView, text: string): float32 =
  ## Width of a label for the scroll extent (after `prepareMeasure`). A whole
  ## tree is measured, not just the painted rows, so printable ASCII is summed
  ## from the per-font advance table (kerning is ignored: the extent is a few
  ## pixels generous or short at most); other text is measured exactly.
  if text.len == 0: return 0
  if tv.fAdv.len == 0: return ceil(float32(text.len) * tv.fAdvFont.size * 0.55'f32)
  var w = 0'f32
  for ch in text:
    if ch < ' ' or ch > '~':
      let ctx = tv.renderCtx
      return ceil(ctx.measureWidthDevice(text, tv.fAdvFont) / ctx.scale)
    w += tv.fAdv[ord(ch) - 32]
  ceil(w)

proc rowExtent(tv: TreeView, n: TreeNode): float32 =
  ## Right edge of the row's label in content coordinates (what the horizontal
  ## bar must reach); `prepareMeasure` first.
  var x = LeftPad + float32(max(tv.colOf(n) + 1, 0)) * tv.fIndent
  if tv.fCheckboxes: x += CheckSize + 4
  if tv.fImages.list != nil: x += tv.fImages.list.width + 4
  let lw = if n.fBold: tv.textWidth(n.fText, tv.nodeFont(n))
           else: tv.labelWidthEstimate(n.fText)
  x + lw + 2 * LabelPad + 4

proc measureExtent(tv: TreeView): float32 =
  tv.prepareMeasure()
  for n in tv.fRows: result = max(result, tv.rowExtent(n))

proc growExtent(tv: TreeView, n: TreeNode) =
  ## A row appeared: the extent only grows (no re-measure of the others;
  ## `prepareMeasure` first).
  tv.fExtent = max(tv.fExtent, tv.rowExtent(n))

proc rowsLeaving(tv: TreeView, a, count: int) =
  ## Rows `a ..< a + count` are about to disappear: the extent is re-measured
  ## only when one of them was the widest.
  tv.prepareMeasure()
  for i in a ..< a + count:
    if tv.rowExtent(tv.fRows[i]) >= tv.fExtent - 0.5:
      tv.fExtentStale = true
      return

proc `text=`*(n: TreeNode, v: string) =
  if n.fText == v: return
  let tv = n.fTree
  if tv == nil or n.fRow < 0:
    n.fText = v
    if tv != nil: tv.invalidate()
    return
  tv.prepareMeasure()
  let wasWidest = tv.rowExtent(n) >= tv.fExtent - 0.5
  n.fText = v
  if tv.rowExtent(n) > tv.fExtent: tv.growExtent n
  elif wasWidest: tv.fExtentStale = true     # may have been the widest row
  tv.refresh()
  tv.invalidate()

proc `bold=`*(n: TreeNode, v: bool) =
  if n.fBold == v: return
  let tv = n.fTree
  if tv == nil or n.fRow < 0:
    n.fBold = v
    if tv != nil: tv.invalidate()
    return
  tv.prepareMeasure()
  let wasWidest = tv.rowExtent(n) >= tv.fExtent - 0.5
  n.fBold = v
  if tv.rowExtent(n) > tv.fExtent: tv.growExtent(n)
  elif wasWidest: tv.fExtentStale = true
  tv.refresh()
  tv.invalidate()

proc nodeRect*(tv: TreeView, n: TreeNode): RectF =
  ## The row of `n` in client coordinates (empty when hidden).
  if n == nil or n.fRow < 0: return rectF(0, 0, 0, 0)
  let vp = tv.viewport
  rectF(vp.x - tv.scrollPos.x, tv.rowTop(n.fRow, tv.itemHeight),
        max(vp.w, tv.contentSize.w), tv.itemHeight)

proc labelRect*(tv: TreeView, n: TreeNode): RectF =
  ## The label area of `n` in client coordinates (empty when hidden).
  if n == nil or n.fRow < 0: return rectF(0, 0, 0, 0)
  let ih = tv.itemHeight
  let y = tv.rowTop(n.fRow, ih)
  let g = tv.geom(n, y, ih)
  rectF(g.labelX, y, g.labelW, ih)

proc expanderRect*(tv: TreeView, n: TreeNode): RectF =
  ## Where the expander of `n` is (empty when it has none).
  if n == nil or n.fRow < 0: return rectF(0, 0, 0, 0)
  let ih = tv.itemHeight
  tv.geom(n, tv.rowTop(n.fRow, ih), ih).expander

proc checkRect*(tv: TreeView, n: TreeNode): RectF =
  if n == nil or n.fRow < 0: return rectF(0, 0, 0, 0)
  let ih = tv.itemHeight
  tv.geom(n, tv.rowTop(n.fRow, ih), ih).check

proc rowAt*(tv: TreeView, p: PointF): int =
  ## Visible row under `p` (client coordinates); -1 outside the rows.
  let vp = tv.viewport
  if not vp.contains(p): return -1
  let i = int(floor((float64(p.y - vp.y) + tv.scrollPosY) /
                    float64(tv.itemHeight)))
  if i < 0 or i >= tv.fRows.len: -1 else: i

proc hitTestAt*(tv: TreeView, p: PointF): tuple[node: TreeNode, part: TreeHit] =
  ## The node and the part of it under `p` (client coordinates).
  let i = tv.rowAt(p)
  if i < 0: return (nil, thNone)
  let n = tv.fRows[i]
  let ih = tv.itemHeight
  let g = tv.geom(n, tv.rowTop(i, ih), ih)
  result.node = n
  if tv.fColumns.len > 0 and p.x >= tv.columnRect(0).right: result.part = thRow
  elif g.expander.w > 0 and p.x >= g.expander.x and p.x < g.expander.right:
    result.part = thButton
  elif g.check.w > 0 and p.x >= g.check.x - 2 and p.x < g.check.right + 2:
    result.part = thCheck
  elif g.icon.w > 0 and p.x >= g.icon.x and p.x < g.icon.right:
    result.part = thIcon
  elif p.x >= g.labelX and p.x < g.labelX + g.labelW:
    result.part = thLabel
  else:
    result.part = thRow

proc nodeAt*(tv: TreeView, p: PointF): TreeNode =
  ## The node whose row is under `p`.
  let i = tv.rowAt(p)
  if i < 0: nil else: tv.fRows[i]

proc hotUpdate(tv: TreeView) =
  let h = if tv.fMouseIn and tv.isEnabled:
            tv.nodeAt(pointF(tv.viewport.x + 1, tv.fMouseY))
          else: nil
  if h != tv.fHot:
    tv.fHot = h
    tv.invalidate()

# ---------------------------------------------------------------- selection

func isSelected*(tv: TreeView, n: TreeNode): bool = n != nil and n in tv.fSel
func selCount*(tv: TreeView): int = tv.fSel.len

proc selectedNodes*(tv: TreeView): seq[TreeNode] =
  ## The selected nodes in tree order.
  result = @[]
  if tv.fSel.len == 0: return
  if tv.fSel.len == 1:
    for n in tv.fSel: result.add n
    return
  var stack = @[(tv.fRoot, 0)]
  while stack.len > 0 and result.len < tv.fSel.len:
    let (p, i) = stack[^1]
    if i >= p.fKids.len:
      stack.setLen(stack.len - 1)
      continue
    stack[^1][1] = i + 1
    let k = p.fKids[i]
    if k in tv.fSel: result.add k
    if k.fKids.len > 0: stack.add (k, 0)

proc selectOnly(tv: TreeView, n: TreeNode) =
  if tv.fSel.len == 1 and n in tv.fSel: return
  tv.fSel.clear()
  if n != nil: tv.fSel.incl n
  tv.touch()

proc selectRows(tv: TreeView, a, b: int) =
  ## The selection becomes exactly the rows `a .. b`. When it already was a
  ## range (Shift+arrow, drag), only the rows that enter or leave are touched.
  let lo = min(a, b)
  let hi = max(a, b)
  let olo = tv.fRangeLo
  let ohi = tv.fRangeHi
  if olo >= 0 and olo == lo and ohi == hi: return
  if olo >= 0:
    for r in olo .. min(ohi, lo - 1): tv.fSel.excl tv.fRows[r]
    for r in max(olo, hi + 1) .. ohi: tv.fSel.excl tv.fRows[r]
    for r in lo .. min(hi, olo - 1): tv.fSel.incl tv.fRows[r]
    for r in max(lo, ohi + 1) .. hi: tv.fSel.incl tv.fRows[r]
  else:
    var s = initHashSet[TreeNode]()
    for j in lo .. hi: s.incl tv.fRows[j]
    if s == tv.fSel:
      tv.fRangeLo = lo
      tv.fRangeHi = hi
      return
    tv.fSel = s
  tv.touch()
  tv.fRangeLo = lo
  tv.fRangeHi = hi

type SelHow = enum shReplace, shToggle, shRange, shFocusOnly

proc ensureVisible*(tv: TreeView, n: TreeNode): bool {.discardable.}
  ## Expands the ancestors of `n` so that it has a row; false when refused.

proc selectNode(tv: TreeView, n: TreeNode, how: SelHow) =
  ## The one place where the focus / selection change (user and code).
  if n == nil or n.fTree != tv: return
  if n != tv.fFocus and tv.onChanging != nil:
    var allow = true
    tv.onChanging(tv, n, allow)
    if not allow: return
  let ver = tv.fVer
  if not tv.ensureVisible(n): return     # an ancestor refused to expand
  if n != tv.fFocus:
    tv.fFocus = n
    tv.touch()
  case how
  of shReplace:
    tv.selectOnly(n)
    tv.fAnchor = n
  of shToggle:
    if n in tv.fSel: tv.fSel.excl n else: tv.fSel.incl n
    tv.touch()
    tv.fAnchor = n
  of shRange:
    let a = if tv.fAnchor != nil and tv.fAnchor.fRow >= 0: tv.fAnchor.fRow
            else: n.fRow
    if n.fRow >= 0 and a >= 0: tv.selectRows(a, n.fRow)
    else: tv.selectOnly(n)
  of shFocusOnly: discard
  tv.makeRowVisible(n.fRow)
  tv.notifyChange(ver)

proc clearSelection*(tv: TreeView) =
  ## Deselects everything (the focus stays).
  if tv.fSel.len == 0: return
  let v = tv.fVer
  tv.fSel.clear()
  tv.touch()
  tv.notifyChange(v)

proc `selected=`*(tv: TreeView, n: TreeNode) =
  ## Selects exactly `n` (nil clears the selection and the focus), expands its
  ## ancestors and scrolls it into view.
  if n == nil:
    if tv.fFocus == nil and tv.fAnchor == nil and tv.fSel.len == 0: return
    let v = tv.fVer
    tv.fSel.clear()
    tv.fFocus = nil
    tv.fAnchor = nil
    tv.touch()
    tv.notifyChange(v)
  else:
    tv.selectNode(n, shReplace)

proc selectAll*(tv: TreeView) =
  ## Multi-select only: selects every visible row.
  if not tv.fMulti or tv.fRows.len == 0: return
  let v = tv.fVer
  tv.selectRows(0, tv.fRows.len - 1)
  tv.notifyChange(v)

proc setSelected*(tv: TreeView, n: TreeNode, v: bool) =
  ## Adds / removes `n` from the selection (single mode: selects / clears).
  if n == nil or n.fTree != tv: return
  if not tv.fMulti:
    if v: tv.selected = n
    elif n == tv.fFocus: tv.selected = nil
    return
  if v == (n in tv.fSel): return
  let ver = tv.fVer
  if v: tv.fSel.incl n else: tv.fSel.excl n
  tv.touch()
  tv.notifyChange(ver)

proc `selected=`*(n: TreeNode, v: bool) =
  if n.fTree != nil: n.fTree.setSelected(n, v)
proc selected*(n: TreeNode): bool = n.fTree != nil and n in n.fTree.fSel

proc `multiSelect=`*(tv: TreeView, v: bool) =
  if v == tv.fMulti: return
  let ver = tv.fVer
  tv.fMulti = v
  if not v:
    if tv.fFocus == nil and tv.fSel.len > 0:
      let sel = tv.selectedNodes
      if sel.len > 0: tv.fFocus = sel[0]
    if tv.fFocus != nil:
      tv.selectOnly(tv.fFocus)
    elif tv.fSel.len > 0:
      tv.fSel.clear()
      tv.touch()
  tv.invalidate()
  tv.notifyChange(ver)

proc `extendedSelect=`*(tv: TreeView, v: bool) = tv.fExtended = v

# --------------------------------------------------------------- expand etc.

proc fixFocusAfterHide(tv: TreeView, owner: TreeNode) =
  ## The focus was inside a subtree that just got hidden: it moves to `owner`
  ## (no `onChanging`: the move is forced), which joins the selection; the
  ## other still-visible selected nodes stay selected. The caller notifies.
  tv.fFocus = owner
  tv.fSel.incl owner
  tv.touch()
  tv.makeRowVisible(owner.fRow)

proc forgetHidden(tv: TreeView) =
  ## Rows were hidden: the anchor moves to its nearest visible ancestor; the
  ## hot, pressed, slow-click and edited nodes that vanished are dropped.
  let a = tv.fAnchor
  if a != nil and a.fTree == tv and a.fRow < 0:
    var p = a.fParent
    while p != nil and p != tv.fRoot and p.fRow < 0: p = p.fParent
    tv.fAnchor = if p != tv.fRoot: p else: nil
  if tv.fHot != nil and tv.fHot.fRow < 0: tv.fHot = nil
  if tv.fDownNode != nil and tv.fDownNode.fRow < 0: tv.fDownNode = nil
  if tv.fSlowNode != nil and tv.fSlowNode.fRow < 0: tv.fSlowNode = nil
  if tv.fDropTarget != nil and tv.fDropTarget.fRow < 0: tv.fDropTarget = nil
  if tv.fDeferredSelect != nil and tv.fDeferredSelect.fRow < 0: tv.fDeferredSelect = nil
  if tv.fEditNode != nil and tv.fEditNode.fRow < 0: tv.endEdit(cancel = true)

proc doCollapse(tv: TreeView, n: TreeNode): bool {.discardable.} =
  if not n.fExpanded: return false
  if tv.onCollapsing != nil:
    var allow = true
    tv.onCollapsing(tv, n, allow)
    if not allow: return false
  n.fExpanded = false
  if n.fRow >= 0 and tv.fUpdating == 0:
    let cnt = tv.visibleBelow(n)
    let ver = tv.fVer
    var hiddenFocus = false
    for j in n.fRow + 1 .. n.fRow + cnt:
      let m = tv.fRows[j]
      if m == tv.fFocus: hiddenFocus = true
      if tv.fSel.len > 0 and m in tv.fSel:
        tv.fSel.excl m
        tv.touch()
    tv.rowsLeaving(n.fRow + 1, cnt)
    tv.cutRows(n.fRow + 1, cnt)
    tv.forgetHidden()
    tv.refresh()
    if hiddenFocus: tv.fixFocusAfterHide(n)
    tv.scrollBy(0, 0)
    tv.notifyChange(ver)
  elif tv.fUpdating > 0:
    tv.fRowsDirty = true
    tv.fPruneSel = true                  # pruned at endUpdate
  if tv.onCollapsed != nil: tv.onCollapsed(tv, n)
  true

proc doExpand(tv: TreeView, n: TreeNode): bool {.discardable.} =
  if n.fExpanded: return true
  if not n.hasChildren: return false
  var allow = true
  tv.doExpanding(n, allow)
  if not allow: return false
  n.fLazy = false
  if n.fKids.len == 0:
    tv.invalidate()
    return false
  n.fExpanded = true
  if n.fRow >= 0 and tv.fUpdating == 0:
    var acc: seq[TreeNode]
    collectVisible(n, acc)
    tv.insertRows(n.fRow + 1, acc)
    tv.renumber(n.fRow + 1)
    tv.prepareMeasure()
    for m in acc: tv.growExtent m
    tv.refresh()
  elif tv.fUpdating > 0:
    tv.fRowsDirty = true
  if tv.onExpanded != nil: tv.onExpanded(tv, n)
  true

proc beginUpdate*(tv: TreeView) =
  ## Defers the row bookkeeping until the matching `endUpdate` (nestable).
  inc tv.fUpdating

proc endUpdate*(tv: TreeView) =
  if tv.fUpdating == 0: return
  dec tv.fUpdating
  if tv.fUpdating == 0:
    let ver = tv.fVer
    if tv.fRowsDirty: tv.rebuildRows()
    if tv.fPruneSel:                     # collapses deferred by the update
      tv.fPruneSel = false
      var gone: seq[TreeNode]
      for m in tv.fSel:
        if m.fRow < 0: gone.add m
      for m in gone: tv.fSel.excl m
      if gone.len > 0: tv.touch()
    tv.forgetHidden()
    tv.refresh()
    # a node can have been hidden or deleted meanwhile
    if tv.fFocus != nil and tv.fFocus.fRow < 0 and tv.fFocus.fTree == tv:
      var p = tv.fFocus.fParent
      while p != nil and p != tv.fRoot and p.fRow < 0: p = p.fParent
      if p != nil and p != tv.fRoot: tv.fixFocusAfterHide(p)
    tv.scrollBy(0, 0)
    if tv.fPendingChange or tv.fVer != ver:
      tv.fPendingChange = false
      tv.invalidate()
      tv.doChange()

proc expand*(n: TreeNode, recursive = false) =
  ## Expands `n` (and with `recursive` everything below it).
  let tv = n.fTree
  if tv == nil: return
  if not recursive:
    tv.doExpand(n)
    return
  tv.beginUpdate()
  try:
    var stack = @[n]
    while stack.len > 0:
      let m = stack.pop()
      if m.fKids.len > 0 or m.fLazy:
        tv.doExpand(m)
        for k in m.fKids: stack.add k
  finally:
    tv.endUpdate()

proc collapse*(n: TreeNode, recursive = false) =
  let tv = n.fTree
  if tv == nil: return
  if not recursive:
    tv.doCollapse(n)
    return
  # Collapses every expanded node below `n`, innermost first (so each
  # onCollapsed sees its subtree already closed); the visible rows are
  # rebuilt once at endUpdate instead of cut once per node.
  var stack = @[n]
  var all: seq[TreeNode]
  while stack.len > 0:
    let m = stack.pop()
    if m.fExpanded: all.add m
    for k in m.fKids: stack.add k
  tv.beginUpdate()
  try:
    for i in countdown(all.high, 0): tv.doCollapse(all[i])
  finally:
    tv.endUpdate()

proc `expanded=`*(n: TreeNode, v: bool) =
  if v: n.expand() else: n.collapse()

proc `hasChildren=`*(n: TreeNode, v: bool) =
  ## Marks a node without children as expandable (see lazy children).
  n.fLazy = v
  n.invalidateTree()

proc expandAll*(tv: TreeView) =
  ## Expands every node (lazy ones call `onExpanding`).
  tv.beginUpdate()
  try:
    var stack: seq[TreeNode]
    for k in tv.fRoot.fKids: stack.add k
    while stack.len > 0:
      let m = stack.pop()
      if m.fKids.len > 0 or m.fLazy:
        tv.doExpand(m)
        for k in m.fKids: stack.add k
  finally:
    tv.endUpdate()

proc collapseAll*(tv: TreeView) =
  tv.beginUpdate()
  try:
    var stack: seq[TreeNode]
    for k in tv.fRoot.fKids: stack.add k
    while stack.len > 0:
      let m = stack.pop()
      if m.fExpanded: tv.doCollapse(m)
      for k in m.fKids: stack.add k
  finally:
    tv.endUpdate()

proc ensureVisible*(tv: TreeView, n: TreeNode): bool {.discardable.} =
  if n == nil or n.fTree != tv: return false
  var chain: seq[TreeNode]
  var p = n.fParent
  while p != nil and p != tv.fRoot:
    if not p.fExpanded: chain.add p
    p = p.fParent
  for i in countdown(chain.high, 0):
    if not tv.doExpand(chain[i]): return false
  n.fRow >= 0 or tv.fUpdating > 0

proc makeVisible*(n: TreeNode) =
  ## Expands the ancestors and scrolls `n` into view.
  let tv = n.fTree
  if tv != nil and tv.ensureVisible(n): tv.makeRowVisible(n.fRow)

# ------------------------------------------------------------- node editing

proc attach(tv: TreeView, parent: TreeNode, index: int, text: string): TreeNode =
  let i = min(max(index, 0), parent.fKids.len)
  result = TreeNode(fTree: tv, fParent: parent, fText: text, fIdx: i, fRow: -1,
                    fLevel: parent.fLevel + 1, fImage: -1, fSelImage: -1)
  parent.fKids.insert(result, i)
  for j in i + 1 ..< parent.fKids.len: parent.fKids[j].fIdx = j
  inc tv.fCount
  if tv.fUpdating > 0:
    tv.fRowsDirty = true
    return
  if parent != tv.fRoot and (parent.fRow < 0 or not parent.fExpanded):
    tv.invalidate()           # parent may show a new expander
    return
  var pos = 0
  if i == 0:
    pos = if parent == tv.fRoot: 0 else: parent.fRow + 1
  else:
    let prev = parent.fKids[i - 1]
    pos = prev.fRow + 1 + tv.visibleBelow(prev)
  tv.fRows.insert(result, pos)
  tv.renumber(pos)
  tv.prepareMeasure()
  tv.growExtent result
  tv.refresh()

proc addChild*(n: TreeNode, text: string): TreeNode {.discardable.} =
  ## Appends a child to `n`.
  let tv = n.fTree
  if tv == nil: return nil
  tv.attach(n, n.fKids.len, text)

proc insert*(n: TreeNode, index: int, text: string): TreeNode {.discardable.} =
  ## Inserts a child of `n` at `index` (clamped).
  let tv = n.fTree
  if tv == nil: return nil
  tv.attach(n, index, text)

proc forgetDrawn(tv: TreeView) =
  ## The next paint fills them again. They must not keep removed nodes alive.
  if tv.fOwnRows.len > 0: tv.fOwnRows.clear()
  if tv.fOwnCells.len > 0: tv.fOwnCells.clear()

proc detach(tv: TreeView, n: TreeNode) =
  let p = n.fParent
  let ver = tv.fVer
  var lostFocus = false
  tv.forgetDrawn()
  # rows
  if n.fRow >= 0 and tv.fUpdating == 0:
    let cnt = 1 + tv.visibleBelow(n)
    tv.rowsLeaving(n.fRow, cnt)
    tv.cutRows(n.fRow, cnt)
  elif tv.fUpdating > 0:
    tv.fRowsDirty = true
  # bookkeeping of the whole subtree
  var stack = @[n]
  while stack.len > 0:
    let m = stack.pop()
    if m == tv.fFocus: lostFocus = true
    if tv.fSel.len > 0 and m in tv.fSel:
      tv.fSel.excl m
      tv.touch()
    if m == tv.fAnchor: tv.fAnchor = nil
    if m == tv.fHot: tv.fHot = nil
    if m == tv.fDownNode: tv.fDownNode = nil
    if m == tv.fSlowNode: tv.fSlowNode = nil
    if m == tv.fDropTarget: tv.fDropTarget = nil
    if m == tv.fDeferredSelect: tv.fDeferredSelect = nil
    m.fTree = nil
    m.fRow = -1
    dec tv.fCount
    for k in m.fKids: stack.add k
  p.fKids.delete(n.fIdx)
  for j in n.fIdx ..< p.fKids.len: p.fKids[j].fIdx = j
  n.fParent = nil
  if p != tv.fRoot and p.fKids.len == 0 and not p.fLazy:
    p.fExpanded = false
  if tv.fEditNode != nil and tv.fEditNode.fTree == nil:
    tv.fEditNode = nil
    if tv.fEditor.edit != nil: tv.fEditor.edit.visible = false
  if tv.fUpdating == 0: tv.refresh()
  if lostFocus:
    let idx = n.fIdx
    var cand: TreeNode = nil
    if idx < p.fKids.len: cand = p.fKids[idx]
    elif idx > 0: cand = p.fKids[idx - 1]
    elif p != tv.fRoot: cand = p
    tv.fFocus = cand
    tv.fAnchor = cand
    if cand != nil and (not tv.fMulti or tv.fSel.len == 0): tv.fSel.incl cand
    tv.touch()
    if cand != nil and cand.fRow >= 0: tv.makeRowVisible(cand.fRow)
    tv.notifyChange(ver)
  else:
    if tv.fUpdating == 0: tv.scrollBy(0, 0)
    tv.notifyChange(ver)                 # a selected node may have gone

proc delete*(n: TreeNode) =
  ## Removes `n` and its subtree from the tree.
  let tv = n.fTree
  if tv == nil: return
  tv.detach(n)

proc updateLevels(n: TreeNode, level: int) =
  var stack = @[(n, level)]
  while stack.len > 0:
    let (m, lv) = stack.pop()
    m.fLevel = lv
    for k in m.fKids: stack.add (k, lv + 1)

proc pruneHidden(tv: TreeView) =
  ## Drops hidden nodes from selection and transient state, moving hidden focus
  ## to its nearest visible ancestor (caller refreshes and notifies).
  var gone: seq[TreeNode] = @[]
  for m in tv.fSel:
    if m.fRow < 0: gone.add m
  for m in gone: tv.fSel.excl m
  if gone.len > 0: tv.touch()
  tv.forgetHidden()
  if tv.fFocus != nil and tv.fFocus.fRow < 0 and tv.fFocus.fTree == tv:
    var p = tv.fFocus.fParent
    while p != nil and p != tv.fRoot and p.fRow < 0: p = p.fParent
    if p != nil and p != tv.fRoot: tv.fixFocusAfterHide(p)

proc recomputeCheckAncestors(tv: TreeView, start: TreeNode) =
  var p = start
  while p != nil and p != tv.fRoot:
    if p.fKids.len > 0:
      var allOn = true
      var allOff = true
      for k in p.fKids:
        if k.fCheck != cbChecked: allOn = false
        if k.fCheck != cbUnchecked: allOff = false
      p.fCheck = if allOn: cbChecked elif allOff: cbUnchecked else: cbGrayed
    p = p.fParent

proc moveTo*(n: TreeNode, dest: TreeNode, mode: NodeAttachMode) =
  ## Moves `n` (with its subtree, expanded state, data and selection) to a new
  ## place relative to `dest`. Raises `ValueError` when moving a node into
  ## itself or its own subtree, or to a node from another tree.
  let tv = n.fTree
  if tv == nil: return
  if dest != nil and dest.fTree != tv:
    raise newException(ValueError, "destination node belongs to another TreeView")
  var p: TreeNode = nil
  var idx = 0
  case mode
  of naAdd:
    p = if dest == nil: tv.fRoot else: dest.fParent
    idx = p.fKids.len
  of naAddFirst:
    p = if dest == nil: tv.fRoot else: dest.fParent
    idx = 0
  of naAddChild:
    p = if dest == nil: tv.fRoot else: dest
    idx = p.fKids.len
  of naAddChildFirst:
    p = if dest == nil: tv.fRoot else: dest
    idx = 0
  of naInsert:
    p = if dest == nil: tv.fRoot else: dest.fParent
    idx = if dest == nil: 0 else: dest.fIdx
  if p == n or n.isAncestorOf(p):
    raise newException(ValueError, "cannot move a tree node into itself or its subtree")
  if mode == naInsert and dest == n: return
  let oldP = n.fParent
  let oldIdx = n.fIdx
  if p == oldP and oldIdx < idx: dec idx
  if p == oldP and oldIdx == idx: return
  oldP.fKids.delete(oldIdx)
  for j in oldIdx ..< oldP.fKids.len: oldP.fKids[j].fIdx = j
  if oldP != tv.fRoot and oldP.fKids.len == 0 and not oldP.fLazy:
    oldP.fExpanded = false
  n.fParent = p
  p.fKids.insert(n, idx)
  for j in idx ..< p.fKids.len: p.fKids[j].fIdx = j
  let newLevel = p.fLevel + 1
  if n.fLevel != newLevel: updateLevels(n, newLevel)
  if tv.fPropagate and oldP != p:
    tv.recomputeCheckAncestors(oldP)
    tv.recomputeCheckAncestors(p)
  if tv.fUpdating > 0:
    tv.fRowsDirty = true
    tv.fPruneSel = true
  else:
    let ver = tv.fVer
    tv.rebuildRows()
    tv.refresh()
    tv.pruneHidden()
    tv.notifyChange(ver)

proc sortKids(p: TreeNode, cmp: TreeNodeCompare, recurse: bool): bool =
  ## Sorts `p.fKids` stably; never forces lazy/virtual nodes to expand.
  var changed = false
  if p.fKids.len > 1:
    let before = p.fKids
    p.fKids.sort(proc(a, b: TreeNode): int = cmp(a, b))
    for i in 0 ..< p.fKids.len:
      if p.fKids[i] != before[i]:
        changed = true
        break
    if changed:
      for i in 0 ..< p.fKids.len: p.fKids[i].fIdx = i
  if recurse:
    for k in p.fKids:
      if k.fKids.len > 0:
        if sortKids(k, cmp, true): changed = true
  result = changed

proc applySort(tv: TreeView, root: TreeNode, cmp: TreeNodeCompare, recurse: bool) =
  if tv == nil or cmp == nil: return
  let selRow = if tv.fFocus != nil and tv.fFocus.fRow >= 0: tv.fFocus.fRow else: -1
  let ih = tv.itemHeight
  let offsetY = if selRow >= 0: float64(selRow) * float64(ih) - tv.scrollPosY else: 0.0
  if not sortKids(root, cmp, recurse): return
  if tv.fUpdating > 0:
    tv.fRowsDirty = true
  else:
    tv.rebuildRows()
    tv.refresh()
    if selRow >= 0 and tv.fFocus != nil and tv.fFocus.fRow >= 0:
      tv.scrollTo(tv.scrollPosX, float64(tv.fFocus.fRow) * float64(ih) - offsetY)

proc customSort*(tv: TreeView, cmp: TreeNodeCompare, recurse = true) =
  ## Sorts the tree's nodes stably with `cmp` (does not expand lazy nodes).
  tv.applySort(tv.fRoot, cmp, recurse)

proc alphaSort*(tv: TreeView, recurse = true) =
  ## Sorts the tree's nodes alphabetically (case-insensitive, stable).
  tv.customSort(proc(a, b: TreeNode): int = cmpIgnoreCase(a.fText, b.fText), recurse)

proc customSort*(n: TreeNode, cmp: TreeNodeCompare, recurse = true) =
  ## Sorts the children of `n` stably with `cmp` (does not expand lazy nodes).
  if n == nil or n.fTree == nil: return
  n.fTree.applySort(n, cmp, recurse)

proc alphaSort*(n: TreeNode, recurse = true) =
  ## Sorts the children of `n` alphabetically (case-insensitive, stable).
  n.customSort(proc(a, b: TreeNode): int = cmpIgnoreCase(a.fText, b.fText), recurse)

proc clear*(n: TreeNode) =
  ## Removes all children of `n`.
  let tv = n.fTree
  if tv == nil: return
  if n.fKids.len == 0: return
  tv.forgetDrawn()
  tv.beginUpdate()
  let ver = tv.fVer
  # Drop focus / anchor / selection once, up front (not per removed node);
  # onChange then fires once at endUpdate.
  if n == tv.fRoot:
    if tv.fFocus != nil or tv.fAnchor != nil or tv.fSel.len > 0:
      tv.fFocus = nil
      tv.fAnchor = nil
      tv.fSel.clear()
      tv.touch()
  else:
    var changed = false
    if tv.fFocus != nil and n.isAncestorOf(tv.fFocus):
      tv.fFocus = n
      changed = true
    if tv.fAnchor != nil and n.isAncestorOf(tv.fAnchor):
      tv.fAnchor = n
    if tv.fSel.len > 0:
      var gone: seq[TreeNode]
      for m in tv.fSel:
        if n.isAncestorOf(m): gone.add m
      for m in gone: tv.fSel.excl m
      if gone.len > 0: changed = true
    if changed:
      if tv.fFocus == n and (not tv.fMulti or tv.fSel.len == 0): tv.fSel.incl n
      tv.touch()
  tv.fHot = nil
  while n.fKids.len > 0: tv.detach(n.fKids[^1])
  tv.notifyChange(ver)
  tv.endUpdate()

proc `[]`*(it: TreeItems, i: int): TreeNode = it.tv.fRoot.child(i)
  ## Top-level node `i`.
proc topCount*(it: TreeItems): int = it.tv.fRoot.fKids.len
proc top*(it: TreeItems, i: int): TreeNode = it.tv.fRoot.child(i)
proc count*(it: TreeItems): int = it.tv.fCount
proc len*(it: TreeItems): int = it.tv.fCount

proc addChild*(it: TreeItems, parent: TreeNode, text: string): TreeNode {.discardable.} =
  ## Appends a child to `parent` (nil: a new top-level node).
  let p = if parent == nil: it.tv.fRoot else: parent
  it.tv.attach(p, p.fKids.len, text)

proc add*(it: TreeItems, sibling: TreeNode, text: string): TreeNode {.discardable.} =
  ## Adds a node right after `sibling` on its level (nil: last top-level node).
  if sibling == nil or sibling.fTree != it.tv:
    return it.tv.attach(it.tv.fRoot, it.tv.fRoot.fKids.len, text)
  it.tv.attach(sibling.fParent, sibling.fIdx + 1, text)

proc insert*(it: TreeItems, sibling: TreeNode, text: string): TreeNode {.discardable.} =
  ## Inserts a node right before `sibling` on its level (nil: first top-level).
  if sibling == nil or sibling.fTree != it.tv:
    return it.tv.attach(it.tv.fRoot, 0, text)
  it.tv.attach(sibling.fParent, sibling.fIdx, text)

proc delete*(it: TreeItems, n: TreeNode) = n.delete()

proc clear*(it: TreeItems) =
  let tv = it.tv
  tv.fRoot.clear()
  tv.fExtent = 0
  tv.fExtentStale = false
  tv.refresh()
  tv.scrollTo(0, 0)

proc find*(it: TreeItems, text: string): TreeNode =
  ## First node (depth first) whose text equals `text`.
  var stack = @[(it.tv.fRoot, 0)]
  while stack.len > 0:
    let (p, i) = stack[^1]
    if i >= p.fKids.len:
      stack.setLen(stack.len - 1)
      continue
    stack[^1][1] = i + 1
    let k = p.fKids[i]
    if k.fText == text: return k
    if k.fKids.len > 0: stack.add (k, 0)

iterator topNodes*(it: TreeItems): TreeNode =
  for n in it.tv.fRoot.fKids: yield n

# ----------------------------------------------------------------- checks

proc setCheckInternal(tv: TreeView, n: TreeNode, v: CheckBoxState) =
  n.fCheck = v
  if not tv.fPropagate: return
  if v != cbGrayed:
    var stack: seq[TreeNode]
    for k in n.fKids: stack.add k
    while stack.len > 0:
      let m = stack.pop()
      m.fCheck = v
      for k in m.fKids: stack.add k
  tv.recomputeCheckAncestors(n.fParent)

proc `checked=`*(n: TreeNode, v: CheckBoxState) =
  ## Sets the check state from code (propagates like a user toggle when
  ## `propagateChecks`; `onChecked` is not fired).
  if n.fTree == nil or n.fCheck == v: return
  n.fTree.setCheckInternal(n, v)
  n.fTree.invalidate()

proc `checked=`*(n: TreeNode, v: bool) =
  n.checked = if v: cbChecked else: cbUnchecked

proc toggleCheck*(tv: TreeView, n: TreeNode) =
  ## The user toggles the check box of `n` (fires `onChecked`).
  if n == nil or n.fTree != tv: return
  tv.setCheckInternal(n, if n.fCheck == cbChecked: cbUnchecked else: cbChecked)
  tv.invalidate()
  if tv.onChecked != nil: tv.onChecked(tv, n)

# ----------------------------------------------------------------- editing

proc layoutEdit(tv: TreeView) =
  if tv.fEditNode == nil or tv.fEditor.edit == nil: return
  let n = tv.fEditNode
  if n.fRow < 0: return
  let ih = tv.itemHeight
  let y = tv.rowTop(n.fRow, ih)
  let g = tv.geom(n, y, ih)
  let vp = tv.viewport
  let x = g.labelX - 3
  let w = max(g.labelW + 24, 80)
  var vis = rectF(x, y, min(w, max(vp.right - x, 40)), ih).intersect(vp)
  if tv.fColumns.len > 0: vis = vis.intersect(tv.columnRect(0))
  if vis.isEmpty: tv.fEditor.edit.setBounds(-100, -100, 1, 1)
  else: tv.fEditor.edit.setBounds(vis.x, vis.y, vis.w, vis.h)

proc endEdit*(tv: TreeView, cancel = false) =
  ## Ends the in-place edit: commits (`onEdited`) unless `cancel`.
  if tv.fEditNode == nil: return
  let n = tv.fEditNode
  tv.fEditNode = nil
  var txt = tv.fEditor.text
  tv.fEditor.hide(tv)
  if not cancel and n.fTree == tv:
    if tv.onEdited != nil: tv.onEdited(tv, n, txt)
    n.text = txt
  tv.invalidate()

proc beginEdit*(tv: TreeView, n: TreeNode): bool {.discardable.} =
  ## Starts editing the label of `n` (F2). False when read-only, vetoed by
  ## `onEditing`, or the node is not visible.
  if tv.fReadOnly or n == nil or n.fTree != tv or not tv.isEnabled: return false
  if tv.fEditNode != nil: tv.endEdit()
  if not tv.ensureVisible(n) or n.fRow < 0: return false
  var allow = true
  if tv.onEditing != nil: tv.onEditing(tv, n, allow)
  if not allow: return false
  tv.dismissHint()
  tv.makeRowVisible(n.fRow)
  tv.fEditor.ensure(tv, proc(cancel: bool) = tv.endEdit(cancel))
  tv.fEditor.edit.font = tv.nodeFont(n)
  tv.fEditNode = n
  tv.layoutEdit()
  tv.fEditor.show(n.fText)
  tv.invalidate()
  true

proc beginEdit*(n: TreeNode): bool {.discardable.} =
  if n.fTree == nil: false else: n.fTree.beginEdit(n)

proc `readOnly=`*(tv: TreeView, v: bool) =
  tv.fReadOnly = v
  if v: tv.endEdit(cancel = true)

# ----------------------------------------------------------------- columns

func subItems*(n: TreeNode): lent seq[string] = n.fSubs
proc `subItems=`*(n: TreeNode, v: seq[string]) =
  ## The texts of the columns after the first.
  n.fSubs = v
  n.invalidateTree()

func columnText*(n: TreeNode, col: int): string =
  ## Column 0 is `text`, column k is `subItems[k - 1]`.
  if col <= 0: n.fText
  elif col - 1 < n.fSubs.len: n.fSubs[col - 1]
  else: ""

proc setColumnText*(n: TreeNode, col: int, v: string) =
  ## Changes one cell; missing cells before it become empty.
  if col <= 0:
    n.text = v
    return
  if n.fSubs.len < col: n.fSubs.setLen(col)
  n.fSubs[col - 1] = v
  n.invalidateTree()

func columns*(tv: TreeView): TreeColumns = TreeColumns(tv: tv)
func len*(l: TreeColumns): int = l.tv.fColumns.len
func count*(l: TreeColumns): int = l.tv.fColumns.len
func `[]`*(l: TreeColumns, i: int): TreeColumn =
  if i in 0 ..< l.tv.fColumns.len: l.tv.fColumns[i] else: nil
iterator items*(l: TreeColumns): TreeColumn =
  for c in l.tv.fColumns: yield c

func index*(c: TreeColumn): int =
  if c.fTree == nil: -1 else: c.fTree.fColumns.find(c)
func caption*(c: TreeColumn): string = c.fCaption
func width*(c: TreeColumn): float32 = c.fWidth
func alignment*(c: TreeColumn): HAlign = c.fAlignment

proc `caption=`*(c: TreeColumn, v: string) =
  c.fCaption = v
  if c.fTree != nil: c.fTree.invalidate()
proc `alignment=`*(c: TreeColumn, v: HAlign) =
  ## Of the cells and the caption; the tree in column 0 always starts at the left.
  c.fAlignment = v
  if c.fTree != nil: c.fTree.invalidate()
proc `width=`*(c: TreeColumn, v: float32) =
  var w = max(v, max(c.minWidth, 8))
  if c.maxWidth > 0: w = min(w, c.maxWidth)
  if w == c.fWidth: return
  c.fWidth = w
  if c.fTree != nil: c.fTree.refresh()

proc showBorderCursor(tv: TreeView, on: bool) =
  if on == tv.fOnBorder: return
  tv.fOnBorder = on
  if on:
    tv.fOldCursor = tv.cursor
    tv.cursor = crSizeWE
  else: tv.cursor = tv.fOldCursor

proc headerReset(tv: TreeView) =
  tv.showBorderCursor(false)
  tv.fHdrHot = -1
  tv.fHdrDown = -1
  tv.fResizeCol = -1

proc add*(l: TreeColumns, caption = "", width = DefaultColumnWidth,
          alignment = taLeft): TreeColumn {.discardable.} =
  result = TreeColumn(fTree: l.tv, fCaption: caption, fWidth: max(width, MinColumnWidth),
                      minWidth: MinColumnWidth, fAlignment: alignment, resizable: true)
  l.tv.fColumns.add result
  l.tv.refresh()

proc delete*(l: TreeColumns, i: int) =
  ## Removes a column; the texts of the nodes stay as they are.
  let tv = l.tv
  if i notin 0 ..< tv.fColumns.len: return
  tv.headerReset()
  tv.fColumns[i].fTree = nil
  tv.fColumns.delete(i)
  if tv.fSortCol == i: tv.fSortCol = -1
  elif tv.fSortCol > i: dec tv.fSortCol
  if tv.fColumns.len == 0: tv.fExtentStale = true
  tv.refresh()

proc allNodes(tv: TreeView): seq[TreeNode]

proc move*(l: TreeColumns, from0, to0: int) =
  ## Moves a column with the texts under it and the sort arrow. The texts that
  ## come first become the labels of the tree.
  let tv = l.tv
  let n = tv.fColumns.len
  if from0 notin 0 ..< n or to0 notin 0 ..< n or from0 == to0: return
  tv.headerReset()
  tv.endEdit(cancel = true)
  for node in tv.allNodes:
    if node.fSubs.len < n - 1: node.fSubs.setLen(n - 1)
    var cells = @[node.fText] & node.fSubs
    let c = cells[from0]
    cells.delete(from0)
    cells.insert(c, to0)
    node.fText = cells[0]
    node.fSubs = cells[1 .. ^1]
  let sorted = if tv.fSortCol in 0 ..< n: tv.fColumns[tv.fSortCol] else: nil
  let c = tv.fColumns[from0]
  tv.fColumns.delete(from0)
  tv.fColumns.insert(c, to0)
  if sorted != nil: tv.fSortCol = tv.fColumns.find(sorted)
  tv.fExtentStale = true
  tv.refresh()

proc `showHeader=`*(tv: TreeView, v: bool) =
  if v == tv.fShowHeader: return
  tv.fShowHeader = v
  tv.headerReset()
  tv.refresh()
proc `gridLines=`*(tv: TreeView, v: bool) = tv.fGridLines = v; tv.invalidate()
proc `sortColumn=`*(tv: TreeView, v: int) = tv.fSortCol = v; tv.invalidate()
proc `sortOrder=`*(tv: TreeView, v: SortOrder) = tv.fSortOrder = v; tv.invalidate()

proc sortByColumn*(tv: TreeView, col: int, order = soAscending) =
  ## Sorts the children of every node by the text of a column (letter case does
  ## not count) and shows the arrow on it. Handy in `onColumnClick`.
  tv.fSortCol = col
  tv.fSortOrder = order
  if order == soNone: tv.invalidate()
  else:
    tv.customSort(proc(a, b: TreeNode): int =
      result = cmpIgnoreCase(a.columnText(col), b.columnText(col))
      if order == soDescending: result = -result)
    tv.invalidate()

proc headerRect(tv: TreeView): RectF = rectF(1, 1, max(tv.width - 2, 0), tv.headerHeight)

proc columnAtX(tv: TreeView, px: float32): int =
  let vp = tv.viewport
  result = -1
  if px < vp.x or px >= vp.right: return
  var x = vp.x - tv.scrollPos.x
  for k, c in tv.fColumns:
    x += c.fWidth
    if px < x: return k

proc columnAt*(tv: TreeView, p: PointF): int =
  ## The column whose header is under `p` (client coordinates), -1 for none.
  if tv.headerRect.contains(p): tv.columnAtX(p.x) else: -1

proc columnBorderAt*(tv: TreeView, p: PointF): int =
  ## The resizable column whose right border is under `p` in the header, -1 for none.
  let vp = tv.viewport
  result = -1
  if not tv.headerRect.contains(p) or p.x < vp.x or p.x > vp.right: return
  var x = vp.x - tv.scrollPos.x
  for k, c in tv.fColumns:
    x += c.fWidth
    if abs(p.x - x) <= BorderGrab and c.resizable: return k

proc autoFitColumn*(tv: TreeView, index: int) =
  ## Makes a column as wide as its caption and texts, within `minWidth` and
  ## `maxWidth`. With more than 500 rows only those around the view count.
  if index notin 0 ..< tv.fColumns.len: return
  tv.prepareMeasure()
  var w = ceil(tv.textWidth(tv.fColumns[index].fCaption, tv.font.bold)) + 2 * CellPad
  if index == tv.fSortCol and tv.fSortOrder != soNone: w += SortArrowRoom
  var lo = 0
  var hi = tv.fRows.len
  if hi > MaxAutoFitRows:
    lo = max(tv.firstFullRow - 50, 0)
    hi = min(tv.lastFullRow + 51, hi)
  for i in lo ..< hi:
    let n = tv.fRows[i]
    w = max(w, if index == 0: tv.rowExtent(n)
               else: ceil(tv.textWidth(n.columnText(index), tv.font)) + 2 * CellPad)
  tv.fColumns[index].width = max(w, MinColumnWidth)

proc isDrawnPlain(tv: TreeView, n: TreeNode, col: int): bool =
  if tv.onCustomDrawItem != nil and n in tv.fOwnRows: return false
  col == 0 or tv.onCustomDrawSubItem == nil or (n, col) notin tv.fOwnCells

proc cellHint(tv: TreeView, n: TreeNode, col: int): string =
  ## The text of a cell of column 1 and up when it does not fit. Not when custom
  ## drawing replaced it.
  if not tv.isDrawnPlain(n, col): return ""
  let text = n.columnText(col)
  let r = tv.columnRect(col)
  let room = min(r.right, tv.viewport.right) - max(r.x, tv.viewport.x) - 2 * CellPad
  if '\n' in text or tv.textWidth(text, tv.font) > room + 0.5'f32: text else: ""

proc headerDown(tv: TreeView, p: PointF, double: bool): bool =
  ## The left button in the header; false below it.
  if not tv.headerRect.contains(p): return false
  let border = tv.columnBorderAt(p)
  if border < 0: tv.fHdrDown = tv.columnAt(p)
  elif double:
    let c = tv.fColumns[border]
    let before = c.fWidth
    tv.autoFitColumn(border)
    if c.fWidth != before and tv.onColumnResize != nil: tv.onColumnResize(tv, c)
  else:
    tv.fResizeCol = border
    tv.fResizeX0 = p.x
    tv.fResizeW0 = tv.fColumns[border].fWidth
  tv.invalidate()
  true

proc headerMove(tv: TreeView, p: PointF, pressed: bool) =
  if tv.fResizeCol >= 0:
    if pressed:
      let c = tv.fColumns[tv.fResizeCol]
      let before = c.fWidth
      c.width = tv.fResizeW0 + p.x - tv.fResizeX0
      if c.fWidth != before and tv.onColumnResize != nil: tv.onColumnResize(tv, c)
    else: tv.fResizeCol = -1
  let hot = if tv.fResizeCol >= 0: -1 else: tv.columnAt(p)
  if hot != tv.fHdrHot:
    tv.fHdrHot = hot
    tv.invalidate()
  tv.showBorderCursor(tv.fResizeCol >= 0 or tv.columnBorderAt(p) >= 0)

proc headerUp(tv: TreeView, p: PointF) =
  let k = tv.fHdrDown
  tv.fHdrDown = -1
  tv.fResizeCol = -1
  tv.showBorderCursor(tv.columnBorderAt(p) >= 0)
  if k < 0: return
  tv.invalidate()
  if tv.columnAt(p) == k and tv.onColumnClick != nil: tv.onColumnClick(tv, tv.fColumns[k])

# ---------------------------------------------------------- property setters

proc `images=`*(tv: TreeView, v: ImageList) =
  tv.fImages.attach(v, proc() =          # repaint / re-measure on list changes
    tv.fExtentStale = true
    tv.refresh()
    tv.invalidate())
  tv.fExtentStale = true
  tv.refresh()
method releaseResources*(tv: TreeView) =
  tv.dismissHint()
  tv.forgetDrawn()
  tv.fSlow.free()
  tv.images = nil
  procCall releaseResources(ScrollingControl(tv))
proc `indent=`*(tv: TreeView, v: float32) =
  tv.fIndent = max(v, 8)
  tv.fExtentStale = true
  tv.refresh()
proc `itemHeight=`*(tv: TreeView, v: float32) =
  tv.fItemHeight = max(v, 0)
  tv.refresh()
proc `showLines=`*(tv: TreeView, v: bool) = tv.fShowLines = v; tv.invalidate()
proc `showRoot=`*(tv: TreeView, v: bool) =
  tv.fShowRoot = v
  tv.fExtentStale = true
  tv.refresh()
proc `showButtons=`*(tv: TreeView, v: bool) = tv.fShowButtons = v; tv.invalidate()
proc `rowSelect=`*(tv: TreeView, v: bool) = tv.fRowSelect = v; tv.invalidate()
proc `hideSelection=`*(tv: TreeView, v: bool) = tv.fHideSel = v; tv.invalidate()
proc `checkboxes=`*(tv: TreeView, v: bool) =
  tv.fCheckboxes = v
  tv.fExtentStale = true
  tv.refresh()
proc `propagateChecks=`*(tv: TreeView, v: bool) = tv.fPropagate = v
proc `showClippedHints=`*(tv: TreeView, v: bool) =
  if tv.fShowClippedHints == v: return
  tv.fShowClippedHints = v
  if not v: tv.dismissHint()

proc nodeHint*(tv: TreeView, n: TreeNode): string =
  ## Full text for `n` when clipped by the viewport edge ("" otherwise, and when
  ## custom drawing replaced it).
  result = ""
  if not tv.fShowClippedHints or n == nil or n.fTree != tv or n.fRow < 0: return
  if n.fText.len == 0 or not tv.isDrawnPlain(n, 0): return
  let vp = tv.viewport
  let ih = tv.itemHeight
  let g = tv.geom(n, tv.rowTop(n.fRow, ih), ih)
  let startX = g.labelX + LabelPad
  if '\n' in n.fText or startX < vp.x:
    return n.fText
  let edge = if tv.fColumns.len > 0: min(vp.right, tv.columnRect(0).right) else: vp.right
  let availW = max(edge - startX, 0'f32)
  let nf = tv.nodeFont(n)
  let clipped =
    if availW <= 0: true
    elif tv.canMeasure:
      let ctx = tv.renderCtx
      ctx.measureDevice(n.fText, nf).w > availW * ctx.scale + 0.5'f32
    else:
      tv.textWidth(n.fText, nf) > availW
  if clipped: result = n.fText

method hasKeyboardHint*(tv: TreeView): bool = tv.fShowClippedHints

method clippedHint*(tv: TreeView, local: PointF, keyboard: bool): tuple[text: string, anchor: RectF] =
  result = ("", rectF(0, 0, 0, 0))
  if not tv.fShowClippedHints or tv.isEditing: return
  let n = if keyboard: tv.fFocus else: tv.nodeAt(local)
  if n == nil or n.fRow < 0: return
  let col = if keyboard: -1 else: tv.columnAtX(local.x)
  if col > 0:
    result.text = tv.cellHint(n, col)
    let cr = tv.columnRect(col)
    result.anchor = rectF(cr.x, tv.rowTop(n.fRow, tv.itemHeight), cr.w,
                          tv.itemHeight).intersect(tv.viewport)
    return
  result.anchor = tv.labelRect(n).intersect(tv.viewport)
  if not result.anchor.isEmpty: result.text = tv.nodeHint(n)

# ---------------------------------------------------------------- user input

proc cancelSlow(tv: TreeView) =
  tv.fSlowNode = nil
  tv.fSlow.cancel()

proc armSlow(tv: TreeView, n: TreeNode) =
  tv.fSlowNode = n
  tv.fSlow.arm(tv.slowClickDelay, proc() =
    let m = tv.fSlowNode
    tv.fSlowNode = nil
    if m != nil and m == tv.fFocus and m.fTree == tv and tv.focused:
      tv.beginEdit(m))

method canFocus*(tv: TreeView): bool = tv.isVisible and tv.isEnabled

method doMouseEnter*(tv: TreeView) =
  tv.fMouseIn = true
  procCall doMouseEnter(Control(tv))

method doMouseLeave*(tv: TreeView) =
  tv.fMouseIn = false
  tv.hotUpdate()
  if tv.fHdrHot >= 0:
    tv.fHdrHot = -1
    tv.invalidate()
  if tv.fResizeCol < 0: tv.showBorderCursor(false)
  procCall doMouseLeave(Control(tv))

proc applyClick(tv: TreeView, n: TreeNode, shift: ShiftState) =
  if tv.fMulti and tv.fExtended:
    if ssShift in shift and tv.fAnchor != nil: tv.selectNode(n, shRange)
    elif ssCtrl in shift: tv.selectNode(n, shToggle)
    else: tv.selectNode(n, shReplace)
  elif tv.fMulti and ssCtrl in shift: tv.selectNode(n, shToggle)
  else: tv.selectNode(n, shReplace)

method doMouseDown*(tv: TreeView, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  tv.cancelSlow()
  tv.dismissHint()
  tv.fDownNode = nil
  tv.fDeferredSelect = nil
  if button == mbLeft and tv.headerDown(pointF(x, y), ssDouble in shift): discard
  elif button in {mbLeft, mbRight}:
    let (n, part) = tv.hitTestAt(pointF(x, y))
    if n != nil:
      tv.fDownNode = n
      tv.fDownPart = part
      case part
      of thButton:
        if button == mbLeft and ssDouble notin shift:
          if n.fExpanded: tv.doCollapse(n) else: tv.doExpand(n)
      of thCheck:
        if button == mbLeft: tv.toggleCheck(n)
      of thIcon, thLabel, thRow:
        if part != thRow or tv.fRowSelect:
          if button == mbRight:
            if not tv.isSelected(n):
              tv.applyClick(n, {})
          elif tv.dragMode == dmAutomatic and tv.fMulti and tv.fSel.len > 1 and
               tv.isSelected(n) and shift * {ssShift, ssCtrl, ssDouble} == {}:
            tv.fDeferredSelect = n
          else:
            let wasOnly = n == tv.fFocus and tv.fSel.len == 1 and
                          shift * {ssShift, ssCtrl, ssDouble} == {} and
                          part == thLabel
            tv.applyClick(n, shift)
            if wasOnly and not tv.fReadOnly: tv.armSlow(n)
      else: discard
  procCall doMouseDown(Control(tv), button, shift, x, y)

method doMouseUp*(tv: TreeView, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if button == mbLeft and tv.fDeferredSelect != nil:
    let n = tv.fDeferredSelect
    tv.fDeferredSelect = nil
    if n.fTree == tv and n.fRow >= 0 and tv.nodeAt(pointF(x, y)) == n:
      tv.applyClick(n, {})
  if button == mbLeft: tv.headerUp(pointF(x, y))
  procCall doMouseUp(Control(tv), button, shift, x, y)

method captureLost*(tv: TreeView) =
  tv.fDeferredSelect = nil
  tv.headerReset()
  if tv.headerHeight > 0: tv.invalidate()
  procCall captureLost(Control(tv))

method dragStartsAt*(tv: TreeView, x, y: float32): bool =
  let (_, part) = tv.hitTestAt(pointF(x, y))
  result = part in {thIcon, thLabel} or (tv.fRowSelect and part == thRow)

method dragOver*(tv: TreeView, source: Control, x, y: float32, state: DragState,
                 accept: var bool) =
  let wasDragging = source != nil and dragSource() == source
  procCall dragOver(Control(tv), source, x, y, state, accept)
  if state == dsDragLeave or not accept or not tv.isVisible or
     (wasDragging and dragSource() != source):
    tv.dropTarget = nil
  else:
    tv.dropTarget = tv.nodeAt(pointF(x, y))

method dragDrop*(tv: TreeView, source: Control, x, y: float32) =
  try:
    procCall dragDrop(Control(tv), source, x, y)
  finally:
    tv.dropTarget = nil

method doDblClick*(tv: TreeView) =
  tv.cancelSlow()
  let n = tv.fDownNode
  if n != nil and n.fTree == tv and
     (tv.fDownPart in {thIcon, thLabel} or (tv.fRowSelect and tv.fDownPart == thRow)) and
     n.hasChildren:
    if n.fExpanded: tv.doCollapse(n) else: tv.doExpand(n)
  procCall doDblClick(Control(tv))

method doMouseMove*(tv: TreeView, shift: ShiftState, x, y: float32) =
  tv.fMouseIn = true
  tv.fMouseY = y
  tv.hotUpdate()
  if tv.fColumns.len > 0: tv.headerMove(pointF(x, y), ssLeft in shift)
  procCall doMouseMove(Control(tv), shift, x, y)

proc moveFocus(tv: TreeView, n: TreeNode, shift: ShiftState) =
  if n == nil: return
  if tv.fMulti and tv.fExtended:
    if ssShift in shift: tv.selectNode(n, shRange)
    elif ssCtrl in shift: tv.selectNode(n, shFocusOnly)
    else: tv.selectNode(n, shReplace)
  elif tv.fMulti and ssCtrl in shift: tv.selectNode(n, shFocusOnly)
  else: tv.selectNode(n, shReplace)

proc typeAhead(tv: TreeView, ch: char) =
  let cur = if tv.fFocus != nil and tv.fFocus.fRow >= 0: tv.fFocus.fRow else: -1
  let i = tv.fType.search(ch, cur, tv.fRows.len,
                          proc(i: int): string = tv.fRows[i].fText)
  if i >= 0: tv.moveFocus(tv.fRows[i], {})

proc focusRow(tv: TreeView): int =
  if tv.fFocus != nil: tv.fFocus.fRow else: -1

method doKeyDown*(tv: TreeView, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Control(tv), key, shift)
  tv.fSkipPress = false
  if key == Key(0) or not tv.isEnabled or tv.fEditNode != nil: return
  tv.cancelSlow()
  if shift * {ssAlt} != {}: return
  let n = tv.fRows.len
  let fr = tv.focusRow
  let target = rowNavTarget(key, fr, n, tv.firstFullRow, tv.lastFullRow)
  if target != NotNav:
    key = Key(0)
    if n > 0: tv.moveFocus(tv.fRows[clampRow(target, n)], shift)
    return
  let f = tv.fFocus
  if key == keyLeft and f != nil and f.fTree == tv:
    key = Key(0)
    if f.fExpanded and f.fKids.len > 0: tv.doCollapse(f)
    elif f.parent != nil: tv.moveFocus(f.parent, {})
  elif key == keyRight and f != nil and f.fTree == tv:
    key = Key(0)
    if f.hasChildren and not f.fExpanded: tv.doExpand(f)
    elif f.fExpanded and f.fKids.len > 0: tv.moveFocus(f.fKids[0], {})
  elif shift * {ssCtrl, ssSuper} != {} and
       key in ['*'.key, KeyKpMultiply, '+'.key, KeyKpPlus, '-'.key, KeyKpMinus]:
    discard                            # Ctrl/Super combinations belong to the application
  elif (key == '*'.key or key == KeyKpMultiply) and f != nil:
    key = Key(0)
    tv.fSkipPress = true               # the text event of this key is not repeated
    f.expand(recursive = true)
  elif (key == '+'.key or key == KeyKpPlus) and f != nil:
    key = Key(0)
    tv.fSkipPress = true
    tv.doExpand(f)
  elif (key == '-'.key or key == KeyKpMinus) and f != nil:
    key = Key(0)
    tv.fSkipPress = true
    tv.doCollapse(f)
  elif key == keyF2 and f != nil and not tv.fReadOnly:
    key = Key(0)
    tv.beginEdit(f)
  elif key == keySpace and f != nil and
       (tv.fCheckboxes or (tv.fMulti and (ssCtrl in shift or not tv.fExtended))):
    key = Key(0)
    if tv.fMulti and (ssCtrl in shift or not tv.fCheckboxes): tv.selectNode(f, shToggle)
    else: tv.toggleCheck(f)
  elif tv.fMulti and tv.fExtended and ssCtrl in shift and key == 'a'.key:
    key = Key(0)
    tv.selectAll()
  else:
    let ch = tv.fType.keyChar(key, shift)
    if ch != '\0':
      key = Key(0)
      tv.typeAhead(ch)

method doKeyPress*(tv: TreeView, text: var string) =
  procCall doKeyPress(Control(tv), text)
  # '*', '+' (typed with Shift on most layouts) arrive as text only
  let f = tv.fFocus
  if tv.fSkipPress:                      # already handled by doKeyDown
    tv.fSkipPress = false
    if text.len == 1 and text[0] in {'*', '+', '-'}: return
  if f == nil or tv.fEditNode != nil or text.len != 1: return
  case text[0]
  of '*': f.expand(recursive = true)
  of '+': tv.doExpand(f)
  of '-': tv.doCollapse(f)
  else: discard

method doExit*(tv: TreeView) =
  tv.cancelSlow()
  tv.fDeferredSelect = nil
  tv.dismissHint()
  tv.invalidate()
  procCall doExit(Control(tv))

# -------------------------------------------------------------------- paint

proc lineColor(t: Theme): Color = t.border

proc hasNext(n: TreeNode): bool =
  n.fParent != nil and n.fIdx + 1 < n.fParent.fKids.len

proc drawLines(tv: TreeView, c: Canvas, n: TreeNode, y, ih: float32) =
  let t = tv.theme
  let lc = lineColor(t)
  let x0 = tv.viewport.x - tv.scrollPos.x + LeftPad
  let ind = tv.fIndent
  let cy = floor(y + ih / 2) + 0.5
  # vertical continuation of the ancestors that have later siblings
  var a = n.fParent
  while a != nil and a != tv.fRoot:
    let col = tv.colOf(a)
    if col >= 0 and a.hasNext:
      let cx = floor(x0 + float32(col) * ind + ind / 2) + 0.5
      c.line(cx, y, cx, y + ih, lc, 1)
    a = a.fParent
  let col = tv.colOf(n)
  if col < 0: return
  let cx = floor(x0 + float32(col) * ind + ind / 2) + 0.5
  let hasPrev = n.fIdx > 0 or n.fParent != tv.fRoot
  let button = tv.fShowButtons and n.hasChildren
  let gap = if button: 7'f32 else: 0'f32
  if hasPrev: c.line(cx, y, cx, cy - gap, lc, 1)
  if n.hasNext: c.line(cx, cy + gap, cx, y + ih, lc, 1)
  c.line(cx + gap, cy, x0 + float32(col + 1) * ind - 2, cy, lc, 1)

proc paintCells(tv: TreeView, c: Canvas, n: TreeNode, row: RectF, st: ItemStates,
                color: Color) =
  ## The cells of column 1 and up of one row.
  let vp = tv.viewport
  var x = row.x + tv.fColumns[0].fWidth
  for k in 1 ..< tv.fColumns.len:
    let col = tv.fColumns[k]
    let cell = rectF(x, row.y, col.fWidth, row.h)
    x += col.fWidth
    if cell.right < vp.x: continue
    if cell.x > vp.right: break
    var def = true
    if tv.onCustomDrawSubItem != nil:
      tv.onCustomDrawSubItem(tv, c, n, k, cell, st, def)
      if not def: tv.fOwnCells.incl (n, k)
    if def and n.columnText(k).len > 0:
      c.textRect(n.columnText(k), tv.font,
                 rectF(cell.x + CellPad, cell.y, max(cell.w - 2 * CellPad, 0), cell.h),
                 color, col.fAlignment, vaCenter)

proc paintHeader(tv: TreeView, c: Canvas, bg: Color) =
  let hr = tv.headerRect
  let vp = tv.viewport
  let fill = tv.headerFill(tv.theme, bg)
  c.pushClip(hr)
  c.fillRect(hr, fill)
  var x = vp.x - tv.scrollPos.x
  c.pushClip(rectF(vp.x, hr.y, vp.w, hr.h))
  for k, col in tv.fColumns:
    let cell = rectF(x, hr.y, col.fWidth, hr.h)
    x += col.fWidth
    if cell.right < vp.x: continue
    if cell.x > vp.right: break
    c.drawHeaderCell(tv, cell, col.fCaption, col.fAlignment, fill,
                     if tv.fHdrDown == k and tv.fHdrHot == k: hcPressed
                     elif tv.fHdrHot == k and tv.fHdrDown < 0: hcHot
                     else: hcNormal,
                     if k == tv.fSortCol: tv.fSortOrder else: soNone)
  c.popClip()
  c.popClip()
  c.fillRect(rectF(hr.x, hr.bottom - 1, hr.w, 1), tv.theme.border)

method paint*(tv: TreeView, c: Canvas) =
  let t = tv.theme
  let enabled = tv.isEnabled
  let r = tv.clientRect
  let bg = tv.fieldFill(t, enabled)
  c.fillFrame(r, t, tv.fBorder, bg)
  let vp = tv.viewport
  let ih = tv.itemHeight
  let focused = tv.focused
  let n = tv.fRows.len
  tv.forgetDrawn()
  c.pushClip(vp)
  let first = max(int(floor(tv.scrollPosY / float64(ih))), 0)
  let last = min(int(ceil((tv.scrollPosY + float64(vp.h)) / float64(ih))), n)
  let rad = max(t.radius - 1, 2)
  for i in first ..< last:
    let node = tv.fRows[i]
    let y = tv.rowTop(i, ih)
    let g = tv.geom(node, y, ih)
    var st: ItemStates
    let sel = node in tv.fSel
    if sel and (focused or not tv.fHideSel): st.incl isSelected
    if focused and node == tv.fFocus: st.incl isFocused
    if node == tv.fHot: st.incl isHot
    if not enabled: st.incl isDisabled
    let row = rectF(vp.x - tv.scrollPos.x, y, max(vp.w, tv.contentSize.w), ih)
    var box =
      if tv.fRowSelect: rectF(row.x + 2, y + 1, row.w - 4, ih - 2)
      else: rectF(g.selX, y + 1, max(g.labelX + g.labelW - g.selX, 0), ih - 2)
    if tv.fColumns.len > 0 and not tv.fRowSelect: box = box.intersect(tv.columnRect(0))
    let isDrop = node == tv.fDropTarget
    if isSelected in st:
      c.fillRoundRect(box, rad, if focused and enabled: t.selection
                                else: t.selectionInactive)
    elif isDrop:
      c.fillRoundRect(box, rad, t.accent.withAlpha(38))
    elif isHot in st:
      c.fillRoundRect(box, rad, tv.rowHover(t, bg))
    if isDrop:
      c.strokeRoundRect(box, rad, t.accent, 2)
    elif isFocused in st and tv.fMulti:
      c.strokeRoundRect(box, rad, t.focusRing, 1)
    var def = true
    if tv.onCustomDrawItem != nil:
      tv.onCustomDrawItem(tv, c, node, row, st, def)
      if not def: tv.fOwnRows.incl node
    if not def: continue
    if tv.fColumns.len > 0:
      tv.paintCells(c, node, row, st,
                    if isDisabled in st: t.textDisabled
                    elif isSelected in st and focused and tv.fRowSelect: t.selectionText
                    elif tv.hasFontColor: mix(tv.font.color, bg, 0.25'f32)
                    else: legible(t.textMuted, bg))
      c.pushClip(tv.columnRect(0))
    if tv.fShowLines: tv.drawLines(c, node, y, ih)
    let col = if isDisabled in st: t.textDisabled
              elif isSelected in st and focused: t.selectionText
              elif node.fTextColor.a != 0:
                legible(node.fTextColor, if isSelected in st: t.selectionInactive else: bg)
              elif isSelected in st and not tv.ownColor: tv.ink(t, t.selectionInactive)
              else: tv.ink(t, bg)
    if g.expander.w > 0:
      drawChevron(c, pointF(g.expander.x + g.expander.w / 2,
                            g.expander.y + g.expander.h / 2), node.fExpanded,
                  if isDisabled in st: t.textDisabled else: legible(t.textMuted, bg))
    if g.check.w > 0:
      drawCheckGlyph(c, g.check, node.fCheck, t, enabled)
    if g.icon.w > 0:
      let idx = if sel and node.fSelImage >= 0: node.fSelImage else: node.fImage
      tv.fImages.list.draw(c, idx, g.icon.x, g.icon.y, enabled)
    c.textRect(node.fText, tv.nodeFont(node),
               rectF(g.labelX + LabelPad, y, g.labelW - LabelPad, ih), col,
               taLeft, vaCenter)
    if tv.fColumns.len > 0: c.popClip()
  if tv.fGridLines and tv.fColumns.len > 0:
    let gc = t.border.withAlpha(150)
    for i in first ..< last: c.fillRect(rectF(vp.x, tv.rowTop(i + 1, ih) - 1, vp.w, 1), gc)
    for k in 0 ..< tv.fColumns.len:
      let x = tv.columnRect(k).right - 1
      if x >= vp.x and x < vp.right: c.fillRect(rectF(x, vp.y, 1, vp.h), gc)
  c.popClip()
  if tv.headerHeight > 0: tv.paintHeader(c, bg)
  let ring = focused
  c.strokeFrame(r, t, tv.fBorder, if ring: t.focusRing else: t.borderStrong,
                    if ring: t.focusRingWidth else: t.borderWidth)
  procCall paint(Control(tv), c)

# -------------------------------------------------------------------- init

func borderStyle*(x: TreeView): BorderStyle = x.fBorder
proc `borderStyle=`*(x: TreeView, v: BorderStyle) =
  ## `bsSingle` (default): the usual border and focus ring; `bsNone`: none,
  ## so the control can sit flush in a panel.
  if v == x.fBorder: return
  x.fBorder = v
  x.invalidate()

proc initTreeView*(tv: TreeView, owner: Component = nil) =
  tv.initScrollingControl(owner)
  tv.fBorder = bsSingle
  tv.setBounds(0, 0, 200, 220)
  tv.tabStop = true
  tv.fRoot = TreeNode(fTree: tv, fRow: -1, fLevel: -1, fExpanded: true,
                      fImage: -1, fSelImage: -1)
  tv.fSel = initHashSet[TreeNode]()
  tv.fIndent = 19
  tv.fExtended = true
  tv.fShowRoot = true
  tv.fShowButtons = true
  tv.fShowClippedHints = true
  tv.fShowHeader = true
  tv.fSortCol = -1
  tv.headerReset()
  tv.slowClickDelay = 600
  tv.fType = initTypeAhead()
  tv.padding = spacing(1)

proc newTreeView*(parent: Container = nil, left = 0'f32, top = 0'f32,
                  width = -1'f32, height = -1'f32): TreeView {.discardable.} =
  new result
  result.initTreeView(parent)
  result.placeControl(parent, left, top, width, height)

# --------------------------------------------------- design-time text form

proc nodeLines*(tv: TreeView): seq[string] =
  ## The nodes as an outline, one line per node in tree order, indented by
  ## two spaces per level, with a tab before each sub-item (what a form file
  ## stores for `items`).
  proc walk(n: TreeNode, acc: var seq[string]) =
    for k in n.children:
      var line = repeat("  ", k.level) & k.text
      for s in k.fSubs: line.add '\t' & s
      acc.add line
      walk(k, acc)
  walk(tv.fRoot, result)

proc `nodeLines=`*(tv: TreeView, v: seq[string]) =
  ## Replaces all nodes by the outline `v` (see `nodeLines`); a line indented
  ## deeper than its predecessor allows becomes a child of that predecessor.
  tv.beginUpdate()
  tv.items.clear()
  var stack: seq[TreeNode]
  for l in v:
    var depth = 0
    while depth * 2 + 1 < l.len and l[depth * 2] == ' ' and l[depth * 2 + 1] == ' ': inc depth
    let cells = l[depth * 2 .. ^1].split('\t')
    let text = cells[0]
    depth = min(depth, stack.len)
    stack.setLen(depth)
    let n = if depth == 0: tv.items.addChild(nil, text) else: stack[depth - 1].addChild(text)
    n.fSubs = cells[1 .. ^1]
    stack.add n
  tv.endUpdate()

proc allNodes(tv: TreeView): seq[TreeNode] =
  ## Every node in tree order (the order of `nodeLines`).
  proc walk(n: TreeNode, acc: var seq[TreeNode]) =
    for k in n.children:
      acc.add k
      walk(k, acc)
  walk(tv.fRoot, result)

proc itemImages*(tv: TreeView): seq[string] =
  ## The `imageIndex` of each node, in `nodeLines` order, as text (what a form
  ## file stores for `itemImages`); trailing "no image" entries are left out.
  var v: seq[int]
  for n in tv.allNodes: v.add n.imageIndex
  imageIndexLines(v)

proc `itemImages=`*(tv: TreeView, v: seq[string]) =
  ## Sets the image index of every node from `v`; set it after the items.
  let ns = tv.allNodes
  let idx = parseImageIndexLines(v, ns.len)
  for i, n in ns: n.imageIndex = idx[i]

proc itemSelectedImages*(tv: TreeView): seq[string] =
  ## Like `itemImages` for `selectedIndex`.
  var v: seq[int]
  for n in tv.allNodes: v.add n.selectedIndex
  imageIndexLines(v)

proc `itemSelectedImages=`*(tv: TreeView, v: seq[string]) =
  let ns = tv.allNodes
  let idx = parseImageIndexLines(v, ns.len)
  for i, n in ns: n.selectedIndex = idx[i]

proc checkedItems*(tv: TreeView): seq[string] =
  ## The indexes (in `nodeLines` order) of the checked nodes as text (what a
  ## form file stores for `checkedItems`); grayed parents are derived from
  ## their children and not listed.
  var v: seq[int]
  for i, n in tv.allNodes:
    if n.checked == cbChecked: v.add i
  indexLines(v)

proc `checkedItems=`*(tv: TreeView, v: seq[string]) =
  ## Checks exactly the nodes listed in `v`; set it after the items and
  ## `propagateChecks`.
  let ns = tv.allNodes
  let idx = parseIndexLines(v, ns.len)
  for n in ns: n.checked = cbUnchecked
  for i in idx: ns[i].checked = cbChecked

proc nfmMake*(T: typedesc[TreeColumn], parent: TreeView): TreeColumn =
  ## For `loadForm`, see `ListColumn`.
  parent.columns.add()
