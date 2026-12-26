# SearchEdit

`SearchEdit` (VCL `TSearchBox`) is a single-line search field built on `EditBase`. It draws a magnifier icon at the left and a clear (`×`) button at the right when the text is non-empty and editable.

## Quick example

```nim
let search = newSearchEdit(form, "Filter items...", 16, 16, 240)
search.searchDelay = 250
search.suggestions = @["alpha", "alpine", "beta"]
search.onSearch = proc(sender: Control) =
  echo "searching: ", SearchEdit(sender).text
```

## Properties

| Property | Type | Default | Description |
| --- | --- | --- | --- |
| `text` | `string` | `""` | Current search text. |
| `placeholder` | `string` | `"Search"` | Hint shown when empty. |
| `readOnly` | `bool` | `false` | Disables editing and hides the clear button. |
| `searchDelay` | `int` | `300` | Debounce delay in ms before `onSearch` fires (`0` = every change). |
| `suggestions` | `seq[string]` | `@[]` | Forwarded to the inner `Edit`. |
| `suggestMinChars` | `int` | `1` | Forwarded to the inner `Edit`. |
| `suggestMode` | `SuggestMode` | `smPrefix` | Forwarded to the inner `Edit`. |
| `maxSuggestions` | `int` | `8` | Forwarded to the inner `Edit`. |

## Events

- `onChange: NotifyEvent` — fires when the text changes.
- `onSearch: NotifyEvent` — fires after `searchDelay` ms of inactivity, immediately on Enter, immediately when clicking clear or pressing Escape on non-empty text, and when emptied. Except for Enter, it never fires twice for the same text.
- `onGetSuggestions`, `onSuggestionPicked` — forwarded to the inner `Edit`.

## Keys

- **Enter** — fires `onSearch` immediately (unless a suggestion item is highlighted).
- **Escape** — closes the suggestion popup if open; otherwise clears non-empty text (left alone when empty or read-only).

## Methods

- `searchNow()` — fires `onSearch` immediately for the current text (like pressing Enter).
- `clear()` — clears the text (unless `readOnly`) and fires `onSearch` immediately.
- `edit` — the inner `Edit` (inherited from `EditBase`).

[Back to the index](../README.md)
