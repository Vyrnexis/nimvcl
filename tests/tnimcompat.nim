## Compatibility with plain Nim code: `loadForm` handlers written the ordinary
## way (renamed parameters, `func`, pragmas, a forward declaration), `form` /
## `frame` with minimal imports, `Application.queue` closures that touch a
## global, and `keyRune` without importing `std/unicode`.

import std/unittest
import nimvcl/prelude
import nimvcl/controls/[button, frame]
import nimvcl/dsl/formload
import ./nimcompat/minimal

# ---------------------------------------------------------------- loadForm

loadForm CompatForm, "nfm/compat.nfm"

# the parameter is not called `sender`
proc renamedClick(self: CompatForm, snd: Control) = snd.tag.inc

# a func
func funcClick(self: CompatForm, s: Control) = discard

# pragmas in the header
proc pragmaClick(self: CompatForm, s: Control) {.gcsafe, raises: [].} = s.tag += 10

proc forwardClick*(self: CompatForm,
                   who: Control) {.nimcall.} =   # a header on two lines, exported
  who.tag += 100

suite "loadForm handlers written as ordinary Nim":
  test "renamed parameters, func, pragmas and multi-line headers bind":
    let f = newCompatForm()
    check f.renamed.onClick != nil
    check f.viaFunc.onClick != nil
    check f.pragma.onClick != nil
    check f.forward.onClick != nil
    f.renamed.onClick(f.renamed)
    f.viaFunc.onClick(f.viaFunc)
    f.pragma.onClick(f.pragma)
    f.forward.onClick(f.forward)
    f.shared.onClick(f.shared)
    check f.renamed.tag == 1
    check f.viaFunc.tag == 0
    check f.pragma.tag == 10
    check f.forward.tag == 100
    check f.shared.tag == 1                 # the same handler on two buttons

# ------------------------------------------------------- form / frame macros

suite "form and frame with minimal imports":
  test "form":
    let f = newMinForm()
    check f.ok.name == "ok"
    check f.ok.onClick != nil
  test "frame":
    let fr = newMinFrame()
    check fr.inner.name == "inner"
    check fr of Frame

# ------------------------------------------------------- Application.queue

var counter = 0

suite "Application.queue closures":
  test "a closure that touches a global (not gcsafe)":
    Application.init()
    let bump = 5
    Application.queue(proc() = counter += bump)
    Application.processMessages()
    check counter == 5

# ----------------------------------------------------------------- keyRune

suite "unicode re-exports":
  test "$keyRune without std/unicode":
    check $keyRune(Key(ord('a'))) == "a"
    check $keyRune(Key(0x20ac)) == "€"
