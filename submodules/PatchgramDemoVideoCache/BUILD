load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "PatchgramDemoVideoCache",
    module_name = "PatchgramDemoVideoCache",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test: the module needs nothing but Foundation.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/PatchgramDemoVideoCache:PatchgramDemoVideoCacheTests`.
swift_test(
    name = "PatchgramDemoVideoCacheTests",
    srcs = [
        "Tests/PatchgramDemoVideoCacheTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":PatchgramDemoVideoCache",
    ],
)
