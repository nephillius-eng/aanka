#include "AankaEngine.h"

#include <algorithm>
#include <cmath>

namespace {
double unit(double x) { return std::isfinite(x) ? std::clamp(x,0.0,1.0) : 0; }

double paper_noise(double x, double y) {
    const double fx = x-std::floor(x), fy = y-std::floor(y);
    const auto ix = static_cast<uint64_t>(static_cast<int64_t>(std::floor(x)));
    const auto iy = static_cast<uint64_t>(static_cast<int64_t>(std::floor(y)));
    const double u = fx*fx*(3-2*fx), v = fy*fy*(3-2*fy);
    const auto at = [](uint64_t a, uint64_t b) { return aanka_brush_noise(a*73856093U ^ b*19349663U); };
    return (at(ix,iy)*(1-u)+at(ix+1,iy)*u)*(1-v)+(at(ix,iy+1)*(1-u)+at(ix+1,iy+1)*u)*v;
}

double image_grain(AankaGrain grain, double x, double y) {
    const int ix = static_cast<int>(std::floor(x)), iy = static_cast<int>(std::floor(y));
    const double fx = x-ix, fy = y-iy;
    const auto at = [grain](int column,int row) {
        const int u = (column%grain.width+grain.width)%grain.width;
        const int v = (row%grain.height+grain.height)%grain.height;
        return grain.samples[static_cast<size_t>(v)*grain.width+u]/255.0;
    };
    return (at(ix,iy)*(1-fx)+at(ix+1,iy)*fx)*(1-fy)+(at(ix,iy+1)*(1-fx)+at(ix+1,iy+1)*fx)*fy;
}
}

double aanka_sample_grain(AankaGrain grain, double x, double y) {
    const double scale = std::clamp(grain.scale,0.15,12.0);
    const double u = (x*grain.cosine+y*grain.sine)/scale, v = (y*grain.cosine-x*grain.sine)/scale;
    double value;
    if (grain.samples && grain.width > 0 && grain.height > 0) value = image_grain(grain,u,v);
    else {
        switch (grain.kind) {
        case AANKA_GRAIN_PAPER:
            value = unit(0.20+0.49*paper_noise(u*0.31,v*0.31)+0.22*paper_noise(u*0.78,v*0.32)+0.13*paper_noise(u,v));
            break;
        case AANKA_GRAIN_CANVAS: {
            const double drift = 0.55*paper_noise(u*0.09,v*0.09);
            const double warp = std::pow(std::abs(std::sin((u+drift)*0.78)),2);
            const double weft = std::pow(std::abs(std::sin((v+drift)*0.78)),2);
            value = unit(0.26+0.52*std::max(warp,weft)+0.18*paper_noise(u*0.5,v*0.5));
            break;
        }
        case AANKA_GRAIN_STIPPLE:
            value = 0.17+0.83*unit((paper_noise(u*0.8,v*0.8)-0.22)*2);
            break;
        default: return 1;
        }
    }
    const double contrast = 1+std::clamp(grain.contrast,-1.0,1.0);
    const double adjusted = unit((value-0.5)*contrast+0.5+std::clamp(grain.brightness,-1.0,1.0));
    return grain.inverted ? 1-adjusted : adjusted;
}

static double aanka_secondary_tip(AankaSecondaryTip tip, double x, double y) {
    const double u = (x-tip.shift_x)/tip.size, v = (y-tip.shift_y)/tip.size;
    const double a = u*tip.cosine+v*tip.sine, b = v*tip.cosine-u*tip.sine;
    switch (tip.kind) {
    case AANKA_SECONDARY_ROUND: return unit((1-std::hypot(a,b))*tip.radius+0.5);
    case AANKA_SECONDARY_SQUARE: return unit((1-std::max(std::abs(a),std::abs(b)))*tip.radius+0.5);
    case AANKA_SECONDARY_SAMPLED: {
        if (!tip.samples) return 1;
        const double side = std::max(tip.width,tip.height);
        const auto column = std::floor((a*side+tip.width)/2), row = std::floor((b*side+tip.height)/2);
        if (!(column >= 0 && row >= 0 && column < tip.width && row < tip.height)) return 0;
        return tip.samples[static_cast<size_t>(row)*tip.width+static_cast<size_t>(column)]/65535.0;
    }
    case AANKA_SECONDARY_STIPPLE: {
        if (std::hypot(a,b) >= 1) return 0;
        const auto ax = static_cast<uint64_t>(static_cast<int64_t>(a*29));
        const auto by = static_cast<uint64_t>(static_cast<int64_t>(b*29));
        return aanka_brush_noise(ax*29873U ^ by*7901U) > 0.35 ? 1 : 0;
    }
    default: return 1;
    }
}

static double aanka_texture_combine(double primary, double secondary, int32_t mode) {
    if (mode == AANKA_TIP_SUBTRACT) return std::max(0.0,primary-secondary);
    if (mode == AANKA_TIP_INTERSECT) return std::min(primary,secondary);
    return primary*secondary;
}

AankaStrokeAlpha aanka_stroke_alpha(AankaStrokeInk ink, double coverage, double allowed,
                                     uint16_t original, uint16_t peak) {
    const double paint = ink.mask_or_eraser ? 1 : ink.density+(ink.amount-ink.density)*(original/65535.0);
    const double dab = std::min(ink.cap,unit(coverage*ink.strength*paint));
    const double adjusted = ink.density_scale == 1 ? dab : std::min(ink.cap,1-std::pow(1-dab,ink.density_scale));
    uint16_t alpha = static_cast<uint16_t>(std::round(unit(adjusted*allowed)*65535));
    if (ink.limits_build_up && ink.opacity > 0) {
        const double previous = peak/65535.0;
        const double step = std::min(1.0,adjusted*allowed/ink.opacity)*std::max(0.0,ink.opacity-previous);
        const auto next = static_cast<uint16_t>(std::round(unit(previous+step)*65535));
        alpha = static_cast<uint16_t>(std::clamp(std::round((next-peak)/std::max(0.00001,1-previous)),0.0,65535.0));
        peak = next;
    }
    if (!ink.builds_paint) {
        if (alpha <= peak) return {0,peak};
        peak = alpha;
    }
    return {alpha,peak};
}

void aanka_texture_dab(AankaDab dab, AankaDabTexture texture, int32_t left, int32_t top,
                       size_t width, size_t height, double *coverage, double *paper) {
    const auto map = dab.inverse;
    for (size_t row = 0; row < height; ++row) {
        for (size_t column = 0; column < width; ++column) {
            const size_t index = row*width+column;
            auto &edge = coverage[index];
            if (edge <= 0) continue;
            const double x = left+static_cast<double>(column)+0.5, y = top+static_cast<double>(row)+0.5;
            if (texture.uses_paper) {
                const double value = aanka_sample_grain(texture.grain,x+texture.origin_x,y+texture.origin_y);
                paper[index] = value;
                if (texture.strength > 0) edge += (aanka_texture_combine(edge,value,texture.grain_mode)-edge)*texture.strength;
                if (texture.granulation > 0) edge *= 1+(0.5-value)*texture.granulation*1.15;
            }
            if (texture.tip.kind != 0) {
                const double dx = ((x*map.a+y*map.c)+map.tx-dab.center.x)/dab.radius;
                const double dy = ((x*map.b+y*map.d)+map.ty-dab.center.y)/dab.radius;
                const double u = dx*dab.cosine+dy*dab.sine;
                const double v = (dy*dab.cosine-dx*dab.sine)/std::max(0.08,dab.roundness);
                edge = aanka_texture_combine(edge,aanka_secondary_tip(texture.tip,u,v),texture.tip_mode);
            }
        }
    }
}

uint16_t aanka_mix_channel(uint16_t target, uint16_t original, uint16_t amount) {
    return static_cast<uint16_t>((uint32_t{target}*amount+uint32_t{original}*(65535-amount)+32767)/65535);
}

AankaRGBA16 aanka_mix_channels(AankaRGBA16 target, AankaRGBA16 original, uint16_t amount) {
    return {aanka_mix_channel(target.r,original.r,amount),aanka_mix_channel(target.g,original.g,amount),
            aanka_mix_channel(target.b,original.b,amount),aanka_mix_channel(target.a,original.a,amount)};
}
