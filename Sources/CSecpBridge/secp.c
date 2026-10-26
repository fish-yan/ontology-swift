#include "CSecpBridge.h"
#include <secp256k1.h>
#include <secp256k1_recovery.h>
#include <Security/SecRandom.h>
#include <string.h>

static secp256k1_context *secret_context(void) {
    uint8_t seed[32];
    secp256k1_context *context = secp256k1_context_create(SECP256K1_CONTEXT_NONE);
    if (!context) return NULL;
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(seed), seed) != 0
        || secp256k1_context_randomize(context, seed) != 1) {
        secp256k1_context_destroy(context); context = NULL;
    }
    memset(seed, 0, sizeof(seed));
    return context;
}

int ont_secp_generate(uint8_t secret32[32]) {
    if (!secret32) return 0;
    for (int attempt = 0; attempt < 128; attempt++) {
        if (SecRandomCopyBytes(kSecRandomDefault, 32, secret32) != 0) return 0;
        if (secp256k1_ec_seckey_verify(secp256k1_context_static, secret32) == 1) return 1;
    }
    memset(secret32, 0, 32); return 0;
}

static int serialize(const secp256k1_context *context, const secp256k1_pubkey *key,
    uint8_t *output, size_t output_length) {
    if (!output || (output_length != 33 && output_length != 65)) return 0;
    size_t length = output_length;
    return secp256k1_ec_pubkey_serialize(context, output, &length, key,
        output_length == 33 ? SECP256K1_EC_COMPRESSED : SECP256K1_EC_UNCOMPRESSED) == 1
        && length == output_length;
}

int ont_secp_public(const uint8_t secret32[32], uint8_t *output, size_t output_length) {
    if (!secret32 || !output) return 0;
    secp256k1_context *context = secret_context();
    if (!context) return 0;
    secp256k1_pubkey key;
    int result = secp256k1_ec_pubkey_create(context, &key, secret32) == 1
        && serialize(context, &key, output, output_length);
    secp256k1_context_destroy(context); return result;
}

int ont_secp_normalize(const uint8_t *public_key, size_t public_length, uint8_t *output, size_t output_length) {
    if (!public_key || !output || (public_length != 33 && public_length != 65)) return 0;
    secp256k1_pubkey key;
    return secp256k1_ec_pubkey_parse(secp256k1_context_static, &key, public_key, public_length) == 1
        && serialize(secp256k1_context_static, &key, output, output_length);
}

int ont_secp_sign(const uint8_t secret32[32], const uint8_t digest32[32], uint8_t signature64[64], int *recovery_id) {
    if (!secret32 || !digest32 || !signature64 || !recovery_id) return 0;
    secp256k1_context *context = secret_context();
    if (!context) return 0;
    secp256k1_ecdsa_recoverable_signature signature;
    int result = secp256k1_ecdsa_sign_recoverable(context, &signature, digest32, secret32, NULL, NULL) == 1
        && secp256k1_ecdsa_recoverable_signature_serialize_compact(context, signature64, recovery_id, &signature) == 1;
    secp256k1_context_destroy(context); return result;
}

int ont_secp_verify(const uint8_t *public_key, size_t public_length, const uint8_t digest32[32],
    const uint8_t signature64[64], int recovery_id, int recover) {
    if (!public_key || !digest32 || !signature64 || (public_length != 33 && public_length != 65)) return 0;
    const secp256k1_context *context = secp256k1_context_static;
    secp256k1_pubkey expected;
    if (secp256k1_ec_pubkey_parse(context, &expected, public_key, public_length) != 1) return 0;
    if (recover) {
        if (recovery_id < 0 || recovery_id > 3) return 0;
        secp256k1_ecdsa_recoverable_signature signature;
        secp256k1_pubkey recovered;
        return secp256k1_ecdsa_recoverable_signature_parse_compact(context, &signature, signature64, recovery_id) == 1
            && secp256k1_ecdsa_recover(context, &recovered, &signature, digest32) == 1
            && secp256k1_ec_pubkey_cmp(context, &expected, &recovered) == 0;
    }
    secp256k1_ecdsa_signature signature;
    return secp256k1_ecdsa_signature_parse_compact(context, &signature, signature64) == 1
        && secp256k1_ecdsa_verify(context, &signature, digest32, &expected) == 1;
}

int ont_secp_recover(const uint8_t digest32[32], const uint8_t signature64[64],
    int recovery_id, uint8_t public65[65]) {
    if (!digest32 || !signature64 || !public65 || recovery_id < 0 || recovery_id > 1) return 0;
    const secp256k1_context *context = secp256k1_context_static;
    secp256k1_ecdsa_recoverable_signature signature;
    secp256k1_ecdsa_signature standard;
    secp256k1_pubkey recovered;
    return secp256k1_ecdsa_recoverable_signature_parse_compact(context, &signature, signature64, recovery_id) == 1
        && secp256k1_ecdsa_recoverable_signature_convert(context, &standard, &signature) == 1
        && secp256k1_ecdsa_signature_normalize(context, NULL, &standard) == 0
        && secp256k1_ecdsa_recover(context, &recovered, &signature, digest32) == 1
        && serialize(context, &recovered, public65, 65);
}
