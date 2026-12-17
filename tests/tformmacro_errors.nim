## Compile-error tests for the `form` macro: each file in tests/macro_fail/
## must fail to compile with the expected message on the expected line.

import std/[unittest, osproc, strutils, os]

const
  here = currentSourcePath().parentDir
  root = here.parentDir

proc compileFail(file: string): string =
  ## Output of `nim c` on tests/macro_fail/<file> (compile only).
  let cmd = "nim c --hints:off --path:" & quoteShell(root / "src") &
            " --compileOnly --nimcache:" & quoteShell(root / "build" / ("nimcache_fail_" & $getCurrentProcessId())) &
            " -o:" & quoteShell(root / "build" / ("macro_fail_out_" & $getCurrentProcessId())) &
            " " & quoteShell(here / "macro_fail" / file)
  let (output, code) = execCmdEx(cmd)
  check code != 0
  output

proc firstError(output: string): string =
  for line in output.splitLines:
    if "Error:" in line and "template/generic instantiation" notin line: return line
  ""

proc expectError(file, message: string, line: int) =
  let err = firstError(compileFail(file))
  check err.len > 0
  check message in err
  check (file & "(" & $line & ",") in err

suite "form macro errors":
  test "unknown property":
    expectError("unknown_property.nim", "`Button` has no property `captoin`", 7)

  test "unknown child type":
    expectError("unknown_type.nim", "unknown control type `Buttn`", 5)

  test "duplicate child name":
    expectError("duplicate_name.nim", "duplicate name `ok`", 7)

  test "child named like a Component/Control property":
    expectError("reserved_name.nim", "`caption` is reserved", 4)

  test "shorthand on an event that is not a NotifyEvent":
    expectError("shorthand_not_notify.nim", "`onClose` of `Bad` is not a NotifyEvent", 5)

  test "wrong value type is reported on the property's line":
    expectError("wrong_type.nim", "width", 6)

suite "loadForm errors (NIF form files)":
  test "syntax error is reported with file:line:col":
    expectError("nif_parse_error.nim", "nif_parse_error.nif:3:15: bad colour `0x12`", 4)

  test "unknown class":
    expectError("nif_unknown_class.nim", "nif_unknown_class.nif:2:3: unknown class `Buttn`", 4)

  test "unknown property":
    expectError("form_unknown_property.nim",
                "form_unknown_property.nif:4:5: `Button` has no property `captoin`", 4)

  test "value of the wrong type":
    expectError("form_bad_value.nim",
                "form_bad_value.nif:4:5: the value of `width` does not fit its type in `Button`", 4)

  test "duplicate object name":
    expectError("form_duplicate_name.nim", "form_duplicate_name.nif:4:3: duplicate object name `ok`", 4)

  test "unknown event":
    expectError("form_unknown_event.nim", "form_unknown_event.nif:4:5: `Button` has no event `onTap`", 4)

  test "a handler that is never defined":
    expectError("form_missing_handler.nim", "implementation of", 4)
    check "okClick" in firstError(compileFail("form_missing_handler.nim"))

  test "missing file":
    expectError("form_missing_file.nim", "cannot read", 4)

  test "inherited object the ancestor does not have":
    expectError("form_inherit_ghost.nim",
                "form_inherit_ghost.nif:4:3: `inherited ghost`: the ancestor form has no object of that name", 5)

  test "inherited object inside a new container":
    expectError("form_inherit_nested.nim",
                "form_inherit_nested.nif:5:5: `inherited ok` can only stand directly in an `inherited` object", 5)

  test "new object named like an ancestor's":
    expectError("form_inherit_dup.nim", "form_inherit_dup.nif:4:3: duplicate object name `ok`", 5)

suite "loadForm field errors point to their declarations":
  test "only var declarations":
    expectError("field_let.nim", "only `var` field declarations", 5)
    expectError("field_const.nim", "only `var` field declarations", 5)
    expectError("field_statement.nim", "only `var` field declarations", 5)

  test "explicit type and no initializer":
    expectError("field_initializer.nim", "fields cannot have initializers", 5)
    expectError("field_untyped.nim", "a field needs an explicit type", 5)

  test "names follow Nim identifier equality":
    expectError("field_control.nim", "field `o_k` conflicts with form object `ok`", 5)
    expectError("field_duplicate.nim", "duplicate field `item_count`", 6)

  test "Nim type errors retain the field type location":
    expectError("field_unknown_type.nim", "MissingFieldType", 5)

  test "ancestor control and private field":
    expectError("field_inherited.nim", "conflicts with form object `okButton`", 6)
    expectError("field_redefined.nim", "redefine: 'counter'", 6)

suite "loadForm refuses .nfm files":
  const retired = ".nfm form files are no longer supported; convert it to NIF " &
    "with tools/nfm2nif.nim from the nimvcl repository " &
    "(or NimRAD's Project > Convert Forms to NIF...)"

  test "a .nfm form":
    expectError("nfm_retired.nim", "nfm_retired.nfm: " & retired, 4)

  test "a .nfm ancestor of a .nif form":
    expectError("nfm_retired_ancestor.nim", "nfm_retired.nfm: " & retired, 4)
