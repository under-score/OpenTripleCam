// AnnexB.h
// Turns length-prefixed video data (Apple encoder) into start codes (NDI).
//
// USAGE
//   annexb_in_place(data, size)   replaces every 4-byte length by 00 00 00 01.
//   Returns false when the lengths do not add up; the data must then be discarded.

#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

static inline bool annexb_in_place(uint8_t *data, size_t size) {
    size_t at = 0;
    while (at < size) {
        if (size - at < 4) return false;
        size_t length = ((size_t)data[at] << 24) | ((size_t)data[at + 1] << 16) | ((size_t)data[at + 2] << 8) | data[at + 3];
        if (length == 0 || length > size - at - 4) return false;
        data[at] = data[at + 1] = data[at + 2] = 0;
        data[at + 3] = 1;
        at += 4 + length;
    }
    return size > 0;
}
