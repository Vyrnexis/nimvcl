## `Frame` (VCL TFrame): a transparent container used as the base type of
## reusable composite controls. The `frame` macro (dsl/formmacro.nim) derives
## from it. It draws nothing itself, unless it has an own `color`, and its children inherit the colour of the
## frame's parent, so it can be dropped on any surface.

import ./common, ./panel

type
  Frame* = ref object of Panel
    sourceNif*: string ## Relative path for an instance loaded by the NIF registry.
    sourceDefaults*: Frame ## Inert snapshot used for per-instance editing.
    sourceChildren*: seq[tuple[current, original: Component]]
      ## Named children and their source counterparts in declaration order.

method releaseResources*(f: Frame) =
  if f.sourceDefaults != nil:
    f.sourceDefaults.free()
    f.sourceDefaults = nil
  f.sourceChildren.setLen(0)
  procCall releaseResources(Panel(f))

method inheritedColor*(f: Frame): Color =
  if f.parent != nil: f.parent.color else: f.theme.window

method paint*(f: Frame, c: Canvas) =
  if f.ownColor: c.fillRect(f.clientRect, f.color)   # only a colour set on the frame itself
  procCall paint(Control(f), c)

proc isLinked*(f: Frame): bool =
  ## True when `f` is a live-linked instance of an external Frame NIF file.
  f != nil and f.sourceNif.len > 0

proc enclosingLinkedFrame*(c: Control): Frame =
  ## Nearest linked `Frame` instance that is `c` itself or an ancestor of `c`.
  var cur = c
  while cur != nil:
    if cur of Frame and Frame(cur).sourceNif.len > 0:
      return Frame(cur)
    cur = cur.parent
  nil

proc initFrame*(f: Frame, owner: Component = nil) =
  f.initPanel(owner)
  f.borderStyle = pbNone

proc newFrame*(parent: Container = nil, left = 0'f32, top = 0'f32,
               width = -1'f32, height = -1'f32): Frame {.discardable.} =
  new result
  result.initFrame(parent)
  result.placeControl(parent, left, top, width, height)
