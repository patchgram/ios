load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Patchgram's profile features (chat export, collectible prices, channel join dates, the
# verification sheet, Clear Self Messages), kept out of PeerInfoScreen so that editing them does not recompile it
# and so Profile v2 (ProfileScreen) can share them. Depends on nothing in PeerInfoScreen.
swift_library(
    name = "PatchgramPeerInfoUI",
    module_name = "PatchgramPeerInfoUI",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/PatchgramPreferences:PatchgramPreferences",
        "//submodules/AccountContext",
        "//submodules/Postbox",
        "//submodules/OverlayStatusController",
        "//submodules/UndoUI",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/AppBundle",
        "//submodules/AsyncDisplayKit",
        "//submodules/PatchgramLegacyUI:PatchgramLegacyUI",
        "//submodules/PatchgramSettingsUI",
        "//submodules/ComponentFlow",
        "//submodules/Components/BalancedTextComponent",
        "//submodules/Components/BundleIconComponent",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Components/SheetComponent",
        "//submodules/Components/ViewControllerComponent",
        "//submodules/Display",
        "//submodules/GZip:GZip",
        "//submodules/ItemListPeerItem",
        "//submodules/ItemListUI",
        "//submodules/PresentationDataUtils",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/SettingsUI",
        "//submodules/TelegramCore",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramStringFormatting",
        "//submodules/TelegramUI/Components/ButtonComponent",
        "//submodules/TelegramUI/Components/ChatTimerScreen",
        "//submodules/TelegramUI/Components/Gifts/InfoParagraphComponent",
        "//submodules/TelegramUI/Components/SliderComponent",
        "//submodules/TelegramUIPreferences",
        "//submodules/LottieBinding:LottieBinding",
        "//submodules/WebPBinding:WebPBinding",
    ],
    visibility = [
        "//visibility:public",
    ],
)
