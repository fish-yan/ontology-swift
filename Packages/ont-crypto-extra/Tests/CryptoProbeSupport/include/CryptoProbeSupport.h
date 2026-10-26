#ifndef ONT_CRYPTO_PROBE_H
#define ONT_CRYPTO_PROBE_H
#include <stddef.h>
#include <stdint.h>
// Test-only EVP adapter. Inputs and outputs are raw r || s, never Go headers.
int ont_probe_verify(const char *group, const char *digest, const uint8_t *public_key, size_t public_length,
    const uint8_t *message, size_t message_length, const uint8_t *signature, size_t signature_length);
int ont_probe_sign(const char *group, const char *digest, const uint8_t *private_key, size_t private_length,
    const uint8_t *public_key, size_t public_length, const uint8_t *message, size_t message_length,
    uint8_t *output, size_t output_length);
#endif
