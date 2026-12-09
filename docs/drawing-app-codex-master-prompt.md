# PROJECT DIRECTIVE: Professional Drawing Application

## Mission Statement

Build a professional-grade digital painting and illustration application that **surpasses Clip Studio Paint** in every dimension — faster rendering, more powerful brush engine, deeper layer system, broader file compatibility, and a cleaner professional UI. This is not a hobby project or a simplified drawing tool. This is a full-featured desktop application built for professional artists, illustrators, and concept artists who currently rely on Clip Studio Paint, Photoshop, and Krita.

**The bar to clear:** A professional artist with 7+ years of experience should be able to switch from Clip Studio Paint to this app and find it *better* — not "comparable," not "almost as good," but genuinely superior in speed, features, and workflow.

---

## Goal Hierarchy

1. **Execution speed that beats CSP** — CSP is fast because it captures strokes as vector paths before rasterizing. Match or exceed this. Tile-based rendering, GPU-accelerated compositing, lock-free multithreaded architecture. Zero perceptible lag at any canvas size up to 10,000×10,000 at 600 DPI.

2. **Brush engine power that rivals Krita + Photoshop combined** — Multiple brush engine types (pixel, color smudge, bristle, particle, sketch, hatching), full dynamics pipeline, dual-brush support, texture overlay, ABR import, and a preset system deep enough for any artist's workflow.

3. **Feature depth of Clip Studio Paint** — Every feature CSP has, this app has an equal or better version: vector layers, reference layers, perspective rulers, symmetry rulers, tone layers, animation timeline, speech balloon tools, auto-actions, 3D model import for posing reference.

4. **UI/UX that professionals expect** — Dockable panel architecture, dark theme, dense layout, keyboard shortcut customization, workspace saving/loading. Modeled on CSP's layout with Photoshop's shortcut conventions.

5. **File compatibility that doesn't lock artists in** — Native format, plus PSD import/export with full layer preservation, ABR brush import, PNG/SVG/TIFF/JPEG/WebP, OpenRaster for open interchange.

---

## Architecture Overview

### Core Technology Stack

| Component | Technology | Reason |
|---|---|---|
| Language | C++ (core engine) + TypeScript (UI if Electron) or C++ (native UI with Qt) | C++ for performance-critical rendering; choose Qt for fully native or Electron for rapid UI iteration |
| Rendering | OpenGL 4.x / Vulkan / Metal (platform-dependent) | GPU-accelerated canvas display, zoom, pan, rotate |
| Brush Computation | CPU with SIMD (AVX2/SSE4) | Brush rasterization is CPU-bound; SIMD gives 4–8× throughput |
| Canvas Storage | Tile-based (64×64 tiles), copy-on-write, lock-free hash table | Sparse storage, efficient undo, parallel compositing |
| Threading | Thread pool + lock-free tile manager | Parallel tile compositing, background tasks, non-blocking UI |
| Color Management | Little CMS (LCMS2) | ICC profile support, HDR pipeline capability |
| Tablet Input | WinTab + Windows Ink (dual support) | Maximum device compatibility |
| File I/O | Custom parsers + ag-psd (TS) or custom C++ PSD codec | Full PSD layer round-trip |
| Undo System | Command pattern with tile-diff snapshots | Non-invertible stroke operations require before/after tile diffs |

### Tile-Based Canvas Architecture

```
Canvas
├── TileManager (lock-free hash table)
│   ├── Tile(0,0) — 64×64 RGBA float32
│   ├── Tile(1,0) — 64×64 RGBA float32
│   ├── Tile(0,1) — (copy-on-write, shared with undo snapshot)
│   └── ... (sparse — only allocated where painted)
├── LayerStack
│   ├── Layer 0 (Background) → own TileManager
│   ├── Layer 1 (Paint) → own TileManager
│   ├── Group (Sketch)
│   │   ├── Layer 2 (Rough) → own TileManager
│   │   └── Layer 3 (Clean) → own TileManager
│   └── Layer 4 (Effects) → own TileManager
└── CompositorPipeline
    ├── Per-tile compositing (bottom to top)
    ├── Blend mode application
    ├── Opacity/mask multiplication
    └── GPU upload for display
```

**Compositing order:** Tile-then-layer (not layer-then-tile). For each dirty tile coordinate, composite all layers at that tile position from bottom to top. This is cache-friendly and allows per-tile parallelism.

---

## Brush Engine

### Stamped Stroke Algorithm (Core)

Every brush stroke works by stamping a tip image at intervals along the pen path:

```
function paintStroke(inputPoints):
    smoothedPoints = stabilizer.process(inputPoints)
    bezierPath = fitCubicBezier(smoothedPoints)
    
    distanceAccumulator = 0
    spacing = brushTip.diameter * brush.spacingPercent  // e.g., 0.25 = 25%
    
    for each parametric step along bezierPath:
        point = bezierPath.evaluate(t)
        pressure = interpolatePressure(t)
        tilt = interpolateTilt(t)
        
        distanceAccumulator += distanceSinceLastStep
        
        while distanceAccumulator >= spacing:
            distanceAccumulator -= spacing
            stampPosition = interpolateAlongPath(distanceAccumulator)
            
            // Build the dab (single stamp)
            dab = buildDab(brush, stampPosition, pressure, tilt)
            
            // Composite dab onto stroke buffer
            compositeDab(strokeBuffer, dab, brush.blendMode)
    
    // Composite stroke buffer onto layer (at stroke end)
    compositeStrokeToLayer(strokeBuffer, activeLayer, brush.paintBlendMode)
```

### Brush Dynamics Pipeline

```
Raw Input (position, pressure, tilt, velocity, direction)
    │
    ▼
┌─────────────────────────────┐
│  MOTION DYNAMICS            │
│  • Size: f(pressure, tilt, velocity, random)        │
│  • Rotation: f(direction, tilt azimuth, random)     │
│  • Roundness: f(tilt, pressure, random)             │
│  • Scatter X/Y: f(random, pressure)                 │
└─────────────────────────────┘
    │
    ▼
┌─────────────────────────────┐
│  PAINT DYNAMICS             │
│  • Opacity: f(pressure, velocity, random)           │
│  • Flow: f(pressure, velocity)                      │
│  • Color mixing: smudge length, color rate          │
│  • Texture strength: f(pressure)                    │
└─────────────────────────────┘
    │
    ▼
┌─────────────────────────────┐
│  RENDERING                  │
│  • Stamp brush tip at computed transform            │
│  • Apply texture overlay (multiply/subtract/etc.)   │
│  • Composite onto stroke accumulation buffer        │
└─────────────────────────────┘
```

Each dynamic parameter maps an input (pressure, tilt, velocity, direction, random) to an output via a **transfer curve** (editable spline, default linear). The curve maps input [0,1] → output [min, max] with optional jitter.

### Brush Engine Types

Implement these as separate engine classes, all inheriting from a base `BrushEngine`:

1. **Pixel Brush** — Standard stamped stroke, most used
2. **Color Smudge Brush** — Smearing and dulling modes, picks up and blends canvas color
3. **Bristle Brush** — Simulates individual bristle strands for natural media feel
4. **Airbrush** — Accumulates paint over time while the pen is stationary
5. **Eraser** — Paints with transparency (or uses any brush tip shape)
6. **Pencil** — Hard-edged, no anti-aliasing (1-bit alpha), for pixel art
7. **Watercolor** — Wet-edge effect, color bleeding at stroke boundaries
8. **Sketch** — Generates random connecting lines between current and previous positions
9. **Hatching** — Fills stroked area with parallel lines at configurable angle/density
10. **Particle/Spray** — Distributes multiple dabs in a spray pattern per stamp

### Color Smudge Engine Detail

Two modes:
- **Smearing**: Samples canvas pixels under the dab, offsets them in stroke direction, blends with foreground color at Color Rate
- **Dulling**: Averages color in a radius around the dab, blends with foreground color

```
function colorSmudgeDab(position, pressure):
    // Sample canvas under dab
    sampledColor = sampleCanvasRegion(position, smudgeRadius)
    
    // Mix sampled color with foreground
    if mode == SMEARING:
        mixedColor = lerp(sampledColor, foregroundColor, colorRate * pressure)
        // Offset sampled pixels in stroke direction
        offsetPixels(strokeDirection, smudgeLength)
    elif mode == DULLING:
        averagedColor = gaussianAverage(position, smudgeRadius)
        mixedColor = lerp(averagedColor, foregroundColor, colorRate * pressure)
    
    // Paint the mixed color using the brush tip shape
    stampDab(position, mixedColor, opacity * pressure)
```

### CSP-Specific Parameters to Implement

These are what make CSP brushes feel different from Photoshop/Krita:

- **Amount of Paint**: Controls intensity when painting over already-painted areas (affects how the stroke builds up on existing color)
- **Density of Paint**: Controls intensity on empty/transparent canvas areas
- **Brush Density**: Per-dab opacity cap (maximum opacity a single dab can achieve, regardless of flow/opacity settings)
- **Hardness**: Not just soft/hard edge — CSP's hardness curve is smoother than Photoshop's

### Dual Brush System

A second brush tip that modulates the primary brush:
```
finalAlpha = primaryTip.alpha * secondaryTip.alpha  // Intersection
// Or other combination modes: Multiply, Subtract, Intersect
```
The secondary tip has its own size, spacing, scatter, and rotation dynamics.

---

## Stroke Stabilization

Implement all four algorithms, user-selectable:

### 1. Pulled String
```
function pulledString(inputPoint, anchorPoint, stringLength):
    direction = inputPoint - anchorPoint
    distance = length(direction)
    if distance > stringLength:
        anchorPoint = inputPoint - normalize(direction) * stringLength
        emit anchorPoint as smoothed output
```

### 2. Moving Average
```
function movingAverage(inputPoint, buffer, windowSize):
    buffer.push(inputPoint)
    if buffer.length > windowSize: buffer.shift()
    return average(buffer)
```

### 3. Exponential Moving Average
```
function ema(inputPoint, previousSmoothed, alpha):  // alpha 0.1–0.5
    return previousSmoothed + alpha * (inputPoint - previousSmoothed)
```

### 4. Inertia/Momentum
```
function inertia(inputPoint, currentPos, velocity, drag):
    acceleration = (inputPoint - currentPos) * springConstant
    velocity = velocity * (1 - drag) + acceleration
    currentPos = currentPos + velocity
    return currentPos
```

Stabilization strength configurable 0–100 in the Tool Options Bar. Pressure smoothing runs independently (separate EMA on pressure values).

---

## Layer System

### Layer Types

| Type | Description |
|---|---|
| **Raster** | Standard pixel layer. The workhorse. |
| **Vector** | Stores strokes as editable Bezier paths. Can adjust control points, stroke width, brush used after drawing. Renders to raster for display. |
| **Group/Folder** | Contains child layers. Has own blend mode and opacity that apply to the group as a whole (composite children first, then blend the result). |
| **Adjustment** | Non-destructive color/tone adjustment (Brightness/Contrast, Hue/Saturation, Curves, Levels, Color Balance). Affects all layers below until a clip boundary. |
| **Fill** | Solid color or pattern fill, non-destructive. |
| **Gradient** | Gradient fill, non-destructive. Editable gradient type/colors/direction. |
| **Tone** | Halftone dot pattern for manga. Configurable LPI (lines per inch), dot shape, angle. |
| **Text** | Editable text with font, size, color, spacing controls. Rasterizable. |
| **Reference** | A special layer that fill/selection tools use as a boundary reference, without contributing to the visible composite. |

### Layer Properties (Per Layer)

```
Layer:
  name: string
  type: enum (above)
  visible: bool
  opacity: float 0–100
  blendMode: enum (Normal, Multiply, Screen, Overlay, ... all 25+)
  locked: flags (transparent_pixels, drawing, movement, all)
  clipToBelow: bool  // clipping mask
  mask: LayerMask | null  // alpha mask, paintable
  colorLabel: enum (none, red, blue, green, yellow, purple, orange)
  draft: bool  // draft layers don't export/print
  
  // For raster layers:
  tiles: TileManager
  
  // For vector layers:
  strokes: VectorStroke[]
  
  // For groups:
  children: Layer[]
  passThrough: bool  // pass-through vs. normal group blending
```

### Layer Mask

- Each layer can have one mask
- Mask is a **grayscale alpha channel** — white = fully visible, black = fully hidden, gray = partial
- Paintable with any brush tool (painting white reveals, painting black hides)
- Displayed as a **second thumbnail** next to the layer thumbnail in the panel
- Can be temporarily disabled (Shift+click the mask thumbnail)
- Can be applied (permanently merges the mask into the layer's alpha)

### Clipping Mask ("Clip to Layer Below")

```
When Layer N has clipToBelow = true:
  Layer N's visible pixels are confined to the opaque area of Layer N-1.
  
Implementation:
  compositedLayerN.alpha = min(layerN.alpha, layerBelow.alpha)
  // Then blend compositedLayerN onto the stack normally
```

Visually indicated in the layer panel by indenting the clipped layer and showing a small downward arrow.

---

## Blending Modes — Complete Formula Reference

All formulas operate on normalized [0,1] values. `a` = blend/active layer, `b` = base layer.

### Normal Modes
```
Normal:        f(a,b) = a
Dissolve:      f(a,b) = random() < opacity ? a : b  (per-pixel random threshold)
```

### Darken Group
```
Darken:        f(a,b) = min(a, b)
Multiply:      f(a,b) = a × b
Color Burn:    f(a,b) = 1 - (1-b) / a                    // clamp, avoid /0
Linear Burn:   f(a,b) = a + b - 1                         // clamp to 0
Darker Color:  compare luminosity, pick the darker pixel whole
```

### Lighten Group
```
Lighten:       f(a,b) = max(a, b)
Screen:        f(a,b) = 1 - (1-a)(1-b)
Color Dodge:   f(a,b) = b / (1 - a)                       // clamp, avoid /0
Linear Dodge:  f(a,b) = a + b                              // clamp to 1
Lighter Color: compare luminosity, pick the lighter pixel whole
```

### Contrast Group
```
Overlay:       f(a,b) = b < 0.5 ? 2ab : 1 - 2(1-a)(1-b)
Soft Light:    f(a,b) = (1-2a)b² + 2ab                    // Pegtop formula
Hard Light:    f(a,b) = a < 0.5 ? 2ab : 1 - 2(1-a)(1-b)  // Overlay with a/b swapped
Vivid Light:   f(a,b) = a < 0.5 ? ColorBurn(2a, b) : ColorDodge(2a-1, b)
Linear Light:  f(a,b) = b + 2a - 1                        // clamp
Pin Light:     f(a,b) = a < 0.5 ? min(b, 2a) : max(b, 2a-1)
Hard Mix:      f(a,b) = (a + b >= 1) ? 1 : 0              // per-channel
```

### Inversion Group
```
Difference:    f(a,b) = |a - b|
Exclusion:     f(a,b) = a + b - 2ab
Subtract:      f(a,b) = b - a                              // clamp to 0
Divide:        f(a,b) = b / a                              // clamp, avoid /0
```

### Component (HSL) Modes
```
Hue:           result has: Hue(a), Saturation(b), Luminosity(b)
Saturation:    result has: Hue(b), Saturation(a), Luminosity(b)
Color:         result has: Hue(a), Saturation(a), Luminosity(b)
Luminosity:    result has: Hue(b), Saturation(b), Luminosity(a)
```

### Porter-Duff Compositing (applied AFTER blending)

```
Given: αs (source alpha), αb (background alpha), Cs (blended color result)

Source Over (standard):
  αo = αs + αb(1 - αs)
  Co = (αs × Cs + αb × Cb × (1 - αs)) / αo
```

---

## Selection & Mask System

### Selection Tools
- Rectangular Marquee (with aspect ratio lock, fixed size options)
- Elliptical Marquee
- Lasso (freehand)
- Polygonal Lasso (click-to-place vertices)
- Magnetic Lasso (edge-snapping, using gradient magnitude)
- Magic Wand (contiguous flood fill by color tolerance)
- Select by Color Range (non-contiguous, all matching pixels)

### Selection Modes
Applied via modifier keys or toolbar buttons:
- **New** (default) — replaces existing selection
- **Add** (Shift) — union with existing
- **Subtract** (Alt) — remove from existing
- **Intersect** (Shift+Alt) — keep only overlap

### Selection Operations
- Select All, Deselect, Reselect, Inverse
- Grow, Shrink, Feather, Smooth (border refinement)
- Transform Selection (scale/rotate the marching ants without affecting pixels)
- Save Selection to Channel, Load Selection from Channel
- Quick Mask mode (paint selection with brush tools — red overlay on deselected areas)

---

## Transform Tools

- **Free Transform** (Ctrl+T): Scale, rotate, skew via bounding box handles
- **Perspective Transform**: Drag corners independently for perspective correction
- **Warp Transform**: Bezier mesh grid deformation
- **Cage Transform**: Define a polygon cage, deform by moving cage vertices
- **Mesh Transform**: Regular grid deformation (configurable grid density)
- **Liquify**: Interactive brush-based deformation (push, pull, twirl, pucker, bloat, freeze mask)

All transforms operate on the selected layer(s) or selection content. Show a bounding box with handles. Apply on Enter, cancel on Escape.

---

## Color Management

- **Internal working space**: Linear sRGB (float32 per channel) for computation
- **Display**: sRGB with gamma correction (or display's ICC profile via LCMS)
- **Document profiles**: Embed ICC profile in saved files, honor profiles on open
- **Soft proofing**: Simulate CMYK output on screen
- **HDR path** (future): Rec. 2020 / scRGB, 16-bit float pipeline, HDR display output via platform HDR APIs

### Color Selector Panel

- **HSV Color Wheel** (triangle or square picker inside the hue ring, like CSP)
- **RGB/HSV/HSL sliders** (tabbed or stacked)
- **Hex input field**
- **Foreground/Background color swatches** with swap button (X key)
- **Color history strip** (last 16 used colors)
- **Swatch palettes** (saveable, importable .aco/.ase/.gpl)

---

## Undo/Redo Architecture

### Command Pattern with Tile Diffs

```
class PaintStrokeCommand:
    affectedTileCoords: Set<(x,y)>
    beforeTiles: Map<(x,y), TileData>  // snapshot before stroke
    afterTiles: Map<(x,y), TileData>   // snapshot after stroke
    layerID: int
    
    execute():
        for each (coord, tileData) in afterTiles:
            layer.tileManager.setTile(coord, tileData)
    
    undo():
        for each (coord, tileData) in beforeTiles:
            layer.tileManager.setTile(coord, tileData)
```

**Optimization**: Store only the **diff** between before and after tiles (XOR or delta encoding) to reduce memory. For a typical brush stroke, only 10–50 tiles are affected.

**History limit**: Configurable, default 50 steps. Oldest commands are discarded when the limit is exceeded. Display in a **History panel** with action names and state thumbnails.

---

## Tablet Input

### Dual API Support

```
function initTabletInput():
    // Try WinTab first (better for Wacom devices)
    if WinTab.available():
        wintabContext = WinTab.open(window)
        wintabContext.setPacketData(PK_X | PK_Y | PK_NORMAL_PRESSURE | PK_TILT | PK_ROTATION)
    
    // Also register for Windows Ink (needed for Surface, HP, n-trig devices)
    if WindowsInk.available():
        registerPointerInput(window)
    
    // Let user choose in Preferences, or auto-detect:
    // If WinTab delivers data → use WinTab
    // If only Pointer events arrive → use Windows Ink
```

### Pressure Curve

Customizable pressure response curve (editable spline in Preferences):
- Input: raw pressure [0, 1] from tablet
- Output: adjusted pressure [0, 1] used by brush dynamics
- Presets: Linear, Soft, Firm, S-Curve
- Per-user, saved in preferences

---

## Drawing Assistants & Rulers

### Perspective Rulers
- **1-Point Perspective**: 1 vanishing point + 2 parallel rulers
- **2-Point Perspective**: 2 vanishing points + 1 parallel ruler (vertical)
- **3-Point Perspective**: 3 vanishing points
- **Fisheye Perspective**: Curved grid for extreme wide-angle distortion
- Incremental: start with 1 VP, add more as needed
- Each VP is a draggable handle on the canvas
- When active, brush strokes **snap toward the nearest vanishing point** (adjustable snapping strength 0–100%)

### Symmetry Ruler
- Configurable number of axes (1 = simple mirror, 2 = quad, 3+ = mandala/rotational)
- **Line Symmetry toggle**: ON = mirror/flip across each axis, OFF = rotational duplication only
- Movable center point and angle
- All brush tools respect it; eraser does NOT mirror (intentional, matches CSP)

### Other Rulers
- **Linear Ruler**: Straight line constraint
- **Curve Ruler**: Draw along a predefined Bezier curve
- **Ellipse Ruler**: Draw along an ellipse path
- **Parallel Lines**: Constrain to a single angle
- **Concentric Circles / Focus Lines**: Radiate from a center point

### Snapping System
- "Snap to Assistants" toggle in Tool Options Bar
- Adjustable snapping strength (0% = free, 100% = fully locked to ruler)
- Visual indicator showing which ruler is active (ruler highlights when brush is near it)

---

## Text & Balloon Tools

### Text Tool
- Click to place text cursor, type to add text
- Text box with optional word wrapping at frame boundary
- Font family, size, weight, style, color, line spacing, letter spacing, alignment
- Text remains editable until rasterized
- Rich text: mix fonts/sizes/colors within one text block

### Balloon Tools (for Manga/Comics)
- **Ellipse Balloon**: Click-drag to create
- **Spline Balloon**: Click control points to create custom balloon shapes
- **Tail Tool**: Add a speech bubble tail/pointer from balloon to a direction
- **Connected Balloons**: Link multiple balloons with shared borders
- Balloons are vector objects, editable with the Object tool
- Text inside balloons auto-wraps to fit the balloon shape

---

## Animation System

### Timeline Panel
- **Frames** arranged on a horizontal timeline
- **Animation Folders**: Each folder is an animation layer, containing **cels** (individual drawings)
- One cel can be assigned to multiple frame positions (cel reuse)
- **Playback controls**: Play, Pause, Stop, Loop, Frame Forward/Back, First/Last Frame
- **Frame rate**: Configurable (8, 12, 24, 30 fps)
- **Onion skin**: Show previous/next N frames as colored overlays (configurable colors and opacity)
- **Light table**: Freely reference specific keyframes from anywhere in the timeline

### Keyframe Animation
- Position, rotation, scale keyframes for layers
- **Graph editor** for editing interpolation curves (linear, ease-in, ease-out, bezier)
- Camera movement keyframes (pan, zoom across the canvas)

---

## File Formats

### Native Format (.drawapp or choose your own extension)
- **ZIP archive** containing:
  - `manifest.json` — version, canvas size, DPI, color profile
  - `layers/` — each layer as a separate file (PNG for raster, JSON for vector)
  - `layer-stack.json` — layer order, names, blend modes, opacity, grouping, masks
  - `brushes/` — any embedded custom brushes
  - `thumbnail.png` — 256×256 preview
  - `merged.png` — full composite for quick preview
- Fast save: only write layers that changed since last save (dirty flag per layer)

### PSD Import/Export
(See Patch 01 document for full ABR/PSD parsing details)
- Import: All layers, groups, masks, clipping, blend modes, text (rasterized)
- Export: Valid PSD readable by Photoshop/CSP/Krita with all layer data preserved

### ABR Brush Import
(See Patch 01 document for full ABR v1/v2/v6+ parsing specification)

### Other Formats
- **PNG**: 8/16-bit, RGBA, ICC profile embed
- **JPEG**: Quality slider, EXIF preservation
- **SVG**: Import (rasterize or to vector layer), Export (vector layers as paths)
- **TIFF**: 8/16-bit, layers (optional), CMYK support
- **WebP**: Lossy/lossless export
- **OpenRaster (.ora)**: Open interchange format (ZIP with stack.xml + layer PNGs)

---

## Performance Architecture

### SIMD Optimization

Use XSIMD or equivalent for cross-platform SIMD:

```cpp
// Example: Multiply blend mode on 8 pixels at once (AVX)
void multiplyBlend_AVX(float* src, float* dst, float* out, int count) {
    for (int i = 0; i < count; i += 8) {
        __m256 s = _mm256_load_ps(src + i);
        __m256 d = _mm256_load_ps(dst + i);
        __m256 result = _mm256_mul_ps(s, d);
        _mm256_store_ps(out + i, result);
    }
}
```

Apply SIMD to: all blend mode computations, brush tip alpha compositing, color space conversions, tile compositing.

### Multithreading Architecture

```
Main Thread (UI + Input)
    │
    ├── Stroke Thread (sequential brush computation for the active stroke)
    │
    ├── Compositor Thread Pool (parallel tile compositing)
    │   ├── Worker 1: composite tile (0,0) through all layers
    │   ├── Worker 2: composite tile (1,0) through all layers
    │   ├── Worker 3: composite tile (0,1) through all layers
    │   └── ...
    │
    ├── GPU Upload Thread (upload composited tiles to GPU textures)
    │
    └── Background Tasks (autosave, thumbnail generation, history snapshots)
```

**Critical rule**: Brush stroke computation is sequential (each dab depends on the previous). Compositing and display are parallel. Never let thread overhead exceed the work being parallelized.

### GPU Pipeline

```
CPU computes brush dabs → writes to tile buffer (CPU memory)
    │
    ▼
Compositor merges all layers per tile (CPU, SIMD, multithreaded)
    │
    ▼
Composited tiles uploaded to GPU texture (glTexSubImage2D or equivalent)
    │
    ▼
GPU renders canvas quad with:
    - View matrix (zoom, pan, rotation, mirror)
    - Fragment shader for ICC color conversion (working space → display profile)
    - Trilinear filtering for smooth zoom
    │
    ▼
Display
```

---

## UI Specification — Professional Desktop Application

### THIS IS NOT A MOBILE APP.

The UI must be:
- **Dense**: Small fonts (11–12px), compact spacing, information-rich panels
- **Sharp**: No rounded corners on panels, no oversized buttons, no mobile-style cards
- **Dark**: Dark gray color scheme (#2b2b2b background, #333 panels, #ccc text, #5b8dd9 accent)
- **Dockable**: Every panel can be docked to any edge, floated, tabbed, collapsed
- **Keyboard-driven**: Every action has a shortcut, fully customizable

### Panel Layout (Default Workspace)

```
┌─────────────────────────────────────────────────────────────────────┐
│  Menu Bar                                                           │
├────────┬───────────────────────────────────────┬───────────────────┤
│ Tool   │  Tool Options Bar (context-sensitive)  │                   │
│ Bar    ├───────────────────────────────────────┤  Navigator Panel  │
│ (vert) │                                       │  Color Panel      │
│        │          CANVAS                        │  (wheel+sliders)  │
│        │                                       │  Brush Presets    │
│        │                                       ├───────────────────┤
│        │                                       │  Layer Panel      │
│        │                                       │  (thumbnails,     │
│        │                                       │   blend, opacity, │
│        │                                       │   groups, masks)  │
│        ├───────────────────────────────────────┤                   │
│        │  Timeline (collapsed by default)       │                   │
├────────┴───────────────────────────────────────┴───────────────────┤
│  Status Bar (position, canvas size, zoom, rotation, memory, brush) │
└─────────────────────────────────────────────────────────────────────┘
```

### Layer Panel Detail

Each layer row (height ~32px):
```
[👁] [48px thumbnail on checkerboard] [Layer Name         ] [🔗clip] [🔒]
```

- Eye icon toggles visibility (Alt+click to solo)
- Thumbnail is live-updated, shows actual layer content on transparent checkerboard
- Layer name double-clickable to rename
- Clip icon shows if clipping mask is active
- Lock icon shows lock state
- **Blend mode dropdown and opacity slider** at the top of the panel (affects selected layer)
- **Lock buttons row**: Lock Transparent, Lock Draw, Lock Move, Lock All
- **Bottom buttons**: New Layer, New Group, New Mask, Move Up, Move Down, Delete
- **Drag and drop** to reorder layers or move into groups
- **Right-click context menu**: Duplicate, Delete, Merge Down, Merge Visible, Flatten, Properties, Color Label

### Alignment Tools

When Move tool is active and multiple layers selected, the Tool Options Bar shows:
```
Align: [Left] [Center H] [Right] [Top] [Center V] [Bottom]
Distribute: [Left] [Center H] [Right] [Top] [Center V] [Bottom] [Equal H] [Equal V]
Align To: [ Canvas | Selection | Key Layer ]
```

Smart guides appear as magenta lines when dragging a layer near alignment with another layer's edges or center.

---

## Implementation Phases

### Phase 1: Foundation (Weeks 1–6)
- Tile-based canvas with GPU-accelerated display
- Basic pixel brush engine (stamped stroke with pressure sensitivity)
- Layer system with raster layers, groups, opacity, 5 basic blend modes
- Layer panel with thumbnails, visibility, reorder
- Core UI shell: docking panels, dark theme, menu bar, toolbar
- PNG import/export
- Undo/redo (tile-diff command pattern)
- Tablet input (WinTab + Windows Ink)

### Phase 2: Professional Tools (Weeks 7–12)
- All 25+ blend modes
- Full brush dynamics pipeline (size, opacity, flow, rotation, scatter)
- Color smudge engine
- Stabilization (all 4 algorithms)
- Selection tools (marquee, lasso, magic wand) with modes
- Transform tools (free, perspective, warp)
- Layer masks, clipping masks
- Color management (LCMS, ICC profiles)
- History panel
- Rulers and guides
- Alignment and distribution tools
- PSD import/export

### Phase 3: Creative Features (Weeks 13–18)
- ABR brush import
- Brush preset panel with categories and search
- Perspective rulers (1/2/3-point)
- Symmetry ruler (n-fold + mirror)
- Text tool with rich text
- Vector layers (basic)
- Adjustment layers (Brightness/Contrast, HSL, Curves)
- Filter: Gaussian blur, unsharp mask, noise
- SVG import/export
- Keyboard shortcut customization
- Workspace save/load

### Phase 4: Surpass CSP (Weeks 19–26)
- Animation timeline with cels, onion skin, keyframes
- Balloon/speech bubble tools for manga
- Tone layers (halftone)
- Reference layer system
- Liquify tool
- 3D model posing reference import (OBJ/FBX viewer for pose reference)
- Performance optimization pass: SIMD all blend modes, optimize tile compositor
- Native file format with fast incremental save
- Auto-recovery (periodic autosave to temp)
- Plugin/scripting API (stretch goal)

---

## Success Criteria

This app is done when a professional artist can:

1. ✅ Open a 4K canvas at 600 DPI and paint with zero lag
2. ✅ Import their entire Photoshop brush library (.abr) and use every brush
3. ✅ Open and save PSD files with all layers, groups, masks, and blend modes intact
4. ✅ Use perspective rulers, symmetry tools, and stabilization that feel as good or better than CSP
5. ✅ Manage 50+ layers with thumbnails, groups, clipping masks, and blend modes without slowdown
6. ✅ Align and distribute elements precisely with smart guides
7. ✅ Customize every keyboard shortcut to their preference
8. ✅ Animate frame-by-frame with onion skin and a proper timeline
9. ✅ Say "this is better than Clip Studio Paint" and mean it

**The goal is not to clone CSP. The goal is to surpass it.**
