## A compact desktop & tray app built with the `form` macro.
##
## Demonstrates `ToggleSwitch`, `SegmentedControl`, `RichView`, `TrayIcon`
## (sharing an `ImageList` for state icons and a `PopupMenu` for its native
## menu), `Notifier` (D-Bus desktop notifications), and
## `Application.stayAliveWhenHidden`.
##
##   nim c -r examples/tray_demo.nim

import nimvcl

proc makeStateIcon(fill: Color): Image =
  result = newImage(24, 24)
  for y in 0 ..< 24:
    for x in 0 ..< 24:
      let dx = x - 12
      let dy = y - 12
      if dx * dx + dy * dy <= 81:
        result.setPixel(x, y, fill)

proc welcomeDoc(): RichDocument =
  RichDocument(blocks: @[
    RichBlock(kind: rbHeading, level: 1, runs: @[
      RichRun(text: "Tray & desktop starter")]),
    RichBlock(kind: rbParagraph, runs: @[
      RichRun(text: "This window is declared with the "),
      RichRun(text: "form", styles: {rsCode}),
      RichRun(text: " macro and stays alive in the system tray when closed while "),
      RichRun(text: "Close to tray", styles: {rsBold}),
      RichRun(text: " is turned on.")]),
    RichBlock(kind: rbListItem, runs: @[
      RichRun(text: "Left-click the tray icon (or pick "),
      RichRun(text: "Show window", styles: {rsItalic}),
      RichRun(text: ") to restore the window.")]),
    RichBlock(kind: rbListItem, runs: @[
      RichRun(text: "Click "),
      RichRun(text: "Send notification", styles: {rsBold}),
      RichRun(text: " to test D-Bus desktop notifications.")]),
    RichBlock(kind: rbParagraph, runs: @[
      RichRun(text: "Links work too: "),
      RichRun(text: "open docs", styles: {rsLink}, href: "docs://trayicon"),
      RichRun(text: ".")])
  ])

proc codeDoc(): RichDocument =
  RichDocument(blocks: @[
    RichBlock(kind: rbHeading, level: 2, runs: @[
      RichRun(text: "Minimal tray lifecycle")]),
    RichBlock(kind: rbCodeBlock, code:
      "Application.appId = \"org.example.traydemo\"\n" &
      "Application.stayAliveWhenHidden = true\n\n" &
      "form.onClose = proc(sender: Form, action: var CloseAction) =\n" &
      "  action = caHide\n\n" &
      "let tray = newTrayIcon(form, tooltip = \"Tray Demo\")\n" &
      "tray.onClick = proc() = form.bringToFront()\n" &
      "tray.addItem(\"Quit\", proc() = Application.terminate())\n" &
      "tray.show()")
  ])

form TrayDemoForm:
  caption = "nimvcl tray & desktop demo"
  width = 560; height = 420
  position = poScreenCenter
  constraints = constraints(minWidth = 460, minHeight = 340)

  var tray: TrayIcon
  var trayIcons: ImageList
  var trayMenu: PopupMenu
  var notifier: Notifier
  var pollTimer: Timer

  Panel topBar:
    align = alTop; height = 48
    borderStyle = pbNone
    padding = spacing(14, 8, 14, 4)

    SegmentedControl tabs:
      left = 14; top = 8; width = 200
      items = @["Overview", "Code"]
      itemIndex = 0
      onChange = proc(s: Control) =
        self.docView.document =
          if self.tabs.itemIndex == 0: welcomeDoc() else: codeDoc()

    ToggleSwitch darkSw:
      caption = "&Dark"
      left = 232; top = 12
      onChange = proc(s: Control) =
        Application.theme = if self.darkSw.checked: themeDark() else: themeLight()

    Button notifyBtn:
      caption = "&Notify"
      left = 446; top = 8; width = 100; height = 30
      anchors = {akTop, akRight}
      onClick: self.sendTestNotification()

  Panel bottomBar:
    align = alBottom; height = 42
    borderStyle = pbNone

    ToggleSwitch trayCloseSw:
      caption = "Close to &tray"
      checked = true
      left = 14; top = 9

    Label status:
      caption = "Ready"
      left = 180; top = 12; width = 366
      anchors = {akLeft, akTop, akRight}
      muted = true

  Panel docFrame:
    align = alClient
    margins = spacing(14, 4, 14, 4)
    borderStyle = pbSingle
    padding = spacing(1)

    RichView docView:
      align = alClient
      onLinkClick = proc(s: Control, href: string) =
        self.status.caption = "Clicked link: " & href

  proc sendTestNotification(self: TrayDemoForm) =
    let id = self.notifier.notify(
      "nimvcl tray demo",
      "Click Open to bring the window to the front.",
      actions = [NotifyAction(id: "open", label: "Open")],
      timeoutMs = 5000)
    self.status.caption =
      if id > 0'u32: "Sent notification #" & $id
      else: "Desktop notifications unavailable in this session"

  init:
    self.docView.document = welcomeDoc()

    self.notifier = newNotifier("nimvcl tray demo", appIcon = "dialog-information")
    self.notifier.onAction = proc(id: uint32, actionKey: string) =
      if actionKey == "open":
        self.bringToFront()
        self.status.caption = "Restored from notification #" & $id

    self.pollTimer = newTimer(self, 200)
    self.pollTimer.onTimer = proc(s: Timer) = self.notifier.poll()
    self.pollTimer.enabled = true

    self.trayIcons = newImageList(24, 24, self)
    discard self.trayIcons.add(makeStateIcon(hex"#22c55e"))   # 0: Online
    discard self.trayIcons.add(makeStateIcon(hex"#f59e0b"))   # 1: Busy

    self.trayMenu = newPopupMenu(self)
    discard self.trayMenu.addItem("Show window", proc(s: MenuItem) = self.bringToFront())
    let statusSub = self.trayMenu.addItem("Status")
    discard statusSub.addItem("Online", proc(s: MenuItem) =
      self.tray.imageIndex = 0
      self.status.caption = "Tray icon: Online")
    discard statusSub.addItem("Busy", proc(s: MenuItem) =
      self.tray.imageIndex = 1
      self.status.caption = "Tray icon: Busy")
    let themeSub = self.trayMenu.addItem("Theme")
    discard themeSub.addItem("Light", proc(s: MenuItem) = self.darkSw.checked = false)
    discard themeSub.addItem("Dark", proc(s: MenuItem) = self.darkSw.checked = true)
    discard self.trayMenu.addItem("Send notification", proc(s: MenuItem) = self.sendTestNotification())
    self.trayMenu.addSeparator()
    discard self.trayMenu.addItem("Quit", proc(s: MenuItem) = Application.terminate())

    self.tray = newTrayIcon(self, tooltip = "nimvcl tray demo")
    self.tray.images = self.trayIcons
    self.tray.imageIndex = 0
    self.tray.popupMenu = self.trayMenu
    self.tray.onClick = proc() = self.bringToFront()
    self.tray.show()

    self.onClose = proc(sender: Form, action: var CloseAction) =
      if self.trayCloseSw.checked and self.tray.available:
        action = caHide
      else:
        action = caFree

when isMainModule:
  Application.appId = "org.nimvcl.traydemo"
  Application.stayAliveWhenHidden = true
  Application.run(newTrayDemoForm())
