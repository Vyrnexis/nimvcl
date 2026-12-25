# Validator

A non-visual component that validates one `Control` through its `ValueLink` interface without touching the control's events. Errors are displayed via `Control.errorText`: a danger-coloured frame around the control (including composite controls such as `SpinEdit` and `ComboBox`), the message as the tooltip hint, and the description and `asInvalid` state in accessibility.

```nim
let email = newEdit(form, "", 16, 16, 220, 28)
let v = newValidator(form, email)
v.required = true
v.kind = vkEmail
v.validateOn = voExit

if not validateAll(form):
  echo "Fix the highlighted fields"
```

## Properties

| Property | Type | Default | Description |
|---|---|---|---|
| `control` | `Control` | `nil` | Control to validate (saved as a component link in form files) |
| `enabled` | `bool` | `true` | Disabling clears the validator's error |
| `required` | `bool` | `false` | Empty text fails when true; otherwise empty text is valid |
| `kind` | `ValidatorKind` | `vkText` | `vkText`, `vkInteger`, `vkNumber`, `vkEmail`, `vkPattern`, `vkDate` |
| `pattern` | `string` | `""` | Regex (`controls/minire.nim`) that must match the entire text when `kind = vkPattern` |
| `minLength` | `int` | `0` | Minimum rune length (`0` = no minimum) |
| `maxLength` | `int` | `0` | Maximum rune length (`0` = no maximum) |
| `minValue` | `float64` | `0.0` | Lower bound for `vkInteger`/`vkNumber` when `useRange = true` |
| `maxValue` | `float64` | `0.0` | Upper bound for `vkInteger`/`vkNumber` when `useRange = true` |
| `useRange` | `bool` | `false` | Enables `minValue`/`maxValue` checking |
| `message` | `string` | `""` | Custom error message overriding the built-in English text |
| `validateOn` | `ValidateOn` | `voExit` | `voExit`, `voChange`, or `voManual` |

## Events

| Event | Signature | Description |
|---|---|---|
| `onValidate` | `ValidateEvent` | Runs after built-in rules pass; setting `message` to a non-empty string fails validation |

## Methods and Procs

| Name | Description |
|---|---|
| `newValidator(owner, control)` | Creates a validator linked to `control` |
| `validate()` | Checks `control.valueText`, updates `errorText`, returns `true` when valid |
| `clearError()` | Clears this validator's error without clearing other validators' errors |
| `isValid` | Result of the last validation (default `true`) |
| `errorMessage` | Error message from the last validation (default `""`) |
| `validateAll(root)` | Checks every enabled validator owned by `root` (including nested frames), skips hidden/disabled controls, and focuses the first invalid control in tab order |
