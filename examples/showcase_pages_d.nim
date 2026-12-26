## Showcase page 12: the code editor, find in a Memo, dialogs that ask, and
## desktop notifications.

import std/strutils
import nimvcl
import nimvcl/controls/[completion, notifier]
import ./showcase_common

const
  SampleCode = """import std/strutils

type
  Customer = object
    name, email: string
    seats: int

# A long comment goes on in further rows when word wrap is on. The line number counts lines, not rows, and Up, Down, Home and End go by rows.
proc invoiceText(customer: Customer, pricePerSeat: float): string =
  let total = customer.seats.float * pricePerSeat
  result = customer.name & ": " & formatFloat(total, ffDecimal, 2) & " for " & $customer.seats & " seats, sent to " & customer.email

for name in ["Ada", "Grace", "Linus"]:
  let customer = Customer(name: name, email: name.toLowerAscii & "@example.com", seats: 5)
  echo invoiceText(customer, 12.5)
"""
  SampleText = "Find works in a Memo too.\n\nType in the bar above, then press F3 for the next match and " &
    "Shift+F3 for the one before. Replace All is one undo step.\n\n" &
    "The memo wraps its text, and a match that goes over two rows is marked on both."

proc buildEditor(ctx: Showcase, host: Container) =
  let bar = newPanel(host, "", 0, 0, 100, 44)
  bar.align = alTop
  bar.borderStyle = pbNone
  let ed = newCodeEdit(host, SampleCode)
  ed.align = alClient
  ed.margins = spacing(10, 0, 10, 10)
  ed.highlighter = newNimHighlighter()
  ed.wordWrap = true
  ed.autoComplete = true
  ed.autoCompleteMin = 2
  ed.wordCompletion = true
  ed.onCompletion = proc(e: CodeEdit, prefix: string, items: var seq[CompletionItem]) =
    for (name, detail, kind) in [("name", "string", ckField), ("email", "string", ckField),
                                 ("seats", "int", ckField), ("result", "string", ckVariable),
                                 ("toUpperAscii", "string", ckFunction),
                                 ("toLowerAscii", "string", ckFunction),
                                 ("discard", "", ckKeyword), ("import", "", ckKeyword)]:
      items.add CompletionItem(text: name, detail: detail, kind: kind)
  ed.onCompletionAccept = proc(e: CodeEdit, item: CompletionItem) = ctx.say "Inserted " & item.text
  ctx.codeEdit = ed

  let wrap = newCheckBox(bar, "Word wrap", true, 12, 10)
  wrap.onChange = proc(s: Control) = ed.wordWrap = wrap.checked
  let map = newCheckBox(bar, "Minimap", false, 120, 10)
  map.onChange = proc(s: Control) = ed.showMinimap = map.checked
  let find = newButton(bar, "Find...", 220, 7, 80, 30)
  find.onClick = proc(s: Control) = ed.showFindBar(true)
  let complete = newButton(bar, "Complete", 308, 7, 90, 30)
  complete.onClick = proc(s: Control) =
    ed.setFocus()
    ed.showCompletion()
  discard ctx.mutedLabel(bar, "Save as", 424, 13)
  let enc = newComboBox(bar, csDropDownList, 480, 7, 150, 30)
  for e in TextEncoding: enc.items.add encodingName(e)
  enc.itemIndex = 0
  enc.onChange = proc(s: Control) =
    if enc.itemIndex >= 0:
      ed.encoding = TextEncoding(enc.itemIndex)
      ctx.say "A file saved now is " & encodingName(ed.encoding)

proc buildAsking(ctx: Showcase, host: Container) =
  let a = card(host, "Find in a Memo", 10, 10, 385, 430)
  let bar = newFindBar(a)
  bar.align = alTop
  let memo = newMemo(a, SampleText)
  memo.align = alClient
  memo.wordWrap = true
  bar.memo = memo
  bar.replaceMode = true

  let b = card(host, "Ask", 409, 10, 385, 200, {akLeft, akTop, akRight})
  discard ctx.mutedLabel(b, "Several fields, checked before OK closes the box", 16, 30)
  let signIn = newButton(b, "Sign in...", 16, 54, 130, 32)
  signIn.onClick = proc(s: Control) =
    var fields = @[InputField(prompt: "User name"), InputField(prompt: "Password", password: true)]
    let ok = inputQuery("Sign in", fields, proc(f: seq[InputField]): string =
      if f[0].value.strip.len == 0: "Enter a user name"
      elif f[1].value.len < 4: "The password needs at least four characters"
      else: "")
    ctx.say(if ok: "Hello, " & fields[0].value else: "Cancelled")
  let password = newButton(b, "Password...", 156, 54, 130, 32)
  password.onClick = proc(s: Control) =
    var value = ""
    if inputPassword("Unlock", "Password for this file", value):
      ctx.say $value.len & " characters entered"

  discard ctx.mutedLabel(b, "A task dialog: own buttons, details and a check box", 16, 104)
  let task = newButton(b, "Close file...", 16, 128, 130, 32)
  let td = newTaskDialog(host)
  td.caption = "nimvcl showcase"
  td.title = "Save the changes to report.txt?"
  td.text = "The file was changed ten minutes ago and has not been saved since."
  td.mainIcon = tdiWarning
  td.buttons = @["&Save", "&Don't save"]
  td.commonButtons = {mbCancel}
  td.expandedText = "/home/ada/documents/report.txt\n214 lines, UTF-8\n12 lines changed"
  td.verificationText = "Do the same for all files"
  task.onClick = proc(s: Control) =
    if td.execute():
      ctx.say ["Saved", "Not saved"][max(td.buttonIndex, 0)] &
        (if td.verificationChecked: ", and so for all files" else: "")
    else: ctx.say "Cancelled"

  let c = card(host, "Notify", 409, 220, 385, 220, {akLeft, akTop, akRight})
  let note = newNotifier(host)
  note.appName = "nimvcl showcase"
  let what = ctx.mutedLabel(c, "A message on the desktop, with a button (Linux)", 16, 30)
  note.onAction = proc(id: uint32, key: string) = ctx.say "Notification button: " & key
  note.onClosed = proc(id: uint32, reason: uint32) = ctx.say "The notification is gone"
  let send = newButton(c, "Notify me", 16, 54, 130, 32)
  send.onClick = proc(s: Control) =
    let id = note.notify("Showcase", "The report is ready.", [NotifyAction(id: "open", label: "Open it")])
    if id == 0: what.caption = "No notification service answered here"

proc buildEditorPage*(ctx: Showcase, body: Container) =
  let pages = newPageControl(body)
  pages.align = alClient
  ctx.editorPages = pages
  let editor = newTabSheet(pages, "Code &editor")
  let asking = newTabSheet(pages, "&Find, ask and notify")
  buildEditor(ctx, editor)
  buildAsking(ctx, asking)
