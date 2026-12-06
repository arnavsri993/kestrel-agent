#include "../src/kestrel_local_vault_crypto.h"
#include <Security/SecRandom.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

static const uint8_t context[] = "test-profile-context";
static const uint8_t other[] = "other-profile-context";
static const uint8_t db[] = "native-core-database/v1";
static const uint8_t browser[] = "chromium-oscrypt/v1";
static const uint8_t profile[] = "browser-autofill-vault/v1";
static const uint8_t private_value[] = "saved form info fixture";
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "vault test failed at line %d\n", __LINE__); return 1; } } while (0)
static int zeros(const uint8_t *p, size_t n) { for (size_t i = 0; i < n; i++) if (p[i]) return 0; return 1; }
static int contains(const uint8_t *haystack, size_t haystack_len,
                    const uint8_t *needle, size_t needle_len) {
  if (!needle_len || needle_len > haystack_len) return 0;
  for (size_t start = 0; start <= haystack_len - needle_len; start++)
    if (!memcmp(haystack + start, needle, needle_len)) return 1;
  return 0;
}
int main(int argc, char **argv) {
  CHECK(argc == 3);
  uint8_t master[32], result[32], a[32], b[32], envelope[KESTREL_VAULT_MAX_ENVELOPE];
  size_t n = 0, len = 0;
  FILE *f;
  if (!strcmp(argv[1], "seal")) {
    CHECK(SecRandomCopyBytes(kSecRandomDefault, sizeof(master), master) == 0);
    CHECK(kestrel_vault_seal(context, sizeof(context)-1, master, 32, envelope, sizeof(envelope), &len) == 0);
    CHECK(len > 0 && len <= sizeof(envelope));
    f = fopen(argv[2], "wb"); CHECK(f); CHECK(fwrite(master, 1, 32, f) == 32); CHECK(fwrite(envelope, 1, len, f) == len); CHECK(fclose(f) == 0);
  } else {
    CHECK(!strcmp(argv[1], "open"));
    f = fopen(argv[2], "rb"); CHECK(f); CHECK(fread(master, 1, 32, f) == 32);
    len = fread(envelope, 1, sizeof(envelope), f); CHECK(feof(f)); CHECK(fclose(f) == 0);
    CHECK(kestrel_vault_open(context, sizeof(context)-1, envelope, len, result, 32, &n) == 0 && n == 32 && memcmp(master, result, 32) == 0);
    memset(result, 0xaa, 32); n = 99;
    CHECK(kestrel_vault_open(other, sizeof(other)-1, envelope, len, result, 32, &n) != 0 && n == 0 && zeros(result, 32));
    for (size_t i = 0; i < len; i++) {
      envelope[i] ^= 1; memset(result, 0xaa, 32); n = 99;
      CHECK(kestrel_vault_open(context, sizeof(context)-1, envelope, len, result, 32, &n) != 0 && n == 0 && zeros(result, 32));
      envelope[i] ^= 1;
    }
    CHECK(kestrel_vault_derive(context, sizeof(context)-1, master, 32, db, sizeof(db)-1, a, 32, &n) == 0 && n == 32);
    CHECK(kestrel_vault_derive(context, sizeof(context)-1, master, 32, browser, sizeof(browser)-1, b, 32, &n) == 0 && memcmp(a,b,32));
    CHECK(kestrel_vault_derive(other, sizeof(other)-1, master, 32, db, sizeof(db)-1, b, 32, &n) == 0 && memcmp(a,b,32));
    CHECK(kestrel_vault_derive(context, sizeof(context)-1, master, 32, profile, sizeof(profile)-1, a, 32, &n) == 0 && n == 32 && memcmp(a,b,32));
    uint8_t secret_envelope[sizeof(private_value)-1 + KESTREL_VAULT_SECRET_OVERHEAD];
    uint8_t secret_plaintext[sizeof(private_value)-1];
    size_t secret_envelope_len = 0, secret_plaintext_len = 0;
    CHECK(kestrel_vault_encrypt(context, sizeof(context)-1, a, 32,
          private_value, sizeof(private_value)-1, secret_envelope,
          sizeof(secret_envelope), &secret_envelope_len) == 0);
    CHECK(secret_envelope_len == sizeof(secret_envelope));
    CHECK(!contains(secret_envelope, secret_envelope_len, private_value,
                    sizeof(private_value)-1));
    CHECK(kestrel_vault_decrypt(context, sizeof(context)-1, a, 32,
          secret_envelope, secret_envelope_len, secret_plaintext,
          sizeof(secret_plaintext), &secret_plaintext_len) == 0);
    CHECK(secret_plaintext_len == sizeof(private_value)-1 &&
          memcmp(secret_plaintext, private_value, secret_plaintext_len) == 0);
    memset(secret_plaintext, 0xaa, sizeof(secret_plaintext)); secret_plaintext_len = 99;
    CHECK(kestrel_vault_decrypt(other, sizeof(other)-1, a, 32,
          secret_envelope, secret_envelope_len, secret_plaintext,
          sizeof(secret_plaintext), &secret_plaintext_len) != 0 &&
          secret_plaintext_len == 0 && zeros(secret_plaintext, sizeof(secret_plaintext)));
    for (size_t i = 0; i < secret_envelope_len; i++) {
      secret_envelope[i] ^= 1; memset(secret_plaintext, 0xaa, sizeof(secret_plaintext)); secret_plaintext_len = 99;
      CHECK(kestrel_vault_decrypt(context, sizeof(context)-1, a, 32,
            secret_envelope, secret_envelope_len, secret_plaintext,
            sizeof(secret_plaintext), &secret_plaintext_len) != 0 &&
            secret_plaintext_len == 0 && zeros(secret_plaintext, sizeof(secret_plaintext)));
      secret_envelope[i] ^= 1;
    }
    memset(secret_plaintext, 0xaa, sizeof(secret_plaintext)); secret_plaintext_len = 99;
    CHECK(kestrel_vault_decrypt(context, sizeof(context)-1, a, 32,
          secret_envelope, secret_envelope_len, secret_plaintext,
          sizeof(secret_plaintext)-1, &secret_plaintext_len) == KESTREL_VAULT_BUFFER_TOO_SMALL &&
          secret_plaintext_len == 0 && zeros(secret_plaintext, sizeof(secret_plaintext)-1));
    memset(result, 0xaa, 32); n = 99;
    CHECK(kestrel_vault_derive(context, sizeof(context)-1, master, 32, other, sizeof(other)-1, result, 32, &n) == KESTREL_VAULT_INVALID && n == 0 && zeros(result,32));
    memset(result, 0xaa, 32); n = 99;
    CHECK(kestrel_vault_open(context, sizeof(context)-1, envelope, len, result, 31, &n) == KESTREL_VAULT_BUFFER_TOO_SMALL && n == 0 && zeros(result,31));
  }
  memset(master, 0, 32); memset(result, 0, 32); memset(a, 0, 32); memset(b, 0, 32);
  return 0;
}
