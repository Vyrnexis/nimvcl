# FormStorage

A non-visual component (`nimvcl/controls/formstorage`, re-exported by
`import nimvcl`) that remembers a form's normal size, position, maximized
state, all its `Splitter` positions and collapsed states, and custom key/value
pairs in an INI file.

Placed on a form, it restores before the form is first shown and saves when
the form closes. Multiple forms can share the same INI file without losing each
other's sections. Files are written via a temporary file and moved into place;
unreadable, damaged, or missing files change nothing and never raise.

## Quick example

```nim
let tabs = newTabControl(form, @["General", "Advanced"], 16, 16, 260, 30)
let storage = newFormStorage(form)
storage.onSave = proc(s: FormStorage) =
  s["lastTab"] = $tabs.tabIndex
storage.onRestore = proc(s: FormStorage) =
  if s.get("lastTab") == "1": tabs.tabIndex = 1
```

## Properties, methods and events

| Name | Type | Description |
|---|---|---|
| `active` | `bool` | Enables automatic save/restore (default `true`) |
| `fileName` | `string` | INI path; empty uses `<config dir>/<program name>/forms.ini` |
| `section` | `string` | INI section name; empty uses the form's `name` (or `"Form"`) |
| `save()` | `bool` | Saves bounds, splitters and custom values now |
| `restore()` | `bool` | Restores bounds, splitters and custom values now |
| `storage["key"] = value` | `string` | Stores a custom value for the next save |
| `storage.get("key", default)` | `string` | Reads a stored custom value |
| `onSave` | `FormStorageEvent` | Fired before saving so custom values can be written |
| `onRestore` | `FormStorageEvent` | Fired after restoring so custom values can be read |

## Notes

- Normal bounds are remembered while maximized or full screen; minimized is never saved.
- Saved positions off every current display are moved back into view, and sizes are clamped to the display and the form's constraints.
- On Wayland, window positioning is controlled by the compositor and is best effort.
- Saving keeps unrelated lines, comments, line endings and a UTF-8 byte order mark.
  A UTF-16 file is left untouched. A failed write returns `false` and leaves the prior file intact.
- Give each form that shares a file a `name` or a `section`.
- Forms are saved when they are closed; `hide` saves nothing.
- In design mode (`prepareForDesign`), `FormStorage` does nothing.

[Back to the index](../README.md)
