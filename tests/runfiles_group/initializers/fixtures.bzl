"""A data edge can have the same files as the default, but a different supplier."""

load("@rules_python//python:py_executable_info.bzl", "PyExecutableInfo")
load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")

def _describe(target, _ctx):
    return describe.node(add = [
        describe.entry(name = target.label, content = target[DefaultInfo].default_runfiles),
    ])

fixture_describer = describe.make_describer_rule(describe = _describe)

def _projected_data(ctx):
    app = ctx.attr.binary[PyExecutableInfo].app_runfiles

    # Fill existing packages explicitly. Only merging a sibling Python
    # module will reveal the difference between these runfiles objects.
    supplied = app.merge(ctx.runfiles(symlinks = {
        path: ctx.attr.binary[DefaultInfo].files_to_run.executable
        for path in app.empty_filenames.to_list()
    }))
    plain = ctx.runfiles(
        transitive_files = supplied.files,
        symlinks = supplied.symlinks,
        root_symlinks = supplied.root_symlinks,
    )
    return [DefaultInfo(
        files = depset(),
        default_runfiles = plain if ctx.attr.keep_supplier else supplied,
        data_runfiles = supplied if ctx.attr.keep_supplier else plain,
    )]

projected_data = rule(
    implementation = _projected_data,
    attrs = {
        "binary": attr.label(providers = [PyExecutableInfo]),
        "keep_supplier": attr.bool(),
        "_aspect_rule_hints": attr.label_list(default = [Label(":describer")]),
        "_runfiles_group_attrs": attr.string_list(),
    },
)

def _check(ctx):
    binary = ctx.attr.binary
    outputs = packager.plan(ctx, binary).outputs
    merged = ctx.runfiles().merge_all([packager.runfiles(ctx, group) for group in outputs])
    sibling = ctx.runfiles(files = [ctx.file.worker])
    expected = sorted(binary[DefaultInfo].default_runfiles.merge(sibling).empty_filenames.to_list())
    initializer = ctx.file.worker.short_path.removesuffix(ctx.file.worker.basename) + "__init__.py"
    if (initializer in expected) != ctx.attr.expect_initializer:
        fail("Unexpected fixture runfiles for {}: {}".format(binary.label, expected))
    actual = sorted(merged.merge(sibling).empty_filenames.to_list())
    return [AnalysisTestResultInfo(
        success = actual == expected,
        message = "Expected synthetic paths {}, got {}".format(expected, actual),
    )]

effective_initializers_test = rule(
    implementation = _check,
    attrs = {
        "binary": attr.label(aspects = [packager.aspect]),
        "expect_initializer": attr.bool(mandatory = True),
        "worker": attr.label(allow_single_file = True),
    },
    analysis_test = True,
    test = True,
)
