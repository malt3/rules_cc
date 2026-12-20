# C++ rules for Bazel

* Postsubmit [![Build status](https://badge.buildkite.com/f03592ae2d7d25a2abc2a2ba776e704823fa17fd3e061f5103.svg?branch=main)](https://buildkite.com/bazel/rules-cc)

This repository contains C, C++, and Objective-C language support for the [Bazel
build system](https://bazel.build/).

For this module's main reference, see the Bazel
[documentation](https://bazel.build/reference/be/c-cpp).

# Get Started

## Install Bazel

Follow the official instructions to [Install
Bazel](https://bazel.build/install).

## Add rules_cc to your MODULE.bazel

Add the [latest release](https://registry.bazel.build/modules/rules_cc) to your [MODULE.bazel project file](https://bazel.build/external/overview).

## Declare a build target

In a `BUILD.bazel` file, import and use the rules:

```python
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")

cc_binary(
    name = "hello_world",
    srcs = ["hello_world.cc"],
)
```

## Build and run your project

Build and run your C/C++ binary with one command:

```console
$ bazel run hello_world
```

To build the project without running the binary, use Bazel's `build` subcommand:

```console
$ bazel build hello_world
```

## Package a binary's runfiles

On Bazel 9 and later, packagers that use the
[rules_runfiles_group aspect](https://github.com/bazel-contrib/rules_runfiles_group)
can request groups directly from `cc_binary` and `cc_test`. The packager opts in
on its binary attribute. The target needs no extra attributes.

* The target label names the executable and its installed default outputs.
* A dependency keeps its groups when its assigned files and links cover
  its default runfiles exactly. Additional outputs installed alongside a
  nested executable get a separate `rules_cc#outputs/<label>` group.
  Other additional outputs use the dependency label.
* For an opaque dependency such as a filegroup, the dependency label names
  the files and links the binary takes from it. This also applies to partial
  trees. The aspect can forward a complete description or replace an edge,
  but cannot remove individual files from a packager's groups.
* The generating target's label names remaining installed shared libraries.
  An imported library listed as data stays with its installed solib alias.
  A relocated DLL stays with its matching library when unambiguous.
  A runtime file with no separate owner gets a group named
  `rules_cc#runtime/<short_path>`.

Shared files and their runfiles symlinks have one owner. Explicit data
runfiles and source files take priority over runfiles from `dynamic_deps`,
`deps` and `srcs`, followed by additional outputs installed through `data`.
Among overlapping data trees, a complete tree with its own executable
takes priority, followed by other complete trees, then partial trees.
A filegroup can itself have a complete tree. Declaration order breaks ties.
Use a packaging policy to limit the layer count.

A Python dependency can generate empty `__init__.py` files even for modules
added by its parent. The aspect detects this with an analysis-only merge.
Starlark cannot copy the supplier to an arbitrary subset. The aspect
keeps intact contributions as separate pieces, even when two dependencies
share files. This lets a packager recompute initializers after directory
symlinks hide modules. A nested executable can keep its groups when it
supplies the entire tree unchanged. Overlapping views of that tree can
share its label. If the parent changes the synthetic paths, the pieces
are combined under the parent label.

# Toolchains

## Default autoconfigured toolchain

rules_cc includes an auto-configured toolchain that uses the local compiler
installed on the host machine.

You can disable the autoconfigured C/C++ toolchain by adding the following Bazel
flag to your project's [`.bazelrc` file](https://bazel.build/run/bazelrc):

```
--repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1
```

## Hermetic toolchains

Configuring a [hermetic](https://bazel.build/basics/hermeticity) toolchain makes
your build more deterministic. rules_cc itself does not yet offer a hermetic
toolchain distribution. Other community owned and maintained projects offer
hermetic C/C++ toolchains:

- GCC (Linux only): <https://github.com/f0rmiga/gcc-toolchain>
- Hermetic LLVM: <https://github.com/hermeticbuild/hermetic-llvm>
- LLVM: <https://github.com/bazel-contrib/toolchains_llvm>
- zig cc: <https://github.com/uber/hermetic_cc_toolchain>

# Contributing

Bazel and `rules_cc` are the work of many contributors. We appreciate your help!

To contribute, please read the contribution guidelines: [CONTRIBUTING.md](https://github.com/bazelbuild/rules_cc/blob/main/CONTRIBUTING.md).

Note that the `rules_cc` use the GitHub issue tracker for bug reports and feature requests only.
For asking questions see:

* [Stack Overflow](https://stackoverflow.com/questions/tagged/bazel)
* [`rules_cc` mailing list](https://groups.google.com/forum/#!forum/cc-bazel-discuss)
* Slack channel `#cc` on [slack.bazel.build](https://slack.bazel.build)
