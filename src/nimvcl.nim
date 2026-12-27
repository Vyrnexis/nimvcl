## nimvcl: a Delphi VCL-style UI library for Nim, drawn with SDL3.
##
## Umbrella module: re-exports the public API. `import nimvcl` is enough for an
## application; the individual modules stay importable for finer control.
##
## `platform/dialogs` (the raw SDL file-dialog calls) is not exported; use the
## `OpenDialog` / `SaveDialog` / `SelectFolderDialog` components of
## `controls/dialogs`.

when not defined(gcDestructors):
  {.error: "nimvcl requires --mm:orc or --mm:arc".}

import nimvcl/graphics/[color, geometry, path, font, image, emoji, context, canvas, rastersurface, imagecanvas]
import nimvcl/platform/[sdlutil, clipboard, events, window, dbus]
import nimvcl/core/[types, component, theme, control, layout, input, form,
                    timer, datamodule, application, host, fdwatch]
import nimvcl/controls/[common, label, linklabel, button, checkbox, radiobutton, panel,
                        paintbox, bevel, imagectl, edit, editbase, frame,
                        scrollbar, scrolling, scrollbox, listbox, menus, hint,
                        progressbar, trackbar, rangeslider, validator, datarows, datasource, spinedit, splitter, statusbar,
                        toolbar, pagecontrol, flowpanel, dialogs, taskdialog, printer, formstorage, colordialog,
                        fontdialog, memomodel, memo, combobox,
                        imagelist, viewsupport, virtualization, treeview, listview, shellviews,
                        gridmodel, grids, valuelist, actions, shortcutprofiles,
                        toggleswitch, segmentedcontrol, richview, trayicon, notifier,
                        checklistbox, pathedit, searchedit, shortcutedit, maskmodel, maskedit, calendar, collapsible, feedback, shapes]
import nimvcl/controls/docking
import nimvcl/controls/designsurface
import nimvcl/controls/[textencoding, codemodel, highlight, nimlexer, weblexers, markuplexer, markdown, folding, brackets, search,
                        codecommands, findbar, completion, codeedit, diffview]
import nimvcl/core/accessibility
import nimvcl/platform/atspi
import nimvcl/dsl/formmacro

export color, geometry, path, font, image, emoji, context, canvas, rastersurface, imagecanvas, sdlutil, clipboard, events, window, dbus
export types, component, theme, control, layout, input, form, timer, datamodule,
       application, host, fdwatch
export dialogs except DlgPad, IconSize, MaxTextWidth, BtnGap, BtnHeight, dlgResult,
       btnCaption, orderedButtons, defaultCaption, maxFormHeight   # shared with taskdialog
export common, label, linklabel, button, checkbox, radiobutton, panel, paintbox, bevel,
       imagectl, edit, editbase, frame, scrollbar, scrolling, scrollbox, listbox, menus,
       hint, progressbar, trackbar, rangeslider, validator, datarows, datasource, spinedit, splitter, statusbar, toolbar,
       pagecontrol, flowpanel, taskdialog, printer, formstorage, colordialog, fontdialog, memomodel, memo, combobox,
       imagelist, viewsupport, virtualization, treeview, listview, shellviews, gridmodel, grids, valuelist, actions, shortcutprofiles,
       toggleswitch, segmentedcontrol, richview, trayicon, notifier, checklistbox, pathedit, searchedit,
       shortcutedit, maskmodel, maskedit, calendar, collapsible, feedback, shapes
export docking
export designsurface
export textencoding, codemodel, highlight, nimlexer, weblexers, markuplexer, markdown, folding, brackets, search, codecommands,
       findbar, completion, codeedit, diffview
export accessibility, atspi
export formmacro

proc primaryScreenArea*(): tuple[ok: bool, w, h: int] =
  ## Usable area of the primary display in logical px, for the current forced
  ## scale and user zoom (ok = false when no display is known).
  initPlatform()
  primaryScreenArea(forcedScale(), userZoom())
