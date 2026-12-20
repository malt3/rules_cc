load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_runfiles_group//runfiles_group:runfiles_group_analysis_test.bzl", "runfiles_group_analysis_test")
load("//cc:defs.bzl", "cc_binary", "cc_library", "cc_test")
load(":membership.bzl", "data_aliases", "fixture_describer", "fixture_resources", "membership_test", "shared_output")

licenses(["notice"])

fixture_describer(name = "fixture_describer")

data_aliases(
    name = "links",
    alias_target = "alias.txt",
    header = "answer.h",
    payload = "payload.txt",
)

cc_library(
    name = "answer",
    srcs = ["answer.cc"],
    hdrs = ["answer.h"],
    # Supply the physical files independently of the aliases.
    data = [
        "alias.txt",
        "payload.txt",
        ":links",
    ],
)

filegroup(
    name = "payload_group",
    srcs = ["payload.txt"],
)

fixture_resources(
    name = "source",
    src = "reader.cc",
)

fixture_resources(
    name = "extra",
    repeated = "lemon",
)

# This filegroup precedes the complete, independently constructed data tree.
# Both fixture#lemon and fixture#lime must still reach the packaging aspect.
filegroup(
    name = "duplicate",
    srcs = [":lemon"],
)

shared_output(name = "first")

shared_output(name = "second")

alias(
    name = "repeated",
    actual = ":payload_group",
)

# The payload and aliases reach this binary both directly and through
# :answer. The test below gets them exclusively through the library.
cc_binary(
    name = "reader",
    srcs = [":source"],
    data = [
        ":duplicate",
        ":extra",
        ":first",
        ":links",
        ":payload_group",
        ":repeated",
        ":second",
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

# A filegroup's data (unlike its srcs) can also populate its default
# runfiles. This earlier edge must not take a file out of :reader's groups.
filegroup(
    name = "duplicate_data",
    data = ["payload.txt"],
)

# This data edge consumes the reader's own runfiles, so it should retain
# the reader's internal groups even where the parent needs the same files.
cc_test(
    name = "bundled_reader_test",
    srcs = ["reader.cc"],
    data = [
        ":duplicate_data",
        ":payload_group",
        ":reader",
    ],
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
        ":bundled_reader_test",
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

membership_test(
    name = "forwarding_test",
    alias_target = "alias.txt",
    binary = ":bundled_reader_test",
    direct_data = True,
    dynamic = select({
        ":force_static": False,
        "//conditions:default": True,
    }),
    library = ":answer",
    nested = ":reader",
    payload = "payload.txt",
    target_compatible_with = _LINUX,
)
