# Fonts — Bitmap Font Library

Compile-time bitmap font library for small OLED/LCD displays. Derived from the esp-open-rtos font project.

## Files

| File | Description |
|---|---|
| `fonts.c` / `fonts.h` | Font access API and built-in font registry |
| `data/font_glcd_5x7.h` | GLCD 5×7 font data (the only font enabled by default) |
| `data/font_compact_6x8.h` | Compact 6×8 font data (opt-in) |
| `tools/` | Font generation tools (`create_font.py`, `template.c`) |
| `LICENSE` / `OFL.txt` | License files |

## Enabled vs. declared fonts

`fonts.h` declares many faces (Roboto, Bitocra, Terminus ISO8859-1/KOI8-R),
but **only fonts whose data header exists in `data/` and whose `FONTS_*`
macro is enabled get compiled in**; the rest resolve to `NULL` entries in
`font_builtin_fonts[]`.

| Enum | Data file present | Compiled by default |
|---|---|---|
| `FONT_FACE_GLCD5x7` | yes (`FONTS_GLCD_5X7`, default 1) | **yes** |
| `FONT_FACE_COMPACT_6X8` | yes | no — add `-DFONTS_COMPACT_6X8=1` to the component build |
| Roboto / Bitocra / Terminus variants | no | no (data headers must be generated with `tools/create_font.py`) |

## Usage

```c
#include "fonts.h"

const font_info_t *font = font_builtin_fonts[FONT_FACE_GLCD5x7];
```

Always NULL-check: `font_get_char_desc()` and the registry entry can be NULL
for faces that were not compiled in.

## Recommendation

For 128×32 OLED at 2× scaling, use `FONT_FACE_GLCD5x7` — it's the smallest and most reliable. At 2×, each character is ~12×14 pixels, fitting 2 lines of ~10 characters.

## License

Dual-licensed: OFL-1.1 for font data, MIT for the library code.
