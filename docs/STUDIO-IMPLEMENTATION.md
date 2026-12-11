# Aanka Studio Implementation

This describes the implementation in 0.7.0. The [technical specification](drawing-app-technical-spec.md) records the broader design. The [Development and Release Guide](DEVELOPMENT-AND-RELEASE.md) covers how to build and verify it.

## Stroke lifecycle

1. AppKit forwards stylus samples to the drawing view. The tablet tracker associates proximity and contact events with a device and removes duplicate samples. It preserves pressure, tilt, timestamps and reported eraser identity.
2. The workspace resolves the selected brush and any saved per-preset overrides. The eraser has a separate profile used by both the tool rail and a tablet’s physical eraser tip.
3. The stroke filter smooths position and pressure independently. Exponential position smoothing uses elapsed time between events. The speed response can strengthen slow-stroke correction or reduce lag during fast movement. The release option chooses whether the end follows the raw pen position or the stabilized position.
4. Aanka resamples the stroke into dabs. Size, pressure, and tip angle affect spacing. A setting can fit spacing to the width of the rotated tip along the stroke. A separate density curve and spacing compensation control paint buildup.
5. The engine lays down dabs in the active tile layer or mask. Selection, alpha lock, symmetry, and supported ruler snapping apply through the usual drawing path. Watercolor and airbrush use contact-driven timers. Optional raster post correction replays the affected dabs after lift and records a single undo operation.
6. The preset preview renders a synthetic pen stroke through the same brush pipeline. The navigation and live preview stay visible while editing the settings. Curves persist with their control points and input type.

## Texture and preset data

Paper, canvas, and stipple can be generated procedurally. Image grain uses a tiled grayscale sample with bilinear filtering and brush-local strength, scale, angle, brightness, contrast, and inversion. The grain pattern is addressed in document coordinates so overlapping dabs meet on the same surface. Grain and dual tips have separate controls.

Aanka loads ABR and SUT through the brush library. The SUT reader opens the source database read-only, follows variant and material references, and maps supported parameters to the native profile. The material reader reconstructs supported pixel planes from the embedded container, including overflow pages, and can report use of a smaller embedded preview. The importer shows a review dialog for approximations before saving. Native media engines use their own paint physics.

## Layer and export decisions

- The canvas composites the layer tree in tile order. Layer locks protect editability. Alpha lock constrains raster painting to existing coverage. A clipping layer uses its base layer’s alpha.
- Draft and reference roles are independent. Reference-only fill builds its sample composite from designated layers and their relevant hierarchy. Draft data stays in the editable project and exports hidden or omitted according to the format.
- A vector mask copies closed paths from a key vector layer into the destination layer’s coordinate space. It combines with the layer’s alpha mask for composition. Native files keep paths editable as vector data, and PSD export uses pixel-mask coverage.
- Geometric, perspective, and symmetry data live with the document. The layer ruler setting scopes visibility and snapping. An optional mask gate limits where a stroke can start snapping.
- Native drawings use versioned archives with tile data, paths, masks, and optional properties. New optional properties preserve loading of older files. Multi-page books keep independent drawing content per page.

## What to check when changing the studio

| Change | Check |
| --- | --- |
| Stabilization or spacing | Slow and fast test strokes, narrow tips, lift behavior, one-step undo, and a tablet-driver pass |
| Dynamics and grain | Minimum and maximum output, midpoint response, pressure and tilt input, preview versus live stroke, and saved preset reload |
| SUT or ABR import | Original source file, supported metadata and images, review warnings, rendered sample, and library reload |
| Layer options | Selection, clipping, masks, ruler scope, native reopen, and separate checks for PSD, PNG, and SVG |
| Panels and controls | Narrow and wide docks, keyboard and number entry, reassigned shortcuts, and live preview readability |

## Open verification and compatibility boundaries

Physical stylus feel depends on hardware and the macOS driver. Cross-device hands-on testing remains open. PSD and SVG cannot represent every native layer behavior. The import and export flows report applicable approximations. Converting an existing raster illustration into editable vector artwork is outside the current layer-conversion workflow.
