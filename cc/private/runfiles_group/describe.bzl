"""Describe the runfiles actually installed by cc_binary and cc_test."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("//cc/common:cc_info.bzl", "CcInfo")
load("//cc/common:cc_shared_library_info.bzl", "CcSharedLibraryInfo")

def _group(name):
    return struct(name = name, files = [], symlinks = [], root_symlinks = [])

def _claim_files(owners, inputs):
    if not inputs:
        return

    # A single dependency often covers the entire tree, even when many
    # edges share it. Stop before flattening the remaining depsets then.
    files = depset(transitive = [fs for _, fs in inputs])
    pending = {f: True for f in files.to_list() if f not in owners}
    if not pending:
        return
    first, candidates = inputs[0]
    for f in candidates.to_list():
        if pending.pop(f, None):
            owners[f] = first
    if not pending:
        return

    # Bulk updates keep heavily overlapping inputs out of a per-file
    # Starlark loop. Earlier edges win ties.
    claims = {}
    for label, candidates in reversed(inputs[1:]):
        items = candidates.to_list()
        claims.update(zip(items, [label] * len(items)))
    for f in pending:
        owners[f] = claims[f]

def _claim(owners, deps, data):
    defaults = []
    projected = []
    sources = []
    for dep in deps:
        info = dep[DefaultInfo]
        rf = info.data_runfiles if data else info.default_runfiles
        if not rf:
            continue

        # A direct source file has empty data_runfiles. Bazel always
        # includes the file itself, independent of the data outputs flag.
        if data and not rf.files:
            outputs = info.files.to_list()
            if len(outputs) == 1 and outputs[0].is_source and outputs[0].owner == dep.label:
                sources.append(outputs[0])

        # Keep an intact default tree (such as a nested binary) ahead of a
        # filegroup that repeats part of it. This is only a priority hint.
        # _same_view checks the actual contribution before forwarding.
        bucket = defaults if data and rf.files and rf == info.default_runfiles else projected
        bucket.append((dep.label, rf))

    # Keep ordinary file claims ahead of aliases on the same attribute.
    inputs = defaults + projected
    _claim_files(owners, [(label, rf.files) for label, rf in inputs if rf.files])
    for label, rf in inputs:
        for links in (rf.symlinks, rf.root_symlinks):
            for link in links.to_list():
                owners.setdefault(link.target_file, label)

    for f in sources:
        owners.setdefault(f, f.owner)

def _claim_library_aliases(owners, ctx, files, executable):
    # create_dynamic_libraries_copy_actions puts a symlink with the original
    # basename beside the binary. The copy is owned by the binary. Keep it
    # with its library only if a unique installed dynamic input matches.
    copies = {
        f.basename: f
        for f in files
        if f.owner == ctx.label and f not in owners and f.dirname == executable.dirname
    }

    # cc_import preserves the basename of the library in its solib alias.
    # A repeated basename only triggers a check of the actual linker inputs.
    if not copies and len({f.basename: True for f in files}) == len(files):
        return

    installed = {f: True for f in files}
    matches = {}

    # dynamic_deps can replace the original linker inputs with direct or
    # transitive shared libraries. Only consider artifacts installed here.
    dynamic = [dep[CcSharedLibraryInfo] for dep in ctx.rule.attr.dynamic_deps]
    dynamic += depset(transitive = [d.dynamic_deps for d in dynamic]).to_list()
    inputs = depset(
        direct = [d.linker_input for d in dynamic],
        transitive = [
            dep[CcInfo].linking_context.linker_inputs
            for dep in ctx.rule.attr.deps
            if CcInfo in dep
        ],
    )
    for linker_input in inputs.to_list():
        for library in linker_input.libraries:
            f = library.dynamic_library
            if not f or f not in installed:
                continue

            # Both an explicit data file and its solib symlink can be
            # installed. Require the exact library identity, not just a name.
            original = library.resolved_symlink_dynamic_library
            if original and original.basename == f.basename and original in installed and original in owners:
                owners[f] = owners[original]
            if f.basename in copies:
                if matches.setdefault(f.basename, f) != f:
                    matches[f.basename] = None
    for name, f in matches.items():
        if f and f.owner and f.owner != ctx.label:
            owners[copies[name]] = owners.get(f, f.owner)

def _links(entries):
    # SymlinkEntry compares by identity, not by path and target.
    return {(link.path, link.target_file): True for link in entries}

def _same_view(rf, group):
    if not rf or rf.empty_filenames:
        return False
    return (
        {f: True for f in rf.files.to_list()} == {f: True for f in group.files} and
        _links(rf.symlinks.to_list()) == _links(group.symlinks) and
        _links(rf.root_symlinks.to_list()) == _links(group.root_symlinks)
    )

def _entry(ctx, group):
    content = depset(group.files)
    if group.symlinks or group.root_symlinks:
        content = ctx.runfiles(
            transitive_files = content,
            symlinks = depset(group.symlinks),
            root_symlinks = depset(group.root_symlinks),
        )
    return describe.entry(
        name = group.name,
        content = content,
        merge_affinity = "" if group.name == ctx.label else "rules_cc",
    )

def _support_affinity(partial, _owner):
    # A forwarded executable is a dependency here. Prefer merging it with
    # other support groups under a budget, keeping explicit affinities intact.
    return None if partial.merge_affinity else {"merge_affinity": "rules_cc"}

def _edge(attr, groups):
    # Several aliases in one attribute can resolve to the same label.
    # Consume each projection once, even for packagers with distinct handles.
    def _project(ctx, dep):
        group = groups.pop(dep.label, None)
        return _entry(ctx, group) if group else None

    def _described(ctx, dep):
        group = groups.pop(dep.label, None)
        if group and _same_view(dep[DefaultInfo].default_runfiles, group):
            return "forward"
        return _entry(ctx, group) if group else None

    return describe.merge_from(attr, fallback = _project, on_described = _described, regroup = _support_affinity)

def _describe(target, ctx):
    info = target[DefaultInfo]
    actual = info.default_runfiles

    # Starlark cannot copy an empty-files supplier. Its result can depend on
    # files elsewhere in the merged tree.
    if actual.empty_filenames:
        return describe.node(
            add = [describe.entry(name = ctx.label, content = actual)],
            merge_from = [],
            executable_group = ctx.label,
        )

    # Data runfiles win over inherited files. A shared artifact and all its
    # installed aliases follow the same claim. Declaration order breaks ties.
    owners = {f: ctx.label for f in info.files.to_list()}
    owners[info.files_to_run.executable] = ctx.label
    edges = {}
    for attr in ctx.rule.attr._runfiles_group_attrs:
        deps = getattr(ctx.rule.attr, attr)
        for dep in deps:
            edges.setdefault(dep.label, attr)
        _claim(owners, deps, attr == "data")

    # --incompatible_always_include_files_in_data controls whether a data
    # edge also installs files-to-build. Never let such a candidate take a
    # file from an edge that actually contributes it as a runfile.
    _claim_files(owners, [(dep.label, dep[DefaultInfo].files) for dep in ctx.rule.attr.data])

    # Only the configured binary knows the result of linkstatic, dynamic_deps
    # substitution, DLL relocation and test runner selection. Use the owner of
    # each installed solib when no direct runfiles edge claimed it.
    files = actual.files.to_list()
    _claim_library_aliases(owners, ctx, files, info.files_to_run.executable)
    groups = {ctx.label: _group(ctx.label)}
    for key, items in [
        ("files", files),
        ("symlinks", actual.symlinks.to_list()),
        ("root_symlinks", actual.root_symlinks.to_list()),
    ]:
        for item in items:
            f = item if key == "files" else item.target_file
            name = owners.get(f)
            if name == None:
                # Binary-owned copies (notably DLLs) expose no dependency
                # label. Keep each installed path independently selectable.
                name = f.owner if f.owner and f.owner != ctx.label else "rules_cc#runtime/" + f.short_path
            if name not in groups:
                groups[name] = _group(name)
            getattr(groups[name], key).append(item)

    # An alias or a dependency listed in two attributes can resolve to the
    # same label. Contribute its installed view only once.
    add = []
    by_attr = {}
    for name, group in groups.items():
        if name in edges:
            by_attr.setdefault(edges[name], {})[name] = group
        else:
            add.append(_entry(ctx, group))
    return describe.node(
        add = add,
        merge_from = [_edge(attr, selected) for attr, selected in by_attr.items()],
        executable_group = ctx.label,
    )

cc_executable_describer = describe.make_describer_rule(describe = _describe)
