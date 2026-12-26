# Application and forms

`Application` is the global object that owns the event loop. A `Form` is one
top-level window (Delphi `TForm`). Every form is one SDL3 window.

## Run an application

```nim
import nimvcl

let main = newForm(nil, 400, 300)
main.caption = "My app"
Application.run(main)       # shows `main`, loops until it closes
```

Closing the main form ends the program. The other open forms are closed first, in
the same way, and one that stays open (its `onCloseQuery` said no) keeps the main
form open too. You can also call `Application.terminate()` from any handler.

Useful `Application` members:

| Member | Description |
|---|---|
| `run(form)` | Show the form and run the loop |
| `terminate()` | Leave the loop |
| `mainForm`, `activeForm`, `forms` | The registry of open forms |
| `onActivate`, `onDeactivate: proc()` | The application got or lost the keyboard focus; moving between its own windows fires neither. `active` tells the state |
| `onIdle: proc()` | Called after each batch of events |
| `showError(message, details = "")` | Show an error in the system's message box, see [Errors](#errors) |
| `onException: proc(e: ref Exception)` | Replaces what happens to an exception that leaves a handler, a queued job, layout or paint, see [Errors](#errors) |
| `theme = themeDark()` | Switch the theme, see [theming](theming.md) |
| `appId` | Application ID hint (`SDL_APP_ID`) for Wayland/X11 desktop integration and StatusNotifierItem |
| `stayAliveWhenHidden` | Keep `Application.run` alive when all forms are hidden (and on main form `caHide`) until `terminate()` |
| `clipboard` | Read or write the clipboard text |
| `clipboardImage`, `clipboardFiles` | Read or write a picture (nil: none) or the paths of copied files |
| `clipboardHtml` | Formatted text as HTML, or "". It comes from another program, so do not trust it |
| `setClipboard(content)` | One thing in several forms, so each program takes what it can use: `ClipboardContent(text: "Hi", html: "<b>Hi</b>")`. Also `image` and `files` |
| `clipboardHas(format)` | `cfText`, `cfImage`, `cfHtml` or `cfFiles`: whether Paste can be enabled |
| `onClipboardChange: proc(text: string)` | The clipboard text changed (this app or another); not fired for empty or repeated text. Checked on clipboard updates, window focus and `clipboard=`; the first check after setting the handler reports the current text once |
| `cursor` | The mouse cursor for the whole application (VCL `Screen.Cursor`); `crDefault` gives it back to the controls |
| `withWaitCursor: ...` | Show the wait cursor while the indented code runs |
| `openUrl(url)` | Open a web address or `mailto:` link in the user's browser or mail program |
| `openFile(path)` | Open a file or folder in its default application |
| `primarySelection` | The text selected with the mouse on Linux and BSD, which a middle click pastes; text controls handle it themselves |
| `userZoom` | Zoom of the whole user interface, 0.5 to 3, see [scaling](theming.md#hidpi-and-scaling-contract) |
| `processMessages(timeoutMs = 0)` | Pump events by hand inside a long loop |

The loop blocks while nothing happens, so an idle app costs no CPU.

The free proc `addShutdownHook(hook: proc() {.nimcall.})` registers a module-level
cleanup that runs after the forms are freed, for state that must not outlive one
`init`/`shutdown` cycle.

Offer the same selection as text and HTML. The separate **Paste image**
button is enabled only when the clipboard holds an image.

```nim
let copyBtn = newButton(form, "Copy", 16, 16)
let pasteBtn = newButton(form, "Paste image", 110, 16, 130, 30)
copyBtn.onClick = proc(sender: Control) =
  Application.setClipboard ClipboardContent(text: "Total: 42",
                                            html: "Total: <b>42</b>")
pasteBtn.onClick = proc(sender: Control) =
  let img = Application.clipboardImage          # nil when there is none
  if img != nil: echo img.width, " x ", img.height
Application.onIdle = proc() =
  pasteBtn.enabled = Application.clipboardHas(cfImage)
```

## Errors

Catch the errors you expect and report them with `showError`:

```nim
btnSave.onClick = proc(sender: Control) =
  try: writeFile(path, memo.text)
  except IOError as e: Application.showError("The file was not saved.", e.msg)
```

It takes text, not an exception, uses the system's own simple message box, and
can be called from any thread. One box is shown at a time. A second error,
errors during `shutdown` and errors of a program without a display go to stderr.

An exception that you do not catch does not end the program. It is written to
stderr, its message is shown in the same box, and the program goes on. For a
Defect, which is a bug such as an index out of range, the box advises to save and
restart. The same error is not shown again and again: a paint or idle handler
that keeps failing is reported once, until it works again.

| Member of `Application` | Description |
|---|---|
| `onException: proc(e: ref Exception)` | Your own handling of an uncaught exception; nothing else happens then |
| `onShowError: proc(message, details: string)` | Your own box for `showError` and for uncaught exceptions |
| `reraiseErrors: bool` | Let uncaught exceptions end the loop. For tests, so that a failed assertion in a handler fails the test; `-d:nimvclReraiseErrors` turns it on from the start |

With `--panics:on` a Defect ends the program at once, before any of this.

## Form properties

```nim
let f = newForm(nil, 480, 320)
f.caption = "Settings"
f.position = poScreenCenter         # poDesigned | poScreenCenter | poMainFormCenter
f.borderStyle = bsSingle            # bsSizeable | bsSingle | bsNone
f.formStyle = fsStayOnTop           # fsNormal | fsStayOnTop
f.keyPreview = true                 # the form sees keys before the focused control
f.icon = loadImage("app.png")       # the window icon (task bar and title bar)
```

| Property / event | Description |
|---|---|
| `menu` | The form's `MainMenu`, see [menus](../components/menus.md); a `MainMenu` object in a form file is the menu already, so `menu` is only written for a menu that is not a child of the form |
| `icon` | The window icon, an `Image` (set through SDL when the window is created and when changed). A form without one, including `messageDlg` and the other built-in dialogs, shows the main form's icon; its own `icon` stays nil. A form file stores its path: `icon = 'images/app.png'` |
| `activeControl` | The focused control (settable) |
| `modalResult` | A value other than `mrNone` closes a modal form |
| `windowState`, `fullScreen` | `wsNormal`, `wsMinimized`, `wsMaximized`; and covering the whole display without a title bar |
| `opacity` | 1 (opaque) to 0, for the whole window. Not every desktop can do it |
| `borderIcons` | Which of `biMinimize` and `biMaximize` the title bar has. Windows only; elsewhere the window manager decides |
| `onDropFiles(sender, files)`, `onDropText(sender, text)` | Files or text were dropped on the form; `dropPos` is where, and `f.controlAtPoint(f.dropPos)` the control there |
| `onCreate` | Once, when a form made with the `form` macro, `loadForm` or `loadNfm` is complete, before it has a window. A form built by hand calls `notifyCreated` for it |
| `onShow`, `onHide`, `onActivate`, `onDeactivate` | `NotifyEvent`s |
| `onCloseQuery(sender, canClose: var bool)` | Set `canClose = false` to veto closing |
| `onClose(sender, action: var CloseAction)` | `caHide`, `caFree` or `caNone` (abort) |

Methods: `show`, `hide`, `close`, `showModal`, `bringToFront` (also
`bringToFront(activationToken)` to show if hidden and pass a temporary
`XDG_ACTIVATION_TOKEN` around show/raise on Wayland).

`flash()` asks for attention without taking the focus: the taskbar button is
marked until the user activates the form. `setTaskbarProgress(state, value)` shows a
task's progress on that button (SDL 3.4, on desktops that support it):

```nim
form.setTaskbarProgress(tsNormal, 0.4)     # 40%; also tsPaused, tsError, tsIndeterminate
form.setTaskbarProgress(tsNone)            # takes it away
```

A [ProgressBar](../components/progressbar.md) with `showInTaskbar = true` does this by
itself, and [FormStorage](../components/formstorage.md) remembers a form's size and
place between runs.

Ask before closing:

```nim
form.onCloseQuery = proc(sender: Form, canClose: var bool) =
  canClose = messageDlg("Quit without saving?", mtConfirmation,
                        {mbYes, mbNo}) == mrYes
```

For tray applications that minimize to the system tray instead of exiting:

```nim
Application.appId = "org.example.myapp"
Application.stayAliveWhenHidden = true
form.onClose = proc(sender: Form, action: var CloseAction) =
  action = caHide                     # hides the window without terminating
```

Call `form.bringToFront()` from a [TrayIcon](../components/trayicon.md) or
[Notifier](../components/notifier.md) callback to restore the window, and
`Application.terminate()` to exit. A system quit request still calls `close`
on visible documents when the main form is hidden. A document can veto the
request with `onCloseQuery` or `caNone`.

## Several windows

Make more forms and call `show`. Each one has its own window, theme and focus.

```nim
let tools = newForm(nil, 200, 300)
tools.caption = "Tools"
tools.show()
```

## Modal forms

`showModal` shows a form, blocks the other forms, and returns a `ModalResult`
when the form is done. A button with a `modalResult` closes the form with that
result when clicked. If a close handler raises, the application reports the
exception and clears the pending result so the user can correct the problem
and try again.

```nim
proc askName(): string =
  let dlg = newForm(nil, 300, 120)
  dlg.caption = "Name"
  let edit = newEdit(dlg, "", 16, 16, 268)
  let ok = newButton(dlg, "OK", 120, 64, 80, 30)
  ok.modalResult = mrOk
  ok.isDefault = true                 # Enter clicks it
  let cancel = newButton(dlg, "Cancel", 204, 64, 80, 30)
  cancel.modalResult = mrCancel
  cancel.isCancel = true              # Esc clicks it
  if dlg.showModal() == mrOk: edit.text else: ""
```

`withModal(dlg): body` shows the form modally, runs `body` once it is closed
(`dlgResult` holds the `ModalResult`) and frees the form's window afterwards,
also when `body` raises; `dlg.executeModalForm()` does the same and returns the
result. The form object and its controls stay, so `edit.text` can still be read.

```nim
withModal(dlg):
  if dlgResult == mrOk: name = edit.text
```

A button sets the form's `modalResult` before its `onClick` runs, so the handler
can veto closing by setting `form.modalResult = mrNone` (to validate the input
first, say). Closing the window gives `mrCancel`. A modal form is centered on the active
form. For simple questions use the ready-made [dialogs](../components/dialogs.md)
(`messageDlg`, `inputQuery`, `inputPassword`) or a
[TaskDialog](../components/taskdialog.md).

`modalActive()` is true while any modal form, or a form-less modal state such as
a native file dialog, is open. Use it to hold back work (a timer that opens a
window, say) until the user has answered.

## Host mode: embed the UI in your own SDL3 app

If you already have an SDL3 window and render loop, skip `Application` and
`Form`. Build a `Container` tree and give it to a `Host`. You keep the window and
the renderer.

```nim
import sdl3 except Color, Cursor
import nimvcl

discard initSdl()
let win = createWindow("my game", 640, 400, WINDOW_HIGH_PIXEL_DENSITY)
let ren = createRenderer(win, nil)

let root = newContainer()               # transparent, follows the window size
let btn = newButton(root, "Pause", 10, 10, 90, 30)
btn.onClick = proc(sender: Control) = echo "paused"

let host = newHost(win, ren, root)
var running = true
while running:
  var ev: Event
  while pollEvent(ev):
    if ev.`type` == EVENT_QUIT: running = false
    elif host.handleEvent(ev): continue   # the UI used it
    # ... your own event handling ...
  # ... draw your scene with `ren` ...
  host.paint()                            # draws the UI on top, no clear/present
  discard renderPresent(ren)
host.close()                              # before destroying the renderer
destroyRenderer ren
destroyWindow win
```

`Timer` works in host mode too: it fires from `handleEvent`. Menus, hints and
popups need `Application`, so they are for form mode.

[Back to the index](../README.md)
