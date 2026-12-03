#include "PatchgramBadgeHash/PatchgramBadgeHash.h"
#include "argon2.h"
#include <string.h>

int patchgram_badge_hash(const uint8_t *password, size_t password_len,
    const uint8_t *salt, size_t salt_len, uint8_t *output) {
    if (!output) {
        return -1;
    }
    if (!password || !salt || password_len == 0 || password_len > 64 || salt_len != 16) {
        memset(output, 0, 32);
        return -1;
    }
    int result = argon2id_hash_raw(1, 8192, 1, password, password_len, salt, salt_len, output, 32);
    if (result != ARGON2_OK) {
        memset(output, 0, 32);
    }
    return result;
}
