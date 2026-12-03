load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "PatchgramMediaOrigin",
    module_name = "PatchgramMediaOrigin",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "PatchgramMediaOriginTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":PatchgramMediaOrigin",
    ],
)

ios_test_runner(
    name = "PatchgramMediaOriginTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "PatchgramMediaOriginTests",
    minimum_os_version = "13.0",
    runner = ":PatchgramMediaOriginTestRunner",
    deps = [
        ":PatchgramMediaOriginTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
