#ifndef AANKA_BRIDGE_H
#define AANKA_BRIDGE_H

#include "../../Engine/include/AankaEngine.h"
#include <CoreGraphics/CoreGraphics.h>

#ifdef __cplusplus
extern "C" {
#endif

// Draw an even-odd path into a top-down grayscale coverage buffer owned by the caller.
bool aanka_mac_path_coverage(CGPathRef path, uint8_t *coverage, size_t width, size_t height,
                             double translation_x, double translation_y);

#ifdef __cplusplus
}
#endif
#endif
