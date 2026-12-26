## Thin helpers over gaps in the nim-lang/sdl3 binding.
## Only `platform/` and `graphics/` import sdl3.

import sdl3
import sdl3_ttf

proc sdlError*(): string =
  ## Last SDL error as a Nim string.
  $sdl3.getError()

proc initSdl*(flags: InitFlags = INIT_VIDEO): bool =
  ## `SDL_Init`, qualified (the binding's `init` collides with sdl3_ttf's).
  sdl3.init(flags)

proc quitSdl*() =
  ## `SDL_Quit`, qualified (`quit` is also `system.quit` and `TTF_Quit`).
  sdl3.quit()

proc hasDisplay*(): bool =
  ## A real display is in use, so the user can see a window: not the headless
  ## drivers and not before `initSdl` or after `quitSdl`.
  let driver = sdl3.getCurrentVideoDriver()
  driver != nil and $driver notin ["offscreen", "dummy"]

proc errorBox*(title, text: string, parent: Window = nil): bool =
  ## SDL's own error box; returns when the user closed it. False: not shown.
  sdl3.showSimpleMessageBox(MESSAGEBOX_ERROR, title.cstring, text.cstring, parent)

proc initTtf*(): bool =
  ## `TTF_Init`.
  sdl3_ttf.init()

proc quitTtf*() =
  ## `TTF_Quit`.
  sdl3_ttf.quit()

proc userEventType*(ev: Event): uint32 =
  ## Raw event type as uint32. Use this for events from `registerEvents`:
  ## reading `ev.type` yields an enum with an invalid value for those.
  ev.user.`type`

proc getClipboard*(): string =
  ## Clipboard text ("" when empty); frees the SDL-allocated buffer.
  let p = sdl3.getClipboardText()
  if p == nil: return ""
  result = $p
  sdlFree(p)

proc sdlOpenUrl(url: string): bool = sdl3.openURL(url.cstring)

var openUrlImpl*: proc(url: string): bool = sdlOpenUrl
  ## Opens a URL in its default application. Replace to fake it (tests).

proc setClipboard*(text: string): bool =
  ## Sets the clipboard text.
  sdl3.setClipboardText(text.cstring)

proc getPrimarySelection*(): string =
  ## Primary selection text on Linux/BSD (X11, Wayland); "" elsewhere.
  when defined(linux) or defined(freebsd) or defined(openbsd) or
       defined(netbsd) or defined(dragonfly):
    let p = sdl3.getPrimarySelectionText()
    if p == nil: return ""
    result = $p
    sdlFree(p)
  else:
    result = ""

proc setPrimarySelection*(text: string): bool =
  ## Sets the primary selection text on Linux/BSD (X11, Wayland); no-op elsewhere.
  when defined(linux) or defined(freebsd) or defined(openbsd) or
       defined(netbsd) or defined(dragonfly):
    result = sdl3.setPrimarySelectionText(text.cstring)
  else:
    result = false
