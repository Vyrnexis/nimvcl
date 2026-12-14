import std/[math, unittest]
import nimvcl/graphics/[color, font]

suite "color":
  test "equality of colors and font specs":
    check rgb(1, 2, 3) == rgb(1, 2, 3)
    check rgb(1, 2, 3) != rgba(1, 2, 3, 4)
    check font("sans", 12) == font("sans", 12)
    check font("sans", 12) != font("sans", 13)
    check font("sans", 12) != font("sans", 12, {fsBold})
    var f = font("sans", 12)
    f.color = rgb(1, 2, 3)
    check f != font("sans", 12)
  test "hex parse":
    check parseColor("#ff8000") == rgb(255, 128, 0)
    check parseColor("ff8000") == rgb(255, 128, 0)
    check parseColor("#f80") == rgb(255, 136, 0)
    check parseColor("#11223344") == rgba(0x11, 0x22, 0x33, 0x44)
    check parseColor("#abcd") == rgba(0xaa, 0xbb, 0xcc, 0xdd)
    check parseColor("#ABCDEF") == rgb(0xab, 0xcd, 0xef)
    check hex"#3366cc" == rgb(0x33, 0x66, 0xcc)

  test "const compile-time hex and parseColor":
    const c1 = hex"#ff5500"
    const c2 = hex"#f50"
    const c3 = parseColor("#11223344")
    check c1 == rgb(0xff, 0x55, 0x00)
    check c2 == rgb(0xff, 0x55, 0x00)
    check c3 == rgba(0x11, 0x22, 0x33, 0x44)

  test "hex parse errors":
    expect ValueError: discard parseColor("#12")
    expect ValueError: discard parseColor("#gg0000")
    expect ValueError: discard parseColor("")

  test "toHex round trip":
    check rgb(1, 2, 3).toHex == "#010203"
    check rgba(1, 2, 3, 4).toHex == "#01020304"
    check parseColor(rgba(200, 100, 50, 25).toHex) == rgba(200, 100, 50, 25)

  test "clamping":
    check rgba(300, -5, 7, 999) == Color(r: 255, g: 0, b: 7, a: 255)

  test "withAlpha / mulAlpha":
    check rgb(10, 20, 30).withAlpha(77).a == 77
    check rgb(10, 20, 30).withAlpha(77).r == 10
    check rgb(10, 20, 30).mulAlpha(0.5).a == 128

  test "mix":
    check mix(rgb(0, 0, 0), rgb(255, 255, 255), 0) == rgb(0, 0, 0)
    check mix(rgb(0, 0, 0), rgb(255, 255, 255), 1) == rgb(255, 255, 255)
    check mix(rgb(0, 0, 0), rgb(255, 255, 255), 0.5) == rgb(128, 128, 128)
    check mix(rgba(0, 0, 0, 0), rgba(200, 100, 0, 200), 0.5) == rgba(100, 50, 0, 100)
    check mix(rgb(10, 10, 10), rgb(20, 20, 20), 5) == rgb(20, 20, 20)   # t clamped
    check lerp(rgb(0, 0, 0), rgb(100, 0, 0), 0.25) == rgb(25, 0, 0)

suite "color: oklab / oklch":
  let samples = [clBlack, clWhite, rgb(128, 128, 128), rgb(1, 1, 1),
                 rgb(255, 0, 0), rgb(0, 255, 0), rgb(0, 0, 255),
                 rgb(255, 255, 0), rgb(0, 255, 255), rgb(255, 0, 255),
                 hex"#3366cc", hex"#ff8000", hex"#0a141e", hex"#c0ffee",
                 hex"#12345678"]

  test "round trips":
    for c in samples:
      check toColor(toOklab(c)) == c
      check toColor(toOklch(c)) == c
      check toColor(toOklab(toOklch(toOklab(c)))) == c

  test "round trip over an sRGB grid":
    var bad = 0
    for r in countup(0, 255, 15):
      for g in countup(0, 255, 15):
        for b in countup(0, 255, 15):
          let c = rgb(r, g, b)
          if toColor(toOklch(c)) != c: inc bad
    check bad == 0

  test "reference values":
    check abs(toOklab(clWhite).l - 1) < 1e-4
    check toOklab(clBlack).l == 0
    let red = toOklch(rgb(255, 0, 0))
    check abs(red.l - 0.62796) < 1e-4
    check abs(red.c - 0.25768) < 1e-4
    check abs(red.h - 29.234) < 1e-2
    check red.alpha == 1
    let blue = toOklch(rgb(0, 0, 255))
    check abs(blue.h - 264.052) < 1e-2
    for gray in [clBlack, clWhite, rgb(128, 128, 128)]:
      check toOklch(gray).c < 1e-4
      check toOklch(gray).h == 0

  test "oklch constructor":
    let red = toOklch(rgb(255, 0, 0))
    check oklch(red.l, red.c, red.h) == rgb(255, 0, 0)
    check oklch(red.l, red.c, red.h + 360) == rgb(255, 0, 0)
    check oklch(red.l, red.c, red.h - 360, 0.5) == rgba(255, 0, 0, 128)
    check oklch(2, 0, 0) == clWhite
    check oklch(-1, -1, 0, 5) == clBlack
    discard oklch(0.7, 1.0, 140)   # out of gamut: clamped, no error
    const c = oklch(1, 0, 0)       # usable at compile time
    check c == clWhite

  test "mixOklch ends and alpha":
    let a = hex"#3366cc"
    let b = hex"#ff800000"
    check mixOklch(a, b, 0) == a
    check mixOklch(a, b, 1) == b
    check mixOklch(a, b, -3) == a
    check mixOklch(a, b, 7) == b
    check mixOklch(a, b, 0.5).a == 128

  test "mixOklch takes the shortest hue arc":
    let a = oklch(0.7, 0.1, 350)
    let b = oklch(0.7, 0.1, 30)
    for m in [mixOklch(a, b, 0.5), mixOklch(b, a, 0.5)]:
      let h = toOklch(m).h
      check abs(floorMod(h - 10'f32 + 180, 360'f32) - 180) < 2

  test "mixOklch with achromatic ends":
    let blue = hex"#3366cc"
    let h = toOklch(blue).h
    for gray in [clWhite, clBlack, rgb(128, 128, 128)]:
      for m in [mixOklch(gray, blue, 0.5), mixOklch(blue, gray, 0.5)]:
        check abs(toOklch(m).h - h) < 2
    check toOklch(mixOklch(clBlack, clWhite, 0.5)).c < 1e-3
    check abs(toOklch(mixOklch(clBlack, clWhite, 0.5)).l - 0.5) < 0.01

  test "adjustLightness / scaleChroma":
    let c = hex"#3366cc80"
    check adjustLightness(c, 0) == c
    check toOklch(adjustLightness(c, 0.1)).l > toOklch(c).l
    check toOklch(adjustLightness(c, -0.1)).l < toOklch(c).l
    check adjustLightness(c, 0.1).a == 0x80
    check adjustLightness(rgb(128, 128, 128), 2) == clWhite
    check adjustLightness(rgb(128, 128, 128), -2) == clBlack
    check scaleChroma(c, 1) == c
    let gray = scaleChroma(c, 0)
    check gray.r == gray.g and gray.g == gray.b and gray.a == 0x80
    check scaleChroma(c, -1) == gray
    check toOklch(scaleChroma(c, 0.5)).c < toOklch(c).c

suite "color: contrast":
  test "relativeLuminance":
    check relativeLuminance(clBlack) == 0
    check abs(relativeLuminance(clWhite) - 1) < 1e-6
    check abs(relativeLuminance(rgb(255, 0, 0)) - 0.2126) < 1e-6
    check abs(relativeLuminance(rgb(128, 128, 128)) - 0.21586) < 1e-4

  test "contrastRatio":
    check abs(contrastRatio(clBlack, clWhite) - 21) < 1e-4
    check contrastRatio(clWhite, clBlack) == contrastRatio(clBlack, clWhite)
    check contrastRatio(hex"#3366cc", hex"#3366cc") == 1
    check abs(contrastRatio(clWhite, hex"#777777") - 4.478) < 1e-2

  test "bestContrast":
    check bestContrast(clWhite) == clBlack
    check bestContrast(clBlack) == clWhite
    check bestContrast(rgb(255, 255, 0)) == clBlack
    check bestContrast(rgb(0, 0, 128)) == clWhite
    let dark = hex"#202020"
    let light = hex"#eeeeee"
    check bestContrast(hex"#fafafa", dark, light) == dark
    check bestContrast(hex"#101010", dark, light) == light
