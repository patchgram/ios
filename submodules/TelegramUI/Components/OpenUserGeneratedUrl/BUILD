load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "OpenUserGeneratedUrl",
    module_name = "OpenUserGeneratedUrl",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/PatchgramDesignCore:PatchgramDesignCore",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/ComponentFlow",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/OverlayStatusController",
        "//submodules/UrlWhitelist",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertCheckComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertWebpagePreviewComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertHeaderComponent",
        "//submodules/TelegramUI/Components/LottieComponent",
        "//submodules/UrlHandling",
    ],
    visibility = [
        "//visibility:public",
    ],
)
