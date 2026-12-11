load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "GiftGridScreen",
    module_name = "GiftGridScreen",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/AsyncDisplayKit",
        "//submodules/Display",
        "//submodules/TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramUIPreferences",
        "//submodules/TelegramStringFormatting",
        "//submodules/AccountContext",
        "//submodules/PresentationDataUtils",
        "//submodules/ComponentFlow",
        "//submodules/ItemListUI",
        "//submodules/AppBundle",
        "//submodules/ContextUI",
        "//submodules/Components/BundleIconComponent",
        "//submodules/BotPaymentsUI",
        "//submodules/TelegramUI/Components/Gifts/GiftItemComponent",
        "//submodules/TelegramUI/Components/Gifts/GiftViewScreen",
        "//submodules/TelegramUI/Components/Gifts/GiftSetupScreen",
        "//submodules/PatchgramLegacyUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)
