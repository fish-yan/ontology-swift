#include "CRIPEMD160.h"
#include <crypto/ripemd160.h>

int ont_ripemd160(const uint8_t *input, size_t length, uint8_t output[20]) {
    if ((!input && length) || !output) return 0;
    CRIPEMD160 hash;
    // Avoid passing a null pointer even for an empty Swift Data buffer.
    if (length) hash.Write(input, length);
    hash.Finalize(output);
    return 1;
}
