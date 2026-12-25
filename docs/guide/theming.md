# Theming

Controls never use hard-coded colors. They read tokens from a `Theme`. nimvcl
ships a flat light theme (the default) and a dark one.

## Switch the theme

```nim
Application.theme = themeDark()     # every open form repaints
Application.theme = themeLight()
```

Toggle from a handler:

```nim
var dark = false
let toggle = newButton(form, "Toggle theme", 16, 16, 130, 30)
toggle.onClick = proc(sender: Control) =
  dark = not dark
  Application.theme = if dark: themeDark() else: themeLight()
```

You can also theme one window: `form.theme = themeDark()`.
`Application.theme` returns the current global theme.

## Customize a theme

`themeLight()` and `themeDark()` return a fresh `Theme` object. Change what you
like and install it:

```nim
let t = themeDark()
t.accent = hex"#e11d48"                 # buttons, focus, progress
t.radius = 2                            # sharper corners
t.font = font("sans", 15)
Application.theme = t
```

### Opt-in stronger boundaries

The default `themeLight()` and `themeDark()` palettes use soft borders and muted
disabled text. For stronger edges on inputs, grids, checkboxes, tabs, tree rows,
menus, and scrollbars, opt in with `withStrongBorders(t)` or the convenience
constructors `themeLightHighContrast()` and `themeDarkHighContrast()`:

```nim
Application.theme = themeLightHighContrast()
Application.theme = themeDarkHighContrast()
Application.theme = withStrongBorders(myCustomTheme)
```

`withStrongBorders` returns a copy of `t` with `border`, `focusRing`,
`menuBorder`, `scrollThumb`, and `textDisabled` adjusted monotonically in OKLCH
lightness (darker on light surfaces, lighter on dark surfaces) to at least
`3.0:1` WCAG contrast against their background (`surface`/`window`, `menuBg`,
`scrollTrack`), and `borderStrong` / `scrollThumbHover` to at least `4.5:1`.
It preserves `text`, `accent`, `danger`, and explicit per-control app colors
(`control.color`, `font.color`).

Note: these token contrast ratios alone do not establish full accessibility
conformance.

Main tokens (all `Color` unless noted):

| Token | Used for |
|---|---|
| `window`, `surface`, `surfaceAlt` | Window, panels and inputs, secondary fills |
| `text`, `textMuted`, `textDisabled` | Text |
| `accent`, `accentText` | Primary color and the text on it |
| `border`, `borderStrong`, `focusRing` | Outlines |
| `selection`, `selectionText`, `selectionInactive` | Selected rows and text |
| `hover`, `pressed`, `danger` | States |
| `scrollTrack`, `scrollThumb`, `scrollThumbHover` | Scrollbars |
| `menuBg`, `menuHover`, `tooltipBg`, `tooltipText`, ... | Menus and hints |
| `radius`, `borderWidth`, `controlHeight`, `spacing`, `focusRingWidth` (float32) | Metrics |
| `font`, `monoFont` (`FontSpec`) | Fonts |

Text in Chinese, Japanese or Korean needs no setup when a common system CJK
font is installed (Noto Sans/Serif CJK, WenQuanYi, Droid Sans Fallback): nimvcl
finds it the first time text is drawn and uses it for the glyphs the bundled
fonts lack. See [painting](painting.md#fonts).

## Per-control colors and fonts

A single control can override the theme, the way Delphi does it:

```nim
let warn = newLabel(form, "Careful!", 16, 60)
warn.font = font(size = 16, style = {fsBold})
warn.fontColor = hex"#dc2626"          # same as font.color

let panel = newPanel(form, "", 16, 100, 200, 60)
panel.color = rgb(255, 244, 214)

let name = newEdit(form, "", 16, 180, 200)
name.color = hex"#fff7d6"              # the box fill, like TEdit.Color
```

`color` is the background of every control that has one, and `font.color` is
its text color. Both are inherited from the parent unless set (`parentColor`,
`parentFont`; setting either one turns the inheritance off). A Panel without an
assigned color uses `theme.surface`, so it follows theme switches. `font.color`
lives in the `FontSpec` (alpha 0, the default, means "the theme's text
color"), so a container's `font.color` is inherited by its children with
`parentFont`, as in the VCL.

What `color` paints, when it is set:

| Control | `color` is |
|---|---|
| `Edit`, `Memo`, `CodeEdit`, `SpinEdit` | The field fill (a disabled one fades it). `CodeEdit`'s gutter is a shade of it |
| `ListBox`, `ListView`, `TreeView`, `StringGrid`/`DrawGrid` | The items area. Hover rows, list headers and fixed grid cells are shades of it; the selection keeps the theme colors |
| `ComboBox` | The field and the drop-down list |
| `Button` | The face; hover, pressed and disabled are shades of it |
| `CheckBox`, `RadioButton`, `GroupBox`, `Frame`, `ScrollBox` | The area behind (nothing is painted without an own color) |
| `Panel`, `Label` (when not `transparent`), `Form` | The fill |
| `StatusBar`, `ToolBar` | The bar fill; tool buttons shade it |
| `PageControl`, `TabControl` | The page body and the selected tab |
| `ProgressBar`, `TrackBar`, `Bevel` (`bsBox`) | The track, the area behind, the box |

The theme look stays when no color is set. When a control has an own `color`
and no `font.color`, text uses the theme's text color unless that would not
read on the fill; then it switches to dark or white, so a dark `Edit` in the
light theme is still legible. Hover, pressed and disabled looks are derived
from the control's color, not from the theme. A `font.color` is used as is.

A fixed `font.color` is a fixed color: it stays the same when the theme
changes. To keep a text color that follows the theme, name it by its role
instead:

```nim
let hint = newLabel(form, "Press F1 for help", 16, 130)
hint.muted = true                    # the theme's textMuted, light or dark
let link = newLabel(form, "Learn more", 16, 150)
link.textRole = tcAccent             # the theme's accent

let card = newPanel(form, "Status", 16, 180, 200, 40)
card.textRole = tcMuted              # Panel captions too
```

`ThemeColor` is `tcText`, `tcMuted`, `tcAccent`, `tcDanger` or `tcDisabled`.
The color is looked up every time the control paints, so
`Application.theme = themeDark()` is enough. Setting `font.color` and setting a
role replace each other; `resetTextColor()` goes back to the plain theme text.
In your own controls use `theme.resolve(tcMuted)`.

`Label.textColor` and `Panel.textColor` are deprecated aliases of `font.color`.
In form files the color is written as `(font (color (rgb 0xRRGGBB)))` (only
when set); an old `(textColor (rgb 0xRRGGBB))` property still loads.

## Perceptual colours and contrast

`nimvcl/graphics/color` (part of `import nimvcl`) has helpers for deriving colours
that look right, and for checking that text stays readable.

OKLab and OKLCH describe colour the way it is perceived: `l` is lightness
(0..1), `c` chroma (0 is gray) and `h` hue in degrees. Equal steps in `l` look
like equal steps in brightness, which RGB mixing does not give you.

```nim
let accent = oklch(0.62, 0.19, 255)            # l, c, h, alpha = 1
let hover  = adjustLightness(accent, 0.06)     # a bit lighter
let muted  = scaleChroma(accent, 0.4)          # closer to gray
let blend  = mixOklch(rgb(255, 0, 0), rgb(0, 0, 255), 0.5)  # shortest way around the hue circle
```

| Name | Description |
|---|---|
| `Oklab`, `Oklch` | Component objects (`l, a, b, alpha` and `l, c, h, alpha`) |
| `toOklab(c)`, `toOklch(c)` | From a `Color` (also `toOklch(lab)` and `toOklab(lch)`); achromatic colours get hue 0 |
| `toColor(lab)`, `toColor(lch)` | Back to sRGB; out-of-gamut results are clamped per channel |
| `oklch(l, c, h, alpha = 1)` | A `Color` from OKLCH components |
| `mixOklch(a, b, t)` | Interpolate in OKLCH; `t` is clamped to 0..1, a gray end takes the other end's hue |
| `adjustLightness(c, deltaL)` | Add `deltaL` to the OKLCH lightness (clamped to 0..1) |
| `scaleChroma(c, factor)` | Multiply the chroma: 0 gives gray, above 1 more vivid |

The WCAG 2.1 helpers ignore alpha:

```nim
let bg = theme.surface
var fg = theme.text
if contrastRatio(fg, bg) < 4.5:                # AA for body text
  fg = bestContrast(bg)                        # clBlack or clWhite, whichever reads better
```

| Name | Description |
|---|---|
| `relativeLuminance(c)` | 0 (black) to 1 (white) |
| `contrastRatio(a, b)` | 1 to 21 |
| `bestContrast(bg, dark = clBlack, light = clWhite)` | Whichever of `dark` or `light` contrasts more with `bg` (`dark` on a tie) |

## HiDPI and scaling contract

nimvcl distinguishes three coordinate units (`platform/window.nim`):

- **Window points:** SDL window units.
- **Logical px:** nimvcl layout and control units (`points / coordScale`).
- **Device pixels:** rendered pixels (`logical px * scale`).

`computeScales(displayScale, pixelDensity, forcedScale, userZoom)` derives
both factors (with non-positive `pixelDensity` falling back to `1`,
non-positive `displayScale` falling back to `pixelDensity`, and non-positive
`userZoom` falling back to `1`):

| Mode | `coordScale` (points per logical px) | `scale` (device px per logical px) |
|---|---|---|
| Normal (`forcedScale <= 0`) | `(displayScale / pixelDensity) * userZoom` | `coordScale * pixelDensity` (`displayScale * userZoom`) |
| Forced (`forcedScale > 0`) | `forcedScale / pixelDensity` | `forcedScale` (`userZoom` ignored) |

- **Compositor-scaled platforms (Wayland, macOS):** SDL reports points already
  scaled by the display, so `pixelDensity` tracks `displayScale`; in normal mode
  `coordScale = userZoom` and `scale = displayScale * userZoom`.
- **Device-pixel platforms (X11, Windows):** SDL points are device pixels
  (`pixelDensity = 1`), so `coordScale = scale = displayScale * userZoom`.

Runtime controls and lifecycle:

- **`Application.userZoom`** (clamped to `0.5`–`3.0`, default `1.0`; `<= 0`
  resets to `1.0`): application-level zoom multiplied on top of the OS display
  scale. Ignored while `Application.forceScale > 0`.
- **`Application.forceScale`** (default `0`): overrides the render scale for
  headless testing (`0` restores the OS display scale).
- **Live scale changes:** when `coordScale` changes by more than `0.001`, open
  non-maximized windows keep their logical size (re-clamped to the display for
  `bsSizeable` windows), re-apply `constraints`, and close open popups.
  Maximized windows keep their pixel size and re-derive their logical size.
- **Popups (`createPlatformPopup`):** offsets are in parent logical coordinates
  scaled by the parent's `coordScale`. Popup dimensions use the popup's own
  effective scale at the parent's pixel density:
  `forcedScale * parent.coordScale / parent.scale` when an explicit
  `forcedScale > 0` is passed, or `parent.coordScale` otherwise. Popups inherit
  the parent's `forcedScale` (unless overridden) and `userZoom`; drivers without
  native popups (`popupFallback`) use the same sizing and offset math.
- **Display bounds:** `primaryScreenArea()` returns the primary display's usable
  bounds in logical pixels (accounting for `forceScale` and `userZoom`).
  `clampToDisplay()` clamps rects in logical coordinates on non-Wayland
  platforms and returns its input unchanged on Wayland or when SDL knows no
  display.

## In your own controls

Paint from `control.theme`, not from literals, and your control works in both
themes. See [painting](painting.md).

[Back to the index](../README.md)
