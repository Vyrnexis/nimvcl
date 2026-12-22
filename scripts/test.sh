#!/usr/bin/env bash
# Run the whole test suite headless (in parallel by default).
# Usage: scripts/test.sh [nim flags, e.g. -d:release] [test names, e.g. tbutton]
# Set TEST_JOBS=N to control concurrency (default: CPU count; TEST_JOBS=1 for serial).
# Each worker slot reuses its own nimcache (build/tests/run-<pid>/cache-w<N>),
# so parallel workers never clash while still sharing compiled stdlib/nimvcl objects.
# Logs are kept on failure and removed when all tests pass.
set -u
cd "$(dirname "$0")/.."
export SDL_VIDEO_DRIVER="${SDL_VIDEO_DRIVER:-offscreen}" SDL_RENDER_DRIVER="${SDL_RENDER_DRIVER:-software}"
out="build/tests/run-$$"
mkdir -p "$out"
jobs="${TEST_JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo "${NUMBER_OF_PROCESSORS:-4}")}"
case "$jobs" in ''|*[!0-9]*|0) jobs=4 ;; esac

nimflags=(); names=()
for a in "$@"; do
  case "$a" in -*) nimflags+=("$a");; *) names+=("$(basename "$a" .nim)");; esac
done
base_flags=(--hints:off --warnings:off ${nimflags[@]+"${nimflags[@]}"} --outdir:"$out")

wanted() {   # wanted <name>: selected, or nothing was selected
  [ ${#names[@]} = 0 ] && return 0
  local n; for n in "${names[@]}"; do [ "$n" = "$1" ] && return 0; done
  return 1
}

run_one() {  # run_one <test file> <cache dir>
  local f="$1" cache="$2"
  local name; name=$(basename "$f" .nim)
  if nim c "${base_flags[@]}" --nimcache:"$cache" -r "$f" > "$out/$name.log" 2>&1; then
    echo "ok    $name"
    return 0
  else
    echo "FAIL  $name  (see $out/$name.log)"
    return 1
  fi
}

selected=()
run_macro_errors=0
for f in tests/t*.nim; do
  name=$(basename "$f" .nim)
  if [ "$name" = tformmacro_errors ]; then
    wanted "$name" && run_macro_errors=1
    continue
  fi
  wanted "$name" && selected+=("$f")
done

count=${#selected[@]}
[ "$jobs" -gt "$count" ] && jobs="$count"

fail=0
if [ "$jobs" -le 1 ]; then
  for f in "${selected[@]}"; do
    run_one "$f" "$out/cache-w0" || fail=1
  done
else
  pids=()
  run_worker() {
    local slot="$1" wfail=0 i="$1"
    local cache="$out/cache-w$slot"
    while [ "$i" -lt "$count" ]; do
      run_one "${selected[$i]}" "$cache" || wfail=1
      i=$((i + jobs))
    done
    rm -rf "$cache"
    return $wfail
  }
  for ((slot = 0; slot < jobs; slot++)); do
    run_worker "$slot" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    wait "$pid" || fail=1
  done
fi

if [ "$run_macro_errors" = 1 ]; then
  run_one tests/tformmacro_errors.nim "$out/cache-macro" || fail=1
  rm -rf "$out/cache-macro"
fi

if [ $fail = 0 ]; then rm -rf "$out"; fi
exit $fail
