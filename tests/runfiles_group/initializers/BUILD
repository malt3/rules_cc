load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_python//python:py_binary.bzl", "py_binary")
load("//cc:defs.bzl", "cc_binary")
load(":fixtures.bzl", "effective_initializers_test", "fixture_describer", "projected_data")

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
