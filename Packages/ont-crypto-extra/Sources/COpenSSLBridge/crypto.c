#include "COpenSSLBridge.h"
#include <openssl/ec.h>
#include <openssl/evp.h>
#include <openssl/core_names.h>
#include <openssl/param_build.h>
#include <openssl/ecdsa.h>
#include <openssl/obj_mac.h>
#include <string.h>

static int curve_nid(int curve) { return curve == 1 ? NID_secp224r1 : curve == 20 ? NID_sm2 : NID_undef; }
static size_t scalar_size(int curve) { return curve == 1 ? 28 : curve == 20 ? 32 : 0; }

int ont_extra_sm2_can_sign(const uint8_t *secret, size_t secret_length) {
    if (!secret || secret_length != 32) return 0;
    int result = -1;
    EC_GROUP *group = EC_GROUP_new_by_curve_name(NID_sm2);
    BIGNUM *bound = group ? BN_dup(EC_GROUP_get0_order(group)) : NULL;
    BIGNUM *scalar = BN_secure_new();
    if (!group || !bound || !scalar || !BN_bin2bn(secret, 32, scalar) || BN_sub_word(bound, 1) != 1) goto cleanup;
    result = !BN_is_zero(scalar) && BN_cmp(scalar, bound) < 0;
cleanup:
    BN_clear_free(scalar); BN_free(bound); EC_GROUP_free(group); return result;
}

int ont_extra_p256_tweak(const uint8_t public33[33], const uint8_t tweak32[32], uint8_t output33[33]) {
    if (!public33 || !tweak32 || !output33 || (public33[0] != 2 && public33[0] != 3)) return 0;
    int result = -1;
    EC_GROUP *group = EC_GROUP_new_by_curve_name(NID_X9_62_prime256v1);
    BN_CTX *context = BN_CTX_new();
    BIGNUM *tweak = BN_bin2bn(tweak32, 32, NULL);
    EC_POINT *parent = group ? EC_POINT_new(group) : NULL;
    EC_POINT *delta = group ? EC_POINT_new(group) : NULL;
    EC_POINT *child = group ? EC_POINT_new(group) : NULL;
    if (!group || !context || !tweak || !parent || !delta || !child) goto cleanup;
    if (EC_POINT_oct2point(group, parent, public33, 33, context) != 1
        || EC_POINT_is_on_curve(group, parent, context) != 1) { result = 0; goto cleanup; }
    // OpenSSL performs scalar reduction and all curve arithmetic, including
    // zero/N tweaks; infinity as a final result is not a valid child key.
    if (EC_POINT_mul(group, delta, tweak, NULL, NULL, context) != 1
        || EC_POINT_add(group, child, parent, delta, context) != 1) goto cleanup;
    if (EC_POINT_is_at_infinity(group, child)) { result = 0; goto cleanup; }
    result = EC_POINT_point2oct(group, child, POINT_CONVERSION_COMPRESSED, output33, 33, context) == 33 ? 1 : -1;
cleanup:
    EC_POINT_free(child); EC_POINT_free(delta); EC_POINT_free(parent);
    BN_clear_free(tweak); BN_CTX_free(context); EC_GROUP_free(group); return result;
}

// OpenSSL 3's EC key manager rejects NID_sm2, while Go permits ECDSA on
// this curve. Use OpenSSL's maintained compatibility API for this combination
// only; do not implement ECDSA or change the curve/domain parameters ourselves.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static int sm2_curve_ecdsa(const uint8_t *secret, const uint8_t *public_key,
    size_t public_length, const uint8_t *digest, size_t digest_length,
    const uint8_t *signature, uint8_t *output) {
    int result = -1;
    EC_KEY *key = EC_KEY_new_by_curve_name(NID_sm2);
    BIGNUM *scalar = NULL, *r = NULL, *s = NULL;
    EC_POINT *point = NULL;
    ECDSA_SIG *pair = NULL;
    if (!key) goto cleanup;
    const EC_GROUP *group = EC_KEY_get0_group(key);
    point = EC_POINT_new(group);
    if (!point || EC_POINT_oct2point(group, point, public_key, public_length, NULL) != 1
        || EC_KEY_set_public_key(key, point) != 1) goto cleanup;
    if (secret) {
        scalar = BN_secure_new();
        if (!scalar || !BN_bin2bn(secret, 32, scalar)) goto cleanup;
        BN_set_flags(scalar, BN_FLG_CONSTTIME);
        if (EC_KEY_set_private_key(key, scalar) != 1) goto cleanup;
        pair = ECDSA_do_sign(digest, (int)digest_length, key);
        if (!pair) goto cleanup;
        result = BN_bn2binpad(ECDSA_SIG_get0_r(pair), output, 32) == 32
            && BN_bn2binpad(ECDSA_SIG_get0_s(pair), output + 32, 32) == 32;
    } else {
        pair = ECDSA_SIG_new();
        r = BN_bin2bn(signature, 32, NULL);
        s = BN_bin2bn(signature + 32, 32, NULL);
        if (!pair || !r || !s || !ECDSA_SIG_set0(pair, r, s)) goto cleanup;
        r = s = NULL;
        result = ECDSA_do_verify(digest, (int)digest_length, pair, key) == 1;
    }
cleanup:
    BN_clear_free(scalar); BN_free(r); BN_free(s); ECDSA_SIG_free(pair);
    EC_POINT_free(point); EC_KEY_free(key); return result;
}
#pragma clang diagnostic pop

int ont_extra_generate(int curve, uint8_t *output, size_t output_length) {
    size_t size = scalar_size(curve);
    if (!output || size == 0 || output_length != size) return 0;
    int result = 0;
    EC_GROUP *group = EC_GROUP_new_by_curve_name(curve_nid(curve));
    BIGNUM *secret = BN_secure_new();
    BIGNUM *bound = group ? BN_dup(EC_GROUP_get0_order(group)) : NULL;
    if (!group || !secret || !bound) goto cleanup;
    // SM2 signing needs inverse(1+d) mod N; d=N-1 has no inverse.
    // Imports still permit that scalar for valid ECDSA-on-SM2-curve use.
    if (curve == 20 && BN_sub_word(bound, 1) != 1) goto cleanup;
    BN_set_flags(secret, BN_FLG_CONSTTIME);
    for (int attempt = 0; attempt < 128; attempt++) {
        if (BN_priv_rand_range(secret, bound) != 1) goto cleanup;
        if (!BN_is_zero(secret)) {
            result = BN_bn2binpad(secret, output, (int)size) == (int)size;
            break;
        }
    }
cleanup:
    BN_clear_free(secret); BN_free(bound); EC_GROUP_free(group); return result;
}

int ont_extra_public(int curve, const uint8_t *secret, size_t secret_length, uint8_t *output, size_t output_length) {
    size_t size = scalar_size(curve);
    if (!secret || !output || size == 0 || secret_length != size || output_length != size + 1) return 0;
    int result = 0;
    EC_GROUP *group = EC_GROUP_new_by_curve_name(curve_nid(curve));
    BN_CTX *context = BN_CTX_secure_new();
    BIGNUM *scalar = BN_secure_new();
    EC_POINT *point = group ? EC_POINT_new(group) : NULL;
    if (!group || !context || !scalar || !point || !BN_bin2bn(secret, (int)size, scalar)) goto cleanup;
    BN_set_flags(scalar, BN_FLG_CONSTTIME);
    if (BN_is_zero(scalar) || BN_cmp(scalar, EC_GROUP_get0_order(group)) >= 0) goto cleanup;
    if (EC_POINT_mul(group, point, scalar, NULL, NULL, context) != 1) goto cleanup;
    result = EC_POINT_point2oct(group, point, POINT_CONVERSION_COMPRESSED, output, output_length, context) == output_length;
cleanup:
    EC_POINT_clear_free(point); BN_clear_free(scalar); BN_CTX_free(context); EC_GROUP_free(group); return result;
}

int ont_extra_normalize(int curve, const uint8_t *input, size_t input_length, uint8_t *output, size_t output_length) {
    size_t size = scalar_size(curve);
    if (!input || !output || size == 0 || (output_length != size + 1 && output_length != size * 2 + 1)) return 0;
    if (!((input_length == size + 1 && (input[0] == 2 || input[0] == 3))
        || (input_length == size * 2 + 1 && input[0] == 4))) return 0;
    int result = 0;
    EC_GROUP *group = EC_GROUP_new_by_curve_name(curve_nid(curve));
    BN_CTX *context = BN_CTX_new();
    EC_POINT *point = group ? EC_POINT_new(group) : NULL;
    if (!group || !context || !point) goto cleanup;
    if (EC_POINT_oct2point(group, point, input, input_length, context) != 1
        || EC_POINT_is_at_infinity(group, point) != 0 || EC_POINT_is_on_curve(group, point, context) != 1) goto cleanup;
    result = EC_POINT_point2oct(group, point,
        output_length == size + 1 ? POINT_CONVERSION_COMPRESSED : POINT_CONVERSION_UNCOMPRESSED,
        output, output_length, context) == output_length;
cleanup:
    EC_POINT_free(point); BN_CTX_free(context); EC_GROUP_free(group); return result;
}

int ont_extra_digest(const char *name, const uint8_t *input, size_t input_length, uint8_t *output, size_t output_length) {
    if (!name || (!input && input_length) || !output) return 0;
    int result = 0;
    EVP_MD *digest = EVP_MD_fetch(NULL, name, NULL);
    unsigned int written = 0;
    if (!digest || EVP_MD_get_size(digest) <= 0 || (size_t)EVP_MD_get_size(digest) != output_length) goto cleanup;
    result = EVP_Digest(input, input_length, output, &written, digest, NULL) == 1 && written == output_length;
cleanup:
    EVP_MD_free(digest); return result;
}

static EVP_PKEY *import_key(int curve, int sm2, const uint8_t *public_key, size_t public_length,
    const uint8_t *private_key, size_t private_length) {
    EVP_PKEY *key = NULL;
    const char *group = curve == 1 ? "secp224r1" : curve == 20 ? "SM2" : NULL;
    if (!group || (sm2 && curve != 20) || !public_key) return NULL;
    EVP_PKEY_CTX *context = EVP_PKEY_CTX_new_from_name(NULL, sm2 ? "SM2" : "EC", NULL);
    OSSL_PARAM_BLD *builder = OSSL_PARAM_BLD_new();
    OSSL_PARAM *params = NULL;
    BIGNUM *scalar = NULL;
    if (!context || !builder) goto cleanup;
    if (!OSSL_PARAM_BLD_push_utf8_string(builder, OSSL_PKEY_PARAM_GROUP_NAME, group, 0)
        || !OSSL_PARAM_BLD_push_octet_string(builder, OSSL_PKEY_PARAM_PUB_KEY, public_key, public_length)) goto cleanup;
    if (private_key) {
        scalar = BN_secure_new();
        if (!scalar || !BN_bin2bn(private_key, (int)private_length, scalar)) goto cleanup;
        BN_set_flags(scalar, BN_FLG_CONSTTIME);
        if (!OSSL_PARAM_BLD_push_BN(builder, OSSL_PKEY_PARAM_PRIV_KEY, scalar)) goto cleanup;
    }
    params = OSSL_PARAM_BLD_to_param(builder);
    if (!params || EVP_PKEY_fromdata_init(context) <= 0 || EVP_PKEY_fromdata(context, &key,
        private_key ? EVP_PKEY_KEYPAIR : EVP_PKEY_PUBLIC_KEY, params) <= 0) {
        EVP_PKEY_free(key); key = NULL;
    }
cleanup:
    BN_clear_free(scalar); OSSL_PARAM_free(params); OSSL_PARAM_BLD_free(builder); EVP_PKEY_CTX_free(context); return key;
}

static int set_identity(EVP_PKEY_CTX *context, const uint8_t *identity, size_t identity_length) {
    static const uint8_t default_id[] = "1234567812345678";
    if (identity_length > 8191 || (!identity && identity_length)) return 0;
    return EVP_PKEY_CTX_set1_id(context, identity_length ? identity : default_id,
        (int)(identity_length ? identity_length : sizeof(default_id) - 1)) > 0;
}

static int decode_der(const uint8_t *der, size_t der_length, uint8_t *output, size_t output_length) {
    const uint8_t *cursor = der;
    ECDSA_SIG *pair = d2i_ECDSA_SIG(NULL, &cursor, (long)der_length);
    int result = pair && cursor == der + der_length
        && BN_bn2binpad(ECDSA_SIG_get0_r(pair), output, (int)output_length/2) == (int)output_length/2
        && BN_bn2binpad(ECDSA_SIG_get0_s(pair), output + output_length/2, (int)output_length/2) == (int)output_length/2;
    ECDSA_SIG_free(pair); return result;
}

int ont_extra_sign(int curve, int sm2, const uint8_t *secret, size_t secret_length,
    const uint8_t *payload, size_t payload_length, const uint8_t *identity, size_t identity_length,
    uint8_t *output, size_t output_length) {
    size_t size = scalar_size(curve);
    if (!secret || !output || size == 0 || secret_length != size || output_length != size * 2
        || (!payload && payload_length) || (!sm2 && (payload_length == 0 || payload_length > 64))) return 0;
    if (sm2 && (curve != 20 || ont_extra_sm2_can_sign(secret, secret_length) != 1)) return 0;
    uint8_t public_key[67], der[256]; size_t der_length = sizeof(der);
    EVP_PKEY *key = NULL; EVP_PKEY_CTX *context = NULL; EVP_MD_CTX *digest = NULL;
    int result = 0;
    if (!ont_extra_public(curve, secret, secret_length, public_key, size + 1)) goto cleanup;
    if (curve == 20 && !sm2) {
        result = sm2_curve_ecdsa(secret, public_key, size + 1, payload, payload_length, NULL, output) == 1;
        goto cleanup;
    }
    key = import_key(curve, sm2, public_key, size + 1, secret, secret_length);
    if (!key) goto cleanup;
    if (sm2) {
        digest = EVP_MD_CTX_new();
        if (!digest || EVP_DigestSignInit_ex(digest, &context, "SM3", NULL, NULL, key, NULL) <= 0
            || !set_identity(context, identity, identity_length)
            || EVP_DigestSign(digest, der, &der_length, payload, payload_length) <= 0) goto cleanup;
    } else {
        context = EVP_PKEY_CTX_new_from_pkey(NULL, key, NULL);
        if (!context || EVP_PKEY_sign_init(context) <= 0
            || EVP_PKEY_sign(context, der, &der_length, payload, payload_length) <= 0) goto cleanup;
    }
    result = decode_der(der, der_length, output, output_length);
cleanup:
    OPENSSL_cleanse(der, sizeof(der));
    if (!sm2) EVP_PKEY_CTX_free(context);
    EVP_MD_CTX_free(digest); EVP_PKEY_free(key); return result;
}

int ont_extra_verify(int curve, int sm2, const uint8_t *public_key, size_t public_length,
    const uint8_t *payload, size_t payload_length, const uint8_t *identity, size_t identity_length,
    const uint8_t *signature, size_t signature_length) {
    size_t size = scalar_size(curve);
    if (!public_key || !signature || size == 0 || signature_length != size * 2
        || (!payload && payload_length) || (!sm2 && (payload_length == 0 || payload_length > 64))) return 0;
    uint8_t normalized[67];
    if (!ont_extra_normalize(curve, public_key, public_length, normalized, size + 1)) return 0;
    if (curve == 20 && !sm2)
        return sm2_curve_ecdsa(NULL, normalized, size + 1, payload, payload_length, signature, NULL);
    EVP_PKEY *key = import_key(curve, sm2, normalized, size + 1, NULL, 0);
    EVP_PKEY_CTX *context = NULL; EVP_MD_CTX *digest = NULL;
    ECDSA_SIG *pair = ECDSA_SIG_new(); uint8_t *der = NULL;
    BIGNUM *r = NULL, *s = NULL;
    int result = -1;
    if (!key || !pair) goto cleanup;
    r = BN_bin2bn(signature, (int)size, NULL); s = BN_bin2bn(signature + size, (int)size, NULL);
    if (!r || !s || !ECDSA_SIG_set0(pair, r, s)) goto cleanup;
    r = s = NULL;
    int der_length = i2d_ECDSA_SIG(pair, &der);
    if (der_length <= 0) goto cleanup;
    if (sm2) {
        digest = EVP_MD_CTX_new();
        if (!digest || EVP_DigestVerifyInit_ex(digest, &context, "SM3", NULL, NULL, key, NULL) <= 0
            || !set_identity(context, identity, identity_length)) goto cleanup;
        result = EVP_DigestVerify(digest, der, (size_t)der_length, payload, payload_length) == 1;
    } else {
        context = EVP_PKEY_CTX_new_from_pkey(NULL, key, NULL);
        if (!context || EVP_PKEY_verify_init(context) <= 0) goto cleanup;
        result = EVP_PKEY_verify(context, der, (size_t)der_length, payload, payload_length) == 1;
    }
cleanup:
    BN_free(r); BN_free(s); OPENSSL_free(der); ECDSA_SIG_free(pair);
    if (!sm2) EVP_PKEY_CTX_free(context);
    EVP_MD_CTX_free(digest); EVP_PKEY_free(key); return result;
}
