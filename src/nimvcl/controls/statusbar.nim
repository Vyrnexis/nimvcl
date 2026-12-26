## `StatusBar` (VCL TStatusBar): `alBottom` by default.
##
## Either one line of `simpleText` (`simplePanel = true`) or `panels`: each
## has `text`, `width` and `alignment`; the LAST panel takes all the space that
## is left (its `width` is ignored). `sizeGrip` draws the resize grip in the
## bottom-right corner (reserved from the last panel); dragging it resizes a
## `bsSizeable` form when the bar is in that corner of it. Panels are `StatusPanel`
## refs: change `text` later and the bar repaints.
##
## Panel geometry is available as `panelRect(i)` (client coordinates).

import std/math
import ./[common, hint, imagelist, menus]
import ../core/[application, form, input, popup]
import ../platform/[events, window]

export imagelist

type
  StatusPanel* = ref object of RootObj
    fText: string
    fWidth: float32
    fAlignment: HAlign
    fImageIndex: int
    bar: StatusBar

  StatusPanelEvent* = proc(sender: StatusBar, panel: StatusPanel)

  StatusBar* = ref object of Control
    fPanels: seq[StatusPanel]
    fSimple: bool
    fSizeGrip: bool
    fImages: ImageListRef
    fPressedPanel: int
    fLastPanel: int
    fGripHot: bool                ## the resize cursor is shown
    fCursorWas: Cursor       ## ... instead of this one
    fGripDrag: bool
    fGripFrom: PointF             ## the pointer, in the form, when the drag began
    fGripSize: SizeF              ## the size of the form then
    hintObserver: EventObserver
    hintText: string
    onPanelClick*: StatusPanelEvent
    onPanelDblClick*: StatusPanelEvent

func autoHint*(b: StatusBar): bool = b.hintObserver != nil
func currentHint*(b: StatusBar): string = b.hintText
  ## Hint text currently shown by `autoHint` ("" when none).

proc `autoHint=`*(b: StatusBar, value: bool) =
  ## Temporarily show the hovered control's or highlighted menu item's hint
  ## without overwriting panel data.
  if value == b.autoHint: return
  if value:
    b.hintObserver = proc(f: Form, pe: PlatformEvent) =
      if f == nil or b.root != f: return
      if pe.kind notin {ekMouseMove, ekWindowMouseLeave, ekWindowFocusLost}: return
      if pe.kind == ekMouseMove and topPopup(f) != nil: return
      let text = if pe.kind == ekMouseMove: hintFor(f.ui.hovered) else: ""
      if text != b.hintText:
        b.hintText = text
        b.invalidate()
    Application.addEventObserver(b.hintObserver)
    addMenuHintListener(RootRef(b), proc(f: Form, text: string) =
      if f == nil or b.root != f: return
      if text != b.hintText:
        b.hintText = text
        b.invalidate())
  else:
    Application.removeEventObserver(b.hintObserver)
    removeMenuHintListener(RootRef(b))
    b.hintObserver = nil
    b.hintText = ""
    b.invalidate()

func images*(b: StatusBar): ImageList = b.fImages.list
proc `images=`*(b: StatusBar, v: ImageList) =
  let bar = b
  b.fImages.attach(v, proc() = bar.invalidate())
  b.invalidate()

method releaseResources*(b: StatusBar) =
  b.autoHint = false
  b.fImages.detach()
  procCall releaseResources(Control(b))

const GripSize = 14'f32

func text*(p: StatusPanel): string = p.fText
proc `text=`*(p: StatusPanel, v: string) =
  if v == p.fText: return
  p.fText = v
  if p.bar != nil: p.bar.invalidate()

func width*(p: StatusPanel): float32 = p.fWidth
proc `width=`*(p: StatusPanel, v: float32) =
  if v == p.fWidth: return
  p.fWidth = v
  if p.bar != nil: p.bar.invalidate()

func alignment*(p: StatusPanel): HAlign = p.fAlignment
proc `alignment=`*(p: StatusPanel, v: HAlign) =
  if v == p.fAlignment: return
  p.fAlignment = v
  if p.bar != nil: p.bar.invalidate()

func imageIndex*(p: StatusPanel): int = p.fImageIndex
  ## Icon index into the parent StatusBar's `images` (-1: none).
proc `imageIndex=`*(p: StatusPanel, v: int) =
  if v == p.fImageIndex: return
  p.fImageIndex = v
  if p.bar != nil: p.bar.invalidate()

func panels*(b: StatusBar): seq[StatusPanel] = b.fPanels
func simplePanel*(b: StatusBar): bool = b.fSimple
proc `simplePanel=`*(b: StatusBar, v: bool) =
  b.fSimple = v
  b.invalidate()
proc simpleText*(b: StatusBar): string = b.caption
proc `simpleText=`*(b: StatusBar, v: string) =
  ## Sets the simple text. A bar without panels shows it as is; a bar with
  ## panels keeps showing them until `simplePanel` is set (VCL SimpleText).
  b.caption = v
  if b.fPanels.len == 0: b.fSimple = true
  b.invalidate()

func sizeGrip*(b: StatusBar): bool = b.fSizeGrip
proc `sizeGrip=`*(b: StatusBar, v: bool) =
  b.fSizeGrip = v
  b.invalidate()

proc addPanel*(b: StatusBar, text = "", width = 100'f32,
               alignment = taLeft): StatusPanel {.discardable.} =
  result = StatusPanel(fText: text, fWidth: width, fAlignment: alignment,
                       fImageIndex: -1, bar: b)
  b.fPanels.add result
  b.invalidate()

proc deletePanel*(b: StatusBar, i: int) =
  ## Removes panel `i`.
  if i in 0 ..< b.fPanels.len:
    b.fPanels[i].bar = nil
    b.fPanels.delete(i)
    b.fPressedPanel = -1
    b.fLastPanel = -1
    b.invalidate()

proc movePanel*(b: StatusBar, from0, to0: int) =
  ## Moves panel `from0` to index `to0`.
  if from0 in 0 ..< b.fPanels.len and to0 in 0 ..< b.fPanels.len and from0 != to0:
    let p = b.fPanels[from0]
    b.fPanels.delete(from0)
    b.fPanels.insert(p, to0)
    b.invalidate()

proc clearPanels*(b: StatusBar) =
  for p in b.fPanels: p.bar = nil
  b.fPanels.setLen 0
  b.fPressedPanel = -1
  b.fLastPanel = -1
  b.invalidate()

proc spanOf(b: StatusBar, i: int, x: float32): RectF =
  ## Rectangle of panel `i` whose left edge is `x` (the running sum of the
  ## widths before it). The last panel takes what is left, minus the size
  ## grip. `paint`, `panelRect` and `panelAt` all go through here.
  let grip = if b.fSizeGrip: GripSize else: 0'f32
  if i == b.fPanels.high: rectF(x, 0, max(b.width - x - grip, 0), b.height)
  else: rectF(x, 0, b.fPanels[i].width, b.height)

proc panelRect*(b: StatusBar, i: int): RectF =
  ## Client rectangle of panel `i` (empty when `i` is out of range).
  if i < 0 or i > b.fPanels.high: return rectF(0, 0, 0, 0)
  var x = 0'f32
  for k in 0 ..< i: x += b.fPanels[k].width
  b.spanOf(i, x)

proc panelAt*(s: StatusBar, x: float32): int =
  ## Index of the panel at client coordinate `x`, or -1 when `simplePanel` is
  ## on, `x` is outside `[0, width]`, or there are no panels. The last panel
  ## reaches the right edge of the bar (the size grip belongs to it).
  if s.fSimple or s.fPanels.len == 0 or x < 0 or x > s.width: return -1
  var left = 0'f32
  for i in 0 .. s.fPanels.high:
    if i == s.fPanels.high or x < s.spanOf(i, left).right: return i
    left += s.fPanels[i].width
  -1

proc gripForm(b: StatusBar): Form =
  ## The form the grip resizes; nil when the grip is only drawn: the form has
  ## no sizeable border, fills the screen, or the bar is not in its corner.
  result = nil
  if not b.fSizeGrip or not (b.root of Form): return
  let f = Form(b.root)
  if f.win == nil or f.borderStyle != bsSizeable or f.windowState != wsNormal or f.fullScreen: return
  let corner = b.clientToForm(pointF(b.width, b.height))
  if corner.x > f.width - 2 and corner.y > f.height - 2: result = f

proc overGrip(b: StatusBar, x, y: float32): bool =
  x >= b.width - GripSize and x <= b.width and y >= 0 and y <= b.height and
    b.gripForm != nil

proc showGripCursor(b: StatusBar, on: bool) =
  if on == b.fGripHot: return
  b.fGripHot = on
  if on:
    b.fCursorWas = b.cursor
    b.cursor = crSizeNWSE
  else: b.cursor = b.fCursorWas

method doMouseMove*(b: StatusBar, shift: ShiftState, x, y: float32) =
  if b.fGripDrag:
    let f = b.gripForm
    if ssLeft notin shift or f == nil: b.fGripDrag = false
    else:
      # in the form: its top left corner stays while the bar moves
      let p = b.clientToForm(pointF(x, y))
      let k = f.constraints
      var w = max(b.fGripSize.w + p.x - b.fGripFrom.x, max(k.minWidth, 40))
      var h = max(b.fGripSize.h + p.y - b.fGripFrom.y, max(k.minHeight, b.height))
      if k.maxWidth > 0: w = min(w, k.maxWidth)
      if k.maxHeight > 0: h = min(h, k.maxHeight)
      # the window, as when its border is dragged; the form follows its event
      f.win.setLogicalSize(w, h)
  b.showGripCursor(b.fGripDrag or b.overGrip(x, y))
  procCall doMouseMove(Control(b), shift, x, y)

method doMouseLeave*(b: StatusBar) =
  if not b.fGripDrag: b.showGripCursor(false)
  procCall doMouseLeave(Control(b))

method captureLost*(b: StatusBar) =
  b.fGripDrag = false
  b.showGripCursor(false)
  procCall captureLost(Control(b))

method doMouseDown*(b: StatusBar, button: MouseButton, shift: ShiftState,
                    x, y: float32) =
  if button == mbLeft and b.overGrip(x, y):
    let f = b.gripForm
    b.fGripDrag = true
    b.fGripFrom = b.clientToForm(pointF(x, y))
    b.fGripSize = sizeF(f.width, f.height)
    b.fPressedPanel = -1            # no panel click
    b.fLastPanel = -1
  elif button == mbLeft:
    let idx = b.panelAt(x)
    b.fPressedPanel = idx
    b.fLastPanel = idx
  procCall doMouseDown(Control(b), button, shift, x, y)

method doMouseUp*(b: StatusBar, button: MouseButton, shift: ShiftState,
                  x, y: float32) =
  let pressed = b.fPressedPanel
  if button == mbLeft:
    b.fGripDrag = false
    b.fPressedPanel = -1
    if b.isEnabled and not b.fSimple and b.onPanelClick != nil and
       b.clientRect.contains(pointF(x, y)):
      let idx = b.panelAt(x)
      if idx >= 0 and idx == pressed and idx < b.fPanels.len:
        b.onPanelClick(b, b.fPanels[idx])
  procCall doMouseUp(Control(b), button, shift, x, y)

method doDblClick*(b: StatusBar) =
  procCall doDblClick(Control(b))
  if b.isEnabled and not b.fSimple and b.onPanelDblClick != nil and
     b.fLastPanel in 0 ..< b.fPanels.len:
    b.onPanelDblClick(b, b.fPanels[b.fLastPanel])

method paint*(b: StatusBar, c: Canvas) =
  let t = b.theme
  let bg = if b.ownColor: b.color else: t.surfaceAlt
  let col = b.ink(t, bg, b.isEnabled, t.textMuted)
  let r = b.clientRect
  c.fillRect(r, bg)
  c.line(0, 0.5, r.w, 0.5, t.border, 1)
  if b.hintText.len > 0 or b.fSimple or b.fPanels.len == 0:
    let grip = if b.fSizeGrip: GripSize else: 0'f32
    c.textRect((if b.hintText.len > 0: b.hintText else: b.caption), b.font, rectF(t.spacing, 1, max(r.w - grip - t.spacing, 0), r.h - 1),
               col, taLeft, vaCenter)
  else:
    let il = b.fImages.list
    let en = b.isEnabled
    var x = 0'f32                     # left edge of panel i (running sum: linear)
    for i, p in b.fPanels:
      let pr = b.spanOf(i, x)
      x += p.width
      let innerX = pr.x + t.spacing
      let innerW = max(pr.w - 2 * t.spacing, 0)
      let hasIcon = il != nil and il.image(p.fImageIndex) != nil
      if innerW > 0:
        c.pushClip(rectF(innerX, 1, innerW, max(r.h - 1, 0)))
        if hasIcon:
          let iw = il.width
          let ih = il.height
          let gap = 4'f32
          let iy = floor(1 + (r.h - 1 - ih) / 2)
          let tw = if p.text.len > 0: b.textWidth(p.text, b.font) else: 0'f32
          let groupW = iw + (if p.text.len > 0: gap + tw else: 0'f32)
          let gx =
            if groupW >= innerW or p.alignment == taLeft: innerX
            elif p.alignment == taCenter: floor(innerX + (innerW - groupW) / 2)
            else: innerX + innerW - groupW
          il.draw(c, p.fImageIndex, gx, iy, en)
          if p.text.len > 0:
            let tx = gx + iw + gap
            c.textRect(p.text, b.font, rectF(tx, 1, max(innerX + innerW - tx, 0), r.h - 1),
                       col, taLeft, vaCenter)
        else:
          c.textRect(p.text, b.font, rectF(innerX, 1, innerW, r.h - 1),
                     col, p.alignment, vaCenter)
        c.popClip()
      if i < b.fPanels.high:
        c.line(pr.right - 0.5, 4, pr.right - 0.5, r.h - 3, t.border, 1)
  if b.fSizeGrip:
    for k in 0 .. 2:
      let d = 4'f32 + float32(k) * 4
      c.line(r.w - 2, r.h - 2 - d, r.w - 2 - d, r.h - 2, t.borderStrong, 1.5)
  procCall paint(Control(b), c)

proc initStatusBar*(b: StatusBar, owner: Component = nil) =
  b.initControl(owner)
  b.fPressedPanel = -1
  b.fLastPanel = -1
  b.setBounds(0, 0, 200, 24)
  b.align = alBottom

proc newStatusBar*(parent: Container = nil, simpleText = "",
                   left = 0'f32, top = 0'f32,
                   width = -1'f32, height = -1'f32): StatusBar {.discardable.} =
  ## Convention note: the main property is `simpleText`. The bar is `alBottom`,
  ## so left/top matter only after changing `align`.
  new result
  result.initStatusBar(parent)
  if simpleText.len > 0: result.simpleText = simpleText
  result.placeControl(parent, left, top, width, height)

# `loadForm` (dsl/formload) builds objects that are not `newT(parent: Container)`
# controls with `nfmMake(T, parent)`, found in the scope of the calling module.

proc nfmMake*(T: typedesc[StatusPanel], parent: StatusBar): StatusPanel =
  parent.addPanel()
