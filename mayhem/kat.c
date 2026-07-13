/* Known-answer tests for the BoringSSL primitives cryptofuzz drives.
 * Authored oracle: upstream cryptofuzz ships no runnable unit-test suite
 * (its CI is build-only), so we assert library behavior directly. */
#include <stdio.h>
#include <string.h>
#include <openssl/sha.h>
#include <openssl/hmac.h>
#include <openssl/evp.h>
#include <openssl/aead.h>

static int failures = 0;

static void hex(const unsigned char *in, size_t n, char *out) {
    for (size_t i = 0; i < n; i++) sprintf(out + 2 * i, "%02x", in[i]);
    out[2 * n] = 0;
}

static void check(const char *name, const unsigned char *got, size_t n, const char *want) {
    char buf[257];
    hex(got, n, buf);
    if (strcmp(buf, want) == 0) {
        printf("PASS %s %s\n", name, buf);
    } else {
        printf("FAIL %s got=%s want=%s\n", name, buf, want);
        failures++;
    }
}

int main(void) {
    /* SHA-256("abc") — FIPS 180-2 */
    unsigned char md[64];
    SHA256((const unsigned char *)"abc", 3, md);
    check("sha256_abc", md, 32,
          "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");

    /* SHA-1("abc") — FIPS 180-1 */
    SHA1((const unsigned char *)"abc", 3, md);
    check("sha1_abc", md, 20, "a9993e364706816aba3e25717850c26c9cd0d89d");

    /* HMAC-SHA256, RFC 4231 test case 2 */
    unsigned int mdlen = 0;
    HMAC(EVP_sha256(), "Jefe", 4,
         (const unsigned char *)"what do ya want for nothing?", 28, md, &mdlen);
    check("hmac_sha256_rfc4231_tc2", md, mdlen,
          "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");

    /* AES-128-GCM, NIST GCM spec test case 3 */
    static const unsigned char key[16] = {0xfe,0xff,0xe9,0x92,0x86,0x65,0x73,0x1c,
                                          0x6d,0x6a,0x8f,0x94,0x67,0x30,0x83,0x08};
    static const unsigned char iv[12]  = {0xca,0xfe,0xba,0xbe,0xfa,0xce,0xdb,0xad,
                                          0xde,0xca,0xf8,0x88};
    static const unsigned char pt[64] = {
        0xd9,0x31,0x32,0x25,0xf8,0x84,0x06,0xe5,0xa5,0x59,0x09,0xc5,0xaf,0xf5,0x26,0x9a,
        0x86,0xa7,0xa9,0x53,0x15,0x34,0xf7,0xda,0x2e,0x4c,0x30,0x3d,0x8a,0x31,0x8a,0x72,
        0x1c,0x3c,0x0c,0x95,0x95,0x68,0x09,0x53,0x2f,0xcf,0x0e,0x24,0x49,0xa6,0xb5,0x25,
        0xb1,0x6a,0xed,0xf5,0xaa,0x0d,0xe6,0x57,0xba,0x63,0x7b,0x39,0x1a,0xaf,0xd2,0x55};
    EVP_AEAD_CTX ctx;
    unsigned char out[128];
    size_t outlen = 0;
    if (!EVP_AEAD_CTX_init(&ctx, EVP_aead_aes_128_gcm(), key, sizeof(key), 16, NULL) ||
        !EVP_AEAD_CTX_seal(&ctx, out, &outlen, sizeof(out), iv, sizeof(iv),
                           pt, sizeof(pt), NULL, 0)) {
        printf("FAIL aes128gcm_seal (api error)\n");
        failures++;
    } else {
        check("aes128gcm_nist_tc3", out, outlen,
              "42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e"
              "21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091473f5985"
              "4d5c2af327cd64a62cf35abd2ba6fab4");
    }
    EVP_AEAD_CTX_cleanup(&ctx);

    printf(failures ? "KAT RESULT: FAIL (%d)\n" : "KAT RESULT: OK\n", failures);
    return failures ? 1 : 0;
}
