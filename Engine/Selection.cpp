#include "AankaEngine.h"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <memory>
#include <new>
#include <vector>

namespace {
constexpr int side = AANKA_SELECTION_TILE_SIDE;
constexpr size_t samples = side * side;
constexpr uint8_t rejected = 0;
constexpr uint8_t match = 1;
constexpr uint8_t selected = 255;
using RGBA16 = std::array<uint16_t, 4>;

struct SelectionTile {
    std::array<uint8_t, samples> coverage{};
    bool used = false;
};

class ColorSelection {
public:
    ColorSelection(int width, int height, uint16_t tolerance, void *context, AankaReadSelectionTile read)
        : width_(width), height_(height), columns_((width + side - 1) / side),
          rows_((height + side - 1) / side), threshold_(tolerance),
          context_(context), read_(read), tiles_(static_cast<size_t>(columns_) * rows_) {}

    void select(int x, int y, bool contiguous) {
        if (read_(context_, x / side, y / side, pixels_.data())) {
            const auto at = tile_pixel(x, y) * 4;
            std::copy_n(pixels_.begin() + at, 4, reference_.begin());
        }
        if (contiguous) {
            std::vector<AankaPointI> pending{{x, y}};
            while (!pending.empty()) {
                const auto point = pending.back();
                pending.pop_back();
                if (value(point.x, point.y) != match) continue;
                int left = point.x;
                int right = point.x;
                while (left > 0 && value(left - 1, point.y) == match) --left;
                while (right + 1 < width_ && value(right + 1, point.y) == match) ++right;
                for (int column = left; column <= right; ++column) mark(column, point.y);
                for (const int row : {point.y - 1, point.y + 1}) {
                    if (row < 0 || row >= height_) continue;
                    bool previous_match = false;
                    for (int column = left; column <= right; ++column) {
                        const bool matches = value(column, row) == match;
                        if (matches && !previous_match) pending.push_back({column, row});
                        previous_match = matches;
                    }
                }
            }
        } else {
            for (int y = 0; y < height_; ++y) {
                for (int x = 0; x < width_; ++x) {
                    if (value(x, y) == match) mark(x, y);
                }
            }
        }
    }

    void write(AankaWriteSelectionTile sink) {
        for (int row = 0; row < rows_; ++row) {
            for (int column = 0; column < columns_; ++column) {
                const auto &tile = tiles_[row * columns_ + column];
                if (!tile || !tile->used) continue;
                for (auto &value : tile->coverage) value = value == selected ? selected : 0;
                sink(context_, column, row, tile->coverage.data());
            }
        }
    }

private:
    struct AankaPointI { int x, y; };

    static size_t tile_pixel(int x, int y) {
        return (y % side) * side + x % side;
    }

    SelectionTile &tile_at(int x, int y) {
        const int tx = x / side;
        const int ty = y / side;
        auto &tile = tiles_[ty * columns_ + tx];
        if (!tile) {
            tile = std::make_unique<SelectionTile>();
            if (!read_(context_, tx, ty, pixels_.data())) {
                const bool transparent_matches = std::all_of(reference_.begin(), reference_.end(),
                    [this](uint16_t value) { return value <= threshold_; });
                tile->coverage.fill(transparent_matches ? match : rejected);
                return *tile;
            }
            for (size_t i = 0; i < samples; ++i) {
                bool matches = true;
                for (size_t channel = 0; channel < reference_.size(); ++channel) {
                    if (std::abs(int(pixels_[i * 4 + channel]) - reference_[channel]) > threshold_) {
                        matches = false;
                        break;
                    }
                }
                tile->coverage[i] = matches ? match : rejected;
            }
        }
        return *tile;
    }

    uint8_t value(int x, int y) {
        return tile_at(x, y).coverage[tile_pixel(x, y)];
    }

    void mark(int x, int y) {
        auto &tile = tile_at(x, y);
        tile.coverage[tile_pixel(x, y)] = selected;
        tile.used = true;
    }

    const int width_, height_, columns_, rows_;
    const uint16_t threshold_;
    void *context_;
    AankaReadSelectionTile read_;
    std::vector<std::unique_ptr<SelectionTile>> tiles_;
    RGBA16 reference_{};
    std::array<uint16_t, samples * 4> pixels_{};
};
}

bool aanka_select_color(int32_t width, int32_t height, int32_t x, int32_t y, uint16_t threshold,
                        bool contiguous, void *context, AankaReadSelectionTile read, AankaWriteSelectionTile write) {
    if (width <= 0 || height <= 0 || width > 8192 || height > 8192 ||
        x < 0 || y < 0 || x >= width || y >= height || !read || !write) return false;
    try {
        ColorSelection selection(width, height, threshold, context, read);
        selection.select(x, y, contiguous);
        selection.write(write);
        return true;
    } catch (const std::bad_alloc &) {
        return false;
    }
}
