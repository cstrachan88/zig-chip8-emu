const std = @import("std");

const Chip8 = @import("chip8.zig");

pub fn main() void {
    const chip8 = Chip8.init();
    std.debug.print("hi v2: {}", .{chip8});
}
