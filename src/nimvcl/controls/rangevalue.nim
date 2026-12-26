## `RangeValue`: the clamped integer `lo <= pos <= hi` behind the range
## controls (`TrackBar`, `ProgressBar`, `SpinEdit`). The setters return whether
## the position moved so the control can fire its change event once.

import std/math

type
  RangeValue* = object
    lo*, hi*, pos*: int

func parseWhole*(s: string, n: var int): bool =
  ## Reads `s` as a decimal integer with an optional sign. False, and `n` stays,
  ## for anything else and for a number too large for an `int`.
  var i = 0
  let neg = s.len > 0 and s[0] == '-'
  if s.len > 0 and s[0] in {'-', '+'}: i = 1
  if i >= s.len: return false
  var v = 0                               # negative, which has the larger range
  while i < s.len:
    let d = ord(s[i]) - ord('0')
    if d notin 0 .. 9 or v < (low(int) + d) div 10: return false
    v = v * 10 - d
    inc i
  if not neg and v == low(int): return false
  n = if neg: v else: -v
  true

# The whole `int` range is a valid range, so its length needs a `uint64`.

func spanU64*(lo, hi: int): uint64 =
  ## Exact distance `hi - lo` for any `lo <= hi`, including `low(int)..high(int)`.
  if hi <= lo: 0'u64
  else: cast[uint64](hi) - cast[uint64](lo)

func addOffset*(lo: int, offset: uint64): int =
  cast[int](cast[uint64](lo) + offset)

func subOffset*(hi: int, offset: uint64): int =
  cast[int](cast[uint64](hi) - offset)

func satAdd*(pos, delta, lo, hi: int): int =
  ## `pos + delta`, kept within `lo .. hi` (which hold `pos`) without overflow.
  if delta >= 0:
    let room = spanU64(pos, hi)
    let d = cast[uint64](delta)
    if d >= room: hi else: addOffset(pos, d)
  else:
    let room = spanU64(lo, pos)
    let d = 0'u64 - cast[uint64](delta)
    if d >= room: lo else: subOffset(pos, d)

func satMul*(a, b: int): int =
  ## `a * b` for numbers that are not negative, at most `high(int)`.
  if a != 0 and b > high(int) div a: high(int) else: a * b

func fraction*(lo, hi, pos: int): float64 =
  ## Where `pos` is between `lo` (0) and `hi` (1).
  let span = spanU64(lo, hi)
  if span == 0: 0.0 else: float64(spanU64(lo, clamp(pos, lo, hi))) / float64(span)

func atFraction*(lo, hi: int, f: float64): int =
  ## The whole number nearest to the fraction `f` of the way from `lo` to `hi`.
  let span = spanU64(lo, hi)
  let off = round(clamp(f, 0.0, 1.0) * float64(span))
  # a float64 rounds a span near high(uint64) up to one that does not fit
  if off >= float64(span) or off >= 18446744073709550592.0: hi
  else: addOffset(lo, uint64(off))

func tickStep*(span: uint64, frequency: int, maxTicks: float32): uint64 =
  ## The distance between ticks: a multiple of `frequency` that gives about
  ## `maxTicks` at most. A huge range with a small frequency must not draw
  ## thousands of lines on every paint.
  let f = uint64(max(frequency, 1))
  let ticks = float64(span div f) + 1
  let step = float64(f) * max(1.0, ceil(ticks / float64(max(maxTicks, 1'f32))))
  if step >= float64(span): max(span, 1) else: uint64(step)

func initRange*(lo, hi: int, pos = 0): RangeValue =
  RangeValue(lo: lo, hi: max(hi, lo), pos: clamp(pos, lo, max(hi, lo)))

proc setPos*(r: var RangeValue, v: int): bool =
  ## Moves the position (clamped); true when it changed.
  let nv = clamp(v, r.lo, r.hi)
  if nv == r.pos: return false
  r.pos = nv
  true

proc setMin*(r: var RangeValue, v: int): bool =
  ## New lower bound (the upper one follows when below it); true when the
  ## position had to move.
  r.lo = v
  if r.hi < v: r.hi = v
  r.setPos(r.pos)

proc setMax*(r: var RangeValue, v: int): bool =
  ## New upper bound (the lower one follows when above it); true when the
  ## position had to move.
  r.hi = v
  if r.lo > v: r.lo = v
  r.setPos(r.pos)
