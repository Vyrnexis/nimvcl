## RGBA colors (8 bits per channel, non-premultiplied) and helpers.

import std/[math, strutils]

type
  Color* = object
    ## Non-premultiplied RGBA color.
    r*, g*, b*, a*: uint8

func `==`*(a, b: Color): bool =
  a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a

func rgba*(r, g, b: int, a: int = 255): Color =
  ## Color from 0..255 components (values are clamped).
  Color(r: uint8(clamp(r, 0, 255)), g: uint8(clamp(g, 0, 255)),
        b: uint8(clamp(b, 0, 255)), a: uint8(clamp(a, 0, 255)))

func rgb*(r, g, b: int): Color =
  ## Opaque color from 0..255 components.
  rgba(r, g, b, 255)

func hexNib(c: char, s: string): int {.inline.} =
  case c
  of '0' .. '9': ord(c) - ord('0')
  of 'a' .. 'f': ord(c) - ord('a') + 10
  of 'A' .. 'F': ord(c) - ord('A') + 10
  else: raise newException(ValueError, "invalid hex color: " & s)

func parseColor*(s: string): Color =
  ## Parses "#rgb", "#rgba", "#rrggbb" or "#rrggbbaa" (the '#' is optional).
  ## Raises ValueError on malformed input.
  var h = s.strip()
  if h.startsWith("#"): h = h[1 .. ^1]
  case h.len
  of 3, 4:
    result = rgba(hexNib(h[0], s) * 17, hexNib(h[1], s) * 17, hexNib(h[2], s) * 17,
                  if h.len == 4: hexNib(h[3], s) * 17 else: 255)
  of 6, 8:
    result = rgba(hexNib(h[0], s) * 16 + hexNib(h[1], s), hexNib(h[2], s) * 16 + hexNib(h[3], s),
                  hexNib(h[4], s) * 16 + hexNib(h[5], s),
                  if h.len == 8: hexNib(h[6], s) * 16 + hexNib(h[7], s) else: 255)
  else:
    raise newException(ValueError, "invalid hex color: " & s)

func hex*(s: static string): Color =
  ## Compile-time checked hex color literal, e.g. `hex"#3366cc"`.
  parseColor(s)

func toHex*(c: Color): string =
  ## "#rrggbb", or "#rrggbbaa" when not opaque.
  result = "#" & toHex(c.r.int, 2) & toHex(c.g.int, 2) & toHex(c.b.int, 2)
  if c.a != 255: result.add toHex(c.a.int, 2)
  result = result.toLowerAscii

func `$`*(c: Color): string = c.toHex

func withAlpha*(c: Color, a: int): Color =
  ## Same color with alpha replaced (0..255).
  result = c
  result.a = uint8(clamp(a, 0, 255))

func mulAlpha*(c: Color, f: float32): Color =
  ## Scales alpha by `f` (0..1).
  result = c
  result.a = uint8(clamp(float32(c.a) * f + 0.5, 0, 255))

func mix*(a, b: Color, t: float32): Color =
  ## Linear interpolation per channel: t = 0 gives `a`, t = 1 gives `b`.
  let t = clamp(t, 0'f32, 1'f32)
  template ch(f: untyped): uint8 =
    uint8(float32(a.f) + (float32(b.f) - float32(a.f)) * t + 0.5)
  Color(r: ch(r), g: ch(g), b: ch(b), a: ch(a))

func lerp*(a, b: Color, t: float32): Color = mix(a, b, t)

const
  clBlack* = Color(r: 0, g: 0, b: 0, a: 255)
  clWhite* = Color(r: 255, g: 255, b: 255, a: 255)
  clTransparent* = Color(r: 0, g: 0, b: 0, a: 0)

# ---- perceptual color spaces (OKLab / OKLCH) --------------------------------
# Björn Ottosson's OKLab: https://bottosson.github.io/posts/oklab/

type
  Oklab* = object
    ## OKLab color: `l` is lightness 0..1, `a` green-red, `b` blue-yellow.
    l*, a*, b*, alpha*: float32
  Oklch* = object
    ## Cylindrical OKLab: `l` 0..1, chroma `c` >= 0, hue `h` in degrees 0..360,
    ## `alpha` 0..1.
    l*, c*, h*, alpha*: float32

const achromaticChroma = 1e-4'f32   # below this the hue carries no meaning

func srgbToLinear(v: uint8): float =
  let x = v.float / 255.0
  if x <= 0.04045: x / 12.92
  else: pow((x + 0.055) / 1.055, 2.4)

func linearToSrgb(x: float): uint8 =
  let x = clamp(x, 0.0, 1.0)
  let v = if x <= 0.0031308: 12.92 * x
          else: 1.055 * pow(x, 1.0 / 2.4) - 0.055
  uint8(clamp(v * 255.0 + 0.5, 0.0, 255.0))

func toOklab*(c: Color): Oklab =
  ## sRGB color to OKLab.
  let
    r = srgbToLinear(c.r)
    g = srgbToLinear(c.g)
    b = srgbToLinear(c.b)
    l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  Oklab(l: float32(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s),
        a: float32(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s),
        b: float32(0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s),
        alpha: c.a.float32 / 255'f32)

func toColor*(lab: Oklab): Color =
  ## OKLab to sRGB; out-of-gamut results are clamped per channel.
  let
    lr = lab.l.float + 0.3963377774 * lab.a.float + 0.2158037573 * lab.b.float
    mr = lab.l.float - 0.1055613458 * lab.a.float - 0.0638541728 * lab.b.float
    sr = lab.l.float - 0.0894841775 * lab.a.float - 1.2914855480 * lab.b.float
    l = lr * lr * lr
    m = mr * mr * mr
    s = sr * sr * sr
  Color(
    r: linearToSrgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
    g: linearToSrgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
    b: linearToSrgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
    a: uint8(clamp(lab.alpha * 255'f32 + 0.5'f32, 0'f32, 255'f32)))

func wrapHue(h: float32): float32 =
  result = floorMod(h, 360'f32)
  if result >= 360'f32: result = 0   # rounding of tiny negative angles

func toOklch*(lab: Oklab): Oklch =
  ## OKLab to OKLCH. Achromatic colors get hue 0.
  let c = sqrt(lab.a * lab.a + lab.b * lab.b)
  Oklch(l: lab.l, c: c,
        h: (if c < achromaticChroma: 0'f32
            else: wrapHue(radToDeg(arctan2(lab.b, lab.a)))),
        alpha: lab.alpha)

func toOklch*(c: Color): Oklch = toOklch(toOklab(c))

func toOklab*(lch: Oklch): Oklab =
  let h = degToRad(lch.h)
  Oklab(l: lch.l, a: lch.c * cos(h), b: lch.c * sin(h), alpha: lch.alpha)

func toColor*(lch: Oklch): Color = toColor(toOklab(lch))

func oklch*(l, c, h: float32, alpha: float32 = 1.0'f32): Color =
  ## Color from OKLCH components (`l` 0..1, `c` >= 0, `h` in degrees).
  toColor(Oklch(l: clamp(l, 0'f32, 1'f32), c: max(c, 0'f32), h: wrapHue(h),
                alpha: clamp(alpha, 0'f32, 1'f32)))

func mixOklch*(a, b: Color, t: float32): Color =
  ## Perceptual interpolation in OKLCH, taking the shorter way around the hue
  ## circle: t = 0 gives `a`, t = 1 gives `b`. A gray end takes the other
  ## end's hue.
  let
    t = clamp(t, 0'f32, 1'f32)
    x = toOklch(a)
    y = toOklch(b)
  var hx = x.h
  var hy = y.h
  if x.c < achromaticChroma: hx = hy
  elif y.c < achromaticChroma: hy = hx
  let dh = floorMod(hy - hx + 180'f32, 360'f32) - 180'f32
  template ch(u, v: float32): float32 = u + (v - u) * t
  oklch(ch(x.l, y.l), ch(x.c, y.c), hx + dh * t, ch(x.alpha, y.alpha))

func adjustLightness*(c: Color, deltaL: float32): Color =
  ## Adds `deltaL` to the OKLCH lightness (clamped to 0..1).
  var lch = toOklch(c)
  lch.l = clamp(lch.l + deltaL, 0'f32, 1'f32)
  toColor(lch)

func scaleChroma*(c: Color, factor: float32): Color =
  ## Multiplies the OKLCH chroma by `factor`: 0 gives gray, > 1 more vivid.
  var lch = toOklch(c)
  lch.c = max(lch.c * factor, 0'f32)
  toColor(lch)

# ---- WCAG contrast -----------------------------------------------------------

func relativeLuminance*(c: Color): float32 =
  ## WCAG 2.1 relative luminance, 0 (black) .. 1 (white). Alpha is ignored.
  float32(0.2126 * srgbToLinear(c.r) + 0.7152 * srgbToLinear(c.g) +
          0.0722 * srgbToLinear(c.b))

func contrastRatio*(a, b: Color): float32 =
  ## WCAG contrast ratio, 1..21. Alpha is ignored.
  let la = relativeLuminance(a)
  let lb = relativeLuminance(b)
  (max(la, lb) + 0.05'f32) / (min(la, lb) + 0.05'f32)

func bestContrast*(bg: Color, dark: Color = clBlack,
                   light: Color = clWhite): Color =
  ## Whichever of `dark` or `light` reads better on `bg` (`dark` on a tie).
  if contrastRatio(bg, light) > contrastRatio(bg, dark): light else: dark
