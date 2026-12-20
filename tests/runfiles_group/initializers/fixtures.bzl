"""A data edge can have the same files as the default, but a different supplier."""

load("@rules_python//python:py_executable_info.bzl", "PyExecutableInfo")
load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("@rules_runfiles_group//runfiles_group:identity_packager.bzl", "RunfilesGroupIdentityInfo")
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

def _projection(ctx):
    return [DefaultInfo(runfiles = ctx.runfiles(symlinks = {
        "pkg/items": ctx.file.directory,
        "pkg/items/worker.py": ctx.file.worker,
    }))]

directory_projection = rule(
    implementation = _projection,
    attrs = {
        "directory": attr.label(allow_single_file = True),
        "worker": attr.label(allow_single_file = True),
    },
)

def _projection_test(ctx):
    info = ctx.attr.binary[RunfilesGroupIdentityInfo]

    # Preserve the supplier from any contribution that survives masking.
    retained = []
    for part in info.owned.to_list() + info.shared.to_list():
        handles = [h for _, h in part.pieces.to_list()] if part.pieces else [part.handle]
        for handle in handles:
            rf = packager.runfiles(ctx, handle)
            if "pkg/items/worker.py" not in [link.path for link in rf.symlinks.to_list()]:
                retained.append(rf)
    visible = ctx.runfiles().merge_all(retained)
    if ctx.attr.expect_root_child:
        path = ctx.workspace_name + "/pkg/__init__.py/token"
        roots = {link.path: link.target_file for link in visible.root_symlinks.to_list()}
        if roots.get(path) != ctx.file.worker:
            fail("Expected real root mapping at " + path)
    sibling = ctx.runfiles(symlinks = {"pkg/visible.py": ctx.file.worker})
    initializer = "pkg/__init__.py"
    before = visible.empty_filenames.to_list()
    after = visible.merge(sibling).empty_filenames.to_list()
    return [AnalysisTestResultInfo(
        success = initializer not in before and initializer in after,
        message = "Expected only the visible sibling to create {}. Got {} then {}".format(initializer, before, after),
    )]

projection_test = rule(
    implementation = _projection_test,
    attrs = {
        "expect_root_child": attr.bool(),
        "binary": attr.label(aspects = [packager.aspect]),
        "worker": attr.label(allow_single_file = True),
    },
    analysis_test = True,
    test = True,
)

def _reordered(ctx):
    exe = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.write(exe, "", is_executable = True)
    child = ctx.attr.dep[DefaultInfo].default_runfiles
    own = ctx.runfiles(files = [exe])
    return [DefaultInfo(
        executable = exe,
        default_runfiles = child.merge(own),
        data_runfiles = own.merge(child),
    )]

def _describe_reordered(target, ctx):
    return describe.node(
        add = [describe.entry(name = ctx.label, content = target[DefaultInfo].files)],
        merge_from = ["dep"],
        executable_group = ctx.label,
    )

reordered_describer = describe.make_describer_rule(describe = _describe_reordered)

reordered = rule(
    implementation = _reordered,
    executable = True,
    attrs = {
        "dep": attr.label(),
        "_aspect_rule_hints": attr.label_list(default = [Label(":reordered_hint")]),
        "_runfiles_group_attrs": attr.string_list(default = ["dep"]),
    },
)

# An executable without a describer can combine a supplier and a hidden
# module in one indivisible runfiles object.
def _opaque(ctx):
    exe = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.write(exe, "", is_executable = True)
    return [DefaultInfo(
        executable = exe,
        runfiles = ctx.runfiles(files = [exe]).merge_all([d[DefaultInfo].data_runfiles for d in ctx.attr.data]),
    )]

opaque_executable = rule(
    implementation = _opaque,
    executable = True,
    attrs = {"data": attr.label_list()},
)

def _bundle(ctx):
    return [DefaultInfo(runfiles = ctx.runfiles().merge_all([d[DefaultInfo].data_runfiles for d in ctx.attr.data]))]

def _describe_bundle(target, ctx):
    return describe.node(add = [
        describe.entry(name = target.label, content = d[DefaultInfo].data_runfiles)
        for d in ctx.rule.attr.data
    ])

bundle_describer = describe.make_describer_rule(describe = _describe_bundle)

bundle = rule(
    implementation = _bundle,
    attrs = {
        "data": attr.label_list(),
        "_aspect_rule_hints": attr.label_list(default = [Label(":bundle_hint")]),
        "_runfiles_group_attrs": attr.string_list(),
    },
)

def _root_child(ctx):
    path = ctx.workspace_name + "/pkg/__init__.py/token"
    return [DefaultInfo(runfiles = ctx.runfiles(root_symlinks = {path: ctx.file.src}))]

root_child = rule(
    implementation = _root_child,
    attrs = {"src": attr.label(allow_single_file = True)},
)
