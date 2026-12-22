## Strict single-key profiles for named actions. Keep the original table and
## resolve each newly loaded profile against it, including an empty reset.
import std/[sets, strutils, tables]
import ../core/types
import ./menus
export menus

type
  ShortcutBinding* = tuple[id: string, keys: seq[Shortcut]]
    ## First key is primary. Remaining keys are alternatives. Empty unbinds.
  ShortcutOverride* = tuple[id: string, keys: seq[string]]
    ## A complete replacement for one command's keys.

proc parseProfileShortcut*(text: string): Shortcut =
  ## Accept only modifiers followed by one key. Primary and Control share
  ## ssCtrl (also Command on macOS). Raise ValueError for malformed input.
  let parts = text.split('+')
  var mods: ShiftState = {}
  for i in 0 ..< parts.high:
    let flag = case parts[i].strip().toLowerAscii()
      of "primary", "control", "ctrl": ssCtrl
      of "alternate", "alt": ssAlt
      of "shift": ssShift
      else: raise newException(ValueError, "Invalid modifier in " & text)
    if flag in mods:
      raise newException(ValueError, "Repeated modifier in " & text)
    mods.incl(flag)
  let name = parts[^1].strip()
  let sc = if name.toLowerAscii() == "plus": shortcut('+') else: parseShortcut(name)
  if not sc.isSet() or (name.len == 1 and name[0] notin {'!'..'~'}):
    raise newException(ValueError, "Invalid shortcut '" & text & "'")
  result = shortcut(normalizeKey(sc.key), mods)

proc resolveShortcuts*(defaults: openArray[ShortcutBinding],
                       overrides: openArray[ShortcutOverride]): seq[ShortcutBinding] =
  ## Return a new table in default order. Validate the final assignments so
  ## swaps work. Unknown or duplicate IDs and conflicting keys raise ValueError.
  result = @[]
  var index = initTable[string, int]()
  for entry in defaults:
    if entry.id.len == 0 or entry.id in index:
      raise newException(ValueError, "Invalid or duplicate command " & entry.id)
    index[entry.id] = result.len
    result.add(entry)
  var seen = initHashSet[string]()
  for entry in overrides:
    if entry.id notin index:
      raise newException(ValueError, "Unknown command " & entry.id)
    if seen.containsOrIncl(entry.id):
      raise newException(ValueError, "Duplicate override for " & entry.id)
    var keys: seq[Shortcut] = @[]
    for text in entry.keys:
      try:
        keys.add(parseProfileShortcut(text))
      except ValueError as err:
        raise newException(ValueError, entry.id & ": " & err.msg)
    result[index.getOrDefault(entry.id)].keys = keys
  var owners = initTable[tuple[key: uint32, mods: ShiftState], string]()
  for entry in result.mitems:
    for sc in entry.keys.mitems:
      if not sc.isSet():
        raise newException(ValueError, "Empty shortcut for " & entry.id)
      sc = shortcut(normalizeKey(sc.key), sc.shift)
      let code = (uint32(sc.key), sc.shift)
      if code in owners:
        raise newException(ValueError, $sc & " conflicts between " &
          owners.getOrDefault(code) & " and " & entry.id)
      owners[code] = entry.id
