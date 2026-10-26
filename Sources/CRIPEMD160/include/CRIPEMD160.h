#ifndef ONT_RIPEMD160_H
#define ONT_RIPEMD160_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
int ont_ripemd160(const uint8_t *input, size_t length, uint8_t output[20]);
#ifdef __cplusplus
}
#endif
#endif
