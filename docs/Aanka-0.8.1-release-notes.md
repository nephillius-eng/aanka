# Aanka 0.8.1

- Color Smudge mixes paint with a C++ red/yellow/blue pigment approximation. This applies to canvas pickup, brush carry, and foreground color. Yellow and blue paint produce green without treating transparency as black pigment.
- Normal dry brush build-up respects stroke opacity. Flow still changes how quickly overlapping dabs reach that limit.
- Sampled brush tips are filtered when reduced. ABR import reads older Photoshop-style minimum diameter and roundness settings and preserves whether scatter follows one or both stroke axes. Reimport older copies of the affected ABR presets to load the updated settings.
- **File → Import Installed Clip Studio Brushes** reads the local active palette and downloaded preset database. It resolves compatible local tip and grain assets, including multiple tips, without touching the Clip Studio library. It preserves a supported primary dynamics curve. Multi-tip presets use sequential ordering, and unavailable materials and unsupported effects appear in the import report.
- **Load Grain** can read compatible Clip Studio bitmap layer materials. Loading grain turns up strength when its starting value is zero.
- The Layers dock places blend and opacity on one row and uses compact thumbnails, persistent visibility controls, and aligned layer information.

The app uses C++20 for core raster processing and pigment mixing. Swift manages the desktop workspace, dynamics, and stroke orchestration. Clip Studio 3D, poses, scene materials, and proprietary paint effects have no native equivalent in this release. Personal materials remain local.

## Verification

The C++ tests passed with address and undefined-behavior sanitizers. The macOS app tests covered a blue smudge dab on a yellow swatch, opacity-limited overlapping dabs, the Legacy 29 ABR settings, PSD and ABR fixtures, and the three exported SUT fixtures. Physical tablet testing and visual comparison against Clip Studio remain pending. The installed-library scan imported 110 presets on the test Mac and reported 16 presets whose tip material could not be read.

Aanka 0.8.1 writes its brush library as compressed JSON under Application Support. It reads the legacy JSON as a fallback. Existing brush IDs and settings are retained during import.
