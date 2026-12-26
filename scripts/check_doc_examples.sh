#!/usr/bin/env bash
# Check the reference: the generated site is complete (gendocs fails if not),
# every example compiles and starts, and the guides' relative links resolve.
set -euo pipefail
cd "$(dirname "$0")/.."
export SDL_VIDEO_DRIVER="${SDL_VIDEO_DRIVER:-offscreen}"
export SDL_RENDER_DRIVER="${SDL_RENDER_DRIVER:-software}"
mkdir -p build
work="$(mktemp -d "$PWD/build/doc_examples.XXXXXX")"
trap 'rm -rf "$work"' EXIT

broken=0
for md in README.md docs/*.md docs/*/*.md; do
  # links only: code blocks and spans hold `](` that is Nim, not Markdown
  while IFS= read -r target; do
    if [[ $target != *:* && ! -e "$(dirname "$md")/$target" ]]; then
      echo "$md: broken link $target" >&2
      broken=1
    fi
  done < <(sed -e '/^ *```/,/^ *```/d' -e 's/`[^`]*`//g' "$md" |
           grep -oE '\]\([^)# ]+' | cut -c3- || true)
done
(( ! broken ))

nim c --hints:off --warnings:off --outdir:"$work" tools/gendocs.nim
# An output directory is a literal path. A glob must never touch a sibling.
mkdir -p "$work/site/components"
echo keep > "$work/site/components/mine.html"
if "$work/gendocs" --out:"$work/site" > "$work/refusal.log" 2>&1; then
  echo "gendocs accepted a foreign output directory" >&2
  exit 1
fi
"$work/gendocs" --out:"$work/sit[e]" --examples:"$work/examples"
grep -qx keep "$work/site/components/mine.html"
mv "$work/site" "$work/foreign"
mv "$work/sit[e]" "$work/site"
ln -s "$work/foreign/components" "$work/site/img/link"
if "$work/gendocs" --out:"$work/site" > "$work/refusal.log" 2>&1; then
  echo "gendocs accepted a link in its output tree" >&2
  exit 1
fi
unlink "$work/site/img/link"

shopt -s nullglob
pages=("$work"/site/components/*.html)
dsl=("$work"/examples/*_dsl.nim)
imp=("$work"/examples/*_imp.nim)
mods=("$work"/examples/*_mod.nim)
if (( ! ${#pages[@]} || ${#pages[@]} != ${#dsl[@]} || ${#pages[@]} != ${#imp[@]} ||
      ${#pages[@]} != ${#mods[@]} )); then
  echo "Unexpected counts: ${#pages[@]} pages, ${#dsl[@]} DSL, ${#imp[@]} imperative," \
       "${#mods[@]} modules" >&2
  exit 1
fi

for page in "${pages[@]}"; do
  for style in dsl imperative; do
    grep -q "<pre data-style=\"$style\">" "$page" || {
      echo "$page: missing visible $style example without JavaScript" >&2
      exit 1
    }
  done
done

# Run the examples too: `Application.run` becomes one frame and a close.
cat > "$work/examples/smoke_run.nim" <<'NIM'
import nimvcl

Application.reraiseErrors = true

proc smoke*(form: Form) =
  echo form.caption
  form.show()
  form.syncMetrics()
  discard form.paintIfDirty()
  Application.processMessages()
  form.close()
NIM
for file in "${dsl[@]}" "${imp[@]}"; do
  sed -i -e '1i import ./smoke_run' -e 's/^Application\.run(\(.*\))$/smoke(\1)/' "$file"
  if ! grep -q '^smoke(' "$file"; then
    echo "$(basename "$file"): no Application.run line to replace" >&2
    exit 1
  fi
done
# Import each module separately in one program to share the framework.
for file in "${dsl[@]}" "${imp[@]}" "${mods[@]}"; do
  printf 'from "./examples/%s" import nil\n' "$(basename "$file" .nim)"
done > "$work/all_examples.nim"
nim c --hints:off --warnings:off --path:src --outdir:"$work" "$work/all_examples.nim"
# a home of its own: examples that save settings must not write into the user's
mkdir -p "$work/home"
if ! HOME="$work/home" XDG_CONFIG_HOME="$work/home/.config" \
     timeout 300 "$work/all_examples" > "$work/run.log" 2>&1; then
  tail -n 30 "$work/run.log" >&2
  exit 1
fi
echo "Ran $(( ${#dsl[@]} + ${#imp[@]} )) examples for ${#pages[@]} components"
