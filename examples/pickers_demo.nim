## Colour & font picker demo built with the `form` macro.
##
## Demonstrates `ColorPicker`, `ColorSwatchGrid`, `ColorDialog` (`pickColor`)
## and `FontDialog` (`pickFont`) with live preview and theme switching.
##
##   nim c -r examples/pickers_demo.nim

import nimvcl

form PickersDemoForm:
  caption = "nimvcl colour & font pickers demo"
  width = 680; height = 460
  position = poScreenCenter
  constraints = constraints(minWidth = 580, minHeight = 400)

  var colorDlg: ColorDialog
  var fontDlg: FontDialog

  Panel topBar:
    align = alTop; height = 48
    borderStyle = pbNone

    Button pickColorBtn:
      caption = "Colour &dialog..."
      left = 14; top = 9; width = 128; height = 30
      onClick:
        self.colorDlg.color = self.previewPanel.color
        if self.colorDlg.executeModal():
          self.applyColor(self.colorDlg.color)

    Button pickFontBtn:
      caption = "&Font dialog..."
      left = 152; top = 9; width = 120; height = 30
      onClick:
        self.fontDlg.font = self.sampleLabel.font
        if self.fontDlg.executeModal():
          self.sampleLabel.font = self.fontDlg.font
          self.updateStatus()

    ToggleSwitch darkSw:
      caption = "&Dark"
      left = 576; top = 12
      anchors = {akTop, akRight}
      onChange = proc(s: Control) =
        Application.theme = if self.darkSw.checked: themeDark() else: themeLight()

  StatusBar statusBar:
    align = alBottom
    simplePanel = true
    simpleText = "Ready"

  Panel leftPane:
    align = alLeft; width = 410
    borderStyle = pbNone
    padding = spacing(14, 4, 8, 8)

    ColorPicker picker:
      align = alClient
      selectedColor = hex"#3b82f6"
      showAlpha = true
      showComparison = true
      onChange:
        self.applyColor(self.picker.selectedColor)

  Panel rightPane:
    align = alClient
    borderStyle = pbNone
    padding = spacing(6, 4, 14, 8)

    GroupBox previewBox:
      caption = "Live preview"
      align = alTop; height = 180
      padding = spacing(10)

      Panel previewPanel:
        align = alClient
        color = hex"#3b82f6"
        borderStyle = pbSingle

        Label sampleLabel:
          caption = "The quick brown fox"
          align = alClient
          alignment = taCenter
          wordWrap = true
          font = font(size = 18, style = {fsBold})
          fontColor = clWhite

    GroupBox swatchBox:
      caption = "Quick swatches"
      align = alClient
      margins = spacing(0, 10, 0, 0)
      padding = spacing(10)

      ColorSwatchGrid swatches:
        align = alClient
        columns = 6
        onPick = proc(s: Control, c: Color) =
          self.picker.selectedColor = c
          self.applyColor(c)

  proc updateStatus(self: PickersDemoForm) =
    let f = self.sampleLabel.font
    self.statusBar.simpleText =
      "Colour: " & $self.previewPanel.color & "  |  Font: " &
      (if f.family.len > 0: f.family else: "default") & " " & $f.size & "pt"

  proc applyColor(self: PickersDemoForm, c: Color) =
    self.previewPanel.color = c
    self.updateStatus()

  init:
    self.colorDlg = newColorDialog(self, self.previewPanel.color,
                                   title = "Choose Preview Colour", showAlpha = true)
    self.fontDlg = newFontDialog(self, self.sampleLabel.font, title = "Choose Preview Font")
    self.updateStatus()

when isMainModule:
  Application.run(newPickersDemoForm())
