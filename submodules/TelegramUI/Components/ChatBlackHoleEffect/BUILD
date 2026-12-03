load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "ChatBlackHoleEffect",
    module_name = "ChatBlackHoleEffect",
    srcs = glob(["Sources/**/*.swift"]),
    deps = [
        "//submodules/Display",
        "//submodules/TelegramUI/Components/MeshTransform",
    ],
    visibility = ["//visibility:public"],
)
