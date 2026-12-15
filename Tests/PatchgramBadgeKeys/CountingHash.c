#include "CountingHash.h"
#include <stdatomic.h>

static atomic_int count;

int patchgram_badge_hash(const uint8_t *password, size_t password_len, const uint8_t *salt, size_t salt_len, uint8_t *output) {
    atomic_fetch_add(&count, 1);
    return patchgram_badge_hash_production(password, password_len, salt, salt_len, output);
}

int patchgram_badge_hash_count(void) {
    return atomic_load(&count);
}
