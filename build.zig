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

    // Add Miniaudio header and build implementation
    const miniaudio_dep = b.dependency("miniaudio", .{});
    exe.addIncludePath(miniaudio_dep.path(""));
    exe.addCSourceFile(.{
        .file = miniaudio_dep.path("miniaudio.c"),
    });

    exe.linkLibC();

    // Platform-specific system libs needed for RGFW
    switch (target.result.os.tag) {
        .windows => {
            exe.linkSystemLibrary("opengl32"); // lib for RGFW
            exe.linkSystemLibrary("gdi32"); // lib for RGFW
            // exe.linkSystemLibrary("ole32"); // lib for Miniaudio (WASAPI/COM)
            // exe.linkSystemLibrary("winmm"); // lib for Miniaudio (WinMM)
            // exe.linkSystemLibrary("uuid"); // lib for Miniaudio (COM GUIDs)
        },
        .linux => {
            exe.linkSystemLibrary("X11"); // lib for RGFW
            exe.linkSystemLibrary("GL"); // lib for RGFW
            exe.linkSystemLibrary("Xrandr"); // lib for RGFW
            exe.linkSystemLibrary("pthread"); // lib for Miniaudio
            exe.linkSystemLibrary("m"); // lib for Miniaudio
        },
        .macos => {
            exe.linkFramework("Cocoa"); // lib for RGFW
            exe.linkFramework("OpenGL"); // lib for RGFW
        },
        else => {},
    }

    b.installArtifact(exe);

    // Add `run` command to run output exe
    const run_exe = b.addRunArtifact(exe);

    // Forward CLI args to the executable
    if (b.args) |args| {
        run_exe.addArgs(args);
    }

    const run_step = b.step("run", "Run the application");
    run_step.dependOn(&run_exe.step);
}
