#include "CryptoProbeSupport.h"
#include <openssl/evp.h>
#include <openssl/core_names.h>
#include <openssl/param_build.h>
#include <openssl/ecdsa.h>
#include <string.h>

static EVP_PKEY *import_key(const char *group, const uint8_t *public_key, size_t public_length,
    const uint8_t *private_key, size_t private_length) {
    EVP_PKEY *key = NULL;
    int sm2 = strcmp(group, "SM2") == 0;
    EVP_PKEY_CTX *context = EVP_PKEY_CTX_new_from_name(NULL, sm2 ? "SM2" : "EC", NULL);
    OSSL_PARAM_BLD *builder = OSSL_PARAM_BLD_new();
    OSSL_PARAM *params = NULL;
    BIGNUM *scalar = NULL;
    if (!context || !builder) goto cleanup;
    if (!OSSL_PARAM_BLD_push_utf8_string(builder, OSSL_PKEY_PARAM_GROUP_NAME, group, 0)
        || !OSSL_PARAM_BLD_push_octet_string(builder, OSSL_PKEY_PARAM_PUB_KEY, public_key, public_length)) goto cleanup;
    if (private_key) {
        scalar = BN_bin2bn(private_key, (int)private_length, NULL);
        if (!scalar || !OSSL_PARAM_BLD_push_BN(builder, OSSL_PKEY_PARAM_PRIV_KEY, scalar)) goto cleanup;
    }
    params = OSSL_PARAM_BLD_to_param(builder);
    if (!params || EVP_PKEY_fromdata_init(context) <= 0 || EVP_PKEY_fromdata(context, &key,
        private_key ? EVP_PKEY_KEYPAIR : EVP_PKEY_PUBLIC_KEY, params) <= 0) {
        EVP_PKEY_free(key); key = NULL;
    }
cleanup:
    BN_clear_free(scalar); OSSL_PARAM_free(params); OSSL_PARAM_BLD_free(builder); EVP_PKEY_CTX_free(context);
    return key;
}

static int configure_sm2(EVP_PKEY_CTX *context, const char *group) {
    static const char identity[] = "1234567812345678";
    return strcmp(group,"SM2") != 0 || EVP_PKEY_CTX_set1_id(context, identity, sizeof(identity)-1) > 0;
}

int ont_probe_verify(const char *group, const char *digest, const uint8_t *public_key, size_t public_length,
    const uint8_t *message, size_t message_length, const uint8_t *signature, size_t signature_length) {
    int result = 0;
    EVP_PKEY *key = import_key(group,public_key,public_length,NULL,0);
    EVP_MD_CTX *context = EVP_MD_CTX_new(); EVP_PKEY_CTX *key_context = NULL;
    ECDSA_SIG *pair = ECDSA_SIG_new(); uint8_t *der = NULL;
    BIGNUM *r = NULL, *s = NULL;
    if (!key || !context || !pair || signature_length == 0 || signature_length % 2 != 0) goto cleanup;
    r = BN_bin2bn(signature,(int)signature_length/2,NULL);
    s = BN_bin2bn(signature+signature_length/2,(int)signature_length/2,NULL);
    if (!r || !s || !ECDSA_SIG_set0(pair,r,s)) goto cleanup;
    r = s = NULL;
    int der_length = i2d_ECDSA_SIG(pair,&der);
    if (der_length <= 0 || EVP_DigestVerifyInit_ex(context,&key_context,digest,NULL,NULL,key,NULL) <= 0
        || !configure_sm2(key_context,group)) goto cleanup;
    result = EVP_DigestVerify(context,der,(size_t)der_length,message,message_length) == 1;
cleanup:
    BN_free(r); BN_free(s); OPENSSL_free(der); ECDSA_SIG_free(pair); EVP_MD_CTX_free(context); EVP_PKEY_free(key);
    return result;
}

int ont_probe_sign(const char *group, const char *digest, const uint8_t *private_key, size_t private_length,
    const uint8_t *public_key, size_t public_length, const uint8_t *message, size_t message_length,
    uint8_t *output, size_t output_length) {
    int result = 0;
    EVP_PKEY *key = import_key(group,public_key,public_length,private_key,private_length);
    EVP_MD_CTX *context = EVP_MD_CTX_new(); EVP_PKEY_CTX *key_context = NULL;
    uint8_t der[256]; size_t der_length = sizeof(der); ECDSA_SIG *pair = NULL;
    if (!key || !context || output_length != private_length*2) goto cleanup;
    if (EVP_DigestSignInit_ex(context,&key_context,digest,NULL,NULL,key,NULL) <= 0
        || !configure_sm2(key_context,group)
        || EVP_DigestSign(context,der,&der_length,message,message_length) <= 0) goto cleanup;
    const uint8_t *cursor = der; pair = d2i_ECDSA_SIG(NULL,&cursor,(long)der_length);
    if (!pair) goto cleanup;
    result = BN_bn2binpad(ECDSA_SIG_get0_r(pair),output,(int)private_length) == (int)private_length
        && BN_bn2binpad(ECDSA_SIG_get0_s(pair),output+private_length,(int)private_length) == (int)private_length;
cleanup:
    OPENSSL_cleanse(der,sizeof(der)); ECDSA_SIG_free(pair); EVP_MD_CTX_free(context); EVP_PKEY_free(key);
    return result;
}
