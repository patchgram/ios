
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "ImageDCT",
    enable_modules = True,
    module_name = "ImageDCT",
    srcs = glob([
        "Sources/**/*.m",
        "Sources/**/*.mm",
        "Sources/**/*.c",
        "Sources/**/*.cpp",
        "Sources/**/*.h",
    ]),
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    includes = [
        "PublicHeaders",
    ],
    # Optimized in every configuration: this decodes every frame of every animated sticker, emoji and gift drawn
    # through the animation cache, and encodes them while caching. At -O0 (debug_*) the gift grid's idle animations
    # alone kept a core busy and dropped frames.
    copts = [
        "-O2",
    ],
    sdk_frameworks = [
        "Foundation",
        "Accelerate",
    ],
    visibility = [
        "//visibility:public",
    ],
)
