# Aanka 0.8.0

## Brush engine

The C++20 engine now batches dab coverage for the regular raster brush, eraser, pixel pencil, and smudge tip. It samples imported grayscale tips with 16-bit precision and handles tip rotation, roundness, flips, edge falloff, and symmetry transforms. The stroke pipeline keeps placement, dynamics, texture, watercolor, and wet pigment in the macOS host.

## Editable layers and recovery

- Choose **Layer → Add Fill Layer** for a solid color, linear gradient, or radial gradient. Gradient stops support a transparent fade. Edit the fill from the Layers dock and combine it with opacity, blend modes, clipping, and masks.
- The Layers dock also includes Brightness/Contrast, Levels, Hue/Saturation, Grayscale, Invert, and Curves adjustments. Corrections remain editable in Aanka documents and respect masks and opacity.
- Aanka checks for unsaved changes every 30 seconds and writes recovery checkpoints in the background. It offers recovery on launch after an interrupted session. **File → Recover Last Session** can reopen a checkpoint as an unsaved drawing or book.
- Existing native drawings and books open in this release. Files using the new generated layers require Aanka 0.8.0 or later. PNG preserves the rendered result. PSD export offers a flattened copy when these layers are present. SVG path export reports effects it omits.

## macOS build

Apple Silicon, macOS 13 or later. The bundled layered PSD runtime requires macOS 15 or later. The desktop workspace uses AppKit and SwiftUI. The raster engine uses C++20 and an Objective-C++ bridge. Wet-media internals, editable document ownership, and file handling still use the existing host. Full animation, comic production, 3D painting, and expanded interchange remain separate work.

## Verification on the build Mac

- The portable engine passed the standard and address/undefined-behavior sanitizer test suites.
- The signed app passed automated painting and stylus-input checks, native save/reopen, transparent PNG round-trip, compatibility tests with five PSD fixtures and five ABR packs, and three Clip Studio Paint SUT imports and their rendered previews.
- Recovery tests exercised book checkpoint creation, exclusion while the owning session is active, and reopening the editable fill and its mask after release of the session lock. Physical Huion painting and manual inspection of the fill dialog on 0.8.0 remain pending.
