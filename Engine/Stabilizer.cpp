#include "AankaEngine.h"

#include <algorithm>
#include <cmath>

namespace {
double unit(double value) {
    return std::isfinite(value) ? std::clamp(value, 0.0, 1.0) : 0;
}

double response(double base, double speed, int32_t mode) {
    if (base <= 0) return 0;
    const double pace = unit(speed / 700);
    if (mode == AANKA_SPEED_STEADY) return base + (1 - base) * 0.38 * (1 - pace);
    if (mode == AANKA_SPEED_RESPONSIVE) return base * (1 - 0.78 * pace);
    return base;
}
}

void aanka_stroke_begin(AankaStrokeFilter *filter, AankaStrokeSample start) {
    *filter = {};
    filter->last = start;
    filter->raw = start;
    filter->points[0] = {start.x, start.y};
    filter->point_count = 1;
}

AankaStrokeSample aanka_stroke_update(AankaStrokeFilter *filter, AankaStrokeSample raw,
                                     AankaStabilization options, bool final) {
    const auto last = filter->last;
    const auto previous = filter->raw;
    const double dx = raw.x - previous.x;
    const double dy = raw.y - previous.y;
    const double elapsed = raw.time - previous.time;
    const bool has_time = elapsed > 0 && std::isfinite(elapsed);
    if (has_time) {
        const double speed = std::hypot(dx, dy) / std::max(1.0 / 240, elapsed);
        filter->speed += (speed - filter->speed) * 0.32;
    }

    filter->raw = raw;
    double strength = response(unit(options.strength), filter->speed, options.speed_mode);
    if (options.preserve_corners) {
        const double ax = previous.x - last.x;
        const double ay = previous.y - last.y;
        const double reach = std::hypot(ax, ay) * std::hypot(dx, dy);
        if (reach > 3 && (ax * dx + ay * dy) / reach < 0.15) strength *= 0.22;
    }
    const double dt = has_time ? std::clamp(elapsed, 1.0 / 300, 1.0 / 24) : 1.0 / 120;
    const double x = raw.x - last.x;
    const double y = raw.y - last.y;
    AankaStrokeSample output = raw;
    if (final || strength == 0 || options.kind == AANKA_STABILIZER_NONE) {
        filter->velocity = {};
    } else if (options.kind == AANKA_STABILIZER_EXPONENTIAL) {
        const double alpha = 1 - std::exp(-dt / (0.002 + strength * strength * 0.105));
        output.x = last.x + x * alpha;
        output.y = last.y + y * alpha;
    } else if (options.kind == AANKA_STABILIZER_STRING) {
        const double leash = std::max(0.5, options.diameter * strength * 1.35);
        const double distance = std::hypot(x, y);
        const double advance = distance > leash ? (distance - leash) / distance : 0;
        output.x = last.x + x * advance;
        output.y = last.y + y * advance;
    } else if (options.kind == AANKA_STABILIZER_AVERAGE) {
        const size_t capacity = 2 + static_cast<size_t>(std::round(strength * 23));
        const size_t keep = std::min(capacity - 1, filter->point_count);
        const size_t discard = filter->point_count - keep;
        for (size_t i = 0; i < keep; ++i) filter->points[i] = filter->points[discard + i];
        filter->points[keep] = {raw.x, raw.y};
        filter->point_count = keep + 1;
        AankaPoint total{};
        for (size_t i = 0; i < filter->point_count; ++i) {
            total.x += filter->points[i].x;
            total.y += filter->points[i].y;
        }
        output.x = total.x / filter->point_count;
        output.y = total.y / filter->point_count;
    } else if (options.kind == AANKA_STABILIZER_INERTIA) {
        const double spring = 0.67 - strength * 0.52;
        const double carry = 0.45 + strength * 0.18;
        auto &v = filter->velocity;
        v = {v.x * carry + x * spring, v.y * carry + y * spring};
        const double reach = std::hypot(x, y);
        const double travel = std::hypot(v.x, v.y);
        if (travel > reach && travel > 0) v = {v.x * reach / travel, v.y * reach / travel};
        output.x = last.x + v.x;
        output.y = last.y + v.y;
    }
    const double pressure_alpha = final ? 1 : 1 - std::pow(unit(options.pressure_strength) * 0.85, dt * 120);
    output.pressure = last.pressure + (raw.pressure - last.pressure) * pressure_alpha;
    filter->last = output;
    return output;
}
