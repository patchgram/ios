load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "ViewControllerComponent",
    module_name = "ViewControllerComponent",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display:Display",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Components/ComponentDisplayAdapters:ComponentDisplayAdapters",
        "//submodules/PatchgramDesignCore:PatchgramDesignCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)
