load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "TopMessageReactions",
    module_name = "TopMessageReactions",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/ReactionSelectionNode",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "ReactionMenuFilesTests",
    srcs = [
        "Sources/ReactionMenuFiles.swift",
        "Tests/ReactionMenuFilesTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
    ],
)
