# Aanka 0.3

## Selection and transform

- Rectangle and ellipse marquee, freehand and polygonal lasso, magnetic lasso, contiguous Magic Wand, and Color Range.
- New, Add, Subtract, Intersect, and XOR selection modes. The Selection menu includes invert, reselect, grow, shrink, feather, smooth, and clear selected pixels.
- Quick Mask with a red deselection overlay. Brush and eraser strokes respect selection coverage. Named selection channels are saved in the native drawing.
- Free Transform moves, scales, rotates, and skews raster artwork. Perspective uses four independent corners. Warp uses a 3 × 3 lattice. Transform can also move the selection outline alone. Return applies and Escape cancels.

## Verification and limits

- In the live macOS app, a brush stroke crossing a marquee stopped at both selection edges. A Free Transform drag created a single History entry after Apply. Quick Mask switched on and off.
- Automated checks covered sparse selection across tile edges, selection arithmetic, feathering, color matching, 16-bit brush clipping, transform cancellation and undo, perspective and warp coordinate mapping, and saving named channels. Existing native archive, PNG, PSD, and ABR checks also ran.
- Transform currently applies to raster content. The Warp lattice is fixed at 3 × 3, and its raster preview updates when the handle drag ends. Node-based vector transforms, editable transform masks, cage, denser mesh, and Liquify are outside this build.
- The ABR importer uses the primary tip descriptor and reads modern computed round and elliptical tips. Photoshop-only paint behavior and unsupported primary tip types are reported during import.
- Layered PSD still requires macOS 15 or later. Direct reopen inside Photoshop and physical tablet input remain unverified.
