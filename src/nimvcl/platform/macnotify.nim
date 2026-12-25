## Notifications on macOS through `osascript`: the native interface refuses, or
## stops, a program that is not in a signed bundle. They show a title and a text;
## macOS tells nothing about clicks and has no buttons here. That a banner is gone
## is a guess by time. Never tried on a Mac: the tests use a stand-in for the
## program.

import std/[monotimes, times, os, osproc, unicode]
import ../private/utf8
import ./notifybackend

const
  BannerMs = 5000                # as long as macOS shows one
  MaxText = 800
  # The texts are arguments, never part of the script. The first one is not
  # used: `osascript` could take a title such as "-e" for an option.
  Script = [
    "on run argv",
    "display notification (item 3 of argv) with title (item 2 of argv) subtitle (item 4 of argv)",
    "end run"]

type
  Banner = object
    id: uint32
    process: Process             ## nil when it has finished
    gone: MonoTime

  MacNotifications* = ref object of NotifierBackend
    tool: string
    lastId: uint32
    open: seq[Banner]
    replaced: seq[Process]       ## still running

proc newMacNotifications*(tool = "/usr/bin/osascript"): MacNotifications =
  MacNotifications(tool: tool)

method available*(b: MacNotifications): bool = b.tool.len > 0 and fileExists(b.tool)

func shortened(s: string): string =
  result = utf8Safe(s)
  if result.len > MaxText and result.runeLen > MaxText: result = result.runeSubStr(0, MaxText) & "…"

method notify*(b: MacNotifications, appName, appIcon, summary, body: string,
               actions: openArray[NotifyAction], timeoutMs: int32,
               replacesId: uint32): uint32 =
  if not b.available: return 0
  var args: seq[string] = @[]
  for line in Script: args.add ["-e", line]
  args.add ["nimvcl", shortened(summary), shortened(body), shortened(appName)]
  let p = try: startProcess(b.tool, args = args, options = {})
          except OSError, IOError: return 0
  result = replacesId
  if result == 0:
    inc b.lastId
    if b.lastId == 0: b.lastId = 1
    result = b.lastId
  else:
    # the old banner cannot be taken back, but it is no longer this one
    for i in countdown(b.open.high, 0):
      if b.open[i].id == replacesId:
        if b.open[i].process != nil: b.replaced.add b.open[i].process
        b.open.delete i
  let ms = if timeoutMs > 0: int64(timeoutMs) else: BannerMs
  b.open.add Banner(id: result, process: p, gone: getMonoTime() + initDuration(milliseconds = ms))

method poll*(b: MacNotifications) =
  var closed: seq[tuple[id, reason: uint32]] = @[]
  let now = getMonoTime()
  for i in countdown(b.open.high, 0):
    var failed = false
    if b.open[i].process != nil:
      let code = b.open[i].process.peekExitCode()
      if code != -1:
        b.open[i].process.close()
        b.open[i].process = nil
        failed = code != 0
    # not before the process has finished: somebody has to collect it
    if failed or (b.open[i].process == nil and now >= b.open[i].gone):
      closed.add (b.open[i].id, if failed: nrUndefined else: nrExpired)
      b.open.delete i
  for i in countdown(b.replaced.high, 0):
    if b.replaced[i].peekExitCode() != -1:
      b.replaced[i].close()
      b.replaced.delete i
  for i in countdown(closed.high, 0):             # the oldest first
    if b.onClosed != nil: b.onClosed(closed[i].id, closed[i].reason)

method close*(b: MacNotifications) =
  for x in b.open:
    if x.process != nil: b.replaced.add x.process
  b.open.setLen 0
  for p in b.replaced:                  # a moment, so that no zombie stays
    discard p.waitForExit(2000)
    p.close()
  b.replaced.setLen 0
