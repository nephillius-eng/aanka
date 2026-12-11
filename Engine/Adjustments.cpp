#include "AankaEngine.h"

#include <algorithm>
#include <array>
#include <cmath>

namespace {
using RGB = std::array<float, 3>;

float unit(float value) {
    return std::clamp(value, 0.0f, 1.0f);
}

float interpolate(float from, float to, float amount) {
    return from + (to - from) * amount;
}

RGB hue_saturation(RGB rgb, float hue_shift, float saturation_delta, float value_delta) {
    const auto [minimum, maximum] = std::minmax_element(rgb.begin(), rgb.end());
    const float high = *maximum;
    const float span = high - *minimum;
    float hue = 0;
    if (span > 0) {
        if (high == rgb[0]) hue = (rgb[1] - rgb[2]) / span;
        else if (high == rgb[1]) hue = 2 + (rgb[2] - rgb[0]) / span;
        else hue = 4 + (rgb[0] - rgb[1]) / span;
    }
    hue = hue / 6 + hue_shift;
    hue -= std::floor(hue);
    float saturation = high > 0 ? span / high : 0;
    if (span > 0) saturation = unit(saturation + saturation_delta);
    const float value = unit(high + value_delta);
    const float sector = hue * 6;
    const float chroma = value * saturation;
    const float secondary = chroma * (1 - std::abs(std::fmod(sector, 2.0f) - 1));
    const float base = value - chroma;
    switch (static_cast<int>(sector)) {
    case 0: return {chroma + base, secondary + base, base};
    case 1: return {secondary + base, chroma + base, base};
    case 2: return {base, chroma + base, secondary + base};
    case 3: return {base, secondary + base, chroma + base};
    case 4: return {secondary + base, base, chroma + base};
    default: return {chroma + base, base, secondary + base};
    }
}

float transfer(float input, const float *curve, size_t count) {
    if (!curve || count < 2) return input;
    const float position = unit(input) * (count - 1);
    const size_t lower = std::min(static_cast<size_t>(position), count - 2);
    return unit(interpolate(curve[lower], curve[lower + 1], position - lower));
}

RGB adjust(RGB color, AankaAdjustment settings, const float *curve, size_t count) {
    if (settings.kind == AANKA_ADJUST_HUE_SATURATION) {
        return hue_saturation(color, settings.first, settings.second, settings.third);
    }
    if (settings.kind == AANKA_ADJUST_GRAYSCALE) {
        const float luma = color[0] * 0.2126f + color[1] * 0.7152f + color[2] * 0.0722f;
        return {luma, luma, luma};
    }
    const float levels_span = std::max(0.001f, settings.second - settings.first);
    for (float &channel : color) {
        switch (settings.kind) {
        case AANKA_ADJUST_BRIGHTNESS_CONTRAST:
            channel = unit((channel - 0.5f) * (1 + settings.second) + 0.5f + settings.first);
            break;
        case AANKA_ADJUST_LEVELS:
            channel = std::pow(unit((channel - settings.first) / levels_span), 1 / std::max(0.01f, settings.third));
            break;
        case AANKA_ADJUST_INVERT:
            channel = 1 - channel;
            break;
        case AANKA_ADJUST_CURVE:
            channel = transfer(channel, curve, count);
            break;
        default:
            break;
        }
    }
    return color;
}
} // namespace

void aanka_adjust_tile(AankaRGBA *pixels, size_t count, const float *mask, float opacity,
                       AankaAdjustment adjustment, const float *curve, size_t curve_points) {
    for (size_t i = 0; i < count; ++i) {
        auto &pixel = pixels[i];
        if (pixel.a <= 0) continue;
        const float amount = unit(opacity * (mask ? mask[i] : 1.0f));
        if (amount == 0) continue;
        const RGB color = {pixel.r / pixel.a, pixel.g / pixel.a, pixel.b / pixel.a};
        const RGB adjusted = adjust(color, adjustment, curve, curve_points);
        pixel.r = interpolate(pixel.r, adjusted[0] * pixel.a, amount);
        pixel.g = interpolate(pixel.g, adjusted[1] * pixel.a, amount);
        pixel.b = interpolate(pixel.b, adjusted[2] * pixel.a, amount);
    }
}
