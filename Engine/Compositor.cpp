#include "AankaEngine.h"

#include <algorithm>
#include <array>
#include <cmath>

namespace {

using RGB = std::array<float, 3>;

constexpr float unit(float x) {
    return std::clamp(x, 0.0f, 1.0f);
}

AankaRGBA operator+(AankaRGBA a, AankaRGBA b) {
    return {a.r + b.r, a.g + b.g, a.b + b.b, a.a + b.a};
}

AankaRGBA operator-(AankaRGBA a, AankaRGBA b) {
    return {a.r - b.r, a.g - b.g, a.b - b.b, a.a - b.a};
}

AankaRGBA operator*(AankaRGBA p, float factor) {
    return {p.r * factor, p.g * factor, p.b * factor, p.a * factor};
}

float channel(float backdrop, float source, int32_t mode) {
    const float b = backdrop;
    const float s = source;
    switch (mode) {
    case AANKA_DARKEN: return std::min(b, s);
    case AANKA_MULTIPLY: return b * s;
    case AANKA_COLOR_BURN:
        if (b == 1) return 1;
        return s == 0 ? 0 : 1 - std::min(1.0f, (1 - b) / s);
    case AANKA_LINEAR_BURN: return std::max(0.0f, b + s - 1);
    case AANKA_LIGHTEN: return std::max(b, s);
    case AANKA_SCREEN: return b + s - b * s;
    case AANKA_COLOR_DODGE:
        if (b == 0) return 0;
        return s == 1 ? 1 : std::min(1.0f, b / (1 - s));
    case AANKA_LINEAR_DODGE: return std::min(1.0f, b + s);
    case AANKA_OVERLAY: return channel(s, b, AANKA_HARD_LIGHT);
    case AANKA_HARD_LIGHT: return s < 0.5f ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s);
    case AANKA_SOFT_LIGHT: {
        const auto curve = b <= 0.25f ? ((16 * b - 12) * b + 4) * b : std::sqrt(b);
        return s <= 0.5f ? b - (1 - 2 * s) * b * (1 - b) : b + (2 * s - 1) * (curve - b);
    }
    case AANKA_VIVID_LIGHT:
        return s <= 0.5f ? channel(b, 2 * s, AANKA_COLOR_BURN) : channel(b, 2 * s - 1, AANKA_COLOR_DODGE);
    case AANKA_LINEAR_LIGHT: return unit(b + 2 * s - 1);
    case AANKA_PIN_LIGHT: return s <= 0.5f ? std::min(b, 2 * s) : std::max(b, 2 * s - 1);
    case AANKA_HARD_MIX: return b + s >= 1 ? 1 : 0;
    case AANKA_DIFFERENCE: return std::abs(b - s);
    case AANKA_EXCLUSION: return b + s - 2 * b * s;
    case AANKA_SUBTRACT: return std::max(0.0f, b - s);
    case AANKA_DIVIDE: return s == 0 ? 1 : std::min(1.0f, b / s);
    default: return s;
    }
}

float luminosity(const RGB &rgb) {
    return rgb[0] * 0.3f + rgb[1] * 0.59f + rgb[2] * 0.11f;
}

float saturation(const RGB &rgb) {
    const auto [minimum, maximum] = std::minmax_element(rgb.begin(), rgb.end());
    return *maximum - *minimum;
}

float sum(const RGB &rgb) {
    return rgb[0] + rgb[1] + rgb[2];
}

RGB with_saturation(RGB value, float target) {
    const auto [minimum, maximum] = std::minmax_element(value.begin(), value.end());
    const float low = *minimum;
    const float range = *maximum - low;
    if (range == 0) return {};
    for (float &c : value) c = (c - low) * (target / range);
    return value;
}

RGB with_luminosity(RGB value, float target) {
    const float delta = target - luminosity(value);
    for (float &c : value) c += delta;
    const float middle = luminosity(value);
    const auto [minimum, maximum] = std::minmax_element(value.begin(), value.end());
    const float low = *minimum;
    const float high = *maximum;
    if (low < 0) {
        for (float &c : value) c = middle + (c - middle) * (middle / (middle - low));
    }
    if (high > 1) {
        for (float &c : value) c = middle + (c - middle) * ((1 - middle) / (high - middle));
    }
    for (float &c : value) c = unit(c);
    return value;
}

RGB blend(const RGB &b, const RGB &s, int32_t mode) {
    switch (mode) {
    case AANKA_HUE: return with_luminosity(with_saturation(s, saturation(b)), luminosity(b));
    case AANKA_SATURATION: return with_luminosity(with_saturation(b, saturation(s)), luminosity(b));
    case AANKA_COLOR: return with_luminosity(s, luminosity(b));
    case AANKA_LUMINOSITY: return with_luminosity(b, luminosity(s));
    case AANKA_DARKER: return sum(b) <= sum(s) ? b : s;
    case AANKA_LIGHTER: return sum(b) >= sum(s) ? b : s;
    default: return {channel(b[0], s[0], mode), channel(b[1], s[1], mode), channel(b[2], s[2], mode)};
    }
}

float coverage(const float *mask, size_t index) {
    return mask ? mask[index] : 1.0f;
}

} // namespace

AankaRGBA aanka_composite_pixel(AankaRGBA source, AankaRGBA backdrop, int32_t mode) {
    if (source.a == 0) return backdrop;
    if (mode == AANKA_NORMAL || mode == AANKA_DISSOLVE || mode == AANKA_PASSTHROUGH || backdrop.a == 0) {
        return source + backdrop * (1 - source.a);
    }
    const RGB s = {source.r / source.a, source.g / source.a, source.b / source.a};
    const RGB b = {backdrop.r / backdrop.a, backdrop.g / backdrop.a, backdrop.b / backdrop.a};
    const RGB mixed = blend(b, s, mode);
    const AankaRGBA front = source * (1 - backdrop.a) + backdrop * (1 - source.a);
    return front + AankaRGBA{mixed[0], mixed[1], mixed[2], 1} * (source.a * backdrop.a);
}

void aanka_composite_tile(const AankaRGBA *source, AankaRGBA *backdrop, size_t width, size_t height,
                          const float *mask, const float *clipping, float *output_alpha,
                          float opacity, int32_t mode, int32_t x, int32_t y) {
    for (size_t i = 0; i < width * height; ++i) {
        if (output_alpha) output_alpha[i] = 0;
        if (source[i].a == 0) continue;
        AankaRGBA pixel = source[i] * (opacity * coverage(mask, i) * coverage(clipping, i));
        if (pixel.a <= 0) continue;
        if (mode == AANKA_DISSOLVE) {
            // Unsigned multiplication preserves the low bits of the signed document-coordinate hash.
            const auto px = static_cast<uint32_t>(x) + static_cast<uint32_t>(i % width);
            const auto py = static_cast<uint32_t>(y) + static_cast<uint32_t>(i / width);
            const auto hash = (px * 73856093U) ^ (py * 19349663U);
            const auto fraction = static_cast<float>((hash ^ (hash >> 12)) & 65535U) / 65535;
            if (fraction >= pixel.a && pixel.a != 1) continue;
            pixel = {pixel.r / pixel.a, pixel.g / pixel.a, pixel.b / pixel.a, 1};
        }
        if (output_alpha) output_alpha[i] = pixel.a;
        const AankaRGBA old = backdrop[i];
        AankaRGBA composed = aanka_composite_pixel(pixel, old, mode);
        if (clipping && composed.a > old.a) composed = composed * (old.a / composed.a);
        backdrop[i] = composed;
    }
}

void aanka_mix_group(const AankaRGBA *prior, AankaRGBA *result, size_t count,
                     const float *mask, const float *clipping, float opacity) {
    for (size_t i = 0; i < count; ++i) {
        result[i] = prior[i] + (result[i] - prior[i]) * (opacity * coverage(mask, i) * coverage(clipping, i));
    }
}

void aanka_tile_alpha(const AankaRGBA *pixels, float *alpha, size_t count,
                      const float *mask, float opacity) {
    for (size_t i = 0; i < count; ++i) alpha[i] = pixels[i].a * opacity * coverage(mask, i);
}

bool aanka_encode_tile(const AankaRGBA *pixels, size_t count, void *channels, bool wide) {
    bool visible = false;
    for (size_t i = 0; i < count; ++i) {
        const AankaRGBA value = pixels[i].a > 0 ? pixels[i] : AankaRGBA{};
        visible = visible || value.a > 0;
        const std::array<float, 4> components = {value.r, value.g, value.b, value.a};
        for (size_t c = 0; c < components.size(); ++c) {
            const auto word = static_cast<uint16_t>(unit(components[c]) * 65535 + 0.5f);
            if (wide) static_cast<uint16_t *>(channels)[i * 4 + c] = word;
            else static_cast<uint8_t *>(channels)[i * 4 + c] = static_cast<uint8_t>((static_cast<unsigned>(word) + 128) / 257);
        }
    }
    return visible;
}
