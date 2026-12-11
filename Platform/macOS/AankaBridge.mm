#include "AankaBridge.h"

#include <cstring>

bool aanka_mac_path_coverage(CGPathRef path, uint8_t *coverage, size_t width, size_t height,
                             double translation_x, double translation_y) {
    const auto space = CGColorSpaceCreateDeviceGray();
    if (!space) return false;
    std::memset(coverage, 0, width * height);
    const auto context = CGBitmapContextCreate(coverage, width, height, 8, width, space, kCGImageAlphaNone);
    CGColorSpaceRelease(space);
    if (!context) return false;
    CGContextTranslateCTM(context, translation_x, translation_y);
    CGContextScaleCTM(context, 1, -1);
    CGContextSetGrayFillColor(context, 1, 1);
    CGContextAddPath(context, path);
    CGContextEOFillPath(context);
    CGContextRelease(context);
    return true;
}
