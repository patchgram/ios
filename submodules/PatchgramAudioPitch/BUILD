load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "PatchgramAudioPitch",
    module_name = "PatchgramAudioPitch",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        ":PatchgramAudioDSP",
    ],
    visibility = [
        "//visibility:public",
    ],
)

objc_library(
    name = "PatchgramAudioDSP",
    enable_modules = True,
    module_name = "PatchgramAudioDSP",
    srcs = ["Native/PatchgramAudioDSP.cpp"],
    hdrs = ["PublicHeaders/PatchgramAudioDSP/PatchgramAudioDSP.h"],
    includes = ["PublicHeaders"],
    copts = ["-std=c++17", "-O2"],
    sdk_dylibs = ["c++"],
    visibility = ["//visibility:public"],
)
