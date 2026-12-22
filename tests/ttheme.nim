## Theme tokens, opt-in strong borders, and control rendering in both
## light and dark strong-border themes. Headless (offscreen SDL).

import std/[unittest, os]
import sdl3 except Color, Cursor
import nimvcl

proc pixel(f: Form, x, y: int): tuple[r, g, b: int] =
  let path = getTempDir() / ("nimvcl_ttheme_" & $getCurrentProcessId() & ".bmp")
  doAssert f.screenshot(path, full = true)
  let raw = sdl3.loadBMP(path.cstring)
  doAssert raw != nil
  let s = convertSurface(raw, PIXELFORMAT_RGBA32)
  destroySurface raw
  let o = y * s.pitch + x * 4
  result = (int(s.pixels[o]), int(s.pixels[o + 1]), int(s.pixels[o + 2]))
  destroySurface s
  removeFile path

func near(a: tuple[r, g, b: int], c: Color, tol = 10): bool =
  abs(a.r - int(c.r)) <= tol and abs(a.g - int(c.g)) <= tol and abs(a.b - int(c.b)) <= tol

proc checkStrongTokens(base, strong: Theme) =
  # Boundary, focus ring, scrollbar, and disabled contrast targets.
  check contrastRatio(strong.border, strong.surface) >= 3.0'f32
  check contrastRatio(strong.border, strong.window) >= 3.0'f32
  check contrastRatio(strong.borderStrong, strong.surface) >= 4.5'f32
  check contrastRatio(strong.borderStrong, strong.window) >= 4.5'f32
  check contrastRatio(strong.focusRing, strong.surface) >= 3.0'f32
  check contrastRatio(strong.focusRing, strong.window) >= 3.0'f32
  check contrastRatio(strong.menuBorder, strong.menuBg) >= 3.0'f32
  check contrastRatio(strong.scrollThumb, strong.scrollTrack) >= 3.0'f32
  check contrastRatio(strong.scrollThumbHover, strong.scrollTrack) >= 4.5'f32
  check contrastRatio(strong.textDisabled, strong.surface) >= 3.0'f32

  # Core palette and legibility preserved.
  check strong.window == base.window
  check strong.surface == base.surface
  check strong.text == base.text
  check strong.accent == base.accent
  check strong.danger == base.danger
  check strong.selection == base.selection
  check strong.selectionText == base.selectionText
  check contrastRatio(strong.text, strong.surface) >= 7.0'f32
  check contrastRatio(strong.selectionText, strong.selection) >= 4.5'f32
  check contrastRatio(strong.danger, strong.surface) >= 3.0'f32

suite "default themes unchanged":
  test "themeLight default tokens":
    let t = themeLight()
    check t.name == "light"
    check t.window == hex"#f3f4f6"
    check t.surface == hex"#ffffff"
    check t.text == hex"#1f2328"
    check t.textMuted == hex"#5b6470"
    check t.textDisabled == hex"#a0a7b1"
    check t.accent == hex"#2563eb"
    check t.border == hex"#d5d9e0"
    check t.borderStrong == hex"#aeb5c0"
    check t.focusRing == hex"#3b82f6"
    check t.danger == hex"#dc2626"

  test "themeDark default tokens":
    let t = themeDark()
    check t.name == "dark"
    check t.window == hex"#16181d"
    check t.surface == hex"#1e2128"
    check t.text == hex"#e6e8ec"
    check t.textMuted == hex"#9aa3af"
    check t.textDisabled == hex"#5c6470"
    check t.accent == hex"#2f6feb"
    check t.border == hex"#343a46"
    check t.borderStrong == hex"#4a5262"
    check t.focusRing == hex"#6ea2ff"
    check t.danger == hex"#f0605d"

suite "withStrongBorders and high-contrast constructors":
  test "light high-contrast tokens and immutability":
    let base = themeLight()
    let origBorder = base.border
    let strong = withStrongBorders(base)
    check base.border == origBorder
    checkStrongTokens(base, strong)

    let hc = themeLightHighContrast()
    check hc.name == "light-high-contrast"
    check hc.border == strong.border
    check hc.borderStrong == strong.borderStrong
    check hc.focusRing == strong.focusRing
    check hc.textDisabled == strong.textDisabled
    checkStrongTokens(base, hc)

  test "dark high-contrast tokens and immutability":
    let base = themeDark()
    let origBorder = base.border
    let strong = withStrongBorders(base)
    check base.border == origBorder
    checkStrongTokens(base, strong)

    let hc = themeDarkHighContrast()
    check hc.name == "dark-high-contrast"
    check hc.border == strong.border
    check hc.borderStrong == strong.borderStrong
    check hc.focusRing == strong.focusRing
    check hc.textDisabled == strong.textDisabled
    checkStrongTokens(base, hc)

  test "custom warm light theme preserves palette":
    let base = themeLight()
    base.window = hex"#fbf7f0"
    base.surface = hex"#fffdf8"
    base.border = hex"#e8dfd1"
    base.borderStrong = hex"#cfc2ae"
    base.textDisabled = hex"#b8ad9d"
    base.accent = hex"#c2410c"
    let strong = withStrongBorders(base)
    check base.border == hex"#e8dfd1"
    checkStrongTokens(base, strong)

suite "rendering states under strong-border themes":
  for (label, themeProc) in [
    ("light", proc(): Theme = themeLightHighContrast()),
    ("dark", proc(): Theme = themeDarkHighContrast())
  ]:
    test "controls render focus, selection, disabled, error and explicit colors (" & label & ")":
      let t = themeProc()
      let f = newForm(nil, 640, 420)
      f.theme = t
      f.show()

      # Empty Edit (default border), focused Edit, disabled Edit, error-styled Edit.
      let editEmpty = newEdit(f, "", 20, 20, 180, 28)
      editEmpty.placeholder = "Empty"
      let editFocus = newEdit(f, "Focused text", 20, 60, 180, 28)
      let editDisabled = newEdit(f, "Disabled", 20, 100, 180, 28)
      editDisabled.enabled = false
      let editError = newEdit(f, "Invalid", 20, 140, 180, 28)
      let appBg = hex"#fff3cd"
      let appFg = t.danger
      editError.color = appBg
      editError.fontColor = appFg

      # CheckBox states.
      let cbNormal = newCheckBox(f, "Normal", false, 220, 20, 160, 24)
      let cbChecked = newCheckBox(f, "Checked", true, 220, 50, 160, 24)
      let cbDisabled = newCheckBox(f, "Disabled", false, 220, 80, 160, 24)
      cbDisabled.enabled = false

      # PageControl tabs.
      let pc = newPageControl(f, 220, 120, 380, 100)
      discard newTabSheet(pc, "Tab One")
      discard newTabSheet(pc, "Tab Two")
      pc.activePageIndex = 1

      # StringGrid with selection.
      let grid = newStringGrid(f, 20, 240, 280, 150)
      grid.colCount = 3
      grid.rowCount = 4
      grid.cells[0, 0] = "Col A"
      grid.cells[1, 0] = "Col B"
      grid.cells[1, 1] = "Row 1"
      grid.cells[1, 2] = "Row 2"
      grid.row = 1
      grid.col = 1

      # TreeView with expanded and selected node.
      let tv = newTreeView(f, 320, 240, 280, 150)
      let root = tv.items.add(nil, "Root")
      let child = tv.items.addChild(root, "Child")
      root.expanded = true
      tv.selected = child

      # Focus the second edit and render.
      f.activeControl = editFocus
      let shot = getTempDir() / ("nimvcl_ttheme_render_" & label & ".bmp")
      check f.screenshot(shot, full = true)
      if fileExists(shot): removeFile shot

      # Explicit app colors are preserved untouched.
      check editError.color == appBg
      check editError.fontColor == appFg
      check f.pixel(180, 154).near(appBg)

      # Keep unused vars referenced.
      check cbNormal.caption == "Normal"
      check cbChecked.checked
      check not cbDisabled.enabled
      check editDisabled.text == "Disabled"
      check editEmpty.placeholder == "Empty"

      f.close()
