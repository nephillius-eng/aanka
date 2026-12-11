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

double media_coverage(AankaDab dab, AankaBrushTip tip, AankaDabEffects effects, double mx, double my,
                      double dx, double dy, double x, double y, bool uses_sample) {
    const double distance = std::hypot(x,y);
    const auto stamp = [&] { return uses_sample ? sampled(tip,x,y) : procedural(dab,distance,mx,my); };
    switch (dab.style) {
    case AANKA_DAB_BRISTLE: {
        if (std::abs(x) > 1 || std::abs(y) > 1) return 0;
        double opacity = 0;
        for (size_t n = 0; n < effects.particle_count; ++n) {
            const auto bristle = effects.particles[n];
            const double d = std::hypot((x-bristle.center.x)*1.3,y-bristle.center.y);
            opacity += (1-opacity)*unit((bristle.width-d)*dab.radius+0.45)*0.78;
        }
        return opacity*stamp();
    }
    case AANKA_DAB_AIRBRUSH: {
        const double square = x*x+y*y;
        const double tail = std::exp(-4.3);
        return square < 1 ? (std::exp(-square*4.3)-tail)/(1-tail) : 0;
    }
    case AANKA_DAB_WATERCOLOR: {
        const auto ix = static_cast<uint64_t>(static_cast<int64_t>(std::floor(mx)));
        const auto iy = static_cast<uint64_t>(static_cast<int64_t>(std::floor(my)));
        const double edge = aanka_brush_noise(ix*83492791U ^ iy*2971215073U);
        const double radial = distance/(1+effects.water*(0.13+0.14*edge));
        if (radial >= 1.02) return 0;
        const double core = 0.19+std::max(0.0,1-radial)*0.34;
        const double band = (radial-(0.79+effects.water*0.08))/0.095;
        const double rim = std::exp(-band*band)*effects.edge_darkening*0.67;
        return unit(core+rim)*procedural(dab,radial,mx,my);
    }
    case AANKA_DAB_SKETCH: {
        double alpha = stamp()*0.21;
        for (size_t n = 0; n < effects.link_count; ++n) {
            const double lx = effects.links[n].x-dab.center.x, ly = effects.links[n].y-dab.center.y;
            const double rx = mx-dab.center.x, ry = my-dab.center.y;
            const double u = unit((rx*lx+ry*ly)/std::max(0.000001,lx*lx+ly*ly));
            alpha = std::max(alpha,unit(dab.radius*0.07+0.5-std::hypot(rx-lx*u,ry-ly*u))*0.67);
        }
        return alpha;
    }
    case AANKA_DAB_HATCHING: {
        const double normal = -mx*effects.hatch_sine+my*effects.hatch_cosine;
        const double ratio = normal/effects.hatch_interval;
        const double phase = std::abs(ratio-std::round(ratio))*effects.hatch_interval;
        return unit(std::max(0.55,effects.hatch_interval*0.17)+0.5-phase)*stamp();
    }
    case AANKA_DAB_SPRAY: {
        if (dx*dx+dy*dy > 1.14) return 0;
        double alpha = 0;
        for (size_t n = 0; n < effects.particle_count; ++n) {
            const auto particle = effects.particles[n];
            const double d = std::hypot(dx-particle.center.x,dy-particle.center.y);
            alpha = std::max(alpha,unit((particle.width-d)*dab.radius+0.5));
            if (alpha >= 1) break;
        }
        return alpha;
    }
    case AANKA_DAB_IMPASTO: {
        if (distance >= 1.04) return 0;
        const double phase = y*(9+effects.ridge*19)+std::sin(x*3.6)*0.27;
        return stamp()*(1-effects.ridge*0.42*(0.5+0.5*std::cos(phase)));
    }
    default: return stamp();
    }
}

} // namespace

void aanka_sample_dab(AankaDab dab, AankaBrushTip tip, int32_t left, int32_t top,
                      size_t width, size_t height, double *coverage) {
    aanka_sample_effects_dab(dab,tip,{},left,top,width,height,coverage);
}

void aanka_sample_effects_dab(AankaDab dab, AankaBrushTip tip, AankaDabEffects effects,
    int32_t left, int32_t top, size_t width, size_t height, double *coverage) {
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
            if (dab.style >= AANKA_DAB_BRISTLE) {
                coverage[row * width + column] = media_coverage(dab,tip,effects,mapped_x,mapped_y,
                    dx,dy,local_x,local_y,uses_sample);
            } else if (dab.style == AANKA_DAB_SQUARE) {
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
