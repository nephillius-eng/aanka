# File interchange notes

## Adobe brush records

All record headers use big-endian lengths, with the following two layouts.

| Layout | Records |
|---|---|
| Legacy v1 and v2 | Major version, count, then a 16-bit brush type and length-prefixed body for each record |
| Tagged v6+ | Major and minor version followed by aligned `8BIM` sections. `samp` contains sampled tips, `desc` contains preset descriptors, `patt` contains patterns, and `phry` carries hierarchy information |

A legacy sampled record stores miscellaneous flags, spacing in percent, a version 2 UTF-16 name, an antialiasing marker, short bounds, signed long bounds, bit depth, and compression. Computed records store diameter, roundness, angle, and hardness for the procedural tip. Tagged samples start with a size and a Pascal tip ID, then use the bounds and pixel fields after the revision-specific sample header. Sample records are padded to four bytes.

Raw samples are read directly. PackBits samples have a table of compressed row sizes. Literal runs copy source bytes, repeat runs expand one byte, and the reserved no-op marker consumes no output. Every decoded row must match its declared uncompressed width. The loader retains 16-bit tip coverage before interpolation.

Version 16 action descriptors use class IDs, length-keyed fields, nested objects, typed lists, and typed scalar values. The preset list matches sampled tips by ID and supplies names, diameter, spacing, angle, roundness, and tip flips. Multiple presets may share one sampled tip. Unreferenced sampled tips remain usable under generated names. Unknown records and unsupported settings are reported.

References: [Adobe descriptor structure](https://www.adobe.com/devnet-apps/photoshop/fileformatashtml/) and [GIMP ABR reader](https://github.com/GNOME/gimp/blob/master/app/core/gimpbrush-load.c).

## PSD blend keys

The following ASCII keys are four bytes long. Trailing spaces are significant.

| Family | Mappings |
|---|---|
| Basic | Normal `norm`, Dissolve `diss`, Pass Through `pass` |
| Darken | Darken `dark`, Multiply `mul `, Color Burn `idiv`, Linear Burn `lbrn`, Darker Color `dkCl` |
| Lighten | Lighten `lite`, Screen `scrn`, Color Dodge `div `, Linear Dodge `lddg`, Lighter Color `lgCl` |
| Contrast | Overlay `over`, Soft Light `sLit`, Hard Light `hLit`, Vivid Light `vLit`, Linear Light `lLit`, Pin Light `pLit`, Hard Mix `hMix` |
| Comparison | Difference `diff`, Exclusion `smud`, Subtract `fsub`, Divide `fdiv` |
| Component | Hue `hue `, Saturation `sat `, Color `colr`, Luminosity `lum ` |

[Adobe layer records](https://www.adobe.com/devnet-apps/photoshop/fileformatashtml/)
