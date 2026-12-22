## Force each C allocation to fail in isolation, including the foreign callback.
{.define: nimvclDialogAllocTest.}
import std/atomics
import nimvcl/platform/[dialogs, events]

var completions, received: int
proc done(token: int, ok: bool, files: seq[string]) {.nimcall, gcsafe.} =
  inc completions
  received = token
  doAssert not ok and files.len == 0

initPlatform()
let request = FileDialogRequest(title: "Pick", initialDir: ".", filters: @[("Text", "txt")])
# Request node, title, location, filter array, name, pattern.
for i in 1..6:
  failAllocation.store(i)
  showFileDialog(request, i, done)
  drainFileDialogReplies()
  doAssert completions == i and received == i

# The simulator allocates its box, path list, two paths and thread argument
# before entering the native callback. Fail the array and each copy in turn.
for i in 6..8:
  failAllocation.store(i)
  simulateForeignDialogReply(i + 1, done, ["one", "two"])
  drainFileDialogReplies()
  drainFileDialogReplies()
  doAssert completions == i + 1 and received == i + 1
quitPlatform()
