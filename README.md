# glob-zig

Select regular files under a directory with shell-style patterns. Use the
`zig-glob` command to get a JSON array or call `glob` from Zig. Results are
unique and sorted by path bytes. A link or an exhausted work budget fails
the scan before it can report a partial list.

This package implements a Linux subset of
[glob 15.0.8](https://www.npmjs.com/package/glob/v/15.0.8) with `nodir: true`.
It reuses [fdir-zig](https://github.com/smithersai/fdir-zig) for traversal
and [minimatch-zig](https://github.com/smithersai/minimatch-zig) for
patterns. Revisions and package hashes are in [build.zig.zon](build.zig.zon).

## Run the command

Start from an empty directory on Linux x86-64 with Git, Zig 0.17.1,
network access and ICU development files. On Ubuntu, install
`libicu-dev` and `pkg-config`. Keep the same shell throughout. The
first build downloads pinned dependencies and can take several minutes.

```sh
git clone https://github.com/smithersai/glob-zig.git
cd glob-zig
zig build
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
./zig-out/bin/zig-glob src '**/*.zig' 'main.zig'
```

Both test modes should pass. The command prints this single line to
standard output. The overlapping patterns select `main.zig` only once.

```json
["main.zig","root.zig","tests.zig"]
```

Pass a root followed by one or more quoted patterns. A comma outside
braces is an ordinary character. Use separate arguments for multiple
patterns. A successful empty selection prints `[]` and exits zero.
Invalid usage exits 2. A scan failure exits 1 with a diagnostic on
standard error. For a stable source tree try

```sh
./zig-out/bin/zig-glob src '{root,tests}.zig'
```

Expect `["root.zig","tests.zig"]`. Missing files are omitted. A missing
root is an error. If the linker reports a missing `icuuc`, verify the
development files with `pkg-config --libs icu-uc`.

## Call from a second project

From the checkout, create a sibling consumer.

```sh
cd ..
mkdir glob_consumer
cd glob_consumer
zig init
```

In the consumer's `build.zig.zon`, add this entry inside `.dependencies`.

```zig
.glob = .{ .path = "../glob-zig" },
```

In `build.zig`, immediately after the declaration of `exe`, insert

```zig
const dep = b.dependency("glob", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("glob", dep.module("glob"));
```

Replace `src/main.zig` with the following program.

```zig
const std = @import("std");
const api = @import("glob");

pub fn main(init: std.process.Init) !void {
    const dir = try std.Io.Dir.cwd().openDir(init.io, "../glob-zig/src", .{});
    defer dir.close(init.io);
    var files = try api.glob(init.gpa, init.io, dir, &.{"{main,root}.zig"}, .{});
    defer files.deinit();
    for (files.items) |file| std.debug.print("{s}\n", .{file});
}
```

Run `zig build run` from `glob_consumer`. Expect two lines on standard error.

```text
main.zig
root.zig
```

Replace `{main,root}.zig` with `tests.zig` in that program and run again.
Only `tests.zig` should print. Restore `{main,root}.zig`, run again and
confirm both original lines. If Zig cannot find the module, check the
sibling directory and the two import names in `build.zig`.

Remove just this scratch consumer and return to the checkout.

```sh
cd ..
rm -rf glob_consumer
cd glob-zig
```

## Selection and ownership

- Use a trusted root directory that stays stable during traversal. The
  caller opens and closes it. The API borrows patterns for the call.
  On success the caller owns the paths and calls `deinit()` once.
- Paths use UTF-8 and forward slashes. Empty arguments, absolute paths,
  NULs and parent components fail. The library checks expanded choices
  too. An empty pattern slice selects nothing without reading the tree.
- Every pattern includes files. A leading `!` or `#` is literal. Explicit
  hidden names work. Pass `.dot = true` to let wildcards match leading dots.
  Trailing slashes select no files. A literal file followed by `/**`
  selects that file, while `*/**` descends only through directories.
- The command and library walk the entire supplied root, including hidden
  directories. Choose the narrowest useful root. Even an unrelated
  symlink or directory error can stop a scan. Directory matches, ordered
  npm traversal, link following, streaming, ignore lists and Windows
  paths are outside this release. Compare sorted sets before migrating.

## Upgrade an existing checkout

In a clean existing clone, build and check the previous revision first.
Keep this shell open and leave the source files in place.

```sh
previous=$(git rev-parse HEAD)
zig build
./zig-out/bin/zig-glob src '**/*.zig' 'main.zig'
git fetch origin main
git log --oneline "$previous"..FETCH_HEAD
```

After reviewing the changes, switch and rebuild. The tests alone leave
the installed binary unchanged. Both runs should print the same three
file names in the same order as the first example.

```sh
git switch --detach FETCH_HEAD
zig build
zig build test --summary all
./zig-out/bin/zig-glob src '**/*.zig' 'main.zig'
```

To roll back, run `git switch --detach "$previous"` and `zig build` again.
Both switches leave HEAD detached. The CLI stores no state.

Directory patterns now use the same validation and expansion budget as
file patterns. For example, `./zig-out/bin/zig-glob src root.zig '{ok,..}/'`
exits 1 with `InvalidPattern` and writes no JSON. Remove invalid alternatives
before calling the command, even when you expect no files from that pattern.
Use `./{,src}/*.zig` to match files in both the root and `src`. Without the
leading `./`, the empty choice would expand to the absolute pattern `/*.zig` and
the whole selection would fail.

## Work limits

| Option | Default | Counted work |
| --- | ---: | --- |
| `max_entries` | 1,000,000 | Directory entries visited |
| `max_path_bytes` | 67,108,864 | Bytes of regular file paths before matching |
| `max_alternatives` | 4,096 | Expanded choices across patterns |
| `max_comparisons` | 20,000,000 | Path matcher calls across the scan |
| `max_cells` | 4,194,304 | Path matching cells per call |

[Brace expansion](https://github.com/smithersai/brace-expansion-zig#require-the-entire-list)
also enforces per-list byte, depth and work bounds. The walker limits
directory depth to 256. These limits do not measure total memory. Keep
the number and length of input patterns bounded at the caller.

## Compare with npm

Use Node.js 24.22.2 and npm from the library checkout.

```sh
npm ci --prefix tests/cli --ignore-scripts --no-audit --no-fund
npm ci --prefix tests/bundler --ignore-scripts --no-audit --no-fund
zig build parity
```

[The comparison](tests/parity.mjs) runs the compiled CLI on a temporary
tree. Expect these lines.

```text
Matched 154 selections on 64 files with minimatch 11.0.16
Matched 154 selections on 64 files with minimatch 11.0.18
All seven CLI error checks passed
```

Remove downloaded dependencies and outputs in this fresh clone.

```sh
rm -rf tests/cli/node_modules tests/bundler/node_modules .zig-cache zig-out zig-pkg
git status --short
```

Expect an empty status.

## License

[Blue Oak Model License 1.0.0](LICENSE.md)
