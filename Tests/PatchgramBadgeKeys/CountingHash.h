#include <stddef.h>
#include <stdint.h>

// The production wrapper, renamed at compile time, behind a counter.
int patchgram_badge_hash_production(const uint8_t *_Nullable password, size_t password_len, const uint8_t *_Nullable salt, size_t salt_len, uint8_t *_Nullable output);
int patchgram_badge_hash(const uint8_t *_Nullable password, size_t password_len, const uint8_t *_Nullable salt, size_t salt_len, uint8_t *_Nullable output);
int patchgram_badge_hash_count(void);
