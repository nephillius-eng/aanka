#include "AankaEngine.h"

#include <array>
#include <cmath>
#include <cstdlib>
#include <iostream>

namespace {
void check(bool condition, const char *message) {
    if (condition) return;
    std::cerr << message << '\n';
    std::exit(EXIT_FAILURE);
}

bool close(float a, float b) {
    return std::abs(a - b) < 0.00001f;
}

void compositing() {
    const AankaRGBA backdrop{0.2f, 0.3f, 0.4f, 0.6f};
    const AankaRGBA source{0.3f, 0.15f, 0.05f, 0.5f};

    for (int32_t mode = AANKA_NORMAL; mode <= AANKA_LUMINOSITY; ++mode) {
        const auto p = aanka_composite_pixel(source, backdrop, mode);
        check(close(p.a, 0.8f), "Blend modes must preserve the expected OVER alpha");
        check(std::isfinite(p.r) && p.r >= 0 && p.r <= p.a, "Blend modes must remain premultiplied");
        const auto unchanged = aanka_composite_pixel({}, backdrop, mode);
        check(close(unchanged.a, backdrop.a) && close(unchanged.r, backdrop.r), "Transparent input is a no-op");
    }

    std::array<AankaRGBA, 2> sources{source, source};
    std::array<AankaRGBA, 2> results{backdrop, backdrop};
    const float mask[] = {0, 0.5f};
    const float clip[] = {0.6f, 0.6f};
    aanka_composite_tile(sources.data(), results.data(), 2, 1, mask, clip, nullptr, 1, AANKA_NORMAL, 0, 0);
    check(close(results[0].r, backdrop.r), "Mask coverage zero protects the backdrop");
    check(close(results[1].a, backdrop.a) && results[1].r > backdrop.r, "Clipping retains backdrop alpha");

    const AankaRGBA translucent{0.375f, 0, 0, 0.5f};
    std::array<uint16_t, 4> words{};
    std::array<uint8_t, 4> bytes{};
    check(aanka_encode_tile(&translucent, 1, words.data(), true), "16-bit tile is visible");
    check(aanka_encode_tile(&translucent, 1, bytes.data(), false), "8-bit tile is visible");
    check(words[0] == 24576 && words[3] == 32768 && bytes[0] == 96 && bytes[3] == 128,
          "Tile encoding rounds to the expected 8/16-bit values");
}

void adjustments() {
    std::array<AankaRGBA, 2> pixels{{{0.17f, 0.1f, 0.05f, 0.5f}, {0.17f, 0.1f, 0.05f, 0.5f}}};
    const float mask[] = {0, 1};
    aanka_adjust_tile(pixels.data(), pixels.size(), mask, 0.5f, {AANKA_ADJUST_INVERT, 0, 0, 0}, nullptr, 0);
    check(close(pixels[0].r, 0.17f) && close(pixels[1].r, 0.25f) && close(pixels[1].a, 0.5f),
          "Adjustments respect coverage, opacity and premultiplied alpha");
    const float identity[] = {0, 0.5f, 1};
    aanka_adjust_tile(pixels.data(), pixels.size(), nullptr, 1, {AANKA_ADJUST_CURVE, 0, 0, 0}, identity, 3);
    check(close(pixels[1].r, 0.25f), "Linear curve remains neutral");
}

struct SelectionFixture {
    std::array<uint8_t, 130> coverage{};
};

bool read_selection_tile(void *, int32_t tile_x, int32_t, uint16_t *pixels) {
    for (int row = 0; row < 64; ++row) {
        for (int column = 0; column < 64; ++column) {
            const int x = tile_x * 64 + column;
            const int index = (row * 64 + column) * 4;
            pixels[index] = x == 64 ? 1000 : 0;
            pixels[index + 1] = 0;
            pixels[index + 2] = 0;
            pixels[index + 3] = x == 64 ? 65535 : 0;
        }
    }
    return true;
}

void write_selection_tile(void *context, int32_t tile_x, int32_t, const uint8_t *coverage) {
    auto &result = *static_cast<SelectionFixture *>(context);
    for (int x = tile_x * 64; x < std::min(130, (tile_x + 1) * 64); ++x) {
        result.coverage[x] = coverage[x % 64];
    }
}

void raster_tools() {
    SelectionFixture region{}, colors{};
    check(aanka_select_color(130, 9, 4, 4, 0, true, &region, read_selection_tile, write_selection_tile),
          "Contiguous selection succeeds across a sparse tile row");
    check(region.coverage[0] == 255 && region.coverage[63] == 255 &&
          region.coverage[64] == 0 && region.coverage[65] == 0, "A wall on a tile edge blocks fill");
    check(aanka_select_color(130, 9, 4, 4, 0, false, &colors, read_selection_tile, write_selection_tile),
          "Color Range selection can cover disconnected matches");
    check(colors.coverage[64] == 0 && colors.coverage[65] == 255 && colors.coverage[129] == 255,
          "Disconnected and partial tiles are selected without crossing image bounds");

    const AankaGradient gradient{{0, 0}, {10, 0}, {1, 0, 0, 1}, {}, false};
    const auto middle = aanka_gradient_sample(gradient, 5, 3);
    check(close(middle.r, 0.5f) && close(middle.a, 0.5f), "A transparent gradient interpolates premultiplied color");
    const auto locked = aanka_paint_pixel({0, 0, 0, 32768}, {1, 0, 0, 1}, 1, true);
    check(locked.r == 32768 && locked.a == 32768, "Raster painting preserves partially transparent alpha lock");
}

void transforms() {
    const AankaRect source{5, 15, 100, 100};
    const AankaPoint quad[] = {{20, 20}, {220, 20}, {20, 120}, {220, 120}};
    auto *mapping = aanka_transform_create(source, quad, 4);
    check(mapping != nullptr, "A valid projective transform can be prepared");
    AankaPoint mapped{};
    check(aanka_transform_inverse(mapping, {120, 70}, &mapped) && mapped.x == 55 && mapped.y == 65,
          "Projective inverse maps the destination center into the source");
    check(!aanka_transform_inverse(mapping, {220, 120}, &mapped), "Source bounds are half-open");
    aanka_transform_destroy(mapping);
    const AankaPoint mesh[] = {
        {0, 0}, {50, 0}, {100, 0},
        {0, 50}, {50, 50}, {100, 50},
        {0, 100}, {50, 100}, {100, 100}
    };
    mapping = aanka_transform_create(source, mesh, 9);
    check(mapping && aanka_transform_inverse(mapping, {75, 25}, &mapped) && mapped.x == 80 && mapped.y == 40,
          "Mesh inverse uses the matching bilinear cell");
    aanka_transform_destroy(mapping);
    const AankaPoint crossing[] = {{0, 0}, {100, 0}, {100, 100}, {0, 100}};
    check(!aanka_transform_create(source, crossing, 4), "Crossed projective corners are rejected");
}

void pigment_mixing() {
    const AankaRGBA yellow{1, 1, 0, 1}, blue{0, 0, 1, 1};
    const auto green = aanka_mix_pigment(yellow, blue, 0.5f);
    check(green.g > 0.4f && green.g > green.r && green.g > green.b && green.a == 1,
          "Blue and yellow paint mix to green");
    const auto diluted = aanka_mix_pigment({}, yellow, 0.25f);
    check(diluted.a == 0.25f && diluted.g == diluted.a && diluted.b == 0,
          "Transparent pickup changes coverage without darkening pigment");
    const AankaRGBA teal{0.16f, 0.32f, 0.38f, 0.4f};
    const auto unchanged = aanka_mix_pigment(teal,teal,0.7f);
    check(std::abs(unchanged.r-teal.r) < 0.0001f && std::abs(unchanged.g-teal.g) < 0.0001f &&
          std::abs(unchanged.b-teal.b) < 0.0001f, "Mixing identical pigment preserves color");
}

void brush_dabs() {
    const AankaDab dab{{1, 1}, 1, 1, 0, 1, 1, AANKA_DAB_CRISP, AANKA_DAB_ROUND,
                      {1, 0, 0, 1, 0, 0}};
    const uint16_t samples[] = {65535, 0, 32768, 16384};
    double tile[4]{};
    aanka_sample_dab(dab, {samples, 2, 2, 1, true, false}, 0, 0, 2, 2, tile);
    check(tile[0] == 0 && tile[1] == 1 && tile[2] == 16384.0 / 65535 && tile[3] == 32768.0 / 65535,
          "Sampled dabs preserve 16-bit coverage and reflect tip coordinates");

    auto translated = dab;
    translated.inverse.tx = -1;
    aanka_sample_dab(translated, {}, 0, 0, 2, 2, tile);
    check(tile[0] == 0 && tile[1] == 1 && tile[2] == 0 && tile[3] == 1,
          "Procedural dabs sample through the inverse symmetry transform");

    auto square = dab;
    square.radius = 0.6;
    square.style = AANKA_DAB_SQUARE;
    aanka_sample_dab(square, {}, 0, 0, 2, 2, tile);
    check(tile[0] == 1 && tile[1] == 1 && tile[2] == 1 && tile[3] == 1,
          "The pixel pencil retains sharp square corners");
}

void stabilization() {
    AankaStrokeFilter state{};
    aanka_stroke_begin(&state, {0, 0, 0.25, 1});
    const AankaStabilization settings{AANKA_STABILIZER_EXPONENTIAL, AANKA_SPEED_FIXED, 0.7, 0.55, 25, false};
    const AankaStrokeSample input{80, 24, 0.75, 1.016};
    const auto filtered = aanka_stroke_update(&state, input, settings, false);
    check(filtered.x > 0 && filtered.x < 80 && filtered.pressure > 0.25 && filtered.pressure < 0.75,
          "Stabilization filters position and pressure");
    const auto final = aanka_stroke_update(&state, input, settings, true);
    check(final.x == input.x && final.pressure == input.pressure && state.speed > 0,
          "Release and velocity are preserved");
}
}

int main() {
    compositing();
    adjustments();
    stabilization();
    raster_tools();
    brush_dabs();
    pigment_mixing();
    transforms();
}
