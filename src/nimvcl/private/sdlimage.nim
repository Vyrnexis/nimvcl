## The few SDL3_image functions nimvcl calls.
##
## nim-lang/sdl3 added its `sdl3_image` module after setting its version to 1.1, so a
## copy of sdl3 1.1 may not have it. Declaring the four functions here lets
## nimvcl build with any sdl3 1.1. The native SDL3_image library is still
## needed at run time.

import sdl3 except Color

when defined(windows):
  const ImageLibName = "SDL3_image.dll"
elif defined(macosx):
  const ImageLibName = "libSDL3_image.dylib"
else:
  const ImageLibName = "libSDL3_image.so(|.0)"

{.push callConv: cdecl, dynlib: ImageLibName.}
proc load*(file: cstring): ptr Surface {.importc: "IMG_Load".}
proc loadIO*(src: IOStream, closeio: bool): ptr Surface {.importc: "IMG_Load_IO".}
proc savePNG*(surface: ptr Surface, file: cstring): bool {.importc: "IMG_SavePNG".}
proc savePNG_IO*(surface: ptr Surface, dst: IOStream, closeio: bool): bool {.importc: "IMG_SavePNG_IO".}
{.pop.}
