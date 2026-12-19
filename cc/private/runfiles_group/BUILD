load("@bazel_skylib//:bzl_library.bzl", "bzl_library")
load(":describe.bzl", "cc_executable_describer")

licenses(["notice"])

exports_files(
    ["describe.bzl"],
    visibility = ["//cc/private:__pkg__"],
)

filegroup(
    name = "srcs",
    srcs = [
        "BUILD",
        "describe.bzl",
    ],
    visibility = ["//cc:__subpackages__"],
)

bzl_library(
    name = "describe",
    srcs = ["describe.bzl"],
    deps = ["@rules_runfiles_group//runfiles_group:describe"],
)

cc_executable_describer(
    name = "executable",
    visibility = ["//visibility:public"],
)
