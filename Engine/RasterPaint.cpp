#include "AankaEngine.h"

#include <algorithm>
#include <cmath>

AankaRGBA aanka_gradient_sample(AankaGradient gradient, double x, double y) {
    const double vx = gradient.end.x - gradient.start.x;
    const double vy = gradient.end.y - gradient.start.y;
    const double px = x - gradient.start.x;
    const double py = y - gradient.start.y;
    const double squared = vx * vx + vy * vy;
    const float t = squared > 0.0001 ? static_cast<float>(std::clamp(
        gradient.radial ? std::hypot(px, py) / std::sqrt(squared) : (px * vx + py * vy) / squared,
        0.0, 1.0)) : 0;
    const AankaRGBA a = gradient.foreground;
    const AankaRGBA b = gradient.background;
    return {a.r * (1 - t) + b.r * t, a.g * (1 - t) + b.g * t,
            a.b * (1 - t) + b.b * t, a.a * (1 - t) + b.a * t};
}

AankaRGBA16 aanka_paint_pixel(AankaRGBA16 under, AankaRGBA color, float opacity, bool alpha_lock) {
    if (opacity <= 0 || color.a <= 0 || (alpha_lock && under.a == 0)) return under;
    const float source_alpha = color.a * opacity;
    const float old = 1 - source_alpha;
    const float strength = alpha_lock ? under.a : 65535;
    const auto pack = [](float value) {
        return static_cast<uint16_t>(std::round(std::clamp(value, 0.0f, 65535.0f)));
    };
    return {pack(color.r * opacity * strength + under.r * old),
            pack(color.g * opacity * strength + under.g * old),
            pack(color.b * opacity * strength + under.b * old),
            alpha_lock ? under.a : pack(source_alpha * strength + under.a * old)};
}

void aanka_render_gradient(AankaGradient gradient, int32_t x, int32_t y,
                           size_t width, size_t height, AankaRGBA *pixels) {
    for (size_t row = 0; row < height; ++row) {
        for (size_t column = 0; column < width; ++column) {
            pixels[row * width + column] = aanka_gradient_sample(gradient,x + column * 1.0 + 0.5,y + row * 1.0 + 0.5);
        }
    }
}
