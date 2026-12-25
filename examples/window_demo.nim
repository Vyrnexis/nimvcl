## The application and its window: errors, opening links, wait cursor, attention,
## full screen, opacity, dropped files and text, and values that can be empty.
##
## Run: nim r examples/window_demo.nim

import std/[os, strutils]
import nimvcl

let f = newForm(nil, 620, 470)
f.caption = "Application and window"
f.borderStyle = bsSizeable
f.keyPreview = true

let log = newMemo(f, "", 16, 290, 588, 164)
log.anchors = {akLeft, akTop, akRight, akBottom}
log.readOnly = true
log.followEnd = true
proc say(s: string) = log.lines.add s

proc button(caption: string, col, row: int, act: proc()) =
  let b = newButton(f, caption, 16 + float32(col) * 198, 16 + float32(row) * 40, 188, 32)
  b.onClick = proc(s: Control) = act()

button("Show an &error", 0, 0, proc() =
  Application.showError("The file was not saved.", "The disk is full."))
button("&Unhandled error", 1, 0, proc() =
  raise newException(ValueError, "Nobody caught this one"))
button("&Bug (index error)", 2, 0, proc() =
  var s = @[1]
  let i = s.len + paramCount()
  say $s[i])
button("Open nim-lang.&org", 0, 1, proc() =
  say "openUrl: " & $Application.openUrl("https://nim-lang.org"))
button("Open the &home folder", 1, 1, proc() =
  say "openFile: " & $Application.openFile(getHomeDir()))
button("&Wait cursor for 2 s", 2, 1, proc() =
  Application.withWaitCursor: sleep 2000
  say "Done waiting")
button("&Flash in 3 seconds", 0, 2, proc() =
  say "Switch to another window now"
  let t = newTimer(f, 3000)
  t.onTimer = proc(t: Timer) =
    t.enabled = false
    say "flash: " & $f.flash()
  t.enabled = true)
button("Full &screen (Esc ends)", 1, 2, proc() = f.fullScreen = not f.fullScreen)
button("Save &as (adds .txt)", 2, 2, proc() =
  let d = newSaveDialog()
  d.filters = @[("Text", "txt"), ("Markdown", "md"), ("All files", "*")]
  d.defaultExt = "txt"
  d.execute(proc(ok: bool, files: seq[string]) =
    say (if ok: "Would save " & files[0] & ", filter " & $d.filterIndex else: "Cancelled")))

newLabel(f, "Opacity", 16, 146)
let op = newTrackBar(f, 90, 140, 200, 32)
op.min = 20
op.max = 100
op.position = 100
op.onChange = proc(s: Control) = f.opacity = op.position / 100

let mini = newCheckBox(f, "Minimise button", true, 310, 146)
let maxi = newCheckBox(f, "Maximise button", true, 460, 146)
proc icons(s: Control) =
  var v: BorderIcons
  if mini.checked: v.incl biMinimize
  if maxi.checked: v.incl biMaximize
  f.borderIcons = v          # Windows only
mini.onChange = icons
maxi.onChange = icons

newLabel(f, "Amount", 16, 196)
let amount = newFloatSpinEdit(f, 0, 90, 190, 150, 28)
amount.maxValue = 1e9
amount.value = 1234567.89
amount.onChange = proc(s: Control) = say "Amount: " & $amount.value
newLabel(f, "Date", 310, 196)
let date = newDateEdit(f)
date.setBounds(360, 190, 150, 28)
date.allowEmpty = true
date.clear()
date.onChange = proc(s: Control) =
  say "Date: " & (if date.isEmpty: "(empty)" else: date.dateIso)

# one menu for two panels, and none on the third
let menu = newPopupMenu(f)
menu.addItem("&Which panel?", proc(s: MenuItem) =
  say "Opened for " & Control(menu.popupComponent).caption)
for i, name in ["Shared menu A", "Shared menu B", "Own handling"]:
  let p = newPanel(f, name, 16 + float32(i) * 198, 236, 188, 42)
  if i < 2: p.popupMenu = menu
  else:
    p.onContextPopup = proc(s: Control, pos: PointF, handled: var bool) =
      say "Right click at " & $int(pos.x) & ", " & $int(pos.y)
      handled = true

f.onKeyDown = proc(s: Control, key: var Key, shift: ShiftState) =
  if key == keyEscape and f.fullScreen:
    f.fullScreen = false
    key = Key(0)
f.onDropFiles = proc(s: Form, files: seq[string]) =
  say "Files at " & $int(f.dropPos.x) & ", " & $int(f.dropPos.y) & ": " & files.join(", ")
f.onDropText = proc(s: Form, text: string) = say "Text: " & text
Application.onActivate = proc() = say "The application got the focus"
Application.onDeactivate = proc() = say "The application lost the focus"

say "Drop files or text on the window. Right-click any text field for its edit menu."
let shot = getEnv("WINDOW_DEMO_SHOT")
if shot.len > 0: discard f.screenshot(shot)
else: Application.run(f)
