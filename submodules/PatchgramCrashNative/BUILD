load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "PatchgramCrashNative",
    module_name = "PatchgramCrashNative",
    enable_modules = True,
    srcs = ["Sources/PatchgramCrashNative.m"],
    hdrs = ["PublicHeaders/PatchgramCrashNative.h"],
    includes = ["PublicHeaders"],
    sdk_frameworks = ["Foundation"],
    visibility = ["//visibility:public"],
)
