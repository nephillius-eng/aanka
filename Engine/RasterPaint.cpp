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

namespace {
struct Triplet { float x, y, z; };

// Convert to and from red, yellow, and blue paint primaries. Keep the
// common neutral component so mixing identical colors is lossless.
Triplet paint_coordinates(Triplet color, bool to_rgb) {
    const float white = std::min({color.x, color.y, color.z});
    color = {color.x-white, color.y-white, color.z-white};
    const float high = std::max({color.x, color.y, color.z});
    const float shared = std::min(to_rgb ? color.z : color.x, color.y);
    color.y -= shared;
    if (to_rgb) {
        color.z -= shared;
        if (color.z > 0 && shared > 0) color.z *= 2;
        color.x += color.y;
        color.y += shared * (color.z > 0 ? 2 : 1);
    } else {
        color.x -= shared;
        if (color.z > 0 && color.y > 0) { color.z *= 0.5f; color.y *= 0.5f; }
        color.z += color.y;
        color.y += shared;
    }
    const float peak = std::max({color.x, color.y, color.z});
    const float scale = peak > 0 ? high/peak : 1;
    return {color.x*scale+white,color.y*scale+white,color.z*scale+white};
}
} // namespace

AankaRGBA aanka_mix_pigment(AankaRGBA first, AankaRGBA second, float amount) {
    if (amount <= 0) return first;
    if (amount >= 1) return second;
    const float a = first.a * (1-amount), b = second.a * amount;
    const float alpha = a+b;
    if (alpha <= 0) return {};
    if (a <= 0) return {second.r*amount,second.g*amount,second.b*amount,alpha};
    if (b <= 0) return {first.r*(1-amount),first.g*(1-amount),first.b*(1-amount),alpha};
    const auto x = paint_coordinates({first.r/first.a,first.g/first.a,first.b/first.a},false);
    const auto y = paint_coordinates({second.r/second.a,second.g/second.a,second.b/second.a},false);
    const auto result = paint_coordinates({(x.x*a+y.x*b)/alpha,(x.y*a+y.y*b)/alpha,(x.z*a+y.z*b)/alpha},true);
    return {result.x*alpha,result.y*alpha,result.z*alpha,alpha};
}
