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

def _intact_data(rf, default):
    # A rule can construct equivalent default and data runfiles separately,
    # even in a different order. Runfiles equality alone misses those trees.
    if rf == default:
        return True
    if not default or not default.files or rf.empty_filenames:
        return False
    return _same_view(default, _contents(rf))

def _claim(owners, deps, data):
    executables = []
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

        # A filegroup's data can itself be an intact tree. Prefer the
        # executable it repeats. A single-file filegroup can report the
        # same executable, but does not own it.
        bucket = projected
        if data and len(deps) > 1 and rf.files and _intact_data(rf, info.default_runfiles):
            exe = info.files_to_run.executable
            bucket = executables if exe and exe.owner == dep.label else defaults
        bucket.append((dep.label, rf))

    # Keep ordinary file claims ahead of aliases on the same attribute.
    inputs = executables + defaults + projected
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

    # An import can also be installed without being linked. Include its
    # exact solib aliases, but only infer relocated copies from linked inputs.
    installed_inputs = depset(transitive = [
        dep[CcInfo].linking_context.linker_inputs
        for dep in ctx.rule.attr.data + ctx.rule.attr.srcs
        if CcInfo in dep
    ])
    linked = inputs.to_list()
    for linker_input in linked + installed_inputs.to_list():
        for library in linker_input.libraries:
            f = library.dynamic_library
            if not f or f not in installed:
                continue

            # Both an explicit data file and its solib symlink can be
            # installed. Require the exact library identity, not just a name.
            original = library.resolved_symlink_dynamic_library
            if original and original.basename == f.basename and original in installed and original in owners:
                owners[f] = owners[original]
    if not copies:
        return
    matches = {}
    for linker_input in linked:
        for library in linker_input.libraries:
            f = library.dynamic_library
            if f and f.basename in copies and f in installed:
                if matches.setdefault(f.basename, f) != f:
                    matches[f.basename] = None
    for name, f in matches.items():
        if f and f.owner and f.owner != ctx.label:
            owners[copies[name]] = owners.get(f, f.owner)

def _links(entries):
    # SymlinkEntry compares by identity, not by path and target.
    return {(link.path, link.target_file): True for link in entries}

def _same_view(rf, group):
    return rf and not rf.empty_filenames and _same_contents(rf, group)

def _same_contents(rf, group):
    files = rf.files.to_list()
    return (
        len(files) == len(group.files) and
        (files == group.files or {f: True for f in files} == {f: True for f in group.files}) and
        _links(rf.symlinks.to_list()) == _links(group.symlinks) and
        _links(rf.root_symlinks.to_list()) == _links(group.root_symlinks)
    )

def _split_outputs(dep, group):
    # A data edge can install a complete tree plus additional outputs,
    # such as Kotlin jdeps or .NET publish files.
    if len(group.files) < 2:
        return None
    info = dep[DefaultInfo]
    rf = info.default_runfiles
    if not info.files or not rf or not rf.files or rf.empty_filenames:
        return None
    files = rf.files.to_list()
    if len(files) >= len(group.files):
        return None
    default = {f: True for f in files}
    extra = [f for f in group.files if f not in default]
    if len(default) + len(extra) != len(group.files):
        return None
    outputs = {f: True for f in info.files.to_list()}
    if not all([f in outputs for f in extra]):
        return None

    # Never split another reference to an installed file. A shareable
    # action can have multiple owners, and a link can target an output.
    retained = {f.path: True for f in files}
    for link in group.symlinks + group.root_symlinks:
        retained[link.target_file.path] = True
    if any([f.path in retained for f in extra]):
        return None
    if (_links(rf.symlinks.to_list()) != _links(group.symlinks) or
        _links(rf.root_symlinks.to_list()) != _links(group.root_symlinks)):
        return None

    group.files.clear()
    group.files.extend(files)

    # Keep the executable group reusable on its own. For a non-executable,
    # the dependency label lets an opaque fallback merge with these outputs.
    # A single-file filegroup also has an executable, outside its runfiles.
    return describe.entry(
        name = "rules_cc#outputs/" + str(dep.label) if info.files_to_run.executable in default else dep.label,
        content = depset(extra),
        merge_affinity = "rules_cc",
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

def _edge(attr, groups, probe):
    # Several aliases in one attribute can resolve to the same label.
    # Consume each projection once, even for packagers with distinct handles.
    def _project(ctx, dep):
        group = groups.pop(dep.label, None)
        return _entry(ctx, group) if group else None

    def _described(ctx, dep):
        group = groups.pop(dep.label, None)
        if not group:
            return None
        default = dep[DefaultInfo].default_runfiles
        if _same_view(default, group) and not default.merge(probe).empty_filenames:
            return "forward"
        return _entry(ctx, group)

    return describe.merge_from(attr, fallback = _project, on_described = _described, regroup = _support_affinity)

def _has_supplier(rf, probe):
    return rf and (rf.empty_filenames or rf.merge(probe).empty_filenames)

def _contents(rf):
    return struct(
        files = rf.files.to_list(),
        symlinks = rf.symlinks.to_list(),
        root_symlinks = rf.root_symlinks.to_list(),
    )

def _same_supplier_view(rf, default, probe):
    if rf == default:
        return True

    # Different merge orders can yield the same files. Check the supplier
    # too, including the dormant case where neither tree has empties yet.
    return (
        default and
        _same_contents(default, _contents(rf)) and
        sorted(rf.empty_filenames.to_list()) == sorted(default.empty_filenames.to_list()) and
        sorted(rf.merge(probe).empty_filenames.to_list()) == sorted(default.merge(probe).empty_filenames.to_list())
    )

def _supplied_edge(attr, selected, into):
    def _opaque(ctx, dep):
        rf = selected.pop(dep.label, None)
        return describe.entry(name = into or ctx.label, content = rf) if rf else None

    def _forward(_ctx, dep):
        return "forward" if selected.pop(dep.label, None) else None

    return describe.merge_from(attr, fallback = _opaque, on_described = _forward, into = into)

def _installed(rf, files, links, roots):
    for known, items in [(files, rf.files), (links, rf.symlinks), (roots, rf.root_symlinks)]:
        for item in items.to_list():
            if item not in known:
                return False
    return True

def _union(ctx, edges):
    return ctx.runfiles().merge_all([rf for _, _, rf in edges])

def _supplied_runfiles(ctx, actual, probe):
    # A directory can hide a module even in a later parent's runfiles.
    # Two edges can share files but only one may expose a supplier separate
    # from the hidden path. Keep intact contributions as individual pieces.
    files = {f: True for f in actual.files.to_list()}
    links = {s: True for s in actual.symlinks.to_list()}
    roots = {s: True for s in actual.root_symlinks.to_list()}
    edges = []
    for attr in ctx.rule.attr._runfiles_group_attrs:
        for dep in getattr(ctx.rule.attr, attr):
            info = dep[DefaultInfo]
            rf = info.data_runfiles if attr == "data" else info.default_runfiles
            if rf and (rf.files or rf.symlinks or rf.root_symlinks or _has_supplier(rf, probe)):
                edges.append((attr, dep, rf))

    # Check and probe the union once. Repeating the probe for each edge
    # would traverse a large shared tree once per dependency.
    covered = _union(ctx, edges)
    if not _installed(covered, files, links, roots):
        edges = [e for e in edges if _installed(e[2], files, links, roots)]
        covered = _union(ctx, edges)
    if not _has_supplier(covered, probe):
        # Starlark cannot copy a supplier to an arbitrary subset.
        return describe.node(
            add = [describe.entry(name = ctx.label, content = actual)],
            merge_from = [],
            executable_group = ctx.label,
        )
    for remaining, items in [(files, covered.files), (links, covered.symlinks), (roots, covered.root_symlinks)]:
        for item in items.to_list():
            remaining.pop(item)

    add = []
    by_attr = {}
    into = ctx.label
    unchanged = not links and not roots and all([f.owner == ctx.label for f in files])
    for attr, dep, rf in edges:
        info = dep[DefaultInfo]
        if not _same_supplier_view(rf, info.default_runfiles, probe):
            add.append(rf)
            continue
        by_attr.setdefault(attr, {})[dep.label] = rf

        # Keep an unchanged nested executable separate. Repeated views
        # belong to its group when they cover no additional inputs.
        exe = info.files_to_run.executable
        if unchanged and exe and exe.owner == dep.label and exe in rf.files.to_list():
            if (_same_contents(covered, _contents(rf)) and
                sorted(actual.empty_filenames.to_list()) == sorted(rf.empty_filenames.to_list())):
                into = None if len(edges) == 1 else dep.label

    rest = ctx.runfiles(
        files = files.keys(),
        symlinks = depset(links.keys()),
        root_symlinks = depset(roots.keys()),
    )
    return describe.node(
        add = [describe.entry(name = into, content = rf) for rf in add] + [describe.entry(name = ctx.label, content = rest)],
        merge_from = [_supplied_edge(attr, selected, into) for attr, selected in by_attr.items()],
        executable_group = ctx.label,
    )

def _describe(target, ctx):
    info = target[DefaultInfo]
    actual = info.default_runfiles

    # A Python initializer supplier can be dormant until a parent adds a
    # module. Starlark cannot inspect or copy the supplier. Test the merge
    # under the executable (a file, so no real package can be there). The
    # fixed subdirectory matters if the executable is named __pycache__.
    # The temporary link is never included in the returned groups.
    exe = info.files_to_run.executable
    probe = ctx.runfiles(symlinks = {exe.short_path + "/probe/module.py": exe})
    if _has_supplier(actual, probe):
        return _supplied_runfiles(ctx, actual, probe)

    # Data runfiles win over inherited files. A shared artifact and all its
    # installed aliases follow the same claim. Declaration order breaks ties.
    owners = {f: ctx.label for f in info.files.to_list()}
    owners[exe] = ctx.label
    edges = {}
    for attr in ctx.rule.attr._runfiles_group_attrs:
        deps = getattr(ctx.rule.attr, attr)
        for dep in deps:
            edges.setdefault(dep.label, (attr, dep))
        _claim(owners, deps, attr == "data")

    # --incompatible_always_include_files_in_data controls whether a data
    # edge also installs files-to-build. Never let such a candidate take a
    # file from an edge that actually contributes it as a runfile.
    _claim_files(owners, [(dep.label, dep[DefaultInfo].files) for dep in ctx.rule.attr.data])

    # Only the configured binary knows the result of linkstatic, dynamic_deps
    # substitution, DLL relocation and test runner selection. Use the owner of
    # each installed solib when no direct runfiles edge claimed it.
    files = actual.files.to_list()
    _claim_library_aliases(owners, ctx, files, exe)
    groups = {ctx.label: _group(ctx.label)}
    generated = {}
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

            # Shareable actions can yield distinct File objects with the
            # same exec path. Keep both objects for coverage and give them
            # one owner. short_path would conflate different configurations.
            if not f.is_source:
                identity = (f.path, f.is_directory, getattr(f, "is_symlink", False))
                name = generated.setdefault(identity, name)
            if name not in groups:
                groups[name] = _group(name)
            getattr(groups[name], key).append(item)

    # An alias or a dependency listed in two attributes can resolve to the
    # same label. Contribute its installed view only once.
    add = []
    by_attr = {}
    for name, group in groups.items():
        if name in edges:
            attr, dep = edges[name]
            if attr == "data":
                supplemental = _split_outputs(dep, group)
                if supplemental:
                    add.append(supplemental)
            by_attr.setdefault(attr, {})[name] = group
        else:
            add.append(_entry(ctx, group))
    return describe.node(
        add = add,
        merge_from = [_edge(attr, selected, probe) for attr, selected in by_attr.items()],
        executable_group = ctx.label,
    )

cc_executable_describer = describe.make_describer_rule(describe = _describe)
