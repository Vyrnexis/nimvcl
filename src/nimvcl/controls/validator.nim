## `Validator`: a non-visual component that validates one `Control` using its
## `ValueLink` interface (never touching the control's own events).
##
## Errors are shown via `Control.errorText`, which draws a danger-coloured
## frame around the whole control, replaces its tooltip hint, and reports the
## message and `asInvalid` state to accessibility. Multiple validators may
## share a control: the first failing one decides the text, and clearing one
## never clears another's error.

import std/[math, parseutils, unicode]
import ../core/[component, control, input]
import ./[minire, rangevalue]

type
  ValidatorKind* = enum
    vkText, vkInteger, vkNumber, vkEmail, vkPattern, vkDate

  ValidateOn* = enum
    voExit, voChange, voManual

  ValidateEvent* = proc(sender: Validator, value: string, message: var string)

  ValidatorLink = ref object of ValueLink
    owner: Validator

  Validator* = ref object of Component
    fControl: Control
    fLink: ValidatorLink
    fRequired: bool
    fKind: ValidatorKind
    fPattern: string
    fCompiled: Regex
    fCompiledPattern: string
    fCompileError: bool
    fMinLength, fMaxLength: int
    fMinValue, fMaxValue: float64
    fUseRange: bool
    fMessage: string
    fEnabled: bool
    fValidateOn: ValidateOn
    fIsValid: bool
    fErrorMessage: string
    fShownError: bool
    fDesigning: bool
    onValidate*: ValidateEvent

# ------------------------------------------------------------------ helpers

func isLeapYear(y: int): bool =
  (y mod 4 == 0 and y mod 100 != 0) or (y mod 400 == 0)

func daysInMonth(y, m: int): int =
  case m
  of 1, 3, 5, 7, 8, 10, 12: 31
  of 4, 6, 9, 11: 30
  of 2: (if isLeapYear(y): 29 else: 28)
  else: 0

func isValidDate(s: string): bool =
  if s.len != 10 or s[4] != '-' or s[7] != '-': return false
  for i in [0, 1, 2, 3, 5, 6, 8, 9]:
    if s[i] notin {'0'..'9'}: return false
  var y, m, d = 0
  if not (s[0..3].parseWhole(y) and s[5..6].parseWhole(m) and s[8..9].parseWhole(d)):
    return false
  if m < 1 or m > 12: return false
  y >= 1 and d >= 1 and d <= daysInMonth(y, m)

func isValidEmail(s: string): bool =
  if s.len == 0: return false
  var at = -1
  for i, ch in s:
    if ch in {' ', '\t', '\r', '\n'}: return false
    if ch == '@':
      if at >= 0: return false
      at = i
  if at <= 0 or at == s.high: return false
  let domain = s[at + 1 .. ^1]
  if '.' notin domain or domain[0] == '.' or domain[^1] == '.': return false
  for i in 0 ..< domain.high:
    if domain[i] == '.' and domain[i + 1] == '.': return false
  true

proc syncControlError(c: Control, clearIfNone: bool) =
  if c == nil: return
  for l in c.valueLinks:
    if l of ValidatorLink:
      let v = ValidatorLink(l).owner
      if v != nil and not v.fIsValid and v.fErrorMessage.len > 0:
        c.errorText = v.fErrorMessage
        return
  if clearIfNone:
    c.errorText = ""

proc setResult(v: Validator, ok: bool, msg: string) =
  let hadError = v.fShownError
  v.fIsValid = ok
  v.fErrorMessage = if ok: "" else: msg
  v.fShownError = not ok and msg.len > 0
  if v.fControl != nil:
    syncControlError(v.fControl, clearIfNone = hadError)

proc ensureCompiled(v: Validator): bool =
  if v.fPattern == v.fCompiledPattern and (v.fCompiled != nil or v.fCompileError):
    return not v.fCompileError
  v.fCompiledPattern = v.fPattern
  v.fCompiled = nil
  v.fCompileError = false
  if v.fPattern.len == 0:
    return true
  try:
    discard compileRegex(v.fPattern)       # "a)|(b" is wrong, though not in a group
    # anchored, so an alternation such as a|ab finds the match that fits
    v.fCompiled = compileRegex("^(?:" & v.fPattern & ")$")
    result = true
  except RegexError:
    v.fCompileError = true
    result = false

proc checkBuiltIn(v: Validator, text: string): string =
  if text.len == 0:
    if v.fRequired: return "This field is required"
    return ""
  let rlen = runeLen(text)
  if v.fMinLength > 0 and rlen < v.fMinLength:
    return "Must be at least " & $v.fMinLength & " characters"
  if v.fMaxLength > 0 and rlen > v.fMaxLength:
    return "Must be at most " & $v.fMaxLength & " characters"
  case v.fKind
  of vkText:
    return ""
  of vkInteger:
    var n = 0
    if not text.parseWhole(n):
      return "Must be an integer"
    if v.fUseRange:
      let fv = float64(n)
      if fv < v.fMinValue or fv > v.fMaxValue:
        return "Value is out of range"
    return ""
  of vkNumber:
    var d = 0.0
    if parseFloat(text, d) != text.len or classify(d) in {fcNan, fcInf, fcNegInf}:
      return "Must be a number"
    if v.fUseRange and (d < v.fMinValue or d > v.fMaxValue):
      return "Value is out of range"
    return ""
  of vkEmail:
    if not isValidEmail(text):
      return "Must be a valid email address"
    return ""
  of vkPattern:
    if not v.ensureCompiled():
      return "Invalid validation pattern"
    if v.fCompiled == nil:
      return ""
    var m = RegexMatch()
    if not findAt(v.fCompiled, text, 0, m) or m.aborted or
       m.a != 0 or m.b != text.len:
      return "Value does not match the required format"
    return ""
  of vkDate:
    if not isValidDate(text):
      return "Must be a valid date (YYYY-MM-DD)"
    return ""

# ------------------------------------------------------------------ getters

func control*(v: Validator): Control = v.fControl
func required*(v: Validator): bool = v.fRequired
func kind*(v: Validator): ValidatorKind = v.fKind
func pattern*(v: Validator): string = v.fPattern
func minLength*(v: Validator): int = v.fMinLength
func maxLength*(v: Validator): int = v.fMaxLength
func minValue*(v: Validator): float64 = v.fMinValue
func maxValue*(v: Validator): float64 = v.fMaxValue
func useRange*(v: Validator): bool = v.fUseRange
func message*(v: Validator): string = v.fMessage
func enabled*(v: Validator): bool = v.fEnabled
func validateOn*(v: Validator): ValidateOn = v.fValidateOn
func isValid*(v: Validator): bool = v.fIsValid
func errorMessage*(v: Validator): string = v.fErrorMessage

# ----------------------------------------------------------------- API

proc clearError*(v: Validator) =
  ## Clears this validator's error without affecting other validators on the
  ## same control.
  v.setResult(true, "")

proc validate*(v: Validator): bool =
  ## Checks `control.valueText` and updates `isValid`, `errorMessage` and
  ## `control.errorText`. Returns true when valid (also in design mode or when
  ## disabled / unlinked).
  if v.fDesigning or not v.fEnabled or v.fControl == nil:
    return true
  let target = v.fControl
  let text = target.valueText
  var err = v.checkBuiltIn(text)
  if err.len > 0:
    if v.fMessage.len > 0: err = v.fMessage
    v.setResult(false, err)
    return false
  let h = v.onValidate        # copy: handler may clear/replace itself or free control
  if h != nil:
    # A callback can detach this validator or move it to another control.
    template stillLinked: bool =
      v.fControl == target and v.fEnabled and not v.fDesigning
    var customMsg = ""
    try:
      h(v, text, customMsg)
    except CatchableError:
      if stillLinked:
        v.setResult(false, if v.fMessage.len > 0: v.fMessage else: "Validation failed")
      raise
    if not stillLinked: return true
    if customMsg.len > 0:
      v.setResult(false, customMsg)
      return false
  v.setResult(true, "")
  true

# ------------------------------------------------------------------ setters

proc `control=`*(v: Validator, c: Control) =
  if c == v.fControl: return
  let old = v.fControl
  let hadError = v.fShownError
  if old != nil and v.fLink != nil:
    old.removeValueLink(v.fLink)
  v.fControl = c
  v.fIsValid = true
  v.fErrorMessage = ""
  v.fShownError = false
  if old != nil:
    syncControlError(old, clearIfNone = hadError)
  if c != nil:
    if v.fLink == nil:
      v.fLink = ValidatorLink(owner: v)
    c.addValueLink(v.fLink)

proc `required=`*(v: Validator, b: bool) = v.fRequired = b
proc `kind=`*(v: Validator, k: ValidatorKind) = v.fKind = k

proc `pattern=`*(v: Validator, p: string) =
  if p == v.fPattern: return
  v.fPattern = p
  v.fCompiled = nil
  v.fCompiledPattern = ""
  v.fCompileError = false

proc `minLength=`*(v: Validator, n: int) = v.fMinLength = max(n, 0)
proc `maxLength=`*(v: Validator, n: int) = v.fMaxLength = max(n, 0)
proc `minValue=`*(v: Validator, x: float64) = v.fMinValue = x
proc `maxValue=`*(v: Validator, x: float64) = v.fMaxValue = x
proc `useRange=`*(v: Validator, b: bool) = v.fUseRange = b
proc `message=`*(v: Validator, m: string) = v.fMessage = m

proc `enabled=`*(v: Validator, b: bool) =
  if b == v.fEnabled: return
  v.fEnabled = b
  if not b:
    v.clearError()

proc `validateOn=`*(v: Validator, m: ValidateOn) = v.fValidateOn = m

# --------------------------------------------------------------- lifecycle

method valueChanged(l: ValidatorLink, c: Control, done: bool) =
  let v = l.owner
  if v == nil or v.fDesigning or not v.fEnabled or v.fControl != c: return
  # An error that shows is checked again for every change, so it goes away as
  # soon as the value is right. A value set by code shows no new error: a form
  # that is filled or emptied would be all red.
  if v.fValidateOn == voChange or not v.fIsValid:
    discard v.validate()

method valueLeft(l: ValidatorLink, c: Control) =
  let v = l.owner
  if v == nil or v.fDesigning or not v.fEnabled or v.fControl != c: return
  if v.fValidateOn != voManual or not v.fIsValid:
    discard v.validate()

method controlFreed(l: ValidatorLink, c: Control) =
  let v = l.owner
  if v == nil or v.fControl != c: return
  v.fControl = nil
  v.fIsValid = true
  v.fErrorMessage = ""
  v.fShownError = false

method releaseResources*(v: Validator) =
  let old = v.fControl
  let hadError = v.fShownError
  if old != nil and v.fLink != nil:
    old.removeValueLink(v.fLink)
  v.fControl = nil
  v.fIsValid = true
  v.fErrorMessage = ""
  v.fShownError = false
  if old != nil:
    syncControlError(old, clearIfNone = hadError)
  if v.fLink != nil:
    v.fLink.owner = nil
    v.fLink = nil
  procCall releaseResources(Component(v))

method prepareForDesign*(v: Validator) =
  v.fDesigning = true
  v.clearError()
  procCall prepareForDesign(Component(v))

proc initValidator*(v: Validator, owner: Component = nil) =
  v.initComponent(owner)
  v.fEnabled = true
  v.fValidateOn = voExit
  v.fIsValid = true
  v.fLink = ValidatorLink(owner: v)

proc newValidator*(owner: Component = nil, control: Control = nil): Validator {.discardable.} =
  new result
  result.initValidator(owner)
  if control != nil:
    result.control = control

# ------------------------------------------------------------- validateAll

proc collectValidators(c: Component, acc: var seq[Validator]) =
  if c == nil: return
  let owned = c.components
  for child in owned:
    if child of Validator:
      acc.add Validator(child)
    collectValidators(child, acc)

proc validateAll*(root: Component): bool =
  ## Runs every enabled `Validator` owned by `root` (including nested frames
  ## and containers), skipping controls that are disabled or that the user cannot
  ## get to. Shows all errors and focuses the first invalid control: in tab
  ## order when it is visible, otherwise its page is turned to. Returns true when all checked validators pass.
  if root == nil: return true
  var validators: seq[Validator] = @[]
  collectValidators(root, validators)
  var bad: seq[Control] = @[]
  result = true
  for v in validators:
    if v.fDesigning or not v.fEnabled: continue
    let c = v.fControl
    if c == nil or not c.canReveal or not c.isEnabled: continue
    if not v.validate():
      result = false
      if c notin bad: bad.add c
  if not result and bad.len > 0 and root of Container:
    let stops = tabStops(Container(root))
    for s in stops:
      for b in bad:
        if s == b or s == b.focusTarget or b == s.focusTarget:
          setFocus(s)
          return false
    if bad[0].canReveal(show = true): bad[0].setFocus()
