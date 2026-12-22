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
for release tests. Linux CI runs both on the weekly schedule and manual dispatch.
The headless tests default to SDL offscreen video and software rendering.

## Framework checks

The warning check covers the umbrella, inspector, form loader, form macro,
documentation generator and NFM converter. Run `bash scripts/check_doc_examples.sh`
to generate a temporary component site and type-check the DSL and imperative
examples. This verifies compilation and preview generation. Visual review
still needs a person to check the rendered components.

The Linux integration checks require dbus-daemon, gdbus, Python dbus and
PyGObject. Run the first command inside its own session so the test tray host
cannot compete with the desktop panel. The second session limits each
connection to one match rule so the notifier cannot subscribe to owner changes.

```sh
dbus-run-session -- python3 scripts/test_session_bus.py
dbus-run-session --config-file=scripts/limited-session.conf -- bash scripts/test.sh -d:requireSessionBus -d:limitedSessionBus tdbus
```
