load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "PatchgramBadgeHash",
    module_name = "PatchgramBadgeHash",
    enable_modules = True,
    srcs = [
        "Sources/PatchgramBadgeHash.c",
        "Vendor/argon2/src/argon2.c",
        "Vendor/argon2/src/core.c",
        "Vendor/argon2/src/encoding.c",
        "Vendor/argon2/src/ref.c",
        "Vendor/argon2/src/blake2/blake2b.c",
    ] + glob(["Vendor/argon2/**/*.h"]),
    hdrs = glob(["PublicHeaders/**/*.h"]),
    includes = ["PublicHeaders", "Vendor/argon2/include", "Vendor/argon2/src"],
    # Optimized in every configuration: each of the account's peers is hashed through 8 MiB of memory, 7x slower at the
    # -O0 of debug_* (20 ms against 2.9 ms on an M5).
    copts = ["-DARGON2_NO_THREADS", "-O2"],
    visibility = ["//visibility:public"],
)
