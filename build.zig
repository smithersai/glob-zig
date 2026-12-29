const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lib = b.addModule("glob", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "fdir", "minimatch" }) |name| {
        const dep = b.dependency(name, .{ .target = target, .optimize = optimize });
        lib.addImport(name, dep.module(name));
    }

    const tests = b.addTest(.{ .root_module = lib });
    b.step("test", "Check native file selection").dependOn(&b.addRunArtifact(tests).step);

    const exe = b.addExecutable(.{
        .name = "zig-glob",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "glob", .module = lib }},
        }),
    });
    b.installArtifact(exe);

    const parity = b.addSystemCommand(&.{ "node", "tests/parity.mjs" });
    parity.addArtifactArg(exe);
    b.step("parity", "Compare with both TEVM glob versions").dependOn(&parity.step);
}
