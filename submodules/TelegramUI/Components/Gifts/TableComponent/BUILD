load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "TableComponent",
    module_name = "TableComponent",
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
        "//submodules/ComponentFlow",
        "//submodules/TelegramPresentationData",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/PatchgramDesignCore:PatchgramDesignCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)
