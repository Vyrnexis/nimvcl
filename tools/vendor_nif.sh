#!/usr/bin/env bash
# Re-vendor the NIF reader/builder closure from a Nimony checkout or release.
# Usage: tools/vendor_nif.sh <nimony dir> [commit]
#   <nimony dir>  a checkout or a release dir holding src/lib/ and license.txt
#                 (e.g. ~/.nimony/current)
#   [commit]      the commit to record in the README (a release dir has no git)
# Copies the files byte-identically (plus the one documented patch); never edit them in place.
set -eu
src="${1:?usage: tools/vendor_nif.sh <nimony dir> [commit]}"
commit="${2:-}"
if [ -z "$commit" ] && [ -d "$src/.git" ]; then commit=$(git -C "$src" rev-parse HEAD); fi
dst="$(cd "$(dirname "$0")/.." && pwd)/src/nimvcl/private/nif"
files="nifreader nifbuilder nifcore stringviews vfs bitabs lineinfos nifroles"
mkdir -p "$dst"
for f in $files; do
  [ -f "$src/src/lib/$f.nim" ] || { echo "missing $src/src/lib/$f.nim" >&2; exit 1; }
  cp "$src/src/lib/$f.nim" "$dst/$f.nim"
done
cp "$src/license.txt" "$dst/LICENSE"
# the one local patch (see README.md): silence nifbuilder's unused syncio import on Nim 2
python3 - "$dst/nifbuilder.nim" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = "import std / [assertions, syncio, formatfloat, math]\n"
if s.count(old) != 1: sys.exit("vendor_nif.sh: nifbuilder import line changed; update the patch")
s = s.replace(old, "{.push warning[UnusedImport]: off.}  # nimvcl patch: syncio is unused on Nim 2 (see README)\n" + old + "{.pop.}\n")
open(p, "w").write(s)
PY
echo "vendored: $files"
echo "commit: ${commit:-unknown (record it in $dst/README.md)}"
