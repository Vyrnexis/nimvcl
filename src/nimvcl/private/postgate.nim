## Coordinate producers with SDL teardown. Never hold the mutex while posting
## to SDL, which can call an event filter synchronously on the posting thread.
import std/locks

var
  mutex: Lock
  drained: Cond
  accepting: bool
  beforeFirstInit = true
  generation: uint64
  active: int

initLock(mutex)
initCond(drained)

proc openPosts*() =
  withLock mutex:
    beforeFirstInit = false
    inc generation
    accepting = true

proc currentGeneration*(): uint64 =
  withLock mutex: result = generation

proc beginPost*(expected = 0'u64, allowBeforeInit = false): bool =
  withLock mutex:
    result = (accepting or (allowBeforeInit and beforeFirstInit)) and
      (expected == 0 or expected == generation)
    if result: inc active

proc endPost*() =
  withLock mutex:
    dec active
    if not accepting and active == 0: signal(drained)

proc closePosts*() =
  ## UI thread only. Drain producers before dropping queues or resetting IDs,
  ## then advance the generation so queued replies from the closed session
  ## expire immediately even before the next `openPosts`.
  withLock mutex:
    beforeFirstInit = false
    accepting = false
    while active > 0: wait(drained, mutex)
    inc generation
