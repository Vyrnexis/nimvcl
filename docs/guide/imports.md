# Imports and the prelude

`import nimvcl` includes the standard controls, the code editor, docking and
the `form` and `frame` macros. The [form loader and design tools](#not-in-import-nimvcl)
have separate imports. For faster builds import only the modules you use.

## `nimvcl/prelude`

`import nimvcl/prelude` is the small set that code inside event handlers
usually needs, without dropping in any component:

| Module | You get |
|---|---|
| `core/control`, `core/form`, `core/application` | `Application` (including `Application.clipboard`), `Form`, `Control`, events, popups |
| `controls/common` | geometry, colours, fonts, canvas, theme and input types |
| `controls/dialogs` | `showMessage`, `messageDlg`, `inputQuery`, `inputPassword`, `inputBox`, `OpenDialog`, `SaveDialog`, `SelectFolderDialog` |
| `core/timer` | `Timer`, `newTimer` |
| `graphics/color`, `graphics/font` | `rgb`, `rgba`, `parseColor`, `FontSpec`, ... |

```nim
import nimvcl/prelude
import nimvcl/controls/button      # a control you create in code

let form = newForm(nil, 320, 160)
let b = newButton(form, "Open", 20, 20)
b.onClick = proc(sender: Control) = showMessage("Hello")
Application.run(form)
```

The prelude does not import the stock controls (`Button`, `Edit`, `ListView`,
...) or the `dsl` modules (`formload`, `formmacro`): import the module of a
control you use in code, for example `nimvcl/controls/edit`.

## Not in `import nimvcl`

These are separate because most programs do not need them:

| Module | For |
|---|---|
| `nimvcl/dsl/formload` | `loadForm`, see [form files](form-files.md) |
| `nimvcl/dsl/nfm` | Loading and saving form files at run time |
| `nimvcl/dsl/props`, `nimvcl/dsl/props_std` | The property registry |
| `nimvcl/controls/inspector`, `nimvcl/controls/propeditors` | The Object Inspector and its dialogs |
| `nimvcl/asyncloop` | `std/asyncdispatch` in the event loop, see [threads and timers](threads-and-timers.md#asyncdispatch-integration) |

## Measuring import time

Run `bash scripts/prelude_cost.sh 3` from the repository root. It reports
the fastest of three `nim check` runs in milliseconds for each import set.

- `core` imports `core/[control, form, application]` and `controls/common`.
- `prelude` imports `nimvcl/prelude`. Its dialogs also need the label, button,
  edit and paint box modules.
- `umbrella` imports `nimvcl`, including the code editor, grids, list and tree
  views and docking.

These timings measure compiler checks. They exclude C compilation and linking.
