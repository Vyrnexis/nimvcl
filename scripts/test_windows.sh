#!/usr/bin/env bash
# Run the test suite of the current commit in a Windows virtual machine over SSH.
# Usage: scripts/test_windows.sh [test names, e.g. tbutton]     (default: all)
# Uncommitted changes are not sent. Needs, in C:\nimvcl-test of the machine:
# sdl\ (the SDL DLLs CI uses), nimble\ (the Nim packages) and gv\ (Graphviz).
#   WIN_VM    libvirt name of the machine (default: win11), to find its address
#   WIN_HOST  user@address, instead of looking it up
#   WIN_KEY   SSH key (default: ~/.ssh/id_win11_vm)
set -euo pipefail
cd "$(dirname "$0")/.."
key="${WIN_KEY:-$HOME/.ssh/id_win11_vm}"
if [ -z "${WIN_HOST:-}" ]; then
  addr=$(virsh -c qemu:///system domifaddr "${WIN_VM:-win11}" | grep -oE '([0-9]+\.){3}[0-9]+' | head -1 || true)
  [ -n "$addr" ] || { echo "The virtual machine is not running" >&2; exit 2; }
  WIN_HOST="$USER@$addr"
fi
opts=(-q -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=8)
out="build/windows"; rm -rf "$out"; mkdir -p "$out"

# Encoded, so neither cmd.exe nor the login shell changes the quoting.
remote() {
  ssh "${opts[@]}" "$WIN_HOST" "powershell -NoProfile -OutputFormat Text -EncodedCommand $(
    printf '%s' "\$ProgressPreference='SilentlyContinue'; $1" | iconv -t UTF-16LE | base64 -w0)" 2>&1
}

git bundle create -q "$out/head.bundle" HEAD
scp "${opts[@]}" "$out/head.bundle" "$WIN_HOST:C:/nimvcl-test/head.bundle"
sha=$(git rev-parse HEAD)
remote "cd C:\\nimvcl-test
if (!(Test-Path nimvcl)) { git init -q nimvcl }
cd nimvcl
git fetch -q ..\\head.bundle HEAD; git checkout -q --detach $sha
if (Test-Path build\\tests) { Remove-Item -Recurse -Force build\\tests }
git rev-parse HEAD" > "$out/setup.log" || true
grep -q "$sha" "$out/setup.log" || { cat "$out/setup.log" >&2; exit 2; }

# Three parts at once, two compilers each: fits eight cores and 8 GB.
parts=3; [ $# -gt 0 ] && parts=1
pids=()
for ((i = 1; i <= parts; i++)); do
  remote "\$env:NIMBLE_DIR='C:\\nimvcl-test\\nimble'
\$dot=(Get-ChildItem C:\\nimvcl-test\\gv -Recurse -Filter dot.exe | Select-Object -First 1).DirectoryName
\$env:PATH=\"\$dot;C:\\nimvcl-test\\sdl;\"+\$env:PATH
\$env:TEST_SHARD='$i/$parts'; \$env:TEST_JOBS='2'; \$env:CI='1'
cd C:\\nimvcl-test\\nimvcl
& 'C:\\Program Files\\Git\\bin\\bash.exe' scripts/test.sh $*
\"finished \$LASTEXITCODE\"" > "$out/part$i.log" &
  pids+=("$!")
done
for p in "${pids[@]}"; do wait "$p" || true; done

fail=0
for ((i = 1; i <= parts; i++)); do
  # a lost connection leaves no "finished" line and must not pass
  grep -q '^finished 0' "$out/part$i.log" || { fail=1; echo "part $i failed"; }
done
echo "Windows: $(cat "$out"/part*.log | grep -c '^ok' || true) passed"
grep -hE '^(FAIL|TIMEOUT)' "$out"/part*.log || true
[ "$fail" = 0 ] || echo "Logs: $out/part*.log"
exit "$fail"
