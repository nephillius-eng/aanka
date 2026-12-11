#include "AankaEngine.h"

#include <algorithm>
#include <cmath>

namespace {
float channel(uint16_t value) { return static_cast<float>(value)/65535; }

uint16_t word(float value) {
    return static_cast<uint16_t>(std::clamp(std::round(value),0.0f,65535.0f));
}

AankaRGBA scale(AankaRGBA color, float scale) {
    return {color.r*scale,color.g*scale,color.b*scale,color.a*scale};
}

AankaRGBA add(AankaRGBA x, AankaRGBA y) { return {x.r+y.r,x.g+y.g,x.b+y.b,x.a+y.a}; }

AankaRGBA16 blend(AankaRGBA laid, AankaRGBA16 backdrop, int32_t mode) {
    const auto pixel = aanka_composite_pixel(laid,{channel(backdrop.r),channel(backdrop.g),channel(backdrop.b),channel(backdrop.a)},mode);
    return {word(pixel.r*65535),word(pixel.g*65535),word(pixel.b*65535),word(pixel.a*65535)};
}

float light(AankaDab dab, AankaImpasto surface, AankaPoint point, double grain) {
    const double dx = (point.x-dab.center.x)/dab.radius, dy = (point.y-dab.center.y)/dab.radius;
    const double x = dx*dab.cosine+dy*dab.sine, y = (dy*dab.cosine-dx*dab.sine)/std::max(0.08,dab.roundness);
    const double phase = y*(9+surface.ridge*19)+std::sin(x*3.6)*0.27;
    const double body = std::sqrt(std::max(0.05,1-x*x-y*y));
    const double slope_x = -x/body;
    const double slope_y = -y/body+std::sin(phase)*surface.ridge*(0.55+0.45*surface.tilt);
    const double lit = -surface.light_x*slope_x-surface.light_y*slope_y;
    const double texture = (grain-0.5)*surface.grain_strength*0.13;
    return static_cast<float>(std::clamp(lit*surface.thickness*0.28+texture*surface.thickness,-0.65,0.48));
}

AankaRGBA shade(AankaRGBA pigment, float shade) {
    if (shade >= 0) return {
        pigment.r+(pigment.a-pigment.r)*shade, pigment.g+(pigment.a-pigment.g)*shade,
        pigment.b+(pigment.a-pigment.b)*shade, pigment.a
    };
    return {pigment.r*(1+shade),pigment.g*(1+shade),pigment.b*(1+shade),pigment.a};
}
}

AankaRGBA16 aanka_blend_brush_color(AankaRGBA color, AankaRGBA16 backdrop, uint16_t alpha, int32_t mode) {
    return blend(scale(color,channel(alpha)),backdrop,mode);
}

bool aanka_smudge_brush_color(AankaRGBA sampled, AankaRGBA color, float color_rate, uint16_t alpha,
                             AankaRGBA16 backdrop, bool lock_alpha, AankaRGBA16 *out) {
    const auto laid = scale(aanka_mix_pigment(sampled,color,color_rate),static_cast<float>(alpha));
    if (laid.a <= 0.01f || (lock_alpha && backdrop.a == 0)) return false;
    const float amount = laid.a/65535;
    AankaRGBA original{static_cast<float>(backdrop.r),static_cast<float>(backdrop.g),
                       static_cast<float>(backdrop.b),static_cast<float>(backdrop.a)};
    const auto released = lock_alpha ? scale(scale(laid,original.a/laid.a),amount) : laid;
    const auto result = add(released,scale(original,1-amount));
    *out = {word(result.r),word(result.g),word(result.b),word(result.a)};
    return true;
}

bool aanka_wet_brush_color(AankaRGBA center, AankaRGBA local, AankaRGBA color, float mix_rate, float pigment_load,
                           AankaRGBA16 backdrop, uint16_t alpha, int32_t mode, AankaDab dab,
                           AankaImpasto impasto, AankaPoint point, double grain, AankaRGBA16 *out) {
    const auto picked = add(scale(center,0.72f),scale(local,0.28f));
    auto pigment = add(scale(scale(color,pigment_load),1-mix_rate*picked.a),scale(picked,mix_rate));
    if (impasto.enabled) pigment = shade(pigment,light(dab,impasto,point,grain));
    const auto laid = scale(pigment,channel(alpha));
    if (laid.a <= 0.00001f) return false;
    *out = blend(laid,backdrop,mode);
    return true;
}
