"""Exercise both the producer and consumer sides of a C++ data edge."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")
load("//cc/common:cc_info.bzl", "CcInfo")

def _describe_aliases(target, ctx):
    return describe.node(add = [describe.entry(name = ctx.label, content = target[DefaultInfo].default_runfiles)])

aliases_describer = describe.make_describer_rule(describe = _describe_aliases)

def _aliases(ctx):
    # Deliberately give a described dependency different default and data
    # runfiles. Forwarding its normal groups would package the header.
    return [DefaultInfo(
        files = depset(),
        default_runfiles = ctx.runfiles(files = [ctx.file.header]),
        data_runfiles = ctx.runfiles(
            files = [ctx.file.payload],
            symlinks = {"payload_alias": ctx.file.alias_target},
            root_symlinks = {"cc_fixture_root": ctx.file.alias_target},
        ),
    )]

data_aliases = rule(
    implementation = _aliases,
    attrs = {
        "header": attr.label(allow_single_file = True),
        "alias_target": attr.label(allow_single_file = True),
        "payload": attr.label(allow_single_file = True),
        "_aspect_rule_hints": attr.label_list(default = [Label(":aliases_describer")]),
        "_runfiles_group_attrs": attr.string_list(),
    },
)

def _file_set(files):
    return {f: True for f in files.to_list()}

def _impl(ctx):
    binary = ctx.attr.binary
    plan = packager.plan(ctx, binary)
    outputs = {output.name: output for output in plan.outputs}
    issues = []
    info = binary[DefaultInfo]

    # A static cc_test can also install its debug package with --build_test_dwp.
    installed = _file_set(info.default_runfiles.files)
    own = {f: True for f in info.files.to_list() if f in installed}
    own[info.files_to_run.executable] = True
    if not plan.outputs[-1].executable or plan.outputs[-1].name != str(binary.label):
        issues.append("Expected the binary label to name the final executable group")
    if _file_set(packager.files(plan.outputs[-1])) != own:
        issues.append("Expected only the executable and its installed outputs in the final group")

    # Even with a two-layer limit a code edit should only affect the executable.
    limited = packager.plan(ctx, binary, max_groups = 2)
    if len(limited.outputs) != 2 or _file_set(packager.files(limited.outputs[-1])) != own:
        issues.append("Expected the dependencies to merge first")

    data = outputs.get("rules_cc#data")
    runtime = outputs.get("rules_cc#runtime")
    if bool(data) != ctx.attr.direct_data:
        issues.append("Unexpected data group in %s" % outputs.keys())
    expected = [ctx.file.alias_target, ctx.file.payload]
    if data:
        files = packager.files(data).to_list()
        if len(files) != len(expected) or not all([f in files for f in expected]):
            issues.append("Expected %s in the data group, got %s" % (expected, files))
    support = data or runtime
    if support:
        rf = packager.runfiles(ctx, support)
        for path, links in [("payload_alias", rf.symlinks), ("cc_fixture_root", rf.root_symlinks)]:
            if [(link.path, link.target_file) for link in links.to_list()] != [(path, ctx.file.alias_target)]:
                issues.append("Missing or unexpected alias for " + path)

    runtime_files = packager.files(runtime).to_list() if runtime else []
    if not data:
        for resource in expected:
            if resource not in runtime_files:
                issues.append("Missing transitive runtime file " + resource.short_path)
    inputs = ctx.attr.library[CcInfo].linking_context.linker_inputs.to_list()
    libraries = [lib for inp in inputs for lib in inp.libraries]
    if not libraries:
        issues.append("Expected a library from the fixture's CcInfo")
    for lib in libraries:
        # Static-only toolchains have no solib even when linkstatic is False.
        artifact = lib.dynamic_library
        if artifact and (artifact in runtime_files) != ctx.attr.dynamic:
            issues.append("Unexpected runtime membership for " + artifact.short_path)
    for artifact in runtime_files:
        if artifact.basename.endswith((".a", ".o", ".cc", ".h")):
            issues.append("Compile/link input in runtime: " + artifact.short_path)
    return [AnalysisTestResultInfo(success = not issues, message = "\n".join(issues))]

membership_test = rule(
    implementation = _impl,
    attrs = {
        "binary": attr.label(aspects = [packager.aspect]),
        "direct_data": attr.bool(),
        "dynamic": attr.bool(),
        "library": attr.label(providers = [CcInfo]),
        "alias_target": attr.label(allow_single_file = True),
        "payload": attr.label(allow_single_file = True),
    },
    analysis_test = True,
    test = True,
)
