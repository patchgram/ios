#ifndef PATCHGRAM_BADGE_HASH_H
#define PATCHGRAM_BADGE_HASH_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Argon2id v19, 8192 KiB, one pass/lane, 32 output bytes. Returns 0 on success.
/// Call on a bounded background queue. Salt is exactly 16 bytes; password is 1...64 bytes.
int patchgram_badge_hash(const uint8_t *password, size_t password_len,
    const uint8_t *salt, size_t salt_len, uint8_t *output);
#ifdef __cplusplus
}
#endif
#endif
