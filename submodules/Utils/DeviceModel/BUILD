load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "DeviceModel",
    module_name = "DeviceModel",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        "-no-warnings-as-errors",
    ],
    # The single source file imports nothing but Foundation. The three dependencies this used to
    # declare were never used, and one of them — AccountContext — sits above Display, so anything
    # below Display could not read the device model without forming a cycle.
    deps = [],
    visibility = [
        "//visibility:public",
    ],
)
