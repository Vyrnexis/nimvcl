#!/usr/bin/env bash
# Generate the component site and type-check both samples for every class.
set -euo pipefail
cd "$(dirname "$0")/.."
export SDL_VIDEO_DRIVER="${SDL_VIDEO_DRIVER:-offscreen}"
export SDL_RENDER_DRIVER="${SDL_RENDER_DRIVER:-software}"
mkdir -p build
work="$(mktemp -d "$PWD/build/doc_examples.XXXXXX")"
trap 'rm -rf "$work"' EXIT

nim c --hints:off --warnings:off --outdir:"$work" tools/gendocs.nim
"$work/gendocs" --out:"$work/site" --examples:"$work/examples" 2>&1 | tee "$work/gendocs.log"
# gendocs can report individual preview failures while exiting successfully.
if grep -Eq '^(preview|screenshot) of .* failed:' "$work/gendocs.log"; then
  exit 1
fi

shopt -s nullglob
pages=("$work"/site/components/*.html)
dsl=("$work"/examples/*_dsl.nim)
imp=("$work"/examples/*_imp.nim)
examples=("$work"/examples/*.nim)
if (( ! ${#pages[@]} || ${#pages[@]} != ${#dsl[@]} || ${#pages[@]} != ${#imp[@]} )); then
  echo "Unexpected counts: ${#pages[@]} pages, ${#dsl[@]} DSL, ${#imp[@]} imperative" >&2
  exit 1
fi
# Import each module separately in one compiler pass to share the framework.
for file in "${examples[@]}"; do
  printf 'from "./examples/%s" import nil\n' "$(basename "$file" .nim)"
done > "$work/all_examples.nim"
nim check --hints:off --warnings:off --path:src "$work/all_examples.nim"
echo "Checked ${#examples[@]} examples for ${#pages[@]} components"
