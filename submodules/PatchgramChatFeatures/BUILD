load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Patchgram's chat features and account syncs, kept out of TelegramUI so that editing them recompiles
# this module rather than TelegramUI. Depends on nothing in TelegramUI: code that needs ChatControllerImpl
# or Postbox transactions stays there and calls into this module.
swift_library(
    name = "PatchgramChatFeatures",
    module_name = "PatchgramChatFeatures",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/AccountContext:AccountContext",
        "//submodules/AppBundle:AppBundle",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/AudioWaveform",
        "//submodules/PatchgramLegacyUI:PatchgramLegacyUI",
        "//submodules/PatchgramPeerInfoUI",
        "//submodules/PatchgramSounds:PatchgramSounds",
        "//submodules/ChatPresentationInterfaceState:ChatPresentationInterfaceState",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/ContextUI:ContextUI",
        "//submodules/Display:Display",
        "//submodules/ImageCompression:ImageCompression",
        "//submodules/LegacyComponents:LegacyComponents",
        "//submodules/OpusBinding:OpusBinding",
        "//submodules/PhotoResources:PhotoResources",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/StickerResources:StickerResources",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertMultilineInputFieldComponent",
        "//submodules/TelegramUI/Components/Chat/ChatInputContextPanelNode",
        "//submodules/TelegramUI/Components/ChatControllerInteraction:ChatControllerInteraction",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/LegacyChatHeaderPanelComponent",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/PatchgramPreferences:PatchgramPreferences",
        "//submodules/TextFormat:TextFormat",
    ],
    visibility = [
        "//visibility:public",
    ],
)
