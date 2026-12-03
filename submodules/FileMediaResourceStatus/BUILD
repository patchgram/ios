load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "FileMediaResourceStatus",
    module_name = "FileMediaResourceStatus",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/MediaResources:MediaResources",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/PatchgramPreferences:PatchgramPreferences",
    ],
    visibility = [
        "//visibility:public",
    ],
)
