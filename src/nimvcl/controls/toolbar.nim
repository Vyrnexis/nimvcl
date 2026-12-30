## `ToolBar` and `ToolButton` (VCL TToolBar / TToolButton).
##
## `ToolBar` is an `alTop` container (autosized in height) that flows its
## buttons left to right in one row. Buttons are created with
## `newToolButton(bar, ...)`; they are `alCustom` children, which the bar
## places itself (vertically centred, in child order, honouring margins). Any
## other control can be put on the bar by setting its `align` to `alCustom`.
##
## `ToolButton`
## * `kind`: `tbsButton` (push), `tbsCheck` (toggles `down`), `tbsSeparator`
##   (blank gap) or `tbsDivider` (a thin vertical line).
## * Content: `caption` (shown unless `showCaption` is false), plus an icon
##   either as `glyph` (a callback that draws into a rectangle, in the given
##   colour), an `image`, or an `imageIndex` into the bar's `images`
##   (`ToolBar.images`, an ImageList; drawn faded when disabled). Glyph wins
##   over image, image over imageIndex.
## * `groupIndex` > 0 puts check buttons into a radio group (siblings with the
##   same index): pressing one releases the others; `allowAllUp` lets the
##   pressed one be released again.
## * `hint` is a plain string property (tooltips are shown by the hint
##   system, not here). Buttons never take keyboard focus (as in the VCL).
## * `onClick` fires after the state change.
## `flat` (ToolBar) draws buttons without a face until hovered (default).
##
## Overflow: when the visible `alCustom` children do not fit the bar's width
## (and `overflowMenu` is on, the default), the ones that do not fit are hidden
## (not drawn, not hit, excluded from tab focus traversal; separators at the
## boundary go too) and a chevron button (>>) is shown at the right end.
## Pressing it (or activating it via keyboard with Enter / Space / Down) opens
## a popup menu: ordinary `ToolButton`s invoke `doClick` (with caption, else
## hint; icon, enabled and checked state). Non-`ToolButton` children use
## `onBuildOverflowMenu` when set; `SegmentedControl` children default to
## radio-checked items via `addSegmentedOverflowItems`. Other non-button
## children without a builder are suppressed so inert entries are never shown.
## When a focused child overflows, focus moves away and is restored when the
## bar widens enough to show it again (unless the user moved focus elsewhere).
## The set is recomputed on every layout, so resizing the bar or changing
## buttons updates it (and closes a stale open menu). `overflowCount` and
## `showOverflowMenu` let code query and open it.

import ../graphics/image
import ../core/[form, popup]
import ./common, ./imagelist, ./menus, ./segmentedcontrol

export image, imagelist

type
  ToolButtonKind* = enum tbsButton, tbsCheck, tbsSeparator, tbsDivider, tbsDropDown
  GlyphProc* = proc(c: Canvas, r: RectF, color: Color)
  OverflowMenuBuilder* = proc(bar: ToolBar, child: Control, menu: PopupMenu): bool
    ## Opt-in callback that adds overflow menu items for a non-`ToolButton`
    ## child. Return `true` if items were added, or `false` to suppress `child`.

  ToolButton* = ref object of ClickableControl
    fKind: ToolButtonKind
    fDown, fAllowAllUp, fShowCaption: bool
    fGroup: int
    fGlyph: GlyphProc
    fImage: Image
    fImageIndex: int
    fDropDownMenu: PopupMenu
    fDropDownOpen: bool
    fArrowHot: bool
    fArrowPressed: bool
    fOverflowed: bool        # hidden by the bar's overflow (set by layout)

  ToolBar* = ref object of Container
    fFlat: bool
    fImages: ImageListRef
    fNextX: float32          # layout cursor: where the next custom child starts
    fOverflowMenu: bool      # chevron instead of clipping (default true)
    fItemIdx: int            # layout: index of the next custom child
    fFirstHidden: int        # layout: custom children from this index are hidden
    fHiddenKids: seq[Control]
    fRestoreFocus: Control
    fRestoreFallback: Control
    fChevron: RectF          # empty (w = 0) when nothing overflows
    fChevHot, fChevDown, fChevOpen: bool
    fMenu: PopupMenu
    onBuildOverflowMenu*: OverflowMenuBuilder
      ## Optional opt-in builder for non-`ToolButton` children that overflow.
      ## Return `true` if items were added for `child`; otherwise the child is
      ## omitted from the overflow menu.

const
  GlyphSize = 16'f32
  BtnPad = 7'f32
  SepWidth = 8'f32
  ChevronWidth = 16'f32
  DropArrowWidth = 14'f32

# -------------------------------------------------------------- ToolButton

func kind*(b: ToolButton): ToolButtonKind = b.fKind
proc `kind=`*(b: ToolButton, v: ToolButtonKind) =
  if v == b.fKind: return
  b.fKind = v
  if v != tbsDropDown:
    b.fDropDownOpen = false
    b.fArrowHot = false
    b.fArrowPressed = false
  b.invalidate()
  b.requestLayout()

func dropDownMenu*(b: ToolButton): PopupMenu = b.fDropDownMenu
  ## Menu opened from the arrow part of a `tbsDropDown` button.

proc `dropDownMenu=`*(b: ToolButton, m: PopupMenu) =
  if m == b.fDropDownMenu: return
  if b.fDropDownMenu != nil:
    b.fDropDownMenu.removeFreeHook(RootRef(b))
  b.fDropDownMenu = m
  if m != nil:
    let btn = b
    m.addFreeHook(RootRef(b), proc() =
      if btn.fDropDownMenu == m:
        btn.fDropDownMenu = nil
        btn.fDropDownOpen = false
        btn.invalidate())
  b.invalidate()

func dropDownOpen*(b: ToolButton): bool = b.fDropDownOpen
  ## Whether the button's `dropDownMenu` is currently open.

func arrowRect*(b: ToolButton): RectF =
  ## Client rectangle of the drop-down arrow part (empty unless `tbsDropDown`).
  if b.fKind == tbsDropDown:
    rectF(max(b.width - DropArrowWidth, 0'f32), 0'f32, DropArrowWidth, b.height)
  else:
    RectF()

proc showDropDown*(b: ToolButton, selectFirst = false): PopupWindow {.discardable.} =
  ## Opens `dropDownMenu` below the button (nil when unavailable or disabled).
  if b.fKind != tbsDropDown or b.fDropDownMenu == nil or not b.isEnabled or not b.isVisible:
    return nil
  b.fDropDownOpen = true
  b.invalidate()
  result = b.fDropDownMenu.popupAt(b, selectFirst)
  if result == nil:
    b.fDropDownOpen = false
    b.invalidate()
  else:
    let prev = result.onClosed
    let btn = b
    result.onClosed = proc(q: PopupWindow) =
      if prev != nil: prev(q)
      btn.fDropDownOpen = false
      btn.fArrowHot = false
      btn.fArrowPressed = false
      btn.invalidate()

method releaseResources*(b: ToolButton) =
  if b.fDropDownMenu != nil:
    b.fDropDownMenu.removeFreeHook(RootRef(b))
    b.fDropDownMenu = nil
  b.fDropDownOpen = false
  procCall releaseResources(Control(b))

func down*(b: ToolButton): bool = b.fDown
proc `down=`*(b: ToolButton, v: bool) =
  ## Sets the pressed state of a check button; pressing a grouped one releases
  ## its group mates.
  if b.fKind != tbsCheck or v == b.fDown: return
  b.fDown = v
  if v and b.fGroup > 0 and b.parent != nil:
    for c in b.parent.children:
      if c != Control(b) and c of ToolButton:
        let o = ToolButton(c)
        if o.fKind == tbsCheck and o.fGroup == b.fGroup and o.fDown:
          o.fDown = false
          o.invalidate()
  b.invalidate()

func groupIndex*(b: ToolButton): int = b.fGroup
proc `groupIndex=`*(b: ToolButton, v: int) = b.fGroup = v
func allowAllUp*(b: ToolButton): bool = b.fAllowAllUp
proc `allowAllUp=`*(b: ToolButton, v: bool) = b.fAllowAllUp = v

func showCaption*(b: ToolButton): bool = b.fShowCaption
proc `showCaption=`*(b: ToolButton, v: bool) =
  b.fShowCaption = v
  b.invalidate()
  b.requestLayout()

func glyph*(b: ToolButton): GlyphProc = b.fGlyph
proc `glyph=`*(b: ToolButton, v: GlyphProc) =
  b.fGlyph = v
  b.invalidate()
  b.requestLayout()

func image*(b: ToolButton): Image = b.fImage
proc `image=`*(b: ToolButton, v: Image) =
  b.fImage = v
  b.invalidate()
  b.requestLayout()

func imageIndex*(b: ToolButton): int = b.fImageIndex
  ## Index into the parent ToolBar's `images` (-1: none).
proc `imageIndex=`*(b: ToolButton, v: int) =
  if v == b.fImageIndex: return
  b.fImageIndex = v
  b.invalidate()
  b.requestLayout()

func barImages(b: ToolButton): ImageList =
  if b.parent != nil and b.parent of ToolBar: ToolBar(b.parent).fImages.list else: nil

func listIcon(b: ToolButton): bool =
  let il = b.barImages
  b.fGlyph == nil and b.fImage == nil and il != nil and il.image(b.fImageIndex) != nil

func hasIcon(b: ToolButton): bool = b.fGlyph != nil or b.fImage != nil or b.listIcon

func iconSize(b: ToolButton): SizeF =
  if b.listIcon: sizeF(b.barImages.width, b.barImages.height)
  else: sizeF(GlyphSize, GlyphSize)

method preferredSize*(b: ToolButton): SizeF =
  let h = b.theme.controlHeight
  case b.fKind
  of tbsSeparator, tbsDivider: sizeF(SepWidth, h)
  else:
    var w = 2 * BtnPad
    let showText = b.fShowCaption and b.caption.len > 0
    if b.hasIcon: w += b.iconSize.w
    if showText:
      if b.hasIcon: w += 5
      w += b.textWidth(b.caption, b.font)
    if b.fKind == tbsDropDown: w += DropArrowWidth
    sizeF(max(w, h), h)

method canFocus*(b: ToolButton): bool = false    # never takes the keyboard focus

method hitTest*(b: ToolButton, p: PointF): bool =
  not b.fOverflowed and b.fKind in {tbsButton, tbsCheck, tbsDropDown}

method doClick*(b: ToolButton) =
  if b.fKind == tbsDropDown:
    if b.fArrowPressed:
      b.fArrowPressed = false
      return
    if b.onClick == nil and b.actionLink == nil:
      discard b.showDropDown()
      return
  if b.fKind == tbsCheck:
    if b.fGroup > 0:
      if not b.fDown: b.down = true
      elif b.fAllowAllUp: b.down = false
    else:
      b.down = not b.fDown
  procCall doClick(Control(b))

method doMouseMove*(b: ToolButton, shift: ShiftState, x, y: float32) =
  if b.fKind == tbsDropDown:
    let hot = b.arrowRect.contains(pointF(x, y))
    if hot != b.fArrowHot:
      b.fArrowHot = hot
      b.invalidate()
  procCall doMouseMove(ClickableControl(b), shift, x, y)

method doMouseLeave*(b: ToolButton) =
  if b.fArrowHot:
    b.fArrowHot = false
    b.invalidate()
  procCall doMouseLeave(ClickableControl(b))

method doMouseDown*(b: ToolButton, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  b.fArrowPressed = false      # an arrow press released elsewhere had no click
  if button == mbLeft and b.fKind == tbsDropDown and b.isEnabled and
     b.arrowRect.contains(pointF(x, y)):
    b.fArrowPressed = true
    discard b.showDropDown()
    return
  procCall doMouseDown(ClickableControl(b), button, shift, x, y)

method doKeyDown*(b: ToolButton, key: var Key, shift: ShiftState) =
  procCall doKeyDown(ClickableControl(b), key, shift)
  if key == Key(0) or b.fKind != tbsDropDown or not b.isEnabled: return
  if (key == keyDown and shift == {ssAlt}) or (key == keyF4 and shift == {}):
    key = Key(0)
    discard b.showDropDown(selectFirst = true)

method paint*(b: ToolButton, c: Canvas) =
  let t = b.theme
  let r = b.clientRect
  if b.fOverflowed or b.fKind == tbsSeparator: return
  if b.fKind == tbsDivider:
    c.line(r.w / 2, 5, r.w / 2, r.h - 5, t.border, 1)
    return
  let en = b.isEnabled
  let st = if b.fDropDownOpen and en: vsPressed else: b.visualState
  let flat = b.parent == nil or not (b.parent of ToolBar) or ToolBar(b.parent).fFlat
  let face = r.inflate(-1)
  let own = b.parent != nil and Control(b.parent).ownColor
  let bar = if own: b.parent.color else: t.surface     # what the button sits on
  if b.fDown and en:
    c.fillRoundRect(face, t.radius, mix(t.surface, t.accent, 0.18))
    c.strokeRoundRect(face, t.radius, mix(t.border, t.accent, 0.6), 1)
    if st == vsHover: c.fillRoundRect(face, t.radius, t.hover.withAlpha(90))
    if st == vsPressed: c.fillRoundRect(face, t.radius, t.pressed.withAlpha(120))
  else:
    let fill =
      if own:
        case st
        of vsNormal: (if flat: clTransparent else: shade(bar, 0.05'f32))
        of vsHover: shade(bar, 0.10'f32)
        of vsPressed: shade(bar, 0.18'f32)
        of vsDisabled: (if flat: clTransparent else: shade(bar, 0.03'f32))
      else: faceColor(t, st, flat)
    if fill.a > 0: c.fillRoundRect(face, t.radius, fill)
    if not flat or st in {vsHover, vsPressed}:
      c.strokeRoundRect(face, t.radius, t.border, 1)
  let col = b.ink(t, bar, en)
  let ar = b.arrowRect
  let mainW = if b.fKind == tbsDropDown: max(r.w - ar.w, 0'f32) else: r.w
  let showText = b.fShowCaption and b.caption.len > 0
  let tw = if showText: b.textWidth(b.caption, b.font) else: 0'f32
  let isz = b.iconSize
  let iconW = if b.hasIcon: isz.w else: 0'f32
  let gap = if b.hasIcon and showText: 5'f32 else: 0'f32
  var x = floor((mainW - (iconW + gap + tw)) / 2)
  if b.hasIcon:
    let ir = rectF(x, floor((r.h - isz.h) / 2), isz.w, isz.h)
    if b.fGlyph != nil: b.fGlyph(c, ir, col)
    elif b.fImage != nil: c.drawImage(b.fImage, ir, alpha = if en: 255'u8 else: DisabledAlpha)
    elif b.listIcon: b.barImages.draw(c, b.fImageIndex, ir.x, ir.y, en)
    x += iconW + gap
  if showText:
    c.textRect(b.caption, b.font, rectF(x, 0, tw + 1, r.h), col, taLeft, vaCenter)
  if b.fKind == tbsDropDown:
    if not flat or st in {vsHover, vsPressed}:
      c.line(ar.x, 4, ar.x, r.h - 4, t.border, 1)
    let cx = ar.x + ar.w / 2
    let cy = ar.y + ar.h / 2
    c.fillPolygon([pointF(cx - 3.5, cy - 1.5), pointF(cx + 3.5, cy - 1.5),
                   pointF(cx, cy + 2.5)], col)
  procCall paint(Control(b), c)

proc initToolButton*(b: ToolButton, owner: Component = nil) =
  b.initControl(owner)
  b.fShowCaption = true
  b.fImageIndex = -1
  b.setBounds(0, 0, currentTheme().controlHeight, currentTheme().controlHeight)
  b.align = alCustom
  b.autoSize = true

proc newToolButton*(parent: Container = nil, caption = "",
                    kind = tbsButton, glyph: GlyphProc = nil,
                    left = 0'f32, top = 0'f32,
                    width = -1'f32, height = -1'f32): ToolButton {.discardable.} =
  ## `parent` is usually a ToolBar (which positions its buttons; `left`/`top`
  ## matter only in other containers).
  new result
  result.initToolButton(parent)
  result.fKind = kind
  result.fGlyph = glyph
  result.caption = caption
  result.placeControl(parent, left, top, width, height)

# ----------------------------------------------------------------- ToolBar

func images*(t: ToolBar): ImageList = t.fImages.list
proc `images=`*(t: ToolBar, v: ImageList) =
  let bar = t
  t.fImages.attach(v, proc() =       # icons changed: repaint/relayout
    bar.invalidate()
    bar.requestLayout()
    for c in bar.children: c.requestLayout())
  t.invalidate()
  t.requestLayout()
  for c in t.children: c.requestLayout()

func isBreak(c: Control): bool =
  c of ToolButton and ToolButton(c).fKind in {tbsSeparator, tbsDivider}

proc closeMenu(t: ToolBar) =
  t.fChevOpen = false
  if t.fMenu != nil:
    t.fMenu.free()
    t.fMenu = nil

method releaseResources*(t: ToolBar) =
  t.closeMenu()
  t.fImages.detach()

func flat*(t: ToolBar): bool = t.fFlat
proc `flat=`*(t: ToolBar, v: bool) =
  if v == t.fFlat: return
  t.fFlat = v
  t.invalidate()

func overflowMenu*(t: ToolBar): bool = t.fOverflowMenu
proc `overflowMenu=`*(t: ToolBar, v: bool) =
  ## On (default): buttons that do not fit are moved into a chevron menu; off:
  ## they are clipped.
  if v == t.fOverflowMenu: return
  t.fOverflowMenu = v
  t.invalidate()
  t.relayout()

func overflowCount*(t: ToolBar): int =
  ## Number of children currently hidden in the chevron menu (separators
  ## included), as of the last layout.
  t.fHiddenKids.len

func overflowPopup*(t: ToolBar): PopupMenu = t.fMenu
  ## The chevron menu last opened (nil before the first time).

method preferredSize*(t: ToolBar): SizeF =
  var h = t.theme.controlHeight
  for c in t.children:
    if c.visible and c.align == alCustom:
      h = max(h, c.height + c.margins.vertical)
  let p = t.padding
  sizeF(t.width, h + p.vertical)

method beforeLayout*(t: ToolBar) =
  procCall beforeLayout(Container(t))
  t.fNextX = low(float32)
  t.fItemIdx = 0
  t.fFirstHidden = high(int)

proc setOverflowed(c: Control, v: bool) =
  if c of ToolButton:
    let b = ToolButton(c)
    if b.fOverflowed != v:
      b.fOverflowed = v
      b.invalidate()

method skipsTabOrder*(t: ToolBar, child: Control): bool =
  ## Children in the overflow menu are out of the tab order. Their `tabStop` is
  ## not touched: a form saved while the bar overflows would store it.
  child in t.fHiddenKids

proc isInside(a, b: Control): bool =
  b != nil and (a == b or a.isAncestorOf(b))

proc unfocusIfInside(t: ToolBar, c: Control) =
  let h = t.host
  if not (h of UiRoot): return
  let ui = UiRoot(h)
  let fc = ui.focusedControl
  if fc != nil and isInside(c, fc):
    t.fRestoreFocus = fc
    ui.focusControl(nil)
    ui.focusNext(true)
    t.fRestoreFallback = ui.focusedControl

proc restoreOverflowFocus(t: ToolBar) =
  let rf = t.fRestoreFocus
  if rf == nil: return
  for c in t.fHiddenKids:
    if isInside(c, rf): return
  let fallback = t.fRestoreFallback
  t.fRestoreFocus = nil
  t.fRestoreFallback = nil
  let h = t.host
  if not (h of UiRoot): return
  let ui = UiRoot(h)
  if t.isAncestorOf(rf) and canTakeFocus(rf) and
     (ui.focusedControl == nil or ui.focusedControl == fallback):
    ui.focusControl(rf)

proc planOverflow(t: ToolBar, available: RectF) =
  ## Decides which custom children do not fit (called once per layout pass,
  ## from the first `customAlign`, when the children's sizes are known).
  var kids: seq[Control] = @[]
  var total = 0'f32
  for c in t.children:
    if c.visible and c.align == alCustom:
      kids.add c
      total += c.margins.left + c.width + c.margins.right
  var chev = RectF()
  var hidden: seq[Control] = @[]
  if t.fOverflowMenu and total > available.w + 0.01'f32:
    let limit = available.right - ChevronWidth
    var cum = available.x
    var fit = 0                       # number of children that fit
    for c in kids:
      let e = cum + c.margins.left + c.width + c.margins.right
      if e > limit: break
      cum = e
      inc fit
    while fit > 0 and kids[fit - 1].isBreak: dec fit   # no dangling separator
    t.fFirstHidden = fit
    for i in fit ..< kids.len: hidden.add kids[i]
    chev = rectF(available.right - ChevronWidth, available.y, ChevronWidth, available.h)
  for i, c in kids: c.setOverflowed(i >= t.fFirstHidden)
  let prevHidden = t.fHiddenKids
  let hiddenChanged = hidden != prevHidden
  if chev != t.fChevron or hiddenChanged:
    t.invalidate()
  if hiddenChanged and t.fMenu != nil:
    t.closeMenu()
  t.fChevron = chev
  t.fHiddenKids = hidden
  if hidden.len == 0:
    t.fChevHot = false
    t.fChevDown = false
    let h = t.host
    if t.focused and h of UiRoot:
      UiRoot(h).focusControl(nil)
  else:
    for c in hidden:
      if c notin prevHidden:
        t.unfocusIfInside(c)
  t.restoreOverflowFocus()

method customAlign*(t: ToolBar, child: Control, available: RectF) =
  ## The layout pass hands over the visible custom children in order: one
  ## running x position places them in a single linear pass. Children that
  ## overflow are parked past the right edge (clipped) and flagged.
  if t.fItemIdx == 0: t.planOverflow(available)
  let idx = t.fItemIdx
  inc t.fItemIdx
  let m = child.margins
  let y = round(available.y + (available.h - child.height) / 2)
  if idx >= t.fFirstHidden:
    child.setBounds(round(t.width + m.left), y, child.width, child.height)
    return
  let x = max(t.fNextX, available.x)
  t.fNextX = x + m.left + child.width + m.right
  child.setBounds(round(x + m.left), y, child.width, child.height)

method afterLayout*(t: ToolBar) =
  procCall afterLayout(Container(t))
  if t.fItemIdx == 0 and (t.fChevron.w > 0 or t.fHiddenKids.len > 0):
    t.closeMenu()
    t.fChevron = RectF()              # no custom children left: nothing overflows
    t.fHiddenKids = @[]
    t.fChevHot = false
    t.fChevDown = false
    let h = t.host
    if t.focused and h of UiRoot:
      UiRoot(h).focusControl(nil)
    t.restoreOverflowFocus()
    t.invalidate()

proc buttonText(c: Control, n: int): string =
  if c of ToolButton and ToolButton(c).caption.len > 0: ToolButton(c).caption
  elif c.hint.len > 0: c.hint
  elif c.name.len > 0: c.name
  else: "Button " & $(n + 1)

proc segmentClick(seg: SegmentedControl, index: int): MenuItemEvent =
  # Give every callback its own index, even after the loop has finished.
  result = proc(sender: MenuItem) =
    if seg.isVisible and seg.isEnabled and index < seg.items.len:
      seg.itemIndex = index

proc addSegmentedOverflowItems*(menu: PopupMenu, seg: SegmentedControl,
                                groupIndex = 1): bool =
  ## Appends radio-checked menu items for each segment of `seg`. Selecting an
  ## item updates `seg.itemIndex` (firing `onChange` once when changed).
  ## Returns `true` when at least one item was added.
  if menu == nil or seg == nil: return false
  let items = seg.items
  if items.len == 0: return false
  let cur = seg.itemIndex
  let en = seg.isEnabled
  for idx, label in items:
    let cap = if label.len > 0: label else: "Item " & $(idx + 1)
    let it = menu.addItem(cap, segmentClick(seg, idx))
    it.enabled = en
    it.radioItem = true
    it.groupIndex = groupIndex
    it.checked = (idx == cur)
  true

proc cloneMenuTree(dst, src: MenuItem) =
  ## Copies without shortcuts: the original items still answer to those.
  let il = src.images
  if il != nil: dst.images = il
  for ch in src:
    if not ch.visible: continue
    if ch.isSeparator:
      dst.addSeparator()
      continue
    let target = ch
    let copyItem = dst.addItem(ch.caption, proc(s: MenuItem) = target.click())
    copyItem.enabled = ch.enabled
    copyItem.checked = ch.checked
    copyItem.radioItem = ch.radioItem
    copyItem.groupIndex = ch.groupIndex
    if il != nil: copyItem.imageIndex = ch.imageIndex   # else an icon of the bar
    copyItem.hint = ch.hint
    if ch.hasSubmenu:
      cloneMenuTree(copyItem, ch)

proc showOverflowMenu*(t: ToolBar, selectFirst = false): PopupWindow {.discardable.} =
  ## Opens the chevron menu below the chevron (nil when nothing overflows,
  ## all overflowed items were suppressed, or the form is not shown).
  if t.fHiddenKids.len == 0: return nil
  t.closeMenu()
  let r = t.root
  if not (r of Form): return nil
  let f = Form(r)
  let m = newPopupMenu(t)
  t.fMenu = m
  let il = t.fImages.list
  if il != nil: m.images = il
  var targets: seq[Control] = @[]     # parallel to the menu's items
  let h = proc(s: MenuItem) =
    let i = s.parent.indexOf(s)
    if i >= 0 and i < targets.len:
      let c = targets[i]
      if c != nil and c.isVisible and c.isEnabled: c.doClick()
  var pendingSep = false
  var nextGroup = 1
  for i, c in t.fHiddenKids:
    if c.isBreak:
      pendingSep = m.items.count > 0
      continue
    if c of ToolButton:
      if pendingSep:
        m.addSeparator()
        targets.add nil
        pendingSep = false
      let b = ToolButton(c)
      if b.fKind == tbsDropDown and b.fDropDownMenu != nil and b.isEnabled and
         b.fDropDownMenu.onPopup != nil:
        b.fDropDownMenu.popupComponent = b
        b.fDropDownMenu.onPopup(b.fDropDownMenu)     # may fill the menu
      if b.fKind == tbsDropDown and b.fDropDownMenu != nil and b.fDropDownMenu.items.count > 0:
        let it = m.addItem(buttonText(c, i))
        targets.add nil
        it.enabled = c.isEnabled
        if il != nil and b.listIcon: it.imageIndex = b.fImageIndex
        cloneMenuTree(it, b.fDropDownMenu.items)
      else:
        let it = m.addItem(buttonText(c, i), h)
        targets.add c
        it.enabled = c.isEnabled
        if b.fKind == tbsCheck: it.checked = b.fDown
        if il != nil and b.listIcon: it.imageIndex = b.fImageIndex
    elif t.onBuildOverflowMenu != nil or c of SegmentedControl:
      var sepIdx = -1
      if pendingSep:
        sepIdx = m.items.count
        m.addSeparator()
        targets.add nil
      let countBefore = m.items.count
      let added =
        if t.onBuildOverflowMenu != nil:
          t.onBuildOverflowMenu(t, c, m)
        else:
          let g = nextGroup
          inc nextGroup
          addSegmentedOverflowItems(m, SegmentedControl(c), g)
      if added and m.items.count > countBefore:
        for _ in countBefore ..< m.items.count: targets.add nil
        pendingSep = false
      elif sepIdx >= 0:
        m.items.delete(sepIdx)
        targets.delete(sepIdx)
  let p = t.clientToForm(pointF(t.fChevron.right, t.fChevron.bottom))
  result = m.popup(f, p.x, p.y, selectFirst = selectFirst)
  if result == nil:
    t.closeMenu()
    if t.fChevDown:
      t.fChevDown = false
      t.invalidate()
  else:
    t.fChevOpen = true
    t.invalidate()
    let prev = result.onClosed
    let bar = t
    result.onClosed = proc(q: PopupWindow) =
      if prev != nil: prev(q)
      if bar.fChevOpen or bar.fChevDown:
        bar.fChevOpen = false
        bar.fChevDown = false
        bar.invalidate()

method canFocus*(t: ToolBar): bool =
  t.isVisible and t.isEnabled and t.fChevron.w > 0

method isTabStop*(t: ToolBar): bool =
  t.fChevron.w > 0

method doKeyDown*(t: ToolBar, key: var Key, shift: ShiftState) =
  procCall doKeyDown(Container(t), key, shift)
  if key == Key(0) or t.fChevron.w <= 0 or not t.isEnabled: return
  if shift * {ssCtrl, ssAlt, ssSuper} != {}: return
  if key == keyEnter or key == keySpace or key == keyDown:
    key = Key(0)
    t.fChevDown = true
    t.invalidate()
    if t.showOverflowMenu(selectFirst = true) == nil and t.fChevDown:
      t.fChevDown = false
      t.invalidate()

method doMouseMove*(t: ToolBar, shift: ShiftState, x, y: float32) =
  let hot = t.fChevron.w > 0 and t.fChevron.contains(pointF(x, y))
  if hot != t.fChevHot:
    t.fChevHot = hot
    t.invalidate()
  procCall doMouseMove(Container(t), shift, x, y)

method doMouseLeave*(t: ToolBar) =
  if t.fChevHot or t.fChevDown:
    t.fChevHot = false
    t.fChevDown = false
    t.invalidate()
  procCall doMouseLeave(Container(t))

method doMouseDown*(t: ToolBar, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and t.isEnabled and t.fChevron.w > 0 and
     t.fChevron.contains(pointF(x, y)):
    t.fChevDown = true
    t.invalidate()
    if t.showOverflowMenu() == nil and t.fChevDown:
      t.fChevDown = false
      t.invalidate()
  procCall doMouseDown(Container(t), button, shift, x, y)

method doMouseUp*(t: ToolBar, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  if t.fChevDown:
    t.fChevDown = false
    t.invalidate()
  procCall doMouseUp(Container(t), button, shift, x, y)

method paint*(t: ToolBar, c: Canvas) =
  let th = t.theme
  let r = t.clientRect
  c.fillRect(r, if t.ownColor: t.color else: th.surface)
  c.line(0, r.h - 0.5, r.w, r.h - 0.5, th.border, 1)
  if t.fChevron.w > 0:
    let en = t.isEnabled
    let cr = t.fChevron
    let face = cr.inflate(-1)
    if en and (t.fChevDown or t.fChevOpen):
      c.fillRoundRect(face, th.radius, th.pressed.withAlpha(120))
    elif en and t.fChevHot:
      c.fillRoundRect(face, th.radius, th.hover.withAlpha(150))
    let cx = cr.x + cr.w / 2
    let cy = cr.y + cr.h / 2
    let col = if en: th.text else: th.textDisabled
    for dx in [-3'f32, 2]:                    # a double chevron, ">>"
      c.line(cx + dx - 1.5, cy - 4, cx + dx + 1.5, cy, col, 1.5)
      c.line(cx + dx + 1.5, cy, cx + dx - 1.5, cy + 4, col, 1.5)
    if t.focusVisible:
      drawFocusRing(c, cr, th, th.radius)
  procCall paint(Control(t), c)

proc initToolBar*(t: ToolBar, owner: Component = nil) =
  t.initContainer(owner)
  t.fFlat = true
  t.fOverflowMenu = true
  t.fFirstHidden = high(int)
  t.setBounds(0, 0, 200, currentTheme().controlHeight + 6)
  t.padding = spacing(4, 3, 4, 3)
  t.align = alTop
  t.autoSize = true

proc newToolBar*(parent: Container = nil, left = 0'f32, top = 0'f32,
                 width = -1'f32, height = -1'f32): ToolBar {.discardable.} =
  ## The bar is `alTop` and auto-sizing: `left`/`top`/`width`/`height` matter
  ## only after changing `align` / `autoSize`.
  new result
  result.initToolBar(parent)
  result.placeControl(parent, left, top, width, height)
