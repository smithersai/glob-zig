const std = @import("std");
const t = std.testing;
const api = @import("root.zig");
const Text = []const u8;

fn write(root: std.Io.Dir, path: Text) !void {
    if (std.fs.path.dirname(path)) |parent| try root.createDirPath(t.io, parent);
    try root.writeFile(t.io, .{ .sub_path = path, .data = "" });
}

fn expect(root: std.Io.Dir, patterns: []const Text, opts: api.Options, want: []const Text) !void {
    var files = try api.glob(t.allocator, t.io, root, patterns, opts);
    defer files.deinit();
    try t.expectEqualDeep(want, files.items);
}

test "TEVM recursive source selection skips hidden files and directories and deduplicates paths" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "src/Z.sol", "src/🍀.sol", "src/lib/C.sol", "src/dir.sol/B.sol", "src/.dot.sol", "src/.d/A.sol", "src/c.SOL", "out/Z.sol" }) |path| {
        try write(tmp.dir, path);
    }
    try expect(tmp.dir, &.{ "./src/**/*.sol", "src/Z.sol", "src/{lib,empty}/*.sol" }, .{}, &.{
        "src/Z.sol", "src/dir.sol/B.sol", "src/lib/C.sol",
        "src/🍀.sol",
    });
    try expect(tmp.dir, &.{"src/.d/*.sol"}, .{}, &.{"src/.d/A.sol"});
    try expect(tmp.dir, &.{"src/*.sol"}, .{ .dot = true }, &.{ "src/.dot.sol", "src/Z.sol", "src/🍀.sol" });
    try expect(tmp.dir, &.{ "src/dir.sol", "src/{Z.sol/,lib/}", "./" }, .{}, &.{});
}

test "bangs and hashes are literal and one argument preserves commas" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "!x", "#x", "x", "a,b", "one", "two" }) |name| try write(tmp.dir, name);
    try expect(tmp.dir, &.{ "!x", "#x", "a,b" }, .{}, &.{ "!x", "#x", "a,b" });
    try expect(tmp.dir, &.{ "[ot]*", "one" }, .{}, &.{ "one", "two" });
    try expect(tmp.dir, &.{"{one,missing}"}, .{}, &.{"one"});
}

test "reject invalid paths before walking even when a bad choice is last" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.symLink(t.io, ".", "loop", .{});
    for ([_]Text{ "", "/x", "../x", "ab\x00cd", "safe/{ok,..}/x", "safe/{ok,..}/", "{ok,/abs}/", "{ok,/absolute}", "./../*" }) |p| {
        try t.expectError(error.InvalidPattern, api.glob(t.allocator, t.io, tmp.dir, &.{ "*", p }, .{}));
    }
    try t.expectError(error.InvalidUtf8, api.glob(t.allocator, t.io, tmp.dir, &.{"\xff"}, .{}));
    try expect(tmp.dir, &.{}, .{}, &.{});
}

test "a leading dot keeps an empty brace alternative relative" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try write(tmp.dir, "a.zig");
    try write(tmp.dir, "src/b.zig");
    try expect(tmp.dir, &.{"./{,src}/*.zig"}, .{}, &.{ "a.zig", "src/b.zig" });
    const dirs = &[_]Text{ "./{,src}/", "a.zig" };
    try expect(tmp.dir, dirs, .{ .max_alternatives = 3 }, &.{"a.zig"});
    try t.expectError(error.ExpansionLimit, api.glob(t.allocator, t.io, tmp.dir, dirs, .{ .max_alternatives = 2 }));
    try t.expectError(error.InvalidPattern, api.glob(t.allocator, t.io, tmp.dir, &.{"{,src}/"}, .{}));
}

test "directory-only alternatives count before selection and traversal" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try write(tmp.dir, "one");
    for ([_]Text{ "./", "././/", "one/", "." }) |dir| {
        try expect(tmp.dir, &.{ dir, "one" }, .{ .max_alternatives = 2 }, &.{"one"});
        try t.expectError(error.ExpansionLimit, api.glob(t.allocator, t.io, tmp.dir, &.{ dir, "one" }, .{ .max_alternatives = 1 }));
    }
    const patterns = &[_]Text{ "one", "{one,two}/" };
    try expect(tmp.dir, patterns, .{ .max_alternatives = 3 }, &.{"one"});
    try expect(tmp.dir, &.{"{one,two}/"}, .{ .max_alternatives = 2 }, &.{});
    try tmp.dir.symLink(t.io, ".", "loop", .{});
    try t.expectError(error.ExpansionLimit, api.glob(t.allocator, t.io, tmp.dir, patterns, .{ .max_alternatives = 2 }));
    try t.expectError(error.InvalidUtf8, api.glob(t.allocator, t.io, tmp.dir, &.{"\xff/"}, .{}));
}

test "a file link, directory link or dangling link fails the entire scan" {
    for ([_]Text{ "other.sol", ".", "missing" }) |target| {
        var tmp = t.tmpDir(.{});
        defer tmp.cleanup();
        try write(tmp.dir, "other.sol");
        try tmp.dir.symLink(t.io, target, "link", .{});
        try t.expectError(error.SymlinkEncountered, api.glob(t.allocator, t.io, tmp.dir, &.{"*.sol"}, .{}));
    }
}

test "total budgets count even the patterns that do not match" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try write(tmp.dir, "a");
    try write(tmp.dir, "b");
    const a = t.allocator;
    const root = tmp.dir;
    const both = &[_]Text{ "never", "*" };
    try expect(root, both, .{ .max_entries = 2, .max_path_bytes = 2, .max_comparisons = 4, .max_alternatives = 2 }, &.{ "a", "b" });
    try t.expectError(error.ComparisonLimit, api.glob(a, t.io, root, both, .{ .max_comparisons = 3 }));
    try t.expectError(error.EntryLimitExceeded, api.glob(a, t.io, root, both, .{ .max_entries = 1 }));
    try t.expectError(error.ResultLimitExceeded, api.glob(a, t.io, root, both, .{ .max_path_bytes = 1 }));
    try t.expectError(error.MatchLimit, api.glob(a, t.io, root, both, .{ .max_cells = 1 }));
    try t.expectError(error.ExpansionLimit, api.glob(a, t.io, root, both, .{ .max_alternatives = 1 }));
    try t.expectError(error.ExpansionLimit, api.glob(a, t.io, root, &.{ "*", "{a,b}" }, .{ .max_alternatives = 2 }));
}

fn allocations(a: std.mem.Allocator, dir: std.Io.Dir) !void {
    var files = try api.glob(a, t.io, dir, &.{ "{src,lib}/**/*.sol", "*.ts" }, .{});
    defer files.deinit();
    try t.expectEqualDeep(@as([]const Text, &.{ "a.ts", "src/x.sol" }), files.items);
}

test "allocation failure releases every compiled pattern and retained path" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try write(tmp.dir, "a.ts");
    try write(tmp.dir, "src/x.sol");
    try t.checkAllAllocationFailures(t.allocator, allocations, .{tmp.dir});
}

test "terminal globstars include a literal file but only descend through wildcard directories" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "src/A.sol", "src/sub/B.sol", "src/a,b.sol" }) |p| try write(tmp.dir, p);
    try expect(tmp.dir, &.{"src/A.sol/**/**"}, .{}, &.{"src/A.sol"});
    try expect(tmp.dir, &.{"src/*.sol/**"}, .{}, &.{});
    try expect(tmp.dir, &.{"src/*/**"}, .{}, &.{"src/sub/B.sol"});
    try expect(tmp.dir, &.{"src/a\\,b.sol/**"}, .{}, &.{"src/a,b.sol"});
    try expect(tmp.dir, &.{"src/{.,sub}/*.sol"}, .{}, &.{ "src/A.sol", "src/a,b.sol", "src/sub/B.sol" });
}

test "a padded range counts expanded choices" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "f01", "f02", "f03" }) |p| try write(tmp.dir, p);
    const pattern = &[_]Text{"f{01..03}"};
    try expect(tmp.dir, pattern, .{ .max_alternatives = 3 }, &.{ "f01", "f02", "f03" });
    try t.expectError(error.ExpansionLimit, api.glob(t.allocator, t.io, tmp.dir, pattern, .{ .max_alternatives = 2 }));
}
