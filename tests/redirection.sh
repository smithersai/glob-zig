#!/bin/sh
# Multiple programs may inherit one seekable stdout from a shell group.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bin=./zig-out/bin/zig-glob
{
    "$bin" src main.zig
    "$bin" src tests.zig
} >"$tmp/out"
"$bin" src main.zig >>"$tmp/out"
cat >"$tmp/expected" <<'EXPECTED'
["main.zig"]
["tests.zig"]
["main.zig"]
EXPECTED
diff -u "$tmp/expected" "$tmp/out"
