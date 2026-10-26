#ifndef ONT_OPENSSL_BRIDGE_H
#define ONT_OPENSSL_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
// Only P224 (1) and SM2 curve (20); secp256k1 stays in swift-secp256k1.
int ont_extra_generate(int curve, uint8_t *output, size_t output_length);
int ont_extra_public(int curve, const uint8_t *secret, size_t secret_length, uint8_t *output, size_t output_length);
int ont_extra_normalize(int curve, const uint8_t *input, size_t input_length, uint8_t *output, size_t output_length);
int ont_extra_digest(const char *name, const uint8_t *input, size_t input_length, uint8_t *output, size_t output_length);
int ont_extra_sign(int curve, int sm2, const uint8_t *secret, size_t secret_length,
    const uint8_t *payload, size_t payload_length, const uint8_t *identity, size_t identity_length,
    uint8_t *output, size_t output_length);
// Returns 1 valid, 0 invalid, -1 backend failure.
int ont_extra_verify(int curve, int sm2, const uint8_t *public_key, size_t public_length,
    const uint8_t *payload, size_t payload_length, const uint8_t *identity, size_t identity_length,
    const uint8_t *signature, size_t signature_length);
#endif
