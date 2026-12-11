#include "AankaEngine.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <numbers>

namespace {
double unit(double value) {
    return std::isfinite(value) ? std::clamp(value,0.0,1.0) : 0;
}
double axis(double value) {
    return std::isfinite(value) ? std::clamp(value,-1.0,1.0) : 0;
}
double interpolate(double a, double b, double t) { return a+(b-a)*t; }
double spline(double a, double b, double first, double second, double t) {
    const double t2 = t*t, t3 = t2*t;
    const double result = (2*t3-3*t2+1)*a+(t3-2*t2+t)*first+(-2*t3+3*t2)*b+(t3-t2)*second;
    return std::clamp(result,std::min(a,b),std::max(a,b));
}
double slope(double before, double after) {
    return before*after > 0 ? 2*before*after/(before+after) : 0;
}
}

AankaPenPoint aanka_normalize_pen(AankaPenPoint sample) {
    sample.pressure = unit(sample.pressure);
    sample.tilt_x = axis(sample.tilt_x);
    sample.tilt_y = axis(sample.tilt_y);
    return sample;
}

void aanka_tablet_reset_readings(AankaTabletContact *state) {
    state->count = 0;
    state->low = 1;
    state->high = 0;
    state->tilt_peak = 0;
}

void aanka_tablet_end(AankaTabletContact *state) {
    state->active = false;
    state->has_last = false;
}

bool aanka_tablet_advance(AankaTabletContact *state, int64_t device, AankaPenPoint sample) {
    if (!state->active || device != state->device || !(sample.pressure > 0) || !std::isfinite(sample.time)) return false;
    if (state->has_last) {
        const auto previous = state->last;
        const double elapsed = sample.time - previous.time;
        if (elapsed < 0 || (elapsed < 0.002 && sample.x == previous.x && sample.y == previous.y &&
           sample.pressure == previous.pressure && sample.tilt_x == previous.tilt_x &&
           sample.tilt_y == previous.tilt_y)) return false;
    }
    state->last = sample;
    state->has_last = true;
    state->count++;
    state->low = std::min(state->low,sample.pressure);
    state->high = std::max(state->high,sample.pressure);
    state->tilt_peak = std::max(state->tilt_peak,unit(std::hypot(sample.tilt_x,sample.tilt_y)));
    return true;
}

void aanka_tablet_begin(AankaTabletContact *state, int64_t device, AankaPenPoint sample) {
    state->device = device;
    state->active = true;
    state->has_last = false;
    aanka_tablet_advance(state,device,sample);
}

bool aanka_associate_pen(AankaPenPoint sample, AankaPoint point, double time, double tolerance) {
    return sample.pressure > 0 && std::abs(time-sample.time) <= 0.008 &&
           std::hypot(point.x-sample.x,point.y-sample.y) <= tolerance;
}

double aanka_transfer_curve(const AankaPoint *points, size_t count, bool custom, double input) {
    const double x = unit(input);
    if (!points || count < 2) return x;
    if (!custom) {
        if (count != 5) return x;
        const size_t i = std::min<size_t>(3,static_cast<size_t>(x*4));
        const double a = unit(points[i].y), b = unit(points[i+1].y);
        const double prior = unit(points[i == 0 ? 0 : i-1].y);
        const double next = unit(points[std::min<size_t>(4,i+2)].y);
        return spline(a,b,(b-prior)*0.5,(next-a)*0.5,x*4-i);
    }
    size_t j = 1;
    while (j+1 < count && points[j].x < x) ++j;
    const auto a = points[j-1], b = points[j];
    const double width = b.x-a.x;
    if (!(width > 0)) return x;
    const double middle = (b.y-a.y)/width;
    const auto before = points[j > 1 ? j-2 : 0], after = points[std::min(count-1,j+1)];
    const double first = j == 1 ? middle : slope((a.y-before.y)/(a.x-before.x),middle);
    const double second = j+1 == count ? middle : slope(middle,(after.y-b.y)/(after.x-b.x));
    return spline(a.y,b.y,width*first,width*second,(x-a.x)/width);
}

double aanka_brush_noise(uint64_t seed) {
    uint64_t x = seed + 0x9e3779b97f4a7c15ULL;
    x = (x ^ (x >> 30))*0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27))*0x94d049bb133111ebULL;
    return static_cast<double>((x ^ (x >> 31)) >> 11)/9007199254740992.0;
}

double aanka_brush_input(int32_t input, AankaInputDynamics dynamics, bool angular, uint64_t salt) {
    constexpr double pi = std::numbers::pi;
    switch (input) {
    case AANKA_INPUT_PRESSURE: return dynamics.pressure;
    case AANKA_INPUT_TILT:
        return angular ? (std::atan2(dynamics.tilt_y,dynamics.tilt_x)+pi)/(2*pi) :
                         unit(std::hypot(dynamics.tilt_x,dynamics.tilt_y));
    case AANKA_INPUT_VELOCITY: return unit(dynamics.velocity/2400);
    case AANKA_INPUT_DIRECTION: return (std::atan2(dynamics.direction.y,dynamics.direction.x)+pi)/(2*pi);
    case AANKA_INPUT_RANDOM: return aanka_brush_noise(dynamics.sequence*241+salt);
    default: return 0;
    }
}

double aanka_brush_control(double value, double minimum, double maximum, double jitter, double random) {
    return unit(minimum+(maximum-minimum)*value+(random*2-1)*jitter);
}

AankaStrokePath aanka_resample_stroke(AankaStrokePath state, AankaPenPoint start, AankaPenPoint end,
                                     double smoothing, bool allow_curve, bool timing_only, void *context,
                                     AankaSpacingCallback limit, AankaDabCallback dab) {
    const double x = end.x-start.x, y = end.y-start.y;
    const double length = std::hypot(x,y);
    if (!(length > 0.00001)) return state;
    const auto incoming = state.direction;
    const AankaPoint outgoing{x/length,y/length};
    if (timing_only) { state.direction = outgoing; return state; }
    const bool turning = incoming.x*outgoing.x+incoming.y*outgoing.y < 0.994;
    const bool curved = state.has_direction && turning && smoothing > 0 && allow_curve;
    const int pieces = curved ? static_cast<int>(std::clamp(std::ceil(length/3),3.0,24.0)) : 1;
    const double tangent = length*std::min(0.75,smoothing);
    AankaPoint a{start.x,start.y};
    for (int piece = 1; piece <= pieces; ++piece) {
        const double u = static_cast<double>(piece-1)/pieces, v = static_cast<double>(piece)/pieces;
        AankaPoint b{start.x+x*v,start.y+y*v};
        if (curved) {
            const double squared = v*v, cubic = squared*v;
            const double progress = 3*squared-2*cubic;
            const double in = (cubic-2*squared+v)*tangent, out = (cubic-squared)*tangent;
            b = {start.x+x*progress+incoming.x*in+outgoing.x*out,
                 start.y+y*progress+incoming.y*in+outgoing.y*out};
        }
        const double dx = b.x-a.x, dy = b.y-a.y, segment = std::hypot(dx,dy);
        if (segment > 0.00001) {
            const AankaPoint heading{dx/segment,dy/segment};
            const double max_gap = limit ? limit(context,heading,interpolate(start.pressure,end.pressure,v),end.tilt_x,end.tilt_y)
                                         : std::numeric_limits<double>::infinity();
            state.remaining = std::min(state.remaining,max_gap);
            while (dab && state.remaining <= segment) {
                const double fraction = state.remaining/segment, t = interpolate(u,v,fraction);
                const AankaPenPoint sample{a.x+dx*fraction,a.y+dy*fraction,interpolate(start.pressure,end.pressure,t),
                    interpolate(start.tilt_x,end.tilt_x,t),interpolate(start.tilt_y,end.tilt_y,t),
                    interpolate(start.time,end.time,t)};
                const double next = std::min(dab(context,heading,sample),max_gap);
                if (!(next > 0)) break;
                state.remaining += next;
            }
            state.remaining -= segment;
        }
        a = b;
    }
    state.direction = outgoing;
    state.has_direction = true;
    return state;
}
