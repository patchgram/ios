#ifndef PATCHGRAM_CRASH_NATIVE_H
#define PATCHGRAM_CRASH_NATIVE_H
#include <stdbool.h>
/// Installs a process-wide local crash recorder. Call once, before starting application services.
/// The destination must belong to an existing directory. No network or application logs are used.
bool PGCrashInstall(const char *path);
#endif
