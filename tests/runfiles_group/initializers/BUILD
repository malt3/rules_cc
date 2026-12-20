load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_python//python:py_binary.bzl", "py_binary")
load("@rules_runfiles_group//runfiles_group:runfiles_group_analysis_test.bzl", "runfiles_group_analysis_test")
load("//cc:defs.bzl", "cc_binary")
load(":fixtures.bzl", "directory_projection", "effective_initializers_test", "fixture_describer", "projected_data", "projection_test", "reordered", "reordered_describer")

licenses(["notice"])

# Older Bazel versions own the C++ rules and may have older Python providers.
_SUPPORTED = [] if bazel_features.cc.cc_common_is_in_rules_cc else ["@platforms//:incompatible"]

# Use the public Python rule to exercise Bazel's real empty-files supplier.
py_binary(
    name = "legacy",
    srcs = ["source/legacy.py"],
    legacy_create_init = True,
    target_compatible_with = _SUPPORTED,
)

fixture_describer(name = "describer")

# In both directions the concrete files are identical. A later merge
# must use the supplier that traveled on the data edge.
# Python skips directories named __pycache__ when generating initializers.
_CASES = [
    ("stripped", "__pycache__", False),
    ("supplied", "supplied_consumer", True),
]

[
    projected_data(
        name = name,
        binary = ":legacy",
        keep_supplier = keep,
        target_compatible_with = _SUPPORTED,
    )
    for name, _, keep in _CASES
]

[
    cc_binary(
        name = consumer,
        srcs = ["main.cc"],
        data = [":" + name],
        target_compatible_with = _SUPPORTED,
    )
    for name, consumer, _ in _CASES
]

[
    effective_initializers_test(
        name = name + "_data_preserves_initializer_behavior_test",
        binary = ":" + consumer,
        expect_initializer = keep,
        target_compatible_with = _SUPPORTED,
        worker = "plugins/worker.py",
    )
    for name, consumer, keep in _CASES
]

# Bazel elides the child link through its real directory before generating
# initializers. A packager must be able to repeat that merge on visible keys.
[
    directory_projection(
        name = name,
        directory = "plugins",
        target_compatible_with = _SUPPORTED,
        worker = "plugins/worker.py",
    )
    for name in [
        "projection",
        "duplicate",
    ]
]

filegroup(
    name = "already_grouped",
    data = [":projected"],
    target_compatible_with = _SUPPORTED,
)

filegroup(
    name = "combined",
    data = [
        ":projection",
        ":supplied",
    ],
    target_compatible_with = _SUPPORTED,
)

reordered_describer(name = "reordered_hint")

reordered(
    name = "wrapper",
    dep = ":projected",
    target_compatible_with = _SUPPORTED,
)

[
    cc_binary(
        name = name,
        srcs = ["main.cc"],
        data = inputs,
        target_compatible_with = _SUPPORTED,
    )
    for name, inputs in [
        (
            "projected",
            [
                ":projection",
                ":supplied",
            ],
        ),
        (
            "nested",
            [":projected"],
        ),
        (
            "overlapping",
            [
                ":duplicate",
                ":projected",
            ],
        ),
        (
            "new_package",
            [
                "plugins/worker.py",
                ":nested",
            ],
        ),
        (
            "filegroup_first",
            [
                ":already_grouped",
                ":projected",
            ],
        ),
        (
            "combined_first",
            [
                ":combined",
                ":projection",
                ":supplied",
            ],
        ),
        (
            "reordered_data",
            [":wrapper"],
        ),
    ]
]

[
    projection_test(
        name = prefix + "_projection_preserves_supplier_test",
        binary = binary,
        target_compatible_with = _SUPPORTED,
        worker = "plugins/worker.py",
    )
    for prefix, binary in [
        ("directory", ":projected"),
        ("nested_directory", ":nested"),
        ("filegroup", ":filegroup_first"),
        ("combined", ":combined_first"),
        ("merged", ":new_package"),
        ("reordered", ":reordered_data"),
    ]
]

# A parent-owned output can itself activate an initializer.
cc_binary(
    name = "additional/plugin.so",
    srcs = ["main.cc"],
    data = [":projected"],
    linkshared = True,
    target_compatible_with = _SUPPORTED,
)

[
    runfiles_group_analysis_test(
        name = name + "_test",
        binaries = [binary],
        overlapping_group_behavior = "error",
        require_describer = True,
        target_compatible_with = _SUPPORTED,
    )
    for name, binary in [
        ("overlapping_projection_has_one_owner", ":overlapping"),
        ("nested_module_preserves_initializers", ":new_package"),
        ("shared_object_preserves_initializers", ":additional/plugin.so"),
    ]
]
