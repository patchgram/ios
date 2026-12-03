load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:resources.bzl", "apple_resource_bundle")
load("//build-system/bazel-utils:plist_fragment.bzl", "plist_fragment")

# Patchgram's own strings, looked up by `patchgramLocalized` (PatchgramLocalization.swift)
# through a bundle named PatchgramLocalizationBundle next to this module's code.
plist_fragment(
    name = "PatchgramLocalizationBundleInfoPlist",
    extension = "plist",
    template = """
    <key>CFBundleIdentifier</key>
    <string>org.patchgram.LocalizationResources</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleName</key>
    <string>PatchgramLocalizationBundle</string>
    """,
)

apple_resource_bundle(
    name = "PatchgramLocalizationBundle",
    infoplists = [":PatchgramLocalizationBundleInfoPlist"],
    resources = ["Resources/PatchgramLocalizable.xcstrings"],
)

# The design flags (old design, tab bar, profile design, liquid glass), the fork's localization and
# the rank badge colours: the only Patchgram code the foundation modules (Display,
# TelegramPresentationData, AccountContext, ItemListUI, ...) need. It is kept apart from
# PatchgramLegacyUI, whose Premium, Redo 3D and network code changes often, so that those
# changes do not recompile Display and almost everything above it.
swift_library(
    name = "PatchgramDesignCore",
    module_name = "PatchgramDesignCore",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    data = [
        ":PatchgramLocalizationBundle",
    ],
    deps = [
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
    ],
    visibility = [
        "//visibility:public",
    ],
)
