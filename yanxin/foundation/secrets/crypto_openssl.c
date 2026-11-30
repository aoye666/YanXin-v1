#include <moonbit.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct evp_cipher_ctx_st EVP_CIPHER_CTX;
typedef struct evp_cipher_st EVP_CIPHER;
typedef struct evp_md_st EVP_MD;

typedef int (*PKCS5_PBKDF2_HMAC_t)(const char *, int, const unsigned char *, int, int, const EVP_MD *, int, unsigned char *);
typedef int (*RAND_bytes_t)(unsigned char *, int);
typedef EVP_CIPHER_CTX *(*EVP_CIPHER_CTX_new_t)(void);
typedef void (*EVP_CIPHER_CTX_free_t)(EVP_CIPHER_CTX *);
typedef const EVP_CIPHER *(*EVP_aes_256_gcm_t)(void);
typedef const EVP_MD *(*EVP_sha256_t)(void);
typedef int (*EVP_EncryptInit_ex_t)(EVP_CIPHER_CTX *, const EVP_CIPHER *, void *, const unsigned char *, const unsigned char *);
typedef int (*EVP_EncryptUpdate_t)(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int);
typedef int (*EVP_EncryptFinal_ex_t)(EVP_CIPHER_CTX *, unsigned char *, int *);
typedef int (*EVP_DecryptInit_ex_t)(EVP_CIPHER_CTX *, const EVP_CIPHER *, void *, const unsigned char *, const unsigned char *);
typedef int (*EVP_DecryptUpdate_t)(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int);
typedef int (*EVP_DecryptFinal_ex_t)(EVP_CIPHER_CTX *, unsigned char *, int *);
typedef int (*EVP_CIPHER_CTX_ctrl_t)(EVP_CIPHER_CTX *, int, int, void *);

typedef struct {
  PKCS5_PBKDF2_HMAC_t pbkdf2;
  RAND_bytes_t rand_bytes;
  EVP_CIPHER_CTX_new_t ctx_new;
  EVP_CIPHER_CTX_free_t ctx_free;
  EVP_aes_256_gcm_t aes_256_gcm;
  EVP_sha256_t sha256;
  EVP_EncryptInit_ex_t encrypt_init;
  EVP_EncryptUpdate_t encrypt_update;
  EVP_EncryptFinal_ex_t encrypt_final;
  EVP_DecryptInit_ex_t decrypt_init;
  EVP_DecryptUpdate_t decrypt_update;
  EVP_DecryptFinal_ex_t decrypt_final;
  EVP_CIPHER_CTX_ctrl_t ctx_ctrl;
} CryptoApi;

static CryptoApi crypto;
static int crypto_loaded = 0;

static int load_crypto(void) {
  if (crypto_loaded) return crypto.pbkdf2 != NULL;
  void *lib = dlopen("libcrypto.so.3", RTLD_LAZY | RTLD_LOCAL);
  if (lib == NULL) lib = dlopen("libcrypto.so", RTLD_LAZY | RTLD_LOCAL);
  if (lib == NULL) return 0;
  crypto.pbkdf2 = (PKCS5_PBKDF2_HMAC_t)dlsym(lib, "PKCS5_PBKDF2_HMAC");
  crypto.rand_bytes = (RAND_bytes_t)dlsym(lib, "RAND_bytes");
  crypto.ctx_new = (EVP_CIPHER_CTX_new_t)dlsym(lib, "EVP_CIPHER_CTX_new");
  crypto.ctx_free = (EVP_CIPHER_CTX_free_t)dlsym(lib, "EVP_CIPHER_CTX_free");
  crypto.aes_256_gcm = (EVP_aes_256_gcm_t)dlsym(lib, "EVP_aes_256_gcm");
  crypto.sha256 = (EVP_sha256_t)dlsym(lib, "EVP_sha256");
  crypto.encrypt_init = (EVP_EncryptInit_ex_t)dlsym(lib, "EVP_EncryptInit_ex");
  crypto.encrypt_update = (EVP_EncryptUpdate_t)dlsym(lib, "EVP_EncryptUpdate");
  crypto.encrypt_final = (EVP_EncryptFinal_ex_t)dlsym(lib, "EVP_EncryptFinal_ex");
  crypto.decrypt_init = (EVP_DecryptInit_ex_t)dlsym(lib, "EVP_DecryptInit_ex");
  crypto.decrypt_update = (EVP_DecryptUpdate_t)dlsym(lib, "EVP_DecryptUpdate");
  crypto.decrypt_final = (EVP_DecryptFinal_ex_t)dlsym(lib, "EVP_DecryptFinal_ex");
  crypto.ctx_ctrl = (EVP_CIPHER_CTX_ctrl_t)dlsym(lib, "EVP_CIPHER_CTX_ctrl");
  crypto_loaded = 1;
  return crypto.pbkdf2 != NULL && crypto.rand_bytes != NULL &&
         crypto.ctx_new != NULL && crypto.ctx_free != NULL &&
         crypto.aes_256_gcm != NULL && crypto.sha256 != NULL &&
         crypto.encrypt_init != NULL && crypto.encrypt_update != NULL &&
         crypto.encrypt_final != NULL && crypto.decrypt_init != NULL &&
         crypto.decrypt_update != NULL && crypto.decrypt_final != NULL &&
         crypto.ctx_ctrl != NULL;
}

#define YANXIN_VAULT_MAGIC "YV01"
#define SALT_LEN 16
#define IV_LEN 12
#define TAG_LEN 16
#define KEY_LEN 32
#define PBKDF2_ITER 200000
#define EVP_CTRL_GCM_SET_IVLEN 0x9
#define EVP_CTRL_GCM_GET_TAG 0x10
#define EVP_CTRL_GCM_SET_TAG 0x11

static void put_be32(unsigned char *out, uint32_t value) {
  out[0] = (unsigned char)(value >> 24);
  out[1] = (unsigned char)(value >> 16);
  out[2] = (unsigned char)(value >> 8);
  out[3] = (unsigned char)value;
}

static uint32_t get_be32(const unsigned char *in) {
  return ((uint32_t)in[0] << 24) | ((uint32_t)in[1] << 16) |
         ((uint32_t)in[2] << 8) | (uint32_t)in[3];
}

static int derive_key(
    moonbit_bytes_t password,
    int32_t password_len,
    const unsigned char *salt,
    unsigned char *key
) {
  return crypto.pbkdf2(
      (const char *)password, password_len, salt, SALT_LEN, PBKDF2_ITER,
      crypto.sha256(), KEY_LEN, key);
}

moonbit_bytes_t moonbit_crypto_encrypt(
    moonbit_bytes_t password,
    int32_t password_len,
    moonbit_bytes_t plaintext,
    int32_t plaintext_len
) {
  if (!load_crypto()) return moonbit_make_bytes(0, 0);
  unsigned char salt[SALT_LEN];
  unsigned char iv[IV_LEN];
  unsigned char key[KEY_LEN];
  unsigned char tag[TAG_LEN];
  if (crypto.rand_bytes(salt, SALT_LEN) != 1 || crypto.rand_bytes(iv, IV_LEN) != 1) {
    return moonbit_make_bytes(0, 0);
  }
  if (derive_key(password, password_len, salt, key) != 1) {
    return moonbit_make_bytes(0, 0);
  }
  EVP_CIPHER_CTX *ctx = crypto.ctx_new();
  if (ctx == NULL) return moonbit_make_bytes(0, 0);
  int ok = crypto.encrypt_init(ctx, crypto.aes_256_gcm(), NULL, NULL, NULL) == 1;
  ok = ok && crypto.ctx_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, IV_LEN, NULL) == 1;
  ok = ok && crypto.encrypt_init(ctx, NULL, NULL, key, iv) == 1;
  if (!ok) {
    crypto.ctx_free(ctx);
    return moonbit_make_bytes(0, 0);
  }
  unsigned char *cipher = (unsigned char *)malloc((size_t)plaintext_len + 16);
  if (cipher == NULL) {
    crypto.ctx_free(ctx);
    return moonbit_make_bytes(0, 0);
  }
  int update_len = 0;
  int final_len = 0;
  ok = crypto.encrypt_update(ctx, cipher, &update_len, plaintext, plaintext_len) == 1;
  ok = ok && crypto.encrypt_final(ctx, cipher + update_len, &final_len) == 1;
  ok = ok && crypto.ctx_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, TAG_LEN, tag) == 1;
  crypto.ctx_free(ctx);
  if (!ok) {
    free(cipher);
    return moonbit_make_bytes(0, 0);
  }
  int32_t cipher_len = update_len + final_len;
  int32_t total = 4 + SALT_LEN + IV_LEN + 4 + TAG_LEN + cipher_len;
  moonbit_bytes_t out = moonbit_make_bytes(total, 0);
  unsigned char *p = (unsigned char *)out;
  memcpy(p, YANXIN_VAULT_MAGIC, 4); p += 4;
  memcpy(p, salt, SALT_LEN); p += SALT_LEN;
  memcpy(p, iv, IV_LEN); p += IV_LEN;
  put_be32(p, (uint32_t)cipher_len); p += 4;
  memcpy(p, tag, TAG_LEN); p += TAG_LEN;
  memcpy(p, cipher, (size_t)cipher_len);
  free(cipher);
  return out;
}

moonbit_bytes_t moonbit_crypto_decrypt(
    moonbit_bytes_t password,
    int32_t password_len,
    moonbit_bytes_t data,
    int32_t data_len
) {
  if (!load_crypto()) return moonbit_make_bytes(0, 0);
  if (data_len < 4 + SALT_LEN + IV_LEN + 4 + TAG_LEN) return moonbit_make_bytes(0, 0);
  const unsigned char *p = (const unsigned char *)data;
  if (memcmp(p, YANXIN_VAULT_MAGIC, 4) != 0) return moonbit_make_bytes(0, 0);
  p += 4;
  const unsigned char *salt = p; p += SALT_LEN;
  const unsigned char *iv = p; p += IV_LEN;
  uint32_t cipher_len = get_be32(p); p += 4;
  if ((int32_t)cipher_len < 0 || (int32_t)(cipher_len + 4 + SALT_LEN + IV_LEN + 4 + TAG_LEN) != data_len) {
    return moonbit_make_bytes(0, 0);
  }
  const unsigned char *tag = p; p += TAG_LEN;
  const unsigned char *cipher = p;
  unsigned char key[KEY_LEN];
  if (derive_key(password, password_len, salt, key) != 1) return moonbit_make_bytes(0, 0);
  EVP_CIPHER_CTX *ctx = crypto.ctx_new();
  if (ctx == NULL) return moonbit_make_bytes(0, 0);
  int ok = crypto.decrypt_init(ctx, crypto.aes_256_gcm(), NULL, NULL, NULL) == 1;
  ok = ok && crypto.ctx_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, IV_LEN, NULL) == 1;
  ok = ok && crypto.decrypt_init(ctx, NULL, NULL, key, iv) == 1;
  if (!ok) {
    crypto.ctx_free(ctx);
    return moonbit_make_bytes(0, 0);
  }
  unsigned char *plain = (unsigned char *)malloc((size_t)cipher_len + 16);
  if (plain == NULL) {
    crypto.ctx_free(ctx);
    return moonbit_make_bytes(0, 0);
  }
  int update_len = 0;
  int final_len = 0;
  ok = crypto.decrypt_update(ctx, plain, &update_len, cipher, (int)cipher_len) == 1;
  ok = ok && crypto.ctx_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, TAG_LEN, (void *)tag) == 1;
  ok = ok && crypto.decrypt_final(ctx, plain + update_len, &final_len) == 1;
  crypto.ctx_free(ctx);
  if (!ok) {
    free(plain);
    return moonbit_make_bytes(0, 0);
  }
  int32_t plain_len = update_len + final_len;
  moonbit_bytes_t out = moonbit_make_bytes(plain_len, 0);
  memcpy(out, plain, (size_t)plain_len);
  free(plain);
  return out;
}
