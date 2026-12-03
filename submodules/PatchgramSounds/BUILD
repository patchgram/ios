load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "PatchgramSounds",
    module_name = "PatchgramSounds",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    deps = [
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/PatchgramPreferences:PatchgramPreferences",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/PatchgramLegacyUI:PatchgramLegacyUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)
