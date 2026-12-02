# portable runtime implementation

<!-- policy: env = { "COSMIC_PORTABLE_ARTIFACT_FD", "COSMIC_PORTABLE_CORE_FD", "COSMIC_PORTABLE_CORE_SHA256" }, profiles = { "cosmic" }, grants = { { path = "o/bin", letters = "rx" } } -->

Cosmic ships one file that starts on every supported host. An ordinary release
artifact contains a POSIX shell launcher, three release cores stored zstd
compressed, the decoder stub that restores each, a manifest, a SQLite database,
and a fixed trailer. A checked artifact adds one configuration-2 core for its
build host, stored raw. This guide follows those bytes from
the build graph to a running program. [The design](../../design.md) defines the
format and trust rules; this guide explains where the implementation enforces
them.

The implementation passes control through four narrow stages:

1. Zig builds the native cores and Teal boot assembles the portable artifact.
2. The shell launcher selects and caches one core without reading the database.
3. C startup validates the artifact and retains its descriptors before Lua runs.
4. The immutable SQLite VFS exposes the validated database to the module store.

Each handoff limits what the next stage must trust. The build graph produces raw
inputs. Teal assembles the format. C checks the shell's selection against the
artifact. SQLite reads only the validated database range.

## build the raw inputs

[`build.zig`](../../../build.zig) owns native compilation. Its `cores` step builds
the same C sources for `x86_64-linux-musl`, `aarch64-linux-musl`, and
`aarch64-macos`, and a small static decoder stub for each of them
(`core/<target>/cosmic-unzstd`, from [`core/unzstd.c`]) at the architecture's
baseline CPU. It also writes `targets.tsv` in the build directory. Each record gives a stable
numeric identity, configuration, target name, and `uname` pair.

The generated records are the authority shared by Zig, the artifact writer,
the launcher, and tests. A release build requires all three release records.
The `sanitized` step adds one configuration-2 core for the build host. That
checked core is a test artifact, not a fourth shipped target.

The `boot` step runs the new host core in bridge mode. It loads the bridge,
[`core/bridge.lua`], and the vendored Teal compiler from the staged tree, then calls
