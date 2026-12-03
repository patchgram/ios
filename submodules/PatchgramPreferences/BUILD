load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Patchgram's persisted settings (`PatchgramSettings` and the types stored in it). Kept out of
# TelegramUIPreferences on purpose: nearly every new function adds a field here, and a change to
# TelegramUIPreferences' interface recompiles some 750 modules, while only the modules that read
# the settings depend on this one.
swift_library(
    name = "PatchgramPreferences",
    module_name = "PatchgramPreferences",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    deps = [
        "//submodules/Utils/DeviceModel:DeviceModel",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
    ],
    visibility = [
        "//visibility:public",
    ],
)
