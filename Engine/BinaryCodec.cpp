#include "AankaEngine.h"

#include <cstring>
#include <limits>

bool aanka_unpack_rows(const uint8_t *input, size_t available, size_t width, size_t rows,
                       uint8_t *output, size_t *consumed) {
    if (!consumed || rows > available/2 || (rows && width > std::numeric_limits<size_t>::max()/rows) ||
        (rows && !input) || (rows && width && !output)) return false;
    size_t at = rows*2;
    for (size_t row = 0; row < rows; ++row) {
        const size_t count = (static_cast<size_t>(input[row*2])<<8) | input[row*2+1];
        if (count > available-at) return false;
        const size_t end = at+count;
        size_t offset = 0;
        while (at < end) {
            const unsigned command = input[at++];
            if (command == 128) continue;
            const size_t bytes = command < 128 ? command+1 : 257-command;
            if (bytes > width-offset) return false;
            if (command < 128) {
                if (bytes > end-at) return false;
                std::memcpy(output+row*width+offset,input+at,bytes);
                at += bytes;
            } else {
                if (at == end) return false;
                std::memset(output+row*width+offset,input[at++],bytes);
            }
            offset += bytes;
        }
        if (offset != width) return false;
    }
    *consumed = at;
    return true;
}
