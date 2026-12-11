## Only the control modules and the macro module are imported: the `form` and
## `frame` macros must not need `core/control`, `core/form`, `core/component`
## or `controls/common` in the caller's scope. (Properties are procs of those
## modules, so a form that sets them still imports what they come from.)

import nimvcl/dsl/formmacro
import nimvcl/controls/[button, frame]

form MinForm:
  Button ok:
    onClick: discard

frame MinFrame:
  Button inner:
    onClick: discard
