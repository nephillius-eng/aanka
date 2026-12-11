#include "AankaEngine.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <new>

namespace {
AankaPoint operator+(AankaPoint a, AankaPoint b) { return {a.x + b.x, a.y + b.y}; }
AankaPoint operator-(AankaPoint a, AankaPoint b) { return {a.x - b.x, a.y - b.y}; }
AankaPoint operator*(AankaPoint a, double amount) { return {a.x * amount, a.y * amount}; }
double cross(AankaPoint a, AankaPoint b) { return a.x * b.y - a.y * b.x; }

bool in_unit_square(AankaPoint point) {
    return point.x >= 0 && point.x < 1 && point.y >= 0 && point.y < 1;
}

struct ProjectiveCell {
    double a{}, b{}, c{}, d{}, e{}, f{}, g{}, h{};

    bool setup(const AankaPoint *corners) {
        const auto p = corners[0], q = corners[1], r = corners[2], s = corners[3];
        const std::array<AankaPoint, 4> cycle{p, q, s, r};
        bool clockwise = true;
        bool counter_clockwise = true;
        for (size_t i = 0; i < cycle.size(); ++i) {
            const auto turn = cross(cycle[(i + 1) % 4] - cycle[i], cycle[(i + 2) % 4] - cycle[(i + 1) % 4]);
            clockwise = clockwise && turn > 0.000001;
            counter_clockwise = counter_clockwise && turn < -0.000001;
        }
        if (!clockwise && !counter_clockwise) return false;
        const auto left = q - s;
        const auto right = r - s;
        const auto delta = (p - q) + (s - r);
        const auto denominator = cross(left, right);
        if (std::abs(denominator) <= 0.000001) return false;
        g = cross(delta, right) / denominator;
        h = cross(left, delta) / denominator;
        a = q.x - p.x + g * q.x;
        b = r.x - p.x + h * r.x;
        c = p.x;
        d = q.y - p.y + g * q.y;
        e = r.y - p.y + h * r.y;
        f = p.y;
        return true;
    }

    bool inverse(AankaPoint point, AankaPoint &uv) const {
        const AankaPoint left{a - point.x * g, d - point.y * g};
        const AankaPoint right{b - point.x * h, e - point.y * h};
        const AankaPoint rhs{point.x - c, point.y - f};
        const auto denominator = cross(left, right);
        if (std::abs(denominator) <= 0.0000001) return false;
        uv = {cross(rhs, right) / denominator, cross(left, rhs) / denominator};
        return in_unit_square(uv);
    }
};

struct WarpCell {
    AankaPoint origin{}, e{}, f{}, g{};
    double left{}, top{}, right{}, bottom{};

    bool setup(AankaPoint a, AankaPoint b, AankaPoint c, AankaPoint d) {
        origin = a;
        e = b - a;
        f = c - a;
        g = (d - b) + (a - c);
        left = std::min({a.x, b.x, c.x, d.x}) - 0.01;
        top = std::min({a.y, b.y, c.y, d.y}) - 0.01;
        right = std::max({a.x, b.x, c.x, d.x}) + 0.01;
        bottom = std::max({a.y, b.y, c.y, d.y}) + 0.01;
        return cross(e, f) > 0.0001 && cross(e, f + g) > 0.0001 &&
               cross(e + g, f) > 0.0001 && cross(e + g, f + g) > 0.0001;
    }

    bool inverse(AankaPoint point, AankaPoint &uv) const {
        if (point.x < left || point.x >= right || point.y < top || point.y >= bottom) return false;
        const auto target = point - origin;
        const double determinant = cross(e, f);
        double u = cross(target, f) / determinant;
        double v = cross(e, target) / determinant;
        for (int iteration = 0; iteration < 12; ++iteration) {
            const auto error = ((e * u + f * v) + g * (u * v)) - target;
            if (std::hypot(error.x, error.y) < 0.01) {
                uv = {u, v};
                return in_unit_square(uv);
            }
            const auto horizontal = e + g * v;
            const auto vertical = f + g * u;
            const double jacobian = cross(horizontal, vertical);
            if (std::abs(jacobian) <= 0.000001) return false;
            u -= cross(error, vertical) / jacobian;
            v -= cross(horizontal, error) / jacobian;
            if (std::abs(u) > 20 || std::abs(v) > 20) return false;
        }
        return false;
    }
};
} // namespace

struct AankaTransform {
    AankaRect source{};
    bool warp{};
    ProjectiveCell projective{};
    std::array<WarpCell, 4> cells{};
};

AankaTransform *aanka_transform_create(AankaRect source, const AankaPoint *controls, size_t count) {
    if (!controls || (count != 4 && count != 9) || source.width <= 0 || source.height <= 0 ||
        !std::isfinite(source.x) || !std::isfinite(source.y) ||
        !std::isfinite(source.width) || !std::isfinite(source.height)) return nullptr;
    for (size_t i = 0; i < count; ++i) {
        if (!std::isfinite(controls[i].x) || !std::isfinite(controls[i].y)) return nullptr;
    }
    AankaTransform result{};
    result.source = source;
    result.warp = count == 9;
    if (!result.warp) {
        if (!result.projective.setup(controls)) return nullptr;
    } else {
        for (size_t row = 0; row < 2; ++row) {
            for (size_t column = 0; column < 2; ++column) {
                const size_t i = row * 3 + column;
                if (!result.cells[row * 2 + column].setup(controls[i], controls[i + 1],
                                                         controls[i + 3], controls[i + 4])) return nullptr;
            }
        }
    }
    return new (std::nothrow) AankaTransform(result);
}

bool aanka_transform_inverse(const AankaTransform *transform, AankaPoint point, AankaPoint *mapped) {
    const auto source = transform->source;
    AankaPoint uv{};
    if (!transform->warp) {
        if (!transform->projective.inverse(point, uv)) return false;
        *mapped = {source.x + uv.x * source.width, source.y + uv.y * source.height};
        return true;
    }
    for (size_t i = 0; i < transform->cells.size(); ++i) {
        if (transform->cells[i].inverse(point, uv)) {
            *mapped = {source.x + (i % 2 + uv.x) * source.width / 2,
                       source.y + (i / 2 + uv.y) * source.height / 2};
            return true;
        }
    }
    return false;
}

void aanka_transform_destroy(AankaTransform *transform) {
    delete transform;
}
