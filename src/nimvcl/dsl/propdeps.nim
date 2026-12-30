## Which properties must be applied after which others, by property name.
##
## One table for both loaders: the property registry (`props`, run-time
## loader, writer, inspector) orders a class's properties with it, and the
## compile-time `loadForm` (which does not import the registry) orders the
## properties of every object of a form file with it, so a file written in any
## order loads the same. It depends on nothing, so it costs no compile time.
##
## A dependency names properties that an object may not have (`text` after
## `itemIndex` for a class without an `itemIndex`): those are ignored.

import std/strutils

const propDeps* = [
  ("tabIndex", @["tabs"]),                       # a page must exist before it is selected
  ("left", @["replaceMode"]),                    # a find bar keeps its right edge when it changes
  ("top", @["replaceMode"]),
  ("width", @["kind", "orientation", "replaceMode", "minWidth", "maxWidth"]),   # changing the orientation swaps width and height
  ("height", @["kind", "orientation", "replaceMode"]),
  ("itemIndex", @["items", "count"]),                 # ... likewise a list row
  ("text", @["itemIndex", "editMask"]),          # an edit text overrides the selected row's / applies after mask
  ("value", @["minValue", "maxValue", "decimals"]), # values are clamped and rounded to range/precision
  ("position", @["min", "max", "pageSize"]),
  ("lowValue", @["min", "max", "minGap"]),
  ("highValue", @["min", "max", "minGap"]),
  ("cells", @["colCount", "rowCount"]),          # grid cells outside the grid are dropped
  ("colWidths", @["colCount", "defaultColWidth", "stretchValue"]),
  ("rowHeights", @["rowCount", "defaultRowHeight"]),
  ("colAlignments", @["colCount"]),
  ("colEditors", @["colCount"]),
  ("colPickLists", @["colCount"]),
  ("items", @["ownerData"]),                     # changing the mode clears the list
  ("itemsCount", @["ownerData"]),
  ("itemValues", @["items", "sorted"]),          # a sorted list orders its items first
  ("itemImages", @["items"]),                    # per-item data needs the items
  ("itemSelectedImages", @["items"]),
  ("checkedItems", @["items", "itemImages", "propagateChecks", "itemsCount"]),
  ("checkedIndexLines", @["items"]),             # checked indices need the items
  ("valueLines", @["labels"]),                   # keep chart values ordered after labels
  ("expandedHeight", @["headerHeight", "height"]), # preserve intended height over collapsed height
  ("expanded", @["headerHeight", "expandedHeight", "height"]),
  ("collapsed", @["align", "collapsible", "minSize"]), # neighbour depends on align
  ("imageIndex", @["images"]),
  ("dateIso", @["allowEmpty", "minDate", "maxDate"]),
  ("timeIso", @["allowEmpty", "showSeconds", "minTime", "maxTime"]),
  ("stickyScroll", @["folding"]),
  ("encoding", @["text"]),                       # replacing editor text resets its file format
  ("lineEnding", @["text"]),
  ("fileName", @["autoHighlighter"]),
  ("language", @["fileName"]),                    # an explicit language overrides the extension
  ("path", @["root", "showHidden", "showFiles"]),   # a folder tree must show it
  ("textRole", @["font"])]                       # the role replaces an own font colour

proc depsOf*(name: string): seq[string] =
  ## The properties that are applied before `name`.
  for (n, d) in propDeps:
    if n == name: return d

proc place(names: seq[string], i: int, state: var seq[int], order: var seq[int]) =
  if state[i] != 0: return
  state[i] = 1
  for dep in depsOf(names[i]):
    for j in 0 ..< names.len:
      if names[j] == dep or names[j].startsWith(dep & "."):
        place(names, j, state, order)
  state[i] = 2
  order.add i

proc applyOrder*(names: seq[string]): seq[int] =
  ## The indexes of `names` in the order the properties are applied: each one
  ## behind those it depends on (`propDeps`), otherwise in the given order. A
  ## dependency cycle keeps the given order.
  var state = newSeq[int](names.len)
  # Explicit client values override values supplied by an action.
  for i, name in names:
    if name == "action": place(names, i, state, result)
  for i in 0 ..< names.len: place(names, i, state, result)
