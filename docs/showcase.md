# Showcase gallery

Run the [showcase](../examples/showcase.nim) from a nimvcl checkout.

```sh
nimble install -d
nim c -r examples/showcase.nim
```

Choose a page in the sidebar or press **Alt+Left** and **Alt+Right** to move
between pages. **Ctrl+D** changes the theme for the whole window.
The screenshots below show the 12 pages of nimvcl 0.11.0, including all three
tabs of **Data entry**. Each source link opens the module that builds the page.

| Explore | Pages |
|---|---|
| Controls | [Buttons](#buttons--choices) · [Text input](#text-input) · [Ranges](#ranges) |
| Data | [Lists and trees](#lists--trees) · [Big data](#big-data) · [Fields](#data-entry) · [Grids](#data-entry--grids) · [Binding](#data-entry--data-binding) |
| Presentation | [Layout](#layout) · [Painting](#painting) · [Rich document](#rich-document) |
| Application | [Dialogs](#dialogs--menus) · [Form macro](#form-macro) · [Editor](#editor--dialogs) |

## Buttons & choices

Choose a size and colour, then change the alignment with the toolbar buttons.

[Buttons](components/button.md) · [Segmented controls](components/segmentedcontrol.md) · [Source](../examples/showcase_pages_a.nim)

![Buttons & choices in the nimvcl showcase](images/showcase-buttons.png)

## Text input

Try the password field, change the case of a name or switch word wrap in the multilingual memo.

[Edit](components/edit.md) · [Memo](components/memo.md) · [Source](../examples/showcase_pages_a.nim)

![Text input in the nimvcl showcase](images/showcase-text.png)

## Ranges

Move the track bar to update the percentage. Start the timer to see the difference between a known progress value and a marquee.

[TrackBar](components/trackbar.md) · [ProgressBar](components/progressbar.md) · [Source](../examples/showcase_pages_a.nim)

![Ranges in the nimvcl showcase](images/showcase-ranges-dark.png)

## Lists & trees

Open **ListView**, change the view and click a column header to sort. The **Drag & clipboard** tab lets you move items between lists.

[ListView](components/listview.md) · [Drag and drop](guide/drag-and-drop.md) · [Source](../examples/showcase_pages_a.nim)

![Lists & trees in the nimvcl showcase](images/showcase-listview-dark.png)

## Big data

Filter the virtual list by city or status. Change **Rows** to one million and try sorting again.

[Virtual scrolling](guide/virtualization.md) · [ListView](components/listview.md) · [Source](../examples/showcase_pages_b.nim)

![Big data in the nimvcl showcase](images/showcase-bigdata.png)

## Layout

Resize the window. Watch buttons wrap in a flow panel and see how the anchored controls keep their distance from the edges.

[Layout](guide/layout.md) · [GridPanel](components/gridpanel.md) · [Source](../examples/showcase_pages_b.nim)

![Layout in the nimvcl showcase](images/showcase-layout.png)

## Painting

Turn on **Animate** to redraw the canvas. The second tab demonstrates paths, transforms and printing.

[Painting](guide/painting.md) · [Printing](components/printing.md) · [Source](../examples/showcase_pages_b.nim)

![Painting in the nimvcl showcase](images/showcase-painting.png)

## Dialogs & menus

Open a message box or right-click the popup menu area. Compare the result with a modal form built from controls.

[Dialogs](components/dialogs.md) · [Menus](components/menus.md) · [Source](../examples/showcase_pages_b.nim)

![Dialogs & menus in the nimvcl showcase](images/showcase-dialogs.png)

## Form macro

Compare the frame declaration with its two independent contact forms. Change a field in one and check the other.

[Forms and frames](forms.md) · [Contact frame source](../examples/showcase_frame.nim) · [Source](../examples/showcase_pages_b.nim)

![Form macro in the nimvcl showcase](images/showcase-form-dark.png)

## Rich document

Switch documents, change the padding or follow a link. The status bar shows the link target.

[RichView](components/richview.md) · [Source](../examples/showcase_pages_b.nim)

![Rich document in the nimvcl showcase](images/showcase-richview.png)

## Data entry

Try a mask, record a shortcut, pick a date or drag the price range. **Check all** runs the validators.

[MaskEdit](components/maskedit.md) · [RangeSlider](components/rangeslider.md) · [Validator](components/validator.md) · [Source](../examples/showcase_pages_c.nim)

![Data entry in the nimvcl showcase](images/showcase-fields.png)

## Data entry · Grids

Double-click a cell or press F2. Compare the task grid with the two-column property editor.

[Grids](components/grids.md) · [ValueListEditor](components/valuelisteditor.md) · [Source](../examples/showcase_pages_c.nim)

![Data entry · Grids in the nimvcl showcase](images/showcase-grids-dark.png)

## Data entry · Data binding

Select a customer and watch the fields below the table follow the current row. Edit the record and move to the next one.

[DataSource](components/datasource.md) · [Customer demo](../examples/crud_demo.nim) · [Source](../examples/showcase_pages_c.nim)

![Data entry · Data binding in the nimvcl showcase](images/showcase-binding.png)

## Editor & dialogs

Type a prefix and choose **Complete**. Try word wrap and the minimap, then switch to **Find, ask and notify** for search and dialog examples.

[CodeEdit](components/codeedit.md) · [TaskDialog](components/taskdialog.md) · [Source](../examples/showcase_pages_d.nim)

![Editor & dialogs in the nimvcl showcase](images/showcase-completion.png)

[Back to the documentation](README.md) · [Refresh the screenshots](dev/quality.md#showcase-screenshots)
