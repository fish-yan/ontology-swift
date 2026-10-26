#ifndef ONT_SECP_BRIDGE_H
#define ONT_SECP_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
// Input/output sizes in names are byte counts. All functions return 1 on success.
int ont_secp_generate(uint8_t secret32[32]);
int ont_secp_public(const uint8_t secret32[32], uint8_t *output, size_t output_length);
int ont_secp_normalize(const uint8_t *public_key, size_t public_length, uint8_t *output, size_t output_length);
int ont_secp_sign(const uint8_t secret32[32], const uint8_t digest32[32], uint8_t signature64[64], int *recovery_id);
int ont_secp_verify(const uint8_t *public_key, size_t public_length, const uint8_t digest32[32],
    const uint8_t signature64[64], int recovery_id, int recover);
int ont_secp_recover(const uint8_t digest32[32], const uint8_t signature64[64],
    int recovery_id, uint8_t public65[65]);
#endif
