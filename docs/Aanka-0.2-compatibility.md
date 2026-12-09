# Aanka 0.2 verification

**Build** — Apple Silicon, ad hoc signed, tested on this Mac. The workspace runs on macOS 13 and later. The bundled PhotoshopAPI binary requires macOS 15 or later, so layered PSD import and export share that requirement.

## Verified

| Area | Result |
|---|---|
| Desktop workspace | Opened the rebuilt app. Added nested raster layers, painted a diagonal across multiple tiles, saw the layer and group thumbnails update, created a mask and ruler guide, and jumped back through History. Floated History and docked it again. The shortcut editor detected a conflict between Brush and Eraser before accepting the change. |
| Layers and painting | Automated checks passed for clipping, 16-bit compositing, grayscale mask painting and undo, key-layer alignment, equal spacing across the canvas, history branching, and diagonal tile coverage. The visible diagonal was continuous in the live canvas check. |
| Aanka files | Opened a version 1 archive fixture. A version 2 save and reopen preserved layer IDs, hierarchy, masks, vector paths, guides, and RGB ICC data. |
| PNG | Verified transparent output and 8-bit and 16-bit round-trips. The 16-bit fixture retained channel precision and an RGB ICC profile. |
| PSD | Aanka reopened and re-exported Photoshop-authored 8-bit and 16-bit fixtures, including nested groups, clipping, masks, and ZIP-prediction compression. Comparisons passed for the tested layer properties and untouched raster samples. A live 16-bit export was readable by an independent PSD decoder. Photoshop’s window timed out during automation, so direct reopen inside Photoshop remains unverified. |
| ABR | Painted with decoded tips from the installed Adobe v6 and v10 packs and fixtures from Krita and Patchy. The Adobe files exposed 20 and 333 sampled presets, respectively. Legacy v1 computed geometry and v2 sampled PackBits decoding passed generated fixtures. |
| SVG | Opened a translucent SVG in the live app, rasterized it at 320 × 220 px, and verified transparency in its thumbnail. Automated export checks verified editable cubic path data. |

## Compatibility limits

- PSD exchange targets 8-bit and 16-bit RGB pixel documents. Photoshop-only features such as editable text, smart objects, adjustment layers, layer effects, and vector masks trigger a conversion notice. Aanka offers the embedded composite when it can read one.
- ABR imports sampled tips and supported preset settings. Photoshop-specific brush dynamics, textures, and dual-brush behavior are reported when applicable. Real legacy v1 and v2 packs were unavailable during this pass.
- SVG import produces a raster layer. SVG export writes vector paths and warns when raster content or unsupported layer appearances would be omitted.
- Physical tablet pressure and tilt remain unverified on hardware.

External test assets were used for verification and are excluded from the app and source archive.
