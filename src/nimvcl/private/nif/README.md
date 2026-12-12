# Vendored NIF libraries

The NIF reader and writer of the Nimony project, used by `dsl/nifform.nim` to
read and write `.nif` form files. **Do not edit these files**: they are
byte-identical copies. Re-vendor with `tools/vendor_nif.sh <nimony dir>`.

* Source: https://github.com/nim-lang/nimony (`src/lib/`), the 0.6.4 release
* Commit: `0c75778f9ce800817247844eecde1a576c0ef6e9`
* License: MIT, Copyright (c) 2024 Andreas Rumpf (`LICENSE` here is Nimony's `license.txt`)

Files, the import closure of `nifreader` and `nifbuilder`:

| File | Needed by |
| --- | --- |
| `nifreader.nim` | the reader (`openFromBuffer`, `next`, `decodeStr`) |
| `nifbuilder.nim` | the writer (identifier escaping) |
| `nifcore.nim` | `nifreader` (the token kind enum) |
| `bitabs.nim`, `lineinfos.nim`, `nifroles.nim` | `nifcore` |
| `stringviews.nim`, `vfs.nim` | `nifreader`, `nifbuilder` |

Why vendored: Nimony is not a Nim 2 package, but these modules compile with
Nim 2.2+ (also in the compile-time VM, which `loadForm` needs), so nimvcl reads
the official NIF syntax instead of a re-implementation. Nimony itself is not a
dependency.

Patches: one. `nifbuilder.nim` wraps its `import std / [assertions, syncio, ...]`
line in `{.push warning[UnusedImport]: off.}` / `{.pop.}`: on Nim 2 `syncio` is
unused there, and the warning would otherwise show in every program that uses
`loadForm`. `tools/vendor_nif.sh` reapplies it. All other files are
byte-identical to the commit above.
