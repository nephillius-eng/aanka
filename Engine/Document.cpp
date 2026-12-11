#include "AankaEngine.h"

#include <algorithm>
#include <array>
#include <numeric>

namespace {
bool less(AankaDocumentID a, AankaDocumentID b) {
    return a.first < b.first || (a.first == b.first && a.second < b.second);
}

bool equal(AankaDocumentID a, AankaDocumentID b) {
    return a.first == b.first && a.second == b.second;
}
}

bool aanka_validate_layers(const AankaDocumentLayer *layers, size_t count) {
    std::array<size_t,512> order;
    if (!layers || count == 0 || count > order.size()) return false;
    const auto end = order.begin()+count;
    std::iota(order.begin(),end,0);
    std::sort(order.begin(),end,[layers](size_t a, size_t b) { return less(layers[a].id,layers[b].id); });
    for (size_t i = 1; i < count; ++i) {
        if (equal(layers[order[i-1]].id,layers[order[i]].id)) return false;
    }
    for (size_t i = 0; i < count; ++i) {
        size_t index = i, depth = 1;
        while (layers[index].has_parent) {
            if (++depth > 32) return false;
            const auto requested = layers[index].parent;
            const auto parent = std::lower_bound(order.begin(),end,requested,
                [layers](size_t candidate,AankaDocumentID id) { return less(layers[candidate].id,id); });
            if (parent == end || !equal(layers[*parent].id,requested) || !layers[*parent].is_group) return false;
            index = *parent;
        }
    }
    return true;
}
