const std = @import("std");
const api = @import("glob");

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 3) {
        std.debug.print("usage: zig-glob ROOT PATTERN [PATTERN ...]\n", .{});
        return 2;
    }
    const root = std.Io.Dir.cwd().openDir(init.io, args[1], .{ .follow_symlinks = false }) catch |err| {
        std.debug.print("zig-glob: cannot open root: {s}\n", .{@errorName(err)});
        return 1;
    };
    defer root.close(init.io);
    const patterns = try a.alloc([]const u8, args.len - 2);
    for (patterns, args[2..]) |*p, arg| p.* = arg;
    var result = api.glob(init.gpa, init.io, root, patterns, .{}) catch |err| {
        std.debug.print("zig-glob: {s}\n", .{@errorName(err)});
        return 1;
    };
    defer result.deinit();
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    try std.json.Stringify.value(result.items, .{}, &out.interface);
    try out.interface.writeByte('\n');
    try out.interface.flush();
    return 0;
}
