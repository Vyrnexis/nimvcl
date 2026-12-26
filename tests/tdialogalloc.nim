## Force each C allocation to fail in isolation, including the foreign callback.
{.define: nimvclDialogAllocTest.}
import std/atomics
import nimvcl/platform/[dialogs, events, window]

var completions, received: int
proc done(token: int, ok: bool, files: seq[string], filter = -1) {.nimcall, gcsafe.} =
  inc completions
  received = token
  doAssert not ok and files.len == 0

initPlatform()
let parentWin = createPlatformWindow("DlgAllocTest", 100, 100, false, false, false)

let request = FileDialogRequest(
  title: "Pick",
  initialDir: ".",
  filters: @[("Text", "txt")],
  multiSelect: true,
  parent: parentWin,
)

# Request node, title, location, filter array, name, pattern.
for i in 1..6:
  failAllocation.store(i)
  showFileDialog(request, i, done)
  drainFileDialogReplies()
  doAssert completions == i and received == i
  doAssert failAllocation.load() == 0
  doAssert createPropCalls.load() == destroyPropCalls.load()
  doAssert submittedDialogs.load() == 0

# Individual SDL property setter failures:
# 1=title, 2=location, 3=many, 4=parent window, 5=filters ptr, 6=filters count.
for i in 1..6:
  let tok = 100 + i
  let prev = completions
  failPropSet.store(i)
  showFileDialog(request, tok, done)
  drainFileDialogReplies()
  doAssert completions == prev + 1 and received == tok
  doAssert failPropSet.load() == 0
  doAssert createPropCalls.load() == destroyPropCalls.load()
  doAssert submittedDialogs.load() == 0

# The simulator allocates its box, path list, two paths and thread argument
# before entering the native callback. Fail the array and each copy in turn.
let beforeSim = completions
for i in 6..8:
  let tok = 200 + i
  failAllocation.store(i)
  simulateForeignDialogReply(tok, done, ["one", "two"])
  drainFileDialogReplies()
  drainFileDialogReplies()
  doAssert completions == beforeSim + (i - 5) and received == tok
  doAssert failAllocation.load() == 0
parentWin.destroy()
quitPlatform()
