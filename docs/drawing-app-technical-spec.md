# Professional Drawing Application — Technical Specification
## For Implementation by Codex AI Agent
### Commissioned by Nephi (nephillius) — 7+ Year Professional Digital Artist

---

**Design Goals**: Features of Clip Studio Paint, UI of Clip Studio Paint, power of Photoshop and Krita, execution speed of Clip Studio Paint.

**Target**: A personal professional-grade drawing application for illustration, manga, concept art, and design work.

---

# TABLE OF CONTENTS

1. [Architecture Overview](#1-architecture-overview)
2. [Canvas & Rendering System](#2-canvas--rendering-system)
3. [Brush Engine](#3-brush-engine)
4. [Color Smudge Engine](#4-color-smudge-engine)
5. [Stroke Stabilization](#5-stroke-stabilization)
6. [Layer System](#6-layer-system)
7. [Blending Modes & Compositing](#7-blending-modes--compositing)
8. [Selection & Mask System](#8-selection--mask-system)
9. [Transform Tools](#9-transform-tools)
10. [Color Management & HDR](#10-color-management--hdr)
11. [Undo/Redo Architecture](#11-undoredo-architecture)
12. [Tablet Input System](#12-tablet-input-system)
13. [Drawing Assistants & Rulers](#13-drawing-assistants--rulers)
14. [Text & Balloon Tools](#14-text--balloon-tools)
15. [Animation System](#15-animation-system)
16. [Reference Image Tool](#16-reference-image-tool)
17. [File Formats](#17-file-formats)
18. [Brush Preset Serialization](#18-brush-preset-serialization)
19. [Performance: SIMD & Multithreading](#19-performance-simd--multithreading)
20. [GPU Acceleration](#20-gpu-acceleration)
21. [Canvas Navigation](#21-canvas-navigation)
22. [UI/UX Framework](#22-uiux-framework)

---

# 1. ARCHITECTURE OVERVIEW

## 1.1 Core Architecture Pattern

Use a **tile-based compositing architecture** with the following core components:

```
┌────────────────────────────────────────────────────┐
│                   APPLICATION SHELL                  │
│  ┌──────────┐  ┌──────────┐  ┌──────────────────┐  │
│  │ Tool Mgr │  │  UI/UX   │  │  Plugin System   │  │
│  └────┬─────┘  └────┬─────┘  └────────┬─────────┘  │
│       │              │                 │             │
│  ┌────▼──────────────▼─────────────────▼──────────┐ │
│  │              DOCUMENT MODEL                     │ │
│  │  ┌────────┐  ┌────────┐  ┌──────────────────┐  │ │
│  │  │ Layers │  │ Masks  │  │ Undo/Redo Stack  │  │ │
│  │  └───┬────┘  └───┬────┘  └────────┬─────────┘  │ │
│  └──────┼────────────┼────────────────┼────────────┘ │
│         │            │                │               │
│  ┌──────▼────────────▼────────────────▼────────────┐ │
│  │            TILE MANAGER (Lock-Free)              │ │
│  │  ┌──────────────────────────────────────────┐   │ │
│  │  │  Sparse Tile Grid (64×64 px tiles)       │   │ │
│  │  │  Copy-on-Write  |  Default Tile Pool     │   │ │
│  │  └──────────────────────────────────────────┘   │ │
│  └──────────────────┬──────────────────────────────┘ │
│                     │                                 │
│  ┌──────────────────▼──────────────────────────────┐ │
│  │            RENDERING PIPELINE                    │ │
│  │  CPU: Brush Engine + Compositing (SIMD)         │ │
│  │  GPU: Canvas Display (OpenGL/Vulkan/Metal)      │ │
│  └─────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────┘
```

## 1.2 Key Architectural Decisions

1. **Tile-based rendering**: Canvas divided into 64×64 pixel tiles. Only dirty tiles are re-rendered. Strokes rasterize into sparse tiled coverage buffers, never directly onto the layer bitmap.
2. **CPU for brush computation, GPU for display**: This creates a parallel pipeline. The brush engine runs on CPU (with SIMD), while OpenGL/Vulkan/Metal handles canvas display (zoom, pan, rotate).
3. **Lock-free tile hash table**: For thread-safe concurrent access to tiles without blocking (following Krita's GSoC 2018 approach).
4. **Copy-on-Write tiles**: Tiles are shared by default; only copied when modified. Tiles filled with the default transparent pixel are never allocated.
5. **Clip Studio Paint-style vector-path stroke capture**: Strokes are captured as path data first, then rendered. This explains CSP's exceptional performance even at tiny spacing values.

## 1.3 Threading Model

Three levels of parallelism:

1. **Update Scheduler**: Large update regions split into smaller rectangles, each merged in a separate thread.
2. **BitBlt Operations**: Each compositing operation splits its work region for parallel processing.
3. **Empty Tile Skipping**: Skip bitBlt of tiles filled with default transparent pixel.

**Critical constraint**: Brush stroke painting IS sequential (each dab depends on the previous position/pressure), but compositing and merging CAN be parallelized.

---

# 2. CANVAS & RENDERING SYSTEM

## 2.1 Tile Manager

```
class TileManager {
    // Lock-free hash table mapping (x, y) tile coords → Tile*
    // Key: pack x,y into single 64-bit integer
    // Default tile: single shared transparent tile (never modified)
    
    struct Tile {
        uint8_t pixels[64 * 64 * 4]; // RGBA, 16KB per tile
        atomic<int> refCount;         // For copy-on-write
        bool isDirty;
    };
    
    Tile* getTileForWrite(int tileX, int tileY) {
        Tile* tile = hashTable.get(key(tileX, tileY));
        if (tile == defaultTile || tile->refCount > 1) {
            // Copy-on-write: clone before modifying
            Tile* newTile = cloneTile(tile);
            hashTable.set(key(tileX, tileY), newTile);
            return newTile;
        }
        tile->isDirty = true;
        return tile;
    }
}
```

## 2.2 Compositing Pipeline

Two approaches exist — use **"tile-then-layer"**:

```
for each dirty tile (x, y):
    result = background_color
    for each visible layer (bottom to top):
        layerTile = layer.getTile(x, y)
        if layerTile != defaultTransparent:
            result = composite(result, layerTile, layer.blendMode, layer.opacity)
    
    // Apply layer masks, clipping groups, etc. during compositing
    outputTile[x][y] = result
```

This is more cache-friendly than "layer-then-tile" because each tile's data fits in L1/L2 cache.

## 2.3 Dirty Region Tracking

```
class DirtyRegionTracker {
    Set<TileCoord> dirtyTiles;
    
    void markDirty(Rect strokeBounds) {
        // Convert pixel bounds to tile coordinates
        int tx0 = floor(strokeBounds.left / 64);
        int ty0 = floor(strokeBounds.top / 64);
        int tx1 = ceil(strokeBounds.right / 64);
        int ty1 = ceil(strokeBounds.bottom / 64);
        
        for (int ty = ty0; ty <= ty1; ty++)
            for (int tx = tx0; tx <= tx1; tx++)
                dirtyTiles.add({tx, ty});
    }
    
    void flush() {
        // Re-composite only dirty tiles, then upload to GPU
        parallelFor(dirtyTiles, [](TileCoord tc) {
            compositeTile(tc);
            uploadTileToGPU(tc);
        });
        dirtyTiles.clear();
    }
}
```

## 2.4 Display Pipeline (GPU)

The composited tile results are uploaded as OpenGL/Vulkan textures. The GPU handles:

- **Zoom**: Scale transform via projection matrix
- **Rotation**: Rotation transform around canvas center point
- **Pan**: Translation via model-view matrix offset
- **Mirror**: Horizontal/vertical flip via scale(-1, 1) in view matrix
- **HiDPI**: Device pixel ratio scaling — snap document offset to device pixels for pixel-perfect display at 100% zoom
- **Trilinear filtering**: For high-quality scaling at non-integer zoom levels

Canvas view transform matrix:
```
viewMatrix = translate(panOffset) * rotate(canvasAngle) * scale(zoomLevel * mirrorX, zoomLevel * mirrorY)
```

All transforms are maintained in a single combined matrix that stays in sync with user-caused transformations (rotation, mirroring/scaling, panning/translation).

---

# 3. BRUSH ENGINE

## 3.1 Core Algorithm: Stamped Stroke

Every digital brush engine is built on the same foundation: a **tip image stamped at regular intervals along the pen path**.

```
function paintStroke(inputPoints[]) {
    // 1. Interpolate input points into smooth curve (cubic Bezier)
    curve = fitBezierCurve(inputPoints);
    
    // 2. Walk along curve at spacing intervals
    float distanceTraveled = 0;
    float spacingPx = brushDiameter * spacingPercent; // e.g., 25% of diameter
    
    for each segment of curve:
        while (distanceTraveled + spacingPx <= segmentLength):
            distanceTraveled += spacingPx;
            point = curve.evaluate(distanceTraveled);
            pressure = interpolatePressure(distanceTraveled);
            
            // 3. Generate brush dab at this point
            dab = generateDab(point, pressure, tilt, rotation);
            
            // 4. Composite dab onto stroke buffer
            compositeToStrokeBuffer(dab, point, currentBlendMode);
}
```

## 3.2 Brush Dynamics Pipeline

The pipeline flows: **User Input → Brush Dynamics → Paint Dynamics → Rendering**

```
struct BrushDynamics {
    // Motion dynamics - how the tip shape changes
    float sizeByPressure;      // Pressure → tip size curve
    float sizeByVelocity;      // Speed → tip size
    float sizeByTilt;          // Pen tilt → tip size
    float rotationByDirection; // Stroke direction → tip rotation
    float rotationByTilt;      // Pen tilt → tip rotation
    float roundnessByTilt;     // Pen tilt → tip roundness/ellipse
    float scatterAmount;       // Random offset perpendicular to stroke
    float scatterByPressure;
    
    // Paint dynamics - how pigment is distributed
    float opacityByPressure;   // Pressure → opacity curve
    float flowByPressure;      // Pressure → flow (paint-per-dab)
    float mixByPressure;       // Pressure → color mixing amount
};
```

## 3.3 Brush Tip Types

```
enum BrushTipType {
    ROUND_AUTO,       // Procedurally generated circular/elliptical tip
    CUSTOM_IMAGE,     // User-provided grayscale alpha mask
    COLOR_IMAGE,      // Full-color brush tip (preserves hue/sat)
    LIGHTNESS_MAP,    // Tip drives lightness; color from foreground
    GRADIENT_MAP,     // Tip grayscale mapped to a gradient
    BRISTLE,          // Simulated individual bristle fibers
};
```

### Auto-Brush (Procedural Round/Ellipse)

```
function generateAutobrushDab(diameter, hardness, angle, roundness) {
    // For each pixel in the dab bounding box:
    for y in range(diameter):
        for x in range(diameter):
            // Transform to brush-local coordinates (accounting for rotation/roundness)
            localX = (x - center) * cos(angle) + (y - center) * sin(angle);
            localY = (-(x - center) * sin(angle) + (y - center) * cos(angle)) / roundness;
            
            // Distance from center, normalized 0..1
            dist = sqrt(localX² + localY²) / (diameter / 2);
            
            if dist > 1.0: alpha = 0;
            else if dist < hardness: alpha = 1.0;
            else:
                // Soft falloff from hardness edge to rim
                t = (dist - hardness) / (1.0 - hardness);
                alpha = 1.0 - smoothstep(t); // or sigmoid, Gaussian, etc.
            
            dabPixels[y][x] = alpha;
}
```

**SIMD optimization**: Use `KisBrushMaskVectorApplicator::processVector` pattern — allocate aligned buffer with `xsimd::vector_aligned_malloc<float>(simdWidth)`, process full simdWidth (8 floats for AVX), ignore values past requested brush width.

## 3.4 CSP-Style Brush Parameters

Clip Studio Paint has unique brush parameters that must be supported:

| Parameter | Description |
|-----------|-------------|
| **Amount of Paint** | Intensity applied to existing color (how much new paint affects what's already on the canvas) |
| **Density of Paint** | Intensity applied to empty canvas areas |
| **Brush Density** | Per-tip opacity (opacity of each individual stamp/dab) |
| **Expression Color** | How grayscale vs color tip images are handled |

## 3.5 Multi-Engine Architecture (Krita-Style)

Support multiple independent brush engines, each with different math models. Each engine inherits from a base class:

```
class BrushEngine {
    virtual void paintAt(Point pos, PaintInfo info) = 0;
    virtual void paintLine(Point start, Point end, PaintInfo info) = 0;
    virtual void paintBezierCurve(BezierCurve curve, PaintInfo info) = 0;
};
```

### Required Engines:

1. **Pixel Brush**: Standard stamped-stroke engine (described above)
2. **Color Smudge**: Blends existing canvas colors with foreground (see Section 4)
3. **Bristle Brush**: Simulates individual bristle fibers
4. **Sketch Brush**: Builds up strokes from many light random lines
5. **Hatching Brush**: Procedural crosshatch patterns
6. **Spray Brush**: Particle spray emitter
7. **Filter Brush**: Applies image filters as you paint (blur, sharpen, desaturate)
8. **Shape Brush**: Stamps shapes/symbols along the path

## 3.6 Dual Brush (Photoshop-Style)

A second brush tip is intersected with the primary tip via a blend mode:

```
function dualBrush(primaryDab, secondaryTip, blendMode) {
    // Secondary tip generates its own dab
    secondaryDab = generateDab(secondaryTip, ...);
    
    // Combine using intersection
    for each pixel:
        result.alpha = blendModeFunc(primaryDab.alpha, secondaryDab.alpha, blendMode);
    
    return result;
}
```

This creates texture effects: the primary defines the shape, the secondary adds grain/texture within that shape.

## 3.7 Texture Brush

Apply a tiling pattern/texture to each dab or the entire stroke:

```
enum TextureMode {
    EACH_DAB,       // Texture aligned to each stamp independently
    ENTIRE_STROKE,  // Texture aligned to canvas (consistent across stroke)
};

function applyTexture(dab, texturePattern, mode, depth) {
    for each pixel in dab:
        texCoord = (mode == ENTIRE_STROKE) ? canvasCoord : dabLocalCoord;
        texValue = texturePattern.sample(texCoord); // 0..1
        
        // Depth controls how much texture affects the dab
        dab.alpha *= lerp(1.0, texValue, depth);
}
```

## 3.8 Scatter & Jitter

```
struct ScatterSettings {
    float count;           // Number of dabs per spacing step
    float scatterAmount;   // Max perpendicular offset (% of diameter)
    bool  bothAxes;        // Scatter in stroke direction too
    float sizeJitter;      // Random size variation per dab (%)
    float angleJitter;     // Random rotation per dab (degrees)
    float roundnessJitter; // Random roundness per dab
    float opacityJitter;   // Random opacity per dab
    float hueJitter;       // Random hue shift per dab
    float satJitter;       // Random saturation shift per dab
    float valJitter;       // Random value shift per dab
};
```

---

# 4. COLOR SMUDGE ENGINE

## 4.1 Overview

The color smudge engine blends existing canvas colors as you paint. It has two modes:

### Smearing Mode
Picks up and smears canvas pixels along the stroke direction. The brush shape can deform.

### Dulling Mode
Preserves the brush tip shape but drops/mixes color along the trail.

## 4.2 Core Algorithm

```
function colorSmudgePaint(point, pressure) {
    // 1. Sample canvas colors under/around the brush area
    float smudgeRadius = brushSize * smudgeRadiusSetting;
    Color sampledColor = sampleCanvas(point, smudgeRadius, sampleAllLayers);
    
    // 2. Mix sampled color with foreground color
    float smudgeLength = smudgeLengthSetting; // 0 = all foreground, 1 = all canvas
    float colorRate = colorRateSetting;        // How much foreground to add
    
    // Old algorithm (pre-5.0): all three interact
    // New algorithm (5.0+): colorRate only interacts with opacity
    
    Color mixedColor;
    if (newAlgorithm) {
        // Simple: smudgeLength controls how much canvas color stays
        Color smudged = lerp(foregroundColor, sampledColor, smudgeLength);
        // colorRate adds foreground on top, controlled by opacity
        mixedColor = lerp(smudged, foregroundColor, colorRate * opacity);
    } else {
        // Legacy: complex 3-way interaction
        mixedColor = legacyMix(foregroundColor, sampledColor, 
                               smudgeLength, colorRate);
    }
    
    // 3. Generate brush dab with mixed color
    dab = generateDab(mixedColor, point);
    
    // 4. Handle Smear Alpha option
    if (smearAlpha) {
        // Transparency of smeared pixels is taken into account
        dab.alpha *= sampledColor.alpha;
    }
    
    // 5. Composite to canvas
    compositeToCanvas(dab);
}
```

## 4.3 Key Parameters

| Parameter | Range | Description |
|-----------|-------|-------------|
| Smudge Length | 0.0–1.0 | 0 = use foreground only, 1 = use canvas color only |
| Color Rate | 0.0–1.0 | How much foreground color is added to the smudge mix |
| Smudge Radius | 0.5–2.0 | Sampling area relative to brush size |
| Smear Alpha | bool | Whether to factor in transparency of smeared pixels |
| Sample All Layers | bool | Sample from current layer only, or merged visible |

---

# 5. STROKE STABILIZATION

## 5.1 Pulled String

Best for detailed work. An anchor point trails behind the cursor with a "string" of configurable radius.

```
class PulledStringStabilizer {
    Point anchor;
    float stringLength; // Radius in pixels
    
    Point process(Point input) {
        float dist = distance(anchor, input);
        if (dist > stringLength) {
            // Pull anchor toward input, maintaining string length
            Vector dir = normalize(input - anchor);
            anchor = input - dir * stringLength;
            return anchor; // Output the anchor position
        }
        return NO_OUTPUT; // Don't draw until string is taut
    }
}
```

## 5.2 Moving Average

Averages the last N input samples:

```
class MovingAverageStabilizer {
    Queue<Point> history; // Last N samples
    int windowSize;
    
    Point process(Point input) {
        history.push(input);
        if (history.size() > windowSize) history.pop();
        
        Point avg = {0, 0};
        for (Point p : history) avg += p;
        return avg / history.size();
    }
}
```

## 5.3 Exponential Moving Average

Weighted average with exponential decay — more responsive than simple moving average:

```
class EMAStabilizer {
    Point smoothed;
    float alpha; // 0.0 (max smooth) to 1.0 (no smooth)
    
    Point process(Point input) {
        smoothed = lerp(smoothed, input, alpha);
        return smoothed;
    }
}
```

## 5.4 Inertia (Physics-Based)

Adds momentum to the cursor:

```
class InertiaStabilizer {
    Point position;
    Vector velocity;
    float drag;    // 0.0–1.0, friction
    float weight;  // Mass of the virtual cursor
    
    Point process(Point input, float dt) {
        Vector force = (input - position) / weight;
        velocity = velocity * (1.0 - drag) + force * dt;
        position += velocity * dt;
        return position;
    }
}
```

## 5.5 Implementation Notes

- Position and pressure smoothing should be handled **independently** (separate stabilizer instances)
- Offer a "Catch Up" or "Finish Stroke" behavior: when the pen lifts, optionally draw the remaining path from the stabilized point to the actual pen-up point
- SAI's "S-modes" use predictive algorithms that extrapolate the curve direction

---

# 6. LAYER SYSTEM

## 6.1 Layer Types

```
enum LayerType {
    RASTER,         // Standard pixel layer
    VECTOR,         // Stores strokes as editable Bezier paths
    GROUP,          // Folder containing child layers
    ADJUSTMENT,     // Non-destructive filter (brightness, curves, etc.)
    FILL,           // Solid color or pattern fill
    GRADIENT,       // Gradient fill layer
    TONE,           // Halftone/screentone (manga-specific)
    TEXT,           // Editable text layer
    REFERENCE,      // Special layer used as boundary reference for fill tools
};
```

## 6.2 Layer Properties

```
struct Layer {
    string name;
    LayerType type;
    float opacity;              // 0.0–1.0
    BlendMode blendMode;
    bool visible;
    bool locked;
    bool lockTransparentPixels; // Paint only on existing opaque pixels
    bool lockAlpha;             // Preserve alpha channel when painting
    bool isDraft;               // Draft attribute — excluded from print/export
    int zOrder;
    
    Layer* parent;              // null for root layers, group for children
    List<Layer*> children;      // For GROUP type
    
    Mask* layerMask;            // Alpha mask (not black/white — use alpha scaling)
    Layer* clippingBase;        // If set, this layer clips to the layer below
    
    TileManager tiles;          // The actual pixel data (tiled)
    
    // Vector layer specific
    List<VectorStroke> strokes;  // Editable path data (Vector type only)
};
```

## 6.3 Clipping Masks (Clip to Layer Below)

CSP's "Clip to Layer Below":

```
function compositeClippingGroup(baseLayer, clippedLayers[]) {
    // 1. Composite base layer normally
    result = composite(canvas, baseLayer);
    
    // 2. For each clipped layer, use base layer's alpha as mask
    for layer in clippedLayers:
        clippedResult = composite(emptyBuffer, layer);
        
        // Multiply clipped result alpha by base layer alpha
        for each pixel:
            clippedResult.alpha *= baseLayer.alpha;
        
        result = composite(result, clippedResult, layer.blendMode);
    
    return result;
}
```

## 6.4 Reference Layer

A special attribute (not a separate layer type — any raster layer can be flagged as Reference):

```
struct ReferenceLayerFlag {
    bool isReference; // When true, fill/selection tools use this layer's
                      // boundaries for detection, regardless of which 
                      // layer is active for painting
};
```

The fill tool checks the Reference Layer's pixels for edge detection while actually depositing paint on the active layer.

## 6.5 Vector Layers

Vector layers store strokes as editable paths:

```
struct VectorStroke {
    List<BezierSegment> path;      // The stroke path
    float width;                    // Stroke width
    float widthByPressure[];       // Per-point width from pressure data
    Color color;
    BrushPreset brush;             // Which brush rendered this stroke
    
    // Editable: user can select control points, reshape, adjust width
    // On export: rasterized to pixels
    // On conversion: vector → raster is one-way
};
```

## 6.6 Layer Masks

**Important**: Use alpha-scale masking (like CSP), not black/white masking:

```
// CSP-style: mask stores alpha multiplier 0.0–1.0
// White areas = fully visible (alpha × 1.0)
// Black areas = fully hidden (alpha × 0.0)
// Can paint on mask with any brush tool

function applyLayerMask(layerPixel, maskAlpha) {
    return layerPixel with alpha = layerPixel.alpha * maskAlpha;
}
```

## 6.7 Merge Operations

When merging layers, preserve the BOTTOM layer's properties (name, blend mode, etc.):

```
function mergeLayers(topLayer, bottomLayer) {
    // Composite top onto bottom using top's blend mode
    mergedPixels = composite(bottomLayer.pixels, topLayer.pixels, topLayer.blendMode);
    
    // Result inherits bottom layer's metadata
    result.name = bottomLayer.name;
    result.blendMode = bottomLayer.blendMode;
    result.opacity = bottomLayer.opacity;
    result.pixels = mergedPixels;
    return result;
}
```

---

# 7. BLENDING MODES & COMPOSITING

## 7.1 Porter-Duff Compositing Model

All layer compositing uses the **two-step compositing** model:

**Step 1 — Blending**: Apply color mixing formula (the blend mode math)
**Step 2 — Porter-Duff Compositing**: Place blended result using alpha values

General Porter-Duff equation:
```
αo = αsrc × Fa + αdst × Fb
Co = (αsrc × Fa × Csrc_blended + αdst × Fb × Cdst) / αo
```

Where for **Source Over** (the standard layer operation): `Fa = 1`, `Fb = 1 - αsrc`

## 7.2 Blending Mode Formulas

All formulas operate on normalized [0.0, 1.0] color values. `a` = blend/top layer, `b` = base/bottom layer.

### Normal Modes
| Mode | Formula |
|------|---------|
| **Normal** | `f(a,b) = a` |
| **Dissolve** | `f(a,b) = random() < opacity ? a : b` (per-pixel random threshold) |

### Darken Modes
| Mode | Formula |
|------|---------|
| **Darken** | `f(a,b) = min(a, b)` |
| **Multiply** | `f(a,b) = a × b` |
| **Color Burn** | `f(a,b) = 1 - (1-b) / a` (clamp, avoid div/0) |
| **Linear Burn** | `f(a,b) = a + b - 1` (clamp to 0) |

### Lighten Modes
| Mode | Formula |
|------|---------|
| **Lighten** | `f(a,b) = max(a, b)` |
| **Screen** | `f(a,b) = 1 - (1-a)(1-b)` = `a + b - ab` |
| **Color Dodge** | `f(a,b) = b / (1-a)` (clamp, avoid div/0) |
| **Linear Dodge (Add)** | `f(a,b) = a + b` (clamp to 1) |

### Contrast Modes
| Mode | Formula |
|------|---------|
| **Overlay** | `b < 0.5 ? 2ab : 1 - 2(1-a)(1-b)` |
| **Soft Light (Pegtop)** | `(1-2a)b² + 2ab` = linear interpolation between Multiply (a=0) and Screen (a=1) |
| **Hard Light** | `a < 0.5 ? 2ab : 1 - 2(1-a)(1-b)` (same as Overlay but checks blend layer) |
| **Vivid Light** | `a < 0.5 ? ColorBurn(2a, b) : ColorDodge(2a-1, b)` |
| **Linear Light** | `b + 2a - 1` |
| **Pin Light** | `a < 0.5 ? min(b, 2a) : max(b, 2a-1)` |

### Inversion Modes
| Mode | Formula |
|------|---------|
| **Difference** | `f(a,b) = abs(a - b)` |
| **Exclusion** | `f(a,b) = a + b - 2ab` |
| **Subtract** | `f(a,b) = b - a` (clamp to 0) |
| **Divide** | `f(a,b) = b / a` (clamp) |

### Component (HSL) Modes

These operate on HSL components:

| Mode | Description |
|------|-------------|
| **Hue** | Take hue from blend, saturation and luminosity from base |
| **Saturation** | Take saturation from blend, hue and luminosity from base |
| **Color** | Take hue and saturation from blend, luminosity from base |
| **Luminosity** | Take luminosity from blend, hue and saturation from base |

### Implementation Note
For component modes, convert to HSL, swap the relevant component, convert back to RGB. Use non-gamut-clipping conversion to avoid banding.

## 7.3 Additional Modes (Krita-Style)

| Mode | Description |
|------|-------------|
| **Easy Dodge** | Softer version of Color Dodge |
| **Gamma Illumination** | Gamma-based lightening |
| **Grain Extract** | `f(a,b) = b - a + 0.5` |
| **Grain Merge** | `f(a,b) = b + a - 0.5` |

---

# 8. SELECTION & MASK SYSTEM

## 8.1 Selection Tools

```
enum SelectionTool {
    RECTANGULAR,
    ELLIPTICAL,
    POLYGONAL,        // Click to place vertices
    FREEHAND,         // Draw selection boundary
    MAGIC_WAND,       // Contiguous color selection (flood fill logic)
    SIMILAR_COLOR,    // Select all pixels of similar color (non-contiguous)
    MAGNETIC,         // Snaps to edges (gradient-based edge detection)
    ENCLOSE_AND_FILL, // CSP-inspired: draw enclosure, fill auto-detects gap
};
```

## 8.2 Selection Modes

```
enum SelectionMode {
    REPLACE,          // New selection replaces old
    ADD,              // Union with existing selection
    SUBTRACT,         // Remove from existing selection
    INTERSECT,        // Keep only overlap
    XOR,              // Symmetric difference
};
```

## 8.3 Selection Storage

A selection is a **grayscale alpha channel** (same dimensions as canvas):

```
struct Selection {
    // Stored as tiled data like a layer, but single channel (8 or 16 bit)
    TileManager<uint8_t> selectionMask; // 0 = not selected, 255 = fully selected
    
    // Feathered/anti-aliased edges produce intermediate values
    
    // Can be painted on with any brush tool (Global Selection Mask)
    // Convertible: vector selection ↔ pixel selection
};
```

## 8.4 Selection Operations

```
function magicWandSelect(seedPoint, tolerance, contiguous, sampleAllLayers) {
    Color seedColor = samplePixel(seedPoint, sampleAllLayers);
    
    if (contiguous) {
        // Flood fill from seed point
        visited = {};
        queue = [seedPoint];
        while queue not empty:
            p = queue.pop();
            if colorDifference(samplePixel(p), seedColor) <= tolerance:
                selectionMask.set(p, 255);
                // Add unvisited neighbors to queue
    } else {
        // Select all matching pixels across entire canvas
        for each pixel p:
            if colorDifference(samplePixel(p), seedColor) <= tolerance:
                selectionMask.set(p, 255);
    }
}
```

## 8.5 Colorize Mask (Semi-Automatic Coloring)

An overlay layer where the user draws rough color strokes in regions, and the system auto-fills bounded areas:

```
function colorizeMask(lineArtLayer, colorHints[]) {
    // 1. Detect boundaries from line art (edge detection / gap closing)
    // 2. For each color hint stroke, flood-fill the region
    // 3. Use Laplacian-based diffusion for ambiguous areas
    // 4. Result: flat color fill layer under the line art
}
```

---

# 9. TRANSFORM TOOLS

## 9.1 Transform Types

```
enum TransformType {
    FREE,          // Move, scale, rotate (affine)
    PERSPECTIVE,   // 4-corner perspective distortion
    WARP,          // Grid-based deformation
    CAGE,          // Define custom polygon cage, deform by moving vertices
    MESH,          // Subdivision mesh — finer control than warp
    LIQUIFY,       // Push, pinch, bloat, twirl (interactive brush-based deform)
};
```

## 9.2 Free Transform

```
struct FreeTransform {
    Point position;    // Top-left of transformed region
    float scaleX, scaleY;
    float rotation;    // Degrees
    Point pivot;       // Center of rotation/scaling
    
    Matrix3x3 getMatrix() {
        return translate(position) * translate(pivot) * 
               rotate(rotation) * scale(scaleX, scaleY) * 
               translate(-pivot);
    }
    
    // Apply: for each output pixel, inverse-transform to find source pixel
    // Use bilinear or bicubic interpolation for sub-pixel sampling
};
```

## 9.3 Mesh Transform

```
struct MeshTransform {
    int rows, cols;                    // Grid dimensions
    Point originalGrid[rows+1][cols+1]; // Original control point positions
    Point deformedGrid[rows+1][cols+1]; // User-modified positions
    
    // For each pixel in output:
    // 1. Find which grid cell it's in
    // 2. Compute local coordinates within that cell
    // 3. Use bilinear interpolation of the 4 corner displacements
    // 4. Sample source image at the computed original position
};
```

## 9.4 Liquify

```
struct LiquifyBrush {
    enum Mode { PUSH, PINCH, BLOAT, TWIRL_CW, TWIRL_CCW };
    float radius;
    float pressure;
    
    // Operates on a displacement field (Vector2D grid)
    DisplacementField field;
    
    function apply(Point center, Mode mode) {
        for each pixel within radius:
            float influence = falloff(distance(pixel, center) / radius) * pressure;
            
            switch (mode):
                PUSH:   field[pixel] += strokeDirection * influence;
                PINCH:  field[pixel] += (center - pixel).normalized() * influence;
                BLOAT:  field[pixel] += (pixel - center).normalized() * influence;
                TWIRL:  field[pixel] += perpendicular(pixel - center) * influence;
    }
};
```

## 9.5 Transform Masks (Non-Destructive)

A transform can be applied as a mask on a layer, keeping the original pixels intact:

```
struct TransformMask {
    TransformType type;
    // Stores the transform parameters (matrix, cage, mesh, etc.)
    // Applied non-destructively during compositing
    // Warp/Cage/Liquify transform masks update every ~3 seconds (Krita behavior)
};
```

---

# 10. COLOR MANAGEMENT & HDR

## 10.1 ICC Color Management

Use **Little CMS (LCMS)** for ICC profile handling:

```
struct ColorManagement {
    ICCProfile* documentProfile;    // e.g., sRGB, Adobe RGB, CMYK profiles
    ICCProfile* monitorProfile;     // From OS display settings
    RenderingIntent intent;         // Perceptual, Relative Colorimetric, etc.
    
    // All internal pixel data stored in document color space
    // Conversion to monitor profile happens at display time (GPU shader)
    
    function displayConvert(Color documentColor) → Color {
        return lcmsTransform(documentColor, documentProfile, monitorProfile, intent);
    }
};
```

## 10.2 Color Depth Support

```
enum ColorDepth {
    UINT8,     // 8-bit per channel (standard)
    UINT16,    // 16-bit per channel (high precision)
    FLOAT16,   // Half-float (HDR capable)
    FLOAT32,   // Full float (maximum precision, HDR)
};
```

## 10.3 HDR Pipeline

Krita was the first painting app with HDR support. Architecture:

```
struct HDRPipeline {
    // Document uses Rec. 2020 color space with linear gamma
    ColorSpace documentSpace = REC2020_LINEAR;
    
    // OpenGL canvas surface uses scRGB (extended range sRGB, linear)
    // via QSurfaceFormat with 16-bit float per channel
    
    // Key challenge: UI elements are sRGB, canvas is HDR
    // Solution: Convert UI from sRGB → p2020-pq while keeping canvas unconverted
    
    // HDR color selector: pick colors with configurable nit range
    // e.g., 0–10000 nits display range
};
```

## 10.4 OCIO (OpenColorIO) Support

For VFX/film pipelines:

```
// OpenColorIO via LUT docker
// Load .ocio config files for studio-specific view transforms
// Apply as view transform (non-destructive) for preview
// Useful for artists working in linear/ACES workflows
```

---

# 11. UNDO/REDO ARCHITECTURE

## 11.1 Command Pattern

```
class UndoCommand {
    virtual void execute() = 0;  // Do the action
    virtual void undo() = 0;     // Reverse the action
    virtual bool mergeWith(UndoCommand* other) = 0; // Command compression
    
    string description;          // "Brush Stroke", "Transform Layer", etc.
};

class UndoStack {
    List<UndoCommand*> undoStack;
    List<UndoCommand*> redoStack;
    
    void push(UndoCommand* cmd) {
        cmd->execute();
        
        // Try to merge with top of undo stack (command compression)
        if (!undoStack.empty() && undoStack.top()->mergeWith(cmd)) {
            delete cmd; // Merged into existing command
        } else {
            undoStack.push(cmd);
        }
        
        // Clear redo stack — new action invalidates redo history
        redoStack.clear();
    }
    
    void undo() {
        if (undoStack.empty()) return;
        UndoCommand* cmd = undoStack.pop();
        cmd->undo();
        redoStack.push(cmd);
    }
    
    void redo() {
        if (redoStack.empty()) return;
        UndoCommand* cmd = redoStack.pop();
        cmd->execute();
        undoStack.push(cmd);
    }
};
```

## 11.2 Stroke Undo (Non-Invertible Operations)

**Critical**: Paint strokes are NON-INVERTIBLE. You cannot mathematically reverse a brush stroke. Two approaches:

### Approach A: Snapshot Before
```
class StrokeCommand : UndoCommand {
    // Store "before" state of all affected tiles
    Map<TileCoord, Tile> beforeSnapshots;
    Map<TileCoord, Tile> afterSnapshots;
    
    void execute() {
        // Before painting: snapshot all tiles that will be touched
        for each tile in strokeBounds:
            beforeSnapshots[tile.coord] = tile.clone();
        
        // Paint the stroke...
        
        // After painting: snapshot the results
        for each modified tile:
            afterSnapshots[tile.coord] = tile.clone();
    }
    
    void undo() {
        // Restore all tiles to before state
        for (coord, tile) in beforeSnapshots:
            tileManager.setTile(coord, tile);
    }
};
```

### Approach B: Diff-Based (Patent US9129416 technique)
```
class StrokeCommand : UndoCommand {
    // Store only the DIFFERENCE between before and after
    Map<TileCoord, TileDiff> diffs;
    
    void recordDiff(TileCoord coord, Tile before, Tile after) {
        // Compute XOR or delta between before and after
        // Store compressed diff (much smaller than full tile snapshots)
        diffs[coord] = computeDiff(before, after);
    }
    
    void undo() {
        for (coord, diff) in diffs:
            tileManager.getTile(coord).applyReverseDiff(diff);
    }
};
```

## 11.3 Command Merging

For continuous operations (like dragging a slider), merge sequential commands:

```
class OpacityChangeCommand : UndoCommand {
    LayerID layer;
    float oldOpacity, newOpacity;
    
    bool mergeWith(UndoCommand* other) {
        if (auto* o = dynamic_cast<OpacityChangeCommand*>(other)) {
            if (o->layer == this->layer) {
                this->newOpacity = o->newOpacity; // Keep latest value
                return true; // Merged
            }
        }
        return false;
    }
};
```

---

# 12. TABLET INPUT SYSTEM

## 12.1 Dual API Support

**Support BOTH WinTab and Windows Ink** for maximum device compatibility:

```
struct TabletEvent {
    Point position;           // Cursor position
    float pressure;           // 0.0–1.0 (tip pressure)
    float tiltX, tiltY;      // -90 to +90 degrees (altitude/azimuth)
    float rotation;           // 0–360 degrees (Art Pen twist, barrel rotation)
    float tangentialPressure; // -1.0 to 1.0 (airbrush wheel)
    TabletDeviceType device;  // Pen, eraser, airbrush, mouse
    int64_t penID;           // Unique pen identifier (for multi-pen support)
};
```

### WinTab API
- Legacy Wacom API; supports all advanced features
- Must query capability packets to determine which features are available
- Returns: pressure, altitude, azimuth, tangential pressure, pen ID, twist

### Windows Ink (Pointer API)
- Modern API; some devices (HP Tilt Pen, N-trig/Microsoft Pen Protocol) ONLY support Windows Ink
- Uses WM_POINTER messages on Windows 8+
- Supports: pressure, X/Y tilt, pen type
- May not support: tangential pressure, barrel rotation (device-dependent)

### Decision Logic
```
function initTabletInput() {
    if (wintabDriverAvailable() && userPreference != FORCE_WINDOWS_INK) {
        useWinTab(); // Preferred for Wacom devices
    } else {
        useWindowsInk(); // Fallback / required for some devices
    }
    // Allow user to toggle in preferences
}
```

## 12.2 Pressure Curve

Allow user-customizable pressure response curve:

```
struct PressureCurve {
    // Cubic Bezier control points defining the mapping curve
    // Input (x-axis): raw pressure 0..1
    // Output (y-axis): effective pressure 0..1
    Point controlPoints[4]; // P0=(0,0), P1, P2, P3=(1,1)
    
    float apply(float rawPressure) {
        return cubicBezierEvaluate(controlPoints, rawPressure);
    }
};
```

---

# 13. DRAWING ASSISTANTS & RULERS

## 13.1 Assistant Types

```
enum AssistantType {
    RULER,              // Straight line guide
    INFINITE_RULER,     // Line extending infinitely in both directions
    PARALLEL_RULER,     // Multiple parallel lines
    VANISHING_POINT,    // Single VP — multiple VPs combined for perspective
    ELLIPSE,            // Elliptical guide
    SPLINE,             // Curved guide using control points
    CONCENTRIC_CIRCLE,  // Circles radiating from center
    FOCUS_LINE,         // Lines radiating from a point (speed lines)
};
```

## 13.2 Perspective System

Build perspective from individual vanishing points (Krita approach — more flexible):

```
class VanishingPointAssistant {
    Point vanishingPoint; // The VP position (can be off-canvas)
    
    // Snapping: project pen position onto the nearest line through VP
    Point snap(Point penPos) {
        // Calculate the line from VP through penPos
        // Return the projected point along that line
        Vector dir = normalize(penPos - vanishingPoint);
        return vanishingPoint + dir * distance(vanishingPoint, penPos);
    }
};

// Perspective setup patterns:
// 1-Point Perspective = 1 VP + 2 Parallel Rulers (horizontal + vertical)
// 2-Point Perspective = 2 VPs + 1 Parallel Ruler (vertical)
// 3-Point Perspective = 3 VPs (no parallel rulers needed)
```

### CSP Perspective Ruler Features
- 1-point, 2-point, 3-point, fisheye perspective presets
- Incremental VP addition (1→2→3 point)
- Eye level (horizon line) guide
- Perspective ruler syncs with 3D layers (ruler moves with 3D camera angle)
- Shape tools can snap to perspective guides via "Able to snap" correction

## 13.3 Symmetry Ruler

```
class SymmetryRuler {
    Point center;              // Center of symmetry
    float angle;               // Axis rotation
    int numberOfLines;         // How many axes (2 = standard mirror, 4+ = mandala)
    bool lineSymmetry;         // true = mirror, false = rotational only
    
    List<Point> getSymmetricPoints(Point input) {
        List<Point> results;
        float sliceAngle = 360.0 / numberOfLines;
        
        for (int i = 0; i < numberOfLines; i++) {
            float a = angle + sliceAngle * i;
            Point rotated = rotateAround(input, center, a);
            results.add(rotated);
            
            if (lineSymmetry) {
                // Also mirror across this axis
                Point mirrored = mirrorAcrossLine(input, center, a);
                results.add(mirrored);
            }
        }
        return results;
    }
};
```

## 13.4 Snapping System

```
class SnappingManager {
    List<Assistant*> activeAssistants;
    float snappingStrength; // 0.0 (no snap) to 1.0 (full snap)
    
    Point snapPoint(Point raw) {
        // Find nearest snap target from all active assistants
        Point bestSnap = raw;
        float bestDist = INF;
        
        for (Assistant* a : activeAssistants) {
            Point snapped = a->snap(raw);
            float dist = distance(raw, snapped);
            if (dist < bestDist) {
                bestDist = dist;
                bestSnap = snapped;
            }
        }
        
        // Interpolate based on snapping strength
        return lerp(raw, bestSnap, snappingStrength);
    }
};
```

## 13.5 Additional Ruler Types (CSP Full Set)

- **Linear Ruler**: Straight line
- **Curve Ruler**: Bezier/spline curves (polyline and quadratic Bezier modes)
- **Figure Ruler**: Shape guides (rectangle, ellipse, polygon)
- **Ruler Pen**: Creates a ruler from a freehand stroke
- **Parallel Ruler**: All strokes drawn parallel to the guide
- **Parallel Curve Ruler**: Curved parallel guides

---

# 14. TEXT & BALLOON TOOLS

## 14.1 Text Engine

Use an **SVG text layout engine** (custom-built, as Krita does):

```
struct TextLayer {
    string content;             // The text content (rich text)
    List<TextRun> runs;        // Styled segments
    Rect boundingBox;          // Text frame rectangle
    bool wrapAtFrame;          // CSP v2.0+: wrap text at frame boundary
    
    // Rendering: use system font rasterizer (FreeType/DirectWrite/CoreText)
    // Text is vector until committed (then rasterized to pixels)
};

struct TextRun {
    int startIndex, endIndex;
    string fontFamily;
    float fontSize;
    Color color;
    bool bold, italic, underline, strikethrough;
    float letterSpacing;
    float lineHeight;
};
```

## 14.2 Rendering Approach

```
// Use QPainter (or platform equivalent) for text/vector rendering
// Considered Pango but it's coupled to Cairo painting engine
// Rich text styling: fonts, bold, italic, color, size per character

// Three rendering modes (like Paint.NET):
// 1. Smooth (antialiased)
// 2. Smooth with no hinting
// 3. Aliased (pixel-perfect for pixel art)

// Support colored fonts (e.g., Segoe UI Emoji, Noto Color Emoji)
```

## 14.3 Manga Balloon Tools (CSP-Style)

```
enum BalloonType {
    ELLIPSE_BALLOON,    // Standard speech bubble
    SPLINE_BALLOON,     // Custom shape via control points
    THOUGHT_BALLOON,    // Cloud-shaped
    SHOUT_BALLOON,      // Spiky/explosion shape
    FLASH_BALLOON,      // Angular/dramatic
};

struct Balloon {
    BalloonType type;
    List<Point> controlPoints;  // Shape definition
    float lineWidth;
    Color lineColor;
    Color fillColor;
    
    // Tail (connector to speaking character)
    struct Tail {
        Point start;     // On balloon edge
        Point end;       // Points toward character
        float width;     // Tail width at base
        TailStyle style; // Straight, curved, zigzag
    };
    List<Tail> tails;
    
    // Text inside balloon
    TextLayer* text;
    
    // Connected balloons: link multiple balloons together
    List<Balloon*> connected;
};
```

## 14.4 Object Selection

Text, balloons, and tails are individually selectable via an Object tool (like CSP's Object sub-tool). Each element can be moved, resized, and edited independently.

---

# 15. ANIMATION SYSTEM

## 15.1 Timeline Architecture

```
struct AnimationTimeline {
    int fps;                      // Frames per second (default: 24)
    int totalFrames;
    
    List<AnimationFolder> folders; // Each folder is an animation layer group
};

struct AnimationFolder {
    string name;
    List<Cel> cels;              // The actual frames (keyframes)
    
    // A cel can be assigned to multiple timeline positions (cel reuse)
    Map<int, Cel*> frameMapping; // frame number → cel
};

struct Cel {
    Layer* content;              // The drawing for this frame
    int duration;                // How many frames this cel holds
    string label;                // User label (key drawing, inbetween, etc.)
};
```

## 15.2 Two Animation Techniques

1. **Frame-by-Frame**: Each cel is a unique drawing. Traditional animation workflow.
2. **Keyframe Animation**: Set keyframes for position/rotation/scale/opacity, interpolate between them.

```
struct Keyframe {
    int frame;
    float value;
    InterpolationCurve curve; // Linear, ease-in, ease-out, cubic bezier
};

struct KeyframeTrack {
    string property; // "position.x", "rotation", "opacity", etc.
    List<Keyframe> keyframes;
    
    float evaluate(int frame) {
        // Find surrounding keyframes and interpolate
        Keyframe prev = findPrevious(frame);
        Keyframe next = findNext(frame);
        float t = (frame - prev.frame) / (float)(next.frame - prev.frame);
        return interpolate(prev.value, next.value, t, prev.curve);
    }
};
```

## 15.3 Onion Skin

```
struct OnionSkin {
    bool enabled;
    int previousFrames;    // How many previous cels to show
    int nextFrames;        // How many next cels to show
    Color previousColor;   // Tint color for previous frames (default: red)
    Color nextColor;       // Tint color for next frames (default: green)
    float opacityFalloff;  // Opacity decreases for frames further away
    
    // Render: overlay previous/next cels with tint and reduced opacity
};
```

## 15.4 Light Table

A more flexible reference system than onion skin:

```
struct LightTable {
    // Freely reference ANY specific frame, not just adjacent ones
    List<LightTableEntry> entries;
};

struct LightTableEntry {
    Cel* referenceCel;     // Which frame to show
    float opacity;
    Color tint;
    bool flipHorizontal;   // Can flip reference for symmetry checking
};
```

## 15.5 Graph Editor

For keyframe interpolation curves:

```
struct GraphEditor {
    // Displays keyframe values over time as a curve
    // User can edit Bezier handles on each keyframe
    // Controls easing (ease-in, ease-out, bounce, elastic, etc.)
    
    // Camera movement also uses keyframes:
    KeyframeTrack cameraX, cameraY, cameraZoom, cameraRotation;
};
```

---

# 16. REFERENCE IMAGE TOOL

## 16.1 Architecture

Reference images are **non-layer objects** that exist in the view, not in the document pixel data:

```
struct ReferenceImage {
    Image* sourceImage;
    Point position;        // On canvas
    float scale;
    float rotation;
    float opacity;         // 0.0–1.0
    float saturation;      // 0.0 (grayscale) to 1.0 (full color)
    bool keepAspectRatio;
    
    // Storage options:
    enum Storage { EMBEDDED, LINKED_EXTERNAL };
    Storage storageMode;
    string externalPath;   // If LINKED_EXTERNAL
    
    // Behavior:
    // - Zooms and pans with canvas (part of canvas coordinate space)
    // - NOT on undo/redo stack
    // - Not included in export
};
```

## 16.2 Desired Features

- **Pin to viewport**: Reference stays fixed on screen regardless of canvas zoom/pan/rotate (like a floating palette)
- **Pin to canvas**: Reference moves with the canvas (default)
- **Crop**: Crop the reference image without affecting source
- **Color picker from reference**: Sample colors from the reference image
- Render as QPainter decorations (draw after the canvas tiles but before UI)

---

# 17. FILE FORMATS

## 17.1 Native Format (.npa — Nephi Paint Archive)

Design as a ZIP archive containing structured files (like .kra and .ora):

```
example.npa (ZIP file)
 ├── mimetype              # "application/x-nephi-paint" (STORED, no compression)
 ├── document.xml          # Document metadata (canvas size, DPI, color profile)
 ├── stack.xml             # Layer stack structure (hierarchy, blend modes, opacity)
 ├── layers/
 │   ├── layer0.png        # Each layer stored as PNG (lossless)
 │   ├── layer1.png
 │   ├── layer0_mask.png   # Layer masks
 │   └── ...
 ├── animation/
 │   ├── timeline.xml      # Animation timeline data
 │   └── ...
 ├── brushes/              # Embedded brush presets used in document
 ├── mergedimage.png       # Flattened preview (for quick thumbnailing)
 └── thumbnail.png         # 256×256 preview thumbnail
```

## 17.2 PSD Import/Export

PSD format has 5 major sections:
1. **File Header**: Signature, version, channels, dimensions, bit depth, color mode
2. **Color Mode Data**: Palette data for indexed color
3. **Image Resources**: Print settings, thumbnails, ICC profiles, slices
4. **Layer and Mask Information**: Layer records, channel image data, blend modes
5. **Image Data**: Flattened composite image

Key constraints:
- Big-endian byte order
- Max 30,000 × 30,000 pixels, 2GB limit (PSD); PSB format for larger
- Use library: **ag-psd** (TypeScript) or **psd-tools** (Python) for parsing

3-stage processing: Reading → Decoding → Compositing

## 17.3 OpenRaster (.ora) Import/Export

Open exchange format for layered images:

```
example.ora (ZIP file)
 ├── mimetype              # "image/openraster" (STORED, no compression)
 ├── stack.xml             # Layer stack XML
 ├── data/
 │   ├── layer0.png        # Layers as PNG
 │   └── ...
 ├── mergedimage.png       # Flattened composite
 └── Thumbnails/
     └── thumbnail.png
```

Supported by: Krita, GIMP, MyPaint, and others.

## 17.4 Standard Image Export

Support: PNG, JPEG, TIFF, WebP, BMP, TGA

---

# 18. BRUSH PRESET SERIALIZATION

## 18.1 Brush Preset File Format

Design brush presets as a container format similar to Krita's KPP:

```
// KPP format = PNG file with XML metadata in iTXT chunk
// Our format: JSON + embedded images in ZIP container

example.brush (ZIP file)
 ├── preset.json           # All brush parameters
 ├── preview.png           # 200×200 preview thumbnail
 ├── tip.png              # Brush tip image (if custom)
 ├── texture.png          # Texture pattern (if applicable)
 └── metadata.json        # Author, tags, description
```

### preset.json structure:
```json
{
    "name": "Soft Round Pressure",
    "engine": "pixel",
    "version": 1,
    "tip": {
        "type": "round_auto",
        "diameter": 40,
        "hardness": 0.7,
        "spacing": 0.15,
        "roundness": 1.0,
        "angle": 0
    },
    "dynamics": {
        "sizeByPressure": {"enabled": true, "curve": [[0,0.3],[0.5,0.7],[1,1]]},
        "opacityByPressure": {"enabled": true, "curve": [[0,0],[1,1]]},
        "flowByPressure": {"enabled": false},
        "rotationByDirection": {"enabled": false},
        "scatterAmount": 0,
        "jitter": {"size": 0, "opacity": 0, "hue": 0, "sat": 0, "val": 0}
    },
    "paint": {
        "opacity": 1.0,
        "flow": 1.0,
        "blendMode": "normal",
        "amountOfPaint": 100,
        "densityOfPaint": 100,
        "brushDensity": 100
    },
    "texture": null,
    "dualBrush": null,
    "stabilizer": {"type": "none", "strength": 0}
}
```

## 18.2 Resource Management

```
struct ResourceManager {
    // Resource types:
    // - Brush Presets (.brush)
    // - Brush Tips (.png, .gbr, .gih)
    // - Patterns (.png)
    // - Gradients (.ggr, .svg, .kgr)
    // - Palettes (.gpl, .kpl, .aco, .act)
    // - Workspaces (UI layouts)
    
    // Bundle system: .bundle = ZIP + manifest for distributing sets
    
    // Tag system: each resource can have multiple tags for organization
    // Favorites: quick access to frequently used presets
};
```

---

# 19. PERFORMANCE: SIMD & MULTITHREADING

## 19.1 SIMD Optimization

Use **XSIMD library** for cross-platform SIMD:

```
// AVX: 8 floats in parallel (256-bit registers) — 8 physical pipelines
// SSE: 4 floats in parallel (128-bit registers)

#include <xsimd/xsimd.hpp>

// Example: Multiply blend mode — 8 pixels at once with AVX
void multiplyBlend_SIMD(float* dst, const float* src, int count) {
    using batch_type = xsimd::batch<float>;
    constexpr int simdWidth = batch_type::size; // 8 for AVX, 4 for SSE
    
    // Allocate aligned buffers
    float* alignedDst = xsimd::vector_aligned_malloc<float>(count);
    float* alignedSrc = xsimd::vector_aligned_malloc<float>(count);
    
    // Process simdWidth elements at a time
    int i = 0;
    for (; i + simdWidth <= count; i += simdWidth) {
        auto vDst = batch_type::load_aligned(&alignedDst[i]);
        auto vSrc = batch_type::load_aligned(&alignedSrc[i]);
        auto result = vDst * vSrc; // 8 multiplies in one instruction
        result.store_aligned(&alignedDst[i]);
    }
    
    // Handle remainder
    for (; i < count; i++) {
        alignedDst[i] *= alignedSrc[i];
    }
}
```

### Critical SIMD Rules:
1. **Data alignment**: Buffers must be aligned to 128-bit (SSE) or 256-bit (AVX) boundaries
2. **Fixed-size chunks**: Process 4 (SSE) or 8 (AVX) elements at a time
3. **Don't mix x87 FPU and SIMD**: Causes inconsistent rounding results
4. **Avoid C standard library math functions**: They may internally use x87 FPU — use SIMD math equivalents

### Key Operations to SIMD-Optimize:
- Brush dab generation (alpha mask computation)
- All blending mode pixel operations
- Tile compositing
- Color space conversions

## 19.2 Multithreading Architecture

### Lock-Free Tile Hash Table
```
// Based on Krita's GSoC 2018 implementation
// Replace blocking hash table with lock-free hash table
// 55 commits to merge — significant engineering effort

class LockFreeTileHashTable {
    // Use atomic compare-and-swap for thread-safe access
    // No mutexes — eliminates lock contention
    atomic<Entry*> buckets[BUCKET_COUNT];
    
    Tile* get(uint64_t key) {
        // Lock-free lookup
    }
    
    void set(uint64_t key, Tile* tile) {
        // Lock-free insert/update using CAS
    }
};
```

### Parallel OpenGL Tile Upload
```
// OpenGL tile conversion parallelized with QtConcurrent::blockingMap
// 8K canvas: 9 seconds → <1 second for first render

void uploadDirtyTiles(List<TileCoord> dirty) {
    // Convert tile pixel format in parallel (CPU)
    parallelMap(dirty, [](TileCoord tc) {
        convertTileToGPUFormat(tc); // e.g., RGBA8 → GPU texture format
    });
    
    // Upload to GPU (must be on GL thread, but data already prepared)
    for (TileCoord tc : dirty) {
        glTexSubImage2D(..., convertedData[tc]);
    }
}
```

### Threading Warnings:
- **Brush stroke IS sequential** — each dab depends on previous state
- Compositing and merging CAN be parallelized
- Too many threads can HURT performance (thread contention) — benchmark and tune
- Use QRunnable-based tasks that pull extra tasks from scheduler to avoid thread sleep

---

# 20. GPU ACCELERATION

## 20.1 Architecture

CPU handles brush computation, GPU handles display — these run in parallel:

```
┌─────────────────────┐     ┌─────────────────────┐
│       CPU            │     │        GPU           │
│                      │     │                      │
│  Brush engine        │     │  Canvas rendering    │
│  SIMD compositing    │────▶│  Zoom/Pan/Rotate     │
│  Tile management     │     │  Trilinear filtering │
│  Undo/redo           │     │  Color management    │
│                      │     │  (shader-based)      │
└─────────────────────┘     └─────────────────────┘
```

## 20.2 Display Pipeline

```
// Use OpenGL (cross-platform), with Vulkan/Metal optional backends
// Qt's QRhi abstraction supports: OpenGL, Vulkan, Metal, Direct3D

// Canvas rendered as textured quads:
// 1. Dirty tiles composited on CPU → uploaded as GL textures
// 2. View transform (zoom/rotate/pan) applied via projection matrix
// 3. Trilinear filtering for smooth scaling at non-integer zoom
// 4. Color management applied in fragment shader:

// Fragment shader pseudocode:
uniform sampler2D tileTexture;
uniform sampler3D iccLUT;  // 3D LUT for ICC color transform

void main() {
    vec4 color = texture(tileTexture, texCoord);
    // Apply ICC profile conversion via 3D LUT
    color.rgb = texture(iccLUT, color.rgb).rgb;
    // Apply canvas opacity, checkerboard for transparency, etc.
    fragColor = color;
}
```

## 20.3 Performance: 2–10x Improvement

Qt Canvas Painter (new hardware-accelerated 2D API using QRhi abstraction):
- 2–10x performance improvement over software QPainter
- Supports OpenGL, Vulkan, Metal, Direct3D backends

---

# 21. CANVAS NAVIGATION

## 21.1 Zoom

```
struct ZoomController {
    float zoomLevel;       // 1.0 = 100%
    float minZoom = 0.01;  // 1%
    float maxZoom = 64.0;  // 6400%
    Point zoomCenter;      // Zoom towards cursor position
    
    // Zoom steps: standard increments
    float[] zoomSteps = {0.125, 0.25, 0.33, 0.5, 0.67, 1.0, 1.5, 2.0, 3.0, 4.0, 8.0, 16.0};
    
    // Fit modes:
    enum FitMode { FIT_PAGE, FIT_WIDTH, FIT_HEIGHT, ACTUAL_PIXELS };
    
    void zoomToPoint(float newZoom, Point screenPos) {
        // Keep the document point under the cursor stationary
        Point docPoint = screenToDocument(screenPos);
        zoomLevel = clamp(newZoom, minZoom, maxZoom);
        // Adjust pan so docPoint stays at screenPos
        panOffset = screenPos - docPoint * zoomLevel;
    }
};
```

## 21.2 Pan

```
// Smooth panning via:
// 1. Middle mouse button drag
// 2. Spacebar + left drag
// 3. Touch gesture (two-finger drag)
// 4. Scrollbars

// Document offset snaps to device pixels for crisp rendering at 100% zoom
```

## 21.3 Rotation

```
struct CanvasRotation {
    float angle;           // Current rotation in degrees
    
    // Snap angles: 0, 90, 180, 270 (snap when close)
    float snapThreshold = 2.0; // degrees
    
    // Rotation gesture: Ctrl + middle drag, or dedicated shortcut
    
    void rotate(float delta) {
        angle += delta;
        // Normalize to 0–360
        angle = fmod(angle + 360, 360);
        
        // Snap to nearest right angle if within threshold
        for (float snap : {0, 90, 180, 270}) {
            if (abs(angle - snap) < snapThreshold) {
                angle = snap;
                break;
            }
        }
    }
    
    void resetRotation() { angle = 0; }
};
```

## 21.4 Mirror (Flip View)

```
// Horizontal/vertical flip of the canvas VIEW (not the actual pixels)
// Essential for artists to check proportions and symmetry

bool mirrorHorizontal = false;
bool mirrorVertical = false;

// Applied in view transform matrix:
float mx = mirrorHorizontal ? -1.0 : 1.0;
float my = mirrorVertical ? -1.0 : 1.0;
viewMatrix *= scale(mx, my);
```

## 21.5 Wraparound Mode

Canvas tiles seamlessly at all edges — useful for creating tileable textures/patterns:

```
// In wraparound mode, the canvas repeats infinitely
// Painting near the edge wraps to the opposite side
// Rendering shows the canvas repeated in a 3×3 grid
```

---

# 22. UI/UX FRAMEWORK

## 22.1 CSP-Inspired Interface Layout

```
┌────────────────────────────────────────────────────────────────┐
│  Menu Bar  (File, Edit, Layer, Selection, View, Filter, etc.) │
├─────────┬────────────────────────────────────────┬─────────────┤
│         │                                        │             │
│  Tool   │                                        │  Properties │
│  Box    │            CANVAS                      │  Panel      │
│         │                                        │             │
│         │                                        │  Layer      │
│  Sub    │                                        │  Panel      │
│  Tool   │                                        │             │
│  Detail │                                        │  Color      │
│         │                                        │  Picker     │
│         │                                        │             │
│         │                                        │  Navigator  │
├─────────┴────────────────────────────────────────┴─────────────┤
│  Timeline (Animation)  |  Status Bar                           │
└────────────────────────────────────────────────────────────────┘
```

## 22.2 Key UI Components

### Tool Box
- Brush, Eraser, Fill, Gradient, Selection tools, Transform, Text, Ruler/Assistant tools
- Each tool has Sub-Tools (variants/presets)

### Sub Tool Detail Panel
- Shows all parameters for the currently selected tool variant
- Collapsible sections: Brush Size, Ink, Anti-aliasing, Brush Shape, Spraying Effect, Stroke, Texture, etc.

### Color Picker
- Color wheel + value slider (HSV)
- RGB/HSV/HEX input
- Foreground/Background color swap
- Recent colors palette
- Intermediate color palette (for mixing)

### Layer Panel
- Layer list with thumbnails
- Blend mode dropdown
- Opacity slider
- Visibility toggle, lock toggles
- Add/Delete/Duplicate/Merge buttons
- Drag to reorder
- Layer mask indicator
- Clipping group indicator

### Navigator Panel
- Mini canvas preview
- Zoom slider
- Rotation control

### Properties Panel
- Context-sensitive: shows properties of the selected tool/layer/object

## 22.3 Docking System

All panels should be dockable, undockable, and rearrangeable:

```
struct DockingSystem {
    // Panels can be:
    // - Docked to any edge of the main window
    // - Stacked as tabs within a dock area
    // - Floating as independent windows
    // - Hidden/shown via View menu
    
    // Workspace presets: save/load UI layouts
    // e.g., "Illustration", "Manga", "Animation", "Minimal"
};
```

## 22.4 Keyboard Shortcuts & Modifiers

- Brush size: `[` / `]` or Ctrl+drag
- Brush opacity: Number keys (1=10%, 5=50%, 0=100%)
- Zoom: Ctrl+mousewheel, Ctrl+`+`/`-`
- Pan: Space+drag, middle mouse drag
- Rotate canvas: Shift+middle drag
- Undo/Redo: Ctrl+Z / Ctrl+Shift+Z
- Mirror view: `M`
- Color picker: Alt+click (temporary while held)
- Foreground/Background swap: `X`
- Reset foreground/background: `D`

All shortcuts should be customizable in preferences.

---

# APPENDIX A: TECHNOLOGY STACK RECOMMENDATIONS

## Rendering
- **C++ or Rust** core for performance-critical code (brush engine, compositing, tile manager)
- **XSIMD** library for cross-platform SIMD
- **OpenGL 3.3+** for canvas display (with Vulkan/Metal optional)
- **Qt 6** for cross-platform UI framework (or custom if preferred)

## Libraries
- **Little CMS (LCMS)**: ICC color management
- **FreeType**: Font rasterization
- **libpng, libjpeg-turbo, libtiff**: Image I/O
- **zlib**: ZIP archive handling (for file formats)
- **ag-psd** or **psd-tools**: PSD file parsing

## Platform APIs
- **WinTab + Windows Ink**: Tablet input (Windows)
- **NSEvent**: Tablet input (macOS)
- **libinput**: Tablet input (Linux)

## Build System
- **CMake**: Cross-platform build configuration

---

# APPENDIX B: IMPLEMENTATION PRIORITY ORDER

**Phase 1: Foundation**
1. Tile manager with lock-free hash table
2. Basic layer system (raster layers, opacity, visibility)
3. Canvas display with OpenGL (zoom, pan)
4. Basic brush engine (round auto-brush, stamped stroke)
5. Tablet input (pressure, tilt)
6. Undo/redo system
7. File save/load (native format)

**Phase 2: Core Features**
8. All blending modes
9. Layer masks, clipping groups
10. Selection tools (rect, ellipse, freehand, magic wand)
11. Transform tools (free, perspective)
12. Color picker and palette
13. Stroke stabilization
14. Brush presets and serialization

**Phase 3: Professional Features**
15. Color smudge engine
16. Multi-engine brush architecture
17. Drawing assistants and perspective rulers
18. Symmetry ruler
19. Text tool
20. PSD import/export
21. Canvas rotation, mirror view
22. SIMD optimization pass

**Phase 4: Advanced Features**
23. Vector layers
24. Animation timeline, onion skin, light table
25. Manga balloon tools
26. Reference image tool
27. Color management (ICC profiles, HDR)
28. Mesh/Cage/Liquify transform
29. Colorize mask
30. Resource management and brush bundles

---

*End of Technical Specification*
*Compiled for Codex implementation by Claude — commissioned by Nephi (nephillius)*
