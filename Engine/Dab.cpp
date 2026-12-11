#include "AankaEngine.h"

#include <algorithm>
#include <cmath>

namespace {

double unit(double x) { return std::clamp(x, 0.0, 1.0); }

double sampled(AankaBrushTip tip, double x, double y) {
    const auto side = static_cast<double>(std::max(tip.width, tip.height));
    const double horizontal = tip.flip_x ? -x : x;
    const double vertical = tip.flip_y ? -y : y;
    const double u = (horizontal * side + tip.width) / 2 - 0.5;
    const double v = (vertical / std::max(0.05, tip.roundness) * side + tip.height) / 2 - 0.5;
    if (!(u > -1 && u < tip.width && v > -1 && v < tip.height)) return 0;
    const auto ix = static_cast<int>(std::floor(u));
    const auto iy = static_cast<int>(std::floor(v));
    const double fx = u - ix;
    const double fy = v - iy;
    const auto at = [tip](int x, int y) -> double {
        if (x < 0 || y < 0 || x >= tip.width || y >= tip.height) return 0;
        return static_cast<double>(tip.samples[static_cast<size_t>(y) * tip.width + x]) / 65535;
    };
    return (at(ix, iy) * (1 - fx) + at(ix + 1, iy) * fx) * (1 - fy)
        + (at(ix, iy + 1) * (1 - fx) + at(ix + 1, iy + 1) * fx) * fy;
}

double procedural(AankaDab dab, double distance, double x, double y) {
    double boundary;
    if (dab.edge == AANKA_DAB_CRISP) boundary = distance <= 1 ? 1 : 0;
    else if (dab.edge == AANKA_DAB_SMOOTH) boundary = unit((1 - distance) * dab.radius / 1.8 + 0.5);
    else boundary = unit((1 - distance) * dab.radius + 0.5);
    if (dab.hardness < 0.999) {
        const double falloff = unit((1 - distance) / std::max(0.01, 1 - dab.hardness));
        boundary *= falloff * falloff * (3 - 2 * falloff);
    }

    switch (dab.style) {
    case AANKA_DAB_WASH: {
        const double falloff = std::max(0.0, 1 - distance);
        return boundary * falloff * falloff;
    }
    case AANKA_DAB_MARKER:
        return boundary * 0.52;
    case AANKA_DAB_PENCIL: {
        const auto px = static_cast<uint32_t>(static_cast<int64_t>(std::floor(x)));
        const auto py = static_cast<uint32_t>(static_cast<int64_t>(std::floor(y)));
        const uint32_t noise = (px * 73856093U) ^ (py * 19349663U);
        return boundary * (0.23 + static_cast<double>((noise ^ (noise >> 8)) & 255U) / 340);
    }
    default:
        return boundary;
    }
}

} // namespace

void aanka_sample_dab(AankaDab dab, AankaBrushTip tip, int32_t left, int32_t top,
                      size_t width, size_t height, double *coverage) {
    const auto map = dab.inverse;
    const bool uses_sample = tip.samples && tip.width > 0 && tip.height > 0;
    const bool minified = uses_sample && std::max(tip.width, tip.height) > 4*dab.radius;
    const double roundness = std::max(0.08, dab.roundness);
    const double sx = 0.25 * (map.a * dab.cosine + map.b * dab.sine) / dab.radius;
    const double sy = 0.25 * (map.b * dab.cosine - map.a * dab.sine) / (dab.radius * roundness);
    const double tx = 0.25 * (map.c * dab.cosine + map.d * dab.sine) / dab.radius;
    const double ty = 0.25 * (map.d * dab.cosine - map.c * dab.sine) / (dab.radius * roundness);
    for (size_t row = 0; row < height; ++row) {
        const double y = top + static_cast<double>(row) + 0.5;
        for (size_t column = 0; column < width; ++column) {
            const double x = left + static_cast<double>(column) + 0.5;
            const double mapped_x = (x * map.a + y * map.c) + map.tx;
            const double mapped_y = (x * map.b + y * map.d) + map.ty;
            const double dx = (mapped_x - dab.center.x) / dab.radius;
            const double dy = (mapped_y - dab.center.y) / dab.radius;
            const double local_x = dx * dab.cosine + dy * dab.sine;
            const double local_y = (dy * dab.cosine - dx * dab.sine) / roundness;
            if (dab.style == AANKA_DAB_SQUARE) {
                coverage[row * width + column] = std::max(std::abs(local_x), std::abs(local_y)) <= 1 ? 1 : 0;
            } else if (uses_sample) {
                coverage[row * width + column] = minified ? 0.25 * (
                    sampled(tip, local_x-sx-tx, local_y-sy-ty) + sampled(tip, local_x+sx-tx, local_y+sy-ty) +
                    sampled(tip, local_x-sx+tx, local_y-sy+ty) + sampled(tip, local_x+sx+tx, local_y+sy+ty))
                    : sampled(tip, local_x, local_y);
            } else {
                coverage[row * width + column] = procedural(dab, std::hypot(local_x, local_y), mapped_x, mapped_y);
            }
        }
    }
}
