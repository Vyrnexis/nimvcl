## Paths, pens, brushes and transforms: the geometry and the rasterizer without a
## canvas, then through `Canvas` on an image.

import std/[unittest, math]
import nimvcl

const Red = rgb(255, 0, 0)

proc raster(p: PathData, rule = frNonZero, brush = solidBrush(Red), m = identity(),
            clip = rectF(0, 0, 200, 200)): Rasterizer =
  discard result.rasterize(p.flatten(0.05), m, rule, brush, clip)

proc strokeRaster(p: PathData, pen: Pen): Rasterizer =
  discard result.rasterize(p.strokeOutline(pen, 0.05), identity(), frNonZero, solidBrush(Red),
                           rectF(0, 0, 200, 200))

func alpha(r: Rasterizer, x, y: int): int =
  if x < r.x or y < r.y or x >= r.x + r.w or y >= r.y + r.h: 0
  else: int(r.pixels[((y - r.y) * r.w + x - r.x) * 4 + 3])

func area(r: Rasterizer): float =
  result = 0
  for i in 0 ..< r.w * r.h: result += float(r.pixels[i * 4 + 3]) / 255

func near(a, b: float, eps = 1e-3): bool = abs(a - b) <= eps

suite "path":
  test "the covered area is that of the shape":
    var p = PathData()
    p.addRect(rectF(10.25, 20.5, 30.5, 10.25))
    check near(p.raster.area, 30.5 * 10.25, 1.5)
    p.clear()
    p.addEllipse(rectF(10, 10, 100, 60))
    check near(p.raster.area, PI * 50 * 30, 12)
    p.clear()
    p.addRoundRect(rectF(10, 10, 60, 40), 10)
    check near(p.raster.area, 60 * 40 - (4 - PI) * 100, 6)
    p.clear()
    p.addPie(100, 100, 50, 50, 30, 90)
    check near(p.raster.area, PI * 2500 / 4, 6)
    p.clear()
    p.moveTo(10, 10)                    # a parabola: a third of its box is above it
    p.quadCurveTo(10, 100, 100, 100)
    p.lineTo(10, 100)
    check near(p.raster.area, 8100 / 6, 6)

  test "pixel edges are crisp and half pixels half covered":
    var p = PathData()
    p.addRect(rectF(10, 10, 5.5, 5))
    let r = p.raster
    check r.alpha(9, 10) == 0 and r.alpha(10, 10) == 255 and r.alpha(14, 14) == 255
    check r.alpha(15, 12) in 126 .. 129 and r.alpha(12, 15) == 0 and r.alpha(12, 9) == 0

  test "fill rules":
    var p = PathData()
    p.addRect(rectF(10, 10, 30, 30))
    p.addRect(rectF(20, 20, 10, 10))
    check p.raster.alpha(25, 25) == 255
    check p.raster(frEvenOdd).alpha(25, 25) == 0
    check p.contains(pointF(25, 25)) and not p.contains(pointF(25, 25), frEvenOdd)
    check p.contains(pointF(12, 12), frEvenOdd) and not p.contains(pointF(45, 12))
    var hole = PathData()                 # the other way round: a hole in both rules
    hole.addRect(rectF(10, 10, 30, 30))
    hole.addPolygon([pointF(20, 20), pointF(20, 30), pointF(30, 30), pointF(30, 20)])
    check hole.raster.alpha(25, 25) == 0 and hole.raster.alpha(15, 25) == 255

  test "a line that crosses itself is not darker":
    var p = PathData()
    p.moveTo(10, 10); p.lineTo(60, 60); p.lineTo(60, 10); p.lineTo(10, 60)
    var r = Rasterizer()
    check r.rasterize(p.strokeOutline(pen(8, lcRound, ljRound), 0.05), identity(), frNonZero,
                      solidBrush(rgba(0, 0, 0, 100)), rectF(0, 0, 100, 100))
    for i in 0 ..< r.w * r.h: check r.pixels[i * 4 + 3] <= 100
    check r.alpha(35, 35) == 100

  test "ends, corners and closed lines":
    var p = PathData()
    p.moveTo(20, 50); p.lineTo(60, 50)
    check near(p.strokeRaster(pen(10)).area, 400, 2)
    check near(p.strokeRaster(pen(10, lcSquare)).area, 500, 2)
    check near(p.strokeRaster(pen(10, lcRound)).area, 400 + PI * 25, 3)
    p.clear()
    p.moveTo(20, 20); p.lineTo(60, 20); p.lineTo(60, 60)
    check p.strokeRaster(pen(10)).alpha(64, 15) == 255                 # the outer corner
    check p.strokeRaster(pen(10, join = ljBevel)).alpha(64, 15) == 0
    check p.strokeRaster(pen(10, join = ljRound)).alpha(64, 15) == 0
    check p.strokeRaster(pen(10, miterLimit = 1)).alpha(64, 15) == 0
    p.clear()
    p.addRect(rectF(20, 20, 40, 40))
    check near(p.strokeRaster(pen(4)).area, 44 * 44 - 36 * 36, 2)
    p.clear()
    p.moveTo(50, 50)
    check p.strokeRaster(pen(10)).area == 0
    check near(p.strokeRaster(pen(10, lcRound)).area, PI * 25, 2)
    p.clear()
    p.addEllipse(rectF(20, 20, 100, 100))
    check near(p.strokeRaster(pen(10)).area, PI * (55 * 55 - 45 * 45), 12)

  test "dashes":
    var p = PathData()
    p.moveTo(0, 10); p.lineTo(100, 10)
    check p.strokeOutline(pen(2, dash = [10'f32, 10])).len == 5
    check near(p.strokeRaster(pen(2, dash = [10'f32, 10])).area, 100, 2)
    check near(p.strokeRaster(pen(2, dash = [10'f32])).area, 100, 2)        # odd: 10 on, 10 off
    let r = p.strokeRaster(pen(2, dash = [10'f32, 10], dashOffset = 5))
    check r.alpha(2, 10) == 255 and r.alpha(7, 10) == 0 and r.alpha(17, 10) == 255
    let back = p.strokeRaster(pen(2, dash = [10'f32, 10], dashOffset = -5))
    check back.alpha(2, 10) == 0 and back.alpha(7, 10) == 255
    for bad in [@[0'f32, 0], @[-1'f32, 2], @[NaN.float32, 1], @[1e-7'f32, 1e-7]]:
      check near(p.strokeRaster(pen(2, dash = bad)).area, 200, 2)           # a solid line
    check near(p.strokeRaster(pen(2, dash = [10'f32, 10], dashOffset = NaN)).area, 100, 2)

  test "gradients":
    var p = PathData()
    p.addRect(rectF(0, 0, 100, 10))
    var r = p.raster(brush = linearGradient(0, 0, 100, 0, rgb(0, 0, 0), rgb(200, 100, 0)))
    check r.pixels[0] <= 2 and int(r.pixels[50 * 4]) in 99 .. 102 and r.pixels[99 * 4] >= 198
    # beyond its ends the colour stays
    r = p.raster(brush = linearGradient(40, 0, 60, 0, rgb(0, 0, 0), rgb(200, 100, 0)))
    check r.pixels[10 * 4] == 0 and r.pixels[90 * 4] == 200
    # half transparent red, not dark red
    r = p.raster(brush = linearGradient(0, 0, 100, 0, Red, clTransparent))
    check r.pixels[50 * 4] == 255 and r.alpha(50, 5) in 125 .. 130
    r = p.raster(brush = radialGradient(50, 5, 50, Red, clBlack))
    check r.pixels[50 * 4 + 5 * 400] >= 250 and r.pixels[5 * 400] <= 5
    # stops in any order, several at one place, none, and a gradient without length
    r = p.raster(brush = linearGradient(0, 0, 100, 0, [gradientStop(0.5, clBlack),
      gradientStop(0, Red), gradientStop(0.5, clWhite), gradientStop(9, clWhite)]))
    check r.pixels[2] <= 1 and r.pixels[99 * 4 + 2] == 255
    check p.raster(brush = linearGradient(0, 0, 100, 0, [])).area == 0
    check p.raster(brush = linearGradient(5, 5, 5, 5, Red, clBlack)).pixels[0] == 0

  test "transforms":
    let m = translation(5, 6) * rotation(30) * scaling(2, 3)
    let q = m.inverse.apply(m.apply(pointF(7, 8)))
    check near(q.x, 7) and near(q.y, 8)
    let r = rotation(90, 10, 10).apply(pointF(20, 10))        # clockwise: right goes down
    check near(r.x, 10) and near(r.y, 20)
    check scaling(0).inverse == Matrix2D()
    let b = rotation(90).apply(rectF(0, 0, 10, 4))
    check near(b.x, -4) and near(b.w, 4) and near(b.h, 10)
    var p = PathData()
    p.addRect(rectF(0, 0, 20, 10))
    check near(p.raster(m = translation(50, 50) * rotation(33) * scaling(2)).area, 800, 5)
    check near(p.raster(m = translation(50, 50) * scaling(-1, 1)).area, 200, 1)
    var both = PathData()
    both.addPath(p, translation(100, 0))
    check both.bounds == rectF(100, 0, 20, 10)
    both.addPath(both, translation(0, 50))                    # itself, once more
    check both.bounds == rectF(100, 0, 20, 60) and near(both.raster.area, 400, 1)
    both.lineTo(7, 8)
    both.addPath(PathData())
    check both.lastPoint == pointF(7, 8)

  test "a whole pie keeps its direction":
    for sweep in [360'f32, -360, -900]:
      var p = PathData()
      p.addRect(rectF(0, 0, 100, 100))                        # clockwise
      p.addPie(50, 50, 20, 20, 0, sweep)
      check p.raster.alpha(50, 50) == (if sweep > 0: 255 else: 0)

  test "a line straight back has a round front":
    for at in [pointF(20, 50), pointF(100, 50), pointF(60, 10), pointF(60, 90)]:
      var p = PathData()
      p.moveTo(at.x, at.y); p.lineTo(60, 50); p.lineTo(at.x, at.y)
      let r = p.strokeRaster(pen(10, join = ljRound))
      let front = pointF(60 + float32(cmp(60'f32, at.x)) * 3, 50 + float32(cmp(50'f32, at.y)) * 3)
      check r.alpha(int(front.x), int(front.y)) == 255

  test "corners far away do not turn the filling round":
    var p = PathData()                    # a large triangle over the whole picture
    p.addPolygon([pointF(-900, -900), pointF(900, -900), pointF(0, 900)])
    for zoom in [1'f32, 1e4, 1e6, 1e9]:
      let r = p.raster(m = scaling(zoom))
      check r.area == 40000
    p.clear()                             # its right side at x = 100, far ends
    p.addPolygon([pointF(0, -1), pointF(0, 1), pointF(-1, 1), pointF(-1, -1)])
    let r = p.raster(m = translation(100, 100) * scaling(1e8))
    check near(r.area, 100 * 200, 1) and r.alpha(99, 100) == 255 and r.alpha(100, 100) == 0

  test "nonsense is left out, not drawn forever":
    for bad in [NaN.float32, Inf.float32, -Inf.float32, 1e30'f32]:
      var p = PathData()
      p.moveTo(10, 10); p.lineTo(bad, 20); p.lineTo(30, 30)
      p.addRect(rectF(50, 50, 10, 10))
      check near(p.raster.area, 100, 1)
      check near(p.strokeRaster(pen(2)).area, 80, 2)
      p.clear()
      p.moveTo(0, 0); p.curveTo(bad, 0, 0, bad, 10, 10)
      check p.raster.area == 0
      p.clear()
      p.addRect(rectF(0, 0, 10, 10))
      check p.strokeRaster(pen(bad)).area == 0
      discard p.raster(m = scaling(bad))
      discard p.raster(m = translation(bad, 0))
      discard p.raster(brush = radialGradient(bad, 0, bad, Red, clBlack))
    var p = PathData()
    check p.raster.area == 0 and p.isEmpty
    p.closePath()
    p.lineTo(5, 5)                       # starts at 0, 0
    check p.lastPoint == pointF(5, 5) and p.flatten.len == 1

  test "only the clip is worked out":
    var p = PathData()
    p.addRect(rectF(-90000, -90000, 180000, 180000))
    let r = p.raster(clip = rectF(20, 30, 40, 50))
    check r.x == 20 and r.y == 30 and r.w == 40 and r.h == 50 and r.area == 2000
    check p.raster(clip = rectF(20, 30, 0, 50)).w == 0

suite "canvas":
  proc paintOn(w, h: int, draw: proc(c: Canvas), scale = 1'f32, fill = clWhite): Image =
    result = newImage(w, h, fill)
    result.drawOn(draw, scale)

  test "drawOn keeps the picture and works at a scale":
    let img = paintOn(40, 40, proc(c: Canvas) = c.fillRect(rectF(5, 5, 5, 5), Red), 2)
    check img.getPixel(9, 9) == clWhite and img.getPixel(10, 10) == Red
    check img.getPixel(19, 19) == Red and img.getPixel(20, 20) == clWhite
    let gen = img.generation
    img.drawOn(proc(c: Canvas) = c.fillRect(rectF(0, 0, 2, 2), clBlack))
    check img.generation != gen and img.getPixel(15, 15) == Red and img.getPixel(0, 0) == clBlack

  test "drawing on transparent pixels keeps the colours":
    let img = paintOn(20, 20, proc(c: Canvas) =
      c.fillRect(rectF(0, 0, 20, 20), rgba(255, 0, 0, 128)), fill = clTransparent)
    let p = img.getPixel(10, 10)
    check p.r >= 253 and p.g == 0 and p.a in 127'u8 .. 129'u8

  test "an error in the drawing leaves the picture usable":
    let img = newImage(20, 20, rgba(200, 100, 50, 128))
    expect ValueError:
      img.drawOn(proc(c: Canvas) = raise newException(ValueError, "stop"))
    check abs(int(img.getPixel(3, 3).r) - 200) <= 2

  test "a transparent fill, and a canvas that is dropped or closed":
    let img = newImage(10, 10, rgba(200, 100, 50, 128))
    func like(a, b: Color): bool =
      a.a == b.a and abs(int(a.r) - int(b.r)) <= 2 and abs(int(a.g) - int(b.g)) <= 2 and
        abs(int(a.b) - int(b.b)) <= 2
    proc drop() =
      let c = newImageCanvas(img)
      c.begin()
      c.canvas.fillRect(rectF(0, 0, 5, 5), Red)
    drop()
    GC_fullCollect()
    check img.getPixel(8, 8).like(rgba(200, 100, 50, 128)) and img.getPixel(2, 2) == Red
    let c = newImageCanvas(img)
    c.begin(rgba(100, 200, 40, 128))
    c.finish()
    check img.getPixel(8, 8).like(rgba(100, 200, 40, 128))
    c.close()
    expect AssertionDefect: c.begin()
    check img.getPixel(8, 8).like(rgba(100, 200, 40, 128))

  test "every shape goes through a transform":
    let picture = newImage(4, 4, Red)
    let shapes = [
      proc(c: Canvas) = c.fillRect(rectF(10, 0, 20, 10), Red),
      proc(c: Canvas) = c.fillRoundRect(rectF(10, 0, 20, 10), 2, Red),
      proc(c: Canvas) = c.fillEllipse(rectF(10, 0, 20, 10), Red),
      proc(c: Canvas) = c.frameRect(rectF(10, 0, 20, 10), Red, 5),
      proc(c: Canvas) = c.strokeRoundRect(rectF(10, 0, 20, 10), 2, Red, 5),
      proc(c: Canvas) = c.strokeEllipse(rectF(10, 0, 20, 10), Red, 5),
      proc(c: Canvas) = c.line(10, 5, 30, 5, Red, 10),
      proc(c: Canvas) = c.drawImage(picture, rectF(10, 0, 20, 10)),
      proc(c: Canvas) = c.fillPolygon([pointF(10, 0), pointF(30, 0), pointF(30, 10),
                                       pointF(10, 10)], Red)]
    for i, draw in shapes:
      checkpoint $i
      let shape = draw
      # a quarter turn around (50, 50): the middle (20, 5) goes to (95, 20)
      let img = paintOn(100, 100, proc(c: Canvas) =
        c.pushTransform(rotation(90, 50, 50))
        shape(c)
        c.popTransform())
      check img.getPixel(95, 20) == Red and img.getPixel(20, 5) == clWhite
      check img.getPixel(95, 33) == clWhite and img.getPixel(87, 20) == clWhite

  test "translations, clips and transforms nest":
    let img = paintOn(100, 100, proc(c: Canvas) =
      c.pushTranslate(10, 0)
      c.pushTransform(scaling(2))
      c.pushTranslate(5, 5)                      # now at (20, 10)
      let v = c.currentClip
      check near(v.x, -10) and near(v.y, -5) and near(v.w, 50)
      check c.isClippedOut(rectF(41, 0, 5, 5)) and not c.isClippedOut(rectF(39, 0, 5, 5))
      c.pushClip(rectF(0, 0, 10, 10))
      c.fillRect(rectF(-5, -5, 50, 50), Red)
      c.popClip()
      c.popTranslate()
      c.popTransform()
      c.fillRect(rectF(80, 80, 5, 5), clBlack)
      c.popTranslate())
    check img.getPixel(20, 10) == Red and img.getPixel(39, 29) == Red
    check img.getPixel(19, 10) == clWhite and img.getPixel(40, 10) == clWhite
    check img.getPixel(90, 80) == clBlack

  test "text goes through a transform":
    proc ink(img: Image, x0, y0, x1, y1: int): int =
      result = 0
      for y in y0 ..< y1:
        for x in x0 ..< x1:
          if img.getPixel(x, y).g < 128: inc result
    let f = font(size = 14)
    let plain = paintOn(120, 120, proc(c: Canvas) = c.drawText("HHHH", f, 60, 60, clBlack))
    let down = paintOn(120, 120, proc(c: Canvas) =
      c.pushTransform(rotation(90, 60, 60))
      c.drawText("HHHH", f, 60, 60, clBlack)
      c.popTransform())
    let n = plain.ink(60, 60, 120, 85)
    check n > 50 and down.ink(35, 60, 61, 120) in n * 7 div 10 .. n * 13 div 10
    check down.ink(62, 0, 120, 120) == 0
    # scaled text is drawn in a larger font, on whole pixels
    let big = paintOn(120, 120, proc(c: Canvas) =
      c.pushTransform(scaling(2))
      c.drawText("H", f, 10, 10, clBlack)
      c.popTransform())
    let same = paintOn(120, 120, proc(c: Canvas) = c.drawText("H", font(size = 28), 20, 20, clBlack))
    var different = 0
    for y in 0 ..< 120:
      for x in 0 ..< 120:
        if abs(int(big.getPixel(x, y).g) - int(same.getPixel(x, y).g)) > 40: inc different
    check different == 0
    # aligned in its box, with a line below it
    let box = paintOn(120, 120, proc(c: Canvas) =
      c.pushTransform(rotation(180, 60, 60))
      c.textRect("H", font(size = 14, style = {fsUnderline}), rectF(0, 0, 100, 100), clBlack,
                 taRight, vaBottom)
      c.popTransform())
    check box.ink(20, 20, 45, 45) > 10 and box.ink(46, 0, 120, 120) == 0

  test "gradient fills snap like plain ones":
    let g = linearGradient(0, 0, 30, 0, Red, Red)
    let img = paintOn(40, 40, proc(c: Canvas) =
      c.fillRect(rectF(5.3, 5.3, 10, 10), g)
      c.fillEllipse(rectF(20, 20, 16, 16), g)
      c.fillRoundRect(rectF(20, 0, 16, 16), 4, g))
    check img.getPixel(5, 5) == Red and img.getPixel(14, 14) == Red
    check img.getPixel(4, 5) == clWhite and img.getPixel(15, 15) == clWhite
    check img.getPixel(28, 28) == Red and img.getPixel(28, 8) == Red
    check img.getPixel(20, 0).g > 200

  test "a surface of pixels follows the transform":
    let s = newRasterSurface(4, 4, Red)
    let img = paintOn(40, 40, proc(c: Canvas) =
      c.pushTransform(translation(20, 0) * rotation(90))
      c.draw(s, rectF(0, 0, 10, 10))
      c.popTransform())
    check img.getPixel(15, 5) == Red and img.getPixel(5, 5) == clWhite
    s.releaseTexture()
