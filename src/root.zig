//! Synchronous regular-file selection below a caller-provided directory.
//! Each pattern is an inclusion. Results are unique and sorted by UTF-8 bytes.
const std = @import("std");
const fdir = @import("fdir");
const mm = @import("minimatch");
const Allocator = std.mem.Allocator;
const Text = []const u8;

pub const Options = struct {
    dot: bool = false,
    max_entries: usize = 1_000_000,
    max_path_bytes: usize = 64 * 1024 * 1024,
    /// Total number of alternatives, including plain patterns.
    max_alternatives: usize = 4096,
    /// Number of path matcher calls across the entire walk.
    max_comparisons: usize = 20_000_000,
    /// Work budget for a single minimatch path comparison.
    max_cells: usize = 4 * 1024 * 1024,
};

pub const Paths = fdir.Paths;

fn relative(raw: Text) !Text {
    if (raw.len == 0 or raw[0] == '/' or std.mem.findScalar(u8, raw, 0) != null) return error.InvalidPattern;
    var parts = std.mem.tokenizeScalar(u8, raw, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return error.InvalidPattern;
    }
    var text = raw;
    while (std.mem.startsWith(u8, text, "./")) {
        text = std.mem.trimStart(u8, text[2..], "/");
    }
    return text;
}

// A literal path followed by /** includes that path when it is a file.
// With a wildcard in the prefix, glob only descends into directories.
fn literalPrefix(path: Text) ?Text {
    var prefix = path;
    while (std.mem.endsWith(u8, prefix, "/**")) prefix = prefix[0 .. prefix.len - 3];
    if (prefix.len == path.len) return null;
    var i: usize = 0;
    while (i < prefix.len) : (i += 1) {
        switch (prefix[i]) {
            '\\' => i += 1,
            '*', '?', '[' => return null,
            '!', '@', '+' => if (i + 1 < prefix.len and prefix[i + 1] == '(') return null,
            else => {},
        }
    }
    return prefix;
}

fn before(_: void, left: Text, right: Text) bool {
    return std.mem.lessThan(u8, left, right);
}

const Plan = struct {
    matchers: std.ArrayList(mm.Matcher) = .empty,
    remaining: usize,

    fn deinit(self: *Plan, a: Allocator) void {
        for (self.matchers.items) |*m| m.deinit();
        self.matchers.deinit(a);
    }

    // Validate expanded alternatives too. A brace expression can introduce
    // a parent component or turn a relative input into an absolute one.
    fn include(self: *Plan, a: Allocator, pattern: Text, options: Options) !void {
        if (self.remaining == 0) return error.ExpansionLimit;
        // Preserve "./" during expansion. In "./{,src}/x", the empty
        // alternative gives ".//x", which is relative. Validate all
        // choices and charge the budget before dropping directories.
        _ = try relative(pattern);
        var expanded = try mm.braceExpand(a, pattern, .{
            .strict_brace_limits = .{ .max_results = self.remaining },
        });
        defer expanded.deinit();
        self.remaining -= expanded.items.len;
        var path: std.ArrayList(u8) = .empty;
        defer path.deinit(a);
        for (expanded.items) |choice| {
            const name = try relative(choice);
            if (name.len == 0 or name[name.len - 1] == '/' or std.mem.endsWith(u8, name, "/.")) continue;
            path.clearRetainingCapacity();
            var parts = std.mem.tokenizeScalar(u8, name, '/');
            while (parts.next()) |part| {
                if (std.mem.eql(u8, part, ".")) continue;
                if (path.items.len > 0) try path.append(a, '/');
                try path.appendSlice(a, part);
            }
            if (path.items.len == 0) continue;
            try self.compile(a, path.items, options);
            if (literalPrefix(path.items)) |literal| try self.compile(a, literal, options);
        }
    }

    fn compile(self: *Plan, a: Allocator, path: Text, options: Options) !void {
        try self.matchers.ensureUnusedCapacity(a, 1);
        self.matchers.appendAssumeCapacity(try mm.Matcher.init(a, path, .{
            .nonegate = true,
            .nocomment = true,
            .nobrace = true,
            .dot = options.dot,
            .max_cells = options.max_cells,
        }));
    }
};

/// Return owned paths below a borrowed, stable root. Call deinit on
/// success. An encountered symlink or exhausted budget fails the scan.
pub fn glob(a: Allocator, io: std.Io, root: std.Io.Dir, patterns: []const Text, options: Options) !Paths {
    var plan: Plan = .{ .remaining = options.max_alternatives };
    defer plan.deinit(a);
    for (patterns) |pattern| try plan.include(a, pattern, options);
    if (plan.matchers.items.len == 0) return .{ .allocator = a, .items = &.{} };

    var candidates = try fdir.crawl(a, io, root, .{
        .max_entries = options.max_entries,
        .max_result_bytes = options.max_path_bytes,
    });
    defer candidates.deinit();
    var files: std.ArrayList(Text) = .empty;
    errdefer {
        for (files.items) |file| a.free(file);
        files.deinit(a);
    }
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var remaining = options.max_comparisons;
    for (candidates.items) |path| {
        for (plan.matchers.items) |*m| {
            if (remaining == 0) return error.ComparisonLimit;
            remaining -= 1;
            _ = arena.reset(.retain_capacity);
            if (!try m.matches(arena.allocator(), path)) continue;
            try files.ensureUnusedCapacity(a, 1);
            files.appendAssumeCapacity(try a.dupe(u8, path));
            break;
        }
    }
    std.mem.sort(Text, files.items, {}, before);
    return .{ .allocator = a, .items = try files.toOwnedSlice(a) };
}

test {
    _ = @import("tests.zig");
}
