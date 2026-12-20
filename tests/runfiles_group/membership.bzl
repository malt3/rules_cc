"""Exercise both the producer and consumer sides of a C++ data edge."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("@rules_runfiles_group//runfiles_group:identity_packager.bzl", "RunfilesGroupIdentityInfo")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")
load("//cc/common:cc_info.bzl", "CcInfo")

def _describe_fixture(target, _ctx):
    return describe.node(add = [
        describe.entry(name = "fixture#" + f.basename, content = depset([f]))
        for f in target[DefaultInfo].default_runfiles.files.to_list()
    ])

fixture_describer = describe.make_describer_rule(describe = _describe_fixture)

def _resources(ctx):
    names = ["apple", "banana"] if ctx.file.src else ["lime"]
    resources = [ctx.actions.declare_file(name) for name in names]
    if ctx.outputs.repeated:
        resources.append(ctx.outputs.repeated)
    for f in resources:
        ctx.actions.write(f, f.basename)
    output = ctx.file.src
    if not output:
        # A data dependency can install outputs outside its default groups.
        output = ctx.actions.declare_file("metadata")
        ctx.actions.write(output, "extra")
    return [DefaultInfo(
        files = depset([output]),
        default_runfiles = ctx.runfiles(files = resources),
        data_runfiles = ctx.runfiles(files = reversed(resources)),
    )]

fixture_resources = rule(
    implementation = _resources,
    attrs = {
        "repeated": attr.output(),
        "src": attr.label(allow_single_file = True),
        "_aspect_rule_hints": attr.label_list(default = [Label(":fixture_describer")]),
        "_runfiles_group_attrs": attr.string_list(),
    },
)

def _shared(ctx):
    # Two owners register the same shareable action and install its links.
    out = ctx.actions.declare_file("shared.txt")
    ctx.actions.write(out, "shared")
    return [DefaultInfo(runfiles = ctx.runfiles(
        files = [out],
        symlinks = {"shared_alias": out},
        root_symlinks = {"shared_root": out},
    ))]

shared_output = rule(implementation = _shared)

def _aliases(ctx):
    # Deliberately give a described dependency different default and data
    # runfiles. Forwarding its normal groups would package the header.
    return [DefaultInfo(
        # The payload is also a separate filegroup's actual runfile.
        files = depset([ctx.file.payload]),
        default_runfiles = ctx.runfiles(files = [ctx.file.header]),
        data_runfiles = ctx.runfiles(
            files = [ctx.file.alias_target],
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
        "_aspect_rule_hints": attr.label_list(default = [Label(":fixture_describer")]),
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

    direct = outputs.get(str(Label(":payload_group")))
    aliases = outputs.get(str(Label(":links")))
    runtime = outputs.get(str(ctx.attr.library.label))
    if ctx.attr.nested:
        nested = outputs.get(str(ctx.attr.nested.label))
        if not nested or packager.files(nested).to_list() != [ctx.attr.nested[DefaultInfo].files_to_run.executable]:
            issues.append("Expected the nested reader's own executable group")
    if ctx.attr.direct_data:
        for name in ["apple", "banana", "lemon", "lime"]:
            resource = outputs.get("fixture#" + name)
            if not resource or [f.basename for f in packager.files(resource).to_list()] != [name]:
                issues.append("Missing forwarded resource group for " + name)
        for part in binary[RunfilesGroupIdentityInfo].shared.to_list():
            if part.name == Label(":payload_group") and part.pieces:
                issues.append("Alias caused repeated materialization of :payload_group")
        if not direct or packager.files(direct).to_list() != [ctx.file.payload]:
            issues.append("Expected the opaque filegroup to own only the payload")
        if not aliases or packager.files(aliases).to_list() != [ctx.file.alias_target]:
            issues.append("Expected the projected data edge to own only its alias target")
    elif direct or aliases:
        issues.append("Unexpected direct data groups")
    support = aliases if ctx.attr.direct_data else runtime
    if support:
        rf = packager.runfiles(ctx, support)
        for path, links in [("payload_alias", rf.symlinks), ("cc_fixture_root", rf.root_symlinks)]:
            if [(link.path, link.target_file) for link in links.to_list()] != [(path, ctx.file.alias_target)]:
                issues.append("Missing or unexpected alias for " + path)

    runtime_files = packager.files(runtime).to_list() if runtime else []
    if not ctx.attr.direct_data:
        for resource in [ctx.file.alias_target, ctx.file.payload]:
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
        "nested": attr.label(),
        "dynamic": attr.bool(),
        "library": attr.label(providers = [CcInfo]),
        "alias_target": attr.label(allow_single_file = True),
        "payload": attr.label(allow_single_file = True),
    },
    analysis_test = True,
    test = True,
)
