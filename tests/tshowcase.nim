## Smoke test of the showcase example: the main form builds, every page can be
## shown and painted, the tree and the actions switch pages, and the theme
## toggles both ways. Headless (offscreen SDL).

import std/unittest
import nimvcl
import ../examples/[showcase, showcase_common, showcase_frame]

proc newShown(): ShowcaseForm =
  result = newShowcaseForm()
  result.show()
  result.syncMetrics()
  discard result.paintIfDirty()

proc findScrollBox(page: Panel): ScrollBox =
  result = nil
  for ch in page.children:
    if ch of ScrollBox: return ScrollBox(ch)

proc findBody(scroll: ScrollBox): Panel =
  result = nil
  for ch in scroll.children:
    if ch of Panel and ch.align == alNone: return Panel(ch)

proc contentRect(scroll: ScrollBox, c: Control): RectF =
  var x = 0'f32
  var y = 0'f32
  var cur: Control = c
  while cur != nil and cur != Control(scroll):
    x += cur.left
    y += cur.top
    cur = Control(cur.parent)
  rectF(x, y, c.width, c.height)

proc rectsOverlap(a, b: RectF): bool =
  a.x < b.x + b.w and a.x + a.w > b.x and a.y < b.y + b.h and a.y + a.h > b.y

proc checkReachable(scroll: ScrollBox, c: Control) =
  let r = contentRect(scroll, c)
  check r.x >= -0.5'f32
  check r.y >= -0.5'f32
  check r.x + r.w <= scroll.contentW.float32 + 0.5'f32
  check r.y + r.h <= scroll.contentH.float32 + 0.5'f32
  scroll.revealControl(c)
  let vp = scroll.viewport
  let sp = scroll.scrollPos
  let visX = r.x - sp.x
  let visY = r.y - sp.y
  if r.w <= vp.w:
    check visX >= -0.5'f32
    check visX + r.w <= vp.w + 0.5'f32
  if r.h <= vp.h:
    check visY >= -0.5'f32
    check visY + r.h <= vp.h + 0.5'f32

suite "showcase":
  setup:
    Application.init()
  teardown:
    Application.shutdown()

  test "the form builds with its pages and shows the first":
    let f = newShown()
    check f.pages.len == 12
    check f.current == 0
    check f.pages[0].visible
    check not f.pages[1].visible
    check f.statusBar.panels[1].text == "Page 1 of 12"
    check f.menu != nil
    check f.menu.items.count == 3

  test "every page can be shown and painted":
    let f = newShown()
    for i in 0 ..< f.pages.len:
      f.showPage(i)
      check f.current == i
      for k, p in f.pages: check p.visible == (k == i)
      check f.nav.selected == f.navNodes[i]
      check f.statusBar.panels[1].text == "Page " & $(i + 1) & " of " & $f.pages.len
      discard f.paintIfDirty()
      Application.paintForms()

  test "the tree, the actions and the list tabs navigate":
    let f = newShown()
    f.nav.selected = f.navNodes[4]
    check f.current == 4
    check f.nextAct.execute()
    check f.current == 5
    check f.prevAct.execute()
    check f.current == 4
    f.showPage(0)
    check not f.prevAct.enabled
    f.showPage(f.pages.high)
    check not f.nextAct.enabled
    f.showPage(3)
    for t in 0 .. 3:
      f.ctx.listPages.tabIndex = t
      discard f.paintIfDirty()
    f.showPage(6)
    f.ctx.paintPages.tabIndex = 1
    discard f.paintIfDirty()

  test "the theme toggles live in both directions":
    let f = newShown()
    let light = currentTheme().window
    check f.darkAct.execute()                  # autoCheck: checked is now true
    check f.ctx.dark
    check currentTheme().window != light
    for i in 0 ..< f.pages.len:
      f.showPage(i)
      discard f.paintIfDirty()
    check f.statusBar.panels[2].text == "Dark theme"
    check f.darkAct.execute()
    check not f.ctx.dark
    check currentTheme().window == light
    check f.statusBar.panels[2].text == "Light theme"
    discard f.paintIfDirty()

  test "every page renders cleanly and stays reachable at 860x600 and 1100x720":
    let f = newShown()
    for (w, h) in [(1100, 720), (860, 600)]:
      f.win.setLogicalSize(w.float32, h.float32)
      f.syncMetrics()
      for dark in [false, true]:
        f.setDark(dark)
        for i in 0 ..< f.pages.len:
          f.showPage(i)
          discard f.paintIfDirty()
          Application.paintForms()
          let sb = findScrollBox(f.pages[i])
          check sb != nil
          let body = findBody(sb)
          check body != nil
          check body.width >= MinPageWidth - 0.5'f32
          check body.height >= MinPageHeight - 0.5'f32
          check sb.contentW >= body.width.float64 - 0.5
          check sb.contentH >= body.height.float64 - 0.5
          if w == 1100 and h == 720:
            check sb.maxScrollX == 0.0
            check sb.maxScrollY == 0.0
          # check top-level cards on each page do not overlap
          var cards: seq[RectF]
          for ch in body.children:
            if ch of GroupBox and ch.visible and ch.align == alNone:
              let r = contentRect(sb, ch)
              for prev in cards:
                check not rectsOverlap(prev, r)
              cards.add r
          if w == 860 and h == 600:
            if i == 0: # Buttons & choices: all cards + Preview PaintBox reachable
              var foundPreview = false
              for ch in body.children:
                if ch of GroupBox:
                  checkReachable(sb, ch)
                  if ch.caption == "Preview":
                    for sub in GroupBox(ch).children:
                      if sub of PaintBox:
                        checkReachable(sb, sub)
                        foundPreview = true
              check foundPreview
            elif i == 1: # Text input: Memo and its right edge reachable
              var foundMemo = false
              for ch in body.children:
                if ch of GroupBox:
                  checkReachable(sb, ch)
                  for sub in GroupBox(ch).children:
                    if sub of Memo:
                      checkReachable(sb, sub)
                      foundMemo = true
                      let mr = contentRect(sb, sub)
                      sb.scrollTo(sb.maxScrollX, 0)
                      check mr.x + mr.w - sb.scrollPos.x <= sb.viewport.w + 0.5'f32
              check foundMemo
            elif i == 8: # Form macro: both ContactCard instances reachable
              var cardCount = 0
              for ch in body.children:
                if ch of GroupBox:
                  checkReachable(sb, ch)
                  for sub in GroupBox(ch).children:
                    if sub of ContactCard:
                      checkReachable(sb, sub)
                      inc cardCount
                      let cc = ContactCard(sub)
                      checkReachable(sb, cc.saveBtn)
              check cardCount == 2
          sb.scrollTo(0, 0)
      f.setDark(false)
