#include "AankaEngine.h"

#include <array>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <cstring>
#include <unistd.h>

namespace {
void check(bool condition, const char *message) {
    if (condition) return;
    std::cerr << message << '\n';
    std::exit(EXIT_FAILURE);
}

bool close(float a, float b) {
    return std::abs(a - b) < 0.00001f;
}

void native_archive() {
    char path[] = "/tmp/aanka-archive-check.XXXXXX";
    const int fd = mkstemp(path);
    check(fd >= 0,"Create a temporary archive");
    ::close(fd);
    const uint8_t document[] = {1,2,128,255,3};
    auto *writer = aanka_archive_writer(path);
    check(writer && aanka_archive_add(writer,"drawing.json",document,sizeof document) &&
          aanka_archive_add(writer,"metadata.json",nullptr,0) && aanka_archive_close(writer),
          "Write a drawing with two archive members");
    void *data = nullptr;
    size_t size = 0;
    check(aanka_archive_read(path,"drawing.json",3,&data,&size) == AANKA_ARCHIVE_LIMIT && !data,
          "Archive read enforces expanded member limits");
    check(aanka_archive_read(path,"drawing.json",sizeof document,&data,&size) == AANKA_ARCHIVE_OK &&
          size == sizeof document && std::memcmp(data,document,size) == 0,"Round-trip drawing bytes");
    aanka_archive_release(data);
    check(aanka_archive_read(path,"missing.json",4096,&data,&size) == AANKA_ARCHIVE_INVALID && !data,
          "Reject missing required members");
    unlink(path);
}

void stroke_input() {
    AankaTabletContact tablet{};
    aanka_tablet_reset_readings(&tablet);
    const auto start = aanka_normalize_pen({0,0,0.2,2,-2,1});
    aanka_tablet_begin(&tablet,3,start);
    check(start.tilt_x == 1 && start.tilt_y == -1 && tablet.count == 1 &&
          !aanka_tablet_advance(&tablet,3,start) && !aanka_tablet_advance(&tablet,2,start),
          "Normalize tilt and suppress duplicates and unrelated devices");
    const AankaPoint curve[] = {{0,0},{0.2,0.7},{1,1}};
    check(std::abs(aanka_transfer_curve(curve,3,true,0.2)-0.7) < 0.000001,
          "Pressure curve hits its authored knot");
    struct Marks { std::array<AankaPenPoint,4> samples{}; int count = 0; } marks;
    const auto path = aanka_resample_stroke({{1,0},3,false},start,{10,0,0.8,0,0,2},0,false,false,&marks,nullptr,
        [](void *context,AankaPoint,AankaPenPoint pen) {
            auto &result = *static_cast<Marks *>(context);
            result.samples[result.count++] = pen;
            return 3.0;
        });
    check(marks.count == 3 && marks.samples[0].x == 3 && marks.samples[2].x == 9 &&
          std::abs(marks.samples[0].pressure-0.38) < 0.000001 && path.remaining == 2,
          "Resampling preserves dab distance, pressure and remainder");
    const uint8_t compressed[] = {0,2,254,73};
    uint8_t unpacked[3]{};
    size_t consumed = 0;
    check(aanka_unpack_rows(compressed,sizeof compressed,3,1,unpacked,&consumed) &&
          consumed == sizeof compressed && unpacked[0] == 73 && unpacked[2] == 73,"Decode a complete packed row");
    check(!aanka_unpack_rows(compressed,sizeof compressed,2,1,unpacked,&consumed),
          "Reject a packed row that expands beyond the declared width");
}

void document_layers() {
    const AankaDocumentID first{4,1}, second{7,1}, third{9,2};
    auto layers = std::array<AankaDocumentLayer,3>{{{first,{},false,true},{second,first,true,false},
                                                    {third,first,true,true}}};
    check(aanka_validate_layers(layers.data(),layers.size()), "Accept a valid layered document");
    layers[0].has_parent = true;
    layers[0].parent = third;
    check(!aanka_validate_layers(layers.data(),layers.size()), "Reject cyclic layer ancestry");
    layers[0].has_parent = false;
    layers[2].parent = second;
    check(!aanka_validate_layers(layers.data(),layers.size()), "Reject non-group layer parents");
    layers[2].parent = first;
    layers[2].id = second;
    check(!aanka_validate_layers(layers.data(),layers.size()), "Reject duplicate layer IDs");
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
    native_archive();
    document_layers();
    stroke_input();
    compositing();
    adjustments();
    stabilization();
    raster_tools();
    brush_dabs();
    pigment_mixing();
    transforms();
}
