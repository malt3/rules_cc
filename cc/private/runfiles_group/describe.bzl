"""Packaging-time runfiles groups for cc_binary and cc_test.

The label group holds the executable and its other installed default outputs.
Explicit data goes to rules_cc#data. The remaining dependency files (including
solibs, toolchain runtimes and support files inherited from libraries) go to
rules_cc#runtime. Aliases stay with their targets so a packager can deduplicate
the contents within a layer.
"""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")

def _group(name):
    return struct(name = name, files = [], symlinks = [], root_symlinks = [])

def _data_targets(deps, group):
    # collect_default uses data_runfiles on data edges. Files-to-build may
    # also be installed, depending on --incompatible_always_include_files_in_data.
    # Accumulate candidate identities only. A candidate never adds a runfile.
    files = []
    links = []
    for dep in deps:
        info = dep[DefaultInfo]
        files.append(info.files)
        data = info.data_runfiles
        if data:
            files.append(data.files)
            links.extend([data.symlinks, data.root_symlinks])

    # Flatten each union once, even when many edges share a large subtree.
    targets = {f: group for f in depset(transitive = files).to_list()}
    for link in depset(transitive = links).to_list():
        targets[link.target_file] = group
    return targets

def _describe(target, ctx):
    info = target[DefaultInfo]
    actual = info.default_runfiles

    # Starlark cannot copy an empty-files supplier. Its result can depend on
    # files elsewhere in the merged tree.
    if actual.empty_filenames:
        return describe.node(
            add = [describe.entry(name = ctx.label, content = actual)],
            executable_group = ctx.label,
        )

    # Partition only the files installed by this configured binary. Walking
    # dependency groups would import the wrong view of data edges and miss
    # dynamic_deps substitutions, copied DLLs and test runner changes.
    executable = _group(ctx.label)
    data = _group("rules_cc#data")
    runtime = _group("rules_cc#runtime")
    owners = _data_targets(ctx.rule.attr.data, data)
    for f in info.files.to_list():
        owners[f] = executable
    owners[info.files_to_run.executable] = executable

    for f in actual.files.to_list():
        owners.get(f, runtime).files.append(f)
    for link in actual.symlinks.to_list():
        owners.get(link.target_file, runtime).symlinks.append(link)
    for link in actual.root_symlinks.to_list():
        owners.get(link.target_file, runtime).root_symlinks.append(link)

    entries = []
    for group in [data, runtime, executable]:
        if group.symlinks or group.root_symlinks:
            content = ctx.runfiles(
                files = group.files,
                symlinks = depset(group.symlinks),
                root_symlinks = depset(group.root_symlinks),
            )
        elif group.files or group.name == ctx.label:
            content = depset(group.files)
        else:
            continue

        # With a two-layer budget merge the support groups first, while
        # allowing a one-layer budget to merge everything.
        entries.append(describe.entry(
            name = group.name,
            content = content,
            merge_affinity = "" if group.name == ctx.label else "rules_cc",
        ))
    return describe.node(add = entries, executable_group = ctx.label)

cc_executable_describer = describe.make_describer_rule(describe = _describe)
