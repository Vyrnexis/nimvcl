# ShellTreeView and ShellListView

The folders of the computer as a tree, and the files of one folder as a list
(Delphi `TShellTreeView` and `TShellListView`). Linked, they make a file browser.

In the NimRAD Tool Palette, both live under **Data**.

## Quick example

```nim
let folders = newShellTreeView(form, "", 16, 16, 220, 300)
let files = newShellListView(form, "", 250, 16, 420, 300)
folders.fileList = files              # they follow each other
folders.path = "~"                    # the home folder

files.onOpenFile = proc(sender: Control, path: string) =
  Application.openFile(path)          # in its usual application
```

Both only read the disk. They never change, start or delete a file; what happens
to an opened file is up to `onOpenFile`.

## ShellTreeView

A [TreeView](treeview.md) that reads a folder when it is opened.

| Persisted property | Type | Description |
|---|---|---|
| `root` | `string` | The folder at the top. Empty (the default): the home folder, then `/` or all drives |
| `path` | `string` | The selected folder; `~` works as the home folder. Setting it opens the folders above it; empty when it does not exist or is outside `root` |
| `fileList` | `ShellListView` | The list that shows the files of the selected folder |
| `showHidden` | `bool` | Hidden folders too (default false): names with a dot in front, or on Windows the hidden attribute. Setting `path` to one shows it anyway |
| `showFiles` | `bool` | Files too (default false) |

| Method | Description |
|---|---|
| `pathOf(node)` | The full path of a node |
| `findPath(path)` | The node of a path, reading the folders on the way; nil when there is none |
| `reload()` | Reads the folders again; the open ones stay open. Also F5 |

`onChange` fires for another folder; `path` is the new one. `*` opens one level only,
because all levels would be the whole disk.

## ShellListView

A [ListView](listview.md) with the columns Name, Size, Type and Modified. All its
view styles work, `vsIcon` for example.

| Persisted property | Type | Description |
|---|---|---|
| `directory` | `string` | The folder shown; empty shows nothing |
| `filter` | `string` | Patterns for the files, such as `*.png;*.jpg` (empty: all) |
| `showHidden`, `showFolders` | `bool` | Default false and true |
| `autoNavigate` | `bool` | Opening a folder shows its files (default true) |
| `sortColumn`, `sortOrder` | `int`, `SortOrder` | 0 name, 1 size, 2 type, 3 date. Folders always come first. A click on the header changes them |

| Name | Description |
|---|---|
| `selectedPath`, `selectedPaths` | The full paths of the selection |
| `pathOf(row)`, `entry(row)` | The path of a row; its `name`, `isFolder`, `size` and `time` |
| `indexOfFile(name)` | The row of a file, or -1 |
| `lastError` | Why the folder cannot be read; the list shows it too |
| `open(row)` | What a double click does |
| `goUp()` | Shows the parent folder |
| `sortBy(column, order)` | Sorts |
| `reload()` | Reads the folder again; the selection stays |
| `copyToClipboard()` | Copies the selected files, for a file manager to paste |

| Event | Description |
|---|---|
| `onOpenFile(sender, path)` | A double click or Enter on a file |
| `onDirectoryChange(sender)` | Another folder is shown |

| Key | Action |
|---|---|
| Enter | Opens the folder or file |
| Backspace, Alt+Up | The parent folder |
| F5 | Reads the folder again |
| Ctrl+C | Copies the selected files |

## Tips

* Folders are read on the UI thread, when they are opened. Nothing watches the
  disk: call `reload` when your program changed something.
* To let the user drag files, set `dragMode = dmAutomatic` on the list and use
  `selectedPaths` in the `onDragDrop` of the target; in a ShellTreeView
  `pathOf(dropTarget)` is the folder under the mouse.
* To let the user rename files, set `readOnly = false` and rename the file in
  `onEdited`, then call `reload`. Check first that the new name is free, because
  `moveFile` replaces an existing file.
* `compareNames`, `matchesFilter` and `fileSizeText` work without the controls.

[Back to the index](../README.md)
