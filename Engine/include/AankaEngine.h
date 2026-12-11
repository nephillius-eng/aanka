#ifndef AANKA_ENGINE_H
#define AANKA_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float r, g, b, a;
} AankaRGBA;

#define AANKA_NORMAL 0
#define AANKA_DISSOLVE 1
#define AANKA_PASSTHROUGH 2
#define AANKA_DARKEN 3
#define AANKA_MULTIPLY 4
#define AANKA_COLOR_BURN 5
#define AANKA_LINEAR_BURN 6
#define AANKA_DARKER 7
#define AANKA_LIGHTEN 8
#define AANKA_SCREEN 9
#define AANKA_COLOR_DODGE 10
#define AANKA_LINEAR_DODGE 11
#define AANKA_LIGHTER 12
#define AANKA_OVERLAY 13
#define AANKA_SOFT_LIGHT 14
#define AANKA_HARD_LIGHT 15
#define AANKA_VIVID_LIGHT 16
#define AANKA_LINEAR_LIGHT 17
#define AANKA_PIN_LIGHT 18
#define AANKA_HARD_MIX 19
#define AANKA_DIFFERENCE 20
#define AANKA_EXCLUSION 21
#define AANKA_SUBTRACT 22
#define AANKA_DIVIDE 23
#define AANKA_HUE 24
#define AANKA_SATURATION 25
#define AANKA_COLOR 26
#define AANKA_LUMINOSITY 27

// Color buffers use normalized premultiplied RGBA.
AankaRGBA aanka_composite_pixel(AankaRGBA source, AankaRGBA backdrop, int32_t mode);

// mask and clipping coverage are optional. If supplied, each contains width * height samples.
// output_alpha receives the layer's effective alpha before compositing.
void aanka_composite_tile(const AankaRGBA *source, AankaRGBA *backdrop, size_t width, size_t height,
                          const float *mask, const float *clipping, float *output_alpha,
                          float opacity, int32_t mode, int32_t x, int32_t y);
void aanka_mix_group(const AankaRGBA *prior, AankaRGBA *result, size_t count,
                     const float *mask, const float *clipping, float opacity);
void aanka_tile_alpha(const AankaRGBA *pixels, float *alpha, size_t count,
                      const float *mask, float opacity);
bool aanka_encode_tile(const AankaRGBA *pixels, size_t count, void *channels, bool wide);

#define AANKA_ADJUST_BRIGHTNESS_CONTRAST 0
#define AANKA_ADJUST_LEVELS 1
#define AANKA_ADJUST_HUE_SATURATION 2
#define AANKA_ADJUST_GRAYSCALE 3
#define AANKA_ADJUST_INVERT 4
#define AANKA_ADJUST_CURVE 5

typedef struct {
    int32_t kind;
    float first, second, third;
} AankaAdjustment;

// A correction transforms the straight color while retaining the accumulated alpha.
// Curve adjustments use a normalized transfer table. Other modes accept NULL and zero points.
void aanka_adjust_tile(AankaRGBA *pixels, size_t count, const float *mask, float opacity,
                       AankaAdjustment adjustment, const float *curve, size_t curve_points);

typedef struct {
    double x, y, pressure, time;
} AankaStrokeSample;

typedef struct {
    double x, y;
} AankaPoint;

typedef struct {
    uint16_t r, g, b, a;
} AankaRGBA16;

typedef struct {
    AankaPoint start, end;
    AankaRGBA foreground, background;
    bool radial;
} AankaGradient;

AankaRGBA aanka_gradient_sample(AankaGradient gradient, double x, double y);
void aanka_render_gradient(AankaGradient gradient, int32_t x, int32_t y,
                           size_t width, size_t height, AankaRGBA *pixels);
AankaRGBA aanka_mix_pigment(AankaRGBA first, AankaRGBA second, float amount);
AankaRGBA16 aanka_paint_pixel(AankaRGBA16 under, AankaRGBA color, float opacity, bool alpha_lock);

#define AANKA_DAB_CRISP 0
#define AANKA_DAB_STANDARD 1
#define AANKA_DAB_SMOOTH 2
#define AANKA_DAB_ROUND 0
#define AANKA_DAB_WASH 1
#define AANKA_DAB_MARKER 2
#define AANKA_DAB_PENCIL 3
#define AANKA_DAB_SQUARE 4

typedef struct {
    double a, b, c, d, tx, ty;
} AankaAffine;

typedef struct {
    AankaPoint center;
    double radius, cosine, sine, roundness, hardness;
    int32_t edge, style;
    AankaAffine inverse;
} AankaDab;

typedef struct {
    const uint16_t *samples;
    int32_t width, height;
    double roundness;
    bool flip_x, flip_y;
} AankaBrushTip;

// The caller owns the coverage array and any optional tip samples.
void aanka_sample_dab(AankaDab dab, AankaBrushTip tip, int32_t left, int32_t top,
                      size_t width, size_t height, double *coverage);

#define AANKA_STABILIZER_NONE 0
#define AANKA_STABILIZER_EXPONENTIAL 1
#define AANKA_STABILIZER_STRING 2
#define AANKA_STABILIZER_AVERAGE 3
#define AANKA_STABILIZER_INERTIA 4
#define AANKA_SPEED_FIXED 0
#define AANKA_SPEED_STEADY 1
#define AANKA_SPEED_RESPONSIVE 2

typedef struct {
    AankaStrokeSample last, raw;
    AankaPoint velocity;
    AankaPoint points[25];
    size_t point_count;
    double speed;
} AankaStrokeFilter;

typedef struct {
    int32_t kind, speed_mode;
    double strength, pressure_strength, diameter;
    bool preserve_corners;
} AankaStabilization;

void aanka_stroke_begin(AankaStrokeFilter *filter, AankaStrokeSample start);
AankaStrokeSample aanka_stroke_update(AankaStrokeFilter *filter, AankaStrokeSample raw,
                                     AankaStabilization options, bool final);

typedef struct {
    double x, y, width, height;
} AankaRect;

typedef struct AankaTransform AankaTransform;

// Four row-major corners create a projective map. Nine points create a 2×2 bilinear mesh.
AankaTransform *aanka_transform_create(AankaRect source, const AankaPoint *controls, size_t count);
bool aanka_transform_inverse(const AankaTransform *transform, AankaPoint point, AankaPoint *mapped);
void aanka_transform_destroy(AankaTransform *transform);

#define AANKA_SELECTION_TILE_SIDE 64

// Callbacks run synchronously. Source pixels use premultiplied 16-bit RGBA.
// Return false from the reader for a transparent tile. The writer receives byte coverage.
typedef bool (*AankaReadSelectionTile)(void *context, int32_t tile_x, int32_t tile_y, uint16_t *pixels);
typedef void (*AankaWriteSelectionTile)(void *context, int32_t tile_x, int32_t tile_y, const uint8_t *coverage);

bool aanka_select_color(int32_t width, int32_t height, int32_t x, int32_t y, uint16_t threshold,
                        bool contiguous, void *context, AankaReadSelectionTile read, AankaWriteSelectionTile write);

#ifdef __cplusplus
}
#endif
#endif
