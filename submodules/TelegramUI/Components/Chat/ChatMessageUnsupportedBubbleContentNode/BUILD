load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "ChatMessageUnsupportedBubbleContentNode",
    module_name = "ChatMessageUnsupportedBubbleContentNode",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/AsyncDisplayKit",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/PatchgramDesignCore",
        "//submodules/TelegramUI/Components/ChatControllerInteraction",
        "//submodules/TelegramPresentationData",
        "//submodules/WallpaperBackgroundNode",
        "//submodules/TelegramUI/Components/UnsupportedContentPill",
        "//submodules/TelegramUI/Components/Chat/ChatMessageBubbleContentNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
    ],
    visibility = [
        "//visibility:public",
    ],
)
