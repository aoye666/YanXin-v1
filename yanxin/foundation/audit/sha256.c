#include <moonbit.h>
#include <dlfcn.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

typedef unsigned char *(*SHA256_fn)(const unsigned char *, size_t, unsigned char *);

static SHA256_fn sha256_fn = NULL;
static int sha256_loaded = 0;

static int load_sha256(void) {
  if (sha256_loaded) return sha256_fn != NULL;
  void *lib = dlopen("libcrypto.so.3", RTLD_LAZY | RTLD_LOCAL);
  if (lib == NULL) lib = dlopen("libcrypto.so", RTLD_LAZY | RTLD_LOCAL);
  if (lib == NULL) return 0;
  sha256_fn = (SHA256_fn)dlsym(lib, "SHA256");
  sha256_loaded = 1;
  return sha256_fn != NULL;
}

moonbit_bytes_t moonbit_sha256(moonbit_bytes_t data, int32_t len) {
  if (!load_sha256()) return moonbit_make_bytes(0, 0);
  unsigned char digest[32];
  if (sha256_fn((const unsigned char *)data, (size_t)len, digest) == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t out = moonbit_make_bytes(32, 0);
  memcpy(out, digest, 32);
  return out;
}
