load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:resources.bzl", "apple_resource_bundle")
load("//build-system/bazel-utils:plist_fragment.bzl", "plist_fragment")

plist_fragment(
    name = "PatchgramRedo3DInfoPlist",
    extension = "plist",
    template = """
    <key>CFBundleIdentifier</key>
    <string>org.patchgram.Redo3D</string>
    <key>CFBundleName</key>
    <string>PatchgramRedo3D</string>
    """,
)

apple_resource_bundle(
    name = "PatchgramRedo3D",
    infoplists = [":PatchgramRedo3DInfoPlist"],
    resources = glob([
        "Resources/Redo3D/*.obj",
        "Resources/Redo3D/*.mtl",
        "Resources/Redo3D/*.png",
        "Resources/Redo3D/*.json",
        "Resources/Redo3D/*.tgs",
    ]),
)

swift_library(
    name = "PatchgramLegacyUI",
    module_name = "PatchgramLegacyUI",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    data = [
        ":PatchgramRedo3D",
    ],
    deps = [
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/PatchgramDesignCore:PatchgramDesignCore",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Utils/DeviceModel:DeviceModel",
    ],
    visibility = [
        "//visibility:public",
    ],
)
