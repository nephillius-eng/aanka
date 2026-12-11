# Aanka 0.7

A native Apple Silicon illustration workspace. The app can launch on macOS 13 or later. The bundled layered PSD codec requires macOS 15 or later.

## Build and test

With the Xcode command-line tools installed, run `./build.sh` to create an ad hoc signed `Aanka 0.8.0.app` in the adjacent `outputs` directory. Pass an absolute app path as the first argument to build elsewhere. The first complete build fetches checksum-pinned Apple Silicon CPython, PhotoshopAPI 0.9.1, and NumPy wheels. They are bundled for local use. A workspace may reuse the downloaded runtime for subsequent builds.

Run the app executable with `--self-test`. Add `--fixtures /absolute/path/to/fixtures` to check actual Photoshop PSD and ABR files alongside the synthetic format and raster tests. The build, test, release, and archive workflow is in the [Development and Release Guide](docs/DEVELOPMENT-AND-RELEASE.md). See the [0.8.0 release notes](docs/Aanka-0.8.0-release-notes.md) for what changed.

## Workspace

- Drag a panel by its grip to another dock. Drag outside the main window to float it, or use the panel’s placement menu. **Window** contains the panel list and workspace save, restore, and reset commands.
- Use **V** for Move, **P** for Pen, and **A** for Edit Nodes. Use **B**, **E**, **I**, and **H** for Brush, Eraser, Eyedropper, and Hand. **Edit → Keyboard Shortcuts** changes the bindings.
- Use Command-click to toggle a layer in the selection and Shift-click to select a range. Use a layer’s context menu to set its color label, set it as the key layer, clip it to the layer below, or manage its mask. Select the mask thumbnail to paint its grayscale coverage.
- Use the **Perspective Ruler** menu in the tool options bar to add one, two, or three vanishing points. Drag the handles, then click **Done Editing Ruler** or press Escape. **Snap to Assistants** locks a stroke to the direction it begins in. Use **Snap Strength** for partial snapping. Perspective rulers are saved with the drawing.
- Choose **Perspective Ruler → Fisheye Perspective** for curved guides. Drag the center or rim handle to place the lens, and set its field of view in the menu. Snapping starts inside the lens and uses the angular direction of the gesture.
- Choose a line, Bézier, ellipse, parallel, concentric, or focus guide from **Geometric Rulers**. Move the handles, then use **Done Editing Geometry** to paint. **Use Geometric Ruler for Snapping** switches the active snapping target between geometric and perspective rulers. The ruler is saved with the drawing.
- Use **Symmetry Ruler → Add Symmetry Ruler** and drag the center or angle handle. Choose up to 12 axes. **Line Symmetry** mirrors strokes across the axes. Turn it off for rotational copies. Erasing affects only the eraser tip under the cursor. The ruler is saved with the drawing.
- Drag guides from the rulers. Set alignment targets in the Move options bar and toggle grid, guides, and snapping in the ruler menu. Hover over an alignment icon to see its command.
- Use **File → Import Brushes** for Photoshop ABR packs and Clip Studio Paint SUT presets. Edit size and spacing from an imported preset’s context menu.

## Brushes

The Brush Presets dock shows a rendered stroke for each preset. Its Brush Settings dock shows the active profile and a larger sample that updates as controls change. Switch among the eleven engines from Brush Presets or the Engine picker. Position stabilization, pressure smoothing, dynamics curves, and taper are independent. Brush Settings edits are stored per preset.

Color Smudge has Smearing and Dulling modes. ABR import now maps supported pressure, tilt, direction, flow, and dual-tip metadata. Photoshop-only tip physics and unsupported features are reported at import.

## Pen tablet

Use the tablet vendor's macOS driver. Aanka takes pressure and tilt from AppKit tablet events, and switches to the eraser while a driver-reported eraser tip is in use. **View → Tablet Input Monitor** shows the accepted pen samples, pressure range, and peak tilt as you draw. Reset clears the readings. Pressure and tilt can be assigned to individual brush parameters from **Brush Settings → Dynamics Curves**.

## Selection and transform

Use **R** for marquee, lasso, or color selection. Shift adds, Option subtracts, and Shift-Option intersects. The Selection menu refines edges, inverts coverage, clears selected pixels, and manages named channels. Use **Q** for Quick Mask and paint with black or white to reduce or restore selection coverage.

Use **⌘T** on raster artwork for Free Transform. Drag inside the box to move, drag a corner to scale, or use the rotation handle. Shift constrains proportions or rotation, and Option skews a free-transform edge. Choose Perspective for independent corners, or Warp for a 3 × 3 control lattice. The options bar can transform only the selection outline. Press Return to apply or Escape to cancel.

## Color and brush controls

Open the **Color** dock for the hue wheel, saturation/value square, RGB/HSV/HSL sliders, and hex entry. Click either color chip to edit that channel. The dock remembers the last 16 painted colors and stores swatches added with **+**.

The Eyedropper can sample the visible composite or active layer at a point or over an area up to 11 × 11 pixels. Brush presets remember diameter, opacity, and stabilization strength alongside their engine settings.

## Lettering

Press **T** and click the canvas to add text. Select a range in the editor and use **Apply Style** to mix fonts, sizes, and colors. The editor supports bold and italic faces, alignment, tracking, line spacing, and optional wrapping to a width in canvas pixels. Click a text layer on the canvas with the Text tool or use **Layer → Edit Text Layer** to revise it.

Text stays editable in the native drawing. **Layer → Rasterize Text Layer** converts it to paint and can be undone. PNG renders the text, and PSD export offers a rasterized copy. SVG path export omits text.

## Live media brushes

Choose **Watercolor** or **Impasto Paint** under **Brush Engines**. Watercolor has feathered edges, paper granulation, and pigment pickup. Hold the pen down briefly to see the wash spread. Reduce **Pigment Load** to zero to move existing color without adding foreground pigment. **Water**, **Granulation**, and **Edge Darkening** are adjustable per preset.

Impasto paints pressure-sensitive highlights and shadows across its bristle ridges. Stylus tilt directs the texture when no rotation input is assigned. **Paint Thickness**, **Color Pickup**, **Bristle Ridges**, and **Light Angle** change the stroke as it is painted. Both engines use the selected paper texture and blend with pixels on the current raster layer.

Media effects are rendered into the layer pixels and follow layer masks, selections, and undo. Water spread runs during pen contact. Lighting is applied when the mark is made.

## Desktop workflow

Use **Curves** or the graph button next to a parameter in Brush Settings to edit its dynamics. The selected brush stores its input and curve. Imported packs can be collapsed in Brush Presets. **Continuous Spacing** keeps narrow and lightly pressed tips closer together. Turn it off for a deliberately spaced stamp or pattern.

Choose **Free Transform → Scale…** for exact width and height percentages, a center or top-left anchor, and uniform scaling. Preview first, then Apply.

Use **File → Start Book from Drawing** to promote the current drawing to a multi-page book. Add or import pages, switch between page tabs, and rename or reorder pages from the page strip. Save the project as `.aankabook`, or export the active page as a regular `.aanka` drawing.

Use the Color dock’s **Manage Palettes** menu to import or export GPL, ACO, or ASE and create named palettes. Aanka uses sRGB swatches and reports conversions or unsupported entries before import.

## Files

Save editable drawings as `.aanka`. The app opens version 1 archives and writes version 2. Use **Export** for PNG, layered PSD, and SVG paths. PNG supports 8-bit and 16-bit RGBA and RGB ICC profiles. SVG import rasterizes at a chosen size. SVG export writes paths from vector layers.

PSD exchange covers 8-bit and 16-bit RGB pixel layers, groups, pixel masks, clipping, the layer-record blend modes, and an embedded composite. The importer preflights unsupported Photoshop-only features and can offer a flattened copy when the embedded composite is readable. ABR import converts brush tips and supported preset settings. Photoshop-only dynamics, textures, and dual-brush behavior are reported during import when applicable.

The bundled PSD helper uses [PhotoshopAPI](https://github.com/EmilDohne/PhotoshopAPI), [NumPy](https://numpy.org/), and [Python Build Standalone](https://github.com/astral-sh/python-build-standalone). Their package license notices accompany the app runtime.
