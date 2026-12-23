load("@bazel_skylib//rules:write_file.bzl", "write_file")
load("@rules_cc//cc:objc_library.bzl", "objc_library")

load(
    "@build_configuration//:variables.bzl",
    "telegram_api_id",
    "telegram_api_hash",
    "telegram_is_internal_build",
    "telegram_is_appstore_build",
    "telegram_appstore_id",
    "telegram_app_specific_url_scheme",
    "telegram_enable_icloud",
    "telegram_enable_siri",
)

# A generated header, not `-D` options: --verbose_failures (always on in Make.py) prints the whole command line of a
# failed compilation, and the open repository builds releases with public logs.
write_file(
    name = "ApiCredentials",
    out = "ApiCredentials.h",
    content = [
        "#define APP_CONFIG_API_ID {}".format(telegram_api_id),
        "#define APP_CONFIG_API_HASH \"{}\"".format(telegram_api_hash),
        "",
    ],
)

objc_library(
    name = "BuildConfig",
    module_name = "BuildConfig",
    enable_modules = True,
    srcs = glob([
        "Sources/*.m",
    ]) + [
        ":ApiCredentials.h",
    ],
    copts = [
        "-Werror",
        "-Wno-error",
        "-DAPP_CONFIG_IS_INTERNAL_BUILD={}".format(telegram_is_internal_build),
        "-DAPP_CONFIG_IS_APPSTORE_BUILD={}".format(telegram_is_appstore_build),
        "-DAPP_CONFIG_APPSTORE_ID={}".format(telegram_appstore_id),
        "-DAPP_SPECIFIC_URL_SCHEME=\\\"{}\\\"".format(telegram_app_specific_url_scheme),
        "-DAPP_CONFIG_IS_ICLOUD_ENABLED={}".format("true" if telegram_enable_icloud else "false"),
        "-DAPP_CONFIG_IS_SIRI_ENABLED={}".format("true" if telegram_enable_siri else "false"),
    ],
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    includes = [
        "PublicHeaders",
    ],
    deps = [
    ],
    visibility = ["//visibility:public"],
)
