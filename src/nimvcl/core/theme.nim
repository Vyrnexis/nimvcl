## Theme tokens. Controls draw only from these (never from hard-coded colors).
## Pure Nim, no SDL.

import ../graphics/[color, font]

type
  Theme* = ref object
    name*: string
    # colors
    window*, surface*, surfaceAlt*: Color
    text*, textMuted*, textDisabled*: Color
    accent*, accentText*: Color
    border*, borderStrong*, focusRing*: Color
    selection*, selectionText*: Color
    hover*, pressed*, danger*: Color
    selectionInactive*: Color    ## selection of an unfocused list
    scrollTrack*, scrollThumb*, scrollThumbHover*: Color
    # menus and tooltips
    menuBg*, menuHover*, menuHoverText*, menuSeparator*, menuBorder*: Color
    tooltipBg*, tooltipText*, tooltipBorder*, shadow*: Color
    # metrics (logical px)
    radius*, borderWidth*, controlHeight*, spacing*, focusRingWidth*: float32
    # fonts
    font*, monoFont*: FontSpec

type
  ThemeColor* = enum
    ## A colour named by its role in the theme. Controls that take one resolve
    ## it when they paint, so it follows theme switches (unlike a fixed `Color`).
    tcText, tcMuted, tcAccent, tcDanger, tcDisabled

func resolve*(t: Theme, c: ThemeColor): Color =
  ## The theme's colour for the role `c`.
  case c
  of tcText: t.text
  of tcMuted: t.textMuted
  of tcAccent: t.accent
  of tcDanger: t.danger
  of tcDisabled: t.textDisabled

proc baseTheme(): Theme =
  Theme(radius: 4, borderWidth: 1, controlHeight: 28, spacing: 8,
        focusRingWidth: 2,
        font: font(DefaultFamily, DefaultFontSize),
        monoFont: font(MonoFamily, DefaultFontSize))

func ensureContrast(c, bg: Color, minRatio: float32, darker: bool): Color =
  ## Adjusts `c`'s OKLCH lightness monotonically (darker or lighter) until its
  ## WCAG contrast against `bg` is at least `minRatio`, preserving hue/chroma.
  if contrastRatio(c, bg) >= minRatio: return c
  let lch = toOklch(c)
  let limit = if darker: 0'f32 else: 1'f32
  let extreme = toColor(Oklch(l: limit, c: lch.c, h: lch.h, alpha: lch.alpha))
  if contrastRatio(extreme, bg) < minRatio: return extreme
  var lo = lch.l
  var hi = limit
  for _ in 0 ..< 16:
    let mid = (lo + hi) * 0.5'f32
    let cand = toColor(Oklch(l: mid, c: lch.c, h: lch.h, alpha: lch.alpha))
    if contrastRatio(cand, bg) >= minRatio:
      hi = mid
    else:
      lo = mid
  toColor(Oklch(l: hi, c: lch.c, h: lch.h, alpha: lch.alpha))

proc withStrongBorders*(t: Theme): Theme =
  ## Returns a copy of `t` with stronger boundary, focus ring, scrollbar thumb,
  ## and disabled text contrast (at least 3.0:1 against `surface`/`window` for
  ## `border`, `focusRing`, and `textDisabled`, and 4.5:1 for `borderStrong`),
  ## while preserving `text`, `accent`, `danger`, and explicit control colors.
  ## Token contrast ratios alone do not establish full accessibility conformance.
  result = Theme()
  result[] = t[]
  let darker = relativeLuminance(result.surface) >= 0.5'f32
  result.border = ensureContrast(
    ensureContrast(result.border, result.surface, 3.0'f32, darker),
    result.window, 3.0'f32, darker)
  result.borderStrong = ensureContrast(
    ensureContrast(result.borderStrong, result.surface, 4.5'f32, darker),
    result.window, 4.5'f32, darker)
  result.focusRing = ensureContrast(
    ensureContrast(result.focusRing, result.surface, 3.0'f32, darker),
    result.window, 3.0'f32, darker)
  result.menuBorder = ensureContrast(result.menuBorder, result.menuBg, 3.0'f32, darker)
  result.scrollThumb = ensureContrast(result.scrollThumb, result.scrollTrack, 3.0'f32, darker)
  result.scrollThumbHover = ensureContrast(
    result.scrollThumbHover, result.scrollTrack, 4.5'f32, darker)
  result.textDisabled = ensureContrast(result.textDisabled, result.surface, 3.0'f32, darker)

proc themeLight*(): Theme =
  result = baseTheme()
  result.name = "light"
  result.window = hex"#f3f4f6"
  result.surface = hex"#ffffff"
  result.surfaceAlt = hex"#eef0f3"
  result.text = hex"#1f2328"
  result.textMuted = hex"#5b6470"
  result.textDisabled = hex"#a0a7b1"
  result.accent = hex"#2563eb"
  result.accentText = hex"#ffffff"
  result.border = hex"#d5d9e0"
  result.borderStrong = hex"#aeb5c0"
  result.focusRing = hex"#3b82f6"
  result.selection = hex"#bfdbfe"
  result.selectionText = hex"#0b1f3a"
  result.hover = hex"#e8ebf0"
  result.pressed = hex"#d9dde4"
  result.danger = hex"#dc2626"
  result.menuBg = hex"#ffffff"
  result.menuHover = hex"#e3ebfa"
  result.menuHoverText = hex"#1f2328"
  result.menuSeparator = hex"#e1e4ea"
  result.menuBorder = hex"#c3c9d3"
  result.tooltipBg = hex"#2b2f36"
  result.tooltipText = hex"#f3f4f6"
  result.tooltipBorder = hex"#2b2f36"
  result.shadow = rgba(0, 0, 0, 38)
  result.selectionInactive = hex"#dde1e8"
  result.scrollTrack = hex"#e6e9ee"
  result.scrollThumb = hex"#b4bbc6"
  result.scrollThumbHover = hex"#8b94a1"

proc themeDark*(): Theme =
  result = baseTheme()
  result.name = "dark"
  result.window = hex"#16181d"
  result.surface = hex"#1e2128"
  result.surfaceAlt = hex"#262a33"
  result.text = hex"#e6e8ec"
  result.textMuted = hex"#9aa3af"
  result.textDisabled = hex"#5c6470"
  result.accent = hex"#2f6feb"
  result.accentText = hex"#ffffff"
  result.border = hex"#343a46"
  result.borderStrong = hex"#4a5262"
  result.focusRing = hex"#6ea2ff"
  result.selection = hex"#264f9a"
  result.selectionText = hex"#ffffff"
  result.hover = hex"#2a2f39"
  result.pressed = hex"#343a46"
  result.danger = hex"#f0605d"
  result.menuBg = hex"#23272f"
  result.menuHover = hex"#33405c"
  result.menuHoverText = hex"#ffffff"
  result.menuSeparator = hex"#3a404c"
  result.menuBorder = hex"#4a5262"
  result.tooltipBg = hex"#e6e8ec"
  result.tooltipText = hex"#1f2328"
  result.tooltipBorder = hex"#e6e8ec"
  result.shadow = rgba(0, 0, 0, 90)
  result.selectionInactive = hex"#323846"
  result.scrollTrack = hex"#262a33"
  result.scrollThumb = hex"#4f586a"
  result.scrollThumbHover = hex"#7a8499"

proc themeLightHighContrast*(): Theme =
  ## `themeLight()` with stronger borders, focus ring, scrollbar thumb, and
  ## disabled text contrast.
  result = withStrongBorders(themeLight())
  result.name = "light-high-contrast"

proc themeDarkHighContrast*(): Theme =
  ## `themeDark()` with stronger borders, focus ring, scrollbar thumb, and
  ## disabled text contrast.
  result = withStrongBorders(themeDark())
  result.name = "dark-high-contrast"

var gTheme: Theme

proc currentTheme*(): Theme =
  ## The process-wide default theme (light until `setTheme` is called).
  if gTheme == nil: gTheme = themeLight()
  gTheme

proc setTheme*(t: Theme) =
  ## Sets the default theme. Does not repaint: applications set
  ## `Application.theme`, which also repaints the forms. `UiRoot.theme` overrides
  ## it for one window.
  gTheme = t
