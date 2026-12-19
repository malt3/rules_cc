load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_runfiles_group//runfiles_group:runfiles_group_analysis_test.bzl", "runfiles_group_analysis_test")
load("//cc:defs.bzl", "cc_binary", "cc_library", "cc_test")
load(":membership.bzl", "aliases_describer", "data_aliases", "membership_test")

licenses(["notice"])

aliases_describer(name = "aliases_describer")

data_aliases(
    name = "aliases",
    alias_target = "alias.txt",
    header = "answer.h",
    payload = "payload.txt",
)

cc_library(
    name = "answer",
    srcs = ["answer.cc"],
    hdrs = ["answer.h"],
    # Only this library installs alias.txt at its ordinary file path.
    data = [
        "alias.txt",
        ":aliases",
    ],
)

# The payload and aliases reach this binary both directly and through
# :answer. The test below gets them exclusively through the library.
cc_binary(
    name = "reader",
    srcs = ["reader.cc"],
    data = [
        "payload.txt",
        ":aliases",
    ],
    linkstatic = False,
    deps = [
        ":answer",
        "//cc/runfiles",
    ],
)

cc_test(
    name = "reader_test",
    srcs = ["reader.cc"],
    linkstatic = True,
    deps = [
        ":answer",
        "//cc/runfiles",
    ],
)

runfiles_group_analysis_test(
    name = "completeness_test",
    binaries = [
        ":reader",
        ":reader_test",
    ],
    overlapping_group_behavior = "error",
    require_describer = bazel_features.cc.cc_common_is_in_rules_cc,
)

# These checks exercise ELF solib artifacts on the ruleset-owned path.
_LINUX = ["@platforms//os:linux"] if bazel_features.cc.cc_common_is_in_rules_cc else ["@platforms//:incompatible"]

config_setting(
    name = "force_static",
    values = {"dynamic_mode": "off"},
)

config_setting(
    name = "force_dynamic",
    values = {"dynamic_mode": "fully"},
)

membership_test(
    name = "dynamic_membership_test",
    alias_target = "alias.txt",
    binary = ":reader",
    direct_data = True,
    dynamic = select({
        ":force_static": False,
        "//conditions:default": True,
    }),
    library = ":answer",
    payload = "payload.txt",
    target_compatible_with = _LINUX,
)

membership_test(
    name = "static_membership_test",
    alias_target = "alias.txt",
    binary = ":reader_test",
    dynamic = select({
        ":force_dynamic": True,
        "//conditions:default": False,
    }),
    library = ":answer",
    payload = "payload.txt",
    target_compatible_with = _LINUX,
)
