# Aanka 0.7.0

Released December 11, 2026 for Apple Silicon Macs. The app requires macOS 13 or later. The bundled PSD codec requires macOS 15 or later. The release is ad hoc signed for local use.

## Brush settings and painting

- Compact desktop controls combine a filled drag track with an editable number. Brush Settings has direct links to tip settings, motion, grain, and dynamics, with a live stroke preview.
- Time-based exponential stabilization, slow-stroke and fast-stroke response modes, sharp-corner handling, optional catch-up on pen lift, and raster post correction with single-step undo.
- Dynamics graphs with movable knots, numeric point editing, five curve presets, and separate pressure, tilt, speed, direction, and random inputs.
- Tip density and spacing dynamics, gap compensation, spacing fitted to a rotated tip, and stroke-relative scatter. Smudge adds an adjustable pickup radius and a preserve-alpha option.
- Fourteen new brush presets, revised procedural textures, and image grain with editable scale, angle, brightness, contrast, and inversion.
- Grouped tool rail and searchable brush families. Fill, Gradient, and Figure paint on raster layers and participate in undo. The screen and tablet erasers use their own shared preset.

## Clip Studio Paint brush import

Use **File → Import Brushes** for SUT and ABR. Aanka reads SUT metadata, compatible pressure curves, and embedded tip and grain images. The importer reports approximations before saving the preset. Clip Studio gap modes and dual-tip spacing use Aanka equivalents. Some blend modes, multi-tip behavior, effectors, and proprietary wet or spray effects require native setup.

Validation on this Mac used three user-exported SUT files. Aanka read the pressure curves in all three, the original tip image in the line-art and sketch brushes, the grain in the sketch brush, and the secondary tip settings in the detail brush. The exported presets stay outside the release archive.

## Layers and output

- Add draft or reference roles, lock transparent pixels, clip a layer, create alpha masks from selections, and create a vector mask from closed paths on the key vector layer.
- Fill can use reference layers as boundaries. Rulers can scope snapping to a layer, group, or document and respect a layer mask.
- Draft layers stay visible for editing, are omitted from composited/exported artwork, and remain hidden as layers in PSD. PSD export rasterizes editable vector masks into pixel masks. Native Aanka documents retain layer roles and ruler options.
- Conversion to a vector layer applies to empty raster layers. Add a new vector layer to draw editable paths.

## Verification

The release self-test covers native drawings, layer state, raster tools and undo, brush response, dynamics, masks, ruler scope, tablet event handling, and real PSD, ABR, and SUT fixtures. Brush panel and curve rendering have been inspected on this Mac. Pressure feel and driver behavior across physical tablets still require hands-on testing.
