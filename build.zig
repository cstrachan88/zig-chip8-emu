const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "chip8",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    // Add RGFW header and build implementation
    const rgfw_dep = b.dependency("rgfw", .{});
    const rgfw_impl = b.addWriteFile("rgfw_impl.c",
        \\#define RGFW_IMPLEMENTATION
        \\#define RGFW_OPENGL
        \\#include "RGFW.h"
    );
    exe.addIncludePath(rgfw_dep.path(""));
    exe.addCSourceFile(.{
        .file = rgfw_impl.getDirectory().path(b, "rgfw_impl.c"),
        .flags = &.{"-std=c99"},
    });
    exe.linkLibC();

    // Platform-specific system libs needed for RGFW
    switch (target.result.os.tag) {
        .windows => {
            exe.linkSystemLibrary("opengl32");
            exe.linkSystemLibrary("gdi32");
        },
        .linux => {
            exe.linkSystemLibrary("X11");
            exe.linkSystemLibrary("GL");
            exe.linkSystemLibrary("Xrandr");
        },
        .macos => {
            exe.linkFramework("Cocoa");
            exe.linkFramework("OpenGL");
        },
        else => {},
    }

    b.installArtifact(exe);

    // Add `run` command to run output exe
    const run_exe = b.addRunArtifact(exe);
    const run_step = b.step("run", "Run the application");
    run_step.dependOn(&run_exe.step);
}
