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
for release tests. `TEST_SHARD=1/3` runs one part of three, as CI does.
The parts are split by the times in `tests/times.txt`, which says how to refresh
them; a new test needs no entry.

CI runs the debug tests on Linux and Windows for every pull request. A push to
`main` only builds the examples and runs the checks, and a tag runs nothing, so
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
