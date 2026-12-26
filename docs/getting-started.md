# Getting started

Build a window in two styles, then connect a search field and a price range
to a list. Each complete example can go in its own Nim file.

## Install

nimvcl needs Nim 2.4 or newer and three SDL3 system libraries: SDL3 itself,
SDL3_ttf (text) and SDL3_image (image loading).

| Distro | Command |
|---|---|
| Arch | `sudo pacman -S sdl3 sdl3_ttf sdl3_image` |
| Debian / Ubuntu | `sudo apt install libsdl3-dev libsdl3-ttf-dev libsdl3-image-dev` |
| Fedora | `sudo dnf install SDL3-devel SDL3_ttf-devel SDL3_image-devel` |

On Windows, place the official SDL3, SDL3_ttf and SDL3_image DLLs beside
your executable or on `PATH`. On macOS, install them with
`brew install sdl3 sdl3_ttf sdl3_image` and copy the linker settings from
[Platform support](../README.md#platform-support) into your project's `nim.cfg`.

Package names differ between releases. If your distro has no SDL3 packages
yet, build SDL3, SDL3_ttf and SDL3_image from source.

Then install nimvcl with `nimble install nimvcl`, or add it to your `.nimble`
file. The official SDL3 binding is referenced by URL (the nimble package list
maps bare `"sdl3"` to a different package), so list it too:

```nim
requires "nim >= 2.4.0"
requires "https://github.com/nim-lang/sdl3 >= 1.2"
requires "nimvcl >= 0.11.0 & < 0.12.0"
```

The upper bound keeps the example on the 0.11 series while the API is
still changing. Run `nimble install -d` in the directory with your package file.

Working from a clone of this repository, `nim.cfg` already points the compiler
at `src/`, so `import nimvcl` just works for files inside the repo.

## Hello window

Save this as `hello.nim`.

```nim
import nimvcl

let form = newForm(nil, 320, 160)       # owner, width, height
form.caption = "Hello"

let btn = newButton(form, "Say hello", 20, 20, 120, 32)
btn.onClick = proc(sender: Control) =
  showMessage("Hello from nimvcl!")

Application.run(form)
```

Click **Say hello** to open a message box.

* `newForm` makes a top-level window. `Application.run` shows it and runs the
  event loop until the main form closes.
* `newButton` takes the parent, caption, position and size. Omit the last
  two arguments to use the default button size.
* Events are plain fields: `onClick = proc(sender: Control) = ...`.

Build and run it:

```
nim c -r hello.nim
```

## The same with the `form` macro

`form` declares the window as a tree, like a Delphi `.dfm`. Names become typed
fields, and the compiler checks every property.

```nim
import nimvcl

form MainForm:
  caption = "Hello"
  width = 320; height = 160
  Button helloBtn:
    caption = "Say hello"
    left = 20; top = 20; width = 120; height = 32
    onClick: showMessage("Hello from nimvcl!")

Application.run(newMainForm())
```

See [Forms and frames](forms.md) for the full syntax.

## Filter a list by name and price

Save this as `catalog.nim` and run `nim c -r catalog.nim`. Type **lamp** to
see two results. Drag the upper thumb below 65 to leave only the desk lamp.
Clear the search to see everything in the selected range.

```nim
import std/strutils
import nimvcl

const products = [("Desk lamp", 35), ("Floor lamp", 65),
                  ("Bookcase", 90), ("Stool", 25)]

let window = newForm(nil, 360, 300)
window.caption = "Catalogue"
let query = newSearchEdit(window, "Search products", 16, 16, 328)
let summary = newLabel(window, "", 16, 56)
let price = newRangeSlider(window, 16, 80, 328, 32)
let results = newListBox(window, 16, 124, 328, 160)

proc refresh(sender: Control) =
  let term = query.text.strip().toLowerAscii()
  var matches: seq[string] = @[]
  for (name, cost) in products:
    if cost in price.lowValue..price.highValue and term in name.toLowerAscii():
      matches.add(name & "  $" & $cost)
  results.items = matches
  summary.caption = "$" & $price.lowValue & " to $" & $price.highValue &
                    "    Matches: " & $matches.len

price.setRange(0, 100)
query.onSearch = refresh
price.onChange = refresh
refresh(nil)
Application.run(window)
```

[SearchEdit](components/searchedit.md) waits for a pause in typing before
calling `onSearch`. [RangeSlider](components/rangeslider.md) calls `onChange`
as either thumb moves. Both call the same procedure, so clearing the search
keeps the price range. The initial `refresh(nil)` fills the
[ListBox](components/listbox.md) before the first event.

## Run the examples

From a repository checkout, start with the [showcase gallery](showcase.md).
Its **Data entry** page demonstrates validation and binding controls to records.

```
nim c -r examples/showcase.nim        # interactive component gallery
nim c -r examples/crud_demo.nim       # browse and edit customer records
nim c -r examples/settings_demo.nim   # a preferences app
nim c -r examples/controls_demo.nim   # the basic controls
nimble examples                       # build them all into build/examples
```

## Run the tests

The suite runs headless (SDL offscreen driver, software renderer):

```
scripts/test.sh              # debug build
scripts/test.sh -d:release   # extra nim flags are passed through
nimble test                  # same as scripts/test.sh
```

Each run builds into `build/tests/run-<pid>/`; that folder is removed when all
tests pass, and keeps the per-test logs (`<name>.log`) when one fails.

## Upgrading from 0.10.x

| If your project uses… | Check when moving to 0.11 |
|---|---|
| [CodeEdit](components/codeedit.md) | `encoding` is a writable `TextEncoding`. Use `encodingName(ed.encoding)` for display text. |
| [FloatSpinEdit](components/path-and-float-edits.md) | Keep the value, limits and increment in `float64` variables to preserve precision. |
| [Event handlers](guide/application-and-forms.md) | The default handler displays an error dialog and continues. In automated tests set `Application.reraiseErrors = true` before running the event loop to propagate errors. |
| [Context menus](popups-menus.md) | Text controls supply an edit menu when no popup is assigned. Set `handled = true` in `onContextPopup` to suppress it. |
| [RichView](components/richview.md) | Check the tab order even for documents without links. A nonempty document can now take focus. |

See the [release notes](../CHANGELOG.md#0110---2026-12-26) for the complete list.

## Next steps

* [Application and forms](guide/application-and-forms.md)
* [Layout](guide/layout.md)
* [Online Component Reference](https://vyrnexis.github.io/nimvcl/) (light and dark previews, properties, events, and examples)
* [Component reference (markdown)](README.md#components)

[Back to the index](README.md)
