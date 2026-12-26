# Compiler and test checks

On Linux x86-64 with Nim 2.4.4 and the project dependencies installed, run
`python3 scripts/check_warnings.py`. The compiler reads the project's strict
definitions, effects and style settings. The checker fails on compiler errors
and reports any module whose warning count increases in a category. It counts
one occurrence per file, line, column and category across compiler runs.
Moving a warning within a module or replacing one with another in the same
category can leave the count unchanged. Review the compiler output as well.

After fixing warnings, run `python3 scripts/check_warnings.py --update`,
review the diff in `scripts/warnings.txt`, and commit the reductions with
the fix. Review any compiler upgrade separately, including both the workflow
pin and the version check. Vendored sources and external dependencies are
outside the baseline.

Run `bash scripts/test.sh` for debug tests and `bash scripts/test.sh -d:release`
for release tests. CI uses `TEST_SHARD=1/2` for the first Linux shard and
`TEST_SHARD=1/3` for the first Windows shard.
The parts are split by the times in `tests/times.txt`, which says how to refresh
them; a new test needs no entry.

CI runs the debug tests on Linux and Windows for pull requests that change
code. The Docs workflow checks guide changes and publishes the reference
on pushes to `main`. The main CI workflow skips documentation-only changes.
A code push to `main` builds examples and runs checks. A tag runs neither, so
merge a branch that is up to date and tag what its pull request tested. The
weekly run adds the Linux release tests and macOS. To try one platform on a
branch: `gh workflow run ci.yml --ref <branch> -f platform=macos` (or `windows`,
`linux`, `all`; `-f release=true` adds the Linux release tests).

The headless tests default to SDL offscreen video and software rendering.

## Framework checks

The warning check covers the umbrella, inspector, form loader, form macro,
documentation generator and NFM converter. Run `bash scripts/check_doc_examples.sh`
to generate a temporary component site, verify links, imports and previews,
and compile and run each DSL and imperative example for one frame. Inspect
the light and dark previews visually for clipping and readability.

The Linux integration checks require dbus-daemon, gdbus, Python dbus and
PyGObject. Run the first command inside its own session so the test tray host
cannot compete with the desktop panel. The second session limits each
connection to one match rule so the notifier cannot subscribe to owner changes.

```sh
dbus-run-session -- python3 scripts/test_session_bus.py
dbus-run-session --config-file=scripts/limited-session.conf -- bash scripts/test.sh -d:requireSessionBus -d:limitedSessionBus tdbus
```

## Showcase screenshots

The [gallery](../showcase.md) and [project README](../../README.md) share
PNG files in `docs/images`. The Docs workflow builds the component previews
separately. Refresh the gallery from the repository root after a visible
change to the showcase, controls, fonts or themes.

```sh
SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=software \
  nim c -r examples/showcase.nim --shots build/showcase_shots
```

Inspect the pages at their original 1100 × 720 size. Check the light and dark
themes, popup placement, text clipping and selected tabs. Copy the chosen
captures without resizing them.

```sh
set -e
shots=build/showcase_shots
cp "$shots/page1-buttons-light.png" docs/images/showcase-buttons.png
cp "$shots/page2-text-light.png" docs/images/showcase-text.png
cp "$shots/page3-ranges-dark.png" docs/images/showcase-ranges-dark.png
cp "$shots/page4c-listview-dark.png" docs/images/showcase-listview-dark.png
cp "$shots/page5-bigdata-light.png" docs/images/showcase-bigdata.png
cp "$shots/page6-layout-light.png" docs/images/showcase-layout.png
cp "$shots/page7-painting-light.png" docs/images/showcase-painting.png
cp "$shots/page8-dialogs-light.png" docs/images/showcase-dialogs.png
cp "$shots/page9-formmacro-dark.png" docs/images/showcase-form-dark.png
cp "$shots/page10-richview-light.png" docs/images/showcase-richview.png
cp "$shots/page11-dataentry-light.png" docs/images/showcase-fields.png
cp "$shots/page11-tab2-dark.png" docs/images/showcase-grids-dark.png
cp "$shots/page11-tab3-light.png" docs/images/showcase-binding.png
cp "$shots/page12-completion-light.png" docs/images/showcase-completion.png
```

Check the gallery captions and source links, then run
`bash scripts/check_doc_examples.sh`. To refresh a local copy of the component
reference, run `nimble gendocs` and open `build/docs_site/index.html`.
Only the gallery screenshots belong in Git.
