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
    double x, y, pressure, tilt_x, tilt_y, time;
} AankaPenPoint;

typedef struct {
    int64_t device;
    AankaPenPoint last;
    uint64_t count;
    double low, high, tilt_peak;
    bool active, has_last;
} AankaTabletContact;

AankaPenPoint aanka_normalize_pen(AankaPenPoint sample);
bool aanka_associate_pen(AankaPenPoint sample, AankaPoint position, double time, double tolerance);
void aanka_tablet_begin(AankaTabletContact *state, int64_t device, AankaPenPoint sample);
bool aanka_tablet_advance(AankaTabletContact *state, int64_t device, AankaPenPoint sample);
void aanka_tablet_end(AankaTabletContact *state);
void aanka_tablet_reset_readings(AankaTabletContact *state);

#define AANKA_INPUT_PRESSURE 1
#define AANKA_INPUT_TILT 2
#define AANKA_INPUT_VELOCITY 3
#define AANKA_INPUT_DIRECTION 4
#define AANKA_INPUT_RANDOM 5

typedef struct {
    uint64_t sequence;
    double pressure, tilt_x, tilt_y, velocity;
    AankaPoint direction;
} AankaInputDynamics;

double aanka_transfer_curve(const AankaPoint *points, size_t count, bool custom, double input);
double aanka_brush_noise(uint64_t seed);
double aanka_brush_input(int32_t input, AankaInputDynamics dynamics, bool angular, uint64_t salt);
double aanka_brush_control(double value, double minimum, double maximum, double jitter, double random);

typedef struct {
    AankaPoint direction;
    double remaining;
    bool has_direction;
} AankaStrokePath;

typedef double (*AankaSpacingCallback)(void *, AankaPoint, double, double, double);
typedef double (*AankaDabCallback)(void *, AankaPoint, AankaPenPoint);
AankaStrokePath aanka_resample_stroke(AankaStrokePath state, AankaPenPoint start, AankaPenPoint end,
    double smoothing, bool allow_curve, bool timing_only, void *context, AankaSpacingCallback limit, AankaDabCallback dab);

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

#define AANKA_DAB_BRISTLE 5
#define AANKA_DAB_AIRBRUSH 6
#define AANKA_DAB_WATERCOLOR 7
#define AANKA_DAB_SKETCH 8
#define AANKA_DAB_HATCHING 9
#define AANKA_DAB_SPRAY 10
#define AANKA_DAB_IMPASTO 11

typedef struct { AankaPoint center; double width; } AankaDabParticle;
typedef struct {
    const AankaDabParticle *particles;
    size_t particle_count;
    const AankaPoint *links;
    size_t link_count;
    double water, edge_darkening, ridge, hatch_sine, hatch_cosine, hatch_interval;
} AankaDabEffects;
void aanka_sample_effects_dab(AankaDab dab, AankaBrushTip tip, AankaDabEffects effects,
    int32_t left, int32_t top, size_t width, size_t height, double *coverage);

#define AANKA_GRAIN_PAPER 1
#define AANKA_GRAIN_CANVAS 2
#define AANKA_GRAIN_STIPPLE 3
#define AANKA_SECONDARY_ROUND 1
#define AANKA_SECONDARY_SQUARE 2
#define AANKA_SECONDARY_SAMPLED 3
#define AANKA_SECONDARY_STIPPLE 4
#define AANKA_TIP_MULTIPLY 0
#define AANKA_TIP_SUBTRACT 1
#define AANKA_TIP_INTERSECT 2

typedef struct {
    const uint8_t *samples;
    int32_t width, height, kind;
    double scale, cosine, sine, contrast, brightness;
    bool inverted;
} AankaGrain;

double aanka_sample_grain(AankaGrain grain, double x, double y);

typedef struct {
    const uint16_t *samples;
    int32_t width, height, kind;
    double shift_x, shift_y, size, cosine, sine, radius;
} AankaSecondaryTip;

typedef struct {
    AankaGrain grain;
    AankaSecondaryTip tip;
    double strength, granulation, origin_x, origin_y;
    int32_t grain_mode, tip_mode;
    bool uses_paper;
} AankaDabTexture;
void aanka_texture_dab(AankaDab dab, AankaDabTexture texture, int32_t left, int32_t top,
                        size_t width, size_t height, double *coverage, double *paper);

typedef struct {
    double strength, cap, amount, density, density_scale, opacity;
    bool mask_or_eraser, builds_paint, limits_build_up;
} AankaStrokeInk;
typedef struct { uint16_t alpha, peak; } AankaStrokeAlpha;
AankaStrokeAlpha aanka_stroke_alpha(AankaStrokeInk ink, double coverage, double allowed,
                                     uint16_t original, uint16_t peak);
uint16_t aanka_mix_channel(uint16_t target, uint16_t original, uint16_t amount);
AankaRGBA16 aanka_mix_channels(AankaRGBA16 target, AankaRGBA16 original, uint16_t amount);

typedef struct {
    double light_x, light_y, ridge, thickness, tilt, grain_strength;
    bool enabled;
} AankaImpasto;

AankaRGBA16 aanka_blend_brush_color(AankaRGBA color, AankaRGBA16 backdrop, uint16_t alpha, int32_t mode);
bool aanka_smudge_brush_color(AankaRGBA sampled, AankaRGBA color, float color_rate, uint16_t alpha,
                             AankaRGBA16 backdrop, bool lock_alpha, AankaRGBA16 *out);
bool aanka_wet_brush_color(AankaRGBA center, AankaRGBA local, AankaRGBA color, float mix_rate, float pigment_load,
    AankaRGBA16 backdrop, uint16_t alpha, int32_t mode, AankaDab dab, AankaImpasto impasto, AankaPoint point,
    double grain, AankaRGBA16 *out);

typedef struct { uint64_t first, second; } AankaDocumentID;
typedef struct {
    AankaDocumentID id, parent;
    bool has_parent, is_group;
} AankaDocumentLayer;

bool aanka_validate_layers(const AankaDocumentLayer *layers, size_t count);

bool aanka_unpack_rows(const uint8_t *input, size_t available, size_t width, size_t rows,
                       uint8_t *output, size_t *consumed);

#define AANKA_ARCHIVE_OK 0
#define AANKA_ARCHIVE_INVALID 1
#define AANKA_ARCHIVE_LIMIT 2

void *aanka_archive_writer(const char *path);
bool aanka_archive_add(void *stream, const char *name, const void *bytes, size_t size);
bool aanka_archive_close(void *stream);
int32_t aanka_archive_read(const char *path, const char *name, size_t limit, void **bytes, size_t *size);
void aanka_archive_release(void *bytes);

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
